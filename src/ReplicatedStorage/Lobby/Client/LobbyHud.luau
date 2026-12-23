--[[
	LobbyHud
	Type:     ModuleScript
	Location: ReplicatedStorage > Lobby > Client > LobbyHud

	The lobby on screen (lobby place only):
	  * a sign over every deployment pad: squad number, players n/4, host (crown),
	    members, and OPEN / FULL / LOCKED / LAUNCHING IN n
	  * a crown over every squad host's head
	  * your squad panel while you stand in a pad: the member list; as host also Kick
	    buttons, Lock, Fill with AI and START / CANCEL. Hold [G] (LobbyConfig.CursorKey)
	    for a mouse cursor to click them.
	  * the launch countdown, and notices from the server
	Everything hides while you're in a (Studio) test match.
]]

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LobbyFolder = ReplicatedStorage:WaitForChild("Lobby")
local LobbyConfig = require(LobbyFolder:WaitForChild("LobbyConfig"))
local Keybinds = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds"))
local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

local PANEL = Color3.fromRGB(22, 24, 30)
local CARD = Color3.fromRGB(40, 43, 52)
local ACCENT = Color3.fromRGB(255, 150, 60)
local TEAL = Color3.fromRGB(90, 255, 230)
local TEXT = Color3.fromRGB(235, 235, 240)
local MUTED = Color3.fromRGB(150, 155, 165)
local RED = Color3.fromRGB(255, 90, 80)
local GOLD = Color3.fromRGB(255, 210, 70)

local LobbyHud = {}
LobbyHud.__index = LobbyHud

local function make(className: string, props, parent: Instance?)
	local instance = Instance.new(className)
	local writable: any = instance
	for key, value in props do
		writable[key] = value
	end
	instance.Parent = parent
	return instance
end

local function corner(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function members(pad: Instance)
	local ok, list = pcall(function()
		return HttpService:JSONDecode(pad:GetAttribute("Members") or "[]")
	end)
	return if ok and typeof(list) == "table" then list else {}
end

function LobbyHud.new()
	local self = setmetatable({}, LobbyHud)
	local player = Players.LocalPlayer
	self.player = player
	self.signs = {} -- [pad] = { gui, labels }
	self.crowns = {} -- [userId] = BillboardGui

	local gui = make("ScreenGui", {
		Name = "LobbyHud",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 55,
	})
	self.gui = gui
	self.cursor = make("TextButton", { Name = "Cursor", Modal = false, BackgroundTransparency = 1, Text = "", Size = UDim2.fromScale(0, 0) }, gui)

	-- Squad panel (bottom right).
	local panel = make("Frame", {
		Name = "SquadPanel",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -24),
		Size = UDim2.fromOffset(330, 330),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	corner(panel, 10)
	self.panel = panel
	Controls.FitToScreen(panel, 70) -- (phones)
	-- Controller: the Cursor button jumps into the panel; B leaves it. (While you're in it
	-- Controls keeps the Cursor button for the menu, since it's D-pad down by default.)
	Controls.Bind("Lobby_Cursor", { "Cursor" }, Enum.ContextActionPriority.Medium.Value, function(_, state, input)
		if state ~= Enum.UserInputState.Begin or not (input and Keybinds.IsPadKey(input.KeyCode)) then
			return Enum.ContextActionResult.Pass
		end
		if panel.Visible then
			Controls.SelectFirst(panel)
		end
		return Enum.ContextActionResult.Sink
	end)
	ContextActionService:BindActionAtPriority("Lobby_LeavePanel", function(_, state)
		local selected = GuiService.SelectedObject
		if state ~= Enum.UserInputState.Begin or not selected or not selected:IsDescendantOf(panel) then
			return Enum.ContextActionResult.Pass
		end
		Controls.ClearSelection(panel)
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 1000, Enum.KeyCode.ButtonB)
	self.panelTitle = make("TextLabel", {
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = ACCENT,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(1, -32, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	self.panelHint = make("TextLabel", {
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = MUTED,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 36),
		Size = UDim2.new(1, -32, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	self.rows = {}
	for i = 1, LobbyConfig.SquadSize do
		local row = make("Frame", {
			BackgroundColor3 = CARD,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(16, 60 + (i - 1) * 40),
			Size = UDim2.new(1, -32, 0, 34),
		}, panel)
		corner(row, 6)
		local name = make("TextLabel", {
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = TEXT,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(1, -100, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, row)
		local kick = make("TextButton", {
			Text = "KICK",
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = TEXT,
			BackgroundColor3 = RED:Lerp(PANEL, 0.4),
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -6, 0.5, 0),
			Size = UDim2.fromOffset(70, 24),
		}, row)
		corner(kick, 5)
		local entry = { frame = row, name = name, kick = kick, userId = nil }
		kick.Activated:Connect(function()
			if entry.userId then
				self.squadRemote:FireServer("Kick", entry.userId)
			end
		end)
		table.insert(self.rows, entry)
	end
	local function toggle(y: number, label: string, action: string)
		local button = make("TextButton", {
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = TEXT,
			BackgroundColor3 = CARD,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(16, y),
			Size = UDim2.new(0.5, -20, 0, 30),
			Text = label,
		}, panel)
		corner(button, 6)
		button.Activated:Connect(function()
			local pad = self.myPad
			if pad then
				self.squadRemote:FireServer(action, not pad:GetAttribute(action == "Lock" and "Locked" or "FillAI"))
			end
		end)
		return button
	end
	self.lockButton = toggle(226, "LOCK", "Lock")
	self.fillButton = toggle(226, "FILL AI", "FillAI")
	self.fillButton.Position = UDim2.new(0.5, 4, 0, 226)
	self.startButton = make("TextButton", {
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = PANEL,
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 266),
		Size = UDim2.new(1, -32, 0, 48),
		Text = "START",
	}, panel)
	corner(self.startButton, 8)
	self.startButton.Activated:Connect(function()
		local pad = self.myPad
		if pad then
			self.squadRemote:FireServer(if (pad:GetAttribute("CountdownEndsAt") or 0) > 0 then "Cancel" else "Start")
		end
	end)

	-- Countdown + notices.
	self.countdown = make("TextLabel", {
		Font = Enum.Font.GothamBlack,
		TextSize = 44,
		TextColor3 = ACCENT,
		TextStrokeTransparency = 0.4,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.fromOffset(600, 60),
		Visible = false,
	}, gui)
	self.notice = make("TextLabel", {
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextColor3 = TEXT,
		TextStrokeTransparency = 0.4,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 24),
		Size = UDim2.fromOffset(700, 28),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, gui)
	Controls.Hud(self.countdown) -- (bigger, inside the safe area on a TV; so is the panel)
	Controls.Hud(self.notice)
	gui.Parent = player:WaitForChild("PlayerGui")

	local remotes = LobbyFolder:WaitForChild("Remotes")
	self.squadRemote = remotes:WaitForChild("Squad")
	self._connections = {
		remotes:WaitForChild("Notice").OnClientEvent:Connect(function(text)
			self:Notice(text)
		end),
		RunService.RenderStepped:Connect(function()
			self:_update()
		end),
	}

	-- Pad signs.
	task.spawn(function()
		local pads = Workspace:WaitForChild("Lobby"):WaitForChild("Pads")
		for _, pad in pads:GetChildren() do
			self:_sign(pad)
		end
		pads.ChildAdded:Connect(function(pad)
			self:_sign(pad)
		end)
	end)
	return self
end

function LobbyHud:Notice(text: string)
	local label = self.notice
	label.Text = text
	label.TextTransparency = 0
	label.TextStrokeTransparency = 0.4
	self.noticeToken = (self.noticeToken or 0) + 1
	local token = self.noticeToken
	task.delay(3, function()
		if self.noticeToken == token then
			TweenService:Create(label, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function LobbyHud:_sign(pad: Instance)
	local anchor = pad:WaitForChild("SignAnchor", 10)
	if not anchor or self.signs[pad] then
		return
	end
	local gui = make("BillboardGui", {
		Name = "PadSign",
		Adornee = anchor,
		Size = UDim2.new(18, 0, 11, 0),
		AlwaysOnTop = false,
		LightInfluence = 0,
		MaxDistance = 250,
	})
	local frame = make("Frame", {
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	}, gui)
	corner(frame, 12)
	make("UIStroke", { Color = TEAL, Thickness = 2 }, frame)
	local title = make("TextLabel", {
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = TEAL,
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.05, 0.04),
		Size = UDim2.fromScale(0.9, 0.22),
	}, frame)
	local list = make("TextLabel", {
		Font = Enum.Font.GothamBold,
		TextScaled = true,
		TextColor3 = TEXT,
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.05, 0.28),
		Size = UDim2.fromScale(0.9, 0.48),
		TextYAlignment = Enum.TextYAlignment.Top,
	}, frame)
	local status = make("TextLabel", {
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = ACCENT,
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.05, 0.78),
		Size = UDim2.fromScale(0.9, 0.18),
	}, frame)
	gui.Parent = self.gui
	self.signs[pad] = { gui = gui, title = title, list = list, status = status, frame = frame }
end

function LobbyHud:_crown(userId: number, show: boolean)
	local crown = self.crowns[userId]
	local target = Players:GetPlayerByUserId(userId)
	local head = target and target.Character and target.Character:FindFirstChild("Head")
	if not show or not head then
		if crown then
			crown:Destroy()
			self.crowns[userId] = nil
		end
		return
	end
	if crown and crown.Adornee == head then
		return
	end
	if crown then
		crown:Destroy()
	end
	crown = make("BillboardGui", {
		Name = "HostCrown",
		Adornee = head,
		Size = UDim2.new(2.4, 0, 2.4, 0),
		StudsOffsetWorldSpace = Vector3.new(0, 2.6, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
	})
	make("TextLabel", {
		Text = "👑",
		TextScaled = true,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		TextColor3 = GOLD,
	}, crown)
	crown.Parent = self.gui
	self.crowns[userId] = crown
end

function LobbyHud:_update()
	local player = self.player
	local inMatch = player:GetAttribute("InMatch") == true
	self.gui.Enabled = not inMatch
	if inMatch then
		self.cursor.Modal = false
		return
	end
	local serverNow = Workspace:GetServerTimeNow()
	self.myPad = nil
	local hosts = {}
	for pad, sign in self.signs do
		local list = members(pad)
		local hostId = pad:GetAttribute("Host") or 0
		local countdown = pad:GetAttribute("CountdownEndsAt") or 0
		local status = pad:GetAttribute("Status") or "Open"
		local names = {}
		for _, member in list do
			table.insert(names, (if member.id == hostId then "👑 " else "") .. tostring(member.name))
			if member.id == player.UserId then
				self.myPad = pad
			end
		end
		if hostId ~= 0 then
			hosts[hostId] = true
		end
		sign.title.Text = string.format("SQUAD %d  ·  %d/%d", pad:GetAttribute("Index") or 0, #list, LobbyConfig.SquadSize)
		sign.list.Text = if #names > 0 then table.concat(names, "\n") else "Step in to join"
		local statusText, color = "OPEN", TEAL
		if status == "Launching" then
			statusText, color = "LAUNCHING...", ACCENT
		elseif countdown > serverNow then
			statusText, color = string.format("LAUNCHING IN %d", math.ceil(countdown - serverNow)), ACCENT
		elseif #list >= LobbyConfig.SquadSize then
			statusText, color = "FULL", RED
		elseif pad:GetAttribute("Locked") then
			statusText, color = "LOCKED", RED
		end
		sign.status.Text = statusText
		sign.status.TextColor3 = color
	end
	for userId in self.crowns do
		if not hosts[userId] then
			self:_crown(userId, false)
		end
	end
	for userId in hosts do
		self:_crown(userId, true)
	end

	-- Your squad panel.
	local pad = self.myPad
	self.panel.Visible = pad ~= nil
	-- Touch: top right, out of the way of the on-screen buttons.
	local touch = Controls.Device == "Touch"
	self.panel.AnchorPoint = if touch then Vector2.new(1, 0) else Vector2.new(1, 1)
	self.panel.Position = if touch then UDim2.new(1, -12, 0, 52) else Controls.SafePosition(UDim2.new(1, -24, 1, -24))
	local cursorHeld = UserInputService:IsKeyDown(LobbyConfig.CursorKey) and pad ~= nil
	self.cursor.Modal = cursorHeld
	if cursorHeld then
		UserInputService.MouseIconEnabled = true
	end
	if not pad then
		self.countdown.Visible = false
		return
	end
	local list = members(pad)
	local hostId = pad:GetAttribute("Host") or 0
	local isHost = hostId == player.UserId
	self.panelTitle.Text = string.format("SQUAD %d%s", pad:GetAttribute("Index") or 0, if isHost then "  ·  YOU'RE HOST" else "")
	local device = Controls.Device
	self.panelHint.Text = if not isHost
		then "Waiting for the host to start"
		elseif device == "Touch" then "Tap the buttons below"
		elseif device == "Gamepad" then string.format("Press [%s] to use this panel", Keybinds.PadLabel("Cursor"))
		else string.format("Hold [%s] for the cursor", Keybinds.Label("Cursor"))
	for i, row in self.rows do
		local member = list[i]
		row.frame.Visible = member ~= nil
		if member then
			row.userId = member.id
			row.name.Text = (if member.id == hostId then "👑 " else "") .. tostring(member.name)
			row.kick.Visible = isHost and member.id ~= player.UserId
		else
			row.userId = nil
		end
	end
	local countdown = pad:GetAttribute("CountdownEndsAt") or 0
	local counting = countdown > serverNow
	self.lockButton.Visible = isHost
	self.fillButton.Visible = isHost
	self.startButton.Visible = isHost
	self.lockButton.Text = if pad:GetAttribute("Locked") then "LOCKED ✓" else "LOCK"
	self.fillButton.Text = if pad:GetAttribute("FillAI") then "FILL AI ✓" else "FILL AI ✗"
	self.startButton.Text = if counting then "CANCEL" else "START"
	self.startButton.BackgroundColor3 = if counting then RED else ACCENT
	self.countdown.Visible = counting
	if counting then
		self.countdown.Text = string.format("LAUNCHING IN %d", math.ceil(countdown - serverNow))
	end
end

return LobbyHud
