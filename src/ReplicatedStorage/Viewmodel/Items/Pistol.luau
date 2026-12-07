--[[
	Pistol
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Pistol

	Retro-futuristic sidearm: cream frame, chrome slide, teal coil rings around the
	barrel, amber glowing sights and an energy-cell magazine. Visual definition only;
	stats live in Weapons > WeaponConfig.Weapons.Pistol.

	Animated groups (sub-Models, driven by WeaponController):
	  Slide     - blows back on each shot, locks back when empty, racks on reload
	  Magazine  - drops out and slides back in during reloads
	  Flash     - muzzle flash, hidden by default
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

local Pistol = {}

Pistol.Name = "Pistol"
Pistol.AssetName = "Pistol"

Pistol.Hold = CFrame.lookAt(HAND_POSITION, AIM_POINT) * CFrame.Angles(0, 0, math.rad(CANT))
Pistol.Grip = CFrame.new(GRIP_OFFSET) * CFrame.Angles(math.rad(BARREL_TILT), 0, 0)

Pistol.Motion = {
	Bob = 0.9,
	Sway = 1,
}

-- Draw: swings up from low right, rolled over, and settles.
Pistol.Equip = {
	Duration = 0.5,
	Offset = Vector3.new(0.15, -0.6, 0.15),
	Rotation = Vector3.new(-50, 30, 60),
}

-- One-handed reload: the gun rolls over, the cell drops out of the raked grip and a new
-- one slides in. MagAxis is the grip's downward axis (14 deg rake) in item space.
Pistol.Reload = {
	Style = "OneHand",
	MagAxis = Vector3.new(0, -math.cos(math.rad(14)), math.sin(math.rad(14))),
	MagDrop = 1.6,
	TiltRotation = Vector3.new(10, 10, 32),
	TiltPosition = Vector3.new(-0.12, 0.12, 0.08),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CHROME = Color3.fromRGB(190, 195, 205)
local DARK = Color3.fromRGB(38, 38, 46)
local TEAL = Color3.fromRGB(40, 170, 170)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)

local GRIP_RAKE = CFrame.Angles(math.rad(-14), 0, 0) -- grip bottom sweeps back
local ALONG_Z = CFrame.Angles(0, math.pi / 2, 0) -- cylinders are built along X; turn them to Z

local function part(parent: Instance, className: string, props)
	local p = Builder.Part(className, props)
	p.Parent = parent
	return p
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

-- Item space: origin = centre of the grip (inside the fist), -Z = barrel direction, +Y = top.
function Pistol.Build(): Model
	local custom = Builder.LoadAsset(Pistol.AssetName)
	if custom then
		custom.Name = Pistol.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Pistol.Name

	-- FRAME (static)
	part(model, "Part", {
		Name = "Grip",
		Size = Vector3.new(0.22, 0.6, 0.32),
		CFrame = CFrame.new(0, -0.08, 0.04) * GRIP_RAKE,
		Color = DARK,
	})
	part(model, "Part", {
		Name = "Frame",
		Size = Vector3.new(0.24, 0.2, 0.9),
		CFrame = CFrame.new(0, 0.3, -0.24),
		Color = CREAM,
	})
	part(model, "Part", {
		Name = "EnergyStrip",
		Size = Vector3.new(0.25, 0.05, 0.55),
		CFrame = CFrame.new(0, 0.3, -0.27),
		Color = GLOW_TEAL,
		Material = Enum.Material.Neon,
	})
	part(model, "Part", {
		Name = "TriggerGuard",
		Size = Vector3.new(0.06, 0.05, 0.26),
		CFrame = CFrame.new(0, 0.12, -0.24),
		Color = DARK,
	})
	part(model, "Part", {
		Name = "TriggerGuardFront",
		Size = Vector3.new(0.06, 0.18, 0.05),
		CFrame = CFrame.new(0, 0.19, -0.36),
		Color = DARK,
	})
	part(model, "Part", {
		Name = "Trigger",
		Size = Vector3.new(0.04, 0.12, 0.04),
		CFrame = CFrame.new(0, 0.19, -0.18),
		Color = CHROME,
		Material = Enum.Material.Metal,
	})

	-- BARREL + COILS (static)
	cylinder(model, "Barrel", 0.32, 0.14, Vector3.new(0, 0.48, -0.78), DARK)
	for i, z in { -0.7, -0.78, -0.86 } do
		cylinder(model, "Coil" .. i, 0.05, 0.3, Vector3.new(0, 0.48, z), TEAL, Enum.Material.Metal)
	end
	cylinder(model, "MuzzleRing", 0.04, 0.17, Vector3.new(0, 0.48, -0.93), GLOW_AMBER, Enum.Material.Neon)
	part(model, "Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.48, -0.97),
		Transparency = 1,
	})

	-- SLIDE (animated)
	local slide = group(model, "Slide")
	part(slide, "Part", {
		Name = "SlideBody",
		Size = Vector3.new(0.27, 0.2, 0.86),
		CFrame = CFrame.new(0, 0.5, -0.22),
		Color = CHROME,
		Material = Enum.Material.Metal,
		Reflectance = 0.1,
	})
	part(slide, "Part", {
		Name = "Rib",
		Size = Vector3.new(0.05, 0.08, 0.6),
		CFrame = CFrame.new(0, 0.63, -0.25),
		Color = CREAM,
	})
	part(slide, "Part", {
		Name = "Vents",
		Size = Vector3.new(0.275, 0.03, 0.25),
		CFrame = CFrame.new(0, 0.52, -0.42),
		Color = GLOW_TEAL,
		Material = Enum.Material.Neon,
	})
	part(slide, "Part", {
		Name = "RearSight",
		Size = Vector3.new(0.2, 0.07, 0.06),
		CFrame = CFrame.new(0, 0.63, 0.15),
		Color = DARK,
	})
	for _, x in { -0.06, 0.06 } do
		part(slide, "Part", {
			Name = "RearDot",
			Size = Vector3.new(0.03, 0.03, 0.01),
			CFrame = CFrame.new(x, 0.645, 0.115),
			Color = GLOW_TEAL,
			Material = Enum.Material.Neon,
		})
	end
	part(slide, "Part", {
		Name = "FrontSight",
		Size = Vector3.new(0.04, 0.08, 0.05),
		CFrame = CFrame.new(0, 0.64, -0.6),
		Color = GLOW_AMBER,
		Material = Enum.Material.Neon,
	})

	-- MAGAZINE: energy cell in the grip (animated)
	local magazine = group(model, "Magazine")
	part(magazine, "Part", {
		Name = "Cell",
		Size = Vector3.new(0.18, 0.2, 0.26),
		CFrame = CFrame.new(0, -0.45, 0.13) * GRIP_RAKE,
		Color = TEAL,
		Material = Enum.Material.Metal,
	})
	part(magazine, "Part", {
		Name = "CellCap",
		Size = Vector3.new(0.2, 0.05, 0.28),
		CFrame = CFrame.new(0, -0.56, 0.16) * GRIP_RAKE,
		Color = GLOW_AMBER,
		Material = Enum.Material.Neon,
	})

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = part(flash, "Part", {
		Name = "FlashCore",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.38, 0.38, 0.38),
		CFrame = CFrame.new(0, 0.48, -1.12),
		Color = GLOW_AMBER,
		Material = Enum.Material.Neon,
		Transparency = 0.15,
	})
	local light = Instance.new("PointLight")
	light.Color = GLOW_AMBER
	light.Brightness = 3
	light.Range = 10
	light.Parent = flashPart

	return model
end

return Pistol
