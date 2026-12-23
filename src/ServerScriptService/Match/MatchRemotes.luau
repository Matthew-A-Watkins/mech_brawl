--[[
	MatchRemotes
	Type:     ModuleScript
	Location: ServerScriptService > Match > MatchRemotes

	RemoteEvents in ReplicatedStorage > Match > Remotes:
	  Shop(action, category, optionId?)   client -> server  ("Upgrade" | "Buy")
	  ShopOpen()                          server -> client  (you used your base terminal)
	  ShopResult(ok, message)             server -> client
	  Scrap(amount, kind)                 server -> client  (+N picked up / banked / dropped)
	  Dev(action)                         client -> server  (Studio-only shortcuts)
	  Announce(text, color?)              server -> clients (big centre message)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- (Ping(): server -> clients, the battle ping - show nearby pilots / grunts.)
-- (Vote(choice): client -> server after a squad match - "Again" | "Lobby".)
local NAMES = { "Shop", "ShopOpen", "ShopResult", "Scrap", "Dev", "Announce", "Ping", "Vote" }

local Match = ReplicatedStorage:WaitForChild("Match")
local folder = Match:FindFirstChild("Remotes")
local creating = folder == nil
if not folder then
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
end

local MatchRemotes = {}
for _, name in NAMES do
	local event = folder:FindFirstChild(name)
	if not event then
		event = Instance.new("RemoteEvent")
		event.Name = name
		event.Parent = folder
	end
	MatchRemotes[name] = event
end
if creating then
	folder.Parent = Match
end

return MatchRemotes
