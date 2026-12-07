--[[
	LobbyServer
	Type:     Script
	Location: ServerScriptService > Lobby > LobbyServer

	Runs only in the lobby place (PlaceRole = "Lobby"). Builds the hangar and runs the
	deployment pads:

	  * Step into a pad's ring to join that squad (up to LobbyConfig.SquadSize); step
	    out to leave. A full, locked or launching squad pushes you back out, and so does
	    a squad that kicked you (until it launches or empties).
	  * The first one in is the HOST. If the host leaves, the longest-waiting member
	    takes over. The host can Kick members, Lock the squad, toggle Fill with AI, and
	    Start (or Cancel) - a CountdownTime countdown, then launch.
	  * Launch: the squad is teleported together to a fresh reserved server of the
	    match place (TeleportData: party, host, fillAI). In Studio (or with no
	    MatchPlaceId set) the match runs on this same server instead (LobbyBridge).

	Pad state for clients: attributes on Workspace.Lobby.Pads.PadN - Members (JSON
	{ {id, name} } in join order), Host, Locked, FillAI, CountdownEndsAt, Status.

	Remotes (ReplicatedStorage > Lobby > Remotes):
	  Squad(action, value)   client -> server: "Kick" (userId), "Lock" (bool), "FillAI" (bool), "Start", "Cancel"
	  Notice(text)           server -> client
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

if require(ReplicatedStorage:WaitForChild("PlaceRole")) ~= "Lobby" then
	return
end

local LobbyFolder = ReplicatedStorage:WaitForChild("Lobby")
local LobbyConfig = require(LobbyFolder:WaitForChild("LobbyConfig"))
local LobbyBuilder = require(script.Parent:WaitForChild("LobbyBuilder"))
local LobbyBridge = require(script.Parent:WaitForChild("LobbyBridge"))
local ServerScriptService = game:GetService("ServerScriptService")
local MechRemotes = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechRemotes"))
local SpeedSanity = require(ServerScriptService:WaitForChild("Movement"):WaitForChild("SpeedSanity"))

-- Remotes
local remotes = LobbyFolder:FindFirstChild("Remotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	for _, name in { "Squad", "Notice" } do
		local event = Instance.new("RemoteEvent")
		event.Name = name
		event.Parent = remotes
	end
	remotes.Parent = LobbyFolder
end
local SquadRemote = remotes:WaitForChild("Squad") :: RemoteEvent
local NoticeRemote = remotes:WaitForChild("Notice") :: RemoteEvent

local layout = LobbyBuilder.Build()

--------------------------------------------------------------------------------
-- Squads
--------------------------------------------------------------------------------
local squads = {} -- [index] = { pad, members = { Player }, banned = { [userId] = true }, locked, fillAI, countdownEndsAt }
local squadOf: { [Player]: any } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function publish(squad)
	local f = squad.pad.folder
	local list = {}
	for _, member in squad.members do
		table.insert(list, { id = member.UserId, name = member.DisplayName })
	end
	f:SetAttribute("Members", HttpService:JSONEncode(list))
	f:SetAttribute("Host", if squad.members[1] then squad.members[1].UserId else 0)
	f:SetAttribute("Locked", squad.locked)
	f:SetAttribute("FillAI", squad.fillAI)
	f:SetAttribute("CountdownEndsAt", squad.countdownEndsAt or 0)
	f:SetAttribute("Status", squad.status)
end

local function reset(squad)
	table.clear(squad.members)
	table.clear(squad.banned)
	squad.locked = false
	squad.fillAI = LobbyConfig.FillAIDefault
	squad.countdownEndsAt = nil
	squad.status = "Open"
	publish(squad)
end

for _, pad in layout.pads do
	local squad = { pad = pad, members = {}, banned = {} }
	squads[pad.index] = squad
	reset(squad)
end

local function notice(player: Player, text: string)
	NoticeRemote:FireClient(player, text)
end

local function host(squad): Player?
	return squad.members[1]
end

local function pushOut(player: Player, squad)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	local away = root.Position - squad.pad.center
	away = Vector3.new(away.X, 0, away.Z)
	away = if away.Magnitude > 0.5 then away.Unit else Vector3.new(0, 0, 1)
	-- Knockback goes through the player's movement controller (MechClient listens).
	SpeedSanity.Exempt(player, 1)
	MechRemotes.Knockback:FireClient(player, away * LobbyConfig.PushOutSpeed + Vector3.new(0, 20, 0))
end

local function leave(player: Player)
	local squad = squadOf[player]
	if not squad then
		return
	end
	squadOf[player] = nil
	local index = table.find(squad.members, player)
	if index then
		table.remove(squad.members, index)
	end
	if index == 1 and squad.countdownEndsAt then
		squad.countdownEndsAt = nil -- the host stepped out: cancel
		squad.status = "Open"
	end
	if #squad.members == 0 then
		reset(squad)
	else
		publish(squad)
	end
end

local function join(player: Player, squad)
	if #squad.members >= LobbyConfig.SquadSize then
		return false, "That squad is full"
	elseif squad.locked then
		return false, "That squad is locked"
	elseif squad.banned[player.UserId] then
		return false, "You were removed from that squad"
	elseif squad.status ~= "Open" then
		return false, "That squad is launching"
	end
	table.insert(squad.members, player)
	squadOf[player] = squad
	publish(squad)
	if #squad.members == 1 then
		notice(player, "You're the squad host - hold [" .. LobbyConfig.CursorKey.Name .. "] for the squad panel")
	end
	return true
end

--------------------------------------------------------------------------------
-- Launch
--------------------------------------------------------------------------------
local function launch(squad)
	local members = table.clone(squad.members)
	local hostId = members[1] and members[1].UserId or 0
	local fillAI = squad.fillAI
	for _, member in members do
		squadOf[member] = nil
		member:SetAttribute("Launching", true) -- ignored by the pads while this plays out
	end
	reset(squad)
	squad.status = "Launching"
	publish(squad)
	task.delay(4, function()
		if squad.status == "Launching" then
			squad.status = "Open"
			publish(squad)
		end
	end)

	local function release()
		for _, member in members do
			if member.Parent then
				member:SetAttribute("Launching", nil)
			end
		end
	end

	local studio = RunService:IsStudio() or LobbyConfig.MatchPlaceId == 0
	if studio then
		-- Studio: run the match right here (MatchServer listens to the bridge).
		if LobbyBridge.Busy then
			for _, member in members do
				notice(member, "A test match is already running on this server")
			end
			release()
			return
		end
		LobbyBridge.StartMatch:Fire({ players = members, hostId = hostId, fillAI = fillAI })
		-- MatchServer marks them InMatch; if that never happens, let them back onto the pads.
		task.delay(10, function()
			for _, member in members do
				if member.Parent and not member:GetAttribute("InMatch") then
					member:SetAttribute("Launching", nil)
				end
			end
		end)
		return
	end

	task.spawn(function()
		local party = {}
		for _, member in members do
			table.insert(party, member.UserId)
		end
		local options = Instance.new("TeleportOptions")
		options.ShouldReserveServer = true
		options:SetTeleportData({ party = party, host = hostId, fillAI = fillAI })
		local ok, err
		for attempt = 1, 3 do
			local present = {}
			for _, member in members do
				if member.Parent == Players then
					table.insert(present, member)
				end
			end
			if #present == 0 then
				return
			end
			ok, err = pcall(function()
				TeleportService:TeleportAsync(LobbyConfig.MatchPlaceId, present, options)
			end)
			if ok then
				return
			end
			task.wait(attempt * 2)
		end
		warn("[Lobby] teleport failed:", err)
		for _, member in members do
			if member.Parent == Players then
				notice(member, "Couldn't reach a match server - try again")
			end
		end
		release()
	end)
end

--------------------------------------------------------------------------------
-- Host actions
--------------------------------------------------------------------------------
SquadRemote.OnServerEvent:Connect(function(player: Player, action, value)
	local squad = squadOf[player]
	if not squad or host(squad) ~= player or typeof(action) ~= "string" then
		return
	end
	if action == "Kick" then
		if typeof(value) ~= "number" or value == player.UserId then
			return
		end
		for _, member in squad.members do
			if member.UserId == value then
				squad.banned[value] = true
				leave(member)
				pushOut(member, squad)
				notice(member, "The host removed you from the squad")
				break
			end
		end
		publish(squad)
	elseif action == "Lock" then
		squad.locked = value == true
		publish(squad)
	elseif action == "FillAI" then
		squad.fillAI = value == true
		publish(squad)
	elseif action == "Start" then
		if not squad.countdownEndsAt and #squad.members >= 1 and squad.status == "Open" then
			squad.countdownEndsAt = now() + LobbyConfig.CountdownTime
			publish(squad)
		end
	elseif action == "Cancel" then
		squad.countdownEndsAt = nil
		publish(squad)
	end
end)

--------------------------------------------------------------------------------
-- Pad presence + countdowns
--------------------------------------------------------------------------------
local function insidePad(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return nil
	end
	for _, squad in squads do
		local offset = root.Position - squad.pad.center
		if Vector3.new(offset.X, 0, offset.Z).Magnitude <= LobbyConfig.PadRadius and math.abs(offset.Y) < 12 then
			return squad
		end
	end
	return nil
end

local timer = 0
RunService.Heartbeat:Connect(function(dt)
	timer += dt
	if timer < 0.15 then
		return
	end
	timer = 0
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InMatch") or player:GetAttribute("Launching") then
			continue
		end
		local inside = insidePad(player)
		local current = squadOf[player]
		if current and inside ~= current then
			leave(player)
			current = nil
		end
		if inside and not current then
			local ok, reason = join(player, inside)
			if not ok then
				pushOut(player, inside)
				if reason and (player:GetAttribute("LastNotice") or "") ~= reason then
					player:SetAttribute("LastNotice", reason)
					notice(player, reason)
					task.delay(3, function()
						if player.Parent then
							player:SetAttribute("LastNotice", nil)
						end
					end)
				end
			end
		end
	end
	for _, squad in squads do
		if squad.countdownEndsAt and now() >= squad.countdownEndsAt then
			squad.countdownEndsAt = nil
			if #squad.members > 0 then
				launch(squad)
			else
				publish(squad)
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	leave(player)
end)

-- Studio: players come back from a test match.
LobbyBridge.MatchFinished.Event:Connect(function(players)
	for _, player in players do
		if player.Parent == Players then
			player:SetAttribute("InMatch", nil)
			player:SetAttribute("Launching", nil)
			player:LoadCharacter()
		end
	end
end)
