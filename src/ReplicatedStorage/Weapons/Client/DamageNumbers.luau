--[[
	DamageNumbers
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > Client > DamageNumbers

	Floating damage numbers above whatever you hit. Hits on the same target while its
	number is still showing ADD UP, so a spray or a body-then-head combo shows the total
	you dealt. Each hit pops the number; it fades out WeaponConfig.DamageNumbers.LingerTime
	after your last hit. Colour: white body, yellow head / mech vent, grey limb, cyan
	cockpit shield, orange pilot (through the cockpit), red on a kill.

	Driven only by server-confirmed damage (WeaponServer's HitConfirmed), so the numbers
	are exactly what the target lost.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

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
	elseif zone == "Shield" then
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
