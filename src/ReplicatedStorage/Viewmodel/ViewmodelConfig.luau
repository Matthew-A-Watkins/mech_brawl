--[[
	ViewmodelConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > ViewmodelConfig

	Tuning for the first-person hands + held item. Per-item hold poses live in the
	item modules (Items/Knife); everything here applies to every item.

	SPACES
	  Camera space: X = right, Y = up, -Z = forward (studs).
	  Rotations are in DEGREES as Vector3(pitch, yaw, roll).
	  Positive pitch = tip up, positive yaw = turn left, positive roll = lean left.
]]

local Config = {}

Config.Enabled = true

-- Hide the viewmodel when the camera is farther than this from its focus point, i.e. you've
-- zoomed out of first person. In first person the distance is ~0.5.
Config.FirstPersonDistance = 1.5

-- Roblox has one FOV for everything, so when MovementCamera widens FOV with speed the
-- hands would shrink and drift. This pulls them closer to keep their on-screen size.
Config.CompensateFov = true

-- Shrinks the whole viewmodel toward the camera. It looks IDENTICAL on screen (perspective
-- cancels out) but takes up less physical space, so it clips into walls much less.
-- Too small (< ~0.3) and the near clip plane starts cutting into the arm.
Config.Scale = 0.5

--------------------------------------------------------------------------------
-- ARMS
--------------------------------------------------------------------------------
Config.Arms = {
	UseCharacterSkin = true, -- Take the skin colour from your character's hands.
	SkinColor = Color3.fromRGB(234, 184, 146), -- Fallback / when UseCharacterSkin = false.
	GloveColor = Color3.fromRGB(38, 40, 44), -- nil = bare hands.
	SleeveColor = Color3.fromRGB(62, 70, 58),
	CuffColor = Color3.fromRGB(44, 50, 41),
}

--------------------------------------------------------------------------------
-- DRAW (equip) ANIMATION
--------------------------------------------------------------------------------
Config.Equip = {
	Duration = 0.5, -- Overshoots home at the end (easeOutBack).
	Offset = Vector3.new(0.05, -0.55, 0.25), -- Starts here (relative to the hold pose)...
	Rotation = Vector3.new(-55, 10, 25), -- ...rotated like this, then eases in.
}

--------------------------------------------------------------------------------
-- LOOK SWAY (hands lag behind mouse movement)
--------------------------------------------------------------------------------
Config.Sway = {
	-- Degrees of lag per (degree/second of turning) * spring stiffness. 5 => ~4 deg lag at 90 deg/s.
	Strength = 5,
	RollFactor = 0.9, -- Turning also rolls the hands (stylized: a good deal).
	MaxAngle = 10, -- Clamp (degrees).
	PositionFactor = 0.005, -- Studs of shift per degree of sway.
	Stiffness = 110,
	Damping = 11, -- Under-damped: the gun wobbles a little as it catches up.
}

--------------------------------------------------------------------------------
-- WALK BOB (a "smile" curve: low in the middle, high at each side)
--------------------------------------------------------------------------------
Config.Bob = {
	StudsPerCycle = 9, -- Distance for one left-right-left cycle (two footsteps).
	AmountX = 0.04,
	AmountY = 0.024,
	Roll = 2.2, -- Degrees.
	Pitch = 1.6, -- Degrees: dips on every footstep.
	Yaw = 1.8, -- Degrees: swings side to side with the stride (figure-8 with Pitch).
	SprintMultiplier = 1.9, -- Sprinting and wall running pump the gun much harder.
	CrouchMultiplier = 0.6,
	Smoothing = 8, -- How fast bob fades in/out when you start/stop.
}

Config.Idle = {
	BreathRate = 1.6, -- rad/s
	BreathAmount = 0.006,
}

--------------------------------------------------------------------------------
-- STATE POSES (added on top of the item's hold pose, blended smoothly)
--------------------------------------------------------------------------------
Config.Poses = {
	-- Sprint carry: gun swung low and across, rolled hard.
	Sprinting = { Position = Vector3.new(0.02, -0.12, 0.08), Rotation = Vector3.new(-16, 28, 24) },
	-- Slide: gun pulled up and rolled right over, like bracing.
	Sliding = { Position = Vector3.new(-0.06, -0.04, 0.12), Rotation = Vector3.new(6, 10, 32) },
	Crouching = { Position = Vector3.new(-0.02, -0.04, 0.02), Rotation = Vector3.new(2, 2, 6) },
	-- Dash: thrown forward, nose down.
	Dashing = { Position = Vector3.new(0, -0.06, -0.08), Rotation = Vector3.new(-12, 0, -6) },
	-- Wall run, authored for a wall on the RIGHT (X / yaw / roll mirror for the left):
	-- the gun leans away from the wall.
	WallRunning = { Position = Vector3.new(-0.07, 0.02, 0.04), Rotation = Vector3.new(4, 6, 22) },
	-- Ground slam: gun hauled up and back over the shoulder.
	Stomping = { Position = Vector3.new(0.04, 0.1, 0.16), Rotation = Vector3.new(28, -8, -14) },
}
-- How the hands move into a pose: a spring that overshoots and settles (stylized).
Config.PoseSpring = {
	Stiffness = 170,
	Damping = 13,
}
-- In the air (not jetting): arms float up a touch, gun tips back.
Config.AirPose = { Position = Vector3.new(0, 0.03, 0.02), Rotation = Vector3.new(5, 0, -3) }
-- Jets burning: braced, gun lifted and canted, rumbling with the thrust.
Config.JetPose = {
	Position = Vector3.new(0.02, 0.05, 0.05),
	Rotation = Vector3.new(8, -4, -10),
	Rumble = 0.006, -- Studs of shake.
}

--------------------------------------------------------------------------------
-- MOMENTUM RESPONSE
--------------------------------------------------------------------------------
Config.Air = {
	VelocityFactor = 0.0016, -- Studs of offset per stud/s of vertical speed (rising -> hands drop).
	MaxOffset = 0.09,
	Smoothing = 10,
}

Config.Strafe = {
	Roll = 6, -- Degrees of lean at sprint-speed sideways movement.
	Shift = 0.045, -- Studs the hands lag opposite to sideways movement.
	PullBack = 0.04, -- Studs the hands pull back at sprint-speed forward movement.
	Smoothing = 8,
}

-- Hands lag behind ACCELERATION (start / stop / change direction / start falling) and
-- spring back with a wobble.
Config.Inertia = {
	Strength = 0.034, -- Spring velocity per (stud/s of speed change).
	VerticalFactor = 0.3, -- Vertical acceleration counts this much.
	Max = 0.12, -- Studs.
	Tilt = 60, -- Degrees of tilt per stud of lag.
	Stiffness = 90,
	Damping = 9,
}

--------------------------------------------------------------------------------
-- KICKS (spring impulses; values are the PEAK displacement)
--------------------------------------------------------------------------------
Config.Kicks = {
	JumpPosition = Vector3.new(0, -0.06, 0.02),
	JumpRotation = Vector3.new(-5, 0, 2),

	LandFullImpact = 80, -- Fall speed for a full-strength landing kick.
	LandPosition = Vector3.new(0, -0.15, 0.04),
	LandRotation = Vector3.new(-10, 0, 3),

	DashPosition = Vector3.new(0, 0.02, 0.22),
	DashRotation = Vector3.new(8, 0, -6),

	SlidePosition = Vector3.new(0, -0.09, 0.05),
	SlideRotation = Vector3.new(-4, 0, 12),
}

--------------------------------------------------------------------------------
-- AIM DOWN SIGHTS (items with an Aim table)
--------------------------------------------------------------------------------
Config.Aim = {
	MotionReduction = 0.85, -- Fully aimed keeps 15% of bob / sway / poses / lean: steady sight.
	KickReduction = 0.5, -- Recoil kicks on the viewmodel are halved while aimed.
}

Config.Spring = {
	Stiffness = 160,
	Damping = 13, -- Kicks bounce back past rest once (stylized).
}

return Config
