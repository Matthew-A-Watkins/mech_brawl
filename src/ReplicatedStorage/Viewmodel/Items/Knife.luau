--[[
	Knife
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Items > Knife

	ITEM DEFINITION CONTRACT (an inventory just hands one of these to
	ViewmodelController:Equip(item)):
		Name: string
		AssetName: string?   -- optional model in ReplicatedStorage.ViewmodelAssets to use instead of Build()
		Hold: CFrame         -- where the HAND sits relative to the camera (camera space)
		Grip: CFrame         -- where the ITEM sits relative to the hand (hand space)
		Motion: { Bob: number, Sway: number }  -- multipliers on the shared motion (heavier items < 1)
		Build(): Model       -- placeholder geometry in item space: grip at origin, -Z toward the tip

	For the knife, Hold and Grip are computed from the plain-language pose below.
	Authored at MovementConfig.Camera.BaseFov and ViewmodelConfig.Scale = 1.
]]

local Builder = require(script.Parent.Parent.ViewmodelBuilder)

--------------------------------------------------------------------------------
-- POSE (camera space: X = right, Y = up, -Z = forward; directions needn't be unit length)
-- CS-style hold: forearm enters from the bottom-right, wrist cocked, blade angled up-left
-- across the lower-right of the screen with its flat side facing you.
--------------------------------------------------------------------------------
local HAND_POSITION = Vector3.new(1.3, -1.05, -2.0) -- Where the fist sits.
local FOREARM_DIRECTION = Vector3.new(0.89, -0.2, 0.39) -- From the wrist back toward the elbow.
local BLADE_DIRECTION = Vector3.new(-0.6, 0.9, -0.1) -- From the fist toward the tip.
-- Degrees. Spins the blade about its own length. 0 = flat side facing you with the edge
-- down-left; positive turns the edge away from you. 45 = edge faces away, flat still visible;
-- ~80 = fully edge-away (you mostly see the spine).
local BLADE_ROLL = 45
local GRIP_OFFSET = Vector3.new(0, 0.03, 0) -- Nudges the handle inside the fist (hand space).

--[[
	Builds the hand frame and the knife-in-hand frame from the directions above:
	  hand +Z  = forearm direction (the arm model runs back along +Z)
	  hand +Y  = the blade direction with the forearm component removed
	  knife -Z = blade direction, knife X = hand X, so the blade's flat faces the hand's sides
]]
local function buildPose(): (CFrame, CFrame)
	local z = FOREARM_DIRECTION.Unit
	local blade = BLADE_DIRECTION.Unit
	local y = blade - z * blade:Dot(z)
	if y.Magnitude < 1e-3 then
		y = Vector3.yAxis - z * z.Y -- blade parallel to forearm: fall back to "up"
	end
	y = y.Unit
	local x = y:Cross(z)
	local hold = CFrame.fromMatrix(HAND_POSITION, x, y, z)

	local knifeZ = -hold:VectorToObjectSpace(blade)
	local knifeX = Vector3.xAxis
	local knifeY = knifeZ:Cross(knifeX).Unit
	knifeZ = knifeX:Cross(knifeY)
	local grip = CFrame.fromMatrix(GRIP_OFFSET, knifeX, knifeY, knifeZ) * CFrame.Angles(0, 0, math.rad(BLADE_ROLL))
	return hold, grip
end

local Knife = {}

Knife.Name = "Knife"
Knife.AssetName = "Knife"

Knife.Hold, Knife.Grip = buildPose()

-- A knife is light: full bob and sway.
Knife.Motion = {
	Bob = 1,
	Sway = 1,
}

--[[
	CS-style light slashes, alternating. Each slash: rest -> wind-up -> strike -> rest.
	Offsets are added to the hand pose (camera axes, studs / degrees, rotating about the
	fist), so big yaw values sweep the blade across the screen.
	Timing (fractions of WeaponConfig.Weapons.Knife.SwingDuration):
	  0 .. WindupEnd       ease out into the wind-up
	  WindupEnd .. StrikeEnd  fast sweep through the target (the hit lands in here)
	  StrikeEnd .. 1       ease back to rest
]]
Knife.Slash = {
	WindupEnd = 0.22,
	StrikeEnd = 0.5,
	Swings = {
		{ -- Right to left: cock right, sweep across and down to the left.
			Windup = { Position = Vector3.new(0.3, 0.18, 0.1), Rotation = Vector3.new(12, -40, -30) },
			Strike = { Position = Vector3.new(-0.6, -0.12, -0.2), Rotation = Vector3.new(-8, 65, 40) },
		},
		{ -- Left to right (backhand): cock left, sweep down to the right.
			Windup = { Position = Vector3.new(-0.25, 0.22, 0.05), Rotation = Vector3.new(14, 35, 30) },
			Strike = { Position = Vector3.new(0.5, -0.25, -0.15), Rotation = Vector3.new(-12, -55, -35) },
		},
	},
}

local HANDLE = Color3.fromRGB(30, 30, 33)
local METAL_DARK = Color3.fromRGB(88, 90, 95)
local BLADE = Color3.fromRGB(196, 200, 206)
local EDGE = Color3.fromRGB(232, 235, 240)

-- Generic drop-point combat knife built from parts. Grip at origin, tip toward -Z,
-- blade edge facing -Y, spine facing +Y.
function Knife.Build(): Model
	local custom = Builder.LoadAsset(Knife.AssetName)
	if custom then
		custom.Name = Knife.Name
		return custom
	end

	local model = Instance.new("Model")
	model.Name = Knife.Name

	local parts = {
		Builder.Part("Part", {
			Name = "Handle",
			Size = Vector3.new(0.12, 0.16, 0.5),
			CFrame = CFrame.new(0, 0, 0.06),
			Color = HANDLE,
		}),
		Builder.Part("Part", {
			Name = "Pommel",
			Size = Vector3.new(0.14, 0.18, 0.07),
			CFrame = CFrame.new(0, 0, 0.34),
			Color = METAL_DARK,
			Material = Enum.Material.Metal,
		}),
		Builder.Part("Part", {
			Name = "Guard",
			Size = Vector3.new(0.14, 0.3, 0.05),
			CFrame = CFrame.new(0, 0.02, -0.215),
			Color = METAL_DARK,
			Material = Enum.Material.Metal,
		}),
		Builder.Part("Part", {
			Name = "Blade",
			Size = Vector3.new(0.035, 0.17, 0.7),
			CFrame = CFrame.new(0, 0.015, -0.59),
			Color = BLADE,
			Material = Enum.Material.Metal,
			Reflectance = 0.2,
		}),
		Builder.Part("Part", {
			Name = "Edge",
			Size = Vector3.new(0.025, 0.035, 0.7),
			CFrame = CFrame.new(0, -0.06, -0.59),
			Color = EDGE,
			Material = Enum.Material.Metal,
			Reflectance = 0.3,
		}),
		-- Wedge flipped upside down: straight spine on top, edge sweeping up to the point.
		Builder.Part("WedgePart", {
			Name = "Tip",
			Size = Vector3.new(0.035, 0.17, 0.26),
			CFrame = CFrame.new(0, 0.015, -1.07) * CFrame.Angles(0, 0, math.pi),
			Color = BLADE,
			Material = Enum.Material.Metal,
			Reflectance = 0.2,
		}),
	}
	for _, part in parts do
		part.Parent = model
	end
	return model
end

return Knife
