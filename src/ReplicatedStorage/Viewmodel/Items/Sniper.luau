--[[
	Sniper
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Sniper

	Retro-futuristic single-shot rifle: dark gunmetal receiver, cream thumbhole stock,
	long barrel with coil rings and a chrome muzzle brake, a big chrome scope with a
	teal lens glint, and a glowing energy cell in the breech. Two-handed.
	Stats live in WeaponConfig.Weapons.Sniper.

	Animated groups:
	  Bolt      - straight-pull bolt: flies back on the shot, slams home after reloading
	  Magazine  - the single energy cell: ejected and replaced by the left hand
	  Flash     - big muzzle flash, hidden by default
	  LeftArm   - added by the viewmodel from LeftHand below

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

local CELL_POSITION = Vector3.new(0.17, 0.42, -0.25) -- energy cell in the breech (right side)

local Sniper = {}

Sniper.Name = "Sniper"
Sniper.AssetName = "Sniper"

Sniper.Hold = CFrame.lookAt(HAND_POSITION, AIM_POINT)
Sniper.Grip = CFrame.identity
Sniper.LeftHand = CFrame.lookAt(LEFT_HAND_POSITION, LEFT_HAND_POSITION - LEFT_FOREARM_DIRECTION)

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
	Duration = 0.8,
	Offset = Vector3.new(0.15, -0.8, 0.3),
	Rotation = Vector3.new(-30, 25, 35),
}

-- Cycle after every shot: gun rolls to show the breech, the left hand plucks the spent
-- cell out (up and to the right), loads a fresh one, returns; the bolt slams home.
Sniper.Reload = {
	Style = "TwoHand",
	MagAxis = Vector3.new(0.85, 0.5, 0).Unit,
	MagDrop = 1.1,
	HandToMag = CELL_POSITION - LEFT_HAND_POSITION,
	TiltRotation = Vector3.new(4, 6, 14),
	TiltPosition = Vector3.new(-0.05, 0.08, 0.05),
}

local CREAM = Color3.fromRGB(226, 218, 196)
local CHROME = Color3.fromRGB(190, 195, 205)
local GUNMETAL = Color3.fromRGB(58, 62, 72)
local DARK = Color3.fromRGB(32, 32, 40)
local TEAL = Color3.fromRGB(40, 170, 170)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)
local GLOW_VIOLET = Color3.fromRGB(235, 170, 255)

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
function Sniper.Build(): Model
	local custom = Builder.LoadAsset(Sniper.AssetName)
	if custom then
		custom.Name = Sniper.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Sniper.Name
	local neon = Enum.Material.Neon
	local metal = Enum.Material.Metal

	-- BODY (static)
	box(model, "PistolGrip", Vector3.new(0.2, 0.55, 0.3), CFrame.new(0, -0.08, 0.03) * GRIP_RAKE, DARK)
	box(model, "Receiver", Vector3.new(0.28, 0.32, 1.2), CFrame.new(0, 0.35, -0.3), GUNMETAL, metal)
	box(model, "ReceiverStripe", Vector3.new(0.285, 0.035, 0.9), CFrame.new(0, 0.27, -0.3), GLOW_VIOLET, neon)
	box(model, "TriggerGuard", Vector3.new(0.06, 0.05, 0.26), CFrame.new(0, 0.1, -0.22), DARK)
	box(model, "Trigger", Vector3.new(0.04, 0.12, 0.04), CFrame.new(0, 0.17, -0.16), CHROME, metal)

	-- Thumbhole stock
	box(model, "StockTop", Vector3.new(0.22, 0.14, 1.2), CFrame.new(0, 0.42, 0.85), CREAM)
	box(model, "StockBottom", Vector3.new(0.22, 0.12, 0.8), CFrame.new(0, 0.06, 1.05), CREAM)
	box(model, "StockRear", Vector3.new(0.22, 0.5, 0.16), CFrame.new(0, 0.25, 1.38), CREAM)
	box(model, "Buttpad", Vector3.new(0.24, 0.52, 0.08), CFrame.new(0, 0.25, 1.5), DARK)
	box(model, "CheekRest", Vector3.new(0.23, 0.05, 0.5), CFrame.new(0, 0.51, 0.9), GLOW_AMBER, neon)

	-- Handguard, barrel, coils, muzzle brake
	box(model, "Handguard", Vector3.new(0.3, 0.28, 1.0), CFrame.new(0, 0.34, -1.4), GUNMETAL, metal)
	box(model, "HandguardVents", Vector3.new(0.305, 0.035, 0.7), CFrame.new(0, 0.38, -1.4), GLOW_TEAL, neon)
	cylinder(model, "Barrel", 2.4, 0.12, Vector3.new(0, 0.38, -2.1), DARK)
	for i, z in { -2.9, -3.0, -3.1, -3.2 } do
		cylinder(model, "Coil" .. i, 0.05, 0.26, Vector3.new(0, 0.38, z), TEAL, metal)
	end
	box(model, "MuzzleBrake", Vector3.new(0.22, 0.16, 0.3), CFrame.new(0, 0.38, -3.45), CHROME, metal)
	box(model, "BrakeVents", Vector3.new(0.225, 0.04, 0.2), CFrame.new(0, 0.38, -3.45), GLOW_VIOLET, neon)
	part(model, "Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.38, -3.62),
		Transparency = 1,
	})

	-- Scope
	for _, z in { -0.7, -0.2 } do
		box(model, "ScopeMount", Vector3.new(0.08, 0.2, 0.08), CFrame.new(0, 0.6, z), DARK)
	end
	cylinder(model, "ScopeTube", 1.0, 0.2, Vector3.new(0, 0.78, -0.45), CHROME, metal)
	cylinder(model, "ScopeBell", 0.22, 0.3, Vector3.new(0, 0.78, -1.02), CHROME, metal)
	cylinder(model, "ScopeLens", 0.02, 0.26, Vector3.new(0, 0.78, -1.14), GLOW_TEAL, neon)
	cylinder(model, "Eyepiece", 0.16, 0.26, Vector3.new(0, 0.78, 0.12), DARK)
	box(model, "ScopeTurret", Vector3.new(0.12, 0.1, 0.12), CFrame.new(0, 0.92, -0.45), DARK)

	-- BOLT (animated): straight-pull handle on the right
	local bolt = group(model, "Bolt")
	box(bolt, "BoltHandle", Vector3.new(0.2, 0.06, 0.08), CFrame.new(0.22, 0.45, 0.05), CHROME, metal)
	part(bolt, "Part", {
		Name = "BoltKnob",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.12, 0.12, 0.12),
		CFrame = CFrame.new(0.33, 0.45, 0.05),
		Color = GLOW_AMBER,
		Material = neon,
	})

	-- ENERGY CELL in the breech (animated)
	local cell = group(model, "Magazine")
	box(cell, "Cell", Vector3.new(0.12, 0.16, 0.26), CFrame.new(CELL_POSITION), GLOW_VIOLET, neon)
	box(cell, "CellCaps", Vector3.new(0.13, 0.17, 0.05), CFrame.new(CELL_POSITION), CHROME, metal)

	-- MUZZLE FLASH (hidden until fired)
	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local flashPart = part(flash, "Part", {
		Name = "FlashCore",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.8, 0.8, 0.8),
		CFrame = CFrame.new(0, 0.38, -3.95),
		Color = GLOW_VIOLET,
		Material = neon,
		Transparency = 0.1,
	})
	local light = Instance.new("PointLight")
	light.Color = GLOW_VIOLET
	light.Brightness = 5
	light.Range = 18
	light.Parent = flashPart

	return model
end

return Sniper
