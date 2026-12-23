--[[
	Creeps
	Type:     ModuleScript
	Location: ServerScriptService > Match > Creeps

	Grunts: farmable AI soldiers. When one sees a pilot or mech it closes to its
	FireRange and shoots slow, dodgeable bolts (Projectiles). Kill one and it drops its
	Bounty in scrap.

	Types (MatchConfig.Creeps.Types):
	  * Rifle  - the basic grunt: short bursts.
	  * Heavy  - double health, assault rifle: long fast bursts. HeavyChance per spawn,
	             and at least one in every HeavyEvery spawns.
	  * Rocket - battle only: slow rockets that splash, hit mechs hard and stun them.
	             Prefers mechs as targets.

	Population (the director, every 0.5s): each participant has a share of grunts,
	PerParticipant x (1 + carried scrap / ScrapPerStep) x (BattleMultiplier in battle),
	refilled at the same multiple of the base rate. While the participant is out in the
	field, their share spawns as HUNTERS: somewhere SpawnDistance away from them that no
	player can see (inside a building, round a corner), then runs over to them along a
	path. Shares of participants in their base (or out of the match) spawn as patrols at
	hidden building doors and wander the street outside.
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))
local Economy = require(script.Parent:WaitForChild("Economy"))

local C = MatchConfig.Creeps
local THINK = 0.2
local DIRECT = 0.5

local Creeps = {}

-- `position`: where they stand (door spots are already at standing height; the rest
-- are on the floor and get `lift`). `exit`: the street outside a door.
type Spot = { position: Vector3, exit: Vector3?, lift: number? }

local api
local spots: { Spot } = {}
local creeps = {}
local shares: { [number]: { nextSpawn: number, pending: number } } = {}
local sinceHeavy = 0
local running = false
local folder: Folder?
local connection: RBXScriptConnection?
local rng = Random.new()

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

local viewParams = RaycastParams.new()
viewParams.FilterType = Enum.RaycastFilterType.Exclude

local function getFolder(): Folder
	if not folder or not folder.Parent then
		folder = Instance.new("Folder")
		folder.Name = "Creeps"
		folder.Parent = Workspace
	end
	return folder :: Folder
end

local function stat(def, key: string)
	local value = def[key]
	if value == nil then
		return C[key]
	end
	return value
end

--------------------------------------------------------------------------------
-- Bodies
--------------------------------------------------------------------------------
local function weld(part: BasePart, to: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = to
	w.Part1 = part
	w.Parent = part
end

local function prop(model: Model, to: BasePart, name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = to.CFrame * offset
	p.Color = color
	p.Material = material or Enum.Material.Metal
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	weld(p, to)
	p.Parent = model
	return p
end

local function makeBody(kind: string, def): Model?
	local description = Instance.new("HumanoidDescription")
	local body = def.Body
	local dark = body:Lerp(Color3.new(0, 0, 0), 0.25)
	description.HeadColor = Color3.fromRGB(60, 62, 56)
	description.TorsoColor = body
	description.LeftArmColor = body
	description.RightArmColor = body
	description.LeftLegColor = dark
	description.RightLegColor = dark
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model then
		warn("[Creeps] couldn't build a grunt:", model)
		return nil
	end
	local head = model:FindFirstChild("Head") :: BasePart?
	local torso = model:FindFirstChild("UpperTorso") :: BasePart?
	if head then
		prop(model, head, "Visor", Vector3.new(1.1, 0.25, 0.3), CFrame.new(0, 0.1, -0.55), def.Color, Enum.Material.Neon)
	end
	-- Gear only: the weapon itself is drawn and held by every client's
	-- CharacterAnimator (from the Weapon attribute), animated with the body.
	if torso and kind == "Heavy" then
		prop(model, torso, "Armor", Vector3.new(2.15, 1.5, 1.15), CFrame.new(0, 0.05, 0), dark)
		prop(model, torso, "Pauldron", Vector3.new(0.7, 0.35, 1.2), CFrame.new(1.05, 0.75, 0), dark)
	elseif torso and kind == "Rocket" then
		prop(model, torso, "Backpack", Vector3.new(1.4, 1.3, 0.6), CFrame.new(0, 0.1, 0.8), Color3.fromRGB(70, 74, 62))
		for _, x in { -0.35, 0.35 } do
			prop(model, torso, "SpareRocket", Vector3.new(0.35, 1.2, 0.35), CFrame.new(x, 0.5, 0.85), def.Color, Enum.Material.Neon)
		end
	end
	if def.Scale and def.Scale ~= 1 then
		model:ScaleTo(def.Scale)
	end
	return model
end

--------------------------------------------------------------------------------
-- Where grunts can appear
--------------------------------------------------------------------------------
-- Players' eyes: on foot, their head; in a mech, up in the cockpit.
local function playerEyes(): { Vector3 }
	local eyes = {}
	for _, p in api.Participants() do
		if p.player and not p.eliminated then
			local where = api.Position(p)
			if where then
				table.insert(eyes, where + Vector3.new(0, if api.Piloting(p) then 10 else 2, 0))
			end
		end
	end
	return eyes
end

local function everyone(): { Vector3 }
	local list = {}
	for _, p in api.Participants() do
		if not p.eliminated then
			local where = api.Position(p)
			if where then
				table.insert(list, where)
			end
		end
	end
	return list
end

-- Could a player at `eye` see a grunt standing at `point`? Looks through glass and
-- anything see-through (windows, smoke) rather than counting it as cover.
local function canSee(eye: Vector3, point: Vector3): boolean
	local target = point + Vector3.new(0, 3, 0)
	if (target - eye).Magnitude > C.VisibilityRange then
		return false
	end
	local exclude: { Instance } = { getFolder() }
	for _, name in { "Scrap", "Mechs", "MechEffects" } do
		local f = Workspace:FindFirstChild(name)
		if f then
			table.insert(exclude, f)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	local from = eye
	for _ = 1, 4 do
		viewParams.FilterDescendantsInstances = exclude
		local hit = Workspace:Raycast(from, target - from, viewParams)
		if not hit then
			return true
		end
		local part = hit.Instance
		if part:IsA("BasePart") and (part.Transparency > 0.2 or not part.CanCollide) then
			table.insert(exclude, part) -- see-through: keep looking
			from = hit.Position
		else
			return false
		end
	end
	return false
end

-- A hidden spot `SpawnDistance` from `center` (nil: anywhere hidden), away from everyone.
local function pickSpot(center: Vector3?): Spot?
	if #spots == 0 then
		return nil
	end
	local eyes = playerEyes()
	local people = everyone()
	local range = C.SpawnDistance
	local fallback: Spot? = nil
	for _ = 1, 40 do
		local spot = spots[rng:NextInteger(1, #spots)]
		local p = spot.position
		local ok = true
		for _, person in people do
			if (person - p).Magnitude < C.MinDistanceFromAnyone then
				ok = false
				break
			end
		end
		if ok then
			for _, eye in eyes do
				if canSee(eye, p) then
					ok = false
					break
				end
			end
		end
		if ok then
			if not center then
				return spot
			end
			local d = Vector3.new(p.X - center.X, 0, p.Z - center.Z).Magnitude
			if d >= range.Min and d <= range.Max then
				return spot
			end
			-- Hidden but out of the band: keep the closest-to-band one just in case.
			if d >= range.Min * 0.6 and not fallback then
				fallback = spot
			end
		end
	end
	return fallback
end

--------------------------------------------------------------------------------
-- Spawning
--------------------------------------------------------------------------------
local function rollKind(): string
	local kind
	if sinceHeavy >= C.HeavyEvery - 1 then
		kind = "Heavy" -- at least one in every HeavyEvery
	else
		local roll = rng:NextNumber()
		if roll < C.HeavyChance then
			kind = "Heavy"
		elseif api.Phase() == "Battle" and roll < C.HeavyChance + C.RocketChance then
			kind = "Rocket"
		else
			kind = "Rifle"
		end
	end
	sinceHeavy = if kind == "Heavy" then 0 else sinceHeavy + 1
	return kind
end

local function aliveCount(): number
	local n = 0
	for _ in creeps do
		n += 1
	end
	return n
end

local function owned(slot: number): number
	local n = 0
	for _, creep in creeps do
		if creep.owner == slot then
			n += 1
		end
	end
	return n
end

-- Multiplier on a participant's share: carried scrap x phase.
local function shareMultiplier(p): number
	local scrap = math.min(1 + (p.carried or 0) / C.ScrapPerStep, C.MaxScrapMultiplier)
	local phase = if api.Phase() == "Battle" then C.BattleMultiplier else 1
	return scrap * phase
end

local function gapFor(p): number
	return C.RespawnTime / (C.PerParticipant * shareMultiplier(p))
end

-- Is this participant out in the field (alive, not in their base)?
local function inField(p): Vector3?
	if p.eliminated then
		return nil
	end
	local where = api.Position(p)
	if not where or api.InBase(p, where) then
		return nil
	end
	return where
end

local function spawnCreep(p)
	if not running then
		return false
	end
	local hunted = inField(p)
	local spot = pickSpot(hunted)
	if not spot then
		return false
	end
	local kind = rollKind()
	local def = C.Types[kind]
	local model = makeBody(kind, def) -- yields (builds the rig)
	if not model then
		return false
	end
	if not running then
		model:Destroy()
		return false
	end
	model.Name = "Grunt"
	model:SetAttribute("GruntType", kind)
	-- For CharacterAnimator (every client): what they hold, whether it's up, shots.
	model:SetAttribute("Weapon", if kind == "Rocket" then "Launcher" else "Rifle")
	model:SetAttribute("Aiming", false)
	model:SetAttribute("AimPitch", 0)
	model:SetAttribute("Shots", 0)
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = if kind == "Heavy" then "Heavy Grunt" elseif kind == "Rocket" then "Rocket Grunt" else "Grunt"
	humanoid.MaxHealth = def.Health
	humanoid.Health = def.Health
	humanoid.WalkSpeed = if hunted then math.max(def.WalkSpeed, C.HunterWalkSpeed) else def.WalkSpeed
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	local face = spot.exit or hunted or spot.position + Vector3.new(0, 0, -1)
	local standAt = spot.position + Vector3.new(0, spot.lift or 0, 0)
	local lookAt = Vector3.new(face.X, standAt.Y, face.Z)
	model:PivotTo(if (lookAt - standAt).Magnitude > 0.1 then CFrame.lookAt(standAt, lookAt) else CFrame.new(standAt))
	-- Stream the whole body in and out at once (CharacterAnimator needs every joint).
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model.Parent = getFolder()
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	-- Turning to face a target while standing and shooting: a constraint (smooth), not
	-- CFrame snaps. Off while walking (the Humanoid turns itself then).
	local attachment = Instance.new("Attachment")
	attachment.Parent = root
	local aim = Instance.new("AlignOrientation")
	aim.Name = "Aim"
	aim.Mode = Enum.OrientationAlignmentMode.OneAttachment
	aim.Attachment0 = attachment
	aim.MaxTorque = math.huge
	aim.Responsiveness = 15
	aim.Enabled = false
	aim.Parent = root

	local now = os.clock()
	local creep = {
		model = model,
		humanoid = humanoid,
		root = root,
		aim = aim,
		kind = kind,
		def = def,
		owner = p.slot,
		hunting = if hunted then p else nil,
		home = spot.exit or spot.position,
		nextWander = now + 2.5, -- walk out of the door first
		nextShot = 0,
		burstLeft = def.BurstCount,
		nextEye = now + rng:NextNumber(2, 5),
		eyeUntil = 0,
		repathAt = now + rng:NextNumber(0, 0.5),
		lastPosition = root.Position,
		stuckSince = now,
	}
	creeps[model] = creep
	if not hunted then
		humanoid:MoveTo(creep.home)
	end
	humanoid.Died:Connect(function()
		creeps[model] = nil
		if running then
			Economy.Drop(root.Position, def.Bounty, if def.Bounty > 25 then 3 else 2, 3)
			-- Killing your share's grunts buys you a little time before the next one.
			local share = shares[p.slot]
			if share then
				share.nextSpawn = math.max(share.nextSpawn, os.clock() + gapFor(p))
			end
		end
		task.delay(2, function()
			model:Destroy()
		end)
	end)
	return true
end

--------------------------------------------------------------------------------
-- Moving
--------------------------------------------------------------------------------
local function computePath(creep, goal: Vector3)
	if creep.pathing then
		return
	end
	creep.pathing = true
	local from = creep.root.Position
	task.spawn(function()
		local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, WaypointSpacing = 6 })
		local ok = pcall(function()
			path:ComputeAsync(from, goal)
		end)
		creep.pathing = false
		if not creeps[creep.model] then
			return
		end
		if ok and path.Status == Enum.PathStatus.Success then
			creep.waypoints = path:GetWaypoints()
			creep.waypoint = 2
		else
			creep.waypoints = nil
			creep.humanoid:MoveTo(goal) -- no path: head straight there and hope
		end
		creep.pathGoal = goal
	end)
end

-- Run along a path to `goal`, re-planning as it moves (and when stuck).
local function travel(creep, goal: Vector3, t: number)
	local root = creep.root
	if (root.Position - creep.lastPosition).Magnitude > 1.5 then
		creep.lastPosition = root.Position
		creep.stuckSince = t
	elseif t - creep.stuckSince > 2 then
		creep.stuckSince = t
		creep.humanoid.Jump = true
		creep.waypoints = nil
		creep.repathAt = 0
	end
	local moved = creep.pathGoal == nil or (goal - creep.pathGoal).Magnitude > 15
	if t >= creep.repathAt and (moved or not creep.waypoints) then
		creep.repathAt = t + C.RepathInterval
		computePath(creep, goal)
	end
	local waypoints = creep.waypoints
	if not waypoints then
		return
	end
	local waypoint = waypoints[creep.waypoint]
	while waypoint do
		local flat = Vector3.new(waypoint.Position.X - root.Position.X, 0, waypoint.Position.Z - root.Position.Z)
		if flat.Magnitude > 4 then
			break
		end
		creep.waypoint += 1
		waypoint = waypoints[creep.waypoint]
	end
	if not waypoint then
		creep.waypoints = nil -- arrived; re-plan next time if they've moved on
		return
	end
	if waypoint.Action == Enum.PathWaypointAction.Jump then
		creep.humanoid.Jump = true
	end
	creep.humanoid:MoveTo(waypoint.Position)
end

local function standDown(creep)
	if creep.aim.Enabled then
		creep.aim.Enabled = false
		creep.humanoid.AutoRotate = true
	end
end

--------------------------------------------------------------------------------
-- Fighting
--------------------------------------------------------------------------------
local function fire(creep, aimAt: Vector3)
	if not creeps[creep.model] or creep.humanoid.Health <= 0 then
		return
	end
	local def = creep.def
	-- Roughly where the held weapon's muzzle is: clients draw the rifle across the chest
	-- (CharacterAnimator) and the launcher on the right shoulder.
	local root = creep.root.CFrame
	local scale = def.Scale or 1
	local chest = root.Position + root.UpVector * 1.6 * scale
	local flat = Vector3.new(aimAt.X - chest.X, 0, aimAt.Z - chest.Z)
	local look = if flat.Magnitude > 0.1 then flat.Unit else root.LookVector
	local right = look:Cross(Vector3.yAxis)
	local origin = if creep.kind == "Rocket"
		then chest + right * 0.6 * scale + Vector3.yAxis * 0.5 * scale + look * 2.2 * scale
		else chest + right * 0.4 * scale - Vector3.yAxis * 0.3 * scale + look * 2.4 * scale
	creep.model:SetAttribute("Shots", (creep.model:GetAttribute("Shots") or 0) + 1)
	local spreadDeg = stat(def, "Spread")
	local spread = CFrame.Angles(math.rad(rng:NextNumber(-spreadDeg, spreadDeg)), math.rad(rng:NextNumber(-spreadDeg, spreadDeg)), 0)
	local direction = (CFrame.lookAt(origin, aimAt) * spread).LookVector
	local spec: any = {
		origin = origin + direction * 0.5,
		direction = direction,
		speed = def.BoltSpeed,
		range = def.FireRange + 30,
		pilotDamage = def.PilotDamage,
		mechDamage = def.MechDamage,
		ignore = { getFolder() },
		color = def.Color,
		width = 0.35,
	}
	if def.SplashRadius then
		spec.splash = { radius = def.SplashRadius, factor = def.SplashFactor, mechStun = def.MechStun }
		spec.width = 0.8
		spec.length = 2.4
	end
	Projectiles.Fire(spec)
end

-- Eye burst: one bolt from an eye (alternating), at where the target is right now.
local function eyeBolt(creep, target, side: number)
	if not creeps[creep.model] or creep.humanoid.Health <= 0 then
		return
	end
	local head = creep.model:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local E = C.EyeBurst
	local aimPart = target.model and target.model.PrimaryPart
	local aimAt = if aimPart and aimPart.Parent then aimPart.Position else target.position
	local hc = head.CFrame
	local origin = hc.Position + hc.LookVector * 0.7 + hc.RightVector * 0.22 * side + hc.UpVector * 0.1
	local spread = CFrame.Angles(math.rad(rng:NextNumber(-E.Spread, E.Spread)), math.rad(rng:NextNumber(-E.Spread, E.Spread)), 0)
	local direction = (CFrame.lookAt(origin, aimAt) * spread).LookVector
	Projectiles.Fire({
		origin = origin + direction * 0.3,
		direction = direction,
		speed = E.BoltSpeed,
		range = E.Range + 30,
		pilotDamage = E.PilotDamage,
		mechDamage = E.MechDamage,
		ignore = { getFolder() },
		color = E.Color,
		width = 0.22,
		length = 3.5,
	})
end

-- Plant, lean in and fire a burst from the eyes; the gun waits until it's over.
local function eyeBurst(creep, target, flat: Vector3, t: number)
	local E = C.EyeBurst
	local duration = E.WindUp + E.Shots * E.Interval + E.Recover
	creep.nextEye = t + duration + rng:NextNumber(E.Cooldown.Min, E.Cooldown.Max)
	creep.eyeUntil = t + duration
	creep.nextShot = math.max(creep.nextShot, t + duration)
	creep.chasing = nil
	creep.model:SetAttribute("EyeBurst", Workspace:GetServerTimeNow())
	if flat.Magnitude > 0.1 then
		creep.humanoid.AutoRotate = false
		creep.aim.CFrame = CFrame.lookAt(Vector3.zero, flat)
		creep.aim.Enabled = true
		creep.humanoid:MoveTo(creep.root.Position + flat.Unit * E.Step)
	end
	for i = 0, E.Shots - 1 do
		task.delay(E.WindUp + i * E.Interval, eyeBolt, creep, target, if i % 2 == 0 then 1 else -1)
	end
end

local function think(creep, t: number)
	local def = creep.def
	local root = creep.root
	local head = creep.model:FindFirstChild("Head") :: BasePart?
	local eye = if head then head.Position else root.Position + Vector3.new(0, 1.5, 0)

	-- Best visible target (rocket grunts would rather hit a mech).
	local sight = stat(def, "SightRange")
	local best, bestDistance, bestScore = nil, math.huge, math.huge
	for _, target in api.Targets() do
		local distance = (target.position - eye).Magnitude
		local score = if def.PrefersMechs and target.isMech then distance * 0.6 else distance
		if distance < sight and score < bestScore then
			losParams.FilterDescendantsInstances = { getFolder(), target.model }
			if not Workspace:Raycast(eye, target.position - eye, losParams) then
				best, bestDistance, bestScore = target, distance, score
			end
		end
	end

	creep.model:SetAttribute("Aiming", best ~= nil)
	if best then
		local to = best.position - eye
		local pitch = math.deg(math.atan2(to.Y, Vector3.new(to.X, 0, to.Z).Magnitude))
		if math.abs(pitch - (creep.lastPitch or 0)) > 3 then
			creep.lastPitch = pitch
			creep.model:SetAttribute("AimPitch", math.floor(pitch + 0.5))
		end
	end
	-- Mid eye burst: it has already stepped in and is facing the target.
	if creep.eyeUntil > t then
		return
	end
	if not best then
		standDown(creep)
		creep.chasing = nil
		local hunted = creep.hunting
		if hunted then
			local where = inField(hunted)
			if where then
				creep.humanoid.WalkSpeed = math.max(def.WalkSpeed, C.HunterWalkSpeed)
				travel(creep, where, t)
				return
			end
			-- They made it home (or died): give up and patrol here.
			creep.hunting = nil
			creep.waypoints = nil
			creep.home = root.Position
			creep.humanoid.WalkSpeed = def.WalkSpeed
		end
		if t >= creep.nextWander then
			creep.nextWander = t + rng:NextNumber(3, 6)
			local offset = Vector3.new(rng:NextNumber(-14, 14), 0, rng:NextNumber(-14, 14))
			creep.humanoid:MoveTo(creep.home + offset)
		end
		return
	end

	creep.humanoid.WalkSpeed = def.WalkSpeed
	creep.waypoints = nil
	local flat = Vector3.new(best.position.X - root.Position.X, 0, best.position.Z - root.Position.Z)
	local E = C.EyeBurst
	if E and bestDistance <= E.Range and t >= creep.nextEye then
		eyeBurst(creep, best, flat, t)
		return
	end
	if bestDistance > def.FireRange * 0.8 then
		standDown(creep)
		if not creep.chasing or (creep.chasing - best.position).Magnitude > 6 then
			creep.chasing = best.position
			creep.humanoid:MoveTo(best.position)
		end
	else
		creep.chasing = nil
		creep.humanoid:Move(Vector3.zero)
		if flat.Magnitude > 0.1 then
			creep.humanoid.AutoRotate = false
			creep.aim.CFrame = CFrame.lookAt(Vector3.zero, flat)
			creep.aim.Enabled = true
		end
	end

	-- Shots due before the next think go out on their own timers, so fast weapons
	-- (the assault rifle) keep a steady rhythm between thinks.
	if bestDistance <= def.FireRange then
		if creep.nextShot < t then
			creep.nextShot = t
		end
		local aimAt = best.position
		local shots = 0
		while creep.nextShot < t + THINK and shots < 6 do
			shots += 1
			task.delay(creep.nextShot - t, fire, creep, aimAt)
			creep.burstLeft -= 1
			if creep.burstLeft <= 0 then
				creep.burstLeft = def.BurstCount
				creep.nextShot += def.BurstPause
			else
				creep.nextShot += def.ShotInterval
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Director
--------------------------------------------------------------------------------
-- Spawning yields (building the rig), so each one runs on its own thread; `pending`
-- counts the ones on the way so the director doesn't double up.
local function spawnFor(p, share)
	share.pending += 1
	task.spawn(function()
		local ok = spawnCreep(p)
		share.pending -= 1
		if not ok then
			share.nextSpawn = math.min(share.nextSpawn, os.clock() + 1) -- nowhere hidden right now
		end
	end)
end

local function direct(t: number)
	local total = aliveCount()
	for _, share in shares do
		total += share.pending
	end
	for slot, p in api.Participants() do
		local share = shares[slot]
		if not share then
			share = { nextSpawn = t, pending = 0 }
			shares[slot] = share
		end
		if total >= C.MaxAlive then
			return
		end
		local target = math.floor(C.PerParticipant * shareMultiplier(p) + 0.5)
		if owned(slot) + share.pending < target and t >= share.nextSpawn then
			total += 1
			share.nextSpawn = t + gapFor(p)
			spawnFor(p, share)
		end
	end
end

local function buildSpots(doors)
	table.clear(spots)
	for _, door in doors do
		table.insert(spots, { position = door.inside, exit = door.outside })
	end
	local layout = api.Layout()
	if layout then
		local ground = layout.townCenter.Y
		-- Ground-floor spots inside buildings (crystal spots), and the streets.
		for _, cf in layout.crystalSpots or {} do
			if cf.Position.Y - ground < 3 then
				table.insert(spots, { position = cf.Position, lift = 3 })
			end
		end
		for _, cf in layout.depositSpots or {} do
			table.insert(spots, { position = cf.Position, lift = 3 })
		end
	end
end

-- `buildingDoors` = MapBuilder layout.doors ({ inside, outside } per door).
function Creeps.Start(buildingDoors, matchApi)
	Creeps.Stop()
	api = matchApi
	running = true
	sinceHeavy = 0
	table.clear(shares)
	buildSpots(buildingDoors)
	-- Everyone's starting share, patrolling the city.
	for slot, p in api.Participants() do
		local share = { nextSpawn = os.clock() + gapFor(p), pending = 0 }
		shares[slot] = share
		for _ = 1, C.PerParticipant do
			spawnFor(p, share)
		end
	end
	local thinkTimer, directTimer = 0, 0
	connection = RunService.Heartbeat:Connect(function(dt)
		thinkTimer += dt
		directTimer += dt
		local t = os.clock()
		if directTimer >= DIRECT then
			directTimer = 0
			direct(t)
		end
		if thinkTimer < THINK then
			return
		end
		thinkTimer = 0
		for _, creep in creeps do
			if creep.humanoid.Health > 0 then
				think(creep, t)
			end
		end
	end)
end

function Creeps.Stop()
	running = false
	if connection then
		connection:Disconnect()
		connection = nil
	end
	table.clear(creeps)
	if folder then
		folder:ClearAllChildren()
	end
end

return Creeps
