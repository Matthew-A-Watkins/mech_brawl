--[[
	MechConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > MechConfig

	Every mech tuning value. The movement part starts as a copy of MovementConfig (so
	every key the shared MovementController reads exists) and overrides it below - a mech
	is heavy but fluid: fast, momentum-driven, 3 dash charges, jump jets on the same
	meter, stomp, and wall running. Mech-only sections (Mech, MechCamera, MechAnimation,
	MechSounds) are at the bottom.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Base = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("MovementConfig"))

local function isArray(t): boolean
	return #t > 0
end

local function deepCopy(t)
	local copy = {}
	for key, value in t do
		copy[key] = if typeof(value) == "table" then deepCopy(value) else value
	end
	return copy
end

-- Recursively overrides `target` with `source`. Arrays are replaced, not merged.
local function merge(target, source)
	for key, value in source do
		if typeof(value) == "table" and typeof(target[key]) == "table" and not isArray(value) then
			merge(target[key], value)
		else
			target[key] = value
		end
	end
	return target
end

local Config = merge(deepCopy(Base), {
	--------------------------------------------------------------------------------
	-- MOVEMENT (same meaning as MovementConfig; mech values)
	--------------------------------------------------------------------------------
	Ground = {
		WalkSpeed = 30,
		SprintSpeed = 46, -- Shift = boost run.
		Acceleration = 90, -- 0 -> 30 in ~0.33s: weighty start, but never sluggish.
		TurnRate = 12,
		SprintAcceleration = 45,
		Deceleration = 75,
		OverspeedFriction = 20, -- Momentum from dashes/jets/wall runs carries a long way.
		OverspeedTurnRate = 6,
		BrakeDeceleration = 95,
		MaxSlopeAngle = 45,
	},
	Jump = {
		Velocity = 58, -- ~6.9 stud hop before jets.
		GravityMultiplier = 1.25,
		FallGravityMultiplier = 1.55,
		CoyoteTime = 0.15,
		GroundIgnoreTime = 0.15,
	},
	Bhop = {
		AutoHop = false, -- Holding jump is for jets, not hopping.
		BaseGain = 0, -- No hop speed gain; the landing window still keeps momentum.
		Window = 0.12,
	},
	Air = {
		Acceleration = 10,
		SpeedCap = 3,
		SteerRate = 3,
		LowSpeedControl = 16,
		LowSpeedAcceleration = 45,
		MaxBrake = 35,
	},
	Slide = { Enabled = false },
	Crouch = { Enabled = false }, -- Crouch keys = Stomp (in the air).
	Dash = {
		Speed = 90,
		MinGain = 14,
		Duration = 0.2,
		ExitSpeed = 52,
		Charges = 3, -- The meter: 3 dashes...
		Cooldown = 1.8, -- ...each charge refills in 1.8s...
		RechargeDelay = 0.5, -- ...starting 0.5s after the last dash / jet burn.
		AllowInAir = true,
		MaxAirDashes = 3,
		LockVertical = true,
		JumpCancel = true,
		BufferTime = 0.12,
		UpDash = { Enabled = false }, -- Mechs have jump jets instead.
	},
	Jets = {
		Enabled = true,
		-- Rising gravity is ~245 and falling ~304, so this slows a fall, then climbs.
		Acceleration = 330,
		MaxRiseSpeed = 32,
		DrainPerSecond = 0.85, -- A full 3-charge meter = ~3.5s of thrust.
		MinEnergyToStart = 0.3,
		AirControlMultiplier = 1.8, -- Much better steering while thrusting.
	},
	Stomp = {
		Enabled = true,
		Speed = 140,
		MinHeight = 7,
		HorizontalKeep = 0.35,
	},
	WallRun = {
		Enabled = true,
		MinSpeed = 24,
		MinHeight = 4,
		ProbeDistance = 2.5,
		MaxAngle = 50,
		MaxTime = 3,
		Gravity = 0.12,
		MaxFallSpeed = 10,
		RunSpeed = 44,
		Acceleration = 30,
		JumpOutSpeed = 40,
		JumpUpVelocity = 55,
		ReattachCooldown = 0.35,
	},
	Caps = {
		SoftCap = 80,
		SoftCapDecay = 0.5,
		GainFalloff = 25,
		HardCap = 125,
	},
	Collision = {
		GroundProbeTolerance = 0.6,
		GroundSnapDistance = 1.8,
		GroundProbeRadius = 2,
		WallProbeRadius = 3.6, -- ~ hull half-width
		WallProbeSkin = 0.4,
		StepHeight = 3,
		BlockedMinSpeed = 8,
		BlockedTime = 0.12,
		ObstructionFloorClearance = 1.2,
		ObstructionFootprint = 3,
		ObstructionProbeDistance = 2,
	},
	Character = {
		RotateToCamera = true,
		TurnRate = 420, -- deg/s the mech body turns to follow the camera (torso/gun aim instantly).
		AllowClimbing = false,
	},
})

--------------------------------------------------------------------------------
-- MECH (server-authoritative combat, boarding, eject)
--------------------------------------------------------------------------------
Config.Mech = {
	-- Size of the mech. The model is built at 1x and scaled by this (Model:ScaleTo);
	-- every distance below that depends on the mech's size (ground / wall probes,
	-- camera, punch reach, animation strides...) is multiplied by it at the end of
	-- this file, so write them for a 1x mech.
	Scale = 1.5,

	Health = 2500,

	-- Cockpit shield: only hits on the cockpit from the FRONT touch it. It soaks those
	-- hits; once broken, cockpit hits go through to the pilot at a reduced rate.
	Shield = 400,
	ShieldRegenDelay = 5, -- Seconds after the last cockpit hit before it refills...
	ShieldRegenRate = 80, -- ...at this many points per second.
	PilotDamageMultiplier = 0.4, -- Pilot takes 40% of cockpit damage once the shield is down.
	CockpitFrontDot = 0.15, -- A cockpit hit only counts if it comes from in front.

	VentMultiplier = 2.5, -- Weak point on the back.
	WallDamageMultiplier = 2, -- Punches, slashes and stomps vs building walls (they're built to be smashed).

	-- Spawning (no mech respawn: one mech per life)
	AutoSpawn = true,
	SpawnDistance = 18, -- Studs in front of the pilot.
	AutoBoardOnSpawn = true, -- Start each life climbing into your mech.
	AutoBoardDelay = 0.6,
	OnlyOwnerCanBoard = false, -- Mechs and pilots are separate: anyone can climb into an empty mech (and it's theirs).

	-- Boarding: the mech kneels, the canopy opens, the pilot leaps in.
	BoardDistance = 18,
	BoardTime = 0.9, -- Server seats the pilot after this long.
	BoardJumpTime = 0.6, -- Length of the pilot's leap into the hatch.

	-- Eject: hold E. The pilot is thrown out of the hatch keeping the mech's momentum.
	EjectHoldTime = 0.45,
	EjectUpVelocity = 95,
	EjectForwardVelocity = 12,
	EjectMomentumKeep = 1,

	WreckTime = 4, -- A destroyed mech's wreck lingers this long.
	MovementMaxSpeed = 140, -- Speed check limit for the mech (pilot check is skipped while seated).

	Stomp = {
		Radius = 18,
		CenterDamage = 70, -- Falls off linearly to EdgeDamage at the edge.
		EdgeDamage = 20,
		MechDamageMultiplier = 0.6, -- Against other mechs.
		Knockback = 70, -- Outward impulse at the centre (halves toward the edge)...
		KnockbackUp = 40, -- ...plus this much upward.
		Cooldown = 1.2,
	},

	-- Punch: [F] or [V]. The left fist swings out in front of you (aim up/down to punch
	-- high or low). Hits everything in the box in front of the mech.
	Punch = {
		Keys = { Enum.KeyCode.F, Enum.KeyCode.V },
		WindupTime = 0.12, -- Arm cocks back...
		StrikeTime = 0.08, -- ...and swings; the hit lands at the end of the swing...
		RecoverTime = 0.3, -- ...then the arm settles back.
		Cooldown = 0.75, -- From one punch starting to the next.
		Reach = 15, -- Studs in front of the hull the hit box extends.
		Width = 11,
		Height = 18, -- Tall enough to reach pilots on the ground in front of you.
		Drop = 4, -- Hit box centre sits this far below the hull.
		PilotDamage = 100, -- Pilots on foot (one punch kills at full health).
		MechDamage = 220, -- Mech body; from behind it hits the vent (x VentMultiplier).
		BackDot = 0.35, -- How squarely behind a mech you must be for the vent hit.
		Lunge = 28, -- Forward velocity added to your mech when you punch.
		Knockback = 85, -- Pushes what you hit away...
		KnockbackUp = 30, -- ...and up.
		MechKnockbackMultiplier = 0.5, -- Mechs are heavy.
		OriginTolerance = 24, -- Server: punch origin must be this close to the mech's root.
		CooldownTolerance = 0.75, -- Server: accept punches this fraction of Cooldown apart.
	},
}

--------------------------------------------------------------------------------
-- THIRD-PERSON CAMERA
--------------------------------------------------------------------------------
Config.MechCamera = {
	PivotHeight = 8, -- Orbit pivot above the mech root (studs).
	Shoulder = 5, -- Over-the-right-shoulder offset.
	Distance = 22,
	MinPitch = -55,
	MaxPitch = 65,
	Sensitivity = 0.0045, -- Radians per pixel of mouse movement.
	TouchSensitivity = 1.6, -- Touch drags turn this much faster than the mouse.
	PadLookSpeed = 260, -- Right stick held all the way: degrees per second (yaw; pitch 75%).
	FollowSharpness = 20, -- How tightly the camera follows the mech (higher = tighter).
	CollisionRadius = 1.2,
	TransitionTime = 0.7, -- Blend in/out of the mech camera.

	BaseFov = 72,
	MaxFov = 92,
	FovStartSpeed = 35,
	FovFullSpeed = 115,
	FovSmoothing = 6,

	WallRunTilt = 10, -- Camera roll while wall running (degrees).
	TiltSmoothing = 8,
	SpringStiffness = 160,
	SpringDamping = 16,
	DashKick = 5, -- FOV punch on dash.
	LandShakePerSpeed = 0.04, -- Degrees of shake per stud/s of landing speed.
	StompShake = 4,
	FireShake = 0.25, -- Minigun per-shot shake (degrees).
	OverheatShake = 2,
	PunchShake = 3, -- On the swing.
	PunchHitShake = 5, -- Extra when it connects.
}

--------------------------------------------------------------------------------
-- PROCEDURAL ANIMATION (runs on every client for every mech)
--------------------------------------------------------------------------------
Config.MechAnimation = {
	StrideLength = 16, -- Studs per full walk cycle.
	ThighSwing = 34, -- Degrees.
	KneeBend = 55,
	BodyBob = 0.6, -- Studs the body drops onto each footfall.
	StepSway = 4, -- Degrees the body rolls over the planted leg.
	StepTwist = 7, -- Degrees the waist twists with the stride.
	ArmSwing = 0.5, -- Free arm swings this much against its leg.
	LandSquash = 0.06, -- Landing squash per stud/s of fall speed.
	LeanPerSpeed = 0.14, -- Degrees of forward lean per stud/s.
	MaxLean = 16,
	StrafeRoll = 0.12, -- Degrees of roll per stud/s sideways.
	WallRunRoll = 18,
	PoseStiffness = 110, -- Pose springs: heavy, with a little overshoot...
	PoseDamping = 13, -- ...that settles.
	CycleSmoothing = 6, -- How fast the stride fades in / out.
	FootfallShake = 1.2, -- Degrees of camera thump per step of your own mech at full stride.
	BarrelSpinSpeed = 30, -- Radians/s at full spin.
	CanopyOpenAngle = 80,
	KneelDrop = 3.2, -- How far the body lowers when kneeling.
	SparkBelow = 0.5, -- Health fraction: the hull starts sparking...
	SmokeBelow = 0.25, -- ...and smoking.
	HeatGlow = Color3.fromRGB(255, 90, 30), -- Barrels glow toward this as the minigun heats.

	-- Punch (degrees): left shoulder pitch / roll and waist twist at each key pose.
	PunchWindup = { Shoulder = -35, Roll = 0, Twist = 14 },
	PunchStrike = { Shoulder = 98, Roll = 14, Twist = -20 },
}

--------------------------------------------------------------------------------
-- SOUNDS (empty = silent)
--------------------------------------------------------------------------------
Config.MechSounds = {
	Dash = "rbxassetid://93686285722006", -- dash_jetpack
	Jets = "rbxassetid://93686285722006", -- dash_jetpack (played when the jets ignite)
	Stomp = "",
	Punch = "",
	PunchHit = "",
	Overheat = "",
	-- Kit
	Swing = "", -- Arc Blade slash
	SwingHit = "", -- slash / dash slash / ram connected
	Parry = "",
	Blink = "",
	Impact = "", -- Ram Dash contact
	Special = "", -- any special activating
	Lock = "", -- Swarm Rockets lock-on
	Laser = "", -- Sunder Laser fires
	DamageCrackle = "", -- 3D crackle on a damaged mech's spark bursts (heard by everyone nearby)
	Board = "",
	Eject = "",
	Destroyed = "",
}

--------------------------------------------------------------------------------
-- SIZE: scale every size-dependent distance by Mech.Scale (values above are for 1x).
--------------------------------------------------------------------------------
do
	local S = Config.Mech.Scale or 1
	local K = Config.Collision
	for _, key in {
		"GroundProbeTolerance",
		"GroundSnapDistance",
		"GroundProbeRadius",
		"WallProbeRadius",
		"StepHeight",
		"ObstructionFloorClearance",
		"ObstructionFootprint",
		"ObstructionProbeDistance",
	} do
		if typeof(K[key]) == "number" then
			K[key] *= S
		end
	end
	Config.WallRun.MinHeight *= S
	Config.WallRun.ProbeDistance *= S
	Config.Stomp.MinHeight *= S
	local Mc = Config.Mech
	Mc.SpawnDistance *= S
	Mc.BoardDistance *= S
	Mc.Stomp.Radius *= 1 + (S - 1) * 0.6 -- a bigger footprint, not a full 1.5x
	local P = Mc.Punch
	P.Reach *= S
	P.Width *= S
	P.Height *= S
	P.Drop *= S
	P.OriginTolerance *= S
	local C = Config.MechCamera
	C.PivotHeight *= S
	C.Shoulder *= S
	C.Distance *= S
	local A = Config.MechAnimation
	A.StrideLength *= S
	A.BodyBob *= S
	A.KneelDrop *= S
end

return Config
