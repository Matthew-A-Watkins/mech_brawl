--[[
	HealDrones
	Type:     ModuleScript
	Location: ReplicatedStorage > Match > Client > HealDrones

	The base repair drone, drawn on every client. The server sets a pilot's HealDrone
	attribute ("Idle" / "Healing", MatchServer, MatchConfig.BaseHeal) while they're on
	foot in their own base; this flies a little drone out to hover over their shoulder:
	  Idle     bobbing, rotors spinning, soft green glow
	  Healing  a pulsing green beam into the pilot's chest, sparkles on them, and (for
	           your own pilot) a small "REPAIRING" readout under the crosshair
	It shrinks away when they leave the base or board their mech.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local HealDrones = {}
HealDrones.__index = HealDrones

local GREEN = Color3.fromRGB(110, 255, 150)
local BODY = Color3.fromRGB(226, 218, 196) -- the mechs' cream armour
local DARK = Color3.fromRGB(34, 34, 42)
local OFFSET = Vector3.new(1.9, 2.7, 0.9) -- right, up, back from the pilot's root
local FOLLOW = 9 -- how tightly it follows (higher = snappier)
local GROW = 4 -- per second, in / out

local function part(props, parent: Instance): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = parent
	return p
end

function HealDrones.new()
	local self = setmetatable({}, HealDrones)
	self.drones = {} -- [character] = drone
	self.folder = Instance.new("Folder")
	self.folder.Name = "HealDrones"
	self.folder.Parent = Workspace.CurrentCamera

	-- Your own readout (you rarely see your own drone in first person).
	local gui = Instance.new("ScreenGui")
	gui.Name = "HealReadout"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 44
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0.5, 46)
	label.Size = UDim2.fromOffset(240, 20)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextSize = 14
	label.TextColor3 = GREEN
	label.TextStrokeTransparency = 0.5
	label.Text = "✚ REPAIRING"
	label.Visible = false
	label.Parent = gui
	self.readout = label
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	RunService.PreRender:Connect(function(dt)
		self:_step(math.min(dt, 0.1))
	end)
	return self
end

-- Pilots that might have a drone: players' characters and AI pilots.
local function candidates(): { Model }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	local bots = Workspace:FindFirstChild("Bots")
	if bots then
		for _, model in bots:GetChildren() do
			if model:IsA("Model") then
				table.insert(list, model)
			end
		end
	end
	return list
end

function HealDrones:_build(character: Model)
	local model = Instance.new("Model")
	model.Name = "HealDrone"
	local body = part({
		Name = "Body",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.1, 1.1, 1.1),
		Color = BODY,
	}, model)
	local core = part({
		Name = "Core",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.55, 0.55, 0.55),
		Color = GREEN,
		Material = Enum.Material.Neon,
	}, model)
	local ring = part({
		Name = "Ring",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.18, 1.7, 1.7),
		Color = DARK,
	}, model)
	local rotors = {}
	for i = 1, 4 do
		rotors[i] = part({
			Name = "Rotor",
			Size = Vector3.new(0.9, 0.05, 0.16),
			Color = DARK,
			Transparency = 0.25,
		}, model)
	end
	local light = Instance.new("PointLight")
	light.Color = GREEN
	light.Range = 8
	light.Brightness = 1.5
	light.Shadows = false
	light.Parent = core

	-- Beam: drone core -> the pilot's chest.
	local from = Instance.new("Attachment")
	from.Parent = core
	local to = Instance.new("Attachment") -- (moved to the pilot's chest every frame)
	to.Parent = body
	local beam = Instance.new("Beam")
	beam.Attachment0 = from
	beam.Attachment1 = to
	beam.Color = ColorSequence.new(GREEN)
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.FaceCamera = true
	beam.Width0 = 0.35
	beam.Width1 = 0.6
	beam.Segments = 12
	beam.CurveSize0 = 0.6
	beam.CurveSize1 = -0.4
	beam.TextureSpeed = 3
	beam.Enabled = false
	beam.Parent = core
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Color = ColorSequence.new(GREEN)
	sparkles.LightEmission = 1
	sparkles.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	sparkles.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	sparkles.Lifetime = NumberRange.new(0.5, 0.9)
	sparkles.Speed = NumberRange.new(1.5, 3)
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.Acceleration = Vector3.new(0, 4, 0)
	sparkles.Rate = 0
	sparkles.Parent = to

	model.Parent = self.folder
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return {
		model = model,
		parts = { body, core, ring, rotors[1], rotors[2], rotors[3], rotors[4] },
		cframes = table.create(7, CFrame.identity),
		sizes = { body.Size, core.Size, ring.Size, rotors[1].Size, rotors[2].Size, rotors[3].Size, rotors[4].Size },
		core = core,
		light = light,
		beam = beam,
		target = to,
		sparkles = sparkles,
		position = if root then root.Position + OFFSET else Vector3.zero,
		grow = 0,
		spin = 0,
		seed = math.random() * 10,
	}
end

function HealDrones:_step(dt: number)
	local seen = {}
	local localCharacter = Players.LocalPlayer.Character
	local myHealing = false
	local t = os.clock()
	for _, character in candidates() do
		local state = character:GetAttribute("HealDrone")
		local drone = self.drones[character]
		if state and not drone then
			drone = self:_build(character)
			self.drones[character] = drone
		end
		if drone then
			seen[character] = true
			if character == localCharacter and state == "Healing" then
				myHealing = true
			end
			if not self:_update(character, drone, state, dt, t) then
				drone.model:Destroy()
				self.drones[character] = nil
			end
		end
	end
	for character, drone in self.drones do
		if not seen[character] then
			drone.model:Destroy()
			self.drones[character] = nil
		end
	end
	self.readout.Visible = myHealing
	if myHealing then
		self.readout.TextTransparency = 0.15 + 0.25 * (0.5 + 0.5 * math.sin(t * 6))
	end
end

-- Returns false once the drone has shrunk away.
function HealDrones:_update(character: Model, drone, state: string?, dt: number, t: number): boolean
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local chest = (character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso") or root) :: BasePart?
	if not root or not chest or not root.Parent then
		return false
	end
	drone.grow = math.clamp(drone.grow + (if state then GROW else -GROW) * dt, 0, 1)
	if drone.grow <= 0 and not state then
		return false
	end
	local healing = state == "Healing"

	-- Follow a spot over the right shoulder, bobbing and drifting a little.
	local wobble = Vector3.new(math.sin(t * 1.3 + drone.seed) * 0.25, math.sin(t * 2.1 + drone.seed) * 0.3, math.cos(t * 1.7 + drone.seed) * 0.2)
	local goal = root.CFrame:PointToWorldSpace(OFFSET) + wobble
	drone.position = drone.position:Lerp(goal, 1 - math.exp(-FOLLOW * dt))
	local look = if healing then (chest.Position - drone.position) else root.CFrame.LookVector
	local base = CFrame.lookAt(drone.position, drone.position + (if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis))
	local g = drone.grow * drone.grow * (3 - 2 * drone.grow)

	drone.spin += dt * (if healing then 40 else 26)
	local cframes = drone.cframes
	cframes[1] = base
	cframes[2] = base * CFrame.new(0, 0, -0.35)
	cframes[3] = base * CFrame.Angles(0, 0, math.pi / 2)
	for i = 1, 4 do
		local angle = drone.spin + i * math.pi / 2
		local arm = Vector3.new(math.cos(i * math.pi / 2 + math.pi / 4), 0, math.sin(i * math.pi / 2 + math.pi / 4)) * 0.95
		cframes[3 + i] = base * CFrame.new(arm + Vector3.new(0, 0.62, 0)) * CFrame.Angles(0, angle, 0)
	end
	for i, p in drone.parts do
		p.Size = drone.sizes[i] * math.max(g, 0.01)
	end
	Workspace:BulkMoveTo(drone.parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)

	-- The heal beam into the chest.
	local pulse = 0.5 + 0.5 * math.sin(t * 9)
	drone.target.WorldPosition = chest.Position
	drone.beam.Enabled = healing and g > 0.6
	drone.beam.Width0 = 0.25 + 0.2 * pulse
	drone.beam.Width1 = 0.45 + 0.35 * pulse
	drone.beam.Transparency = NumberSequence.new(0.15 + 0.25 * (1 - pulse))
	drone.sparkles.Rate = if healing then 24 else 0
	drone.light.Brightness = (if healing then 2 + 2 * pulse else 1.2) * g
	drone.core.Transparency = if healing then 0 else 0.25
	return true
end

return HealDrones
