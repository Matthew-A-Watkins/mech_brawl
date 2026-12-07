--[[
	ViewmodelBuilder
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > ViewmodelBuilder

	Builds viewmodel geometry. Everything is built around the origin in its own local
	space ("hand space" for arms, "item space" for items); ViewmodelController moves it
	into place every frame.

	CUSTOM ASSETS
	Put a Model in ReplicatedStorage > ViewmodelAssets named "Arms" / "LeftArm" (or an
	item's AssetName, e.g. "Knife") and it replaces the placeholder. Add an Attachment
	named "Grip" anywhere inside it:
	  * Arms / LeftArm: Grip = centre of the palm, forearm running back along +Z.
	  * Items: Grip = where the hand holds it, -Z pointing toward the tip/muzzle.
	Without a Grip attachment the model's pivot is used.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Builder = {}

-- Makes a part render-only: no physics, no collisions, no queries, no shadow.
function Builder.PreparePart(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Locked = true
end

function Builder.Part(className: string, props: { [string]: any }): BasePart
	local part = Instance.new(className) :: BasePart
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.SmoothPlastic
	local writable: any = part
	for key, value in props do
		writable[key] = value
	end
	Builder.PreparePart(part)
	return part
end

-- Re-expresses every part of `model` relative to `origin` (so origin becomes CFrame.identity).
function Builder.Normalize(model: Model, origin: CFrame)
	local inverse = origin:Inverse()
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.CFrame = inverse * descendant.CFrame
			Builder.PreparePart(descendant)
		end
	end
end

-- Returns a normalized clone of ReplicatedStorage.ViewmodelAssets[name], or nil.
function Builder.LoadAsset(name: string?): Model?
	if not name then
		return nil
	end
	local folder = ReplicatedStorage:FindFirstChild("ViewmodelAssets")
	local source = folder and folder:FindFirstChild(name)
	if not source or not source:IsA("Model") then
		return nil
	end
	local clone = source:Clone()
	local grip = clone:FindFirstChild("Grip", true)
	local origin = if grip and grip:IsA("Attachment") then grip.WorldCFrame else clone:GetPivot()
	Builder.Normalize(clone, origin)
	return clone
end

local function skinColor(character: Model?, config): Color3
	if config.Arms.UseCharacterSkin and character then
		local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
		if hand and hand:IsA("BasePart") then
			return hand.Color
		end
	end
	return config.Arms.SkinColor
end

--[[
	Placeholder arm in hand space: fist centred at the origin, forearm running straight
	back along +Z. `side` is "Right" (default) or "Left"; the left arm is the mirror image
	(thumb on the other side). The item's Hold / LeftHand decides where it points on screen.

	Custom asset names: "Arms" for the right arm, "LeftArm" for the left.
]]
function Builder.BuildArm(character: Model?, config, side: string?): Model
	local left = side == "Left"
	local assetName = if left then "LeftArm" else "Arms"
	local custom = Builder.LoadAsset(assetName)
	if custom then
		custom.Name = assetName
		return custom
	end

	local A = config.Arms
	local skin = skinColor(character, config)
	local handColor = A.GloveColor or skin
	local handMaterial = if A.GloveColor then Enum.Material.Fabric else Enum.Material.SmoothPlastic
	local mirror = if left then -1 else 1 -- flips X offsets for the left arm

	local model = Instance.new("Model")
	model.Name = assetName

	local parts = {
		Builder.Part("Part", {
			Name = "Hand",
			Size = Vector3.new(0.3, 0.32, 0.38),
			CFrame = CFrame.identity,
			Color = handColor,
			Material = handMaterial,
		}),
		Builder.Part("Part", {
			Name = "Thumb",
			Size = Vector3.new(0.1, 0.1, 0.22),
			CFrame = CFrame.new(-0.17 * mirror, 0.07, -0.05) * CFrame.Angles(0, math.rad(-12 * mirror), 0),
			Color = handColor,
			Material = handMaterial,
		}),
		Builder.Part("Part", {
			Name = "Wrist",
			Size = Vector3.new(0.24, 0.24, 0.45),
			CFrame = CFrame.new(0.01 * mirror, -0.03, 0.4),
			Color = skin,
		}),
		Builder.Part("Part", {
			Name = "Cuff",
			Size = Vector3.new(0.35, 0.35, 0.09),
			CFrame = CFrame.new(0.03 * mirror, -0.05, 0.64),
			Color = A.CuffColor,
			Material = Enum.Material.Fabric,
		}),
		Builder.Part("Part", {
			Name = "Sleeve",
			Size = Vector3.new(0.33, 0.33, 1.3),
			CFrame = CFrame.new(0.03 * mirror, -0.05, 1.32),
			Color = A.SleeveColor,
			Material = Enum.Material.Fabric,
		}),
	}
	for _, part in parts do
		part.Parent = model
	end
	return model
end

-- Right arm (kept for callers that only need the main hand).
function Builder.BuildArms(character: Model?, config): Model
	return Builder.BuildArm(character, config, "Right")
end

return Builder
