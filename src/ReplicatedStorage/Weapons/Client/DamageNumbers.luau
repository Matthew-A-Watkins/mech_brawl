--[[
	DamageNumbers
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > Client > DamageNumbers

	Floating damage numbers above whatever you hit. Hits on the same target while its
	number is still showing ADD UP, so a spray or a body-then-head combo shows the total
	you dealt. Each hit pops the number; it fades out WeaponConfig.DamageNumbers.LingerTime
	after your last hit. Colour: white body, yellow head / mech vent, grey limb, cyan
	cockpit shield, orange pilot (through the cockpit), red on a kill. The hit that
	cracks a mech's cockpit shield also pops a blue broken-shield symbol.

	Driven only by server-confirmed damage (WeaponServer's HitConfirmed), so the numbers
	are exactly what the target lost.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local DamageNumbers = {}
DamageNumbers.__index = DamageNumbers

local function anchorFor(humanoid: Humanoid): BasePart?
	local model = humanoid.Parent
	if not model then
		return nil
	end
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head
	end
	return humanoid.RootPart or (model:IsA("Model") and model.PrimaryPart) or nil
end

function DamageNumbers.new(config)
	local self = setmetatable({}, DamageNumbers)
	self.config = config.DamageNumbers
	self.entries = {}

	self.folder = Instance.new("Folder")
	self.folder.Name = "DamageNumbers"
	self.folder.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	self._connection = RunService.RenderStepped:Connect(function()
		self:_update()
	end)
	return self
end

function DamageNumbers:_colorFor(zone: string, killed: boolean): Color3
	local C = self.config
	if killed then
		return C.KillColor
	elseif zone == "Head" then
		return C.HeadColor
	elseif zone == "Limb" then
		return C.LimbColor
	elseif zone == "Weak" then
		return C.WeakColor
	elseif zone == "Shield" or zone == "ShieldBreak" then
		return C.ShieldColor
	elseif zone == "Pilot" then
		return C.PilotColor
	elseif zone == "Burn" then
		return C.BurnColor or C.BodyColor
	elseif zone == "Deflect" then
		return C.DeflectColor or C.BodyColor
	end
	return C.BodyColor
end

function DamageNumbers:_create(adornee: BasePart)
	local C = self.config
	local gui = Instance.new("BillboardGui")
	gui.Name = "DamageNumber"
	gui.Adornee = adornee
	gui.Size = UDim2.fromOffset(C.Size.X, C.Size.Y) -- pixel-sized: readable at any distance
	gui.StudsOffsetWorldSpace = Vector3.new(0, C.HeightOffset, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = math.huge

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.TextStrokeTransparency = 0.3
	label.Parent = gui

	local scale = Instance.new("UIScale")
	scale.Parent = label

	gui.Parent = self.folder
	return { gui = gui, label = label, scale = scale, total = 0, lastHit = 0, killed = false }
end

-- Called for every server-confirmed hit.
function DamageNumbers:Add(humanoid: Instance?, damage: number, zone: string, killed: boolean)
	if typeof(humanoid) ~= "Instance" or not humanoid:IsA("Humanoid") then
		return
	end
	local adornee = anchorFor(humanoid)
	if not adornee then
		return
	end

	local now = os.clock()
	local entry = self.entries[humanoid]
	if entry and now - entry.lastHit > self.config.LingerTime then
		entry.gui:Destroy()
		entry = nil
	end
	if not entry then
		entry = self:_create(adornee)
		self.entries[humanoid] = entry
	end

	entry.total += damage
	entry.lastHit = now
	entry.killed = entry.killed or killed
	entry.label.Text = tostring(math.floor(entry.total + 0.5))
	entry.label.TextColor3 = self:_colorFor(zone, entry.killed)
	if zone == "ShieldBreak" then
		self:_shieldBreak(adornee)
	end
end

-- A blue shield badge with a crack through it, popping above the number.
function DamageNumbers:_shieldBreak(adornee: BasePart)
	local C = self.config
	local blue = C.ShieldColor
	local gui = Instance.new("BillboardGui")
	gui.Name = "ShieldBreak"
	gui.Adornee = adornee
	gui.Size = UDim2.fromOffset(84, 84)
	gui.StudsOffsetWorldSpace = Vector3.new(0, C.HeightOffset + 4, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = math.huge

	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromScale(1, 1)
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Scale = 1.6
	scale.Parent = holder

	-- Two halves of a shield-shaped badge, split by the crack.
	local pieces = {}
	for i, side in { -1, 1 } do
		local half = Instance.new("Frame")
		half.BackgroundColor3 = blue
		half.BackgroundTransparency = 0.35
		half.BorderSizePixel = 0
		half.AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5)
		half.Position = UDim2.new(0.5, side * 2, 0.5, 0)
		half.Size = UDim2.fromScale(0.42, 0.8)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.35, 0)
		corner.Parent = half
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.new(1, 1, 1)
		stroke.Thickness = 2
		stroke.Parent = half
		half.Parent = holder
		pieces[i] = half
	end
	-- The crack: a white zig-zag down the middle.
	for k, rotation in { 25, -30, 25 } do
		local crack = Instance.new("Frame")
		crack.BackgroundColor3 = Color3.new(1, 1, 1)
		crack.BorderSizePixel = 0
		crack.AnchorPoint = Vector2.new(0.5, 0.5)
		crack.Position = UDim2.fromScale(0.5, 0.25 + (k - 1) * 0.25)
		crack.Size = UDim2.new(0, 4, 0.3, 0)
		crack.Rotation = rotation
		crack.Parent = holder
		table.insert(pieces, crack)
	end
	gui.Parent = self.folder

	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(0.35, function()
		-- The halves fall apart and fade.
		for i, piece in pieces do
			local goal: { [string]: any } = { BackgroundTransparency = 1 }
			if i <= 2 then
				local side = if i == 1 then -1 else 1
				goal.Position = UDim2.new(0.5, side * 18, 0.65, 0)
				goal.Rotation = side * 20
			end
			TweenService:Create(piece, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In), goal):Play()
			local stroke = piece:FindFirstChildOfClass("UIStroke")
			if stroke then
				TweenService:Create(stroke, TweenInfo.new(0.6), { Transparency = 1 }):Play()
			end
		end
	end)
	task.delay(1.1, function()
		gui:Destroy()
	end)
end

function DamageNumbers:_update()
	local C = self.config
	local now = os.clock()
	local fadeStart = C.LingerTime - C.FadeTime
	for humanoid, entry in self.entries do
		local age = now - entry.lastHit
		if age > C.LingerTime or not entry.gui.Adornee or not entry.gui.Adornee.Parent then
			entry.gui:Destroy()
			self.entries[humanoid] = nil
		else
			local pop = math.max(0, 1 - age / C.PopTime)
			entry.scale.Scale = 1 + (C.PopScale - 1) * pop * pop
			local fade = math.clamp((age - fadeStart) / C.FadeTime, 0, 1)
			entry.label.TextTransparency = fade
			entry.label.TextStrokeTransparency = 0.3 + 0.7 * fade
		end
	end
end

function DamageNumbers:Clear()
	for humanoid, entry in self.entries do
		entry.gui:Destroy()
		self.entries[humanoid] = nil
	end
end

function DamageNumbers:Destroy()
	self._connection:Disconnect()
	self:Clear()
	self.folder:Destroy()
end

return DamageNumbers
