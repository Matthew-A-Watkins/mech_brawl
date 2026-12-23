--[[
	Keybinds
	Type:     ModuleScript
	Location: ReplicatedStorage > Settings > Keybinds

	Every rebindable control in one list. The defaults stay where they always were
	(MovementConfig.Keys, WeaponConfig.Keys, MechConfig.Mech.Punch.Keys, KitConfig.Keys);
	this module edits those same tables IN PLACE when you rebind, so code that reads
	them live just follows along. Code that binds keys once (ContextActionService)
	listens to Keybinds.Changed and binds again.

	Kinds of entry:
	  list    ref[field] is a list of keys (up to MAX_KEYS shown in the menu)
	  single  ref[field] is one key (Fire / Aim may also be a mouse button)
	A cleared key is Enum.KeyCode.Unknown (or UserInputType.None for mouse-capable
	binds), never nil, so positional lists (weapon slots) keep their shape.

	Saved per player (SettingsServer, a DataStore) so binds follow you between the
	lobby and match servers.

	API (client)
	  Keybinds.Actions                    { { id, label, group, ... } } in menu order
	  Keybinds.Get(id) -> { EnumItem }    current keys (unbound slots included)
	  Keybinds.Set(id, slot, key?)        key = nil clears that slot
	  Keybinds.ResetAll()
	  Keybinds.Label(id) -> string        e.g. "E", "L Shift", "RMB" (for HUD hints)
	  Keybinds.Matches(input, bind)       InputObject vs a KeyCode or UserInputType
	  Keybinds.Bindable(list)             the keys worth passing to ContextActionService
	  Keybinds.Conflicts(id) -> { label } other actions in the same context on a key
	  Keybinds.Changed                    RBXScriptSignal, fires after any change
	  Keybinds.Load()                     ask the server for the saved binds (once)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local MovementConfig = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("MovementConfig"))
local WeaponConfig = require(ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("WeaponConfig"))
local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local KitConfig = require(Mechs:WaitForChild("Kit"):WaitForChild("KitConfig"))
local LobbyConfig = require(ReplicatedStorage:WaitForChild("Lobby"):WaitForChild("LobbyConfig"))

local Keybinds = {}

Keybinds.MAX_KEYS = 2 -- Primary + secondary per action in the menu.

-- Controls that live nowhere else.
Keybinds.Own = {
	Settings = { Enum.KeyCode.P }, -- Opens this menu.
	NextWeapon = {}, -- (keyboard: the number keys; controller: D-pad)
	PrevWeapon = {},
}

local K = Enum.KeyCode

-- ctx: when the action is live. Two actions only conflict if they share a context
-- (R is reload on foot and the special in a mech, and that's fine).
local MOUSE_OK = true
-- pad: controller default (one button). padFixed: not rebindable on a controller.
local A = {
	{ id = "Forward", label = "Move forward", group = "Movement", ref = MovementConfig.Keys, field = "Forward", padFixed = "L Stick", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Backward", label = "Move back", group = "Movement", ref = MovementConfig.Keys, field = "Backward", padFixed = "L Stick", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Left", label = "Move left", group = "Movement", ref = MovementConfig.Keys, field = "Left", padFixed = "L Stick", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Right", label = "Move right", group = "Movement", ref = MovementConfig.Keys, field = "Right", padFixed = "L Stick", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Jump", label = "Jump / jets", group = "Movement", ref = MovementConfig.Keys, field = "Jump", pad = K.ButtonA, ctx = { "Foot", "Mech", "Lobby" } },
	-- Controller: click the stick to sprint (stays on until you stop moving).
	{ id = "Sprint", label = "Sprint", group = "Movement", ref = MovementConfig.Keys, field = "Sprint", pad = K.ButtonL3, ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Crouch", label = "Crouch / slide", group = "Movement", ref = MovementConfig.Keys, field = "Crouch", pad = K.ButtonB, ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Dash", label = "Dash", group = "Movement", ref = MovementConfig.Keys, field = "Dash", pad = K.ButtonR1, ctx = { "Foot", "Mech", "Lobby" } },

	{ id = "Fire", label = "Fire", group = "Combat", ref = WeaponConfig.Keys, field = "Fire", single = true, mouse = MOUSE_OK, pad = K.ButtonR2, ctx = { "Foot", "Mech" } },
	{ id = "Aim", label = "Aim / mech right-hand", group = "Combat", ref = WeaponConfig.Keys, field = "Aim", single = true, mouse = MOUSE_OK, pad = K.ButtonL2, ctx = { "Foot", "Mech" } },
	{ id = "Reload", label = "Reload", group = "Combat", ref = WeaponConfig.Keys, field = "Reload", single = true, pad = K.ButtonX, ctx = { "Foot" } },
	{ id = "NextWeapon", label = "Next weapon", group = "Combat", ref = Keybinds.Own, field = "NextWeapon", pad = K.DPadRight, ctx = { "Foot" } },
	{ id = "PrevWeapon", label = "Previous weapon", group = "Combat", ref = Keybinds.Own, field = "PrevWeapon", pad = K.DPadLeft, ctx = { "Foot" } },
	{ id = "Slot1", label = "Weapon 1 (rifle)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 1, single = true, ctx = { "Foot" } },
	{ id = "Slot2", label = "Weapon 2 (pistol)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 2, single = true, ctx = { "Foot" } },
	{ id = "Slot3", label = "Weapon 3 (knife)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 3, single = true, ctx = { "Foot" } },
	{ id = "Slot4", label = "Weapon 4 (sniper)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 4, single = true, ctx = { "Foot" } },

	{ id = "Use", label = "Board / eject (hold) mech", group = "Mech", ref = KitConfig.Keys, field = "Use", pad = K.ButtonY, ctx = { "Foot", "Mech" } },
	{ id = "Special", label = "Special ability", group = "Mech", ref = KitConfig.Keys, field = "Special", pad = K.ButtonL1, ctx = { "Mech" } },
	{ id = "Punch", label = "Punch", group = "Mech", ref = MechConfig.Mech.Punch, field = "Keys", pad = K.ButtonX, ctx = { "Mech" } },
	-- Only used with Sword + Barrier (right click is the barrier then); may share Punch's key.
	{ id = "Parry", label = "Parry (Sword + Barrier)", group = "Mech", ref = KitConfig.Keys, field = "ParryFallback", pad = K.ButtonX, ctx = { "Parry" } },

	{ id = "Settings", label = "Settings menu", group = "Interface", ref = Keybinds.Own, field = "Settings", pad = K.ButtonSelect, ctx = { "All" } },
	-- Lobby squad panel: hold for a mouse cursor; on a controller, press to jump into the panel.
	{ id = "Cursor", label = "Squad panel (lobby)", group = "Interface", ref = LobbyConfig, field = "CursorKey", single = true, pad = K.DPadDown, ctx = { "Lobby" } },
}
Keybinds.Actions = A
local byId = {}
for _, action in A do
	byId[action.id] = action
end

-- Controller binds (one button per action): [id] = { KeyCode } (empty = unbound).
Keybinds.Pad = {}
for _, action in A do
	Keybinds.Pad[action.id] = if action.pad then { action.pad } else {}
end

function Keybinds.Action(id: string)
	return byId[id]
end

local changed = Instance.new("BindableEvent")
Keybinds.Changed = changed.Event

local function unbound(action)
	return if action.mouse then Enum.UserInputType.None else Enum.KeyCode.Unknown
end

local function isUnbound(key): boolean
	return key == nil or key == Enum.KeyCode.Unknown or key == Enum.UserInputType.None
end

-- Current keys of an action, as a fresh list.
function Keybinds.Get(id: string): { EnumItem }
	local action = byId[id]
	if not action then
		return {}
	end
	local value = action.ref[action.field]
	if action.single then
		return { value }
	end
	return table.clone(value)
end

local function write(action, keys: { EnumItem })
	if action.single then
		action.ref[action.field] = keys[1] or unbound(action)
		return
	end
	-- In place: other code holds references to these lists.
	local list = action.ref[action.field]
	table.clear(list)
	for _, key in keys do
		if not isUnbound(key) and not table.find(list, key) then
			table.insert(list, key)
		end
	end
end

function Keybinds.GetPad(id: string): { EnumItem }
	return table.clone(Keybinds.Pad[id] or {})
end

-- Everything that triggers an action: its keyboard/mouse binds plus its controller button.
function Keybinds.Inputs(id: string): { EnumItem }
	local out = Keybinds.Bindable(Keybinds.Get(id))
	for _, key in Keybinds.Pad[id] or {} do
		if not table.find(out, key) then
			table.insert(out, key)
		end
	end
	return out
end

-- The defaults, as they were before anything was rebound.
local defaults, padDefaults = {}, {}
for _, action in A do
	defaults[action.id] = Keybinds.Get(action.id)
	padDefaults[action.id] = Keybinds.GetPad(action.id)
end

local saveRemote: RemoteEvent? = nil
local function save()
	if not RunService:IsClient() or not saveRemote then
		return
	end
	saveRemote:FireServer(Keybinds.Serialize())
end

-- device "Pad" sets the controller button (slot ignored); otherwise keyboard/mouse.
function Keybinds.Set(id: string, slot: number, key: EnumItem?, device: string?)
	local action = byId[id]
	if not action then
		return
	end
	if device == "Pad" then
		if action.padFixed then
			return
		end
		Keybinds.Pad[id] = if key then { key } else {}
		changed:Fire(id)
		save()
		return
	end
	local keys = Keybinds.Get(id)
	if action.single then
		keys = { key or unbound(action) }
	else
		-- Fill the slot (lists have no holes, so slot 2 of a 1-key list appends).
		if key then
			if slot <= #keys then
				keys[slot] = key
			else
				table.insert(keys, key)
			end
		elseif slot <= #keys then
			table.remove(keys, slot)
		end
	end
	write(action, keys)
	changed:Fire(id)
	save()
end

function Keybinds.ResetAll()
	for _, action in A do
		write(action, defaults[action.id])
		Keybinds.Pad[action.id] = table.clone(padDefaults[action.id])
	end
	changed:Fire(nil)
	save()
end

--------------------------------------------------------------------------------
-- Names
--------------------------------------------------------------------------------
local SHORT = {
	LeftShift = "L Shift",
	RightShift = "R Shift",
	LeftControl = "L Ctrl",
	RightControl = "R Ctrl",
	LeftAlt = "L Alt",
	RightAlt = "R Alt",
	Return = "Enter",
	Backquote = "`",
	Minus = "-",
	Equals = "=",
	LeftBracket = "[",
	RightBracket = "]",
	Semicolon = ";",
	Quote = "'",
	Comma = ",",
	Period = ".",
	Slash = "/",
	BackSlash = "\\",
	Zero = "0",
	One = "1",
	Two = "2",
	Three = "3",
	Four = "4",
	Five = "5",
	Six = "6",
	Seven = "7",
	Eight = "8",
	Nine = "9",
	MouseButton1 = "LMB",
	MouseButton2 = "RMB",
	MouseButton3 = "MMB",
}

local PAD_NAMES = {
	ButtonA = "A",
	ButtonB = "B",
	ButtonX = "X",
	ButtonY = "Y",
	ButtonL1 = "LB",
	ButtonR1 = "RB",
	ButtonL2 = "LT",
	ButtonR2 = "RT",
	ButtonL3 = "LS",
	ButtonR3 = "RS",
	ButtonSelect = "View",
	ButtonStart = "Menu",
	DPadUp = "D-Up",
	DPadDown = "D-Down",
	DPadLeft = "D-Left",
	DPadRight = "D-Right",
}

-- The same buttons on a PlayStation controller.
local PLAYSTATION_NAMES = {
	ButtonA = "Cross",
	ButtonB = "Circle",
	ButtonX = "Square",
	ButtonY = "Triangle",
	ButtonL1 = "L1",
	ButtonR1 = "R1",
	ButtonL2 = "L2",
	ButtonR2 = "R2",
	ButtonL3 = "L3",
	ButtonR3 = "R3",
	ButtonSelect = "Touchpad",
	ButtonStart = "Options",
}

-- Roblox names a button after the connected controller: A is "ButtonCross" on PlayStation.
local function isPlayStation(): boolean
	return RunService:IsClient() and UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonCross"
end

local function padName(name: string): string?
	if PAD_NAMES[name] and isPlayStation() then
		return PLAYSTATION_NAMES[name] or PAD_NAMES[name]
	end
	return PAD_NAMES[name]
end

function Keybinds.IsPadKey(key: EnumItem?): boolean
	return key ~= nil and key.EnumType == Enum.KeyCode and PAD_NAMES[key.Name] ~= nil
end

function Keybinds.KeyName(key: EnumItem?): string
	if isUnbound(key) then
		return "—"
	end
	local item = key :: EnumItem
	return SHORT[item.Name] or padName(item.Name) or item.Name
end

-- The controller button of an action, for HUD hints ("—" if none).
function Keybinds.PadLabel(id: string): string
	local action = byId[id]
	if action and action.padFixed then
		return action.padFixed
	end
	local key = (Keybinds.Pad[id] or {})[1]
	return if key then Keybinds.KeyName(key) else "—"
end

-- The first key of an action, for HUD hints ("[E] BOARD MECH").
function Keybinds.Label(id: string): string
	for _, key in Keybinds.Get(id) do
		if not isUnbound(key) then
			return Keybinds.KeyName(key)
		end
	end
	return "—"
end

--------------------------------------------------------------------------------
-- Input helpers
--------------------------------------------------------------------------------
-- Does this input trigger the action (any keyboard/mouse bind or its controller button)?
function Keybinds.MatchesAction(input: InputObject, id: string): boolean
	for _, key in Keybinds.Get(id) do
		if Keybinds.Matches(input, key) then
			return true
		end
	end
	for _, key in Keybinds.Pad[id] or {} do
		if input.KeyCode == key then
			return true
		end
	end
	return false
end

function Keybinds.Matches(input: InputObject, bind: EnumItem?): boolean
	if isUnbound(bind) then
		return false
	end
	local item = bind :: EnumItem
	if item.EnumType == Enum.KeyCode then
		return input.KeyCode == item
	end
	return input.UserInputType == item
end

-- Keys worth handing to ContextActionService (unbound ones dropped).
function Keybinds.Bindable(list: { EnumItem }): { EnumItem }
	local out = {}
	for _, key in list do
		if not isUnbound(key) and not table.find(out, key) then
			table.insert(out, key)
		end
	end
	return out
end

local function sharesContext(a, b): boolean
	for _, x in a.ctx do
		if x == "All" then
			return true
		end
		for _, y in b.ctx do
			if y == "All" or x == y then
				return true
			end
		end
	end
	return false
end

-- Labels of other actions that are live at the same time and use one of `id`'s keys.
function Keybinds.Conflicts(id: string): { string }
	local action = byId[id]
	local out = {}
	if not action then
		return out
	end
	local mine = Keybinds.Inputs(id)
	for _, other in A do
		if other ~= action and sharesContext(action, other) then
			for _, key in Keybinds.Inputs(other.id) do
				if table.find(mine, key) then
					table.insert(out, other.label)
					break
				end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Saving: { [id] = { "KeyCode.W", "UserInputType.MouseButton1", ... } }
--------------------------------------------------------------------------------
function Keybinds.Serialize()
	local data = {}
	for _, action in A do
		local keys = {}
		for _, key in Keybinds.Get(action.id) do
			if not isUnbound(key) then
				table.insert(keys, (if key.EnumType == Enum.KeyCode then "KeyCode." else "UserInputType.") .. key.Name)
			end
		end
		data[action.id] = keys
		local pad = {}
		for _, key in Keybinds.Pad[action.id] or {} do
			table.insert(pad, "KeyCode." .. key.Name)
		end
		data["Pad" .. action.id] = pad
	end
	return data
end

local function parse(text: any, action): EnumItem?
	if typeof(text) ~= "string" then
		return nil
	end
	local enumName, itemName = string.match(text, "^(%w+)%.(%w+)$")
	if enumName == "KeyCode" then
		local ok, item = pcall(function()
			return (Enum.KeyCode :: any)[itemName]
		end)
		return if ok then item else nil
	elseif enumName == "UserInputType" and action.mouse then
		if itemName == "MouseButton1" or itemName == "MouseButton2" or itemName == "MouseButton3" then
			return (Enum.UserInputType :: any)[itemName]
		end
	end
	return nil
end

-- Apply saved binds (anything missing or invalid keeps its default).
function Keybinds.Apply(data: any)
	if typeof(data) ~= "table" then
		return
	end
	for _, action in A do
		local saved = data[action.id]
		if typeof(saved) == "table" then
			local keys = {}
			for i = 1, math.min(#saved, 4) do
				local key = parse(saved[i], action)
				if key then
					table.insert(keys, key)
				end
			end
			-- An action saved with no keys stays unbound (the player cleared it).
			write(action, keys)
		end
		local savedPad = data["Pad" .. action.id]
		if typeof(savedPad) == "table" and not action.padFixed then
			local key = parse(savedPad[1], { mouse = false })
			Keybinds.Pad[action.id] = if key and Keybinds.IsPadKey(key) then { key } else {}
		end
	end
	changed:Fire(nil)
end

local loading = false
function Keybinds.Load()
	if loading or not RunService:IsClient() then
		return
	end
	loading = true
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Remotes", 15)
		local loaded = folder and folder:WaitForChild("Loaded", 5)
		saveRemote = folder and folder:WaitForChild("Save", 5) :: RemoteEvent?
		if loaded and loaded:IsA("RemoteEvent") then
			loaded.OnClientEvent:Connect(function(data)
				Keybinds.Apply(data)
			end)
			loaded:FireServer() -- "send me mine"
		end
	end)
end

return Keybinds
