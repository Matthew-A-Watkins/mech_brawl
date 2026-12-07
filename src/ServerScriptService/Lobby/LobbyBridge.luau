--[[
	LobbyBridge
	Type:     ModuleScript
	Location: ServerScriptService > Lobby > LobbyBridge

	Studio only: teleports don't work in Studio, so the lobby hands a launched squad to
	MatchServer on the same server instead, and gets the players back afterwards.

	  LobbyBridge.StartMatch    BindableEvent (squad) - squad = { players, hostId, fillAI }
	  LobbyBridge.MatchFinished BindableEvent (players) - back to the lobby
	  LobbyBridge.Busy          true while a Studio match is running
]]

local LobbyBridge = {}

LobbyBridge.StartMatch = Instance.new("BindableEvent")
LobbyBridge.MatchFinished = Instance.new("BindableEvent")
LobbyBridge.Busy = false

return LobbyBridge
