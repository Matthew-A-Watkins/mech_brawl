--[[
	Launcher
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Launcher

	Shoulder-fired rocket launcher carried by Rocket Grunts (third person only; the
	CharacterAnimator holds it on the right shoulder). Olive tube with a flared venturi
	at the back, a front grip, a flip-up sight and a glowing warhead poking out the front.

	Item contract: see Items/Knife (Hold / Motion only matter in first person, which
	nobody uses this in).
]]

local Builder = require(script.Parent.Parent.ViewmodelBuilder)

local LEFT_HAND_POSITION = Vector3.new(0, -0.1, -1.1) -- on the front grip (item space)

local Launcher = {}

Launcher.Name = "Launcher"
Launcher.AssetName = "Launcher"
Launcher.Hold = CFrame.new(0.9, -0.9, -1.6)
Launcher.Grip = CFrame.identity
Launcher.LeftHand = CFrame.new(LEFT_HAND_POSITION)
Launcher.Motion = { Bob = 0.6, Sway = 0.6 }

local OLIVE = Color3.fromRGB(78, 84, 60)
local OLIVE_DARK = Color3.fromRGB(54, 58, 42)
local DARK = Color3.fromRGB(30, 30, 34)
local GLOW = Color3.fromRGB(255, 140, 40)

local box, cyl, group = Builder.Box, Builder.Cylinder, Builder.Group

-- Item space: origin = the rear grip (in the right fist), -Z = the muzzle, +Y up.
function Launcher.Build(): Model
	local custom = Builder.LoadAsset(Launcher.AssetName)
	if custom then
		custom.Name = Launcher.Name
		return custom
	end
	local model = Instance.new("Model")
	model.Name = Launcher.Name
	local neon, metal = Enum.Material.Neon, Enum.Material.Metal

	box(model, "Grip", Vector3.new(0.2, 0.5, 0.26), CFrame.new(0, -0.05, 0) * CFrame.Angles(math.rad(-12), 0, 0), DARK)
	box(model, "FrontGrip", Vector3.new(0.18, 0.45, 0.22), CFrame.new(LEFT_HAND_POSITION + Vector3.new(0, 0.05, 0)), DARK)
	cyl(model, "Tube", 3.6, 0.55, Vector3.new(0, 0.52, -0.5), OLIVE, metal)
	for i, z in { 0.6, -0.4, -1.6 } do
		cyl(model, "Band" .. i, 0.08, 0.6, Vector3.new(0, 0.52, z), OLIVE_DARK, metal)
	end
	cyl(model, "Venturi", 0.45, 0.72, Vector3.new(0, 0.52, 1.45), DARK, metal)
	cyl(model, "VenturiGlow", 0.04, 0.5, Vector3.new(0, 0.52, 1.68), GLOW, neon)
	cyl(model, "MuzzleLip", 0.12, 0.64, Vector3.new(0, 0.52, -2.3), OLIVE_DARK, metal)
	cyl(model, "Warhead", 0.4, 0.4, Vector3.new(0, 0.52, -2.45), GLOW, neon)
	box(model, "Sight", Vector3.new(0.06, 0.3, 0.08), CFrame.new(-0.3, 0.85, -0.9), DARK)
	box(model, "SightGlass", Vector3.new(0.05, 0.12, 0.02), CFrame.new(-0.3, 0.95, -0.9), GLOW, neon)
	box(model, "Strap", Vector3.new(0.04, 0.04, 2.2), CFrame.new(0.3, 0.3, -0.4), DARK)
	Builder.Part("Part", {
		Name = "Muzzle",
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.new(0, 0.52, -2.7),
		Transparency = 1,
	}).Parent = model

	local flash = group(model, "Flash")
	flash:SetAttribute("HiddenByDefault", true)
	local core = Builder.Ball(flash, "FlashCore", 0.9, Vector3.new(0, 0.52, -2.9), GLOW, neon)
	core.Transparency = 0.15
	Builder.Ball(flash, "Backblast", 1.1, Vector3.new(0, 0.52, 2.0), Color3.fromRGB(255, 200, 120), neon).Transparency = 0.3
	local light = Instance.new("PointLight")
	light.Color = GLOW
	light.Brightness = 4
	light.Range = 14
	light.Parent = core

	return model
end

return Launcher
