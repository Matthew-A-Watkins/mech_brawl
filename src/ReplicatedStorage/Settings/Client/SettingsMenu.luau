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
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Keybinds = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds"))
local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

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
local CLOSE_ACTION = "Settings_Close"
local SLOT_WIDTH = 104
local PAD_SLOT = 99 -- (the controller column's slot number)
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
	self.gear.Selectable = false -- (controllers open it with their Settings button)
	self.gear.Activated:Connect(function()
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
		Size = UDim2.fromOffset(740, 560),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, window)
	corner(panel, 10)
	self.panel = panel
	Controls.FitToScreen(panel) -- (phones)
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
	self.help = make("TextLabel", {
		Text = "Pick a slot, then press the new key or button.  Backspace clears it.  Pick it again to cancel.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = MUTED,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 44),
		Size = UDim2.new(1, -48, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	self.headers = {}
	for i, title in { "KEYBOARD / MOUSE", "CONTROLLER" } do
		self.headers[i] = make("TextLabel", {
			Text = title,
			Font = Enum.Font.GothamBlack,
			TextSize = 11,
			TextColor3 = MUTED,
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = if i == 1 then UDim2.new(1, -36 - SLOT_WIDTH - 12, 0, 66) else UDim2.new(1, -36, 0, 66),
			Size = UDim2.fromOffset(if i == 1 then SLOT_WIDTH * 2 + 8 else SLOT_WIDTH, 14),
		}, panel)
	end
	local list = make("ScrollingFrame", {
		Position = UDim2.fromOffset(16, 84),
		Size = UDim2.new(1, -32, 1, -148),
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
			Size = UDim2.new(0.36, 0, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, row)
		local warning = make("TextLabel", {
			Text = "",
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = BAD,
			BackgroundTransparency = 1,
			Position = UDim2.new(0.36, 4, 0, 0),
			Size = UDim2.new(0.64, -(SLOT_WIDTH * 3 + 40), 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextWrapped = true,
		}, row)
		-- Keyboard slots (one or two), then the controller slot in its own column.
		local slots = {}
		local count = if action.single then 1 else Keybinds.MAX_KEYS
		for slot = 1, count do
			local b = button({
				Name = "Slot" .. slot,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -8 - SLOT_WIDTH - 20 - (Keybinds.MAX_KEYS - slot) * (SLOT_WIDTH + 8), 0.5, 0),
				Size = UDim2.fromOffset(SLOT_WIDTH, ROW_HEIGHT - 10),
			}, row)
			b.Activated:Connect(function()
				self:_beginCapture(action, slot, b)
			end)
			slots[slot] = b
		end
		local pad = button({
			Name = "Pad",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -8, 0.5, 0),
			Size = UDim2.fromOffset(SLOT_WIDTH, ROW_HEIGHT - 10),
			AutoButtonColor = action.padFixed == nil,
			Selectable = action.padFixed == nil,
		}, row)
		if not action.padFixed then
			pad.Activated:Connect(function()
				self:_beginCapture(action, PAD_SLOT, pad)
			end)
		end
		self.rows[action.id] = { slots = slots, pad = pad, warning = warning, action = action }
	end

	local reset = button({
		Text = "RESET TO DEFAULTS",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -16),
		Size = UDim2.fromOffset(190, 36),
	}, panel)
	reset.Activated:Connect(function()
		self:_endCapture()
		Keybinds.ResetAll()
	end)
	self.closeButton = button({
		Text = "CLOSE",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -16),
		Size = UDim2.fromOffset(140, 36),
	}, panel)
	self.closeButton.Activated:Connect(function()
		self:SetOpen(false)
	end)

	gui.Parent = player:WaitForChild("PlayerGui")

	table.insert(self._connections, Keybinds.Changed:Connect(function()
		self:_refresh()
	end))
	self:_bindOpenKey()
	self:_refresh()
	return self
end

-- The open key / controller button go through Controls (passes the input on), so typing
-- in chat doesn't toggle it. Touch players use the gear button.
function SettingsMenu:_bindOpenKey()
	Controls.Bind(OPEN_ACTION, { "Settings" }, Enum.ContextActionPriority.Low.Value, function(_, state)
		if state == Enum.UserInputState.Begin and not self.capture then
			self:SetOpen(not self.open)
		end
		return Enum.ContextActionResult.Pass
	end)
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
		-- Controller: D-pad / stick moves between slots, A picks one, B closes.
		Controls.SelectFirst(self.panel)
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_, state)
			if state == Enum.UserInputState.Begin and not self.capture then
				self:SetOpen(false)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 2000, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
		Controls.ClearSelection(self.gui)
		if self.mouseIconWas ~= nil then
			UserInputService.MouseIconEnabled = self.mouseIconWas
			self.mouseIconWas = nil
		end
	end
end

function SettingsMenu:_refresh()
	-- Consoles have no keyboard: only show the controller column.
	local showKeys = UserInputService.KeyboardEnabled or not UserInputService.GamepadEnabled
	self.headers[1].Visible = showKeys
	self.help.Text = if showKeys
		then "Pick a slot, then press the new key or button.  Backspace clears it.  Pick it again to cancel."
		else "Pick an action, then press the new button.  Wait a few seconds to cancel."
	for id, row in self.rows do
		local keys = Keybinds.Get(id)
		for slot, b in row.slots do
			b.Visible = showKeys
			local capturing = self.capture and self.capture.id == id and self.capture.slot == slot
			b.Text = if capturing then "press a key…" else Keybinds.KeyName(keys[slot])
			b.TextColor3 = if capturing then PANEL else TEXT
			b.BackgroundColor3 = if capturing then WAITING else BUTTON
		end
		local action = row.action
		local padCapturing = self.capture and self.capture.id == id and self.capture.slot == PAD_SLOT
		row.pad.Text = if padCapturing then "press a button…" elseif action.padFixed then action.padFixed else Keybinds.KeyName(Keybinds.GetPad(id)[1])
		row.pad.TextColor3 = if padCapturing then PANEL elseif action.padFixed then MUTED else TEXT
		row.pad.BackgroundColor3 = if padCapturing then WAITING else BUTTON
		local conflicts = Keybinds.Conflicts(id)
		row.warning.Text = if #conflicts > 0 then "also: " .. table.concat(conflicts, ", ") else ""
		for _, b in row.slots do
			if not (self.capture and self.capture.button == b) and #conflicts > 0 then
				b.TextColor3 = BAD
			end
		end
	end
	local settingsKey = if Controls.Device == "Gamepad"
		then Keybinds.KeyName(Enum.KeyCode.ButtonB)
		else Keybinds.Label("Settings")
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
	local padSlot = slot == PAD_SLOT
	local inputs = { Enum.UserInputType.Keyboard }
	if padSlot then
		table.insert(inputs, Controls.ActivePad())
		-- Take the selection off the slot meanwhile, or A and the D-pad would press and
		-- move it instead of being captured. _endCapture puts it back.
		Controls.SetCapturing(true)
		if GuiService.SelectedObject then
			self.reselect = b
			GuiService.SelectedObject = nil
		end
	elseif action.mouse then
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
			if padSlot then
				if input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Delete then
					self:_endCapture()
					Keybinds.Set(action.id, slot, nil, "Pad")
				elseif Keybinds.IsPadKey(input.KeyCode) then
					self:_endCapture()
					Keybinds.Set(action.id, slot, input.KeyCode, "Pad")
				end
				return Enum.ContextActionResult.Sink -- (sticks and keys: keep waiting)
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
		local reselect = self.reselect
		self.reselect = nil
		if self.open then
			-- (Once the captured button is up again, so it doesn't also press the slot.)
			task.delay(0.2, function()
				if self.capture then
					return
				end
				Controls.SetCapturing(false)
				if reselect and self.open and not GuiService.SelectedObject then
					GuiService.SelectedObject = reselect
				end
			end)
		else
			Controls.SetCapturing(false)
		end
	end
end

function SettingsMenu:Destroy()
	self:SetOpen(false)
	Controls.Unbind(OPEN_ACTION)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self.gui:Destroy()
end

return SettingsMenu
