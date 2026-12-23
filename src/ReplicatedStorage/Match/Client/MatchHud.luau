--[[
	MatchHud
	Type:     ModuleScript
	Location: ReplicatedStorage > Match > Client > MatchHud

	The match on screen:
	  top centre   phase + countdown (PREP / BATTLE / ENDED)
	  top left     scrap carried (lost if you die) and banked (spend it at home)
	  centre       announcements, "+40" pickup / "BANKED" / "DROPPED" popups, warnings
	               before prep ends (MatchConfig.Phases.PrepWarnings) and a big countdown
	               for the last seconds (Phases.Countdown); the timer turns red
	  world        a HOME marker over your base while you're carrying scrap
	  eliminated   "ELIMINATED - spectating", and the camera follows someone still alive
	  hoarders     other pilots with more than Economy.GlowAbove unspent scrap glow; at
	               RevealAt or more you see them through walls (and you're warned when
	               it's you)
	  battle ping  every Ping.Interval s of the battle, a red dot flashes on the chest of
	               every pilot / grunt within Ping.Radius - through walls and mech hulls
	Studio only: F6 skips to the next phase, F7 gives you banked scrap (MatchConfig.Dev).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local MatchFolder = ReplicatedStorage:WaitForChild("Match")
local MatchConfig = require(MatchFolder:WaitForChild("MatchConfig"))
local IN_LOBBY_PLACE = require(ReplicatedStorage:WaitForChild("PlaceRole")) == "Lobby"
local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

local MatchHud = {}
MatchHud.__index = MatchHud

local WHITE = Color3.new(1, 1, 1)
local SCRAP = Color3.fromRGB(150, 255, 230)
local PHASE_COLORS = {
	Waiting = Color3.fromRGB(200, 200, 210),
	Prep = Color3.fromRGB(110, 255, 220),
	Battle = Color3.fromRGB(255, 150, 60),
	Ended = Color3.fromRGB(255, 230, 120),
}
local PHASE_NAMES = { Waiting = "STARTING", Prep = "PREP", Battle = "BATTLE", Ended = "MATCH OVER" }

local function label(props, parent: Instance)
	local l = Instance.new("TextLabel")
	l.Text = "" -- (never show Roblox's default "Label" before the first update)
	l.BackgroundTransparency = 1
	l.TextColor3 = WHITE
	l.Font = Enum.Font.GothamBold
	l.TextStrokeTransparency = 0.5
	local writable: any = l
	for key, value in props do
		writable[key] = value
	end
	l.Parent = parent
	return l
end

function MatchHud.new()
	local self = setmetatable({}, MatchHud)
	local player = Players.LocalPlayer
	self.player = player
	local gui = Instance.new("ScreenGui")
	gui.Name = "MatchHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 50
	self.gui = gui

	self.phaseLabel = label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(300, 22),
		TextSize = 18,
	}, gui)
	self.timerLabel = label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 36),
		Size = UDim2.fromOffset(300, 40),
		TextSize = 36,
		Font = Enum.Font.GothamBlack,
	}, gui)

	-- Scrap readout: bottom-left, stacked above the mech health bars (MechHud). The
	-- top-left belongs to Roblox's menu / chat buttons.
	local scrap = Instance.new("Frame")
	scrap.Name = "Scrap"
	scrap.BackgroundTransparency = 1
	scrap.AnchorPoint = Vector2.new(0, 1)
	scrap.Position = UDim2.new(0, 28, 1, -112)
	scrap.Size = UDim2.fromOffset(420, 70)
	scrap.Parent = gui
	self.carriedLabel = label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(320, 26),
		TextSize = 20,
		TextColor3 = SCRAP,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, scrap)
	self.bankedLabel = label({
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.fromOffset(320, 22),
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, scrap)

	self.banner = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.26, 0),
		Size = UDim2.fromOffset(900, 44),
		TextSize = 30,
		Font = Enum.Font.GothamBlack,
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, gui)
	self.status = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.36, 0),
		Size = UDim2.fromOffset(700, 30),
		TextSize = 24,
		Visible = false,
	}, gui)
	self.countdown = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, 0),
		Size = UDim2.fromOffset(500, 120),
		TextSize = 96,
		Font = Enum.Font.GothamBlack,
		TextColor3 = Color3.fromRGB(255, 150, 60),
		Visible = false,
	}, gui)
	self.countdownCaption = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, -78),
		Size = UDim2.fromOffset(500, 30),
		TextSize = 24,
		Text = "BATTLE IN",
		TextColor3 = Color3.fromRGB(255, 150, 60),
		Visible = false,
	}, gui)
	self.warned = {}
	self.lastCount = nil
	local P = MatchConfig.Phases
	if P.CountdownSound and P.CountdownSound ~= "" then
		local beep = Instance.new("Sound")
		beep.SoundId = P.CountdownSound
		beep.Volume = 0.6
		beep.Parent = gui
		self.beep = beep
	end
	-- Play-again vote (squad matches): PLAY AGAIN / BACK TO LOBBY under the results.
	local vote = Instance.new("Frame")
	vote.Name = "Vote"
	vote.BackgroundTransparency = 1
	vote.AnchorPoint = Vector2.new(0.5, 0)
	vote.Position = UDim2.new(0.5, 0, 0.36, 26)
	vote.Size = UDim2.fromOffset(440, 90)
	vote.Visible = false
	vote.Parent = gui
	Controls.FitToScreen(vote)
	self.voteFrame = vote
	self.voteModal = Instance.new("TextButton")
	self.voteModal.Modal = true
	self.voteModal.BackgroundTransparency = 1
	self.voteModal.Text = ""
	self.voteModal.Size = UDim2.fromScale(0, 0)
	self.voteModal.Parent = vote
	local function voteButton(text: string, x: number, color: Color3, choice: string)
		local button = Instance.new("TextButton")
		button.Text = text
		button.Font = Enum.Font.GothamBlack
		button.TextSize = 18
		button.TextColor3 = Color3.fromRGB(22, 24, 30)
		button.BackgroundColor3 = color
		button.BorderSizePixel = 0
		button.Position = UDim2.fromOffset(x, 0)
		button.Size = UDim2.fromOffset(210, 50)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 8)
		c.Parent = button
		button.Parent = vote
		button.Activated:Connect(function()
			self.voted = choice
			self.voteRemote:FireServer(choice)
		end)
		return button
	end
	self.againButton = voteButton("PLAY AGAIN", 0, Color3.fromRGB(110, 255, 220), "Again")
	voteButton("BACK TO LOBBY", 230, Color3.fromRGB(255, 150, 60), "Lobby")
	self.voteStatus = label({
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 22),
		TextSize = 15,
	}, vote)

	self.popups = Instance.new("Frame")
	self.popups.BackgroundTransparency = 1
	self.popups.AnchorPoint = Vector2.new(0.5, 0)
	self.popups.Position = UDim2.new(0.5, 0, 0.62, 0)
	self.popups.Size = UDim2.fromOffset(300, 120)
	self.popups.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")

	-- HOME marker over your base.
	local marker = Instance.new("BillboardGui")
	marker.Name = "HomeMarker"
	marker.AlwaysOnTop = true
	marker.Size = UDim2.fromOffset(140, 40)
	marker.StudsOffset = Vector3.new(0, 24, 0)
	marker.Enabled = false
	label({ Text = "HOME ▼", TextSize = 22, Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBlack }, marker)
	marker.Parent = gui
	self.homeMarker = marker

	-- Hoarder glow (client-side highlights on other pilots / their mechs).
	self.highlights = {} -- [model] = Highlight
	self.highlightTimer = 0
	self.effectsFolder = Instance.new("Folder")
	self.effectsFolder.Name = "MatchHighlights"
	self.effectsFolder.Parent = Workspace.CurrentCamera
	self.hoardLabel = label({
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(0, 50),
		Size = UDim2.fromOffset(420, 20),
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(255, 210, 80),
		Visible = false,
	}, scrap)
	self.pingLabel = label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 80),
		Size = UDim2.fromOffset(300, 22),
		TextSize = 18,
		Text = "♥ PING",
		TextColor3 = Color3.fromRGB(180, 30, 30),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, gui)
	Controls.Hud(gui) -- (bigger, inside the safe area on a TV)

	local remotes = MatchFolder:WaitForChild("Remotes")
	self.devRemote = remotes:WaitForChild("Dev")
	self.voteRemote = remotes:WaitForChild("Vote")
	self._connections = {
		remotes:WaitForChild("Announce").OnClientEvent:Connect(function(text, color)
			self:Announce(text, color)
		end),
		remotes:WaitForChild("Scrap").OnClientEvent:Connect(function(amount, kind)
			self:Popup(amount, kind)
		end),
		remotes:WaitForChild("Ping").OnClientEvent:Connect(function()
			self:Ping()
		end),
		RunService.RenderStepped:Connect(function()
			self:_update()
		end),
		UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not RunService:IsStudio() or not MatchConfig.Dev.StudioShortcuts then
				return
			end
			if input.KeyCode == Enum.KeyCode.F6 then
				self.devRemote:FireServer("Skip")
			elseif input.KeyCode == Enum.KeyCode.F7 then
				self.devRemote:FireServer("Scrap")
			end
		end),
	}
	return self
end

function MatchHud:Announce(text: string, color: Color3?)
	local banner = self.banner
	banner.Text = text
	banner.TextColor3 = color or WHITE
	banner.TextTransparency = 0
	banner.TextStrokeTransparency = 0.4
	self.bannerToken = (self.bannerToken or 0) + 1
	local token = self.bannerToken
	task.delay(3.5, function()
		if self.bannerToken == token then
			TweenService:Create(banner, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function MatchHud:Popup(amount: number, kind: string)
	local text, color
	if kind == "Banked" then
		text, color = string.format("BANKED +%d", amount), Color3.fromRGB(120, 255, 140)
	elseif kind == "Dropped" then
		text, color = string.format("DROPPED %d SCRAP", amount), Color3.fromRGB(255, 110, 90)
	else
		text, color = string.format("+%d", amount), SCRAP
	end
	local popup = label({
		Text = text,
		TextColor3 = color,
		TextSize = 22,
		Font = Enum.Font.GothamBlack,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 60),
		Size = UDim2.fromOffset(300, 26),
	}, self.popups)
	TweenService:Create(popup, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0, 0),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	task.delay(1.2, function()
		popup:Destroy()
	end)
end

local function formatTime(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

-- Someone still in the match to watch: a live mech first, then a character.
local function spectateSubject(): Instance?
	local mechs = Workspace:FindFirstChild("Mechs")
	for _, mech in (if mechs then mechs:GetChildren() else {}) do
		if mech:GetAttribute("PilotId") ~= 0 and not mech:GetAttribute("Destroyed") then
			return mech:FindFirstChildOfClass("Humanoid")
		end
	end
	for _, other in Players:GetPlayers() do
		local humanoid = other.Character and other.Character:FindFirstChildOfClass("Humanoid")
		if other ~= Players.LocalPlayer and humanoid and humanoid.Health > 0 then
			return humanoid
		end
	end
	local bots = Workspace:FindFirstChild("Bots")
	for _, bot in (if bots then bots:GetChildren() else {}) do
		local humanoid = bot:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then
			return humanoid
		end
	end
	return nil
end

-- Warnings as prep runs out, then a big countdown into the battle.
function MatchHud:_prepWarnings(phase: string, endsAt: number, remaining: number)
	local P = MatchConfig.Phases
	local counting = phase == "Prep" and remaining <= P.Countdown and remaining > 0
	if phase == "Prep" then
		if remaining <= 30 then
			-- Timer pulses red for the last 30 seconds.
			local pulse = (math.sin(os.clock() * 8) + 1) / 2
			self.timerLabel.TextColor3 = Color3.fromRGB(255, 70, 60):Lerp(WHITE, pulse * 0.35)
		end
		for _, at in P.PrepWarnings do
			local key = endsAt .. ":" .. at
			if remaining <= at and remaining > at - 2 and not self.warned[key] then
				self.warned[key] = true
				local text = if at >= 60
					then string.format("BATTLE IN %d MINUTE%s - get your scrap home!", at // 60, if at >= 120 then "S" else "")
					else string.format("BATTLE IN %d SECONDS - get your scrap home!", at)
				self:Announce(text, Color3.fromRGB(255, 150, 60))
				if self.beep then
					self.beep:Play()
				end
			end
		end
	end
	self.countdown.Visible = counting
	self.countdownCaption.Visible = counting
	if counting then
		local count = math.ceil(remaining)
		self.countdown.Text = tostring(count)
		local within = 1 - (count - remaining) -- 1 -> 0 through each second
		self.countdown.TextSize = 96 + 40 * math.max(0, within - 0.7) / 0.3
		self.countdown.TextTransparency = 0.15 + 0.6 * (1 - within)
		if count ~= self.lastCount then
			self.lastCount = count
			if self.beep then
				self.beep.PlaybackSpeed = if count <= 3 then 1.25 else 1
				self.beep:Play()
			end
		end
	else
		self.lastCount = nil
	end
end

--------------------------------------------------------------------------------
-- Battle ping
--------------------------------------------------------------------------------
local function chest(model: Model): BasePart?
	local part = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso") or model:FindFirstChild("HumanoidRootPart")
	return if part and part:IsA("BasePart") then part else nil
end

-- Every living pilot and grunt that isn't you: { model }.
local function pingTargets(): { Model }
	local list = {}
	local me = Players.LocalPlayer.Character
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if character and character ~= me and humanoid and humanoid.Health > 0 then
			table.insert(list, character)
		end
	end
	for _, name in { "Bots", "Creeps" } do
		local f = Workspace:FindFirstChild(name)
		for _, model in (if f then f:GetChildren() else {}) do
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			if model:IsA("Model") and humanoid and humanoid.Health > 0 then
				table.insert(list, model)
			end
		end
	end
	return list
end

-- One heartbeat-sensor blip on a body: a dark red core with two pulse rings ("lub-dub").
-- Sized in studs, so it shrinks with distance like the body it's on.
function MatchHud:_pingBlip(part: BasePart, duration: number)
	local blip = Instance.new("BillboardGui")
	blip.Name = "PingBlip"
	blip.Adornee = part
	blip.AlwaysOnTop = true -- through walls and mech hulls
	blip.LightInfluence = 0
	blip.Size = UDim2.new(3.2, 0, 3.2, 0) -- studs, not pixels
	blip.MaxDistance = math.huge

	local core = Instance.new("Frame")
	core.AnchorPoint = Vector2.new(0.5, 0.5)
	core.Position = UDim2.fromScale(0.5, 0.5)
	core.Size = UDim2.fromScale(0.36, 0.36)
	core.BackgroundColor3 = Color3.fromRGB(130, 8, 8)
	core.BorderSizePixel = 0
	local coreCorner = Instance.new("UICorner")
	coreCorner.CornerRadius = UDim.new(0.5, 0)
	coreCorner.Parent = core
	local coreGlow = Instance.new("UIStroke")
	coreGlow.Color = Color3.fromRGB(210, 30, 30)
	coreGlow.Thickness = 1.5
	coreGlow.Parent = core
	core.Parent = blip

	local function ring(delay: number)
		local r = Instance.new("Frame")
		r.AnchorPoint = Vector2.new(0.5, 0.5)
		r.Position = UDim2.fromScale(0.5, 0.5)
		r.Size = UDim2.fromScale(0.36, 0.36)
		r.BackgroundTransparency = 1
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = r
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(170, 20, 20)
		stroke.Thickness = 2
		stroke.Transparency = 1
		stroke.Parent = r
		r.Parent = blip
		task.delay(delay, function()
			stroke.Transparency = 0.1
			local info = TweenInfo.new(duration * 0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			TweenService:Create(r, info, { Size = UDim2.fromScale(1, 1) }):Play()
			TweenService:Create(stroke, info, { Transparency = 1 }):Play()
		end)
	end
	ring(0)
	ring(duration * 0.25)
	blip.Parent = self.gui

	-- The core thumps with each beat, then fades.
	local thump = TweenInfo.new(duration * 0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true)
	TweenService:Create(core, thump, { Size = UDim2.fromScale(0.5, 0.5) }):Play()
	task.delay(duration * 0.25, function()
		TweenService:Create(core, thump, { Size = UDim2.fromScale(0.46, 0.46) }):Play()
	end)
	task.delay(duration * 0.65, function()
		local fade = TweenInfo.new(duration * 0.35)
		TweenService:Create(core, fade, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(coreGlow, fade, { Transparency = 1 }):Play()
	end)
	task.delay(duration + 0.05, function()
		blip:Destroy()
	end)
end

function MatchHud:Ping()
	local P = MatchConfig.Ping
	-- Measure from you (or the mech you're in - your character is inside it).
	local me = Players.LocalPlayer.Character
	local root = me and me:FindFirstChild("HumanoidRootPart")
	local origin = if root and root:IsA("BasePart") then root.Position else Workspace.CurrentCamera.CFrame.Position
	for _, model in pingTargets() do
		local part = chest(model)
		if part and (part.Position - origin).Magnitude <= P.Radius then
			self:_pingBlip(part, P.Duration)
		end
	end
	local pingLabel = self.pingLabel
	pingLabel.TextTransparency = 0
	pingLabel.TextStrokeTransparency = 0.5
	TweenService:Create(pingLabel, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
end

--------------------------------------------------------------------------------
-- Hoarders
--------------------------------------------------------------------------------
-- The model to light up for a pilot: their mech if they're in one, else them.
local function shownModel(character: Model): Model
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat and seat:GetAttribute("MechSeat") then
		local node: Instance? = seat
		while node and node ~= Workspace do
			if node:IsA("Model") and node:GetAttribute("IsMech") then
				return node
			end
			node = node.Parent
		end
	end
	return character
end

function MatchHud:_updateHoarders()
	local E = MatchConfig.Economy
	local wanted = {}
	local function consider(character: Model?, unspent: number)
		if not character or unspent <= E.GlowAbove then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end
		wanted[shownModel(character)] = unspent >= E.RevealAt
	end
	for _, other in Players:GetPlayers() do
		if other ~= Players.LocalPlayer then
			consider(other.Character, other:GetAttribute("Unspent") or 0)
		end
	end
	local bots = Workspace:FindFirstChild("Bots")
	for _, bot in (if bots then bots:GetChildren() else {}) do
		if bot:IsA("Model") then
			consider(bot, bot:GetAttribute("Unspent") or 0)
		end
	end
	for model, highlight in self.highlights do
		if wanted[model] == nil or not model.Parent then
			highlight:Destroy()
			self.highlights[model] = nil
		end
	end
	for model, reveal in wanted do
		local highlight = self.highlights[model]
		if not highlight then
			highlight = Instance.new("Highlight")
			highlight.Adornee = model
			highlight.FillColor = Color3.fromRGB(255, 200, 60)
			highlight.OutlineColor = Color3.fromRGB(255, 230, 120)
			highlight.Parent = self.effectsFolder
			self.highlights[model] = highlight
		end
		highlight.DepthMode = if reveal then Enum.HighlightDepthMode.AlwaysOnTop else Enum.HighlightDepthMode.Occluded
		highlight.FillTransparency = if reveal then 0.55 else 0.7
		highlight.OutlineTransparency = if reveal then 0 else 0.3
	end

	-- Warn about yourself.
	local mine = Players.LocalPlayer:GetAttribute("Unspent") or 0
	self.hoardLabel.Visible = mine > E.GlowAbove
	self.hoardLabel.Text = if mine >= E.RevealAt
		then string.format("⚠ %d UNSPENT - everyone sees you through walls", mine)
		else string.format("⚠ %d UNSPENT - you're glowing", mine)
end

function MatchHud:_update()
	local phase = MatchFolder:GetAttribute("Phase") or "Waiting"
	-- Nothing to show while no match runs (Studio lobby) or you're not in it.
	local hidden = phase == "Idle" or (IN_LOBBY_PLACE and not self.player:GetAttribute("InMatch"))
	self.gui.Enabled = not hidden
	if hidden then
		self.voteModal.Modal = false
		return
	end
	-- The vote.
	local canVote = phase == "Ended" and MatchFolder:GetAttribute("CanVote") == true
	self.voteFrame.Visible = canVote
	self.voteModal.Modal = canVote
	-- Controller: put the selection on PLAY AGAIN when the vote appears.
	if canVote and not self.voteShown then
		task.defer(Controls.SelectFirst, self.voteFrame)
	elseif not canVote and self.voteShown then
		Controls.ClearSelection(self.voteFrame)
	end
	self.voteShown = canVote
	if canVote then
		self.voteStatus.Text = string.format(
			"%d / %d want to play again%s",
			MatchFolder:GetAttribute("VotesAgain") or 0,
			MatchFolder:GetAttribute("VotesNeeded") or 0,
			if self.voted == "Again" then "  ·  you're in" else ""
		)
	else
		self.voted = nil
	end
	local endsAt = MatchFolder:GetAttribute("PhaseEndsAt") or 0
	local clock = os.clock()
	if clock >= self.highlightTimer then
		self.highlightTimer = clock + 0.25
		self:_updateHoarders()
	end
	self.phaseLabel.Text = PHASE_NAMES[phase] or phase
	self.phaseLabel.TextColor3 = PHASE_COLORS[phase] or WHITE
	local remaining = endsAt - Workspace:GetServerTimeNow()
	self.timerLabel.Text = formatTime(remaining)
	self.timerLabel.TextColor3 = PHASE_COLORS[phase] or WHITE
	self:_prepWarnings(phase, endsAt, remaining)

	local player = self.player
	local slot = player:GetAttribute("Slot")
	local carried = player:GetAttribute("Carried") or 0
	self.carriedLabel.Visible = slot ~= nil
	self.bankedLabel.Visible = slot ~= nil
	self.carriedLabel.Text = string.format("CARRYING  %d", carried)
	self.bankedLabel.Text = string.format("BANKED  %d   ·   bring scrap home, spend it at your terminal", player:GetAttribute("Banked") or 0)

	-- HOME marker while carrying.
	local pad = nil
	if slot then
		local map = Workspace:FindFirstChild("MatchMap")
		local base = map and map:FindFirstChild("Bases") and map.Bases:FindFirstChild("Base" .. slot)
		pad = base and base:FindFirstChild("Pad")
	end
	self.homeMarker.Adornee = pad
	self.homeMarker.Enabled = pad ~= nil and carried > 0 and phase == "Prep"

	-- Status line: eliminated / spectating / winner.
	local eliminated = player:GetAttribute("Eliminated") == true
	if phase == "Ended" then
		self.status.Visible = true
		self.status.Text = string.format("%s WINS - next match soon", string.upper(MatchFolder:GetAttribute("Winner") or "?"))
	elseif eliminated and phase ~= "Waiting" then
		self.status.Visible = true
		self.status.Text = if slot then "ELIMINATED - spectating" else "SPECTATING - you'll join the next match"
	else
		self.status.Visible = false
	end

	-- Spectate camera.
	local character = player.Character
	local alive = character and character:FindFirstChildOfClass("Humanoid") and character:FindFirstChildOfClass("Humanoid").Health > 0
	local camera = Workspace.CurrentCamera
	if eliminated and not alive and phase ~= "Waiting" then
		if not self.spectating then
			self.spectating = true
			self.savedCameraMode = player.CameraMode
		end
		local subject = spectateSubject()
		if subject and camera.CameraSubject ~= subject then
			player.CameraMode = Enum.CameraMode.Classic
			camera.CameraType = Enum.CameraType.Custom
			camera.CameraSubject = subject
		end
	elseif self.spectating and alive then
		self.spectating = false
		player.CameraMode = self.savedCameraMode or Enum.CameraMode.LockFirstPerson
	end
end

return MatchHud
