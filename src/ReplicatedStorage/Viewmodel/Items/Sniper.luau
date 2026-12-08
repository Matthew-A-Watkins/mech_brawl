--[[
	Sniper
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Sniper

	Retro-futuristic bolt-action rifle: gunmetal receiver with a glowing stripe, cream
	thumbhole stock with an adjustable cheek riser, a fluted barrel with coil rings and
	a big ported muzzle brake, folded bipod, a chrome scope with elevation / windage
	turrets and a teal lens glint, and an energy round in the breech. Two-handed.
	Stats live in WeaponConfig.Weapons.Sniper.

	Animated groups:
	  Bolt      - turn bolt: lift, pull back, push forward, lock down (worked by the
	              right hand after every shot; see WeaponController "BoltAction")
	  Magazine  - the spent energy round: kicked out of the ejection port, spinning
	  Flash     - big muzzle flash, hidden by default
	  LeftArm   - added by the viewmodel from LeftHand below
	  RightArm  - AnimatedRightArm: the right hand lets go of the grip to work the bolt

	Item contract: see Items/Knife (plus LeftHand, Reload and Aim).
]]

local Builder = require(script.Parent.Parent.ViewmodelBuilder)

--------------------------------------------------------------------------------
-- POSE (camera space: X = right, Y = up, -Z = forward)
--------------------------------------------------------------------------------
local HAND_POSITION = Vector3.new(0.9, -0.9, -1.6)
local AIM_POINT = Vector3.new(-3, -1, -40)

local LEFT_HAND_POSITION = Vector3.new(0, 0.15, -1.4) -- under the handguard (item space)
local LEFT_FOREARM_DIRECTION = Vector3.new(-0.45, -0.55, 0.7)

-- Scoping in lines the scope's axis up with the camera; the full-screen overlay takes
-- over once fully scoped, so this pose is what you see during the transition.
local SCOPE_POINT = Vector3.new(0, 0.78, -0.45) -- item space, on the scope's axis
local AIM_DISTANCE = 1.2

-- The bolt turns about this axis (item space: a line along Z at this X / Y).
local BOLT_AXIS = Vector3.new(0, 0.47, 0)
local KNOB = Vector3.new(0.4, 0.38, 0.22) -- bolt knob, at rest
local ROUND = Vector3.new(0.06, 0.45, -0.12) -- energy round seen through the ejection port

local Sniper = {}

Sniper.Name = "Sniper"
Sniper.AssetName = "Sniper"

Sniper.Hold = CFrame.lookAt(HAND_POSITION, AIM_POINT)
Sniper.Grip = CFrame.identity
Sniper.LeftHand = CFrame.lookAt(LEFT_HAND_POSITION, LEFT_HAND_POSITION - LEFT_FOREARM_DIRECTION)
Sniper.AnimatedRightArm = true

local scopeInHand = Sniper.Grip * SCOPE_POINT
Sniper.Aim = {
	Hold = CFrame.new(-scopeInHand.X, -scopeInHand.Y, -AIM_DISTANCE - scopeInHand.Z),
}

-- Heavy: less bob and sway.
Sniper.Motion = {
	Bob = 0.7,
	Sway = 0.75,
}

Sniper.Equip = {
	Duration = 0.7,
	Offset = Vector3.new(0.15, -0.8, 0.3),
	Rotation = Vector3.new(-30, 25, 45),
}

-- After every shot: the gun cants toward you, the right hand leaves the grip, flips
-- the bolt up, rips it back (the spent round spins out of the port), drives it home,
-- slams it down, and drops back onto the grip.
Sniper.Reload = {
	Style = "BoltAction",
	BoltAxis = BOLT_AXIS,
	BoltLift = 70, -- Degrees the handle turns up.
	BoltPull = 0.42, -- Studs it slides back.
	Knob = KNOB,
	-- How the fist sits on the knob (relative to its rest orientation on the grip).
	HandOnKnob = CFrame.Angles(math.rad(-10), math.rad(-25), math.rad(-55)),
	RoundCenter = ROUND,
	RoundEject = Vector3.new(0.9, 0.9, 0.35), -- Studs the spent round flies (item space).
	RoundSpin = Vector3.new(0, 400, 900),
	TiltRotation = Vector3.new(6, 10, 26),
	TiltPosition = Vector3.new(-0.08, 0.1, 0.06),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CREAM_SHADE = Color3.fromRGB(196, 188, 166)
local CHROME = Color3.fromRGB(190, 195, 205)
local GUNMETAL = Color3.fromRGB(58, 62, 72)
local DARK = Color3.fromRGB(32, 32, 40)
local DARKER = Color3.fromRGB(22, 22, 28)
local TEAL = Color3.fromRGB(40, 170, 170)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)
local GLOW_VIOLET = Color3.fromRGB(235, 170, 255)

local GRIP_RAKE = CFrame.Angles(math.rad(-14), 0, 0)

local box, cyl, pin, row, group, ball = Builder.Box, Builder.Cylinder, Builder.Pin, Builder.Row, Builder.Group, Builder.Ball

-- Item space: origin = centre of the pistol grip (inside the right fist), -Z = barrel, +Y = top.
function Sniper.Build(): Model
	local custom = Builder.LoadAsset(Sniper.AssetName)
	if custom then
		custom.Name = Sniper.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Sniper.Name
	local neon, metal, fabric = Enum.Material.Neon, Enum.Material.Metal, Enum.Material.Fabric

	-- GRIP + TRIGGER
	local gripCF = CFrame.new(0, -0.08, 0.03) * GRIP_RAKE
	box(model, "PistolGrip", Vector3.new(0.2, 0.55, 0.3), gripCF, DARK)
	for _, x in { -0.108, 0.108 } do
		box(model, "GripPanel", Vector3.new(0.02, 0.38, 0.22), gripCF * CFrame.new(x, -0.03, 0), DARKER, fabric)
	end
	box(model, "TriggerGuard", Vector3.new(0.06, 0.05, 0.3), CFrame.new(0, 0.1, -0.22), DARK)
	box(model, "TriggerGuardFront", Vector3.new(0.06, 0.16, 0.05), CFrame.new(0, 0.17, -0.36), DARK)
	box(model, "Trigger", Vector3.new(0.04, 0.12, 0.04), CFrame.new(0, 0.17, -0.16) * CFrame.Angles(math.rad(12), 0, 0), CHROME, metal)

	-- RECEIVER: round-topped action with the bolt raceway and an ejection port (right)
	box(model, "Receiver", Vector3.new(0.28, 0.3, 1.2), CFrame.new(0, 0.34, -0.3), GUNMETAL, metal)
	cyl(model, "ActionTube", 1.2, 0.26, Vector3.new(0, 0.47, -0.3), GUNMETAL, metal)
	box(model, "ReceiverStripe", Vector3.new(0.285, 0.035, 0.9), CFrame.new(0, 0.25, -0.3), GLOW_VIOLET, neon)
	box(model, "EjectionPort", Vector3.new(0.02, 0.12, 0.34), CFrame.new(0.13, 0.46, -0.12), DARKER)
	box(model, "BoltRaceway", Vector3.new(0.02, 0.05, 0.5), CFrame.new(0.135, 0.4, 0.12), DARKER)
	box(model, "Magwell", Vector3.new(0.22, 0.16, 0.4), CFrame.new(0, 0.12, -0.62), GUNMETAL, metal)
	box(model, "BoxMag", Vector3.new(0.18, 0.2, 0.34), CFrame.new(0, 0.0, -0.62), DARK)
	box(model, "BoxMagGlow", Vector3.new(0.185, 0.05, 0.22), CFrame.new(0, 0.02, -0.62), GLOW_VIOLET, neon)
	pin(model, "ActionScrew", 0.3, 0.045, Vector3.new(0, 0.22, -0.85), CHROME)
	pin(model, "ActionScrew", 0.3, 0.045, Vector3.new(0, 0.22, 0.2), CHROME)

	-- STOCK: thumbhole, adjustable cheek riser, buttpad with spacers
	box(model, "StockTop", Vector3.new(0.22, 0.14, 1.2), CFrame.new(0, 0.42, 0.85), CREAM)
	box(model, "StockBottom", Vector3.new(0.22, 0.12, 0.8), CFrame.new(0, 0.06, 1.05), CREAM)
	box(model, "StockShade", Vector3.new(0.225, 0.03, 0.8), CFrame.new(0, 0.01, 1.05), CREAM_SHADE)
	box(model, "StockRear", Vector3.new(0.22, 0.5, 0.16), CFrame.new(0, 0.25, 1.38), CREAM)
	box(model, "CheekRiser", Vector3.new(0.2, 0.07, 0.5), CFrame.new(0, 0.56, 0.95), DARK)
	for _, z in { 0.8, 1.1 } do
		cyl(model, "RiserPost", 0.03, 0.06, CFrame.new(0, 0.51, z) * CFrame.Angles(math.pi / 2, 0, 0), CHROME, metal)
	end
	box(model, "CheekGlow", Vector3.new(0.205, 0.02, 0.4), CFrame.new(0, 0.595, 0.95), GLOW_AMBER, neon)
	box(model, "Spacer", Vector3.new(0.23, 0.5, 0.03), CFrame.new(0, 0.25, 1.475), GLOW_AMBER, neon)
	box(model, "Buttpad", Vector3.new(0.24, 0.54, 0.08), CFrame.new(0, 0.25, 1.53), DARKER, fabric)
	box(model, "SlingLoop", Vector3.new(0.04, 0.08, 0.12), CFrame.new(-0.13, 0.05, 1.2), CHROME, metal)

	-- HANDGUARD + folded bipod
	box(model, "Handguard", Vector3.new(0.3, 0.28, 1.0), CFrame.new(0, 0.34, -1.4), GUNMETAL, metal)
	box(model, "HandguardVents", Vector3.new(0.305, 0.035, 0.7), CFrame.new(0, 0.38, -1.4), GLOW_TEAL, neon)
	for _, x in { -0.152, 0.152 } do
		row(model, "Slot", 4, Vector3.new(0.01, 0.06, 0.12), Vector3.new(x, 0.28, -1.05), Vector3.new(0, 0, -0.2), DARKER)
	end
	box(model, "BipodMount", Vector3.new(0.12, 0.06, 0.14), CFrame.new(0, 0.17, -1.82), DARK)
	for _, x in { -0.05, 0.05 } do
		cyl(model, "BipodLeg", 0.7, 0.045, Vector3.new(x, 0.14, -1.5), DARK, metal)
		box(model, "BipodFoot", Vector3.new(0.05, 0.05, 0.06), CFrame.new(x, 0.14, -1.13), DARKER)
	end

	-- BARREL: fluted, coils, big ported muzzle brake
	cyl(model, "Barrel", 2.4, 0.13, Vector3.new(0, 0.38, -2.1), DARK)
	for _, roll in { 0, 90 } do
		box(model, "Flute", Vector3.new(0.14, 0.02, 1.0), CFrame.new(0, 0.38, -2.4) * CFrame.Angles(0, 0, math.rad(roll)), DARKER)
	end
	for i, z in { -2.95, -3.04, -3.13, -3.22 } do
		cyl(model, "Coil" .. i, 0.045, 0.26, Vector3.new(0, 0.38, z), TEAL, metal)
	end
	box(model, "MuzzleBrake", Vector3.new(0.24, 0.18, 0.34), CFrame.new(0, 0.38, -3.47), CHROME, metal)
	for _, x in { -0.122, 0.122 } do
		row(model, "BrakePort", 3, Vector3.new(0.01, 0.1, 0.05), Vector3.new(x, 0.38, -3.37), Vector3.new(0, 0, -0.1), GLOW_VIOLET, neon)
	end
	cyl(model, "BrakeCrown", 0.03, 0.2, Vector3.new(0, 0.38, -3.65), GLOW_VIOLET, neon)
	Builder.Part("Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.38, -3.68),
		Transparency = 1,
	}).Parent = model

	-- SCOPE: rings, tube, bell, turrets, lens
	for _, z in { -0.72, -0.18 } do
		box(model, "ScopeBase", Vector3.new(0.12, 0.08, 0.12), CFrame.new(0, 0.62, z), DARK)
		cyl(model, "ScopeRing", 0.1, 0.27, Vector3.new(0, 0.78, z), DARK, metal)
		pin(model, "RingScrew", 0.29, 0.04, Vector3.new(0, 0.7, z), CHROME)
	end
	cyl(model, "ScopeTube", 1.0, 0.2, Vector3.new(0, 0.78, -0.45), CHROME, metal)
	cyl(model, "ScopeBell", 0.24, 0.32, Vector3.new(0, 0.78, -1.03), CHROME, metal)
	cyl(model, "BellRing", 0.04, 0.33, Vector3.new(0, 0.78, -0.92), TEAL, metal)
	cyl(model, "ScopeLens", 0.02, 0.27, Vector3.new(0, 0.78, -1.155), GLOW_TEAL, neon)
	cyl(model, "Eyepiece", 0.18, 0.27, Vector3.new(0, 0.78, 0.12), DARK)
	cyl(model, "EyeRing", 0.03, 0.28, Vector3.new(0, 0.78, 0.2), GLOW_AMBER, neon)
	cyl(model, "ElevationTurret", 0.14, 0.14, CFrame.new(0, 0.93, -0.45) * CFrame.Angles(math.pi / 2, 0, 0), DARK)
	cyl(model, "ElevationCap", 0.02, 0.12, CFrame.new(0, 1.005, -0.45) * CFrame.Angles(math.pi / 2, 0, 0), GLOW_AMBER, neon)
	pin(model, "WindageTurret", 0.14, 0.12, Vector3.new(0.15, 0.78, -0.45), DARK)
	cyl(model, "Parallax", 0.1, 0.1, CFrame.new(-0.13, 0.78, -0.35) * CFrame.Angles(0, -math.pi / 2, 0), DARK)

	-- BOLT (animated): bolt body in the action, handle out the right side, glowing knob
	local bolt = group(model, "Bolt")
	cyl(bolt, "BoltBody", 0.5, 0.18, Vector3.new(0, BOLT_AXIS.Y, 0.15), CHROME, metal)
	box(bolt, "BoltShroud", Vector3.new(0.16, 0.14, 0.1), CFrame.new(0, BOLT_AXIS.Y, 0.43), GUNMETAL, metal)
	box(bolt, "BoltHandle", Vector3.new(0.32, 0.05, 0.06), CFrame.new(0.24, 0.4, 0.22) * CFrame.Angles(0, 0, math.rad(-6)), CHROME, metal)
	ball(bolt, "BoltKnob", 0.13, KNOB, GLOW_AMBER, neon)

	-- SPENT ROUND (animated): seen in the port; ejected after each shot
	local round = group(model, "Magazine")
	cyl(round, "Round", 0.24, 0.09, Vector3.new(ROUND.X, ROUND.Y, ROUND.Z), GLOW_VIOLET, neon)
	cyl(round, "RoundCap", 0.04, 0.1, Vector3.new(ROUND.X, ROUND.Y, ROUND.Z + 0.13), CHROME, metal)

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = ball(flash, "FlashCore", 0.85, Vector3.new(0, 0.38, -3.98), GLOW_VIOLET, neon)
	flashPart.Transparency = 0.1
	box(flash, "FlashSpike", Vector3.new(0.09, 0.09, 1.1), CFrame.new(0, 0.38, -4.1), Color3.fromRGB(250, 225, 255), neon)
	for _, x in { -1, 1 } do
		-- Side jets out of the brake ports.
		box(flash, "PortJet", Vector3.new(0.55, 0.06, 0.12), CFrame.new(0.3 * x, 0.38, -3.45), GLOW_VIOLET, neon)
	end
	local light = Instance.new("PointLight")
	light.Color = GLOW_VIOLET
	light.Brightness = 5
	light.Range = 18
	light.Parent = flashPart

	return model
end

return Sniper
