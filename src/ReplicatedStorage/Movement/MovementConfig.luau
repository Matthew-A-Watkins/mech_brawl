--[[
	MovementConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > MovementConfig

	Every tuning value for the movement system lives here. Nothing in this file is
	logic; change values, press Play, feel the difference.

	UNITS
	  distance  = studs
	  time      = seconds
	  speed     = studs/second (Roblox default WalkSpeed is 16)
	  accel     = studs/second^2 (Workspace.Gravity default is 196.2)
	  angles    = degrees unless the name ends in "Rate" (radians/second)

	The controller is body-agnostic: a mech can get its own copy of this table with
	the same shape (e.g. `MechConfig = table.clone(MovementConfig)` + overrides) and
	pass it to MovementController.new(body, config).
]]

local Config = {}

--------------------------------------------------------------------------------
-- KEYBINDS (keyboard/mouse)
--------------------------------------------------------------------------------
Config.Keys = {
	Forward = { Enum.KeyCode.W },
	Backward = { Enum.KeyCode.S },
	Left = { Enum.KeyCode.A },
	Right = { Enum.KeyCode.D },
	Jump = { Enum.KeyCode.Space },
	Sprint = { Enum.KeyCode.LeftShift },
	Crouch = { Enum.KeyCode.C, Enum.KeyCode.LeftControl },
	Dash = { Enum.KeyCode.Q },
}

--------------------------------------------------------------------------------
-- GROUND MOVEMENT
--------------------------------------------------------------------------------
Config.Ground = {
	WalkSpeed = 16, -- Target speed with no modifier.
	SprintSpeed = 27, -- Target speed while holding Sprint.
	CrouchSpeed = 8, -- Target speed while crouch-walking.

	-- How fast you reach WalkSpeed / change direction. Higher = snappier.
	-- 120 means 0 -> 16 in ~0.13s.
	Acceleration = 120,

	-- How fast your velocity direction follows your input/camera at normal speeds (rad/s).
	-- Speed is preserved while turning, so walking speed stays constant as you look around.
	-- 20 rad/s = a 90 degree key change in ~0.08s. Higher = more instant.
	TurnRate = 20,

	-- How fast speed builds ABOVE WalkSpeed (the walk -> sprint ramp).
	-- 32 means 16 -> 27 in ~0.34s. This is what makes sprint "accelerate" instead of snap.
	SprintAcceleration = 32,

	-- Stopping force with no input. 90 means 27 -> 0 in 0.3s. Lower = slippery.
	Deceleration = 90,

	-- When you're faster than your target speed (after a bhop/slide/dash) the excess
	-- bleeds at this rate on the ground. This is the main "momentum vs. tightness" knob.
	-- 30 means landing at 45 with W held drops to sprint speed in ~0.6s.
	OverspeedFriction = 30,

	-- While above target speed you keep your speed and steer at this rate (rad/s).
	OverspeedTurnRate = 8,

	-- Pressing roughly opposite to your momentum (dot < ReverseDot) brakes instead of steering.
	ReverseDot = -0.35,
	BrakeDeceleration = 110,

	-- Surfaces steeper than this are walls (also written to Humanoid.MaxSlopeAngle).
	MaxSlopeAngle = 50,

	-- Below this slope angle the Humanoid handles vertical motion itself (keeps stairs
	-- and step-ups working). Above it we glue the character to the slope plane so
	-- running/sliding downhill at speed doesn't launch you off the ground.
	SlopeFollowMinAngle = 4,
}

--------------------------------------------------------------------------------
-- SPRINT
--------------------------------------------------------------------------------
Config.Sprint = {
	-- Apex/Titanfall style: sprint only counts if your input points mostly forward.
	RequiresForward = true,
	-- Minimum forward component of the (normalised) input. 0.5 allows W+A / W+D.
	ForwardThreshold = 0.5,
}

--------------------------------------------------------------------------------
-- JUMP & GRAVITY
--------------------------------------------------------------------------------
Config.Jump = {
	Velocity = 52, -- Upward launch speed. With the gravity below: ~5.7 stud jump, ~0.42s airtime.

	-- Extra gravity in the air (multiplier on Workspace.Gravity). >1 = less floaty.
	GravityMultiplier = 1.2, -- while rising
	FallGravityMultiplier = 1.45, -- while falling (snappier landings)

	BufferTime = 0.12, -- Jump pressed this long before landing still fires on landing.
	CoyoteTime = 0.1, -- You can still jump this long after walking off a ledge.
	GroundIgnoreTime = 0.12, -- After jumping, ignore ground contact this long (prevents re-grounding on frame 1).
}

--------------------------------------------------------------------------------
-- BUNNY HOP
--------------------------------------------------------------------------------
Config.Bhop = {
	-- Jump within this long after landing and ground friction is skipped entirely.
	Window = 0.1,

	-- Holding jump re-jumps on the first grounded frame.
	AutoHop = true,
	-- If false, only freshly-timed presses earn the perfect-hop speed bonus; holding
	-- jump still preserves speed (no friction) but doesn't add to it. Keeps it skill-based.
	AutoHopGetsBonus = false,

	-- Speed added on a perfect hop. Each consecutive perfect hop adds BaseGain * GainDecay^(n-1),
	-- so an infinite chain adds at most BaseGain / (1 - GainDecay) = 12.5 studs/s.
	BaseGain = 2.5,
	GainDecay = 0.8,

	MinSpeedForGain = 8, -- No bonus when hopping in place.
	MinAirTime = 0.2, -- Hops shorter than this (tiny bumps, stairs) never count as perfect.
}

--------------------------------------------------------------------------------
-- AIR CONTROL (Quake/Source air acceleration)
--------------------------------------------------------------------------------
Config.Air = {
	-- sv_airaccelerate equivalent. Multiplied by Ground.SprintSpeed internally.
	Acceleration = 12,

	-- The "30 units" air wish-speed cap from Source. THE strafe-gain knob:
	-- speed gained per tick of perfect strafing ~ SpeedCap^2 / (2 * speed).
	-- 2.2 => roughly +10 studs/s per second of perfect strafing at sprint speed.
	SpeedCap = 2.2,

	-- Holding only forward (no A/D) rotates your velocity toward the camera at this rate
	-- (rad/s, scaled by alignment^2, CPMA-style). Lets W + mouse steer without gaining speed.
	-- 0 disables.
	SteerRate = 3.0,

	-- Small amount of plain air control at low speed so a standing jump isn't helpless.
	LowSpeedControl = 8, -- studs/s you can reach in the air from ~0
	LowSpeedAcceleration = 40,

	-- Max rate pressing against your momentum can kill speed in the air. Keeps air
	-- control weaker than ground control (Ground.BrakeDeceleration).
	MaxBrake = 45,

	-- Exponential air drag per second (0 = none, Source has none).
	Drag = 0,
}

--------------------------------------------------------------------------------
-- SLIDE
--------------------------------------------------------------------------------
Config.Slide = {
	Enabled = true,
	StartSpeed = 18, -- Must be at least this fast to slide (sprinting qualifies, walking doesn't).
	EndSpeed = 11, -- Slide ends below this speed.

	Boost = 7, -- Speed burst on slide start.
	BoostCooldown = 1.25, -- Seconds before another slide can boost (stops crouch-spam).
	BoostMaxSpeed = 45, -- No boost if already this fast.

	Friction = 13, -- Constant deceleration while sliding. 13 => a sprint slide lasts ~1.7s on flat ground.
	BrakeDeceleration = 40, -- Holding S while sliding.
	GravityMultiplier = 1.6, -- Downhill pull while sliding (also slows you uphill).
	SteerRate = 1.75, -- rad/s of steering while sliding.

	JumpVelocityMultiplier = 1.0, -- Slide-jump height relative to a normal jump.
	AllowDash = true, -- Dash cancels slide.
}

--------------------------------------------------------------------------------
-- CROUCH / HITBOX
--------------------------------------------------------------------------------
Config.Crouch = {
	Enabled = true, -- false: crouch keys never crouch (the mech uses them for Stomp in the air).
	HeightReduction = 1.6, -- How much HipHeight drops when crouched/sliding (lowers torso/head collision).
	TransitionSpeed = 14, -- studs/s the hitbox moves between standing/crouched.
	CeilingProbeRadius = 0.85, -- Radius of the "can I stand up?" probe.
	HeadClearance = 0.15, -- Extra room required above the head to stand.
}

--------------------------------------------------------------------------------
-- DASH
--------------------------------------------------------------------------------
Config.Dash = {
	Enabled = true,
	Speed = 62, -- Speed during the dash.
	MinGain = 8, -- If already faster than Speed, dash at current + MinGain instead.
	Duration = 0.16,
	ExitSpeed = 34, -- Speed you keep after the dash (or your entry speed if that was higher).
	Cooldown = 3.0, -- Recharge time PER CHARGE.
	Charges = 2, -- Dashes stored. The meter refills one charge every Cooldown seconds.
	RechargeDelay = 0, -- After dashing (or using jets) the meter waits this long before refilling.
	BufferTime = 0.1, -- Dash pressed slightly before it's legal still fires.

	AllowInAir = true,
	MaxAirDashes = 2, -- Per airtime (resets on landing or touching a wall).
	LockVertical = true, -- Air dashes fly flat (no gravity during the dash).
	JumpCancel = true, -- Jump during a grounded dash to end it early and keep momentum.
	UseInputDirection = true, -- Dash toward WASD input; false = always camera-forward.

	-- Up-dash: dash while looking up (past MinPitch) to launch straight up - for
	-- scaling buildings. Works from the ground, the air and off a wall run.
	UpDash = {
		Enabled = true,
		MinPitch = 35, -- Degrees above the horizon.
		Speed = 72, -- Upward speed during the dash...
		Duration = 0.2, -- ...for this long (~14 studs)...
		ExitUpKeep = 0.55, -- ...then you carry this much of it (another ~4 studs).
		ForwardSpeed = 8, -- A little drift toward where you're looking.
	},
}

--------------------------------------------------------------------------------
-- JUMP JETS (mech): press jump in the air to thrust upward; drains the dash meter.
--------------------------------------------------------------------------------
Config.Jets = {
	Enabled = false,
	Acceleration = 0, -- Upward thrust (studs/s^2); must beat gravity to climb.
	MaxRiseSpeed = 0, -- Thrust stops adding once rising this fast.
	DrainPerSecond = 0, -- Dash charges burned per second of thrust.
	MinEnergyToStart = 0.25, -- Need at least this much meter to ignite.
	AirControlMultiplier = 1, -- Air acceleration while thrusting.
}

--------------------------------------------------------------------------------
-- STOMP (mech): press crouch in the air to slam down; damages on landing (server).
--------------------------------------------------------------------------------
Config.Stomp = {
	Enabled = false,
	Speed = 120, -- Downward speed of the slam.
	MinHeight = 6, -- Must be at least this high off the ground to start.
	HorizontalKeep = 0.4, -- Fraction of horizontal speed kept when the slam starts.
}

--------------------------------------------------------------------------------
-- WALL RUNNING: in the air, moving fast and roughly parallel to a wall, you latch on
-- and run along it with reduced gravity. Jump to kick off, crouch to drop.
--------------------------------------------------------------------------------
Config.WallRun = {
	Enabled = true, -- Jump at a wall while running along it to latch on; jump to kick off, crouch to drop.
	MinSpeed = 16, -- Horizontal speed needed to latch (sprint is 27).
	MinHeight = 2.5, -- Feet must be at least this high.
	ProbeDistance = 2.6, -- How far past the body's side a wall can be.
	MaxAngle = 55, -- Velocity must be within this many degrees of parallel to the wall.
	MaxTime = 3, -- Longest single run.
	Gravity = 0.08, -- Fraction of gravity at the start of a run...
	EndGravity = 0.6, -- ...easing up to this by MaxTime, so a run arcs down instead of hanging.
	MaxFallSpeed = 10, -- Downward speed limit while running.
	RunSpeed = 30, -- Along-wall speed builds toward this (faster entries keep their speed).
	Acceleration = 25,
	EntrySpeedKeep = 0.9, -- Latching at an angle keeps this much of your speed (not just the along-wall part).
	EntryMaxRise = 14, -- Rising when you latch: keep up to this much upward speed...
	EntryMaxFall = 2, -- ...falling: slow it to at most this.
	StickSpeed = 5, -- Gentle pull into the wall so you don't drift off it.
	LoseGrace = 0.12, -- The wall can drop out of the probe this long (gaps, window frames) before you let go.
	JumpOutSpeed = 26, -- Wall jump: push away from the wall...
	JumpUpVelocity = 45, -- ...and up...
	JumpLookBoost = 10, -- ...plus this much toward where you're looking.
	ReattachCooldown = 0.3, -- After leaving a wall, can't latch again for this long.
}

--------------------------------------------------------------------------------
-- SPEED CAPS
--------------------------------------------------------------------------------
Config.Caps = {
	SoftCap = 52, -- Above this, speed decays and gains shrink.
	SoftCapDecay = 0.6, -- Excess above SoftCap decays by e^(-0.6 t). Half-life ~1.15s.
	GainFalloff = 20, -- Gains above SoftCap are scaled by 1 / (1 + excess / GainFalloff).
	HardCap = 90, -- Absolute horizontal limit (the server check is based on this).
}

--------------------------------------------------------------------------------
-- COLLISION / SIMULATION
--------------------------------------------------------------------------------
Config.Collision = {
	-- Ground probe: extra reach below the feet. Larger when already grounded so walking
	-- down stairs/slopes doesn't flicker airborne (which would break the bhop window).
	GroundProbeTolerance = 0.35,
	GroundSnapDistance = 0.9,
	GroundProbeRadius = 0.6, -- Fallback spherecast for ledges where the centre ray misses.

	-- Wall sliding: velocity into walls is clipped so you slide along them.
	WallProbeRadius = 0.9,
	WallProbeSkin = 0.25,
	WallClipIterations = 3,
	StepHeight = 1.1, -- Obstacles shorter than this are left to the Humanoid's step-up.

	-- Blocked check (safety net for obstacles the wall probes miss). If your REAL speed,
	-- measured from position change, stays below BlockedSpeedRatio of your intended speed
	-- for BlockedTime AND the obstruction probe finds something solid, the part of your
	-- velocity pointing into it is removed. Set BlockedTime = math.huge to disable.
	BlockedSpeedRatio = 0.35,
	BlockedMinSpeed = 4,
	BlockedTime = 0.1,

	-- Real speed is measured over this window (physics runs at a fixed 240 Hz, so a
	-- single frame's position change is jittery at high FPS).
	MeasureWindow = 0.05,

	-- Obstruction probe: a thin box from just above the feet to the top of the head.
	ObstructionFloorClearance = 0.3, -- Ignore anything lower than this (tiny bumps, floor seams).
	ObstructionFootprint = 0.8, -- Box width/depth. Must stay smaller than the body.
	ObstructionProbeDistance = 1.1, -- How far ahead of the box to look.

	ZeroFrictionCharacter = true, -- Frictionless body parts: no sticking to walls mid-air.
}

Config.Simulation = {
	-- Velocity integration runs in fixed sub-steps so feel (esp. air strafing) is
	-- identical at 60, 144 or 240 FPS.
	SubstepRate = 120,
	MaxDeltaTime = 0.1, -- Clamp for hitches.
}

--------------------------------------------------------------------------------
-- CHARACTER-SPECIFIC (only CharacterBody reads these)
--------------------------------------------------------------------------------
Config.Character = {
	-- Character yaw follows the camera (shooter style). In first person the Humanoid does this
	-- natively; in third person the root is rotated each frame. false = face movement direction.
	RotateToCamera = true,
	AllowClimbing = true, -- Trusses/ladders (controller hands control to the Humanoid while climbing).
	DisableShiftLock = true, -- Server sets Player.DevEnableMouseLock = false (Shift is sprint).
}

--------------------------------------------------------------------------------
-- CAMERA FEEL
--------------------------------------------------------------------------------
Config.Camera = {
	FirstPerson = true, -- Forces Player.CameraMode = LockFirstPerson. false = default Roblox camera.

	BaseFov = 70,
	MaxFov = 92,
	FovStartSpeed = 18, -- FOV starts widening above this speed...
	FovFullSpeed = 75, -- ...and reaches MaxFov here.
	FovSmoothing = 6, -- Higher = FOV reacts faster.

	SlideDrop = 0.6, -- Extra camera drop while sliding (on top of the hitbox lowering).
	SlideTilt = 5, -- Roll (deg) while sliding.
	WallRunTilt = 12, -- Roll (deg) away from the wall while wall running.
	StrafeTilt = 1.25, -- Roll (deg) into A/D strafes. 0 disables.
	TiltSmoothing = 10,
	DropSmoothing = 12,

	DashFovKick = 7, -- FOV punch on dash (deg).
	DashPitchKick = 0.8, -- Small upward pitch on dash (deg).
	LandKickMinSpeed = 35, -- Fall speed needed for a landing dip.
	LandKickPerSpeed = 0.06, -- Degrees of dip per stud/s above LandKickMinSpeed.
	LandKickMax = 4,

	SpringStiffness = 170, -- Kick spring. Higher = quicker kicks.
	SpringDamping = 18, -- Lower = more wobble.
}

--------------------------------------------------------------------------------
-- ANIMATION / SOUND HOOKS
-- Fill in asset ids ("rbxassetid://123") when you have them. Empty string = disabled;
-- the hook still fires its signal so you can drive your own systems.
--------------------------------------------------------------------------------
Config.Feedback = {
	Animations = {
		Slide = "", -- Looped while sliding.
		Crouch = "", -- Looped while crouching (speed scales with movement).
		Dash = "",
		Land = "", -- Hard landings only.
	},
	Sounds = {
		Footstep = "",
		SlideScrape = "", -- Looped.
		DashWhoosh = "rbxassetid://93686285722006", -- Jetpack boost: assets/sfx/dash_jetpack.wav (made by tools/generate_sfx.py).
		Wind = "", -- Looped, volume scales with speed.
		Jump = "",
		Land = "",
	},

	StrideBase = 3.2, -- Distance between footsteps at 0 speed...
	StridePerSpeed = 0.1, -- ...plus this per stud/s (faster = longer strides).
	FootstepMinSpeed = 2,
	FootstepVolume = { Min = 0.25, Max = 0.8 }, -- Walk -> top speed.
	FootstepPitch = { Min = 0.95, Max = 1.2 },

	SlideScrapeVolume = 0.6,
	SlideScrapeFullSpeed = 40,

	WindMinSpeed = 30,
	WindFullSpeed = 85,
	WindMaxVolume = 0.6,
	WindSmoothing = 4,

	HardLandSpeed = 55, -- Fall speed that triggers the Land animation/sound.
}

--------------------------------------------------------------------------------
-- DEBUG
--------------------------------------------------------------------------------
Config.Debug = {
	HudToggleKey = Enum.KeyCode.F3,
	HudVisibleInStudio = true, -- Show automatically when playtesting in Studio.
}

--------------------------------------------------------------------------------
-- SERVER SANITY CHECK
--------------------------------------------------------------------------------
Config.AntiCheat = {
	Enabled = true,
	SampleInterval = 0.1, -- How often positions are sampled.
	Window = 1.0, -- Speed is averaged over this window (absorbs network bunching).

	-- Horizontal limit = HardCap * Tolerance + Allowance (+ the speed of the floor you're on).
	-- Defaults: 90 * 1.3 + 12 = 129 studs/s averaged over a second. Legit play cannot get near it.
	Tolerance = 1.3,
	Allowance = 12,
	MaxRiseSpeed = 120, -- Average upward speed limit (falling is never checked).

	TeleportDistance = 80, -- A single-sample jump this large counts as a heavy violation.

	PointsPerViolation = 1, -- Scaled up to 3x by how far over the limit.
	PointDecayPerSecond = 0.5,
	FlagThreshold = 4,

	-- "Flag": fire SpeedSanity.Flagged + warn. "Rubberband": also move them back to the last good spot.
	Action = "Flag",
	GraceAfterSpawn = 2,
	LogToOutput = true,
}

return Config
