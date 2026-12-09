--[[
	LobbyConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Lobby > LobbyConfig

	The lobby and how squads get into matches. The experience has two places:

	  Lobby place (lobby.project.json, PlaceRole = "Lobby")
	    Everyone loads into a hangar. Run into a deployment pad to join that squad; the
	    first one in is the host (start, kick, lock, fill with AI). On start, the squad
	    is teleported together to a fresh reserved server of the match place.
	  Match place (default.project.json, PlaceRole = "Match")
	    Runs one match for the squad it was sent, then a play-again vote; otherwise
	    everyone goes back to the lobby.

	Publish both places into the same experience and put their ids below. Teleports
	don't work in Studio: there, starting a squad runs the match on the same Studio
	server instead (the lobby is far away from the match map), then brings you back.
]]

local RunService = game:GetService("RunService")

local LobbyConfig = {}

LobbyConfig.LobbyPlaceId = 110498517876218 -- <- the published lobby place's PlaceId
LobbyConfig.MatchPlaceId = 80520212597880 -- <- the published match place's PlaceId

-- Does the lobby place run matches itself? Only in Studio (teleports don't work
-- there) or while the match place isn't published. Live, the lobby has no match
-- server, so nothing match-related (HUD, remotes) exists there.
function LobbyConfig.LobbyHostsMatches(): boolean
	return RunService:IsStudio() or LobbyConfig.MatchPlaceId == 0
end

LobbyConfig.Origin = Vector3.new(0, 0, 4000) -- Hangar floor centre (far from the match map).
LobbyConfig.Pads = 4
LobbyConfig.PadRadius = 10
LobbyConfig.SquadSize = 4 -- = MatchConfig.Slots
LobbyConfig.CountdownTime = 5 -- Seconds from START to launch (anyone can still step out).
LobbyConfig.FillAIDefault = true -- Empty match slots get AI opponents.
LobbyConfig.PushOutSpeed = 60 -- Full / locked / kicked: pushed out of the ring.
LobbyConfig.CursorKey = Enum.KeyCode.G -- Hold for a mouse cursor (squad panel buttons).

-- Match side
LobbyConfig.PartyWaitTime = 20 -- Wait this long for the whole squad to arrive.
LobbyConfig.ResultsTime = 15 -- Results + play-again vote before going back to the lobby.

return LobbyConfig
