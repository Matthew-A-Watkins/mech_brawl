--[[
	MechRemotes
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > MechRemotes

	Creates (once) every mech RemoteEvent in ReplicatedStorage > Mechs > Remotes, so
	MechServer and KitServer can both use them whatever order they start in.

	  Board(mech), Eject(), Stomp(position), MechState(state)      client -> server
	  BoardStart(mech, duration), Knockback(impulse)                server -> client
	  Melee(profile, origin, direction, speed?)                     client -> server
	  Melee(profile)                                                server -> attacker (it connected)
	  Barrier(up), Parry()                                          client -> server
	  Ability(action, payload)                                      client -> server
	  Effect(kind, payload)                                         server -> clients (visuals)
	  Effect("Blink", from, to)                                     client -> server (relayed)
	  SetLoadout(loadout)                                           client -> server
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NAMES = {
	"Board",
	"Eject",
	"Stomp",
	"MechState",
	"BoardStart",
	"Knockback",
	"Melee",
	"Barrier",
	"Parry",
	"Ability",
	"Effect",
	"SetLoadout",
}

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local folder = Mechs:FindFirstChild("Remotes")
local creating = folder == nil
if not folder then
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
end

local MechRemotes = {}
for _, name in NAMES do
	local event = folder:FindFirstChild(name)
	if not event then
		event = Instance.new("RemoteEvent")
		event.Name = name
		event.Parent = folder
	end
	MechRemotes[name] = event
end
if creating then
	folder.Parent = Mechs -- parent last so clients see a complete set
end

return MechRemotes
