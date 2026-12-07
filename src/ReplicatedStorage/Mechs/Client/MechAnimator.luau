--[[
	MechAnimator
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechAnimator

	Procedural animation for EVERY mech in Workspace.Mechs, on every client, by setting
	Motor6D.Transform each frame (local only - each client animates what it sees).

	Driven by:
	  * the mech's real velocity (replicated physics) -> walk cycle, lean, strafe roll
	  * state: for your own mech straight from your controller (zero latency); for others
	    from attributes the server mirrors from their pilot (MoveState, Jets, Spin, Heat,
	    AimPitch, WallSide) and server state (Kneel, CanopyOpen, Shield, Destroyed, and
	    Punch - a counter bumped on every punch)

	Poses: walk/run cycle, air tuck, jets (legs hang, flames on), dash (hunch, flames),
	stomp (legs locked, hunch), wall run (lean away from the wall), kneel (boarding),
	canopy hinge, minigun barrel spin, gun arm aiming where its pilot looks, left-fist punch
(wind-up, swing with a waist twist, settle), minigun barrels glowing as they heat up.

Kit: Arc Blade slashes (Swing counter / local swing time) and parry guard (ParryUntil),
Barrier raised (BarrierUp: plate visible, left arm up), repair drones orbiting (Drones
folder), Sunder Laser charge glow (LaserCharging), EMP stun slump (StunUntil), and other
players' Lance Beams (BeamOn / BeamEnd).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Kit = ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit")
local MechKit = require(Kit:WaitForChild("MechKit"))
local KitConfig = require(Kit:WaitForChild("KitConfig"))

local MechAnimator = {}
MechAnimator.__index = MechAnimator

local GROUNDED_STATES = { Grounded = true, Sprinting = true, Crouching = true, Sliding = true }
local POSE_KEYS = {
	"rootY",
	"waistPitch",
	"waistRoll",
	"leftHip",
	"rightHip",
	"leftKnee",
	"rightKnee",
	"leftAnkle",
	"rightAnkle",
	"leftShoulder",
	"rightShoulder",
	"waistYaw",
	"leftShoulderRoll",
}

local function expLerp(current: number, target: number, sharpness: number, dt: number): number
	return target + (current - target) * math.exp(-sharpness * dt)
end

local function smoothstep(a: number): number
	return a * a * (3 - 2 * a)
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- Arc Blade slash at time t: (weight, shoulderPitch, shoulderYaw, shoulderRoll, waistYaw).
-- `side` 1 = forehand (right to left), -1 = backhand.
local function swingPose(t: number, side: number, interval: number)
	local windup, strike = 0.07, 0.13
	local recover = math.max(interval - windup - strike, 0.1)
	if t < windup then
		local e = smoothstep(t / windup)
		return math.min(1, t / windup * 2), lerp(0, 25, e), lerp(0, -65 * side, e), lerp(0, -20 * side, e), lerp(0, -12 * side, e)
	elseif t < windup + strike then
		local e = 1 - (1 - (t - windup) / strike) ^ 3
		return 1, lerp(25, -10, e), lerp(-65 * side, 70 * side, e), lerp(-20 * side, 25 * side, e), lerp(-12 * side, 18 * side, e)
	elseif t < windup + strike + recover then
		local w = 1 - smoothstep((t - windup - strike) / recover)
		return w, -10, 70 * side, 25 * side, 18 * side
	end
	return 0, 0, 0, 0, 0
end

-- getLocalInfo(mech) -> { stateName, jetting, wallSide, spin, heat, aimPitch, punchTime? }
-- for the mech you pilot, else nil.
function MechAnimator.new(config, getLocalInfo)
	local self = setmetatable({}, MechAnimator)
	self.config = config
	MechAnimator._config = config
	self.getLocalInfo = getLocalInfo
	self.rigs = {}
	self._connections = {}

	local folder = Workspace:WaitForChild("Mechs")
	local function add(mech: Instance)
		if mech:IsA("Model") then
			-- Parts stream in after the model; give it a moment.
			task.defer(function()
				if mech.Parent then
					self.rigs[mech] = self:_buildRig(mech)
				end
			end)
		end
	end
	for _, mech in folder:GetChildren() do
		add(mech)
	end
	table.insert(self._connections, folder.ChildAdded:Connect(add))
	table.insert(
		self._connections,
		folder.ChildRemoved:Connect(function(mech)
			local rig = self.rigs[mech]
			if rig and rig.beamPart then
				rig.beamPart:Destroy()
			end
			self.rigs[mech] = nil
		end)
	)
	table.insert(
		self._connections,
		RunService.PreSimulation:Connect(function(dt)
			self:_step(math.min(dt, 0.1))
		end)
	)
	return self
end

function MechAnimator:_buildRig(mech: Model)
	local motors = {}
	for _, descendant in mech:GetDescendants() do
		if descendant:IsA("Motor6D") then
			motors[descendant.Name] = descendant
		end
	end
	local flames = {}
	local barrels = {}
	for _, descendant in mech:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name == "Flame" then
			table.insert(flames, descendant)
		elseif descendant:IsA("BasePart") and descendant.Name == "Barrel" then
			table.insert(barrels, { part = descendant, color = descendant.Color, material = descendant.Material })
		end
	end
	local pose = {}
	for _, key in POSE_KEYS do
		pose[key] = 0
	end

	-- Which muzzle a Lance Beam fires from (for drawing other players' beams).
	local mounts = MechKit.Mounts(MechKit.Read(mech))
	local beamMuzzle = if mounts.Secondary == "MechBeam"
		then mech:FindFirstChild("SecondaryMuzzle", true)
		elseif mounts.Primary == "MechBeam" then mech:FindFirstChild("Muzzle", true)
		else nil

	local sounds = {}
	local root = mech.PrimaryPart
	if root then
		for name, id in self.config.MechSounds do
			if id ~= "" and (name == "Dash" or name == "Jets") then
				local sound = Instance.new("Sound")
				sound.SoundId = id
				sound.RollOffMaxDistance = 300
				sound.Parent = root
				sounds[name] = sound
			end
		end
	end

	return {
		motors = motors,
		flames = flames,
		shield = mech:FindFirstChild("CockpitShield"),
		pose = pose,
		phase = 0,
		spinAngle = 0,
		spinRate = 0,
		canopy = 0,
		flamesOn = false,
		lastJets = false,
		lastState = nil,
		sounds = sounds,
		barrels = barrels,
		shownHeat = 0,
		punchCount = mech:GetAttribute("Punch") or 0,
		punchStart = nil,
		swingCount = mech:GetAttribute("Swing") or 0,
		swingStart = nil,
		swingIndex = 0,
		barrier = mech:FindFirstChild("Barrier", true),
		laserEmitter = mech:FindFirstChild("LaserEmitter", true),
		beamMuzzle = beamMuzzle,
		beamPart = nil,
		barrierShown = 0,
		damage = MechAnimator._damageEffects(mech),
		nextSparkBurst = 0,
	}
end

-- Damage effects (off until the mech is hurt badly enough): sparks thrown from the hull
-- and both arms with a light flash on every crackle; thick black smoke from the hull and
-- pelvis; flames once it's critical. Deliberately loud - you should spot a hurt mech.
function MechAnimator._damageEffects(mech: Model)
	local hull = mech:FindFirstChild("Hull")
	if not hull or not hull:IsA("BasePart") then
		return nil
	end
	local scale = mech:GetAttribute("Scale") or 1
	local function sparksOn(parentPart: BasePart): ParticleEmitter
		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "DamageSparks"
		sparks.Color = ColorSequence.new(Color3.fromRGB(255, 250, 210), Color3.fromRGB(255, 150, 40))
		sparks.LightEmission = 1
		sparks.Brightness = 3
		sparks.Rate = 18
		sparks.Lifetime = NumberRange.new(0.3, 0.8)
		sparks.Speed = NumberRange.new(22, 48)
		sparks.SpreadAngle = Vector2.new(80, 80)
		sparks.Acceleration = Vector3.new(0, -70, 0)
		sparks.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.9 * scale),
			NumberSequenceKeypoint.new(1, 0),
		})
		sparks.Squash = NumberSequence.new(-1.5) -- streaks
		sparks.Shape = Enum.ParticleEmitterShape.Box
		sparks.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
		sparks.Enabled = false
		sparks.Parent = parentPart
		return sparks
	end
	local function smokeOn(parentPart: BasePart): ParticleEmitter
		local smoke = Instance.new("ParticleEmitter")
		smoke.Name = "DamageSmoke"
		smoke.Color = ColorSequence.new(Color3.fromRGB(22, 20, 18), Color3.fromRGB(70, 66, 62))
		smoke.LightInfluence = 0.6
		smoke.Rate = 25
		smoke.Lifetime = NumberRange.new(3, 5)
		smoke.Speed = NumberRange.new(6, 12)
		smoke.SpreadAngle = Vector2.new(18, 18)
		smoke.Acceleration = Vector3.new(0, 4, 0)
		smoke.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 3.5 * scale),
			NumberSequenceKeypoint.new(1, 16 * scale),
		})
		smoke.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.05),
			NumberSequenceKeypoint.new(0.6, 0.45),
			NumberSequenceKeypoint.new(1, 1),
		})
		smoke.RotSpeed = NumberRange.new(-30, 30)
		smoke.Rotation = NumberRange.new(0, 360)
		smoke.EmissionDirection = Enum.NormalId.Top
		smoke.Enabled = false
		smoke.Parent = parentPart
		return smoke
	end
	local sparks = { sparksOn(hull) }
	for _, name in { "LeftUpperArm", "RightUpperArm" } do
		local arm = mech:FindFirstChild(name)
		if arm and arm:IsA("BasePart") then
			table.insert(sparks, sparksOn(arm))
		end
	end
	local smokes = { smokeOn(hull) }
	local pelvis = mech:FindFirstChild("Pelvis")
	if pelvis and pelvis:IsA("BasePart") then
		table.insert(smokes, smokeOn(pelvis))
	end
	local flames = Instance.new("ParticleEmitter")
	flames.Name = "DamageFlames"
	flames.Color = ColorSequence.new(Color3.fromRGB(255, 210, 90), Color3.fromRGB(255, 70, 20))
	flames.LightEmission = 0.9
	flames.Rate = 30
	flames.Lifetime = NumberRange.new(0.3, 0.7)
	flames.Speed = NumberRange.new(5, 10)
	flames.SpreadAngle = Vector2.new(25, 25)
	flames.Size = NumberSequence.new(2.2 * scale, 0)
	flames.Transparency = NumberSequence.new(0.1, 1)
	flames.EmissionDirection = Enum.NormalId.Top
	flames.Enabled = false
	flames.Parent = hull
	local flash = Instance.new("PointLight")
	flash.Name = "DamageFlash"
	flash.Color = Color3.fromRGB(255, 200, 120)
	flash.Range = 22 * scale
	flash.Brightness = 0
	flash.Parent = hull
	local crackle = nil
	local id = MechAnimator._config and MechAnimator._config.MechSounds.DamageCrackle
	if id and id ~= "" then
		crackle = Instance.new("Sound")
		crackle.SoundId = id
		crackle.RollOffMaxDistance = 250
		crackle.Volume = 0.8
		crackle.Parent = hull
	end
	return { sparks = sparks, smokes = smokes, flames = flames, flash = flash, crackle = crackle, flashUntil = 0 }
end

function MechAnimator:_step(dt: number)
	for mech, rig in self.rigs do
		if mech.Parent and mech.PrimaryPart then
			self:_animate(mech, rig, dt)
		end
	end
end

function MechAnimator:_animate(mech: Model, rig, dt: number)
	local A = self.config.MechAnimation
	local root = mech.PrimaryPart
	local info = self.getLocalInfo(mech)

	local piloted = (mech:GetAttribute("PilotId") or 0) ~= 0
	local stateName = if info then info.stateName elseif piloted then mech:GetAttribute("MoveState") else "Grounded"
	local jets = if info then info.jetting else (piloted and mech:GetAttribute("Jets") == true)
	local wallSide = if info then info.wallSide else (mech:GetAttribute("WallSide") or 0)
	local spin = if info then info.spin else (mech:GetAttribute("Spin") or 0)
	local aimPitch = if info then info.aimPitch else (mech:GetAttribute("AimPitch") or 0)
	local destroyed = mech:GetAttribute("Destroyed") == true
	local kneel = mech:GetAttribute("Kneel") == true
	local heat = if destroyed then 0 elseif info then info.heat else (mech:GetAttribute("Heat") or 0)

	-- Punch timing: your own from the client; others' from the Punch counter (the server
	-- bumps it when the hit lands, so start them partway into the wind-up).
	local P = self.config.Mech.Punch
	local punchCount = mech:GetAttribute("Punch") or 0
	if punchCount ~= rig.punchCount then
		rig.punchCount = punchCount
		if not info then
			rig.punchStart = os.clock() - P.WindupTime * 0.6
		end
	end
	local punchTime = if info then info.punchTime elseif rig.punchStart then os.clock() - rig.punchStart else nil

	-- Kit state.
	local serverNow = Workspace:GetServerTimeNow()
	local swingCount = mech:GetAttribute("Swing") or 0
	if swingCount ~= rig.swingCount then
		rig.swingCount = swingCount
		if not info then
			rig.swingIndex += 1
			rig.swingStart = os.clock() - 0.05
		end
	end
	local swingTime, swingIndex
	if info then
		swingTime, swingIndex = info.swingTime, info.swingIndex or 0
	elseif rig.swingStart then
		swingTime, swingIndex = os.clock() - rig.swingStart, rig.swingIndex
	end
	local parrying = if info then info.parryTime ~= nil else (mech:GetAttribute("ParryUntil") or 0) > serverNow
	local stunned = not destroyed and (mech:GetAttribute("StunUntil") or 0) > serverNow
	local barrierUp = not destroyed and mech:GetAttribute("BarrierUp") == true
	local charging = not destroyed and (if info then info.chargeTime ~= nil else mech:GetAttribute("LaserCharging") == true)

	-- Sounds for other players' mechs (your own are played by MechClient).
	if not info then
		if jets and not rig.lastJets and rig.sounds.Jets then
			rig.sounds.Jets:Play()
		end
		if stateName == "Dashing" and rig.lastState ~= "Dashing" and rig.sounds.Dash then
			rig.sounds.Dash:Play()
		end
	end
	rig.lastJets = jets
	rig.lastState = stateName

	-- Velocity in the mech's own frame.
	local v = root.AssemblyLinearVelocity
	local localV = root.CFrame:VectorToObjectSpace(v)
	local speed = Vector3.new(v.X, 0, v.Z).Magnitude
	local forwardSpeed = -localV.Z

	local target = {}
	for _, key in POSE_KEYS do
		target[key] = 0
	end
	target.rightShoulder = aimPitch

	if destroyed then
		target.rootY = -1.5
		target.waistPitch = -25
		target.leftShoulder = -20
		target.rightShoulder = -30
	elseif kneel then
		target.rootY = -A.KneelDrop
		target.leftHip, target.rightHip = 75, 75
		target.leftKnee, target.rightKnee = -110, -110
		target.leftAnkle, target.rightAnkle = 35, 35
		target.waistPitch = -8
	elseif stateName == "Stomping" then
		target.waistPitch = -15
		target.leftHip, target.rightHip = -5, -5
		target.leftKnee, target.rightKnee = -5, -5
	elseif stateName == "Dashing" then
		target.waistPitch = -12
		target.leftHip, target.rightHip = -15, -20
		target.leftKnee, target.rightKnee = -30, -35
	elseif stateName == "WallRunning" or GROUNDED_STATES[stateName] then
		-- Walk / run cycle (also runs along walls).
		local amp = math.clamp(speed / 30, 0, 1.3)
		rig.phase = (rig.phase + speed * dt * 2 * math.pi / A.StrideLength) % (2 * math.pi)
		local phase = rig.phase
		local function leg(p: number)
			local hip = math.sin(p) * A.ThighSwing * amp
			local knee = -(5 + A.KneeBend * amp * math.max(0, math.cos(p)))
			return hip, knee, -(hip + knee) * 0.5
		end
		target.leftHip, target.leftKnee, target.leftAnkle = leg(phase)
		target.rightHip, target.rightKnee, target.rightAnkle = leg(phase + math.pi)
		target.rootY = -math.abs(math.sin(phase)) * A.BodyBob * amp
		target.leftShoulder = -target.leftHip * 0.4
		target.waistPitch = -math.clamp(forwardSpeed * A.LeanPerSpeed, -A.MaxLean, A.MaxLean)
		target.waistRoll = -localV.X * A.StrafeRoll
		if stateName == "WallRunning" then
			target.waistRoll += wallSide * A.WallRunRoll -- lean away from the wall
		end
	else
		-- Airborne: tuck, or hang while the jets burn.
		if jets then
			target.leftHip, target.rightHip = 8, 4
			target.leftKnee, target.rightKnee = -15, -20
			target.leftAnkle, target.rightAnkle = 15, 15
		else
			target.leftHip, target.rightHip = 20, 10
			target.leftKnee, target.rightKnee = -35, -45
			target.leftAnkle, target.rightAnkle = 10, 15
		end
		target.waistPitch = -math.clamp(forwardSpeed * A.LeanPerSpeed * 0.6, -A.MaxLean, A.MaxLean)
		target.waistRoll = -localV.X * A.StrafeRoll * 0.6
		target.leftShoulder = -10
	end

	if stunned then
		target.waistPitch -= 16
		target.waistRoll += math.sin(os.clock() * 40) * 3
		target.leftShoulder = -15
		target.rightShoulder = -25
	end
	if barrierUp then
		target.leftShoulder = 80 -- arm up behind the shield
		target.leftShoulderRoll = 20
	end
	if charging then
		target.waistPitch += 6
	end

	-- Smooth toward the target pose (fluid transitions between states).
	local pose = rig.pose
	for _, key in POSE_KEYS do
		pose[key] = expLerp(pose[key], target[key], A.Smoothing, dt)
	end
	pose.rightShoulder = if stunned then pose.rightShoulder else target.rightShoulder -- aim stays crisp

	-- Arc Blade: slash (keyframed) or parry guard, layered on the right arm.
	local rightPitch, rightYaw, rightRoll = pose.rightShoulder, 0, 0
	local swingTwist = 0
	if not destroyed then
		if swingTime then
			local side = if (swingIndex or 0) % 2 == 1 then 1 else -1
			local w, pitch, yaw, roll, twist = swingPose(swingTime, side, KitConfig.Sword.SwingInterval)
			if w <= 0 and not info then
				rig.swingStart = nil
			end
			rightPitch = lerp(rightPitch, pitch + pose.rightShoulder * 0.3, w)
			rightYaw, rightRoll, swingTwist = yaw * w, roll * w, twist * w
		elseif parrying then
			-- Blade across the front of the hull.
			rightPitch, rightYaw, rightRoll = 55, 55, 70
		end
	end

	-- Punch overlay (keyframed, not smoothed, so the swing stays snappy).
	local leftShoulder, leftRoll, waistYaw = pose.leftShoulder, pose.leftShoulderRoll, pose.waistYaw
	if punchTime and not destroyed then
		local W, S, R = P.WindupTime, P.StrikeTime, P.RecoverTime
		local from, to = A.PunchWindup, A.PunchStrike
		local weight, shoulder, roll, twist = 0, 0, 0, 0
		if punchTime < W then
			local a = punchTime / W
			local e = smoothstep(a)
			weight = math.min(1, a * 2.5)
			shoulder, roll, twist = from.Shoulder * e, from.Roll * e, from.Twist * e
		elseif punchTime < W + S then
			local e = 1 - (1 - (punchTime - W) / S) ^ 3
			weight = 1
			shoulder = from.Shoulder + (to.Shoulder - from.Shoulder) * e
			roll = from.Roll + (to.Roll - from.Roll) * e
			twist = from.Twist + (to.Twist - from.Twist) * e
		elseif punchTime < W + S + R then
			weight = 1 - smoothstep((punchTime - W - S) / R)
			shoulder, roll, twist = to.Shoulder, to.Roll, to.Twist
		else
			rig.punchStart = nil
		end
		leftShoulder += (shoulder - leftShoulder) * weight
		leftRoll += (roll - leftRoll) * weight
		waistYaw += (twist - waistYaw) * weight
	end

	-- Apply.
	local motors = rig.motors
	local function rotate(name: string, pitch: number, roll: number?, yaw: number?)
		local m = motors[name]
		if m then
			m.Transform = CFrame.Angles(math.rad(pitch), math.rad(yaw or 0), math.rad(roll or 0))
		end
	end
	if motors.RootJoint then
		motors.RootJoint.Transform = CFrame.new(0, pose.rootY, 0)
	end
	rotate("Waist", pose.waistPitch, pose.waistRoll, waistYaw + swingTwist)
	rotate("LeftHip", pose.leftHip)
	rotate("RightHip", pose.rightHip)
	rotate("LeftKnee", pose.leftKnee)
	rotate("RightKnee", pose.rightKnee)
	rotate("LeftAnkle", pose.leftAnkle)
	rotate("RightAnkle", pose.rightAnkle)
	rotate("LeftShoulder", leftShoulder, leftRoll)
	rotate("RightShoulder", rightPitch, rightRoll, rightYaw)

	-- Canopy hinge.
	local canopyTarget = if mech:GetAttribute("CanopyOpen") then 1 else 0
	rig.canopy = expLerp(rig.canopy, canopyTarget, 10, dt)
	rotate("Canopy", A.CanopyOpenAngle * rig.canopy)

	-- Minigun barrels spin up / down.
	rig.spinRate = expLerp(rig.spinRate, (if destroyed then 0 else spin) * A.BarrelSpinSpeed, 6, dt)
	rig.spinAngle = (rig.spinAngle + rig.spinRate * dt) % (2 * math.pi)
	if motors.BarrelSpin then
		motors.BarrelSpin.Transform = CFrame.Angles(0, 0, rig.spinAngle)
	end

	-- Thruster flames for jets and dashes.
	local flamesOn = not destroyed and (jets or stateName == "Dashing")
	if flamesOn ~= rig.flamesOn then
		rig.flamesOn = flamesOn
		for _, flame in rig.flames do
			flame.Transparency = if flamesOn then 0.15 else 1
			local light = flame:FindFirstChildWhichIsA("PointLight")
			if light then
				light.Enabled = flamesOn
			end
		end
	end

	-- Minigun barrels glow as they heat up.
	if math.abs(heat - rig.shownHeat) > 0.02 or (heat == 0 and rig.shownHeat ~= 0) then
		rig.shownHeat = heat
		local glow = math.clamp(heat, 0, 1) ^ 1.5
		for _, barrel in rig.barrels do
			barrel.part.Color = barrel.color:Lerp(A.HeatGlow, glow)
			barrel.part.Material = if heat > 0.5 then Enum.Material.Neon else barrel.material
		end
	end

	-- Barrier plate: fades in while raised.
	local barrier = rig.barrier
	if barrier then
		local shown = expLerp(rig.barrierShown, if barrierUp then 1 else 0, 18, dt)
		rig.barrierShown = shown
		local transparency = if shown < 0.02 then 1 else 1 - 0.7 * shown
		if math.abs(barrier.Transparency - transparency) > 0.01 then
			barrier.Transparency = transparency
		end
	end

	-- Repair drones orbit the hull.
	local drones = mech:FindFirstChild("Drones")
	if drones then
		local D = KitConfig.Drones
		local list = drones:GetChildren()
		local count = math.max(#list, 1)
		local clock = os.clock()
		for _, drone in list do
			local motor = drone:FindFirstChild("DroneMotor")
			if motor and motor:IsA("Motor6D") then
				local index = drone:GetAttribute("DroneIndex") or 1
				local angle = clock * D.OrbitSpeed + (index - 1) * (2 * math.pi / count)
				local bob = math.sin(clock * 3 + index) * 0.6
				motor.Transform = CFrame.new(math.cos(angle) * D.OrbitRadius, D.OrbitHeight + bob, math.sin(angle) * D.OrbitRadius)
					* CFrame.Angles(0, -angle, 0)
			end
		end
	end

	-- Sunder Laser charge glow.
	local emitter = rig.laserEmitter
	if emitter then
		local light = emitter:FindFirstChild("ChargeLight")
		if not light then
			light = Instance.new("PointLight")
			light.Name = "ChargeLight"
			light.Color = KitConfig.LaserPulse.Color
			light.Range = 18
			light.Brightness = 0
			light.Parent = emitter
		end
		local glow = if charging then 2 + math.sin(os.clock() * 30) * 1.5 + 4 else 0
		light.Brightness = expLerp(light.Brightness, glow, 12, dt)
	end

	-- Other players' Lance Beams (your own is drawn by MechBeam).
	local beamOn = not info and not destroyed and mech:GetAttribute("BeamOn") == true
	local beamEnd = mech:GetAttribute("BeamEnd")
	if beamOn and rig.beamMuzzle and typeof(beamEnd) == "Vector3" then
		local beamPart = rig.beamPart
		if not beamPart then
			beamPart = Instance.new("Part")
			beamPart.Name = "RemoteBeam"
			beamPart.Anchored = true
			beamPart.CanCollide = false
			beamPart.CanQuery = false
			beamPart.CanTouch = false
			beamPart.CastShadow = false
			beamPart.Material = Enum.Material.Neon
			beamPart.Shape = Enum.PartType.Cylinder
			beamPart.Color = Color3.fromRGB(150, 110, 255)
			rig.beamPart = beamPart
		end
		local from = rig.beamMuzzle.Position
		local length = (beamEnd - from).Magnitude
		if length > 0.1 then
			beamPart.Size = Vector3.new(length, 0.6, 0.6)
			beamPart.CFrame = CFrame.lookAt(from:Lerp(beamEnd, 0.5), beamEnd) * CFrame.Angles(0, math.pi / 2, 0)
			beamPart.Parent = Workspace.CurrentCamera
		end
	elseif rig.beamPart and rig.beamPart.Parent then
		rig.beamPart.Parent = nil
	end

	-- Battle damage: sparks below SparkBelow health, smoke (+ flames) below SmokeBelow,
	-- and smoke from the wreck.
	local damage = rig.damage
	if damage then
		local health = mech:GetAttribute("Health") or 0
		local maxHealth = math.max(mech:GetAttribute("MaxHealth") or 1, 1)
		local fraction = health / maxHealth
		local A2 = self.config.MechAnimation
		local sparkBelow, smokeBelow = A2.SparkBelow or 0.5, A2.SmokeBelow or 0.25
		local sparking = not destroyed and fraction <= sparkBelow
		local smoking = destroyed or fraction <= smokeBelow
		for _, sparks in damage.sparks do
			if sparks.Enabled ~= sparking then
				sparks.Enabled = sparking
			end
		end
		for _, smoke in damage.smokes do
			if smoke.Enabled ~= smoking then
				smoke.Enabled = smoking
			end
			-- Denser the worse it gets.
			smoke.Rate = if destroyed then 35 else 25 + 25 * (1 - math.clamp(fraction / smokeBelow, 0, 1))
		end
		local burning = smoking and not destroyed
		if damage.flames.Enabled ~= burning then
			damage.flames.Enabled = burning
		end
		-- Crackle: bursts of sparks with a flash of light, more often as health drops.
		local clock = os.clock()
		if sparking and clock >= rig.nextSparkBurst then
			rig.nextSparkBurst = clock + 0.15 + math.random() * (0.25 + fraction * 1.2)
			local source = damage.sparks[math.random(1, #damage.sparks)]
			source:Emit(math.random(18, 34))
			damage.flash.Brightness = 6
			damage.flashUntil = clock + 0.07
			if damage.crackle then
				damage.crackle.PlaybackSpeed = 0.9 + math.random() * 0.3
				damage.crackle:Play()
			end
		end
		if damage.flash.Brightness > 0 and clock >= damage.flashUntil then
			damage.flash.Brightness = 0
		end
	end

	-- Shield glow fades as it's worn down; gone when broken.
	local shield = rig.shield
	if shield then
		local current = mech:GetAttribute("Shield") or 0
		local max = math.max(mech:GetAttribute("MaxShield") or 1, 1)
		shield.Transparency = if current > 0 and not destroyed then 0.85 - 0.3 * (current / max) else 1
	end
end

function MechAnimator:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self.rigs)
end

return MechAnimator
