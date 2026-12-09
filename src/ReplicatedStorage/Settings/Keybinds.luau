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

local MovementConfig = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("MovementConfig"))
local WeaponConfig = require(ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("WeaponConfig"))
local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local KitConfig = require(Mechs:WaitForChild("Kit"):WaitForChild("KitConfig"))

local Keybinds = {}

Keybinds.MAX_KEYS = 2 -- Primary + secondary per action in the menu.

-- Controls that live nowhere else.
Keybinds.Own = {
	Settings = { Enum.KeyCode.P }, -- Opens this menu.
}

-- ctx: when the action is live. Two actions only conflict if they share a context
-- (R is reload on foot and the special in a mech, and that's fine).
local KEYS_ONLY, MOUSE_OK = false, true
local A = {
	{ id = "Forward", label = "Move forward", group = "Movement", ref = MovementConfig.Keys, field = "Forward", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Backward", label = "Move back", group = "Movement", ref = MovementConfig.Keys, field = "Backward", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Left", label = "Move left", group = "Movement", ref = MovementConfig.Keys, field = "Left", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Right", label = "Move right", group = "Movement", ref = MovementConfig.Keys, field = "Right", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Jump", label = "Jump / jets", group = "Movement", ref = MovementConfig.Keys, field = "Jump", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Sprint", label = "Sprint", group = "Movement", ref = MovementConfig.Keys, field = "Sprint", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Crouch", label = "Crouch / slide", group = "Movement", ref = MovementConfig.Keys, field = "Crouch", ctx = { "Foot", "Mech", "Lobby" } },
	{ id = "Dash", label = "Dash", group = "Movement", ref = MovementConfig.Keys, field = "Dash", ctx = { "Foot", "Mech", "Lobby" } },

	{ id = "Fire", label = "Fire", group = "Combat", ref = WeaponConfig.Keys, field = "Fire", single = true, mouse = MOUSE_OK, ctx = { "Foot", "Mech" } },
	{ id = "Aim", label = "Aim / mech right-hand", group = "Combat", ref = WeaponConfig.Keys, field = "Aim", single = true, mouse = MOUSE_OK, ctx = { "Foot", "Mech" } },
	{ id = "Reload", label = "Reload", group = "Combat", ref = WeaponConfig.Keys, field = "Reload", single = true, ctx = { "Foot" } },
	{ id = "Slot1", label = "Weapon 1 (rifle)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 1, single = true, ctx = { "Foot" } },
	{ id = "Slot2", label = "Weapon 2 (pistol)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 2, single = true, ctx = { "Foot" } },
	{ id = "Slot3", label = "Weapon 3 (knife)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 3, single = true, ctx = { "Foot" } },
	{ id = "Slot4", label = "Weapon 4 (sniper)", group = "Combat", ref = WeaponConfig.Keys.Slots, field = 4, single = true, ctx = { "Foot" } },

	{ id = "Use", label = "Board / eject (hold) mech", group = "Mech", ref = KitConfig.Keys, field = "Use", ctx = { "Foot", "Mech" } },
	{ id = "Special", label = "Special ability", group = "Mech", ref = KitConfig.Keys, field = "Special", ctx = { "Mech" } },
	{ id = "Punch", label = "Punch", group = "Mech", ref = MechConfig.Mech.Punch, field = "Keys", ctx = { "Mech" } },
	-- Only used with Sword + Barrier (right click is the barrier then); may share Punch's key.
	{ id = "Parry", label = "Parry (Sword + Barrier)", group = "Mech", ref = KitConfig.Keys, field = "ParryFallback", ctx = { "Parry" } },

	{ id = "Settings", label = "Settings menu", group = "Interface", ref = Keybinds.Own, field = "Settings", ctx = { "All" } },
}
Keybinds.Actions = A
local byId = {}
for _, action in A do
	byId[action.id] = action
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

-- The defaults, as they were before anything was rebound.
local defaults = {}
for _, action in A do
	defaults[action.id] = Keybinds.Get(action.id)
end

local saveRemote: RemoteEvent? = nil
local function save()
	if not RunService:IsClient() or not saveRemote then
		return
	end
	saveRemote:FireServer(Keybinds.Serialize())
end

function Keybinds.Set(id: string, slot: number, key: EnumItem?)
	local action = byId[id]
	if not action then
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

function Keybinds.KeyName(key: EnumItem?): string
	if isUnbound(key) then
		return "—"
	end
	local item = key :: EnumItem
	return SHORT[item.Name] or item.Name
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
	local mine = Keybinds.Bindable(Keybinds.Get(id))
	for _, other in A do
		if other ~= action and sharesContext(action, other) then
			for _, key in Keybinds.Bindable(Keybinds.Get(other.id)) do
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
