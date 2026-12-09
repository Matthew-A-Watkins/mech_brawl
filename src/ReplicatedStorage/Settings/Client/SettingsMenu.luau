--[[
	SettingsMenu
	Type:     ModuleScript
	Location: ReplicatedStorage > Settings > Client > SettingsMenu

	The settings window: rebind every control (Keybinds). Open it with the Settings
	key (P by default) or the gear button at the top right.

	Rebinding: click a key slot, then press the new key (Fire / Aim also take a mouse
	button). Backspace clears the slot; clicking the slot again (or waiting a few
	seconds) cancels. Keys used by two actions that are live at the same time are shown
	in red. Binds save automatically (SettingsServer) and follow you between servers.

	deps = { mechCamera = MechCamera? } (to free the mouse while piloting)
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Keybinds = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds"))

local PANEL = Color3.fromRGB(22, 24, 30)
local CARD = Color3.fromRGB(36, 39, 48)
local BUTTON = Color3.fromRGB(52, 56, 68)
local ACCENT = Color3.fromRGB(110, 255, 220)
local WAITING = Color3.fromRGB(255, 210, 70)
local BAD = Color3.fromRGB(255, 90, 90)
local TEXT = Color3.fromRGB(235, 235, 240)
local MUTED = Color3.fromRGB(150, 155, 165)

local CAPTURE_ACTION = "Settings_Capture"
local OPEN_ACTION = "Settings_Open"
local CAPTURE_TIMEOUT = 6
local ROW_HEIGHT = 38
local HEADER_HEIGHT = 30

local SettingsMenu = {}
SettingsMenu.__index = SettingsMenu

local function make(className: string, props, parent: Instance?)
	local instance = Instance.new(className)
	local writable: any = instance
	for key, value in props do
		writable[key] = value
	end
	instance.Parent = parent
	return instance
end

local function corner(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function button(props, parent: Instance): TextButton
	local b = make("TextButton", {
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = TEXT,
		BackgroundColor3 = BUTTON,
		AutoButtonColor = true,
		BorderSizePixel = 0,
	}, parent) :: TextButton
	for key, value in props do
		(b :: any)[key] = value
	end
	corner(b, 6)
	return b
end

function SettingsMenu.new(deps)
	local self = setmetatable({}, SettingsMenu)
	deps = deps or {}
	self.mechCamera = deps.mechCamera
	self.open = false
	self.capture = nil -- { id, slot, button, token }
	self.rows = {} -- [actionId] = { slots = { TextButton }, warning = TextLabel }
	self._connections = {}

	Keybinds.Load()

	local player = Players.LocalPlayer
	local gui = make("ScreenGui", {
		Name = "SettingsMenu",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = 90,
	})
	self.gui = gui

	-- Gear button (top right, under Roblox's top bar).
	self.gear = button({
		Name = "Gear",
		Text = "⚙",
		TextSize = 20,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 8),
		Size = UDim2.fromOffset(36, 36),
		BackgroundTransparency = 0.25,
	}, gui)
	self.gear.MouseButton1Click:Connect(function()
		self:SetOpen(not self.open)
	end)

	local window = make("Frame", {
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	self.window = window
	-- Frees the mouse in first person while open.
	self.modal = make("TextButton", { Name = "Modal", Modal = false, BackgroundTransparency = 1, Text = "", Size = UDim2.fromScale(0, 0) }, window)
	make("Frame", { BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.5, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0 }, window)

	local panel = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(620, 560),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, window)
	corner(panel, 10)
	make("UISizeConstraint", { MaxSize = Vector2.new(620, 560) }, panel)
	make("TextLabel", {
		Text = "SETTINGS  ·  CONTROLS",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = ACCENT,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.new(1, -48, 0, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	make("TextLabel", {
		Text = "Click a key, then press the new one.  Backspace clears it.  Click again to cancel.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = MUTED,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 44),
		Size = UDim2.new(1, -48, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	local list = make("ScrollingFrame", {
		Position = UDim2.fromOffset(16, 72),
		Size = UDim2.new(1, -32, 1, -136),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = MUTED,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	}, panel)
	make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, list)

	local order = 0
	local group = nil
	for _, action in Keybinds.Actions do
		if action.group ~= group then
			group = action.group
			order += 1
			make("TextLabel", {
				Text = string.upper(group),
				Font = Enum.Font.GothamBlack,
				TextSize = 14,
				TextColor3 = WAITING,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, -12, 0, HEADER_HEIGHT),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Bottom,
				LayoutOrder = order,
			}, list)
		end
		order += 1
		local row = make("Frame", {
			Name = action.id,
			Size = UDim2.new(1, -12, 0, ROW_HEIGHT),
			BackgroundColor3 = CARD,
			BorderSizePixel = 0,
			LayoutOrder = order,
		}, list)
		corner(row, 6)
		make("TextLabel", {
			Text = action.label,
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = TEXT,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(0.42, 0, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, row)
		local warning = make("TextLabel", {
			Text = "",
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = BAD,
			BackgroundTransparency = 1,
			Position = UDim2.new(0.42, 4, 0, 0),
			Size = UDim2.new(0.58, -254, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextWrapped = true,
		}, row)
		local slots = {}
		local count = if action.single then 1 else Keybinds.MAX_KEYS
		for slot = 1, count do
			local b = button({
				Name = "Slot" .. slot,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -8 - (count - slot) * 118, 0.5, 0),
				Size = UDim2.fromOffset(110, ROW_HEIGHT - 10),
			}, row)
			b.MouseButton1Click:Connect(function()
				self:_beginCapture(action, slot, b)
			end)
			slots[slot] = b
		end
		self.rows[action.id] = { slots = slots, warning = warning, action = action }
	end

	local reset = button({
		Text = "RESET TO DEFAULTS",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -16),
		Size = UDim2.fromOffset(190, 36),
	}, panel)
	reset.MouseButton1Click:Connect(function()
		self:_endCapture()
		Keybinds.ResetAll()
	end)
	self.closeButton = button({
		Text = "CLOSE",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -16),
		Size = UDim2.fromOffset(140, 36),
	}, panel)
	self.closeButton.MouseButton1Click:Connect(function()
		self:SetOpen(false)
	end)

	gui.Parent = player:WaitForChild("PlayerGui")

	table.insert(self._connections, Keybinds.Changed:Connect(function()
		self:_refresh()
		self:_bindOpenKey()
	end))
	self:_bindOpenKey()
	self:_refresh()
	return self
end

-- The open key goes through ContextActionService (low priority, passes through), so
-- typing in chat doesn't toggle it.
function SettingsMenu:_bindOpenKey()
	ContextActionService:UnbindAction(OPEN_ACTION)
	local keys = Keybinds.Bindable(Keybinds.Own.Settings)
	if #keys == 0 then
		return
	end
	ContextActionService:BindAction(OPEN_ACTION, function(_, state)
		if state == Enum.UserInputState.Begin and not self.capture then
			self:SetOpen(not self.open)
		end
		return Enum.ContextActionResult.Pass
	end, false, table.unpack(keys))
end

function SettingsMenu:IsOpen(): boolean
	return self.open
end

function SettingsMenu:SetOpen(open: boolean)
	if self.open == open then
		return
	end
	self.open = open
	self:_endCapture()
	self.window.Visible = open
	self.modal.Modal = open
	if self.mechCamera then
		self.mechCamera:SetMouseFree(open)
	end
	if open then
		self.mouseIconWas = UserInputService.MouseIconEnabled
		UserInputService.MouseIconEnabled = true
		self:_refresh()
	elseif self.mouseIconWas ~= nil then
		UserInputService.MouseIconEnabled = self.mouseIconWas
		self.mouseIconWas = nil
	end
end

function SettingsMenu:_refresh()
	for id, row in self.rows do
		local keys = Keybinds.Get(id)
		for slot, b in row.slots do
			local capturing = self.capture and self.capture.id == id and self.capture.slot == slot
			b.Text = if capturing then "press a key…" else Keybinds.KeyName(keys[slot])
			b.TextColor3 = if capturing then PANEL else TEXT
			b.BackgroundColor3 = if capturing then WAITING else BUTTON
		end
		local conflicts = Keybinds.Conflicts(id)
		row.warning.Text = if #conflicts > 0 then "also: " .. table.concat(conflicts, ", ") else ""
		for _, b in row.slots do
			if not (self.capture and self.capture.button == b) and #conflicts > 0 then
				b.TextColor3 = BAD
			end
		end
	end
	local settingsKey = Keybinds.Label("Settings")
	self.closeButton.Text = if settingsKey ~= "—" then string.format("CLOSE  (%s)", settingsKey) else "CLOSE"
end

--------------------------------------------------------------------------------
-- Capturing a new key
--------------------------------------------------------------------------------
function SettingsMenu:_beginCapture(action, slot: number, b: TextButton)
	local current = self.capture
	self:_endCapture()
	if current and current.button == b then
		return -- clicked the same slot again: cancel
	end
	local token = {}
	self.capture = { id = action.id, slot = slot, button = b, token = token }
	self:_refresh()

	-- Highest priority and sink everything: the key you press only rebinds, it doesn't
	-- also jump / fire / open the menu.
	local inputs = { Enum.UserInputType.Keyboard }
	if action.mouse then
		table.insert(inputs, Enum.UserInputType.MouseButton1)
		table.insert(inputs, Enum.UserInputType.MouseButton2)
		table.insert(inputs, Enum.UserInputType.MouseButton3)
	end
	-- (Wait for the click that started this to finish before mouse buttons count.)
	task.defer(function()
		if not self.capture or self.capture.token ~= token then
			return
		end
		ContextActionService:BindActionAtPriority(CAPTURE_ACTION, function(_, state, input: InputObject)
			if state ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Sink
			end
			local capture = self.capture
			if not capture or capture.token ~= token then
				return Enum.ContextActionResult.Pass
			end
			if input.UserInputType == Enum.UserInputType.Keyboard then
				if input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Delete then
					self:_endCapture()
					Keybinds.Set(action.id, slot, nil)
				elseif input.KeyCode == Enum.KeyCode.Escape then
					self:_endCapture()
					self:_refresh()
				else
					self:_endCapture()
					Keybinds.Set(action.id, slot, input.KeyCode)
				end
			else
				self:_endCapture()
				Keybinds.Set(action.id, slot, input.UserInputType)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 10000, table.unpack(inputs))
	end)
	task.delay(CAPTURE_TIMEOUT, function()
		if self.capture and self.capture.token == token then
			self:_endCapture()
			self:_refresh()
		end
	end)
end

function SettingsMenu:_endCapture()
	if self.capture then
		self.capture = nil
		ContextActionService:UnbindAction(CAPTURE_ACTION)
	end
end

function SettingsMenu:Destroy()
	self:SetOpen(false)
	ContextActionService:UnbindAction(OPEN_ACTION)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self.gui:Destroy()
end

return SettingsMenu
