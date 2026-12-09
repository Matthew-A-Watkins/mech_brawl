--[[
	CharacterAnimator
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Client > CharacterAnimator

	Procedural third-person animation for every R15 player character, grunt and AI
	pilot (Workspace.Creeps / Workspace.Bots), on every client
	(each client animates what it sees by setting Motor6D.Transform; nothing here
	replicates). Replaces Roblox's default Animate script, which MovementClient turns
	off for your own character (R6 characters keep the default animations).

	Style: stylized and exaggerated. Every pose is a spring that overshoots and
	settles; the run cycle is layered on top so it never goes mushy.

	Driven by:
	  * velocity (replicated physics) -> run cycle, lean into speed, strafe roll
	  * state: your own straight from your controller (SetLocal, zero latency); other
	    players' from attributes the server mirrors onto their character (MoveState,
	    WallSide, Jets, AimPitch) and WeaponServer (Weapon, ReloadEnd)
	  * NPCs (grunts, AI pilots): Weapon, Aiming, AimPitch and Shots (a counter bumped
	    per shot) set by the server; running / falling from their velocity. NPCs farther
	    than NpcRange from the camera aren't animated (saves work with many grunts).

	Poses: idle breathing, walk / run / sprint (arms pump when empty-handed), crouch
	walk, slide (lead leg out, leaning back), wall run (leaning off the wall), air
	(tuck rising, legs reach falling), jets (legs trail, body pitched into the flight),
	dash (lunge), slam (cannonball), seated, looking up / down.

	Held weapon: the equipped gun (built from the same item model as the first-person
	viewmodel, at ThirdPersonScale) is placed in front of the chest, pointing where the
	player aims; both arms are solved onto it (two-bone IK). Sprinting swings it into a
	low carry; reloading cants it and the left hand goes to the magazine; shots kick it.
	Hidden for your own character in first person.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Items = ReplicatedStorage:WaitForChild("Viewmodel"):WaitForChild("Items")
local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local EYE = MatchConfig.Creeps and MatchConfig.Creeps.EyeBurst

local CharacterAnimator = {}
CharacterAnimator.__index = CharacterAnimator

local TAU = math.pi * 2
local GROUND_STATES = { Grounded = true, Sprinting = true, Crouching = true }

local A = {
	ThirdPersonScale = 0.65, -- Viewmodel items are authored big; this sizes them to the body.
	StrideLength = 7.5, -- Studs per full run cycle (two steps).
	PoseStiffness = 260, -- Pose springs: stylized overshoot...
	PoseDamping = 19, -- ...that settles quickly.
	CycleSmoothing = 10, -- How fast the run cycle fades in / out.
	RecoilStiffness = 300,
	RecoilDamping = 18,
	NpcRange = 320,
	NpcFolders = { "Creeps", "Bots" },
}

-- Weapon id -> how it's held.
local HOLDS = {
	Rifle = "Rifle",
	Sniper = "Rifle",
	Pistol = "Pistol",
	Knife = "Knife",
	Launcher = "Launcher", -- Rocket Grunts
}

-- Hold poses relative to the aim frame (X right, Y up, -Z forward; studs / degrees).
local GUN_POSES = {
	Rifle = {
		-- Stock in the right shoulder, gun across the chest, angled a touch inward.
		Ready = { Position = Vector3.new(0.4, -0.4, -0.45), Rotation = Vector3.new(-3, 8, 0) },
		Carry = { Position = Vector3.new(0.25, -0.65, -0.45), Rotation = Vector3.new(-38, 42, -25) },
		Slide = { Position = Vector3.new(0.35, -0.2, -0.5), Rotation = Vector3.new(8, 10, 22) },
		Reload = { Position = Vector3.new(0.2, -0.35, -0.35), Rotation = Vector3.new(16, 18, 35) },
	},
	Launcher = {
		-- Tube on the right shoulder, pointing where they aim.
		Ready = { Position = Vector3.new(0.45, -0.05, -0.25), Rotation = Vector3.new(0, 3, 0) },
		Carry = { Position = Vector3.new(0.4, -0.45, -0.35), Rotation = Vector3.new(-30, 20, -10) },
		Slide = { Position = Vector3.new(0.45, -0.05, -0.25), Rotation = Vector3.new(0, 3, 0) },
		Reload = { Position = Vector3.new(0.4, -0.3, -0.3), Rotation = Vector3.new(-20, 15, 20) },
	},
	Pistol = {
		-- Two-handed, arms out in front, centred.
		Ready = { Position = Vector3.new(0.05, -0.1, -1.1), Rotation = Vector3.new(0, 0, 0) },
		Carry = { Position = Vector3.new(0.45, -0.75, -0.5), Rotation = Vector3.new(-55, 15, 0) },
		Slide = { Position = Vector3.new(0.1, 0, -1.0), Rotation = Vector3.new(4, 4, 25) },
		Reload = { Position = Vector3.new(0.15, -0.1, -0.7), Rotation = Vector3.new(30, 10, 40) },
	},
}

local MOTORS = {
	Root = "LowerTorso",
	Waist = "UpperTorso",
	Neck = "Head",
	LeftShoulder = "LeftUpperArm",
	LeftElbow = "LeftLowerArm",
	LeftWrist = "LeftHand",
	RightShoulder = "RightUpperArm",
	RightElbow = "RightLowerArm",
	RightWrist = "RightHand",
	LeftHip = "LeftUpperLeg",
	LeftKnee = "LeftLowerLeg",
	LeftAnkle = "LeftFoot",
	RightHip = "RightUpperLeg",
	RightKnee = "RightLowerLeg",
	RightAnkle = "RightFoot",
}

-- Pose channels (degrees, rootY in studs).
local CHANNELS = {
	"rootY", "rootPitch", "rootRoll", "rootYaw",
	"waistPitch", "waistYaw", "waistRoll", "neckPitch",
	"lHip", "rHip", "lHipRoll", "rHipRoll", "lKnee", "rKnee", "lAnkle", "rAnkle",
	"lShoulder", "rShoulder", "lShoulderRoll", "rShoulderRoll", "lElbow", "rElbow",
}

local function expLerp(current, target, sharpness: number, dt: number)
	return target + (current - target) * math.exp(-sharpness * dt)
end

local function angles(pitch: number, yaw: number?, roll: number?): CFrame
	return CFrame.Angles(math.rad(pitch), math.rad(yaw or 0), math.rad(roll or 0))
end

local function vecAngles(v: Vector3): CFrame
	return CFrame.Angles(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
end

-- Shortest rotation taking direction `a` to direction `b`.
local function rotationBetween(a: Vector3, b: Vector3): CFrame
	if a.Magnitude < 1e-6 or b.Magnitude < 1e-6 then
		return CFrame.identity
	end
	local au, bu = a.Unit, b.Unit
	local dot = math.clamp(au:Dot(bu), -1, 1)
	local axis = au:Cross(bu)
	if axis.Magnitude < 1e-6 then
		if dot > 0 then
			return CFrame.identity
		end
		local perpendicular = if math.abs(au.X) < 0.9 then Vector3.xAxis:Cross(au) else Vector3.yAxis:Cross(au)
		return CFrame.fromAxisAngle(perpendicular.Unit, math.pi)
	end
	return CFrame.fromAxisAngle(axis.Unit, math.acos(dot))
end

function CharacterAnimator.new()
	local self = setmetatable({}, CharacterAnimator)
	self.rigs = {} -- [character] = rig
	self.localCharacter = nil
	self.localInfo = nil
	self.items = {}
	for _, module in Items:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, item = pcall(require, module)
			if ok then
				self.items[module.Name] = item
			end
		end
	end
	self.folder = Instance.new("Folder")
	self.folder.Name = "HeldWeapons" -- local only
	self.folder.Parent = Workspace

	-- Other players' shots kick their gun.
	local remotes = ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("Remotes", 10)
	local shot = remotes and remotes:WaitForChild("ShotReplicated", 10)
	if shot and shot:IsA("RemoteEvent") then
		self.shotConnection = shot.OnClientEvent:Connect(function(shooter: Player)
			local rig = shooter.Character and self.rigs[shooter.Character]
			if rig then
				rig.recoilVelocity += 9
				rig.flashUntil = os.clock() + 0.05
			end
		end)
	end

	-- PreSimulation, NOT RenderStepped: every character's Humanoid has an Animator that
	-- rewrites Motor6D.Transform during the animation step (after RenderStepped, before
	-- physics places the parts). Pose written at render time gets wiped every frame and
	-- the body stands stiff; written here it lands after the Animator, like MechAnimator.
	self.stepConnection = RunService.PreSimulation:Connect(function(dt)
		self:_step(math.min(dt, 0.1))
	end)
	-- Held weapons are anchored parts: placed on the rendered frame, after physics has
	-- moved the bodies, so they never trail the hands.
	self.renderConnection = RunService.PreRender:Connect(function()
		self:_placeWeapons()
	end)
	return self
end

-- Your own character's state, straight from the movement controller.
-- info = { stateName, wallSide, jetting, aimPitch }
function CharacterAnimator:SetLocal(character: Model?, info)
	self.localCharacter = character
	self.localInfo = info
end

--------------------------------------------------------------------------------
-- Rigs
--------------------------------------------------------------------------------
function CharacterAnimator:_buildRig(character: Model)
	local motors = {}
	for name, partName in MOTORS do
		local part = character:FindFirstChild(partName)
		local motor = part and part:FindFirstChild(name)
		if not motor or not motor:IsA("Motor6D") then
			return nil -- not a standard R15 rig
		end
		motors[name] = motor
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then
		return nil -- still streaming in
	end
	local pose, velocity = {}, {}
	for _, key in CHANNELS do
		pose[key] = 0
		velocity[key] = 0
	end
	return {
		character = character,
		motors = motors,
		root = root,
		humanoid = humanoid,
		pose = pose,
		velocity = velocity,
		phase = 0,
		cycle = 0,
		gunPose = { position = Vector3.zero, rotation = Vector3.zero, vp = Vector3.zero, vr = Vector3.zero },
		aimBlend = 1, -- 1 = gun follows the aim pitch, 0 = level (sprint carry / reload)
		recoil = 0,
		recoilVelocity = 0,
		npc = Players:GetPlayerFromCharacter(character) == nil,
		shots = character:GetAttribute("Shots") or 0,
		flashUntil = 0,
		weaponId = nil,
		weapon = nil, -- { model, parts, rest, flash }
	}
end

-- Are the rig's parts and joints still the live ones? With StreamingEnabled, parts that
-- stream out and back in come back as new instances (new Motor6Ds), and a respawn or
-- ScaleTo can swap them too. Posing stale joints does nothing: the body stands stiff
-- while it moves, and the held weapon drops. Then the rig is rebuilt.
local function rigIntact(rig): boolean
	local character = rig.character
	if rig.root.Parent ~= character or rig.humanoid.Parent ~= character then
		return false
	end
	for _, motor in rig.motors do
		local part = motor.Parent
		if not part or part.Parent ~= character or not motor.Part0 or not motor.Part1 then
			return false
		end
	end
	return true
end

function CharacterAnimator:_dropWeapon(rig)
	if rig.weapon then
		rig.weapon.model:Destroy()
		rig.weapon = nil
	end
	rig.weaponId = nil
end

function CharacterAnimator:_buildWeapon(rig, weaponId: string)
	self:_dropWeapon(rig)
	rig.weaponId = weaponId
	local item = self.items[weaponId]
	if not item or not HOLDS[weaponId] then
		return
	end
	local ok, model = pcall(item.Build)
	if not ok or not model then
		return
	end
	local scale = A.ThirdPersonScale
	local parts, rest, flash, lights = {}, {}, {}, {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Size *= scale
			part.CastShadow = true
			local cf = item.Grip * part.CFrame
			table.insert(parts, part)
			table.insert(rest, CFrame.new(cf.Position * scale) * cf.Rotation)
			local groupModel = part.Parent
			if groupModel and groupModel:IsA("Model") and groupModel.Name == "Flash" then
				flash[part] = part.Transparency
				part.Transparency = 1
				for _, light in part:GetChildren() do
					if light:IsA("Light") then
						light.Enabled = false
						table.insert(lights, light)
					end
				end
			end
		end
	end
	model.Name = weaponId
	model.Parent = self.folder
	rig.weapon = { model = model, parts = parts, rest = rest, flash = flash, lights = lights, cframes = table.create(#parts, CFrame.identity) }
end

--------------------------------------------------------------------------------
-- Per frame
--------------------------------------------------------------------------------
function CharacterAnimator:_step(dt: number)
	local seen = {}
	local characters = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(characters, player.Character)
		end
	end
	local camera = Workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	for _, name in A.NpcFolders do
		local folder = Workspace:FindFirstChild(name)
		if folder then
			for _, npc in folder:GetChildren() do
				local npcRoot = npc:IsA("Model") and npc:FindFirstChild("HumanoidRootPart")
				if npcRoot and npcRoot:IsA("BasePart") and (npcRoot.Position - eye).Magnitude <= A.NpcRange then
					table.insert(characters, npc)
				elseif npc:IsA("Model") and self.rigs[npc] then
					seen[npc] = true -- out of range: keep the rig, just don't animate it
					local farRig = self.rigs[npc]
					if farRig and farRig.weapon then
						farRig.weapon.model.Parent = nil
						farRig.weapon.visible = false
					end
				end
			end
		end
	end
	for _, character in characters do
		if character.Parent then
			seen[character] = true
			local rig = self.rigs[character]
			if rig and not rigIntact(rig) then
				self:_dropWeapon(rig)
				rig = nil
			end
			if rig == nil then
				rig = self:_buildRig(character)
				if not rig and character:FindFirstChild("Torso") then
					rig = false -- R6: leave it to the default animations
				end
				self.rigs[character] = rig -- nil (still loading): try again next frame
			end
			if rig and rig.root and rig.root.Parent and rig.humanoid and rig.humanoid.Health > 0 then
				-- One broken body must never stop everyone else animating: drop its rig
				-- (rebuilt next frame) and say why, once.
				local ok, err = pcall(self._animate, self, rig, dt)
				if not ok then
					self:_dropWeapon(rig)
					self.rigs[character] = nil
					if not self.warned then
						self.warned = true
						warn("[CharacterAnimator] rig failed, rebuilding:", err)
					end
				end
			elseif rig then
				self:_dropWeapon(rig)
			end
		end
	end
	for character, rig in self.rigs do
		if not seen[character] then
			if rig then
				self:_dropWeapon(rig)
			end
			self.rigs[character] = nil
		end
	end
end

function CharacterAnimator:_state(rig)
	local character = rig.character
	if character == self.localCharacter and self.localInfo then
		local info = self.localInfo
		return info.stateName, info.wallSide or 0, info.jetting == true, info.aimPitch or 0
	end
	if rig.npc then
		-- NPCs: falling / running from their velocity; weapon up while they're aiming.
		local v = rig.root.AssemblyLinearVelocity
		local speed = Vector3.new(v.X, 0, v.Z).Magnitude
		local aiming = character:GetAttribute("Aiming") == true
		local state = if math.abs(v.Y) > 8 then "Airborne" elseif not aiming and speed > 13 then "Sprinting" else "Grounded"
		return state, 0, false, if aiming then character:GetAttribute("AimPitch") or 0 else 0
	end
	return character:GetAttribute("MoveState") or "Grounded",
		character:GetAttribute("WallSide") or 0,
		character:GetAttribute("Jets") == true,
		character:GetAttribute("AimPitch") or 0
end

function CharacterAnimator:_animate(rig, dt: number)
	local character = rig.character
	local root: BasePart = rig.root
	local humanoid: Humanoid = rig.humanoid
	local stateName, wallSide, jets, aimPitch = self:_state(rig)
	local seated = humanoid.SeatPart ~= nil
	-- NPC shots (a counter the server bumps): kick + muzzle flash.
	if rig.npc then
		local shots = character:GetAttribute("Shots") or 0
		if shots ~= rig.shots then
			rig.shots = shots
			rig.recoilVelocity += if character:GetAttribute("Weapon") == "Launcher" then 20 else 8
			rig.flashUntil = os.clock() + 0.06
		end
	end

	-- Weapon in hand (none while seated, e.g. piloting).
	local weaponId = if seated then nil else character:GetAttribute("Weapon")
	if weaponId ~= rig.weaponId then
		self:_buildWeapon(rig, weaponId)
	end
	local hold = if weaponId then HOLDS[weaponId] else nil
	local gunHold = if hold == "Rifle" or hold == "Pistol" or hold == "Launcher" then hold else nil
	local reloading = (character:GetAttribute("ReloadEnd") or 0) > Workspace:GetServerTimeNow()

	-- Velocity in the body's own frame.
	local v = root.AssemblyLinearVelocity
	local localV = root.CFrame:VectorToObjectSpace(v)
	local speed = Vector3.new(v.X, 0, v.Z).Magnitude
	local forward, right = -localV.Z, localV.X
	local fwdDir = if speed > 0.5 then forward / speed else 1
	local sideDir = if speed > 0.5 then right / speed else 0
	local t = os.clock()

	------------------------------------------------------------------------------
	-- Base pose for the state (sprung).
	------------------------------------------------------------------------------
	local target = {}
	for _, key in CHANNELS do
		target[key] = 0
	end
	local moving = speed > 1
	local running = GROUND_STATES[stateName] or stateName == "WallRunning"
	local run = math.clamp(speed / 16, 0, 1.5) -- 1 = jog, 1.5 = flat-out sprint

	-- Idle breathing.
	target.waistPitch = math.sin(t * 1.8) * 1.5
	target.lShoulderRoll, target.rShoulderRoll = -4, 4
	target.lElbow, target.rElbow = 8, 8

	if seated then
		target.lHip, target.rHip = 90, 90
		target.lKnee, target.rKnee = -90, -90
		target.lShoulder, target.rShoulder = 25, 25
		target.lElbow, target.rElbow = 50, 50
	elseif stateName == "Sliding" then
		-- Lead leg out, trailing leg tucked under, leaning way back, free arm out.
		-- (The body is already lowered: CharacterBody drops HipHeight while sliding.)
		target.rootPitch = 22
		target.rootRoll = 6
		target.rHip, target.rKnee, target.rAnkle = 75, -8, 15
		target.lHip, target.lKnee, target.lAnkle = 25, -105, 40
		target.lHipRoll = -12
		target.waistPitch = -14
		target.lShoulder, target.lShoulderRoll, target.lElbow = 40, -70, 20
	elseif stateName == "Crouching" then
		-- Already lowered by CharacterBody (HipHeight); the legs just fold to fit.
		target.rootPitch = -10
		target.lHip, target.rHip = 50, 50
		target.lKnee, target.rKnee = -85, -85
		target.lAnkle, target.rAnkle = 30, 30
		target.waistPitch = -6
	elseif stateName == "Dashing" then
		-- Lunge: thrown forward, legs split.
		target.rootPitch = -28
		target.rHip, target.rKnee = 45, -35
		target.lHip, target.lKnee = -35, -50
		target.waistPitch = -8
		target.lShoulder, target.rShoulder = -45, -45
		target.lShoulderRoll, target.rShoulderRoll = -25, 25
	elseif stateName == "Stomping" then
		-- Cannonball.
		target.rootPitch = -30
		target.lHip, target.rHip = 70, 70
		target.lKnee, target.rKnee = -110, -110
		target.lShoulder, target.rShoulder = 150, 150
		target.lShoulderRoll, target.rShoulderRoll = -20, 20
	elseif not running then
		if jets then
			-- Flying: legs trail behind the motion, body pitched into it, a lazy sway.
			local sway = math.sin(t * 3.2)
			local trail = math.clamp(forward * 0.9, -35, 50)
			target.rootPitch = -math.clamp(forward * 0.7, -15, 35)
			target.rootRoll = -math.clamp(right * 0.6, -20, 20)
			target.lHip, target.rHip = -trail * 0.6 + sway * 6, -trail * 0.6 - sway * 6
			target.lKnee, target.rKnee = -25 - sway * 8, -30 + sway * 8
			target.lAnkle, target.rAnkle = 25, 25
			target.lShoulder, target.rShoulder = -20, -20
			target.lShoulderRoll, target.rShoulderRoll = -35, 35
		else
			-- Rising: knees tuck. Falling: legs reach down, arms float up.
			local vy = v.Y
			local rise = math.clamp(vy / 40, -1, 1)
			if rise > 0 then
				target.lHip, target.lKnee = 55 * rise, -80 * rise
				target.rHip, target.rKnee = 20 * rise, -40 * rise
				target.lAnkle, target.rAnkle = 20, 15
			else
				local fall = -rise
				target.lHip, target.lKnee = 15 + 10 * fall, -25
				target.rHip, target.rKnee = -10 * fall, -15
				target.lShoulder, target.rShoulder = 30 * fall, 30 * fall
				target.lShoulderRoll, target.rShoulderRoll = -40 * fall, 40 * fall
			end
			target.rootPitch = -math.clamp(forward * 0.4, -12, 20)
			target.waistPitch = 4
		end
	end
	if running and not seated then
		-- Lean into speed and strafes; wall runs lean off the wall.
		target.rootPitch += -math.clamp(forward * 0.9, -12, 22)
		target.rootRoll += -math.clamp(right * 0.9, -15, 15)
		if stateName == "WallRunning" then
			target.rootRoll += 24 * wallSide
		end
		if stateName == "Sprinting" then
			target.rootPitch -= 6
			target.waistPitch -= 4
		end
	end

	-- Looking up / down: split between the waist and the neck.
	target.waistPitch += aimPitch * 0.35
	target.neckPitch += aimPitch * 0.45

	-- Grunt eye burst: plant the lead foot, sink and lean in, thrust the head at the
	-- target; every bolt snaps the head back. (The gun drops to the hip, below.)
	rig.eyeWeight = 0
	if rig.npc and EYE then
		self:_eyeBurst(rig, target)
	end

	-- Spring every channel toward its target (substepped for stability).
	local pose, velocity = rig.pose, rig.velocity
	local steps = math.max(1, math.ceil(dt * 240))
	local h = dt / steps
	for _, key in CHANNELS do
		local x, vel, goal = pose[key], velocity[key], target[key]
		for _ = 1, steps do
			vel += ((goal - x) * A.PoseStiffness - vel * A.PoseDamping) * h
			x += vel * h
		end
		pose[key], velocity[key] = x, vel
	end

	------------------------------------------------------------------------------
	-- Run cycle (layered on top, not sprung, so strides stay crisp).
	------------------------------------------------------------------------------
	local cycleTarget = if running and moving and not seated and stateName ~= "Sliding" then 1 else 0
	rig.cycle = expLerp(rig.cycle, cycleTarget, A.CycleSmoothing, dt)
	local stride = A.StrideLength * (if stateName == "Sprinting" then 1.2 elseif stateName == "Crouching" then 0.7 else 1)
	rig.phase = (rig.phase + speed * dt * TAU / stride) % TAU
	local c = rig.cycle * math.min(run, 1.25)
	local p = rig.phase
	local swing = (if stateName == "Sprinting" then 42 elseif stateName == "Crouching" then 22 else 34) * c
	local function leg(phase: number)
		local hip = math.sin(phase) * swing
		local knee = -(8 + 75 * math.max(0, math.cos(phase)) ^ 1.5) * c -- knee lifts on the swing forward
		local ankle = -(hip * 0.4) + 12 * math.max(0, -math.cos(phase)) * c -- toe-off
		return hip, knee, ankle
	end
	local lHip, lKnee, lAnkle = leg(p)
	local rHip, rKnee, rAnkle = leg(p + math.pi)
	local fwdSign = if fwdDir < -0.3 then -1 else 1 -- backpedalling swings the other way
	local sideRoll = sideDir * 0.6
	local cycle = {
		lHip = lHip * fwdSign * (1 - math.abs(sideRoll)),
		rHip = rHip * fwdSign * (1 - math.abs(sideRoll)),
		lHipRoll = lHip * sideRoll,
		rHipRoll = rHip * sideRoll,
		lKnee = lKnee,
		rKnee = rKnee,
		lAnkle = lAnkle,
		rAnkle = rAnkle,
		rootY = (math.cos(2 * p) * 0.16 - 0.08) * c, -- bounce: up between steps, down on each
		rootYaw = math.sin(p) * 10 * c, -- hips twist with the stride...
		waistYaw = -math.sin(p) * (if hold then 6 else 16) * c, -- ...shoulders counter-twist
		rootRoll = math.sin(p) * 3 * c,
		-- Arms pump opposite the legs (only free arms; held guns are solved below).
		lShoulder = -lHip * 1.1,
		rShoulder = -rHip * 1.1,
		lElbow = (25 + 45 * c) * c,
		rElbow = (25 + 45 * c) * c,
	}

	local function channel(key: string): number
		return pose[key] + (cycle[key] or 0)
	end

	------------------------------------------------------------------------------
	-- Apply body joints.
	------------------------------------------------------------------------------
	local m = rig.motors
	local rootT = CFrame.new(0, channel("rootY"), 0) * angles(channel("rootPitch"), channel("rootYaw"), channel("rootRoll"))
	local waistT = angles(channel("waistPitch"), channel("waistYaw"), channel("waistRoll"))
	m.Root.Transform = rootT
	m.Waist.Transform = waistT
	m.Neck.Transform = angles(channel("neckPitch"), -channel("waistYaw") * 0.5, 0)
	m.LeftHip.Transform = angles(channel("lHip"), 0, channel("lHipRoll"))
	m.RightHip.Transform = angles(channel("rHip"), 0, channel("rHipRoll"))
	m.LeftKnee.Transform = angles(channel("lKnee"))
	m.RightKnee.Transform = angles(channel("rKnee"))
	m.LeftAnkle.Transform = angles(channel("lAnkle"))
	m.RightAnkle.Transform = angles(channel("rAnkle"))
	m.LeftWrist.Transform = CFrame.identity
	m.RightWrist.Transform = CFrame.identity

	-- Recoil spring (kicked by replicated shots).
	rig.recoilVelocity += (-rig.recoil * A.RecoilStiffness - rig.recoilVelocity * A.RecoilDamping) * dt
	rig.recoil += rig.recoilVelocity * dt

	local weapon = rig.weapon
	if not gunHold or not weapon then
		-- Free arms (or a knife in the right hand).
		m.LeftShoulder.Transform = angles(channel("lShoulder"), 0, channel("lShoulderRoll"))
		m.LeftElbow.Transform = angles(channel("lElbow"))
		local rShoulder, rElbow = channel("rShoulder"), channel("rElbow")
		if hold == "Knife" then
			rShoulder, rElbow = rShoulder * 0.5 + 25, math.max(rElbow, 60)
		end
		m.RightShoulder.Transform = angles(rShoulder, 0, channel("rShoulderRoll"))
		m.RightElbow.Transform = angles(rElbow)
		if weapon then
			self:_placeInHand(rig, weapon)
		end
		return
	end

	------------------------------------------------------------------------------
	-- Held gun: place it in front of the chest, solve both arms onto it.
	------------------------------------------------------------------------------
	local lowerTorso = root.CFrame * m.Root.C0 * rootT * m.Root.C1:Inverse()
	local upperTorso = lowerTorso * m.Waist.C0 * waistT * m.Waist.C1:Inverse()
	local flatLook = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	if flatLook.Magnitude < 1e-3 then
		flatLook = Vector3.new(0, 0, -1)
	end
	local chest = upperTorso.Position + upperTorso.UpVector * 0.35
	local yawOnly = CFrame.lookAt(chest, chest + flatLook.Unit) * angles(0, channel("waistYaw") * 0.4, channel("rootRoll") * 0.5)
	local aimFrame = yawOnly * angles(aimPitch, 0, 0)

	local poses = GUN_POSES[gunHold]
	local wanted = poses.Ready
	if reloading then
		wanted = poses.Reload
	elseif stateName == "Sprinting" or stateName == "Dashing" or rig.eyeWeight > 0.3 then
		wanted = poses.Carry
	elseif stateName == "Sliding" then
		wanted = poses.Slide
	end
	local wantedRotation = wanted.Rotation
	if stateName == "WallRunning" then
		wantedRotation += Vector3.new(0, 0, 20 * wallSide)
	end
	-- Gun pose spring (overshoots between ready / carry / reload).
	local g = rig.gunPose
	local k, d = 220, 17
	for _ = 1, steps do
		g.vp += ((wanted.Position - g.position) * k - g.vp * d) * h
		g.position += g.vp * h
		g.vr += ((wantedRotation - g.rotation) * k - g.vr * d) * h
		g.rotation += g.vr * h
	end
	rig.aimBlend = expLerp(rig.aimBlend, if wanted == poses.Carry or reloading then 0 else 1, 12, dt)
	local carry = yawOnly:Lerp(aimFrame, rig.aimBlend)
	local bob = Vector3.new(math.sin(p) * 0.05, math.abs(math.cos(p)) * 0.08, 0) * c
	local gripCF = carry * CFrame.new(g.position + bob + Vector3.new(0, 0, rig.recoil * 0.03)) * vecAngles(g.rotation + Vector3.new(rig.recoil * 0.9, 0, 0))

	-- Place the gun.
	local cframes = weapon.cframes
	for i, rest in weapon.rest do
		cframes[i] = gripCF * rest
	end
	self:_queueWeapon(rig, weapon)
	local flashing = os.clock() < rig.flashUntil
	if flashing ~= weapon.flashing then
		weapon.flashing = flashing
		for part, transparency in weapon.flash do
			part.Transparency = if flashing then transparency else 1
		end
		for _, light in weapon.lights do
			light.Enabled = flashing
		end
	end
	self:_setWeaponVisible(rig, weapon)

	-- Hands: right on the grip; left on the handguard (rifle), under the grip (pistol), or
	-- on the magazine while reloading.
	local item = self.items[rig.weaponId]
	local scale = A.ThirdPersonScale
	local rightTarget = gripCF.Position
	local leftTarget
	if reloading and item and item.Reload and item.Reload.MagCenter then
		local wobble = math.sin(t * 9) * 0.15
		leftTarget = gripCF * ((item.Reload.MagCenter + Vector3.new(-0.1, -0.25 + wobble, 0.1)) * scale)
	elseif item and item.LeftHand and not item.LeftArmReloadOnly then
		-- On the handguard if the arm reaches; otherwise as far up the gun as it can.
		-- (Blocky R15 arms are short, so this adapts to the rig.)
		local shoulderAt = (upperTorso * m.LeftShoulder.C0).Position
		local reach = self:_armReach(m.LeftShoulder, m.LeftElbow, m.LeftWrist) + 0.15
		local far = item.LeftHand.Position * scale
		local near = Vector3.new(0, 0.05, -0.45) * scale -- just ahead of the trigger guard
		leftTarget = gripCF * near
		for i = 6, 0, -1 do
			local candidate = gripCF * near:Lerp(far, i / 6)
			if (candidate - shoulderAt).Magnitude <= reach then
				leftTarget = candidate
				break
			end
		end
	else
		leftTarget = gripCF * (Vector3.new(-0.1, -0.2, 0.05) * scale) -- cupping the grip
	end
	local down = -aimFrame.UpVector
	self:_solveArm(m.RightShoulder, m.RightElbow, m.RightWrist, upperTorso, rightTarget, down + aimFrame.RightVector * 0.7 + aimFrame.LookVector * -0.2)
	self:_solveArm(m.LeftShoulder, m.LeftElbow, m.LeftWrist, upperTorso, leftTarget, down - aimFrame.RightVector * 0.7 + aimFrame.LookVector * -0.2)
end

-- Eye burst pose + effects, from the EyeBurst attribute (server time it began).
function CharacterAnimator:_eyeBurst(rig, target)
	local character = rig.character
	local started = character:GetAttribute("EyeBurst")
	local light = rig.eyeLight
	if not started then
		return
	end
	local elapsed = Workspace:GetServerTimeNow() - started
	local firing = elapsed - EYE.WindUp
	local total = EYE.WindUp + EYE.Shots * EYE.Interval + EYE.Recover
	if elapsed < 0 or elapsed > total then
		if light then
			light.Enabled = false
		end
		return
	end
	local into = math.clamp(elapsed / (EYE.WindUp * 0.7), 0, 1)
	local out = math.clamp((total - elapsed) / EYE.Recover, 0, 1)
	local w = math.min(into, out)
	w = w * w * (3 - 2 * w) -- smoothstep
	rig.eyeWeight = w

	-- Lunge: left foot planted forward, right leg braced back, hips sunk, chest over
	-- the front knee, head pushed out at the target.
	target.lHip += 40 * w
	target.lKnee += -35 * w
	target.lAnkle += 18 * w
	target.rHip += -24 * w
	target.rKnee += -14 * w
	target.rAnkle += 10 * w
	target.rootY += -0.35 * w
	target.rootPitch += -10 * w
	target.waistPitch += -8 * w
	target.neckPitch += 6 * w
	target.lShoulder += -15 * w
	target.lShoulderRoll += -20 * w

	-- Each bolt: the head snaps back (neck spring kick) and the eyes flare.
	local shot = if firing >= 0 then math.floor(firing / EYE.Interval) else -1
	if shot >= 0 and shot < EYE.Shots and shot ~= rig.eyeShot then
		rig.eyeShot = shot
		rig.velocity.neckPitch += 320
		rig.velocity.waistPitch += 90
	elseif shot < 0 then
		rig.eyeShot = nil
	end
	local head = character:FindFirstChild("Head")
	if head and (not light or light.Parent ~= head) then
		light = head:FindFirstChild("EyeGlow") :: PointLight? or Instance.new("PointLight")
		light.Name = "EyeGlow"
		light.Color = EYE.Color
		light.Range = 10
		light.Shadows = false
		light.Parent = head
		rig.eyeLight = light
	end
	if light then
		local sinceShot = if firing >= 0 then firing % EYE.Interval else 1
		local burst = firing >= 0 and firing < EYE.Shots * EYE.Interval
		light.Enabled = true
		light.Brightness = (if burst then 3 + 5 * math.max(0, 1 - sinceShot / 0.05) else 1.5) * w
	end
end

-- Knife (or anything not held two-handed): ride along in the right hand.
function CharacterAnimator:_placeInHand(rig, weapon)
	local hand = rig.character:FindFirstChild("RightHand")
	if not hand then
		return
	end
	-- Hand +Y is up the forearm; the blade points forward out of the fist.
	local gripCF = hand.CFrame * CFrame.new(0, -0.15, 0) * CFrame.Angles(math.rad(-90), 0, 0)
	local cframes = weapon.cframes
	for i, rest in weapon.rest do
		cframes[i] = gripCF * rest
	end
	self:_queueWeapon(rig, weapon)
	self:_setWeaponVisible(rig, weapon)
end

-- The weapon's CFrames were worked out before physics (with the pose). Remember where
-- the body was then; _placeWeapons carries them along with however far it moved since.
function CharacterAnimator:_queueWeapon(rig, weapon)
	weapon.placedRoot = rig.root.CFrame
end

function CharacterAnimator:_placeWeapons()
	for _, rig in self.rigs do
		local weapon = rig and rig.weapon
		if weapon and weapon.visible and weapon.placedRoot and rig.root.Parent then
			local delta = rig.root.CFrame * weapon.placedRoot:Inverse()
			local moved = weapon.moved
			if not moved then
				moved = table.create(#weapon.parts, CFrame.identity)
				weapon.moved = moved
			end
			for i, cf in weapon.cframes do
				moved[i] = delta * cf
			end
			Workspace:BulkMoveTo(weapon.parts, moved, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end
end

-- Hidden for your own character in first person (the viewmodel shows it instead).
function CharacterAnimator:_setWeaponVisible(rig, weapon)
	local visible = true
	if rig.character == self.localCharacter then
		local camera = Workspace.CurrentCamera
		local head = rig.character:FindFirstChild("Head")
		visible = not (camera and head and (camera.CFrame.Position - head.Position).Magnitude < 2)
	end
	if weapon.visible ~= visible then
		weapon.visible = visible
		weapon.model.Parent = if visible then self.folder else nil
	end
end

-- Shoulder-to-wrist length of an arm when straight.
function CharacterAnimator:_armReach(shoulder: Motor6D, elbow: Motor6D, wrist: Motor6D): number
	local u = (shoulder.C1:Inverse() * elbow.C0).Position
	local l = (elbow.C1:Inverse() * wrist.C0).Position
	return u.Magnitude + l.Magnitude + 0.2
end

--[[
	Two-bone IK: point the upper arm so the elbow lands on the circle where both bones
	reach the target, bending toward `pole` (world direction), then point the forearm at
	the target. Works in the shoulder joint's own frame, so any rig proportions work.
]]
function CharacterAnimator:_solveArm(shoulder: Motor6D, elbow: Motor6D, wrist: Motor6D, upperTorso: CFrame, target: Vector3, pole: Vector3)
	local shoulderFrame = upperTorso * shoulder.C0
	local toElbow = shoulder.C1:Inverse() * elbow.C0 -- elbow joint, in the shoulder joint's frame
	local toWrist = elbow.C1:Inverse() * wrist.C0 -- wrist joint, in the elbow joint's frame
	local u, l = toElbow.Position, toWrist.Position
	local L1, L2 = u.Magnitude, l.Magnitude
	if L1 < 1e-3 or L2 < 1e-3 then
		return
	end
	-- Aim the wrist a little short of the grip so the hand, not the wrist, holds it.
	local fromShoulder = target - shoulderFrame.Position
	local wristTarget = target - (if fromShoulder.Magnitude > 1e-3 then fromShoulder.Unit * 0.2 else Vector3.zero)

	local localTarget = shoulderFrame:PointToObjectSpace(wristTarget)
	local distance = math.clamp(localTarget.Magnitude, math.abs(L1 - L2) + 0.01, L1 + L2 - 0.001)
	local dir = if localTarget.Magnitude > 1e-4 then localTarget.Unit else Vector3.new(0, -1, 0)
	local localPole = shoulderFrame:VectorToObjectSpace(pole)
	local perp = localPole - dir * localPole:Dot(dir)
	if perp.Magnitude < 1e-4 then
		perp = Vector3.new(0, -1, 0) - dir * (-dir.Y)
	end
	perp = if perp.Magnitude > 1e-4 then perp.Unit else Vector3.xAxis
	local a = (L1 * L1 - L2 * L2 + distance * distance) / (2 * distance)
	local hgt = math.sqrt(math.max(L1 * L1 - a * a, 0))
	local elbowLocal = dir * a + perp * hgt

	local shoulderT = rotationBetween(u, elbowLocal)
	shoulder.Transform = shoulderT
	local elbowFrame = shoulderFrame * shoulderT * toElbow
	elbow.Transform = rotationBetween(l, elbowFrame:PointToObjectSpace(wristTarget))
end

function CharacterAnimator:Destroy()
	if self.stepConnection then
		self.stepConnection:Disconnect()
	end
	if self.renderConnection then
		self.renderConnection:Disconnect()
	end
	if self.shotConnection then
		self.shotConnection:Disconnect()
	end
	for _, rig in self.rigs do
		if rig then
			self:_dropWeapon(rig)
		end
	end
	self.folder:Destroy()
end

return CharacterAnimator
