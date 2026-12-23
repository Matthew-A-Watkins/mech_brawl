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

	Poses (springs with a little overshoot; the stride is layered on top): a heavy walk /
	run cycle (fast swing, planted push, knee lift, toe-off, body dropping onto each
	footfall and swaying over the planted leg, hips twisting against the shoulders;
	onFootfall(mech, strength, side) fires per step), landing squash, air tuck / reach,
	jets (legs trail and swing like a pendulum, body pitched into the flight), dash
	(lunge), stomp (knees up, hunched), slide, wall run (lean away from the wall), kneel (boarding),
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
local MechFX = require(script.Parent:WaitForChild("MechFX"))
local LanceBeamFX = require(script.Parent:WaitForChild("LanceBeamFX"))

-- Power aura colour for a mech's strongest kit category (3+ stars).
local AURA_COLORS = {
	Weapon = Color3.fromRGB(255, 110, 60),
	Special = Color3.fromRGB(200, 120, 255),
	Movement = Color3.fromRGB(90, 220, 255),
	Defense = Color3.fromRGB(110, 255, 150),
}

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

	self.dirty = {} -- [mech] = true: (re)build its rig next frame
	self.watch = {} -- [mech] = DescendantAdded connection
	self.retryAt = {} -- [mech] = clock: when to re-check an incomplete rig

	local folder = Workspace:WaitForChild("Mechs")
	local function add(mech: Instance)
		if mech:IsA("Model") then
			-- Parts can arrive after the model (replication / streaming, refits): any new
			-- joint, flame or barrel rebuilds the rig, so no mech is left rigid.
			self.dirty[mech] = true
			if self.watch[mech] then
				self.watch[mech]:Disconnect()
			end
			self.watch[mech] = mech.DescendantAdded:Connect(function(descendant)
				if descendant:IsA("Motor6D") or (descendant:IsA("BasePart") and (descendant.Name == "Flame" or descendant.Name == "Barrel")) then
					self.dirty[mech] = true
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
			if rig and rig.beamFx then
				rig.beamFx:Destroy()
			end
			if rig and rig.chargeOrb then
				rig.chargeOrb.folder:Destroy()
			end
			self.rigs[mech] = nil
			self.dirty[mech] = nil
			self.retryAt[mech] = nil
			if self.watch[mech] then
				self.watch[mech]:Disconnect()
				self.watch[mech] = nil
			end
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
	local pose, poseVelocity = {}, {}
	for _, key in POSE_KEYS do
		pose[key] = 0
		poseVelocity[key] = 0
	end

	-- STAR FLAIR (local effects, scaled by the kit's star levels).
	local movementStars = MechFX.Stars(mech, "Movement")
	local movementPower = MechFX.Power(movementStars)
	-- Jet exhaust: a plume of sparks out of every thruster, hotter (blue-white) at 4-5.
	local jetColor = if movementStars >= 4 then Color3.fromRGB(140, 200, 255) else Color3.fromRGB(255, 160, 70)
	local flameEmitters = {}
	for _, flame in flames do
		local old = flame:FindFirstChild("FXExhaust")
		if old then
			old:Destroy()
		end
		local plume = Instance.new("ParticleEmitter")
		plume.Name = "FXExhaust"
		plume.Color = ColorSequence.new(Color3.new(1, 1, 1), jetColor)
		plume.LightEmission = 1
		plume.Rate = 30 * movementPower
		plume.Lifetime = NumberRange.new(0.12, 0.25 + 0.04 * movementStars)
		plume.Speed = NumberRange.new(20, 35 * movementPower)
		plume.SpreadAngle = Vector2.new(8, 8)
		plume.EmissionDirection = Enum.NormalId.Bottom
		plume.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9 * movementPower), NumberSequenceKeypoint.new(1, 0) })
		plume.Enabled = false
		plume.Parent = flame
		table.insert(flameEmitters, plume)
		if movementStars >= 4 then
			flame.Color = flame.Color:Lerp(jetColor, 0.6)
		end
	end

	-- Sword: a glowing slash trail along the blade, wider and longer-lived with stars.
	local swordTrail = nil
	local blade = mech:FindFirstChild("Blade", true)
	if blade and blade:IsA("BasePart") then
		local weaponStars = MechFX.Stars(mech, "Weapon")
		for _, child in blade:GetChildren() do
			if child.Name:sub(1, 7) == "FXSlash" then
				child:Destroy() -- from an earlier rebuild of this rig
			end
		end
		local long = math.max(blade.Size.X, blade.Size.Y, blade.Size.Z)
		local axis = if long == blade.Size.Z then Vector3.zAxis elseif long == blade.Size.Y then Vector3.yAxis else Vector3.xAxis
		local a0 = Instance.new("Attachment")
		a0.Name = "FXSlash"
		a0.Position = axis * long * 0.45
		a0.Parent = blade
		local a1 = Instance.new("Attachment")
		a1.Name = "FXSlashTip"
		a1.Position = -axis * long * 0.45
		a1.Parent = blade
		local trail = Instance.new("Trail")
		trail.Name = "FXSlashTrail"
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Lifetime = 0.12 + 0.05 * weaponStars
		trail.LightEmission = 1
		local edge = MechFX.Tint(Color3.fromRGB(90, 255, 230), weaponStars)
		trail.Color = ColorSequence.new(Color3.new(1, 1, 1), edge)
		trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
		trail.WidthScale = NumberSequence.new(1, 0.3)
		trail.FaceCamera = true
		trail.Enabled = false
		trail.Parent = blade
		swordTrail = trail
	end

	-- Power aura: a mech with 3+ stars anywhere crackles with its best category's colour.
	local aura = nil
	local best, bestStars = nil, 0
	for category in AURA_COLORS do
		local stars = MechFX.Stars(mech, category)
		if stars > bestStars then
			best, bestStars = category, stars
		end
	end
	local hull = mech:FindFirstChild("Hull")
	if hull and hull:IsA("BasePart") and best and bestStars >= 3 then
		for _, child in hull:GetChildren() do
			if child.Name == "FXAura" or child.Name == "FXAuraLight" then
				child:Destroy()
			end
		end
		local color = AURA_COLORS[best]
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "FXAura"
		emitter.Color = ColorSequence.new(Color3.new(1, 1, 1), color)
		emitter.LightEmission = 1
		emitter.Rate = 4 * (bestStars - 2) ^ 1.6
		emitter.Lifetime = NumberRange.new(0.5, 1)
		emitter.Speed = NumberRange.new(2, 6)
		emitter.SpreadAngle = Vector2.new(180, 180)
		emitter.Acceleration = Vector3.new(0, 8, 0)
		emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
		emitter.Parent = hull
		local light = Instance.new("PointLight")
		light.Name = "FXAuraLight"
		light.Color = color
		light.Range = 10 + 4 * bestStars
		light.Brightness = 0.6
		light.Parent = hull
		aura = { emitter = emitter, light = light, stars = bestStars }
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
		poseVelocity = poseVelocity,
		flameEmitters = flameEmitters,
		swordTrail = swordTrail,
		aura = aura,
		movementStars = movementStars,
		phase = 0,
		cycle = 0,
		squash = 0,
		squashVelocity = 0,
		lastVy = 0,
		wasGrounded = true,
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
		beamFx = nil,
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

-- Joints every mech must have before it can animate.
local REQUIRED_MOTORS = { "Waist", "LeftHip", "RightHip", "LeftKnee", "RightKnee" }

local function complete(rig): boolean
	for _, name in REQUIRED_MOTORS do
		local motor = rig.motors[name]
		if not motor or not motor.Parent then
			return false
		end
	end
	return true
end

function MechAnimator:_step(dt: number)
	-- (Re)build rigs for new / changed mechs, keeping the pose so nothing snaps.
	local now = os.clock()
	for mech in self.dirty do
		self.dirty[mech] = nil
		if mech.Parent then
			local old = self.rigs[mech]
			local rig = self:_buildRig(mech)
			if old then
				rig.pose, rig.poseVelocity, rig.phase, rig.cycle = old.pose, old.poseVelocity, old.phase, old.cycle
				rig.beamFx = old.beamFx
				rig.beamRamp = old.beamRamp
				rig.chargeOrb = old.chargeOrb
			end
			self.rigs[mech] = rig
		end
	end
	for mech, rig in self.rigs do
		if not complete(rig) and now >= (self.retryAt[mech] or 0) then
			self.retryAt[mech] = now + 0.5
			self.dirty[mech] = true -- still missing joints: look again shortly
		end
	end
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
	-- Dash: an afterimage left behind and a ring blown out the back.
	if stateName == "Dashing" and rig.lastState ~= "Dashing" and not destroyed then
		local stars = rig.movementStars
		local color = MechFX.Tint(Color3.fromRGB(90, 220, 255), stars)
		MechFX.Afterimage(mech, color, 0.3 + 0.06 * stars, 10 + 4 * stars)
		if stars >= 2 then
			local back = -root.AssemblyLinearVelocity
			if back.Magnitude > 1 then
				MechFX.Shockwave(root.Position + back.Unit * 4, 6 + 2 * MechFX.Power(stars), color, 0.3, 0.3, back.Unit)
			end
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
	local t = os.clock()
	local grounded = GROUNDED_STATES[stateName] == true
	local walking = not destroyed and not kneel and (grounded or stateName == "WallRunning") and stateName ~= "Sliding"

	-- Landing: squash on touchdown, scaled by how hard it came down.
	if grounded and not rig.wasGrounded and rig.lastVy < -20 then
		local impact = math.min(-rig.lastVy, 120)
		rig.squashVelocity -= impact * A.LandSquash
		-- Hard landings slam: dust and a ring, bigger with Movement stars.
		if impact > 45 then
			local feet = root.Position - Vector3.new(0, 8, 0)
			local power = MechFX.Power(rig.movementStars)
			MechFX.Dust(feet, 2.5 * power, 8 + rig.movementStars * 3)
			MechFX.Shockwave(feet, (impact / 10) * power, Color3.fromRGB(210, 195, 170), 0.4, 0.3)
			MechFX.Shake(feet, impact / 30 * power, 120)
		end
	end
	rig.wasGrounded = grounded
	rig.lastVy = v.Y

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
		-- Slam: knees up, hunched over, fist cocked.
		target.waistPitch = -24
		target.leftHip, target.rightHip = 35, 35
		target.leftKnee, target.rightKnee = -60, -60
		target.leftAnkle, target.rightAnkle = 20, 20
		target.leftShoulder = 60
	elseif stateName == "Dashing" then
		-- Lunge: thrown forward, legs split wide, arm flung back.
		target.waistPitch = -20
		target.leftHip, target.rightHip = -30, 35
		target.leftKnee, target.rightKnee = -45, -25
		target.leftAnkle, target.rightAnkle = 20, 0
		target.leftShoulder = -35
		target.leftShoulderRoll = -15
	elseif walking then
		-- Lean into speed and strafes; wall runs lean off the wall. (The stride itself is
		-- layered on below.)
		target.waistPitch = -math.clamp(forwardSpeed * A.LeanPerSpeed, -A.MaxLean, A.MaxLean)
		target.waistRoll = -localV.X * A.StrafeRoll
		if stateName == "WallRunning" then
			target.waistRoll += wallSide * A.WallRunRoll
		end
		if stateName == "Sprinting" then
			target.waistPitch -= 4
		end
		target.leftKnee, target.rightKnee = -6, -6 -- never locked straight
		target.leftAnkle, target.rightAnkle = 3, 3
	elseif stateName == "Sliding" then
		target.rootY = -1.2
		target.waistPitch = 10
		target.leftHip, target.rightHip = 55, 15
		target.leftKnee, target.rightKnee = -15, -90
		target.leftAnkle, target.rightAnkle = 10, 40
		target.leftShoulderRoll = -35
	elseif jets then
		-- Flying: legs trail behind the motion and swing like a pendulum, body pitched
		-- into the flight, thrust shudder.
		local sway = math.sin(t * 2.6)
		local trail = math.clamp(forwardSpeed * 0.9, -30, 45)
		target.leftHip, target.rightHip = -trail * 0.6 + 4 + sway * 5, -trail * 0.6 - sway * 5
		target.leftKnee, target.rightKnee = -18 - sway * 6, -26 + sway * 6
		target.leftAnkle, target.rightAnkle = 22, 22
		target.waistPitch = -math.clamp(forwardSpeed * A.LeanPerSpeed * 1.4, -A.MaxLean, A.MaxLean * 1.8)
		target.waistRoll = -localV.X * A.StrafeRoll * 1.3
		target.rootY = math.sin(t * 7) * 0.12
		target.leftShoulder = -18
		target.leftShoulderRoll = -12
	else
		-- Falling / rising: tuck going up, legs reaching down to land coming down.
		local rise = math.clamp(v.Y / 40, -1, 1)
		if rise > 0 then
			target.leftHip, target.rightHip = 40 * rise, 18 * rise
			target.leftKnee, target.rightKnee = -70 * rise, -45 * rise
			target.leftAnkle, target.rightAnkle = 20, 15
		else
			local fall = -rise
			target.leftHip, target.rightHip = 12 + 8 * fall, -6 * fall
			target.leftKnee, target.rightKnee = -22, -14
			target.leftAnkle, target.rightAnkle = 6, 10
			target.leftShoulder = 20 * fall
			target.leftShoulderRoll = -25 * fall
		end
		target.waistPitch = -math.clamp(forwardSpeed * A.LeanPerSpeed * 0.6, -A.MaxLean, A.MaxLean)
		target.waistRoll = -localV.X * A.StrafeRoll * 0.6
	end

	if stunned then
		target.waistPitch -= 16
		target.waistRoll += math.sin(t * 40) * 3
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

	-- Every channel springs toward its target: heavy, with a little overshoot.
	local pose, poseVelocity = rig.pose, rig.poseVelocity
	local steps = math.max(1, math.ceil(dt * 240))
	local h = dt / steps
	for _, key in POSE_KEYS do
		local x, vel, goal = pose[key], poseVelocity[key], target[key]
		for _ = 1, steps do
			vel += ((goal - x) * A.PoseStiffness - vel * A.PoseDamping) * h
			x += vel * h
		end
		pose[key], poseVelocity[key] = x, vel
	end
	pose.rightShoulder = if stunned then pose.rightShoulder else target.rightShoulder -- aim stays crisp

	-- Landing squash spring.
	rig.squashVelocity += (-rig.squash * 160 - rig.squashVelocity * 11) * dt
	rig.squash += rig.squashVelocity * dt

	-- STRIDE, layered on the sprung pose so it never smears: the hip swings forward
	-- quickly and pushes back slowly (planted), the knee lifts on the swing, the toes
	-- push off, the body drops onto each footfall and sways over the planted leg, and
	-- the hips twist against the shoulders.
	rig.cycle = expLerp(rig.cycle, if walking and speed > 1 then 1 else 0, A.CycleSmoothing, dt)
	local amp = math.clamp(speed / 30, 0, 1.3) * rig.cycle
	local previousPhase = rig.phase
	rig.phase = (rig.phase + speed * dt * 2 * math.pi / A.StrideLength) % (2 * math.pi)
	local phase = rig.phase
	local function leg(p: number)
		local swingForward = math.max(0, math.cos(p)) -- hip moving forward = foot in the air
		local hip = (math.sin(p) + 0.18 * math.sin(2 * p)) * A.ThighSwing * amp
		local knee = -A.KneeBend * amp * swingForward ^ 1.4
		local ankle = -(hip + knee) * 0.55 + 14 * amp * math.max(0, -math.cos(p)) ^ 3 -- toe-off
		return hip, knee, ankle
	end
	local lHip, lKnee, lAnkle = leg(phase)
	local rHip, rKnee, rAnkle = leg(phase + math.pi)
	-- Footfalls at phase pi/2 (left) and 3pi/2 (right): body lowest just after each.
	local fall = 0.5 + 0.5 * math.cos(2 * phase - math.pi - 0.35)
	local out = table.clone(pose)
	out.leftHip += lHip
	out.rightHip += rHip
	out.leftKnee += lKnee
	out.rightKnee += rKnee
	out.leftAnkle += lAnkle
	out.rightAnkle += rAnkle
	out.rootY += -fall * A.BodyBob * amp + rig.squash
	out.leftKnee += rig.squash * 25
	out.rightKnee += rig.squash * 25
	out.waistRoll += math.cos(phase) * A.StepSway * amp -- over the planted leg
	out.waistYaw += -math.sin(phase) * A.StepTwist * amp
	out.leftShoulder += -lHip * A.ArmSwing
	-- Heavy footfalls: your own mech's camera thumps (MechClient listens).
	if amp > 0.15 and self.onFootfall then
		local function crossedPhase(mark: number)
			local a, b = previousPhase, phase
			if b < a then
				b += 2 * math.pi
			end
			return (a < mark and b >= mark) or (a < mark + 2 * math.pi and b >= mark + 2 * math.pi)
		end
		if crossedPhase(math.pi / 2) or crossedPhase(3 * math.pi / 2) then
			self.onFootfall(mech, amp, if crossedPhase(math.pi / 2) then -1 else 1)
			if amp > 0.7 and stateName ~= "WallRunning" then
				MechFX.Dust(root.Position - Vector3.new(0, 8, 0), 1.5 * MechFX.Power(rig.movementStars), 3 + rig.movementStars)
			end
		end
	end

	-- Arc Blade: slash (keyframed) or parry guard, layered on the right arm.
	local rightPitch, rightYaw, rightRoll = out.rightShoulder, 0, 0
	local swingTwist = 0
	if not destroyed then
		if swingTime then
			local side = if (swingIndex or 0) % 2 == 1 then 1 else -1
			local w, pitch, yaw, roll, twist = swingPose(swingTime, side, KitConfig.Sword.SwingInterval)
			if w <= 0 and not info then
				rig.swingStart = nil
			end
			rightPitch = lerp(rightPitch, pitch + out.rightShoulder * 0.3, w)
			rightYaw, rightRoll, swingTwist = yaw * w, roll * w, twist * w
		elseif parrying then
			-- Blade across the front of the hull.
			rightPitch, rightYaw, rightRoll = 55, 55, 70
		end
	end

	-- Punch overlay (keyframed, not smoothed, so the swing stays snappy).
	local leftShoulder, leftRoll, waistYaw = out.leftShoulder, out.leftShoulderRoll, out.waistYaw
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
		motors.RootJoint.Transform = CFrame.new(0, out.rootY, 0)
	end
	rotate("Waist", out.waistPitch, out.waistRoll, waistYaw + swingTwist)
	rotate("LeftHip", out.leftHip)
	rotate("RightHip", out.rightHip)
	rotate("LeftKnee", out.leftKnee)
	rotate("RightKnee", out.rightKnee)
	rotate("LeftAnkle", out.leftAnkle)
	rotate("RightAnkle", out.rightAnkle)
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
		for _, plume in rig.flameEmitters do
			plume.Enabled = flamesOn
		end
		rig.flamesOn = flamesOn
		for _, flame in rig.flames do
			flame.Transparency = if flamesOn then 0.15 else 1
			local light = flame:FindFirstChildWhichIsA("PointLight")
			if light then
				light.Enabled = flamesOn
			end
		end
	end

	-- Sword slash trail while swinging / parrying.
	if rig.swordTrail then
		local slashing = not destroyed and (swingTime ~= nil or parrying)
		if rig.swordTrail.Enabled ~= slashing then
			rig.swordTrail.Enabled = slashing
		end
	end
	-- Power aura breathes.
	if rig.aura then
		rig.aura.light.Brightness = 0.5 + 0.4 * rig.aura.stars * (0.5 + 0.5 * math.sin(os.clock() * 3))
		rig.aura.emitter.Enabled = not destroyed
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

	-- Sunder Laser charge: an energy orb swells at the emitter, energy streams into it
	-- from all around, and lightning crackles onto it as it nears full.
	local emitter = rig.laserEmitter
	if emitter then
		local L = KitConfig.LaserPulse
		local light = emitter:FindFirstChild("ChargeLight")
		if not light then
			light = Instance.new("PointLight")
			light.Name = "ChargeLight"
			light.Color = L.Color
			light.Range = 18
			light.Brightness = 0
			light.Parent = emitter
		end
		if charging and not rig.chargeStart then
			rig.chargeStart = os.clock()
		elseif not charging then
			rig.chargeStart = nil
		end
		local progress = 0
		if charging then
			local elapsed = if info and info.chargeTime then info.chargeTime else os.clock() - (rig.chargeStart or os.clock())
			progress = math.clamp(elapsed / L.ChargeTime, 0, 1)
		end
		local stars = MechFX.Stars(mech, "Special")
		local power = MechFX.Power(stars)
		local color = MechFX.Tint(L.Color, stars)
		light.Color = color
		light.Range = 18 + 20 * progress
		light.Brightness = expLerp(light.Brightness, if charging then 3 + 9 * progress + math.sin(os.clock() * 30) * 1.5 else 0, 12, dt)

		local orb = rig.chargeOrb
		if charging then
			if not orb then
				local core = Instance.new("Part")
				core.Name = "ChargeOrb"
				core.Shape = Enum.PartType.Ball
				core.Anchored = true
				core.CanCollide = false
				core.CanQuery = false
				core.CanTouch = false
				core.CastShadow = false
				core.Material = Enum.Material.Neon
				core.Color = Color3.new(1, 1, 1)
				local glow = core:Clone()
				glow.Name = "ChargeGlow"
				glow.Material = Enum.Material.ForceField
				glow.Color = color
				-- Energy pulled inward from a shell around the orb.
				local shell = core:Clone()
				shell.Name = "ChargeShell"
				shell.Transparency = 1
				local inflow = Instance.new("ParticleEmitter")
				inflow.Shape = Enum.ParticleEmitterShape.Sphere
				inflow.ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward
				inflow.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
				inflow.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
				inflow.LightEmission = 1
				inflow.Lifetime = NumberRange.new(0.25, 0.35)
				inflow.Speed = NumberRange.new(28, 40)
				inflow.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.6) })
				inflow.Orientation = Enum.ParticleOrientation.VelocityParallel
				inflow.Squash = NumberSequence.new(2)
				inflow.Parent = shell
				local folder = Instance.new("Folder")
				folder.Name = "ChargeFX"
				core.Parent, glow.Parent, shell.Parent = folder, folder, folder
				folder.Parent = Workspace.CurrentCamera
				orb = { folder = folder, core = core, glow = glow, shell = shell, inflow = inflow, nextBolt = 0 }
				rig.chargeOrb = orb
			end
			local at = emitter.Position
			local size = (0.6 + 5 * progress ^ 1.5) * power * (1 + math.sin(os.clock() * 40) * 0.08)
			orb.core.Size = Vector3.one * size * 0.6
			orb.core.CFrame = CFrame.new(at)
			orb.glow.Size = Vector3.one * size * 1.3
			orb.glow.CFrame = CFrame.new(at)
			orb.shell.Size = Vector3.one * (10 + 6 * power)
			orb.shell.CFrame = CFrame.new(at)
			orb.inflow.Rate = 40 + 160 * progress * power
			if progress > 0.5 and os.clock() >= orb.nextBolt then
				orb.nextBolt = os.clock() + 0.12 - 0.08 * progress
				local out = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5).Unit
				MechFX.Lightning(at + out * (6 + 4 * power), at, color, 0.2 * power, 0.1)
			end
		elseif orb then
			orb.folder:Destroy()
			rig.chargeOrb = nil
		end
	end

	-- Other players' Lance Beams (your own is drawn by MechBeam).
	local beamOn = not info and not destroyed and mech:GetAttribute("BeamOn") == true
	local beamEnd = mech:GetAttribute("BeamEnd")
	if beamOn and rig.beamMuzzle and typeof(beamEnd) == "Vector3" then
		-- Same inferno-style beam as the pilot sees, from the server's lock ramp
		-- (smoothed, since it arrives in tenths).
		if not rig.beamFx then
			rig.beamFx = LanceBeamFX.new()
		end
		rig.beamRamp = expLerp(rig.beamRamp or 0, mech:GetAttribute("BeamRamp") or 0, 8, dt)
		rig.beamFx:Draw(rig.beamMuzzle.Position, beamEnd, rig.beamRamp, MechFX.Stars(mech, "Weapon"), dt)
	elseif rig.beamFx then
		rig.beamFx:Hide()
		rig.beamRamp = 0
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
	for _, connection in self.watch do
		connection:Disconnect()
	end
	table.clear(self.watch)
	table.clear(self.rigs)
end

return MechAnimator
