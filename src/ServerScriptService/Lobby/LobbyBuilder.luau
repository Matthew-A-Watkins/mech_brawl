--[[
	LobbyBuilder
	Type:     ModuleScript
	Location: ServerScriptService > Lobby > LobbyBuilder

	Builds the lobby hangar into Workspace.Lobby at LobbyConfig.Origin:
	  * a big hangar (floor, walls, roof beams) with a spawn at the back
	  * a movement playground: ramps, wall-run walls, crates, a catwalk
	  * LobbyConfig.Pads deployment pads along the front: a glowing ring (run in to
	    join that squad), corner light posts, a sign anchor above (clients draw the
	    sign) and a showcase mech behind it

	Build() -> { spawn: SpawnLocation, pads = { { index, center: Vector3, folder } } }
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LobbyConfig = require(ReplicatedStorage:WaitForChild("Lobby"):WaitForChild("LobbyConfig"))
local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechBuilder = require(Mechs:WaitForChild("MechBuilder"))
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))

local LobbyBuilder = {}

local FLOOR = Color3.fromRGB(58, 60, 66)
local WALL = Color3.fromRGB(120, 124, 130)
local METAL = Color3.fromRGB(62, 66, 76)
local ACCENT = Color3.fromRGB(255, 150, 60)
local PAD = Color3.fromRGB(90, 255, 230)

local function part(parent: Instance, props): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	local writable: any = p
	for key, value in props do
		if key ~= "ClassName" then
			writable[key] = value
		end
	end
	p.Parent = parent
	return p
end

function LobbyBuilder.Build()
	local old = Workspace:FindFirstChild("Lobby")
	if old then
		old:Destroy()
	end
	local root = Instance.new("Folder")
	root.Name = "Lobby"
	root.Parent = Workspace
	local O = LobbyConfig.Origin
	local W, D, H = 300, 220, 60

	-- Hangar shell.
	part(root, {
		Name = "Floor",
		Size = Vector3.new(W, 2, D),
		CFrame = CFrame.new(O + Vector3.new(0, -1, 0)),
		Color = FLOOR,
		Material = Enum.Material.DiamondPlate,
	})
	for _, side in { -1, 1 } do
		part(root, {
			Name = "Wall",
			Size = Vector3.new(2, H, D),
			CFrame = CFrame.new(O + Vector3.new(side * (W / 2 + 1), H / 2, 0)),
			Color = WALL,
			Material = Enum.Material.Metal,
		})
		part(root, {
			Name = "Wall",
			Size = Vector3.new(W + 4, H, 2),
			CFrame = CFrame.new(O + Vector3.new(0, H / 2, side * (D / 2 + 1))),
			Color = WALL,
			Material = Enum.Material.Metal,
		})
	end
	for x = -W / 2 + 20, W / 2 - 20, 40 do
		part(root, {
			Name = "RoofBeam",
			Size = Vector3.new(3, 4, D),
			CFrame = CFrame.new(O + Vector3.new(x, H - 2, 0)),
			Color = METAL,
			Material = Enum.Material.Metal,
		})
		local lamp = part(root, {
			Name = "Lamp",
			Size = Vector3.new(6, 0.6, 6),
			CFrame = CFrame.new(O + Vector3.new(x, H - 4.5, 0)),
			Color = Color3.fromRGB(255, 240, 210),
			Material = Enum.Material.Neon,
			CanCollide = false,
		})
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Bottom
		light.Range = 60
		light.Angle = 120
		light.Brightness = 2
		light.Parent = lamp
	end
	-- Hazard stripe along the pad line.
	part(root, {
		Name = "Stripe",
		Size = Vector3.new(W - 10, 0.1, 2),
		CFrame = CFrame.new(O + Vector3.new(0, 0.05, -D / 2 + 70)),
		Color = ACCENT,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
	})

	-- Spawn at the back.
	local spawn = part(root, {
		ClassName = "SpawnLocation",
		Name = "LobbySpawn",
		Size = Vector3.new(16, 1, 16),
		CFrame = CFrame.new(O + Vector3.new(0, 0.5, D / 2 - 25)),
		Color = METAL,
		Material = Enum.Material.Metal,
	}) :: SpawnLocation
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Enabled = true

	-- Movement playground (middle / back): ramps, wall-run walls, crates, a catwalk.
	local play = Instance.new("Folder")
	play.Name = "Playground"
	play.Parent = root
	for i, x in { -110, 110 } do
		part(play, {
			Name = "Ramp",
			Size = Vector3.new(16, 1, 40),
			CFrame = CFrame.new(O + Vector3.new(x, 6, 30)) * CFrame.Angles(math.rad(if i == 1 then -18 else 18), 0, 0),
			Color = WALL,
			Material = Enum.Material.Concrete,
		})
	end
	for _, x in { -60, 60 } do
		part(play, {
			Name = "WallRunWall",
			Size = Vector3.new(1.5, 22, 60),
			CFrame = CFrame.new(O + Vector3.new(x, 11, 20)),
			Color = Color3.fromRGB(90, 110, 140),
			Material = Enum.Material.Concrete,
		})
	end
	for _ = 1, 12 do
		local s = math.random(4, 8)
		part(play, {
			Name = "Crate",
			Size = Vector3.new(s, s, s),
			CFrame = CFrame.new(O + Vector3.new(math.random(-120, 120), s / 2, math.random(-20, 60)))
				* CFrame.Angles(0, math.random() * math.pi, 0),
			Color = Color3.fromRGB(140, 104, 60),
			Material = Enum.Material.Wood,
		})
	end
	part(play, {
		Name = "Catwalk",
		Size = Vector3.new(W - 20, 1, 8),
		CFrame = CFrame.new(O + Vector3.new(0, 18, D / 2 - 8)),
		Color = METAL,
		Material = Enum.Material.DiamondPlate,
	})
	for _, x in { -W / 2 + 30, W / 2 - 30 } do
		part(play, {
			Name = "CatwalkRamp",
			Size = Vector3.new(8, 1, 40),
			CFrame = CFrame.new(O + Vector3.new(x, 9, D / 2 - 32)) * CFrame.Angles(math.rad(25), 0, 0),
			Color = METAL,
			Material = Enum.Material.DiamondPlate,
		})
	end

	-- Deployment pads along the front.
	local padsFolder = Instance.new("Folder")
	padsFolder.Name = "Pads"
	padsFolder.Parent = root
	local pads = {}
	local count = LobbyConfig.Pads
	local spacing = (W - 40) / count
	for i = 1, count do
		local center = O + Vector3.new(-W / 2 + 20 + (i - 0.5) * spacing, 0, -D / 2 + 50)
		local f = Instance.new("Folder")
		f.Name = "Pad" .. i
		f:SetAttribute("Index", i)
		f:SetAttribute("Center", center)
		f:SetAttribute("Radius", LobbyConfig.PadRadius)
		f.Parent = padsFolder
		local r = LobbyConfig.PadRadius
		part(f, {
			Name = "PadBase",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.4, r * 2 + 2, r * 2 + 2),
			CFrame = CFrame.new(center + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = METAL,
			Material = Enum.Material.Metal,
		})
		part(f, {
			Name = "Ring",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.1, r * 2, r * 2),
			CFrame = CFrame.new(center + Vector3.new(0, 0.45, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = PAD,
			Material = Enum.Material.Neon,
			Transparency = 0.45,
			CanCollide = false,
			CanQuery = false,
		})
		for k = 0, 3 do
			local a = k * math.pi / 2 + math.pi / 4
			local post = part(f, {
				Name = "LightPost",
				Size = Vector3.new(1, 6, 1),
				CFrame = CFrame.new(center + Vector3.new(math.cos(a) * (r + 1.5), 3, math.sin(a) * (r + 1.5))),
				Color = PAD,
				Material = Enum.Material.Neon,
			})
			local glow = Instance.new("PointLight")
			glow.Color = PAD
			glow.Range = 10
			glow.Brightness = 1
			glow.Parent = post
		end
		part(f, {
			Name = "SignAnchor",
			Size = Vector3.new(1, 1, 1),
			CFrame = CFrame.new(center + Vector3.new(0, 16, 0)),
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
		})
		-- Showcase mech behind the pad (static).
		local ok, mech = pcall(function()
			local config = MechKit.BuildConfig(MechKit.Default())
			return MechBuilder.Build(config, 0, CFrame.lookAt(center + Vector3.new(0, 0, -30), center + Vector3.new(0, 0, 10)))
		end)
		if ok and mech then
			mech.Name = "ShowcaseMech"
			for _, descendant in mech:GetDescendants() do
				if descendant:IsA("BasePart") then
					descendant.Anchored = true
				end
			end
			local humanoid = mech:FindFirstChildOfClass("Humanoid")
			if humanoid then
				humanoid:Destroy() -- a statue, not a rig
			end
			mech:SetAttribute("IsMech", nil)
			mech.Parent = f
		end
		table.insert(pads, { index = i, center = center, folder = f })
	end

	return { spawn = spawn, pads = pads }
end

return LobbyBuilder
