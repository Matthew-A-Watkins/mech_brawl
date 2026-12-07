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
	Duration = 0.45,
	Offset = Vector3.new(0.05, -0.55, 0.25), -- Starts here (relative to the hold pose)...
	Rotation = Vector3.new(-55, 10, 25), -- ...rotated like this, then eases in.
}

--------------------------------------------------------------------------------
-- LOOK SWAY (hands lag behind mouse movement)
--------------------------------------------------------------------------------
Config.Sway = {
	-- Degrees of lag per (degree/second of turning) * spring stiffness. 4 => ~3 deg lag at 90 deg/s.
	Strength = 4,
	RollFactor = 0.6, -- Turning also rolls the hands a little.
	MaxAngle = 7, -- Clamp (degrees).
	PositionFactor = 0.004, -- Studs of shift per degree of sway.
	Stiffness = 120,
	Damping = 14,
}

--------------------------------------------------------------------------------
-- WALK BOB (a "smile" curve: low in the middle, high at each side)
--------------------------------------------------------------------------------
Config.Bob = {
	StudsPerCycle = 9, -- Distance for one left-right-left cycle (two footsteps).
	AmountX = 0.03,
	AmountY = 0.016,
	Roll = 1.2, -- Degrees.
	SprintMultiplier = 1.5,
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
	Sprinting = { Position = Vector3.new(0.04, -0.07, 0.06), Rotation = Vector3.new(-10, 18, 12) },
	Sliding = { Position = Vector3.new(-0.02, -0.12, 0.08), Rotation = Vector3.new(-4, 6, 16) },
	Crouching = { Position = Vector3.new(0, -0.03, 0), Rotation = Vector3.new(0, 0, 3) },
	Dashing = { Position = Vector3.new(0, -0.04, 0.12), Rotation = Vector3.new(-6, 0, 0) },
}
Config.PoseSmoothing = 10

--------------------------------------------------------------------------------
-- MOMENTUM RESPONSE
--------------------------------------------------------------------------------
Config.Air = {
	VelocityFactor = 0.0012, -- Studs of offset per stud/s of vertical speed (rising -> hands drop).
	MaxOffset = 0.06,
	Smoothing = 10,
}

Config.Strafe = {
	Roll = 3, -- Degrees of lean at sprint-speed sideways movement.
	Shift = 0.03, -- Studs the hands lag opposite to sideways movement.
	PullBack = 0.03, -- Studs the hands pull back at sprint-speed forward movement.
	Smoothing = 8,
}

--------------------------------------------------------------------------------
-- KICKS (spring impulses; values are the PEAK displacement)
--------------------------------------------------------------------------------
Config.Kicks = {
	JumpPosition = Vector3.new(0, -0.035, 0.01),
	JumpRotation = Vector3.new(-2, 0, 0),

	LandFullImpact = 90, -- Fall speed for a full-strength landing kick.
	LandPosition = Vector3.new(0, -0.09, 0.02),
	LandRotation = Vector3.new(-5, 0, 0),

	DashPosition = Vector3.new(0, 0, 0.14),
	DashRotation = Vector3.new(4, 0, -3),

	SlidePosition = Vector3.new(0, -0.05, 0.03),
	SlideRotation = Vector3.new(0, 0, 6),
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
	Damping = 16,
}

return Config
