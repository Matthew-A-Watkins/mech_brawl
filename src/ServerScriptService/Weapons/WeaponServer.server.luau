--[[
	WeaponServer
	Type:     Script
	Location: ServerScriptService > Weapons > WeaponServer

	Server half of the weapon system. Creates the remotes, mirrors each player's
	equipped weapon / ammo / reload state, validates every shot, hit report and knife
	slash, applies damage, and replicates shots to other players so they see your bullets.

	Hits are "favour the shooter": the client that saw the hit reports it, and the
	server checks it was physically possible instead of re-simulating with lag:
	  * the shot exists, was accepted, and hasn't already hit something
	  * the bullet could have travelled that far in the time since it was fired
	  * the hit point lies on the shot's ray
	  * the target part is near the reported point on the server
	  * nothing solid (excluding characters) is between the shot origin and the hit
	All tolerances live in WeaponConfig.Server.

	Remotes (ReplicatedStorage > Weapons > Remotes):
	  Equip(weaponId)                         client -> server
	  Fire(shotId, origin, direction, weaponId?)  client -> server (weaponId: mech-mounted guns)
	  Beam(weaponId, origin?, direction?, part?, position?)  client -> server (beam tick; origin nil = beam off)
	  Reload()                                client -> server
	  Hit(shotId, part, position)             client -> server
	  Melee(part, position)                   client -> server (knife slash connected)
	  ShotReplicated(shooter, weaponId, origin, direction)   server -> other clients
	  HitConfirmed(damage, zone, killed, humanoid)  server -> attacker (hit marker + damage number)

	Damage = weapon Damage x hit zone (head / body / limb) x range falloff; see WeaponDamage.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Weapons = ReplicatedStorage:WaitForChild("Weapons")
local Config = require(Weapons:WaitForChild("WeaponConfig"))
local WeaponDamage = require(Weapons:WaitForChild("WeaponDamage"))
local DamageService = require(script.Parent:WaitForChild("DamageService"))
local MechKit = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("MechKit"))
local SV = Config.Server
-- Lobby place: nobody fights in the lobby (only in a Studio test match: InMatch).
local IN_LOBBY_PLACE = require(ReplicatedStorage:WaitForChild("PlaceRole")) == "Lobby"
local function armed(player: Player): boolean
	return not IN_LOBBY_PLACE or player:GetAttribute("InMatch") == true
end

--------------------------------------------------------------------------------
-- Remotes
--------------------------------------------------------------------------------
local remotes = Weapons:FindFirstChild("Remotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
end
local function remote(name: string): RemoteEvent
	local existing = remotes:FindFirstChild(name)
	if existing then
		return existing
	end
	local event = Instance.new("RemoteEvent")
	event.Name = name
	event.Parent = remotes
	return event
end
local EquipRemote = remote("Equip")
local FireRemote = remote("Fire")
local ReloadRemote = remote("Reload")
local HitRemote = remote("Hit")
local MeleeRemote = remote("Melee")
local BeamRemote = remote("Beam")
local ShotReplicated = remote("ShotReplicated")
local HitConfirmed = remote("HitConfirmed")
remotes.Parent = Weapons -- parent last so clients see a complete set

--------------------------------------------------------------------------------
-- Per-player state
--------------------------------------------------------------------------------
local states: { [Player]: any } = {}

local function resetState(player: Player)
	local ammo = {}
	for id, def in Config.Weapons do
		if def.Kind == "Gun" then
			ammo[id] = def.MagazineSize
		end
	end
	states[player] = {
		equipped = nil,
		equipTime = 0,
		ammo = ammo,
		reloading = false,
		reloadStart = 0,
		lastFire = -math.huge,
		lastMelee = -math.huge,
		shots = {},
		mounted = {}, -- [weaponId] = timing / heat / volley / beam state for mech weapons
	}
end

local function mountedState(state, id: string)
	local m = state.mounted[id]
	if not m then
		m = {
			lastFire = -math.huge,
			heat = 0,
			heatTime = 0,
			overheated = false,
			volleyStart = -math.huge,
			volleyCount = 0,
			beamTarget = nil,
			beamSince = 0,
		}
		state.mounted[id] = m
	end
	return m
end

-- The mech this player pilots, if `id` is one of its kit's guns and it isn't stunned.
local function mountedMech(player: Player, id: string): Model?
	local mech = DamageService.PilotedMech(player)
	if not mech or mech:GetAttribute("Destroyed") or MechKit.IsStunned(mech) then
		return nil
	end
	if not MechKit.Mounts(MechKit.Read(mech)).Guns[id] then
		return nil
	end
	return mech
end

local function isFiniteVector(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z -- NaN check
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function aliveCharacter(player: Player): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		return character, humanoid
	end
	return nil, nil
end

local function findHumanoid(instance: Instance): Humanoid?
	local node = instance.Parent
	while node and node ~= Workspace do
		if node:IsA("Model") then
			local humanoid = node:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return humanoid
			end
		end
		node = node.Parent
	end
	return nil
end

local function equippedGun(state)
	local id = state.equipped
	local def = id and Config.Weapons[id]
	if def and def.Kind == "Gun" then
		return id, def
	end
	return nil, nil
end

local function finishReloadIfDone(state, id: string, def, now: number)
	if state.reloading and now - state.reloadStart >= def.ReloadTime * SV.ReloadTolerance then
		state.ammo[id] = def.MagazineSize
		state.reloading = false
	end
end

-- Guns with Heat (the mech minigun): mirror the client's heat with some slack (cools a
-- bit faster, shorter cool delay, locks a bit later, unlocks a bit earlier) so honest
-- clients never get shots dropped, but ignoring the overheat still gets you locked.
local function heatAllows(state, def, now: number): boolean
	local H = def.Heat
	if not H then
		return true
	end
	local perShot = H.PerShot or (H.PerSecond * (def.TickInterval or def.FireInterval))
	local elapsed = now - state.heatTime
	state.heatTime = now
	if state.overheated then
		state.heat = math.max(0, state.heat - elapsed * H.OverheatCoolRate * SV.HeatCoolTolerance)
		if state.heat > SV.HeatRecoverAt then
			return false
		end
		state.overheated = false
	else
		local cooling = math.max(0, elapsed - H.CoolDelay * 0.5) * H.CoolRate * SV.HeatCoolTolerance
		state.heat = math.max(0, state.heat - cooling)
	end
	state.heat += perShot
	if state.heat > 1 + SV.HeatTolerance then
		state.overheated = true
		return false
	end
	return true
end

--------------------------------------------------------------------------------
-- Handlers
--------------------------------------------------------------------------------
EquipRemote.OnServerEvent:Connect(function(player: Player, weaponId)
	local state = states[player]
	if not state or typeof(weaponId) ~= "string" then
		return
	end
	local def = Config.Weapons[weaponId]
	if not def then
		return
	end
	if def.Mounted == "Mech" then
		if not DamageService.PilotedMech(player) then
			return -- mech weapons only from the pilot's seat
		end
	elseif not table.find(Config.Loadout, weaponId) then
		return
	end
	state.equipped = weaponId
	state.equipTime = os.clock()
	state.reloading = false -- switching cancels a reload, same as on the client
	-- What everyone sees in their hands (CharacterAnimator). Mech guns aren't held.
	local character = player.Character
	if character and def.Mounted ~= "Mech" then
		character:SetAttribute("Weapon", weaponId)
		character:SetAttribute("ReloadEnd", 0)
	end
end)

ReloadRemote.OnServerEvent:Connect(function(player: Player)
	local state = states[player]
	if not state then
		return
	end
	local id, def = equippedGun(state)
	if not id or state.reloading or state.ammo[id] >= def.MagazineSize then
		return
	end
	state.reloading = true
	state.reloadStart = os.clock()
	if player.Character then
		player.Character:SetAttribute("ReloadEnd", Workspace:GetServerTimeNow() + def.ReloadTime)
	end
end)

-- Mech-mounted guns: no ammo / draw / reload; own fire rate, heat and pellet volleys.
local function fireMounted(player: Player, state, id: string, def, shotId: number, origin: Vector3, direction: Vector3)
	local mech = mountedMech(player, id)
	local mechRoot = mech and mech.PrimaryPart
	if not mechRoot or (origin - mechRoot.Position).Magnitude > DamageService.MechSlack(player, mech, mechRoot, SV.MaxMountedOriginOffset) then
		return
	end
	local now = os.clock()
	local m = mountedState(state, id)
	if def.Pellets and now - m.volleyStart <= SV.VolleyWindow and m.volleyCount < def.Pellets then
		m.volleyCount += 1 -- another pellet of the same blast
	else
		if now - m.lastFire < def.FireInterval * SV.FireRateTolerance then
			return
		end
		if not heatAllows(m, def, now) then
			return -- overheated
		end
		m.lastFire = now
		m.volleyStart = now
		m.volleyCount = 1
	end

	direction = direction.Unit
	state.shots[shotId] = {
		origin = origin,
		direction = direction,
		time = now,
		weapon = id,
		hit = false,
		scale = MechKit.Scale(mech).Damage, -- weapon stars
	}
	for oldId, shot in state.shots do
		if now - shot.time > SV.ShotMemory then
			state.shots[oldId] = nil
		end
	end
	for _, other in Players:GetPlayers() do
		if other ~= player then
			ShotReplicated:FireClient(other, player, id, origin, direction)
		end
	end
end

FireRemote.OnServerEvent:Connect(function(player: Player, shotId, origin, direction, weaponId)
	if not armed(player) then
		return
	end
	local state = states[player]
	if not state then
		return
	end
	if typeof(shotId) ~= "number" or typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return
	end
	if not isFiniteVector(origin) or not isFiniteVector(direction) then
		return
	end
	local length = direction.Magnitude
	if length < 0.9 or length > 1.1 then
		return
	end

	if weaponId ~= nil then
		local mountedDef = typeof(weaponId) == "string" and Config.Weapons[weaponId]
		if mountedDef and mountedDef.Mounted == "Mech" and mountedDef.Kind == "Gun" and aliveCharacter(player) then
			fireMounted(player, state, weaponId, mountedDef, shotId, origin, direction)
		end
		return
	end

	local id, def = equippedGun(state)
	local character = aliveCharacter(player)
	if not id or not character then
		return
	end

	local now = os.clock()
	if now - state.equipTime < def.DrawTime * SV.DrawTolerance then
		return
	end
	finishReloadIfDone(state, id, def, now)
	if state.reloading then
		return
	end
	if now - state.lastFire < def.FireInterval * SV.FireRateTolerance then
		return
	end
	if state.ammo[id] <= 0 then
		return
	end

	local mech = DamageService.PilotedMech(player)
	if def.Mounted == "Mech" then
		return -- mounted guns always say which one they are (fireMounted)
	else
		if mech then
			return -- no handheld weapons from inside a mech
		end
		local head = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
		if not head or (origin - head.Position).Magnitude > DamageService.Slack(player, head, SV.MaxOriginOffset) then
			return
		end
	end
	state.ammo[id] -= 1
	state.lastFire = now
	direction = direction.Unit
	state.shots[shotId] = { origin = origin, direction = direction, time = now, weapon = id, hit = false }

	-- Forget old shots.
	for oldId, shot in state.shots do
		if now - shot.time > SV.ShotMemory then
			state.shots[oldId] = nil
		end
	end

	for _, other in Players:GetPlayers() do
		if other ~= player then
			ShotReplicated:FireClient(other, player, id, origin, direction)
		end
	end
end)

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

HitRemote.OnServerEvent:Connect(function(player: Player, shotId, hitPart, hitPosition)
	if not armed(player) then
		return
	end
	local state = states[player]
	if not state then
		return
	end
	if typeof(shotId) ~= "number" or typeof(hitPart) ~= "Instance" or typeof(hitPosition) ~= "Vector3" then
		return
	end
	if not hitPart:IsA("BasePart") or not hitPart:IsDescendantOf(Workspace) or not isFiniteVector(hitPosition) then
		return
	end

	local shot = state.shots[shotId]
	if not shot or shot.hit then
		return
	end
	local def = Config.Weapons[shot.weapon]
	local now = os.clock()
	local age = now - shot.time
	if age > SV.ShotMemory then
		return
	end

	local humanoid = findHumanoid(hitPart)
	-- Domes and scrap crystals are targets too (no Humanoid).
	-- Domes, scrap crystals and building walls are targets too (no Humanoid).
	local isWall = hitPart:GetAttribute("WallHealth") ~= nil
	local isDome = hitPart:GetAttribute("DomeHealth") ~= nil or hitPart:GetAttribute("CrystalId") ~= nil or isWall
	if not isDome and (not humanoid or humanoid.Health <= 0 or humanoid.Parent == player.Character) then
		return
	end

	-- Could the bullet have got there, along its ray, in time?
	local offset = hitPosition - shot.origin
	local along = offset:Dot(shot.direction)
	if along < 0 or along > def.Range + 5 then
		return
	end
	if along > def.BulletSpeed * (age + SV.TravelTolerance) then
		return
	end
	if (offset - shot.direction * along).Magnitude > SV.HitRayTolerance then
		return
	end

	-- Is the target actually near that point on the server?
	if (hitPart.Position - hitPosition).Magnitude > DamageService.Slack(player, hitPart, SV.HitTargetTolerance) + hitPart.Size.Magnitude / 2 then
		return
	end
	-- No shooting into a base through its forcefield (match prep).
	if DamageService.ShieldBlocks(shot.origin, hitPosition) then
		return
	end

	-- Nothing solid in the way (characters don't block; they're the targets).
	local exclude = { if isWall then hitPart elseif isDome then (hitPart.Parent :: Instance) else humanoid.Parent }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	local ownMech = DamageService.PilotedMech(player)
	if ownMech then
		table.insert(exclude, ownMech)
	end
	losParams.FilterDescendantsInstances = exclude
	if Workspace:Raycast(shot.origin, shot.direction * math.max(along - 0.5, 0), losParams) then
		return
	end

	shot.hit = true
	-- Falloff from how far the bullet travelled; zones / mech armour via DamageService.
	local damage = def.Damage * WeaponDamage.Falloff(def, along) * (shot.scale or 1)
	local result = DamageService.ApplyHit(player, hitPart, damage, {
		zoneMultipliers = def.ZoneMultipliers or Config.ZoneMultipliers,
		direction = shot.direction,
		parryable = true,
	})
	if result then
		HitConfirmed:FireClient(player, result.damage, result.zone, result.killed, result.humanoid)
	end
end)

-- Beam (Lance Beam): the client sends a tick every TickInterval while the beam is on:
-- where it starts, where it points, and what it's touching (if anything). Validated like
-- a hit report; damage ramps while the beam stays on the same target.
local beamParams = RaycastParams.new()
beamParams.FilterType = Enum.RaycastFilterType.Exclude
beamParams.RespectCanCollide = true

-- How locked-on the beam is (0..1, in tenths) for everyone's beam visuals.
local function setRamp(mech: Model, ramp: number)
	local shown = math.floor(math.clamp(ramp, 0, 1) * 10 + 0.5) / 10
	if mech:GetAttribute("BeamRamp") ~= shown then
		mech:SetAttribute("BeamRamp", shown)
	end
end

local function setBeam(mech: Model, on: boolean, endPoint: Vector3?)
	if mech:GetAttribute("BeamOn") ~= on then
		mech:SetAttribute("BeamOn", on)
	end
	if not on then
		setRamp(mech, 0)
	end
	if endPoint then
		mech:SetAttribute("BeamEnd", endPoint)
	end
end

BeamRemote.OnServerEvent:Connect(function(player: Player, weaponId, origin, direction, hitPart, hitPosition)
	if not armed(player) then
		return
	end
	local state = states[player]
	if not state or typeof(weaponId) ~= "string" then
		return
	end
	local def = Config.Weapons[weaponId]
	if not def or def.Kind ~= "Beam" or def.Mounted ~= "Mech" then
		return
	end
	local mech = DamageService.PilotedMech(player)
	if not mech then
		return
	end
	if origin == nil then
		setBeam(mech, false, nil) -- released / overheated
		return
	end
	if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return
	end
	if not isFiniteVector(origin) or not isFiniteVector(direction) or direction.Magnitude < 0.5 then
		return
	end
	if not mountedMech(player, weaponId) or not aliveCharacter(player) then
		setBeam(mech, false, nil)
		return
	end
	local root = mech.PrimaryPart
	if not root or (origin - root.Position).Magnitude > DamageService.MechSlack(player, mech, root, SV.BeamOriginOffset) then
		return
	end
	local now = os.clock()
	local m = mountedState(state, weaponId)
	if now - m.lastFire < def.TickInterval * SV.BeamRateTolerance then
		return
	end
	if not heatAllows(m, def, now) then
		setBeam(mech, false, nil)
		return
	end
	m.lastFire = now
	direction = direction.Unit
	m.beamLast = now

	-- Visual end point for everyone: the reported hit, or the end of the range.
	local endPoint = origin + direction * def.Range
	local valid = typeof(hitPart) == "Instance"
		and hitPart:IsA("BasePart")
		and hitPart:IsDescendantOf(Workspace)
		and typeof(hitPosition) == "Vector3"
		and isFiniteVector(hitPosition)
	if valid then
		local offset = hitPosition - origin
		local along = offset:Dot(direction)
		if along >= 0 and along <= def.Range + 5 and (offset - direction * along).Magnitude <= SV.HitRayTolerance then
			endPoint = hitPosition
		else
			valid = false
		end
	end
	setBeam(mech, true, endPoint)
	-- (Shown a tick behind the damage ramp: the target's checked below.)
	local locked = m.beamTarget ~= nil and m.beamSince ~= nil and now - (m.beamTouched or 0) <= 0.35
	setRamp(mech, if locked then (now - m.beamSince) / def.RampTime else 0)
	if not valid then
		m.beamTarget = nil
		return
	end

	local humanoid = findHumanoid(hitPart)
	local isWall = hitPart:GetAttribute("WallHealth") ~= nil
	local isDome = hitPart:GetAttribute("DomeHealth") ~= nil or hitPart:GetAttribute("CrystalId") ~= nil or isWall
	if not isDome and (not humanoid or humanoid.Health <= 0 or humanoid.Parent == player.Character) then
		m.beamTarget = nil
		return
	end
	if (hitPart.Position - hitPosition).Magnitude > DamageService.Slack(player, hitPart, SV.HitTargetTolerance) + hitPart.Size.Magnitude / 2 then
		return
	end
	if DamageService.ShieldBlocks(origin, hitPosition) then
		m.beamTarget = nil
		return
	end
	local exclude = { mech, if isWall then hitPart elseif isDome then (hitPart.Parent :: Instance) else humanoid.Parent }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	beamParams.FilterDescendantsInstances = exclude
	local along = (hitPosition - origin):Dot(direction)
	if Workspace:Raycast(origin, direction * math.max(along - 0.5, 0), beamParams) then
		m.beamTarget = nil
		return
	end

	-- Ramp: time on the same target (mech or character) since the beam first touched it.
	local target = if isDome then hitPart else (DamageService.FindMech(hitPart) or humanoid.Parent)
	if m.beamTarget ~= target or now - (m.beamTouched or 0) > 0.35 then
		m.beamTarget = target
		m.beamSince = now
	end
	m.beamTouched = now
	local ramp = math.clamp((now - m.beamSince) / def.RampTime, 0, 1)
	local damage = def.Damage * (1 + (def.RampMultiplier - 1) * ramp) * MechKit.Scale(mech).Damage
	local result = DamageService.ApplyHit(player, hitPart, damage, {
		zoneMultipliers = def.ZoneMultipliers,
		direction = direction,
	})
	if result then
		HitConfirmed:FireClient(player, result.damage, result.zone, result.killed, result.humanoid)
	end
end)

-- Beams switch off if their ticks stop arriving (lag, leaving the seat, death).
task.spawn(function()
	while true do
		task.wait(0.2)
		local now = os.clock()
		for player, state in states do
			for id, m in state.mounted do
				if m.beamLast and now - m.beamLast > 0.35 then
					m.beamLast = nil
					local mech = DamageService.PilotedMech(player)
					if mech then
						setBeam(mech, false, nil)
					end
				end
			end
		end
	end
end)

-- Knife: the client reports what its slash connected with; the server checks the knife
-- is out, the swing rate, the reach and line of sight.
MeleeRemote.OnServerEvent:Connect(function(player: Player, hitPart, hitPosition)
	if not armed(player) then
		return
	end
	local state = states[player]
	if not state then
		return
	end
	if typeof(hitPart) ~= "Instance" or typeof(hitPosition) ~= "Vector3" then
		return
	end
	if not hitPart:IsA("BasePart") or not hitPart:IsDescendantOf(Workspace) or not isFiniteVector(hitPosition) then
		return
	end

	local def = state.equipped and Config.Weapons[state.equipped]
	if not def or def.Kind ~= "Melee" then
		return
	end
	local character = aliveCharacter(player)
	if not character then
		return
	end

	local now = os.clock()
	if now - state.equipTime < def.DrawTime * SV.DrawTolerance then
		return
	end
	if now - state.lastMelee < def.SwingInterval * SV.MeleeRateTolerance then
		return
	end

	local humanoid = findHumanoid(hitPart)
	local isWall = hitPart:GetAttribute("WallHealth") ~= nil
	local isCrystal = hitPart:GetAttribute("CrystalId") ~= nil or isWall
	if not isCrystal and (not humanoid or humanoid.Health <= 0 or humanoid.Parent == character) then
		return
	end

	-- Reach: measured from the attacker's head (the camera sits there in first person).
	local head = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
	if not head then
		return
	end
	local reach = hitPosition - head.Position
	if reach.Magnitude > def.Range + SV.MeleeRangeTolerance then
		return
	end
	if (hitPart.Position - hitPosition).Magnitude > DamageService.Slack(player, hitPart, SV.HitTargetTolerance) + hitPart.Size.Magnitude / 2 then
		return
	end
	if DamageService.ShieldBlocks(head.Position, hitPosition) then
		return
	end

	-- No slashing through walls.
	local exclude = { if isWall then hitPart elseif isCrystal then hitPart.Parent :: Instance else humanoid.Parent }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	losParams.FilterDescendantsInstances = exclude
	if Workspace:Raycast(head.Position, reach.Unit * math.max(reach.Magnitude - 0.5, 0), losParams) then
		return
	end

	if DamageService.PilotedMech(player) then
		return
	end
	state.lastMelee = now
	-- Knife damage is flat (no zones / falloff); against a mech it hits armour normally.
	local result = DamageService.ApplyHit(player, hitPart, def.Damage, { flat = true, direction = reach.Unit })
	if result then
		HitConfirmed:FireClient(player, result.damage, result.zone, result.killed, result.humanoid)
	end
end)

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------
local function onPlayer(player: Player)
	resetState(player)
	player.CharacterAdded:Connect(function()
		resetState(player)
	end)
end
Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)
