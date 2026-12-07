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
	  Fire(shotId, origin, direction)         client -> server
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
local SV = Config.Server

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
	}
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

--------------------------------------------------------------------------------
-- Handlers
--------------------------------------------------------------------------------
EquipRemote.OnServerEvent:Connect(function(player: Player, weaponId)
	local state = states[player]
	if not state or typeof(weaponId) ~= "string" then
		return
	end
	if not Config.Weapons[weaponId] or not table.find(Config.Loadout, weaponId) then
		return
	end
	state.equipped = weaponId
	state.equipTime = os.clock()
	state.reloading = false -- switching cancels a reload, same as on the client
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
end)

FireRemote.OnServerEvent:Connect(function(player: Player, shotId, origin, direction)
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

	local head = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
	if not head or (origin - head.Position).Magnitude > SV.MaxOriginOffset then
		return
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
	if not humanoid or humanoid.Health <= 0 or humanoid.Parent == player.Character then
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
	if (hitPart.Position - hitPosition).Magnitude > SV.HitTargetTolerance + hitPart.Size.Magnitude / 2 then
		return
	end

	-- Nothing solid in the way (characters don't block; they're the targets).
	local exclude = { humanoid.Parent }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	losParams.FilterDescendantsInstances = exclude
	if Workspace:Raycast(shot.origin, shot.direction * math.max(along - 0.5, 0), losParams) then
		return
	end

	shot.hit = true
	-- Zone from the part that was hit; falloff from how far the bullet travelled.
	local damage, zone = WeaponDamage.Compute(Config, def, hitPart, along)
	humanoid:TakeDamage(damage)
	HitConfirmed:FireClient(player, damage, zone, humanoid.Health <= 0, humanoid)
end)

-- Knife: the client reports what its slash connected with; the server checks the knife
-- is out, the swing rate, the reach and line of sight.
MeleeRemote.OnServerEvent:Connect(function(player: Player, hitPart, hitPosition)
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
	if not humanoid or humanoid.Health <= 0 or humanoid.Parent == character then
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
	if (hitPart.Position - hitPosition).Magnitude > SV.HitTargetTolerance + hitPart.Size.Magnitude / 2 then
		return
	end

	-- No slashing through walls.
	local exclude = { humanoid.Parent }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	losParams.FilterDescendantsInstances = exclude
	if Workspace:Raycast(head.Position, reach.Unit * math.max(reach.Magnitude - 0.5, 0), losParams) then
		return
	end

	state.lastMelee = now
	humanoid:TakeDamage(def.Damage) -- knife damage is flat (no zones / falloff)
	HitConfirmed:FireClient(player, def.Damage, "Body", humanoid.Health <= 0, humanoid)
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
