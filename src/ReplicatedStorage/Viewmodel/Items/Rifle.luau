--[[
	Rifle (AR)
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Rifle

	Retro-futuristic assault rifle, two-handed: cream receiver and stock, teal handguard
	with glowing vents, coil rings around the barrel, amber holo sight and a curved
	energy magazine. Visual definition only; stats live in WeaponConfig.Weapons.Rifle.

	Animated groups:
	  Bolt      - charging handle blows back each shot, holds open on empty, racks on reload
	  Magazine  - pulled and replaced by the left hand during reloads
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
	Duration = 0.65,
	Offset = Vector3.new(0.1, -0.7, 0.2),
	Rotation = Vector3.new(-35, 20, 30),
}

-- Two-handed reload: left hand goes to the mag, pulls it, seats a new one, returns.
Rifle.Reload = {
	Style = "TwoHand",
	MagAxis = MAG_AXIS,
	MagDrop = 1.3,
	HandToMag = MAG_GRAB - LEFT_HAND_POSITION,
	TiltRotation = Vector3.new(6, -8, -16),
	TiltPosition = Vector3.new(0.04, 0.1, 0.06),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CHROME = Color3.fromRGB(190, 195, 205)
local DARK = Color3.fromRGB(38, 38, 46)
local TEAL = Color3.fromRGB(40, 170, 170)
local TEAL_DARK = Color3.fromRGB(38, 70, 74)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)

local GRIP_RAKE = CFrame.Angles(math.rad(-14), 0, 0)
local ALONG_Z = CFrame.Angles(0, math.pi / 2, 0)

local function part(parent: Instance, className: string, props)
	local p = Builder.Part(className, props)
	p.Parent = parent
	return p
end

local function box(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material?)
	return part(parent, "Part", {
		Name = name,
		Size = size,
		CFrame = cframe,
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
	})
end

local function cylinder(parent: Instance, name: string, length: number, diameter: number, position: Vector3, color: Color3, material: Enum.Material?)
	return part(parent, "Part", {
		Name = name,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(length, diameter, diameter),
		CFrame = CFrame.new(position) * ALONG_Z,
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
	})
end

local function group(parent: Instance, name: string): Model
	local model = Instance.new("Model")
	model.Name = name
	model.Parent = parent
	return model
end

-- Item space: origin = centre of the pistol grip (inside the right fist), -Z = barrel, +Y = top.
function Rifle.Build(): Model
	local custom = Builder.LoadAsset(Rifle.AssetName)
	if custom then
		custom.Name = Rifle.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Rifle.Name
	local neon = Enum.Material.Neon
	local metal = Enum.Material.Metal

	-- BODY (static)
	box(model, "PistolGrip", Vector3.new(0.2, 0.55, 0.3), CFrame.new(0, -0.08, 0.03) * GRIP_RAKE, DARK)
	box(model, "Receiver", Vector3.new(0.3, 0.34, 1.3), CFrame.new(0, 0.35, -0.35), CREAM)
	box(model, "ReceiverStripe", Vector3.new(0.305, 0.04, 0.7), CFrame.new(0, 0.3, -0.3), GLOW_TEAL, neon)
	box(model, "Rail", Vector3.new(0.22, 0.08, 1.0), CFrame.new(0, 0.56, -0.4), DARK)
	box(model, "TriggerGuard", Vector3.new(0.06, 0.05, 0.26), CFrame.new(0, 0.1, -0.22), DARK)
	box(model, "Trigger", Vector3.new(0.04, 0.12, 0.04), CFrame.new(0, 0.17, -0.16), CHROME, metal)
	box(model, "Stock", Vector3.new(0.22, 0.3, 0.9), CFrame.new(0, 0.3, 0.75), CREAM)
	box(model, "StockStripe", Vector3.new(0.225, 0.04, 0.6), CFrame.new(0, 0.33, 0.75), GLOW_AMBER, neon)
	box(model, "Buttpad", Vector3.new(0.24, 0.42, 0.08), CFrame.new(0, 0.28, 1.22), DARK)

	-- HANDGUARD + BARREL (static)
	box(model, "Handguard", Vector3.new(0.32, 0.3, 0.9), CFrame.new(0, 0.36, -1.35), TEAL_DARK)
	box(model, "HandguardVents", Vector3.new(0.325, 0.04, 0.6), CFrame.new(0, 0.4, -1.35), GLOW_TEAL, neon)
	cylinder(model, "Barrel", 0.5, 0.12, Vector3.new(0, 0.38, -2.0), DARK)
	for i, z in { -1.9, -2.0, -2.1 } do
		cylinder(model, "Coil" .. i, 0.05, 0.26, Vector3.new(0, 0.38, z), TEAL, metal)
	end
	cylinder(model, "MuzzleRing", 0.04, 0.15, Vector3.new(0, 0.38, -2.26), GLOW_AMBER, neon)
	part(model, "Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.38, -2.32),
		Transparency = 1,
	})

	-- HOLO SIGHT (static)
	box(model, "SightBase", Vector3.new(0.16, 0.08, 0.3), CFrame.new(0, 0.64, -0.45), DARK)
	for _, x in { -0.1, 0.1 } do
		box(model, "SightPost", Vector3.new(0.03, 0.22, 0.04), CFrame.new(x, 0.78, -0.55), DARK)
	end
	box(model, "SightTop", Vector3.new(0.23, 0.03, 0.04), CFrame.new(0, 0.89, -0.55), DARK)
	box(model, "SightReticle", Vector3.new(0.03, 0.03, 0.01), CFrame.new(SIGHT_RETICLE), GLOW_AMBER, neon)

	-- BOLT / CHARGING HANDLE (animated)
	local bolt = group(model, "Bolt")
	box(bolt, "ChargingHandle", Vector3.new(0.12, 0.06, 0.1), CFrame.new(0.18, 0.45, -0.1), CHROME, metal)
	box(bolt, "BoltGlow", Vector3.new(0.02, 0.08, 0.3), CFrame.new(0.155, 0.42, -0.3), GLOW_AMBER, neon)

	-- MAGAZINE: curved energy mag (animated)
	local magazine = group(model, "Magazine")
	local magCFrame = CFrame.new(MAG_CENTER) * CFrame.Angles(MAG_RAKE, 0, 0)
	box(magazine, "Mag", Vector3.new(0.18, 0.55, 0.3), magCFrame, TEAL, metal)
	box(magazine, "MagWindow", Vector3.new(0.185, 0.3, 0.06), magCFrame * CFrame.new(0, 0.02, 0), GLOW_TEAL, neon)
	box(magazine, "MagCap", Vector3.new(0.2, 0.05, 0.32), CFrame.new(MAG_CENTER + MAG_AXIS * 0.29) * CFrame.Angles(MAG_RAKE, 0, 0), GLOW_AMBER, neon)

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = part(flash, "Part", {
		Name = "FlashCore",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.45, 0.45, 0.45),
		CFrame = CFrame.new(0, 0.38, -2.5),
		Color = GLOW_TEAL,
		Material = neon,
		Transparency = 0.15,
	})
	local light = Instance.new("PointLight")
	light.Color = GLOW_TEAL
	light.Brightness = 3
	light.Range = 12
	light.Parent = flashPart

	return model
end

return Rifle
