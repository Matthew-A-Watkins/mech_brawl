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

	self.carriedLabel = label({
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.fromOffset(320, 26),
		TextSize = 20,
		TextColor3 = SCRAP,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, gui)
	self.bankedLabel = label({
		Position = UDim2.fromOffset(24, 44),
		Size = UDim2.fromOffset(320, 22),
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, gui)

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

	local remotes = MatchFolder:WaitForChild("Remotes")
	self.devRemote = remotes:WaitForChild("Dev")
	self._connections = {
		remotes:WaitForChild("Announce").OnClientEvent:Connect(function(text, color)
			self:Announce(text, color)
		end),
		remotes:WaitForChild("Scrap").OnClientEvent:Connect(function(amount, kind)
			self:Popup(amount, kind)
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

function MatchHud:_update()
	local phase = MatchFolder:GetAttribute("Phase") or "Waiting"
	local endsAt = MatchFolder:GetAttribute("PhaseEndsAt") or 0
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
