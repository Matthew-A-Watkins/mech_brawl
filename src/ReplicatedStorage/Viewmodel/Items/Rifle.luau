--[[
	Rifle (AR)
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Rifle

	Retro-futuristic assault rifle, two-handed: cream receiver with panel lines, pins
	and an ejection port, a toothed top rail carrying a hooded holo sight, a teal
	slotted handguard with glowing heat vents, gas block, coil rings and a ported
	muzzle brake, a buffer-tube stock with a cheek riser, and a curved, ribbed energy
	magazine with a charge window. Stats live in WeaponConfig.Weapons.Rifle.

	Animated groups:
	  Bolt      - charging handle blows back each shot, holds open on empty, racked by the
	              left hand on an empty reload
	  Magazine  - yanked, tossed spinning, and a fresh one slapped in by the left hand
	  Flash     - muzzle flash, hidden by default
	  LeftArm   - added by the viewmodel from LeftHand below

	Item contract: see Items/Knife (plus LeftHand, Reload and Aim, used here).
]]

local Builder = require(script.Parent.Parent.ViewmodelBuilder)

--------------------------------------------------------------------------------
-- POSE (camera space: X = right, Y = up, -Z = forward)
-- CS-style: rifle low on the right, barrel pointing in toward the crosshair, left hand
-- on the handguard with the forearm running off the bottom of the screen.
--------------------------------------------------------------------------------
local HAND_POSITION = Vector3.new(0.9, -0.9, -1.6)
local AIM_POINT = Vector3.new(-3, -1, -40)
local CANT = 0

-- Left hand on the underside of the handguard (item space), forearm running back,
-- down and to the left toward the bottom of the screen.
local LEFT_HAND_POSITION = Vector3.new(0, 0.15, -1.35)
local LEFT_FOREARM_DIRECTION = Vector3.new(-0.45, -0.55, 0.7)

-- Aim down sights: the holo sight's reticle dot is placed dead centre on the screen,
-- this far in front of the camera (studs at viewmodel scale 1).
local SIGHT_RETICLE = Vector3.new(0, 0.8, -0.55) -- item space
local AIM_DISTANCE = 1.4

local MAG_RAKE = math.rad(12) -- curved mag: bottom sweeps forward
local MAG_CENTER = Vector3.new(0, -0.12, -0.6)
local MAG_AXIS = Vector3.new(0, -math.cos(MAG_RAKE), -math.sin(MAG_RAKE)) -- direction it drops out
local MAG_GRAB = Vector3.new(0, -0.1, -0.62) -- where the left hand grabs it

local CHARGING_HANDLE = Vector3.new(0.18, 0.45, -0.1)

local Rifle = {}

Rifle.Name = "Rifle"
Rifle.AssetName = "Rifle"

Rifle.Hold = CFrame.lookAt(HAND_POSITION, AIM_POINT) * CFrame.Angles(0, 0, math.rad(CANT))
Rifle.Grip = CFrame.identity
-- lookAt(p, p - dir) makes +Z point along `dir`, i.e. the arm runs back along the forearm direction.
Rifle.LeftHand = CFrame.lookAt(LEFT_HAND_POSITION, LEFT_HAND_POSITION - LEFT_FOREARM_DIRECTION)

-- Aimed pose: gun pointing straight down the camera axis with the reticle on it.
-- Because the reticle sits on the centre line, it stays on the crosshair at any zoom.
local reticleInHand = Rifle.Grip * SIGHT_RETICLE
Rifle.Aim = {
	Hold = CFrame.new(-reticleInHand.X, -reticleInHand.Y, -AIM_DISTANCE - reticleInHand.Z),
}

-- Heavier than the pistol: a bit less bob and sway.
Rifle.Motion = {
	Bob = 0.8,
	Sway = 0.85,
}

Rifle.Equip = {
	Duration = 0.55,
	Offset = Vector3.new(0.1, -0.7, 0.2),
	Rotation = Vector3.new(-35, 20, 45),
}

-- Two-handed reload: the gun cants over, the left hand yanks the mag and flings it,
-- dips off-screen for a fresh one, slaps it home, and (if empty) reaches over to rack
-- the charging handle.
Rifle.Reload = {
	Style = "TwoHand",
	MagAxis = MAG_AXIS,
	MagCenter = MAG_CENTER,
	MagDrop = 1.6,
	MagSpin = Vector3.new(220, 0, -380), -- Degrees over the toss.
	HandToMag = MAG_GRAB - LEFT_HAND_POSITION,
	HandFetch = Vector3.new(-0.4, -1.4, 0.5), -- Where the hand dips to for a fresh mag.
	HandToBolt = CHARGING_HANDLE + Vector3.new(0.08, 0.05, 0) - LEFT_HAND_POSITION,
	TiltRotation = Vector3.new(10, -12, -30),
	TiltPosition = Vector3.new(0.06, 0.14, 0.08),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CREAM_SHADE = Color3.fromRGB(196, 188, 166)
local CHROME = Color3.fromRGB(190, 195, 205)
local DARK = Color3.fromRGB(38, 38, 46)
local DARKER = Color3.fromRGB(24, 24, 30)
local TEAL = Color3.fromRGB(40, 170, 170)
local TEAL_DARK = Color3.fromRGB(38, 70, 74)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)

local GRIP_RAKE = CFrame.Angles(math.rad(-14), 0, 0)

local box, cyl, pin, row, group = Builder.Box, Builder.Cylinder, Builder.Pin, Builder.Row, Builder.Group

-- Item space: origin = centre of the pistol grip (inside the right fist), -Z = barrel, +Y = top.
function Rifle.Build(): Model
	local custom = Builder.LoadAsset(Rifle.AssetName)
	if custom then
		custom.Name = Rifle.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Rifle.Name
	local neon, metal, fabric = Enum.Material.Neon, Enum.Material.Metal, Enum.Material.Fabric

	-- PISTOL GRIP with textured panels
	local gripCF = CFrame.new(0, -0.08, 0.03) * GRIP_RAKE
	box(model, "PistolGrip", Vector3.new(0.2, 0.55, 0.3), gripCF, DARK)
	for _, x in { -0.108, 0.108 } do
		box(model, "GripPanel", Vector3.new(0.02, 0.38, 0.22), gripCF * CFrame.new(x, -0.03, 0), DARKER, fabric)
	end
	box(model, "GripCap", Vector3.new(0.22, 0.04, 0.32), gripCF * CFrame.new(0, -0.29, 0), GLOW_AMBER, neon)

	-- RECEIVER: lower + upper, magwell, ejection port, pins and panel lines
	box(model, "Receiver", Vector3.new(0.3, 0.34, 1.3), CFrame.new(0, 0.35, -0.35), CREAM)
	box(model, "LowerLine", Vector3.new(0.305, 0.012, 1.2), CFrame.new(0, 0.33, -0.35), CREAM_SHADE)
	box(model, "ReceiverStripe", Vector3.new(0.305, 0.04, 0.7), CFrame.new(0, 0.26, -0.3), GLOW_TEAL, neon)
	box(model, "Magwell", Vector3.new(0.26, 0.16, 0.38), CFrame.new(0, 0.12, -0.6), CREAM_SHADE)
	box(model, "MagwellLip", Vector3.new(0.27, 0.03, 0.4), CFrame.new(0, 0.05, -0.6), DARK)
	box(model, "EjectionPort", Vector3.new(0.012, 0.11, 0.3), CFrame.new(0.152, 0.42, -0.3), DARKER)
	box(model, "DustCover", Vector3.new(0.012, 0.04, 0.3), CFrame.new(0.152, 0.35, -0.3), TEAL, metal)
	cyl(model, "ForwardAssist", 0.14, 0.09, CFrame.new(0.17, 0.45, 0.18), CHROME, metal)
	box(model, "BoltRelease", Vector3.new(0.02, 0.12, 0.08), CFrame.new(-0.155, 0.28, -0.22), DARK)
	box(model, "MagRelease", Vector3.new(0.02, 0.06, 0.06), CFrame.new(0.155, 0.22, -0.4), DARK)
	box(model, "Selector", Vector3.new(0.02, 0.05, 0.12), CFrame.new(-0.155, 0.36, 0.05) * CFrame.Angles(math.rad(30), 0, 0), GLOW_AMBER, neon)
	pin(model, "TakedownPin", 0.31, 0.05, Vector3.new(0, 0.25, 0.12), CHROME)
	pin(model, "PivotPin", 0.31, 0.05, Vector3.new(0, 0.25, -0.88), CHROME)
	box(model, "TriggerGuard", Vector3.new(0.06, 0.05, 0.28), CFrame.new(0, 0.1, -0.22), DARK)
	box(model, "Trigger", Vector3.new(0.04, 0.12, 0.04), CFrame.new(0, 0.17, -0.16) * CFrame.Angles(math.rad(12), 0, 0), CHROME, metal)

	-- TOP RAIL with teeth
	box(model, "Rail", Vector3.new(0.22, 0.06, 1.0), CFrame.new(0, 0.55, -0.4), DARK)
	row(model, "RailTooth", 9, Vector3.new(0.24, 0.03, 0.045), Vector3.new(0, 0.592, 0.06), Vector3.new(0, 0, -0.11), DARKER)

	-- STOCK: buffer tube, body, cheek riser, buttpad, sling point
	cyl(model, "BufferTube", 0.5, 0.15, Vector3.new(0, 0.4, 0.5), DARK)
	box(model, "Stock", Vector3.new(0.22, 0.32, 0.62), CFrame.new(0, 0.3, 0.88), CREAM)
	box(model, "StockShade", Vector3.new(0.225, 0.06, 0.62), CFrame.new(0, 0.17, 0.88), CREAM_SHADE)
	box(model, "CheekRiser", Vector3.new(0.18, 0.08, 0.42), CFrame.new(0, 0.5, 0.9), DARK)
	box(model, "StockStripe", Vector3.new(0.225, 0.04, 0.5), CFrame.new(0, 0.33, 0.88), GLOW_AMBER, neon)
	box(model, "Buttpad", Vector3.new(0.24, 0.44, 0.08), CFrame.new(0, 0.28, 1.22), DARKER, fabric)
	box(model, "SlingLoop", Vector3.new(0.04, 0.08, 0.12), CFrame.new(-0.13, 0.2, 1.05), CHROME, metal)

	-- HANDGUARD: slotted, with heat vents and an end cap
	box(model, "Handguard", Vector3.new(0.32, 0.3, 0.9), CFrame.new(0, 0.36, -1.35), TEAL_DARK)
	box(model, "HandguardTop", Vector3.new(0.24, 0.05, 0.9), CFrame.new(0, 0.53, -1.35), TEAL_DARK)
	box(model, "HandguardBottom", Vector3.new(0.24, 0.05, 0.9), CFrame.new(0, 0.19, -1.35), TEAL_DARK)
	box(model, "HandguardVents", Vector3.new(0.325, 0.04, 0.6), CFrame.new(0, 0.4, -1.35), GLOW_TEAL, neon)
	for _, x in { -0.162, 0.162 } do
		row(model, "Slot", 3, Vector3.new(0.01, 0.07, 0.14), Vector3.new(x, 0.3, -1.12), Vector3.new(0, 0, -0.22), DARKER)
	end
	box(model, "EndCap", Vector3.new(0.3, 0.28, 0.06), CFrame.new(0, 0.36, -1.82), DARK)

	-- BARREL: gas block, coils, ported muzzle brake
	cyl(model, "Barrel", 0.5, 0.12, Vector3.new(0, 0.38, -2.05), DARK)
	box(model, "GasBlock", Vector3.new(0.16, 0.14, 0.1), CFrame.new(0, 0.4, -1.92), DARKER)
	for i, z in { -1.98, -2.06, -2.14 } do
		cyl(model, "Coil" .. i, 0.04, 0.26, Vector3.new(0, 0.38, z), TEAL, metal)
	end
	box(model, "MuzzleBrake", Vector3.new(0.18, 0.16, 0.2), CFrame.new(0, 0.38, -2.28), DARK)
	for _, x in { -0.092, 0.092 } do
		row(model, "BrakePort", 2, Vector3.new(0.01, 0.08, 0.04), Vector3.new(x, 0.38, -2.24), Vector3.new(0, 0, -0.08), GLOW_AMBER, neon)
	end
	cyl(model, "MuzzleRing", 0.03, 0.15, Vector3.new(0, 0.38, -2.385), GLOW_AMBER, neon)
	Builder.Part("Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.38, -2.42),
		Transparency = 1,
	}).Parent = model

	-- HOLO SIGHT: hooded, with a tinted glass pane
	box(model, "SightBase", Vector3.new(0.18, 0.08, 0.36), CFrame.new(0, 0.66, -0.5), DARK)
	box(model, "SightBattery", Vector3.new(0.06, 0.1, 0.14), CFrame.new(0.12, 0.68, -0.4), DARKER)
	box(model, "SightButton", Vector3.new(0.065, 0.03, 0.04), CFrame.new(0.12, 0.735, -0.4), GLOW_AMBER, neon)
	for _, x in { -0.105, 0.105 } do
		box(model, "SightPost", Vector3.new(0.03, 0.24, 0.2), CFrame.new(x, 0.79, -0.58), DARK)
	end
	box(model, "SightHood", Vector3.new(0.24, 0.03, 0.2), CFrame.new(0, 0.915, -0.58), DARK)
	local glass = box(model, "SightGlass", Vector3.new(0.18, 0.2, 0.01), CFrame.new(0, 0.8, -0.65), Color3.fromRGB(120, 220, 210), Enum.Material.Glass)
	glass.Transparency = 0.75
	box(model, "SightReticle", Vector3.new(0.03, 0.03, 0.01), CFrame.new(SIGHT_RETICLE), GLOW_AMBER, neon)

	-- BOLT / CHARGING HANDLE (animated)
	local bolt = group(model, "Bolt")
	box(bolt, "ChargingHandle", Vector3.new(0.14, 0.06, 0.1), CFrame.new(CHARGING_HANDLE), CHROME, metal)
	box(bolt, "HandleKnob", Vector3.new(0.05, 0.09, 0.09), CFrame.new(CHARGING_HANDLE + Vector3.new(0.08, 0, 0)), GLOW_AMBER, neon)
	box(bolt, "BoltGlow", Vector3.new(0.02, 0.08, 0.3), CFrame.new(0.155, 0.42, -0.3), GLOW_AMBER, neon)

	-- MAGAZINE: curved, ribbed energy mag (animated)
	local magazine = group(model, "Magazine")
	local magCFrame = CFrame.new(MAG_CENTER) * CFrame.Angles(MAG_RAKE, 0, 0)
	box(magazine, "Mag", Vector3.new(0.18, 0.36, 0.3), magCFrame * CFrame.new(0, 0.09, 0), TEAL, metal)
	-- Lower half sweeps further forward: the curve.
	box(magazine, "MagCurve", Vector3.new(0.18, 0.24, 0.3), magCFrame * CFrame.new(0, -0.17, -0.03) * CFrame.Angles(math.rad(10), 0, 0), TEAL, metal)
	for _, y in { 0.16, 0.04, -0.08 } do
		box(magazine, "MagRib", Vector3.new(0.19, 0.02, 0.31), magCFrame * CFrame.new(0, y, 0), Color3.fromRGB(30, 120, 120), metal)
	end
	box(magazine, "MagWindow", Vector3.new(0.185, 0.24, 0.05), magCFrame * CFrame.new(0, 0.02, 0.1), GLOW_TEAL, neon)
	box(magazine, "MagCap", Vector3.new(0.2, 0.05, 0.32), magCFrame * CFrame.new(0, -0.3, -0.06) * CFrame.Angles(math.rad(10), 0, 0), GLOW_AMBER, neon)

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = Builder.Ball(flash, "FlashCore", 0.5, Vector3.new(0, 0.38, -2.62), GLOW_TEAL, neon)
	flashPart.Transparency = 0.15
	box(flash, "FlashSpike", Vector3.new(0.07, 0.07, 0.7), CFrame.new(0, 0.38, -2.7), Color3.fromRGB(200, 255, 245), neon)
	for _, roll in { 0, 60, 120 } do
		box(flash, "FlashPetal", Vector3.new(0.55, 0.05, 0.05), CFrame.new(0, 0.38, -2.55) * CFrame.Angles(0, 0, math.rad(roll)), GLOW_TEAL, neon)
	end
	local light = Instance.new("PointLight")
	light.Color = GLOW_TEAL
	light.Brightness = 3
	light.Range = 12
	light.Parent = flashPart

	return model
end

return Rifle
