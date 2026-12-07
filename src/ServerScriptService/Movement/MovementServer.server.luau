--[[
	MovementServer
	Type:     Script
	Location: ServerScriptService > Movement > MovementServer

	Server half of the movement system:
	  * Disables Shift-lock (Shift is sprint) and applies first-person camera mode.
	  * Applies the frictionless physical properties authoritatively.
	  * Starts the speed sanity check and logs flags (hook your own moderation here).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Movement = ReplicatedStorage:WaitForChild("Movement")
local Config = require(Movement:WaitForChild("MovementConfig"))
local CharacterBody = require(Movement:WaitForChild("Bodies"):WaitForChild("CharacterBody"))
local SpeedSanity = require(script.Parent:WaitForChild("SpeedSanity"))

local frictionConnections: { [Player]: RBXScriptConnection } = {}

local function onCharacter(player: Player, character: Model)
	local old = frictionConnections[player]
	if old then
		old:Disconnect()
	end
	frictionConnections[player] = CharacterBody.ApplyPhysicalProperties(character, Config)
end

local function onPlayer(player: Player)
	if Config.Character.DisableShiftLock then
		player.DevEnableMouseLock = false
	end
	if Config.Camera.FirstPerson then
		player.CameraMode = Enum.CameraMode.LockFirstPerson
	end
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		onCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end
Players.PlayerRemoving:Connect(function(player)
	local connection = frictionConnections[player]
	if connection then
		connection:Disconnect()
	end
	frictionConnections[player] = nil
end)

SpeedSanity.Start()
SpeedSanity.Flagged.Event:Connect(function(player: Player, info)
	-- Hook moderation/analytics here. SpeedSanity already warns to output.
	-- info = { kind = "horizontal" | "vertical" | "teleport", speed = number, limit = number }
	player:SetAttribute("SpeedFlags", (player:GetAttribute("SpeedFlags") or 0) + 1)
	player:SetAttribute("LastSpeedFlag", info.kind)
end)
