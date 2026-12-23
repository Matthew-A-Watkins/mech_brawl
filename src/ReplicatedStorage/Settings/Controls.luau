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
	  Controls.InMenu()                            controller: a menu has the selection, so its
	                                               buttons and sticks don't drive the game
	  Controls.FitToScreen(frame)                  shrink a fixed-size window to fit phones,
	                                               enlarge it on a TV
	  Controls.Hud(gui or frame)                   HUD panels: bigger and inside the TV-safe
	                                               area on a TV (unchanged on other screens)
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
local SINK = Enum.ContextActionResult.Sink
local PASS = Enum.ContextActionResult.Pass

--------------------------------------------------------------------------------
-- Device
--------------------------------------------------------------------------------
local deviceChanged = Instance.new("BindableEvent")
Controls.DeviceChanged = deviceChanged.Event

-- The controller in use (nearly always Gamepad1, but a console can hand out another).
local activePad = Enum.UserInputType.Gamepad1

local function isPad(inputType: Enum.UserInputType): boolean
	return inputType.Value >= Enum.UserInputType.Gamepad1.Value and inputType.Value <= Enum.UserInputType.Gamepad8.Value
end

function Controls.ActivePad(): Enum.UserInputType
	return activePad
end

-- Back / View opens our settings menu; without this it would also make Roblox select a
-- random button on screen. Menus pick their own first button (SelectFirst).
GuiService.AutoSelectGuiEnabled = false

local function deviceFor(inputType: Enum.UserInputType): string?
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif isPad(inputType) then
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

-- Before any input: guess from the hardware (a console has a controller and no keyboard).
local function guessDevice(): string
	if UserInputService.KeyboardEnabled then
		return "Keyboard"
	elseif UserInputService.TouchEnabled then
		return "Touch"
	elseif UserInputService.GamepadEnabled or GuiService.ViewportDisplaySize == Enum.DisplaySize.Large then
		return "Gamepad"
	end
	return "Keyboard"
end
Controls.Device = deviceFor(UserInputService:GetLastInputType()) or guessDevice()

UserInputService.LastInputTypeChanged:Connect(function(inputType)
	if isPad(inputType) then
		activePad = inputType
	end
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
-- Menus on a controller: who has the buttons, the game or a menu?
--------------------------------------------------------------------------------
local menuContainer: Instance? = nil -- the menu SelectFirst was last called for
local capturing = false

-- Really on screen: it and everything around it is visible.
local function shown(object: Instance): boolean
	local node: Instance? = object
	while node do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("LayerCollector") then
			return node.Enabled
		end
		node = node.Parent
	end
	return false -- (not in a ScreenGui any more)
end

-- While the settings menu waits for a new button, nothing else may react to it.
function Controls.SetCapturing(on: boolean)
	capturing = on
end

function Controls.InMenu(): boolean
	if capturing then
		return true
	end
	if Controls.Device ~= "Gamepad" then
		return false
	end
	local selected = GuiService.SelectedObject
	if not selected then
		return false
	end
	if shown(selected) then
		return true
	end
	GuiService.SelectedObject = nil -- its menu went away: give the controls back
	menuContainer = nil
	return false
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
	if isPad(input.UserInputType) then
		if input.KeyCode == Enum.KeyCode.Thumbstick1 then
			padMove = deadzone(Vector2.new(input.Position.X, input.Position.Y))
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padLook = deadzone(Vector2.new(input.Position.X, input.Position.Y))
		end
	end
end)

UserInputService.GamepadDisconnected:Connect(function(pad)
	if pad ~= activePad then
		return
	end
	padMove, padLook, padSprint = Vector2.zero, Vector2.zero, false
end)

function Controls.Move(): Vector2
	if padMove.Magnitude > 0 then
		if Controls.InMenu() then
			return Vector2.zero -- the stick is moving the menu selection
		end
		return padMove
	end
	return touchMove
end

function Controls.PadLook(): Vector2
	return if Controls.InMenu() then Vector2.zero else padLook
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
		return not Controls.InMenu() and UserInputService:IsGamepadButtonDown(activePad, key :: any)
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
		-- In a menu the controller belongs to the menu: A presses a button there, it
		-- doesn't also jump. Releases still go through, so nothing stays held.
		local menu = Keybinds.IsPadKey(input.KeyCode) and Controls.InMenu()
		for _, id in ids do
			if menu and id ~= "Settings" then
				if state ~= Enum.UserInputState.Begin then
					b.handler(id, state, input)
				end
			elseif id == "Sprint" and Keybinds.IsPadKey(input.KeyCode) then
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
	if processed or (isPad(input.UserInputType) and Controls.InMenu()) then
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
-- HUD layout. The HUD is laid out in pixels for a monitor. Two things move it:
--   * TVs (consoles): everything is enlarged to read from the sofa and moved in from
--     the screen edges, which some TVs cut off (Controls.Hud)
--   * touch: bottom-right panels move up above the touch buttons (Controls.Dock)
--------------------------------------------------------------------------------
local TV_REFERENCE_HEIGHT = 720 -- On a TV the UI is this many units tall: 1.5x at 1080p.
local TV_SAFE = 0.05 -- Keep this fraction of a TV screen's edges clear.
local HUD_MARGIN_X, HUD_MARGIN_TOP, HUD_MARGIN_BOTTOM = 28, 14, 28 -- Margins the HUD already has.

type Placed = { base: UDim2, tv: boolean, dock: boolean, scale: UIScale? }
local placed: { [GuiObject]: Placed } = {}
local fitters: { () -> () } = {} -- (FitToScreen windows)
local dockInset = 0

local function viewportSize(): Vector2
	local camera = workspace.CurrentCamera
	return if camera then camera.ViewportSize else Vector2.new(1280, 720)
end

function Controls.IsTV(): boolean
	return GuiService.ViewportDisplaySize == Enum.DisplaySize.Large
end

-- How much bigger the UI is drawn (1 on everything but a TV).
function Controls.UiScale(): number
	return if Controls.IsTV() then math.clamp(viewportSize().Y / TV_REFERENCE_HEIGHT, 1, 3) else 1
end

-- A HUD position, adjusted for a TV: offsets grow with the UI, and anything placed from
-- a screen edge also moves in to the safe area. All panels on an edge move by the same
-- amount, so stacked ones stay stacked.
function Controls.SafePosition(base: UDim2): UDim2
	if not Controls.IsTV() then
		return base
	end
	local s = Controls.UiScale()
	local safe = viewportSize() * TV_SAFE
	local x, y = base.X.Offset * s, base.Y.Offset * s
	if base.X.Scale == 0 then
		x += math.max(0, safe.X - HUD_MARGIN_X * s)
	elseif base.X.Scale == 1 then
		x -= math.max(0, safe.X - HUD_MARGIN_X * s)
	end
	if base.Y.Scale == 0 then
		y += math.max(0, safe.Y - HUD_MARGIN_TOP * s)
	elseif base.Y.Scale == 1 then
		y -= math.max(0, safe.Y - HUD_MARGIN_BOTTOM * s)
	end
	return UDim2.new(base.X.Scale, x, base.Y.Scale, y)
end

local function place(frame: GuiObject, entry: Placed)
	local position = if entry.tv then Controls.SafePosition(entry.base) else entry.base
	frame.Position = if entry.dock then position + UDim2.fromOffset(0, -dockInset) else position
	if entry.scale then
		entry.scale.Scale = Controls.UiScale()
	end
end

local function entryFor(frame: GuiObject): Placed
	local entry = placed[frame]
	if not entry then
		entry = { base = frame.Position, tv = false, dock = false, scale = nil }
		placed[frame] = entry
		frame.Destroying:Connect(function()
			placed[frame] = nil
		end)
	end
	return entry
end

function Controls.Dock(frame: GuiObject)
	local entry = entryFor(frame)
	entry.dock = true
	place(frame, entry)
end

local function addHudFrame(frame: GuiObject)
	local entry = entryFor(frame)
	entry.tv = true
	-- (A window with FitToScreen already has a scale that knows about TVs.)
	if not entry.scale and not frame:FindFirstChildOfClass("UIScale") then
		local scale = Instance.new("UIScale")
		scale.Parent = frame
		entry.scale = scale
	end
	place(frame, entry)
end

-- One panel, or every panel directly inside a ScreenGui (call it once they're all made;
-- full-screen layers and zero-size helper buttons are left alone).
function Controls.Hud(root: Instance)
	if root:IsA("GuiObject") then
		addHudFrame(root)
		return
	end
	for _, child in root:GetChildren() do
		if child:IsA("GuiObject") then
			local size = child.Size
			local fullScreen = size.X.Scale >= 1 and size.Y.Scale >= 1
			if not fullScreen and size ~= UDim2.new() then
				addHudFrame(child)
			end
		end
	end
end

local function relayout()
	for frame, entry in placed do
		place(frame, entry)
	end
	for _, fit in fitters do
		fit()
	end
end

GuiService:GetPropertyChangedSignal("ViewportDisplaySize"):Connect(relayout)
local viewportConnection: RBXScriptConnection? = nil
local function watchCamera()
	if viewportConnection then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
	local camera = workspace.CurrentCamera
	if camera then
		viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
	end
	relayout()
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
watchCamera()

function Controls.SetDockInset(pixels: number)
	if pixels == dockInset then
		return
	end
	dockInset = pixels
	for frame, entry in placed do
		if entry.dock then
			place(frame, entry)
		end
	end
end

--------------------------------------------------------------------------------
-- Windows: shrink a fixed-size window to fit a phone, enlarge it on a TV
--------------------------------------------------------------------------------
function Controls.FitToScreen(frame: GuiObject, margin: number?)
	local scale = frame:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = frame
	local pad = margin or 24
	local function fit()
		local viewport = viewportSize()
		local size = frame.Size
		local w = size.X.Offset + size.X.Scale * viewport.X
		local h = size.Y.Offset + size.Y.Scale * viewport.Y
		if w <= 0 or h <= 0 then
			return
		end
		local edge = if Controls.IsTV() then viewport * TV_SAFE else Vector2.zero
		local padX, padY = math.max(pad, edge.X), math.max(pad, edge.Y)
		local fits = math.min((viewport.X - padX * 2) / w, (viewport.Y - padY * 2) / h)
		scale.Scale = math.max(0.05, math.min(Controls.UiScale(), fits))
	end
	fit()
	table.insert(fitters, fit)
	return scale
end

--------------------------------------------------------------------------------
-- Menus on a controller
--------------------------------------------------------------------------------
function Controls.SelectFirst(container: Instance?)
	menuContainer = container
	if Controls.Device ~= "Gamepad" or not container then
		return
	end
	local best, bestY = nil, math.huge
	for _, d in container:GetDescendants() do
		-- (shown: a visible button in a hidden row doesn't count)
		if d:IsA("GuiButton") and d.Selectable and d.AbsoluteSize.X > 0 and shown(d) then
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
	menuContainer = nil
	local selected = GuiService.SelectedObject
	if selected and (container == nil or selected:IsDescendantOf(container)) then
		GuiService.SelectedObject = nil
	end
end

-- Picked up a controller with a menu already open: put the selection in it.
deviceChanged.Event:Connect(function(device)
	local container = menuContainer
	if device == "Gamepad" and container and not GuiService.SelectedObject then
		Controls.SelectFirst(container)
	end
end)

return Controls
