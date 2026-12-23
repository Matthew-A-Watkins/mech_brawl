--[[
	KitServer
	Type:     Script
	Location: ServerScriptService > Mechs > KitServer

	Server side of the mech kit (see ReplicatedStorage > Mechs > Kit > KitConfig):

	  Melee(profile, origin, direction, speed?)  every melee hit the pilot's client asks for:
	      "Punch"     the base left fist (Mech.Punch)
	      "Swing"     Arc Blade slash
	      "DashSlash" Arc Blade while dashing
	      "Impact"    Ram Dash contact
	    The server checks the kit, the cooldown and that the origin is at the mech, then
	    finds targets itself (box / sphere in front of the mech, walls block) and hits
	    them through MechCombat. Hitting an Electrified mech shocks you back.
	  Barrier(up)  raise / lower the Barrier Shield (health, break lockout, regen here).
	  Parry()      Arc Blade parry window (bullets from the front deflect - DamageService).
	  Ability("Activate" | action, payload)  the special; cooldown in SpecialReadyAt.
	  Effect("Blink", from, to)  relayed to other clients for the blink flash.

	Loops: Electrified field, Scorch Dash fire patches + burning, barrier upkeep.
	EMP stuns (StunUntil) block all of the above for the stunned mech.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local MechBuilder = require(Mechs:WaitForChild("MechBuilder"))
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(Mechs.Kit:WaitForChild("KitConfig"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MechRemotes = require(script.Parent:WaitForChild("MechRemotes"))
local MechCombat = require(script.Parent:WaitForChild("MechCombat"))
local StatusService = require(script.Parent:WaitForChild("StatusService"))

local mechsFolder = Workspace:WaitForChild("Mechs")

local function folder(name: string): Folder
	local existing = Workspace:FindFirstChild(name)
	if existing then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = Workspace
	return f
end
local effectsFolder = folder("MechEffects") -- fire patches (not hittable)
local domesFolder = folder("MechDomes") -- domes (hittable)

local function isFiniteVector(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function flat(v: Vector3, fallback: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else fallback
end

-- The mech `player` pilots, if it can act (not destroyed, not stunned).
local function activeMech(player: Player): Model?
	local mech = DamageService.PilotedMech(player)
	if not mech or mech:GetAttribute("Destroyed") or MechKit.IsStunned(mech) then
		return nil
	end
	return mech
end

--------------------------------------------------------------------------------
-- Specials
--------------------------------------------------------------------------------
local Abilities = {}
local context = {
	Kit = KitConfig,
	MechKit = MechKit,
	MechBuilder = MechBuilder,
	DamageService = DamageService,
	Combat = MechCombat,
	Status = StatusService,
	Remotes = MechRemotes,
	EffectsFolder = effectsFolder,
	DomesFolder = domesFolder,
	Abilities = Abilities,
}
for _, module in script.Parent:WaitForChild("Abilities"):GetChildren() do
	if module:IsA("ModuleScript") then
		Abilities[module.Name] = require(module)
	end
end
for _, ability in Abilities do
	ability.Init(context)
end

MechRemotes.Ability.OnServerEvent:Connect(function(player: Player, action, payload)
	if typeof(action) ~= "string" then
		return
	end
	local mech = activeMech(player)
	if not mech then
		return
	end
	local special = MechKit.Read(mech).Special
	local ability = Abilities[special]
	if not ability then
		return
	end
	if action == "Activate" then
		local now = MechKit.Now()
		if now < (mech:GetAttribute("SpecialReadyAt") or 0) - 0.15 then
			return -- still cooling down (small allowance for clock drift)
		end
		if ability.Activate(player, mech, payload) then
			mech:SetAttribute("SpecialReadyAt", now + KitConfig[special].Cooldown * MechKit.Scale(mech).SpecialCooldown)
		end
	elseif ability.Action then
		ability.Action(player, mech, action, payload)
	end
end)

--------------------------------------------------------------------------------
-- Melee
--------------------------------------------------------------------------------
local P = MechConfig.Mech.Punch
local Sword = KitConfig.Sword
local Impact = KitConfig.Impact

-- [player] = { [profile] = os.clock() of the last accepted one }
local lastMelee: { [Player]: { [string]: number } } = {}
-- Dash slashes hit each target once per dash: [player] = { [target] = os.clock() }
local slashed: { [Player]: { [Instance]: number } } = {}

local PROFILES = {
	Punch = { interval = P.Cooldown * P.CooldownTolerance },
	Swing = { interval = Sword.SwingInterval * 0.75 },
	DashSlash = { interval = 0.08 },
	Impact = { interval = Impact.RateLimit },
}

local function allowed(profile: string, loadout, mounts): boolean
	if profile == "Punch" then
		return mounts.Punch
	elseif profile == "Swing" or profile == "DashSlash" then
		return loadout.Weapon == "Sword"
	elseif profile == "Impact" then
		return loadout.Movement == "Impact"
	end
	return false
end

local function boxAhead(origin: Vector3, look: Vector3, rise: number, reach: number, width: number, height: number, drop: number)
	local center = origin + look * (reach * 0.5) + Vector3.new(0, rise - drop, 0)
	return CFrame.lookAt(center, center + look), Vector3.new(width, height, reach)
end

MechRemotes.Melee.OnServerEvent:Connect(function(player: Player, profile, origin, direction, speed)
	if typeof(profile) ~= "string" or not PROFILES[profile] then
		return
	end
	if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return
	end
	if not isFiniteVector(origin) or not isFiniteVector(direction) or direction.Magnitude < 0.5 then
		return
	end
	local mech = activeMech(player)
	local root = mech and mech.PrimaryPart
	if not mech or not root then
		return
	end
	local loadout = MechKit.Read(mech)
	if not allowed(profile, loadout, MechKit.Mounts(loadout)) then
		return
	end
	if (origin - root.Position).Magnitude > DamageService.Slack(player, root, P.OriginTolerance) then
		return
	end
	local now = os.clock()
	local times = lastMelee[player]
	if not times then
		times = {}
		lastMelee[player] = times
	end
	if times[profile] and now - times[profile] < PROFILES[profile].interval then
		return
	end
	times[profile] = now

	direction = direction.Unit
	local look = flat(direction, root.CFrame.LookVector)
	local rise = math.clamp(direction.Y, -0.7, 0.5)
	local exclude = { mech }
	if player.Character then
		table.insert(exclude, player.Character)
	end

	local targets
	local opts
	local wallHit -- { box, size } for strong attacks that break building walls
	if profile == "Punch" then
		mech:SetAttribute("Punch", (mech:GetAttribute("Punch") or 0) + 1) -- other clients animate it
		local box, size = boxAhead(origin, look, rise * P.Reach * 0.5, P.Reach, P.Width, P.Height, P.Drop)
		targets = MechCombat.CollectBox(box, size, exclude)
		wallHit = { box, size }
		opts = {
			mechDamage = P.MechDamage,
			pilotDamage = P.PilotDamage,
			mechZone = "Auto",
			knockback = P.Knockback,
			knockbackUp = P.KnockbackUp,
			mechKnockbackMultiplier = P.MechKnockbackMultiplier,
		}
	elseif profile == "Swing" then
		mech:SetAttribute("Swing", (mech:GetAttribute("Swing") or 0) + 1)
		local box, size = boxAhead(origin, look, rise * Sword.Reach * 0.5, Sword.Reach, Sword.Width, Sword.Height, Sword.Drop)
		targets = MechCombat.CollectBox(box, size, exclude)
		wallHit = { box, size }
		opts = {
			mechDamage = Sword.MechDamage,
			pilotDamage = Sword.PilotDamage,
			mechZone = "Auto",
			knockback = Sword.Knockback,
			knockbackUp = Sword.KnockbackUp,
		}
	elseif profile == "DashSlash" then
		local D = Sword.DashSlash
		targets = MechCombat.CollectBox(
			CFrame.new(origin - Vector3.new(0, Sword.Drop, 0)),
			Vector3.new(D.Radius * 2, D.Height, D.Radius * 2),
			exclude
		)
		local hitBefore = slashed[player]
		if not hitBefore then
			hitBefore = {}
			slashed[player] = hitBefore
		end
		for target in targets do
			if hitBefore[target] and now - hitBefore[target] < 0.6 then
				targets[target] = nil
			else
				hitBefore[target] = now
			end
		end
		opts = { mechDamage = D.MechDamage, pilotDamage = D.PilotDamage, mechZone = "Auto", knockback = 30, knockbackUp = 10 }
	else -- Impact
		local dashSpeed = MechKit.BuildConfig(loadout).Dash.Speed
		local s = if typeof(speed) == "number" and speed == speed then math.clamp(speed, 0, dashSpeed * 1.4) else dashSpeed
		local factor = math.clamp(s / dashSpeed, Impact.MinSpeedFactor, 1)
		local box, size = boxAhead(origin, look, 0, Impact.ProbeDistance + 6, Impact.Width, Impact.Height, P.Drop)
		targets = MechCombat.CollectBox(box, size, exclude)
		opts = {
			mechDamage = Impact.MechDamage * factor,
			pilotDamage = Impact.PilotDamage,
			knockback = Impact.Knockback * factor,
			knockbackUp = Impact.KnockbackUp,
			mechKnockbackMultiplier = 0.6,
		}
	end
	opts.melee = true
	-- Stars: weapon stars boost punches / slashes, movement stars boost rams.
	local scale = MechKit.Scale(mech)
	local multiplier = if profile == "Impact" then scale.Movement else scale.Damage
	opts.mechDamage = (opts.mechDamage or 0) * multiplier
	opts.pilotDamage = (opts.pilotDamage or 0) * multiplier
	-- Punches and slashes smash building walls in front of you.
	if wallHit then
		DamageService.DamageWallsInBox(wallHit[1], wallHit[2], opts.mechDamage * (MechConfig.Mech.WallDamageMultiplier or 2))
	end

	local connected = false
	for target, part in targets do
		if MechCombat.Clear(origin, target, part) then
			local toTarget = MechCombat.TargetPosition(target, part) - origin
			opts.direction = flat(toTarget, look)
			if MechCombat.Strike(player, target, part, opts) then
				connected = true
			end
		end
	end
	if connected then
		MechRemotes.Melee:FireClient(player, profile)
	end
end)

--------------------------------------------------------------------------------
-- Barrier Shield
--------------------------------------------------------------------------------
local function barrierPart(mech: Model): BasePart?
	local part = mech:FindFirstChild("Barrier", true)
	return if part and part:IsA("BasePart") then part else nil
end

local function setBarrier(mech: Model, up: boolean)
	if mech:GetAttribute("BarrierUp") ~= up then
		mech:SetAttribute("BarrierUp", up)
	end
	if not up then
		mech:SetAttribute("BarrierHitAt", os.clock()) -- regen waits from lowering, too
	end
	local part = barrierPart(mech)
	if part and part.CanQuery ~= up then
		part.CanQuery = up
	end
end

MechRemotes.Barrier.OnServerEvent:Connect(function(player: Player, up)
	local mech = DamageService.PilotedMech(player)
	if not mech or typeof(up) ~= "boolean" or MechKit.Read(mech).Defense ~= "Barrier" then
		return
	end
	if up then
		local locked = (mech:GetAttribute("BarrierLockUntil") or 0) > MechKit.Now()
		if MechKit.IsStunned(mech) or locked or (mech:GetAttribute("BarrierHealth") or 0) <= 0 then
			return
		end
	end
	setBarrier(mech, up)
end)

--------------------------------------------------------------------------------
-- Parry (Arc Blade)
--------------------------------------------------------------------------------
local lastParry: { [Player]: number } = {}
MechRemotes.Parry.OnServerEvent:Connect(function(player: Player)
	local mech = activeMech(player)
	if not mech or MechKit.Read(mech).Weapon ~= "Sword" then
		return
	end
	local now = os.clock()
	if lastParry[player] and now - lastParry[player] < Sword.Parry.Cooldown * 0.8 then
		return
	end
	lastParry[player] = now
	mech:SetAttribute("ParryUntil", MechKit.Now() + Sword.Parry.Window + 0.1)
end)

-- Building wall pieces bursting apart (clients draw the chunks).
DamageService.OnWallBroken = function(part: BasePart)
	MechRemotes.Effect:FireAllClients("WallBreak", { cframe = part.CFrame, size = part.Size, color = part.Color })
end

-- A parried bullet: the shooter takes ReflectMultiplier of it, and everyone sees it bounce.
local lastDeflectEffect: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
DamageService.OnDeflect = function(defender: Model, attacker: Player?, damage: number, direction: Vector3)
	local root = defender.PrimaryPart
	if not root then
		return
	end
	local from = root.Position + Vector3.new(0, 4, 0) + root.CFrame.LookVector * 6
	local owner = DamageService.PilotOf(defender)
	local body = if attacker then MechCombat.BodyOf(attacker) else nil
	local to = from - direction * 60
	if body and damage > 0 then
		local result
		if body:GetAttribute("IsMech") then
			result = DamageService.DamageMech(owner, body, "Body", damage, nil)
		else
			local humanoid = body:FindFirstChildOfClass("Humanoid")
			local seat = humanoid and humanoid.SeatPart
			if humanoid and humanoid.Health > 0 and not (seat and seat:GetAttribute("MechSeat")) then
				local dealt = math.floor(damage + 0.5)
				humanoid:TakeDamage(dealt)
				result = { damage = dealt, zone = "Deflect", killed = humanoid.Health <= 0, humanoid = humanoid }
			end
		end
		if result then
			result.zone = "Deflect"
			MechCombat.Confirm(owner, result)
		end
		local bodyRoot = body.PrimaryPart or body:FindFirstChild("HumanoidRootPart")
		if bodyRoot and bodyRoot:IsA("BasePart") then
			to = bodyRoot.Position
		end
	end
	-- Throttle the visual (a minigun deflects 20 bolts a second).
	local now = os.clock()
	if not lastDeflectEffect[defender] or now - lastDeflectEffect[defender] > 0.06 then
		lastDeflectEffect[defender] = now
		MechRemotes.Effect:FireAllClients("Deflect", { from = from, to = to, stars = defender:GetAttribute("KitWeaponStars") or 1 })
	end
end

--------------------------------------------------------------------------------
-- Blink flash relay
--------------------------------------------------------------------------------
local lastBlink: { [Player]: number } = {}
MechRemotes.Effect.OnServerEvent:Connect(function(player: Player, kind, from, to)
	if kind ~= "Blink" or typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" then
		return
	end
	if not isFiniteVector(from) or not isFiniteVector(to) then
		return
	end
	local mech = DamageService.PilotedMech(player)
	local root = mech and mech.PrimaryPart
	if not root or MechKit.Read(mech).Movement ~= "Blink" then
		return
	end
	-- (Movement stars stretch the blink, up to ~1.6x.)
	if (from - to).Magnitude > KitConfig.Blink.Distance * 1.7 + 8 or (to - root.Position).Magnitude > 60 then
		return
	end
	local now = os.clock()
	if lastBlink[player] and now - lastBlink[player] < 0.15 then
		return
	end
	lastBlink[player] = now
	for _, other in Players:GetPlayers() do
		if other ~= player then
			MechRemotes.Effect:FireClient(other, "Blink", { from = from, to = to, stars = mech:GetAttribute("KitMovementStars") or 1 })
		end
	end
end)

--------------------------------------------------------------------------------
-- Loops: electric field, barrier upkeep, scorch dash fire
--------------------------------------------------------------------------------
local E = KitConfig.Electrified
local B = KitConfig.Barrier
local F = KitConfig.FireTrail

local function pilotCharacter(mech: Model): Model?
	local pilot = DamageService.PilotOf(mech)
	return pilot and pilot.Character
end

local electricTimer = 0
local barrierTimer = 0
local patchTimer = 0
local lastPatch: { [Model]: Vector3 } = {}
local patches: { [BasePart]: { owner: Player?, mech: Model } } = {}

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.RespectCanCollide = true

local trailUntil: { [Model]: number } = {}

-- A fire patch on the ground under `position`, its long side across `direction`.
local function dropPatch(mech: Model, position: Vector3, direction: Vector3)
	groundParams.FilterDescendantsInstances = { mechsFolder, effectsFolder, domesFolder }
	local result = Workspace:Raycast(position, Vector3.new(0, -40, 0), groundParams)
	if not result then
		return
	end
	local patch = Instance.new("Part")
	patch.Name = "FirePatch"
	patch.Size = Vector3.new(F.PatchSize.X, 0.4, F.PatchSize.Z)
	local ground = result.Position + Vector3.new(0, 0.2, 0)
	patch.CFrame = CFrame.lookAt(ground, ground + direction)
	patch.Anchored = true
	patch.CanCollide = false
	patch.CanQuery = false
	patch.CanTouch = false
	patch.CastShadow = false
	patch.Material = Enum.Material.Neon
	patch.Color = Color3.fromRGB(255, 110, 30)
	patch.Transparency = 0.55
	local fire = Instance.new("ParticleEmitter")
	fire.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(255, 60, 20))
	fire.LightEmission = 0.9
	fire.Rate = 45
	fire.Lifetime = NumberRange.new(0.4, 0.8)
	fire.Speed = NumberRange.new(3, 7)
	fire.Acceleration = Vector3.new(0, 10, 0)
	fire.SpreadAngle = Vector2.new(25, 25)
	fire.Size = NumberSequence.new(2.4, 0)
	fire.Transparency = NumberSequence.new(0.2, 1)
	fire.EmissionDirection = Enum.NormalId.Top
	fire.Shape = Enum.ParticleEmitterShape.Box
	fire.Parent = patch
	patch.Parent = effectsFolder
	patches[patch] = { owner = DamageService.PilotOf(mech), mech = mech, power = MechKit.Scale(mech).Movement }
	task.delay(F.Lifetime, function()
		patches[patch] = nil
		patch:Destroy()
	end)
end

RunService.Heartbeat:Connect(function(dt)
	electricTimer += dt
	barrierTimer += dt
	patchTimer += dt
	local now = MechKit.Now()

	for _, mech in mechsFolder:GetChildren() do
		if not mech:IsA("Model") or not mech:GetAttribute("IsMech") or mech:GetAttribute("Destroyed") then
			continue
		end
		local loadout = MechKit.Read(mech)
		local stunned = MechKit.IsStunned(mech)
		local root = mech.PrimaryPart

		-- Scorch Dash: drop fire along the dash path (and for a moment after it).
		if loadout.Movement == "FireTrail" and root then
			if mech:GetAttribute("MoveState") == "Dashing" and not stunned then
				trailUntil[mech] = os.clock() + F.TrailAfterDash
			end
			if (trailUntil[mech] or 0) > os.clock() and not stunned then
				local last = lastPatch[mech]
				local moved = if last then root.Position - last else Vector3.zero
				if not last or moved.Magnitude >= F.PatchSpacing then
					local velocity = root.AssemblyLinearVelocity
					local heading = Vector3.new(velocity.X, 0, velocity.Z)
					if heading.Magnitude < 1 then
						heading = Vector3.new(moved.X, 0, moved.Z)
					end
					if heading.Magnitude < 0.1 then
						heading = root.CFrame.LookVector
					end
					lastPatch[mech] = root.Position
					dropPatch(mech, root.Position, heading.Unit)
				end
			else
				lastPatch[mech] = nil
				trailUntil[mech] = nil
			end
		end

		-- Electrified hull: shock and shove whatever's touching.
		if loadout.Defense == "Electrified" then
			local hull = mech:FindFirstChild("Hull")
			local light = hull and hull:FindFirstChild("ElectricField")
			if light and light:IsA("ParticleEmitter") and light.Enabled == stunned then
				light.Enabled = not stunned
			end
			if electricTimer >= E.TickInterval and not stunned and hull and hull:IsA("BasePart") and root then
				local center = hull.Position - Vector3.new(0, E.FieldDrop, 0)
				local exclude = { mech }
				local pilotChar = pilotCharacter(mech)
				if pilotChar then
					table.insert(exclude, pilotChar)
				end
				local owner = DamageService.PilotOf(mech)
				local power = MechKit.Scale(mech).Defense
				for target, part in MechCombat.CollectBox(CFrame.new(center) * root.CFrame.Rotation, E.FieldSize, exclude) do
					local away = MechCombat.TargetPosition(target, part) - center
					MechCombat.Strike(owner, target, part, {
						mechDamage = E.MechDamage * power,
						pilotDamage = E.PilotDamage * power,
						direction = flat(away, root.CFrame.LookVector),
						knockback = E.Knockback,
						knockbackUp = E.KnockbackUp,
						mechKnockbackMultiplier = 0.6,
					})
				end
			end
		end

		-- Barrier: break, lockout, regen; keep the part in step with BarrierUp.
		if loadout.Defense == "Barrier" and barrierTimer >= 0.1 then
			local health = mech:GetAttribute("BarrierHealth") or 0
			local up = mech:GetAttribute("BarrierUp") == true
			if up and (health <= 0 or stunned) then
				up = false
				if health <= 0 then
					mech:SetAttribute("BarrierLockUntil", now + B.BreakLockout)
					MechRemotes.Effect:FireAllClients("BarrierBreak", { mech = mech })
				end
			end
			setBarrier(mech, up)
			local hitAt = mech:GetAttribute("BarrierHitAt") or 0
			local locked = (mech:GetAttribute("BarrierLockUntil") or 0) > now
			local maxHealth = mech:GetAttribute("BarrierMax") or B.Health
			if not locked and health < maxHealth and os.clock() - hitAt >= B.RegenDelay then
				local regen = B.RegenRate * MechKit.Scale(mech).Defense
				mech:SetAttribute("BarrierHealth", math.min(maxHealth, health + regen * barrierTimer))
			end
		end
	end

	if electricTimer >= E.TickInterval then
		electricTimer = 0
	end
	if barrierTimer >= 0.1 then
		barrierTimer = 0
	end

	-- Fire patches set things on fire (not their owner).
	if patchTimer >= KitConfig.Status.BurnTickInterval then
		patchTimer = 0
		for patch, info in patches do
			if not patch.Parent then
				patches[patch] = nil
				continue
			end
			local exclude: { Instance } = { info.mech }
			local ownerChar = info.owner and info.owner.Character
			if ownerChar then
				table.insert(exclude, ownerChar)
			end
			local box = patch.CFrame * CFrame.new(0, F.PatchSize.Y / 2, 0)
			for target in MechCombat.CollectBox(box, F.PatchSize, exclude) do
				StatusService.Burn(target, info.owner, F.BurnDuration, F.MechDps * info.power, F.PilotDps * info.power)
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	lastMelee[player] = nil
	slashed[player] = nil
	lastParry[player] = nil
	lastBlink[player] = nil
end)

mechsFolder.ChildRemoved:Connect(function(mech)
	lastPatch[mech :: any] = nil
	trailUntil[mech :: any] = nil
end)
