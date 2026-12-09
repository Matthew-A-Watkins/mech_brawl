--[[
	SettingsServer
	Type:     Script
	Location: ServerScriptService > Settings > SettingsServer

	Saves each player's keybinds (ReplicatedStorage.Settings.Keybinds) in a DataStore,
	so they follow them between the lobby and match places.

	Remotes (ReplicatedStorage > Settings > Remotes)
	  Loaded  client -> server: "send me mine";  server -> client: the saved binds
	  Save    client -> server: the full binds table after a change

	Writes are batched (at most one per SaveInterval per player) and flushed when they
	leave. In Studio without "Enable Studio Access to API Services" the DataStore isn't
	reachable: binds still work, they just reset next session.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local STORE_NAME = "Keybinds_v1"
local SAVE_INTERVAL = 8
local MAX_ACTIONS = 64
local MAX_KEYS = 4

local SettingsFolder = ReplicatedStorage:WaitForChild("Settings")
local remotes = SettingsFolder:FindFirstChild("Remotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	remotes.Parent = SettingsFolder
end
local function remote(name: string): RemoteEvent
	local r = remotes:FindFirstChild(name)
	if not r then
		r = Instance.new("RemoteEvent")
		r.Name = name
		r.Parent = remotes
	end
	return r :: RemoteEvent
end
local Loaded = remote("Loaded")
local Save = remote("Save")

local store = nil
do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[Settings] keybinds won't be saved (no DataStore access):", result)
	end
end

local cache: { [Player]: any } = {} -- the latest binds (loaded or sent)
local dirty: { [Player]: boolean } = {}
local lastWrite: { [Player]: number } = {}
local loadedFor: { [Player]: boolean } = {}

local function key(player: Player): string
	return "u" .. player.UserId
end

-- Only plain { [actionId] = { "KeyCode.X", ... } } gets through; the client re-checks.
local function clean(data: any): any
	if typeof(data) ~= "table" then
		return nil
	end
	local out, count = {}, 0
	for id, keys in data do
		count += 1
		if count > MAX_ACTIONS then
			break
		end
		if typeof(id) == "string" and #id <= 32 and typeof(keys) == "table" then
			local list = {}
			for i = 1, math.min(#keys, MAX_KEYS) do
				local k = keys[i]
				if typeof(k) == "string" and #k <= 40 and string.match(k, "^%w+%.%w+$") then
					table.insert(list, k)
				end
			end
			out[id] = list
		end
	end
	return out
end

local function write(player: Player)
	if not store or not dirty[player] then
		return
	end
	dirty[player] = false
	lastWrite[player] = os.clock()
	local data = cache[player]
	local ok, err = pcall(function()
		store:SetAsync(key(player), data, { player.UserId })
	end)
	if not ok then
		dirty[player] = true
		warn("[Settings] couldn't save keybinds for", player.Name, err)
	end
end

local function load(player: Player)
	if loadedFor[player] then
		Loaded:FireClient(player, cache[player])
		return
	end
	loadedFor[player] = true
	if store then
		local ok, result = pcall(function()
			return store:GetAsync(key(player))
		end)
		if ok and cache[player] == nil then
			cache[player] = clean(result)
		elseif not ok then
			warn("[Settings] couldn't load keybinds for", player.Name, result)
		end
	end
	if player.Parent then
		Loaded:FireClient(player, cache[player])
	end
end

Loaded.OnServerEvent:Connect(function(player: Player)
	task.spawn(load, player)
end)

Save.OnServerEvent:Connect(function(player: Player, data)
	local cleaned = clean(data)
	if not cleaned then
		return
	end
	cache[player] = cleaned
	dirty[player] = true
	if os.clock() - (lastWrite[player] or 0) >= SAVE_INTERVAL then
		task.spawn(write, player)
	end
end)

-- Batched writes for players who keep changing things.
task.spawn(function()
	while true do
		task.wait(SAVE_INTERVAL)
		for player, isDirty in dirty do
			if isDirty and player.Parent and os.clock() - (lastWrite[player] or 0) >= SAVE_INTERVAL then
				task.spawn(write, player)
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	write(player)
	cache[player] = nil
	dirty[player] = nil
	lastWrite[player] = nil
	loadedFor[player] = nil
end)

game:BindToClose(function()
	for _, player in Players:GetPlayers() do
		task.spawn(write, player)
	end
	task.wait(2)
end)
