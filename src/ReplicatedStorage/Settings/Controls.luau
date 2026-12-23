--[[
	Controls
	Type:     ModuleScript
	Location: ReplicatedStorage > Settings > Controls

	One input layer for keyboard + mouse, controllers and touch screens. Game code asks
	for ACTIONS (Keybinds ids: "Jump", "Fire", "Special", ...), never for keys, so every
	device drives the same code:

	  Controls.Bind(name, ids, priority, handler)  ContextActionService-style binding:
	      handler(id, state: UserInputState, input: InputObject?) -> ContextActionResult?
	      Bound to every key and controller button of those actions, re-bound when they
	      change in the settings menu, and also called by touch buttons (input = nil).
	  Controls.Unbind(name)
	  Controls.Listen(id, fn(began: boolean))      for actions read through InputBegan
	      (Fire / Aim: clicking a GUI button never fires). Touch buttons call it too.
	  Controls.IsHeld(id)                          key, controller button or touch button
	  Controls.Move() -> Vector2                   analog move (x right, y forward), from
	                                               the left stick or the touch joystick
	  Controls.PadLook() -> Vector2                right stick, deadzoned (-1..1)
	  Controls.ConsumeLook() -> Vector2            touch-drag pixels since the last call
	                                               (drags that don't start on a button)
	  Controls.Press(id, began)                    what touch buttons call
	  Controls.SetTouchMove(v: Vector2)            what the touch joystick calls
	  Controls.Device / Controls.DeviceChanged     "Keyboard" | "Gamepad" | "Touch"
	  Controls.Label(id)                           the key to show in a HUD hint for the
	                                               current device ("" on touch)
	  Controls.SelectFirst(container)              controller: put the UI selection on the
	                                               first button inside (menus)
	  Controls.FitToScreen(frame)                  shrink a fixed-size window to fit phones
	  Controls.Dock(frame)                         bottom-right HUD panel: moved up above
	                                               the touch buttons while touch is active

	Sprint on a controller toggles (click the left stick; it turns off when you stop).
	On touch you sprint by pushing the joystick all the way.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Keybinds = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds"))

local Controls = {}

local STICK_DEADZONE = 0.18
local TOUCH_SPRINT_AT = 0.92 -- touch joystick pushed this far = sprint
local PAD = Enum.UserInputType.Gamepad1
local SINK = Enum.ContextActionResult.Sink
local PASS = Enum.ContextActionResult.Pass

--------------------------------------------------------------------------------
-- Device
--------------------------------------------------------------------------------
local deviceChanged = Instance.new("BindableEvent")
Controls.DeviceChanged = deviceChanged.Event

local function deviceFor(inputType: Enum.UserInputType): string?
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.find(inputType.Name, "^Gamepad") then
		return "Gamepad"
	elseif
		inputType == Enum.UserInputType.Keyboard
		or inputType == Enum.UserInputType.MouseButton1
		or inputType == Enum.UserInputType.MouseButton2
		or inputType == Enum.UserInputType.MouseMovement
		or inputType == Enum.UserInputType.MouseWheel
	then
		return "Keyboard"
	end
	return nil
end

Controls.Device = deviceFor(UserInputService:GetLastInputType())
	or (if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "Touch" else "Keyboard")

UserInputService.LastInputTypeChanged:Connect(function(inputType)
	local device = deviceFor(inputType)
	if device and device ~= Controls.Device then
		Controls.Device = device
		deviceChanged:Fire(device)
	end
end)

function Controls.Label(id: string): string
	if Controls.Device == "Touch" then
		return ""
	elseif Controls.Device == "Gamepad" then
		return Keybinds.PadLabel(id)
	end
	return Keybinds.Label(id)
end

-- "[E] " style prefix for HUD hints; nothing on touch (the button is on screen).
function Controls.Hint(id: string): string
	local label = Controls.Label(id)
	return if label == "" then "" else "[" .. label .. "] "
end

--------------------------------------------------------------------------------
-- Analog: sticks and the touch joystick
--------------------------------------------------------------------------------
local padMove, padLook = Vector2.zero, Vector2.zero
local touchMove = Vector2.zero
local touchLook = Vector2.zero
local touchLookFrame = 0
local padSprint = false
local padStillSince = 0

local function deadzone(v: Vector2): Vector2
	local m = v.Magnitude
	if m < STICK_DEADZONE then
		return Vector2.zero
	end
	return v.Unit * math.min((m - STICK_DEADZONE) / (1 - STICK_DEADZONE), 1)
end

UserInputService.InputChanged:Connect(function(input)
	if input.UserInputType == PAD then
		if input.KeyCode == Enum.KeyCode.Thumbstick1 then
			padMove = deadzone(Vector2.new(input.Position.X, input.Position.Y))
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padLook = deadzone(Vector2.new(input.Position.X, input.Position.Y))
		end
	end
end)

UserInputService.GamepadDisconnected:Connect(function()
	padMove, padLook, padSprint = Vector2.zero, Vector2.zero, false
end)

function Controls.Move(): Vector2
	if padMove.Magnitude > 0 then
		return padMove
	end
	return touchMove
end

function Controls.PadLook(): Vector2
	return padLook
end

function Controls.SetTouchMove(v: Vector2)
	touchMove = if v.Magnitude > 1 then v.Unit else v
end

-- Touch drags (not on a button / the joystick) feed the mech camera like a mouse.
local lookTouches: { [InputObject]: boolean } = {}
local claimed: { [InputObject]: boolean } = {} -- touches owned by the joystick / buttons
function Controls.ClaimTouch(input: InputObject, owned: boolean)
	claimed[input] = if owned then true else nil
end

UserInputService.TouchStarted:Connect(function(input, processed)
	if not processed then
		lookTouches[input] = true
	end
end)
UserInputService.TouchMoved:Connect(function(input)
	if lookTouches[input] and not claimed[input] then
		touchLook += Vector2.new(input.Delta.X, input.Delta.Y)
	end
end)
UserInputService.TouchEnded:Connect(function(input)
	lookTouches[input] = nil
	claimed[input] = nil
end)

function Controls.ConsumeLook(): Vector2
	local v = touchLook
	touchLook = Vector2.zero
	touchLookFrame = os.clock()
	return v
end

-- Drop drag that nobody read (on foot the default camera handles touch itself).
RunService.Heartbeat:Connect(function()
	if os.clock() - touchLookFrame > 0.25 then
		touchLook = Vector2.zero
	end
	-- Controller sprint switches itself off once you stop moving.
	if padSprint then
		if padMove.Magnitude < 0.25 then
			if padStillSince == 0 then
				padStillSince = os.clock()
			elseif os.clock() - padStillSince > 0.25 then
				padSprint = false
			end
		else
			padStillSince = 0
		end
	end
end)

--------------------------------------------------------------------------------
-- Held state
--------------------------------------------------------------------------------
local virtualHeld: { [string]: number } = {}

local function keyDown(key: EnumItem): boolean
	if key == Enum.KeyCode.Unknown or key == Enum.UserInputType.None then
		return false
	end
	if key.EnumType == Enum.UserInputType then
		return UserInputService:IsMouseButtonPressed(key :: any)
	end
	if Keybinds.IsPadKey(key) then
		return UserInputService:IsGamepadButtonDown(PAD, key :: any)
	end
	return UserInputService:IsKeyDown(key :: any)
end

function Controls.IsHeld(id: string): boolean
	if (virtualHeld[id] or 0) > 0 then
		return true
	end
	if UserInputService:GetFocusedTextBox() then
		return false
	end
	if id == "Sprint" then
		if padSprint or (touchMove.Magnitude >= TOUCH_SPRINT_AT and padMove.Magnitude == 0) then
			return true
		end
		-- (the controller button toggles, so it isn't "held")
		for _, key in Keybinds.Get(id) do
			if keyDown(key) then
				return true
			end
		end
		return false
	end
	for _, key in Keybinds.Get(id) do
		if keyDown(key) then
			return true
		end
	end
	for _, key in Keybinds.Pad[id] or {} do
		if keyDown(key) then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Bindings
--------------------------------------------------------------------------------
type Binding = {
	name: string,
	ids: { string },
	priority: number,
	handler: (string, Enum.UserInputState, InputObject?) -> Enum.ContextActionResult?,
}
local bindings: { [string]: Binding } = {}

local function bindNow(b: Binding)
	ContextActionService:UnbindAction(b.name)
	local inputs, owner = {}, {}
	for _, id in b.ids do
		for _, key in Keybinds.Inputs(id) do
			if not owner[key] then
				owner[key] = {}
				table.insert(inputs, key)
			end
			table.insert(owner[key], id)
		end
	end
	if #inputs == 0 then
		return
	end
	ContextActionService:BindActionAtPriority(b.name, function(_, state, input)
		local ids = owner[input.KeyCode] or owner[input.UserInputType]
		if not ids then
			return PASS
		end
		local result = PASS
		for _, id in ids do
			if id == "Sprint" and Keybinds.IsPadKey(input.KeyCode) then
				-- Controller sprint is a toggle.
				if state == Enum.UserInputState.Begin then
					padSprint = not padSprint
					padStillSince = 0
				end
				result = SINK
			else
				local r = b.handler(id, state, input)
				if r ~= PASS then
					result = SINK
				end
			end
		end
		return result
	end, false, b.priority, table.unpack(inputs))
end

function Controls.Bind(name: string, ids: { string }, priority: number, handler)
	local b = { name = name, ids = ids, priority = priority, handler = handler }
	bindings[name] = b
	bindNow(b)
end

function Controls.Unbind(name: string)
	bindings[name] = nil
	ContextActionService:UnbindAction(name)
end

Keybinds.Changed:Connect(function()
	for _, b in bindings do
		bindNow(b)
	end
end)

-- InputBegan/Ended listeners (respecting GUI clicks) for an action.
local listeners: { [string]: { (boolean) -> () } } = {}

function Controls.Listen(id: string, fn: (boolean) -> ())
	listeners[id] = listeners[id] or {}
	table.insert(listeners[id], fn)
	return {
		Disconnect = function()
			local list = listeners[id]
			local i = list and table.find(list, fn)
			if i then
				table.remove(list, i)
			end
		end,
	}
end

local function notify(id: string, began: boolean)
	for _, fn in table.clone(listeners[id] or {}) do
		task.spawn(fn, began)
	end
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	for id in listeners do
		if Keybinds.MatchesAction(input, id) then
			notify(id, true)
		end
	end
end)
UserInputService.InputEnded:Connect(function(input)
	for id in listeners do
		if Keybinds.MatchesAction(input, id) then
			notify(id, false)
		end
	end
end)

-- A touch button: hold state, then the bindings (highest priority first, stopping at
-- the first one that sinks it), then the listeners.
function Controls.Press(id: string, began: boolean)
	virtualHeld[id] = math.max(0, (virtualHeld[id] or 0) + (if began then 1 else -1))
	local state = if began then Enum.UserInputState.Begin else Enum.UserInputState.End
	local ordered = {}
	for _, b in bindings do
		if table.find(b.ids, id) then
			table.insert(ordered, b)
		end
	end
	table.sort(ordered, function(a, b)
		return a.priority > b.priority
	end)
	for _, b in ordered do
		if b.handler(id, state, nil) ~= PASS then
			break
		end
	end
	notify(id, began)
end

--------------------------------------------------------------------------------
-- Docking: bottom-right HUD panels move up out of the way of the touch buttons
--------------------------------------------------------------------------------
local docked: { [GuiObject]: UDim2 } = {}
local dockInset = 0

local function applyDock(frame: GuiObject, base: UDim2)
	frame.Position = base + UDim2.fromOffset(0, -dockInset)
end

function Controls.Dock(frame: GuiObject)
	docked[frame] = frame.Position
	applyDock(frame, frame.Position)
	frame.Destroying:Connect(function()
		docked[frame] = nil
	end)
end

function Controls.SetDockInset(pixels: number)
	if pixels == dockInset then
		return
	end
	dockInset = pixels
	for frame, base in docked do
		applyDock(frame, base)
	end
end

--------------------------------------------------------------------------------
-- Small screens: shrink a fixed-size window to fit (phones)
--------------------------------------------------------------------------------
function Controls.FitToScreen(frame: GuiObject, margin: number?)
	local scale = frame:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = frame
	local pad = margin or 24
	local function fit()
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local viewport = camera.ViewportSize
		local size = frame.Size
		local w = size.X.Offset + size.X.Scale * viewport.X
		local h = size.Y.Offset + size.Y.Scale * viewport.Y
		if w <= 0 or h <= 0 then
			return
		end
		scale.Scale = math.min(1, (viewport.X - pad * 2) / w, (viewport.Y - pad * 2) / h)
	end
	fit()
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	end
	return scale
end

--------------------------------------------------------------------------------
-- Menus on a controller
--------------------------------------------------------------------------------
function Controls.SelectFirst(container: Instance?)
	if Controls.Device ~= "Gamepad" or not container then
		return
	end
	local best, bestY = nil, math.huge
	for _, d in container:GetDescendants() do
		if d:IsA("GuiButton") and d.Visible and d.Selectable and d.AbsoluteSize.X > 0 then
			local y = d.AbsolutePosition.Y * 10000 + d.AbsolutePosition.X
			if y < bestY then
				best, bestY = d, y
			end
		end
	end
	if best then
		GuiService.SelectedObject = best
	end
end

function Controls.ClearSelection(container: Instance?)
	local selected = GuiService.SelectedObject
	if selected and (container == nil or selected:IsDescendantOf(container)) then
		GuiService.SelectedObject = nil
	end
end

return Controls
