--[[
	Pistol
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Pistol

	Retro-futuristic sidearm: cream frame with a rail and grip panels, chrome slide with
	front / rear serrations and an ejection port, teal coil rings around a ported
	barrel, glowing three-dot sights and an energy-cell magazine with a charge window.
	Visual definition only; stats live in Weapons > WeaponConfig.Weapons.Pistol.

	Animated groups (sub-Models, driven by WeaponController):
	  Slide     - blows back on each shot, locks back when empty, snaps home on reload
	  Magazine  - ejects spinning, a fresh one is slapped in by the left hand
	  Flash     - muzzle flash, hidden by default
	  LeftArm   - only appears during reloads (LeftArmReloadOnly), palming the new cell
	A part named "Muzzle" marks where bullets visually leave the barrel.

	Item contract: see Items/Knife.
]]

local Builder = require(script.Parent.Parent.ViewmodelBuilder)

--------------------------------------------------------------------------------
-- POSE (camera space: X = right, Y = up, -Z = forward)
-- CS-style: fist low on the right, forearm running straight back toward the camera,
-- barrel pointing in toward the crosshair.
--------------------------------------------------------------------------------
local HAND_POSITION = Vector3.new(0.8, -0.9, -1.8)
local AIM_POINT = Vector3.new(-2, 0, -40) -- Where the barrel points (far ahead, slightly left).
local CANT = 0 -- Degrees of roll; positive tilts the top of the gun left.
local BARREL_TILT = 0 -- Degrees the barrel tilts up relative to the forearm (wrist angle).
local GRIP_OFFSET = Vector3.new(0, 0, 0) -- Moves the gun inside the fist (hand space).

local GRIP_RAKE_DEG = 14
local GRIP_RAKE = CFrame.Angles(math.rad(-GRIP_RAKE_DEG), 0, 0) -- grip bottom sweeps back
local MAG_CENTER = Vector3.new(0, -0.47, 0.135)
local MAG_AXIS = Vector3.new(0, -math.cos(math.rad(GRIP_RAKE_DEG)), math.sin(math.rad(GRIP_RAKE_DEG)))

-- Reload-only left hand: palm up under the magazine, forearm running down-left-back.
local LEFT_HAND_POSITION = MAG_CENTER + MAG_AXIS * 0.3
local LEFT_FOREARM_DIRECTION = Vector3.new(-0.55, -0.75, 0.35)

local Pistol = {}

Pistol.Name = "Pistol"
Pistol.AssetName = "Pistol"

Pistol.Hold = CFrame.lookAt(HAND_POSITION, AIM_POINT) * CFrame.Angles(0, 0, math.rad(CANT))
Pistol.Grip = CFrame.new(GRIP_OFFSET) * CFrame.Angles(math.rad(BARREL_TILT), 0, 0)
Pistol.LeftHand = CFrame.lookAt(LEFT_HAND_POSITION, LEFT_HAND_POSITION - LEFT_FOREARM_DIRECTION)
Pistol.LeftArmReloadOnly = true

Pistol.Motion = {
	Bob = 0.9,
	Sway = 1,
}

-- Draw: swings up from low right, rolled over, and snaps home.
Pistol.Equip = {
	Duration = 0.42,
	Offset = Vector3.new(0.15, -0.6, 0.15),
	Rotation = Vector3.new(-50, 30, 70),
}

-- Flick reload: the gun snaps up and rolls, the cell spits out spinning, the left hand
-- comes up from below and slaps a fresh one in, then (if empty) the slide slams home.
Pistol.Reload = {
	Style = "OneHand",
	MagAxis = MAG_AXIS,
	MagCenter = MAG_CENTER,
	MagDrop = 2.2,
	MagSpin = Vector3.new(-540, 0, 220), -- Degrees over the toss (tumbling end over end).
	HandFrom = Vector3.new(-0.5, -1.3, 0.4), -- Where the left hand comes from (item space).
	TiltRotation = Vector3.new(18, 14, 38),
	TiltPosition = Vector3.new(-0.12, 0.16, 0.06),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CREAM_SHADE = Color3.fromRGB(196, 188, 166)
local CHROME = Color3.fromRGB(190, 195, 205)
local DARK = Color3.fromRGB(38, 38, 46)
local DARKER = Color3.fromRGB(24, 24, 30)
local TEAL = Color3.fromRGB(40, 170, 170)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)

local box, cyl, pin, wedge, row, group = Builder.Box, Builder.Cylinder, Builder.Pin, Builder.Wedge, Builder.Row, Builder.Group

-- Item space: origin = centre of the grip (inside the fist), -Z = barrel direction, +Y = top.
function Pistol.Build(): Model
	local custom = Builder.LoadAsset(Pistol.AssetName)
	if custom then
		custom.Name = Pistol.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Pistol.Name
	local neon, metal, fabric = Enum.Material.Neon, Enum.Material.Metal, Enum.Material.Fabric

	-- GRIP: raked, with textured side panels and a beavertail.
	local gripCF = CFrame.new(0, -0.08, 0.04) * GRIP_RAKE
	box(model, "Grip", Vector3.new(0.22, 0.6, 0.32), gripCF, DARK)
	for _, x in { -0.118, 0.118 } do
		box(model, "GripPanel", Vector3.new(0.02, 0.42, 0.24), gripCF * CFrame.new(x, -0.02, 0), DARKER, fabric)
		box(model, "GripBadge", Vector3.new(0.022, 0.06, 0.06), gripCF * CFrame.new(x, 0.12, 0.04), GLOW_AMBER, neon)
	end
	box(model, "Backstrap", Vector3.new(0.18, 0.5, 0.04), gripCF * CFrame.new(0, -0.02, 0.17), DARKER)
	box(model, "Beavertail", Vector3.new(0.2, 0.06, 0.2), CFrame.new(0, 0.22, 0.25), DARK)

	-- FRAME
	box(model, "Frame", Vector3.new(0.24, 0.2, 0.9), CFrame.new(0, 0.3, -0.24), CREAM)
	box(model, "FrameLine", Vector3.new(0.245, 0.012, 0.8), CFrame.new(0, 0.235, -0.26), CREAM_SHADE)
	box(model, "EnergyStrip", Vector3.new(0.25, 0.05, 0.55), CFrame.new(0, 0.3, -0.27), GLOW_TEAL, neon)
	-- Accessory rail under the dust cover.
	box(model, "Rail", Vector3.new(0.18, 0.05, 0.32), CFrame.new(0, 0.18, -0.55), DARK)
	row(model, "RailTooth", 4, Vector3.new(0.2, 0.025, 0.035), Vector3.new(0, 0.15, -0.67), Vector3.new(0, 0, 0.08), DARKER)
	pin(model, "TakedownPin", 0.26, 0.045, Vector3.new(0, 0.3, -0.02), CHROME)
	pin(model, "SlideStop", 0.26, 0.035, Vector3.new(0, 0.33, -0.42), DARK)

	-- Trigger + guard
	box(model, "TriggerGuard", Vector3.new(0.06, 0.05, 0.28), CFrame.new(0, 0.12, -0.24), DARK)
	box(model, "TriggerGuardFront", Vector3.new(0.06, 0.18, 0.05), CFrame.new(0, 0.19, -0.37), DARK)
	box(model, "Trigger", Vector3.new(0.04, 0.12, 0.04), CFrame.new(0, 0.19, -0.18) * CFrame.Angles(math.rad(12), 0, 0), CHROME, metal)

	-- BARREL + COILS (static): a ported barrel that sticks out past the slide.
	cyl(model, "Barrel", 0.36, 0.14, Vector3.new(0, 0.48, -0.8), DARK)
	for i, z in { -0.68, -0.76, -0.84 } do
		cyl(model, "Coil" .. i, 0.045, 0.3, Vector3.new(0, 0.48, z), TEAL, metal)
	end
	box(model, "Compensator", Vector3.new(0.2, 0.16, 0.12), CFrame.new(0, 0.48, -0.93), DARK)
	box(model, "CompPort", Vector3.new(0.205, 0.03, 0.06), CFrame.new(0, 0.53, -0.93), GLOW_AMBER, neon)
	cyl(model, "MuzzleRing", 0.03, 0.17, Vector3.new(0, 0.48, -0.995), GLOW_AMBER, neon)
	Builder.Part("Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.48, -1.02),
		Transparency = 1,
	}).Parent = model

	-- SLIDE (animated)
	local slide = group(model, "Slide")
	box(slide, "SlideBody", Vector3.new(0.27, 0.2, 0.86), CFrame.new(0, 0.5, -0.22), CHROME, metal).Reflectance = 0.1
	wedge(slide, "SlideNose", Vector3.new(0.27, 0.06, 0.1), CFrame.new(0, 0.63, -0.6), CHROME, metal) -- chamfered front
	box(slide, "SlideTop", Vector3.new(0.2, 0.06, 0.62), CFrame.new(0, 0.63, -0.2), CHROME, metal)
	box(slide, "Rib", Vector3.new(0.05, 0.02, 0.6), CFrame.new(0, 0.665, -0.22), GLOW_TEAL, neon)
	-- Serrations (rear and front), both sides.
	for _, x in { -0.136, 0.136 } do
		row(slide, "RearSerration", 5, Vector3.new(0.012, 0.15, 0.022), Vector3.new(x, 0.5, 0.04), Vector3.new(0, 0, 0.035), DARK)
		row(slide, "FrontSerration", 3, Vector3.new(0.012, 0.12, 0.022), Vector3.new(x, 0.5, -0.52), Vector3.new(0, 0, 0.035), DARK)
	end
	box(slide, "EjectionPort", Vector3.new(0.012, 0.1, 0.22), CFrame.new(0.137, 0.54, -0.12), DARKER)
	box(slide, "Vents", Vector3.new(0.275, 0.03, 0.2), CFrame.new(0, 0.48, -0.44), GLOW_TEAL, neon)
	box(slide, "RearSight", Vector3.new(0.2, 0.07, 0.06), CFrame.new(0, 0.69, 0.13), DARK)
	for _, x in { -0.06, 0.06 } do
		box(slide, "RearDot", Vector3.new(0.03, 0.03, 0.01), CFrame.new(x, 0.705, 0.097), GLOW_TEAL, neon)
	end
	box(slide, "FrontSight", Vector3.new(0.04, 0.08, 0.05), CFrame.new(0, 0.69, -0.52), DARK)
	box(slide, "FrontDot", Vector3.new(0.03, 0.03, 0.01), CFrame.new(0, 0.7, -0.548), GLOW_AMBER, neon)

	-- MAGAZINE: energy cell in the grip (animated)
	local magazine = group(model, "Magazine")
	local magCF = CFrame.new(MAG_CENTER) * GRIP_RAKE
	box(magazine, "Cell", Vector3.new(0.18, 0.22, 0.26), magCF, TEAL, metal)
	box(magazine, "ChargeWindow", Vector3.new(0.185, 0.14, 0.04), magCF * CFrame.new(0, 0, -0.08), GLOW_TEAL, neon)
	box(magazine, "CellCap", Vector3.new(0.21, 0.06, 0.3), magCF * CFrame.new(0, -0.13, 0.02), DARK)
	box(magazine, "CapGlow", Vector3.new(0.212, 0.02, 0.2), magCF * CFrame.new(0, -0.13, 0.02), GLOW_AMBER, neon)

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = Builder.Ball(flash, "FlashCore", 0.42, Vector3.new(0, 0.48, -1.16), GLOW_AMBER, neon)
	flashPart.Transparency = 0.15
	box(flash, "FlashSpike", Vector3.new(0.06, 0.06, 0.5), CFrame.new(0, 0.48, -1.2), Color3.fromRGB(255, 220, 160), neon)
	box(flash, "FlashCross", Vector3.new(0.5, 0.05, 0.05), CFrame.new(0, 0.48, -1.1) * CFrame.Angles(0, 0, math.rad(45)), GLOW_AMBER, neon)
	local light = Instance.new("PointLight")
	light.Color = GLOW_AMBER
	light.Brightness = 3
	light.Range = 10
	light.Parent = flashPart

	return model
end

return Pistol
