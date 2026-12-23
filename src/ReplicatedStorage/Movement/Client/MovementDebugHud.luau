--[[
	MovementDebugHud
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Client > MovementDebugHud

	Toggle with MovementConfig.Debug.HudToggleKey (F3 by default). Shows speed,
	state, dash/slide cooldowns, hop chain, ground info and a speed bar with the
	soft/hard cap marked. Built in code so there's nothing to set up.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TEXT_RATE = 1 / 15
local PEAK_HOLD = 2.5

local MovementDebugHud = {}
MovementDebugHud.__index = MovementDebugHud

local function make(className: string, props, children)
	local instance = Instance.new(className)
	for key, value in props do
		instance[key] = value
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	return instance
end

function MovementDebugHud.new(config)
	local self = setmetatable({}, MovementDebugHud)
	self.config = config
	self.controller = nil
	self._connections = {}
	self._textTimer = 0
	self._peak = 0
	self._peakTimer = 0

	local caps = config.Caps
	local barMax = caps.HardCap

	self.label = make("TextLabel", {
		Name = "Info",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 8),
		Size = UDim2.new(1, -20, 1, -40),
		Font = Enum.Font.Code,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		RichText = true,
		Text = "",
	})

	self.fill = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = Color3.fromRGB(90, 200, 255),
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
	})

	local function marker(speed: number, color: Color3)
		return make("Frame", {
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(math.clamp(speed / barMax, 0, 1), 0),
			Size = UDim2.new(0, 2, 1, 0),
		})
	end

	local bar = make("Frame", {
		Name = "SpeedBar",
		BackgroundColor3 = Color3.fromRGB(40, 40, 40),
		BorderSizePixel = 0,
		Position = UDim2.new(0, 10, 1, -24),
		Size = UDim2.new(1, -20, 0, 12),
	}, {
		self.fill,
		marker(config.Ground.SprintSpeed, Color3.fromRGB(255, 255, 255)),
		marker(caps.SoftCap, Color3.fromRGB(255, 200, 60)),
		marker(caps.HardCap, Color3.fromRGB(255, 70, 70)),
	})

	self.frame = make("Frame", {
		Name = "Panel",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.fromOffset(310, 254),
	}, { self.label, bar, make("UICorner", { CornerRadius = UDim.new(0, 6) }) })

	self.gui = make("ScreenGui", {
		Name = "MovementDebugHud",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 100,
		Enabled = config.Debug.HudVisibleInStudio and RunService:IsStudio(),
	}, { self.frame })
	self.gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	table.insert(
		self._connections,
		UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if not gameProcessed and input.KeyCode == config.Debug.HudToggleKey then
				self.gui.Enabled = not self.gui.Enabled
			end
		end)
	)
	table.insert(
		self._connections,
		RunService.RenderStepped:Connect(function(dt)
			self:_update(dt)
		end)
	)
	return self
end

function MovementDebugHud:Attach(controller)
	self.controller = controller
	self._peak = 0
end

function MovementDebugHud:Detach()
	self.controller = nil
end

local function cooldownText(seconds: number): string
	if seconds <= 0 then
		return '<font color="#7CFF7C">READY</font>'
	end
	return string.format('<font color="#FF9A5A">%.1fs</font>', seconds)
end

function MovementDebugHud:_update(dt: number)
	if not self.gui.Enabled then
		return
	end
	local controller = self.controller
	if not controller then
		self.label.Text = "MOVEMENT\nno character"
		self.fill.Size = UDim2.fromScale(0, 1)
		return
	end

	local C = self.config
	local speed = controller:GetSpeed()
	self.fill.Size = UDim2.fromScale(math.clamp(speed / C.Caps.HardCap, 0, 1), 1)
	if speed > C.Caps.SoftCap then
		self.fill.BackgroundColor3 = Color3.fromRGB(255, 200, 60)
	else
		self.fill.BackgroundColor3 = Color3.fromRGB(90, 200, 255)
	end

	self._peakTimer += dt
	if speed >= self._peak or self._peakTimer > PEAK_HOLD then
		self._peak = speed
		self._peakTimer = 0
	end

	self._textTimer += dt
	if self._textTimer < TEXT_RATE then
		return
	end
	self._textTimer = 0

	local slope = math.deg(math.acos(math.clamp(controller.groundNormal.Y, -1, 1)))
	local floor = controller.floorMaterial.Name
	local body = controller.body
	-- How fast the character really moved (from position change, floor-relative),
	-- vs. what the controller asked for.
	local actual = 0
	if body then
		local v = body:GetMeasuredVelocity()
		if controller.grounded then
			v -= controller.floorVelocity
		end
		actual = Vector3.new(v.X, 0, v.Z).Magnitude
	end
	local actualColor = if math.abs(actual - speed) > math.max(1.5, speed * 0.1) then "#FF6A6A" else "#BBBBBB"
	local lines = {
		string.format("<b>SPEED</b>  %5.1f st/s   peak %5.1f", speed, self._peak),
		string.format('<b>ACTUAL</b> <font color="%s">%5.1f st/s</font>', actualColor, actual),
		string.format("<b>VERT</b>   %5.1f st/s", controller.vy),
		string.format("<b>STATE</b>  %s  (%.2fs)", controller.stateName, controller.stateTime),
		string.format(
			"<b>GROUND</b> %s  slope %2.0f°  %s",
			if controller.grounded then "yes" else "no",
			slope,
			if controller.grounded then floor else ""
		),
		(function()
			local energy, max = controller:GetDashCharges()
			local color = if energy >= 1 then "#7CFF7C" else "#FF9A5A"
			return string.format('<b>DASH</b>   <font color="%s">%.1f / %d</font>', color, energy, max)
		end)(),
		"<b>SLIDE+</b> " .. cooldownText(controller.slideBoostCooldown),
		string.format("<b>HOPS</b>   %d", controller.hopChain),
		string.format("<b>CROUCH</b> %s", if body and body:IsCrouched() then "yes" else "no"),
		string.format("<b>FPS</b>    %d", math.floor(1 / math.max(dt, 1e-3) + 0.5)),
	}
	self.label.Text = table.concat(lines, "\n")
end

function MovementDebugHud:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self.gui:Destroy()
end

return MovementDebugHud
