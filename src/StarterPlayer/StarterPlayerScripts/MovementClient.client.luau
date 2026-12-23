--[[
	MovementClient
	Type:     LocalScript
	Location: StarterPlayer > StarterPlayerScripts > MovementClient

	Bootstrap. Lives in StarterPlayerScripts so it persists across respawns; builds a
	fresh body + controller (+ first-person viewmodel and weapons) for every character
	and tears it down cleanly on death, reset, or character removal.

	Mechs: MechClient takes over while you pilot. It pauses this on-foot session
	(session.paused) and hands control back when you eject.

	Matches (MatchConfig.Mode = "Match"): also starts the match HUD and the upgrade bay
	window. The server spawns your character (CharacterAutoLoads is off).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Movement = ReplicatedStorage:WaitForChild("Movement")
local Config = require(Movement:WaitForChild("MovementConfig"))
local MovementController = require(Movement:WaitForChild("Core"):WaitForChild("MovementController"))
local CharacterBody = require(Movement:WaitForChild("Bodies"):WaitForChild("CharacterBody"))
local Client = Movement:WaitForChild("Client")
local MovementInput = require(Client:WaitForChild("MovementInput"))
local MovementCamera = require(Client:WaitForChild("MovementCamera"))
local MovementFeedback = require(Client:WaitForChild("MovementFeedback"))
local MovementDebugHud = require(Client:WaitForChild("MovementDebugHud"))
local CharacterAnimator = require(Client:WaitForChild("CharacterAnimator"))

local Viewmodel = ReplicatedStorage:WaitForChild("Viewmodel")
local ViewmodelConfig = require(Viewmodel:WaitForChild("ViewmodelConfig"))
local ViewmodelController = require(Viewmodel:WaitForChild("ViewmodelController"))
local Items = Viewmodel:WaitForChild("Items")

local Weapons = ReplicatedStorage:WaitForChild("Weapons")
local WeaponConfig = require(Weapons:WaitForChild("WeaponConfig"))
local WeaponController = require(Weapons:WaitForChild("Client"):WaitForChild("WeaponController"))

-- Viewmodel item for each weapon id in WeaponConfig.Loadout.
local ITEMS = {
	Knife = require(Items:WaitForChild("Knife")),
	Pistol = require(Items:WaitForChild("Pistol")),
	Rifle = require(Items:WaitForChild("Rifle")),
	Sniper = require(Items:WaitForChild("Sniper")),
}

local MechClient = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Client"):WaitForChild("MechClient"))
local MatchFolder = ReplicatedStorage:WaitForChild("Match")
local MatchConfig = require(MatchFolder:WaitForChild("MatchConfig"))
local IN_LOBBY_PLACE = require(ReplicatedStorage:WaitForChild("PlaceRole")) == "Lobby"

local player = Players.LocalPlayer

if Config.Camera.FirstPerson then
	player.CameraMode = Enum.CameraMode.LockFirstPerson
end

-- Persistent (survive respawns)
local input = MovementInput.new(Config)
local camera = MovementCamera.new(Config)
local hud = MovementDebugHud.new(Config)
local viewmodel = ViewmodelController.new(ViewmodelConfig)
local characterAnimator = CharacterAnimator.new() -- third-person bodies (everyone's)
local stateRemote = ReplicatedStorage:WaitForChild("MovementRemotes", 10)
stateRemote = stateRemote and stateRemote:WaitForChild("State", 10)
local weapons = WeaponController.new(WeaponConfig, {
	viewmodel = viewmodel,
	camera = camera,
	items = ITEMS,
})

-- Per-character session
local session = nil
local setupToken = 0

local mechs = MechClient.new({
	input = input,
	movementCamera = camera,
	viewmodel = viewmodel,
	weapons = weapons,
	debugHud = hud,
	getPilot = function()
		return session
	end,
})

-- Settings (rebind controls): P or the gear at the top right, in both places.
local SettingsMenu = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Client"):WaitForChild("SettingsMenu"))
SettingsMenu.new({ mechCamera = mechs.camera })

-- Phones / tablets: on-screen joystick and buttons (Roblox's own touch controls are off
-- because the movement system replaces them). Shown whenever the last input was touch.
if game:GetService("UserInputService").TouchEnabled then
	local TouchControls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Client"):WaitForChild("TouchControls"))
	TouchControls.new()
end

-- Lobby UI (pad signs, squad panel) in the lobby place.
if IN_LOBBY_PLACE then
	local LobbyHud = require(ReplicatedStorage:WaitForChild("Lobby"):WaitForChild("Client"):WaitForChild("LobbyHud"))
	LobbyHud.new()
end

-- Match UI (phase timer, scrap, upgrade bay). Only where a match can run: the match
-- place, or the lobby when it hosts matches itself (Studio). Built on its own thread:
-- it waits for the match's remotes, and that must never hold up movement below.
local LobbyConfig = require(ReplicatedStorage:WaitForChild("Lobby"):WaitForChild("LobbyConfig"))
if MatchConfig.Mode == "Match" and (not IN_LOBBY_PLACE or LobbyConfig.LobbyHostsMatches()) then
	task.spawn(function()
		local MatchClient = MatchFolder:WaitForChild("Client")
		local MatchHud = require(MatchClient:WaitForChild("MatchHud"))
		local ShopWindow = require(MatchClient:WaitForChild("ShopWindow"))
		local matchHud = MatchHud.new()
		-- Base repair drones (yours and everyone else's).
		require(MatchClient:WaitForChild("HealDrones")).new()
		ShopWindow.new({
			mechCamera = mechs.camera,
			notify = function(text)
				matchHud:Announce(text, Color3.fromRGB(255, 140, 110))
			end,
		})
	end)
end

local function teardown()
	local s = session
	if not s then
		return
	end
	session = nil
	mechs:DetachPilot()
	for _, connection in s.connections do
		connection:Disconnect()
	end
	weapons:Detach()
	viewmodel:Detach()
	camera:Detach()
	hud:Detach()
	s.feedback:Destroy()
	s.controller:Destroy()
	s.body:Destroy()
	characterAnimator:SetLocal(nil, nil)
end

-- R15: CharacterAnimator animates the body procedurally, so the default Animate script
-- goes (it would fight it, and its tracks replicate to everyone). R6 keeps it.
local function disableDefaultAnimations(character: Model, humanoid: Humanoid)
	if not character:FindFirstChild("UpperTorso") then
		return
	end
	local animate = character:FindFirstChild("Animate")
	if animate and animate:IsA("LocalScript") then
		animate.Enabled = false
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		for _, track in animator:GetPlayingAnimationTracks() do
			track:Stop(0)
		end
	end
end

local function setup(character: Model)
	teardown()
	setupToken += 1
	local token = setupToken

	local function stale()
		return token ~= setupToken or player.Character ~= character
	end

	local humanoid = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if stale() or not humanoid or not root then
		return
	end
	while not character:IsDescendantOf(Workspace) do
		character.AncestryChanged:Wait()
		if stale() then
			return
		end
	end
	if humanoid.Health <= 0 then
		return
	end

	disableDefaultAnimations(character, humanoid)
	local body = CharacterBody.new(character, Config)
	local controller = MovementController.new(body, Config)
	local feedback = MovementFeedback.new(controller, body, Config)

	local s = {
		character = character,
		body = body,
		controller = controller,
		feedback = feedback,
		connections = {},
		paused = false, -- true while piloting a mech (MechClient drives instead)
	}
	session = s

	input:OnCharacterAdded()
	camera:Attach(controller, humanoid)
	hud:Attach(controller)
	viewmodel:Attach(controller, character, nil)
	-- No weapons in the lobby (except during a Studio test match).
	if not IN_LOBBY_PLACE or player:GetAttribute("InMatch") then
		weapons:Attach(character, controller) -- equips the default slot (knife)
	end
	mechs:AttachPilot(character, humanoid)

	-- Third-person animation: your own body straight from the controller; everyone
	-- else's through the server (only sent when something changes).
	local localInfo = { stateName = controller.stateName, wallSide = 0, jetting = false, aimPitch = 0 }
	characterAnimator:SetLocal(character, localInfo)
	local sent = { stateName = "", wallSide = 0, jetting = false, aimPitch = 0, at = 0 }
	local function shareState()
		local look = Workspace.CurrentCamera and Workspace.CurrentCamera.CFrame.LookVector or Vector3.zAxis
		localInfo.stateName = controller.stateName
		localInfo.wallSide = controller.wallSide or 0
		localInfo.jetting = controller.jetting == true
		localInfo.aimPitch = math.deg(math.asin(math.clamp(look.Y, -1, 1)))
		if not stateRemote then
			return
		end
		local now = os.clock()
		local changed = localInfo.stateName ~= sent.stateName or localInfo.wallSide ~= sent.wallSide or localInfo.jetting ~= sent.jetting
		local looked = math.abs(localInfo.aimPitch - sent.aimPitch) > 4 and now - sent.at > 0.12
		if changed or looked then
			sent.stateName, sent.wallSide, sent.jetting, sent.aimPitch, sent.at =
				localInfo.stateName, localInfo.wallSide, localInfo.jetting, localInfo.aimPitch, now
			stateRemote:FireServer(localInfo.stateName, localInfo.wallSide, localInfo.jetting, localInfo.aimPitch)
		end
	end

	-- PreSimulation runs right before the physics step: zero input latency, and the
	-- velocity we write is what the solver integrates this frame.
	table.insert(
		s.connections,
		RunService.PreSimulation:Connect(function(dt)
			if session ~= s or s.paused then
				return
			end
			controller:Step(input:Poll(), dt)
			feedback:Update(dt)
			shareState()
		end)
	)
	table.insert(
		s.connections,
		humanoid.Died:Connect(function()
			if session == s then
				teardown()
			end
		end)
	)
	table.insert(
		s.connections,
		character.AncestryChanged:Connect(function(_, parent)
			if parent == nil and session == s then
				teardown()
			end
		end)
	)
end

player.CharacterAdded:Connect(setup)
player.CharacterRemoving:Connect(function(character)
	if session and session.character == character then
		teardown()
	end
end)

if player.Character then
	task.spawn(setup, player.Character)
end
