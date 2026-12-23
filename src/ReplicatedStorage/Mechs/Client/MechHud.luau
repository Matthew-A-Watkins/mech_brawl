--[[
	MechHud
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechHud

	Pilot HUD while in a mech (crosshair, hit markers and weapon name come from the
	shared WeaponHud):
	  bottom-left   : mech health + cockpit shield bars
	  bottom-centre : dash meter - 3 segments, partial fill while refilling, amber while
	                  the jets are burning it
	  under crosshair: minigun spin-up
	  bottom-right  : minigun heat bar ("OVERHEATED" while locked) and punch readiness
	  right         : kit panel - special (name, cooldown), right-click (secondary gun
	                  heat / readiness, barrier health, parry), EMP stun banner
	  bottom        : "HOLD E - EJECT" with a progress bar while held
	Plus a "[E] BOARD MECH" prompt when you're on foot next to your mech.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MechKit = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("MechKit"))
local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

-- "[E]" style hint for an action's current key (settings menu binds).
local function hint(id: string): string
	return Controls.Hint(id) -- "[E] " (keyboard), "[Y] " (controller), "" (touch)
end

local MechHud = {}
MechHud.__index = MechHud

local WHITE = Color3.new(1, 1, 1)
local HEALTH = Color3.fromRGB(255, 170, 70)
local HEALTH_LOW = Color3.fromRGB(255, 70, 70)
local SHIELD = Color3.fromRGB(110, 220, 255)
local DASH = Color3.fromRGB(90, 255, 230)
local JETS = Color3.fromRGB(255, 150, 60)
local BACK = Color3.fromRGB(25, 25, 30)
local HEAT_COOL = Color3.fromRGB(255, 200, 120)
local HEAT_HOT = Color3.fromRGB(255, 60, 40)
local BLADE_COLOR = Color3.fromRGB(200, 240, 255)

local function frame(props, parent: Instance?)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	local writable: any = f
	for key, value in props do
		writable[key] = value
	end
	f.Parent = parent
	return f
end

local function label(props, parent: Instance?)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextColor3 = WHITE
	l.Font = Enum.Font.GothamBold
	l.TextStrokeTransparency = 0.6
	local writable: any = l
	for key, value in props do
		writable[key] = value
	end
	l.Parent = parent
	return l
end

local function bar(parent: Instance, position: UDim2, size: UDim2, color: Color3)
	local back = frame({ Position = position, Size = size, BackgroundColor3 = BACK, BackgroundTransparency = 0.2 }, parent)
	local fill = frame({ Size = UDim2.fromScale(1, 1), BackgroundColor3 = color }, back)
	return back, fill
end

function MechHud.new(config)
	local self = setmetatable({}, MechHud)
	self.config = config
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "MechHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 45
	gui.Enabled = false
	self.gui = gui

	-- Health / shield (bottom-left)
	local status = frame({
		Name = "Status",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 28, 1, -28),
		Size = UDim2.fromOffset(300, 70),
		BackgroundTransparency = 1,
	}, gui)
	label({ Text = "MECH", TextSize = 16, TextColor3 = JETS, Size = UDim2.new(1, 0, 0, 18), TextXAlignment = Enum.TextXAlignment.Left }, status)
	self.shieldFill = select(2, bar(status, UDim2.fromOffset(0, 24), UDim2.new(1, 0, 0, 8), SHIELD))
	self.healthFill = select(2, bar(status, UDim2.fromOffset(0, 38), UDim2.new(1, 0, 0, 14), HEALTH))
	self.hullWarning = label({
		Text = "",
		TextSize = 24,
		Font = Enum.Font.GothamBlack,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 100),
		Size = UDim2.fromOffset(420, 30),
		Visible = false,
	}, gui)
	self.healthText = label({
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 0, 16),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, status)

	-- Dash meter (bottom-centre)
	local dash = frame({
		Name = "Dash",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -40),
		Size = UDim2.fromOffset(240, 34),
		BackgroundTransparency = 1,
	}, gui)
	self.dashLabel = label({ Text = "DASH · JETS", TextSize = 13, Size = UDim2.new(1, 0, 0, 14) }, dash)
	self.dashFrame = dash
	self.dashSegments = {}
	self.dashBacks = {}
	self:SetDashCharges(config.Dash.Charges)

	-- Minigun spin (under the crosshair)
	self.spinBack, self.spinFill = bar(gui, UDim2.new(0.5, -30, 0.5, 26), UDim2.fromOffset(60, 3), Color3.fromRGB(255, 80, 70))

	-- Minigun heat + punch (bottom-right, above the eject hint)
	local gun = frame({
		Name = "Gun",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -28, 1, -52),
		Size = UDim2.fromOffset(220, 52),
		BackgroundTransparency = 1,
	}, gui)
	Controls.Dock(gun) -- (moves up above the touch buttons on phones / tablets)
	self.heatLabel = label({
		Text = "HEAT",
		TextSize = 13,
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, gun)
	self.heatBack, self.heatFill = bar(gun, UDim2.fromOffset(0, 18), UDim2.new(1, 0, 0, 10), HEAT_COOL)
	self.punchLabel = label({
		Text = "[F] PUNCH",
		TextSize = 13,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, gun)
	self.blink = 0

	-- Kit panel (right side, above the gun panel)
	local kit = frame({
		Name = "Kit",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -28, 1, -116),
		Size = UDim2.fromOffset(220, 92),
		BackgroundTransparency = 1,
	}, gui)
	Controls.Dock(kit) -- (moves up above the touch buttons on phones / tablets)
	self.specialLabel = label({
		Text = "",
		TextSize = 14,
		Size = UDim2.new(1, 0, 0, 16),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, kit)
	self.specialBack, self.specialFill = bar(kit, UDim2.fromOffset(0, 19), UDim2.new(1, 0, 0, 8), DASH)
	self.rightLabel = label({
		Text = "",
		TextSize = 13,
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, kit)
	self.rightBack, self.rightFill = bar(kit, UDim2.fromOffset(0, 58), UDim2.new(1, 0, 0, 8), SHIELD)
	self.stunLabel = label({
		Text = "SYSTEMS STUNNED",
		TextSize = 22,
		TextColor3 = SHIELD,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, -70),
		Size = UDim2.fromOffset(320, 28),
		Visible = false,
	}, gui)
	self.chargeBack, self.chargeFill = bar(gui, UDim2.new(0.5, -60, 0.5, 34), UDim2.fromOffset(120, 4), Color3.fromRGB(255, 80, 200))
	self.chargeBack.Visible = false

	-- Eject (bottom)
	self.ejectHint = label({
		Text = "HOLD E — EJECT",
		TextSize = 13,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -28, 1, -28),
		Size = UDim2.fromOffset(200, 16),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTransparency = 0.3,
	}, gui)
	Controls.Dock(self.ejectHint)
	-- Key hints follow the device you're using and your binds.
	local function redrawHints()
		if self.lastKit then
			self:SetKit(self.lastKit[1], self.lastKit[2])
		end
	end
	Controls.DeviceChanged:Connect(redrawHints)
	require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds")).Changed:Connect(redrawHints)
	self.ejectBack, self.ejectFill = bar(gui, UDim2.new(0.5, -90, 1, -90), UDim2.fromOffset(180, 6), JETS)
	self.ejectBack.Visible = false
	Controls.Hud(gui) -- (bigger, inside the safe area on a TV)

	gui.Parent = playerGui

	-- Board prompt (separate so it shows while on foot)
	local promptGui = Instance.new("ScreenGui")
	promptGui.Name = "MechBoardPrompt"
	promptGui.ResetOnSpawn = false
	promptGui.IgnoreGuiInset = true
	promptGui.Enabled = false
	label({
		Text = "[E]  BOARD MECH",
		TextSize = 22,
		TextColor3 = DASH,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 60),
		Size = UDim2.fromOffset(300, 30),
	}, promptGui)
	Controls.Hud(promptGui)
	promptGui.Parent = playerGui
	self.promptGui = promptGui
	return self
end

-- The dash meter has one segment per charge (the kit can change how many).
function MechHud:SetDashCharges(charges: number)
	if #self.dashSegments == charges then
		return
	end
	for _, back in self.dashBacks do
		back:Destroy()
	end
	table.clear(self.dashSegments)
	table.clear(self.dashBacks)
	local gap = 6
	local width = (240 - gap * (charges - 1)) / charges
	for i = 1, charges do
		local back, fill = bar(self.dashFrame, UDim2.fromOffset((i - 1) * (width + gap), 18), UDim2.fromOffset(width, 12), DASH)
		table.insert(self.dashBacks, back)
		table.insert(self.dashSegments, fill)
	end
end

-- Labels for this mech's kit.
function MechHud:SetKit(loadout, mounts)
	self.lastKit = { loadout, mounts } -- (redrawn when the device or binds change)
	self.loadout = loadout
	self.mounts = mounts
	local option = MechKit.Option("Special", loadout.Special)
	self.specialName = if option then option.Name else loadout.Special
	self.specialLabel.Visible = loadout.Special ~= "None"
	self.specialBack.Visible = loadout.Special ~= "None"
	local right = mounts.RightClick
	self.rightLabel.Visible = right ~= nil
	self.rightBack.Visible = right ~= nil
	-- The heat bar belongs to the left-click gun (minigun / beam); the others have none.
	local hasHeat = mounts.Primary == "MechMinigun" or mounts.Primary == "MechBeam"
	self.heatLabel.Visible = hasHeat
	self.heatBack.Visible = hasHeat
	self.punchLabel.Text = if mounts.Punch then hint("Punch") .. "PUNCH" else hint("Parry") .. "PARRY"
	local useKey = Controls.Label("Use")
	self.ejectHint.Text = if useKey == "" then "HOLD EJECT TO LEAVE" else "HOLD " .. useKey .. " — EJECT"
end

--[[
	info = { primary, secondary, sword, specialReady (0..1), specialRemaining (s),
	         charging (s or nil), stunned }
]]
function MechHud:UpdateKit(info)
	local loadout, mounts = self.loadout, self.mounts
	if not loadout then
		return
	end
	-- Special
	if loadout.Special ~= "None" then
		local ready = info.specialReady >= 1
		self.specialFill.Size = UDim2.fromScale(math.clamp(info.specialReady, 0, 1), 1)
		self.specialFill.BackgroundColor3 = if ready then DASH else Color3.fromRGB(120, 120, 130)
		self.specialLabel.Text = if ready
			then hint("Special") .. string.upper(self.specialName)
			else string.format("%s  %.1fs", string.upper(self.specialName), info.specialRemaining)
		self.specialLabel.TextTransparency = if ready then 0 else 0.35
	end

	-- Right click
	local right = mounts.RightClick
	if right == "Secondary" and info.secondary then
		local gun = info.secondary
		if gun.def.Heat then
			self.rightFill.Size = UDim2.fromScale(math.clamp(gun.heat, 0, 1), 1)
			self.rightFill.BackgroundColor3 = if gun.overheated then HEAT_HOT else HEAT_COOL
			self.rightLabel.Text = if gun.overheated then "OVERHEATED" else hint("Aim") .. gun.def.DisplayName
		else
			self.rightFill.Size = UDim2.fromScale(gun:GetReady(), 1)
			self.rightFill.BackgroundColor3 = HEAT_COOL
			self.rightLabel.Text = hint("Aim") .. gun.def.DisplayName
		end
	elseif right == "Barrier" then
		local mech = info.primary and info.primary.mech
		local health = if mech then mech:GetAttribute("BarrierHealth") or 0 else 0
		local max = if mech then mech:GetAttribute("BarrierMax") or 1 else 1
		local locked = mech and (mech:GetAttribute("BarrierLockUntil") or 0) > workspace:GetServerTimeNow()
		self.rightFill.Size = UDim2.fromScale(math.clamp(health / math.max(max, 1), 0, 1), 1)
		self.rightFill.BackgroundColor3 = if locked then HEALTH_LOW else SHIELD
		self.rightLabel.Text = if locked
			then "BARRIER BROKEN"
			elseif mech and mech:GetAttribute("BarrierUp") then "BARRIER UP"
			else hint("Aim") .. "BARRIER"
	elseif right == "Parry" and info.sword then
		self.rightFill.Size = UDim2.fromScale(info.sword:GetReady(), 1)
		self.rightFill.BackgroundColor3 = BLADE_COLOR
		self.rightLabel.Text = hint("Aim") .. "PARRY"
	end
	if mounts.ParryKeys and info.sword then
		self.punchLabel.TextTransparency = if info.sword:GetReady() >= 1 then 0 else 0.65
	end

	-- Laser charge + stun
	self.chargeBack.Visible = info.charging ~= nil
	if info.charging then
		self.chargeFill.Size = UDim2.fromScale(math.clamp(info.charging / 1, 0, 1), 1)
	end
	self.stunLabel.Visible = info.stunned
end

function MechHud:SetVisible(visible: boolean)
	self.gui.Enabled = visible
end

function MechHud:SetBoardPrompt(visible: boolean, text: string?)
	if self.promptGui.Enabled ~= visible then
		self.promptGui.Enabled = visible
	end
	local prompt = self.promptGui:FindFirstChildOfClass("TextLabel")
	if prompt and text and prompt.Text ~= text then
		prompt.Text = text
	end
end

-- Called every frame while piloting. `gun` = the left-click weapon (spin, heat, overheated);
-- `punchReady` = 0..1 punch cooldown progress.
function MechHud:Update(mech: Model, controller, gun, ejectProgress: number, punchReady: number, dt: number)
	local spin = gun.spin
	local health = mech:GetAttribute("Health") or 0
	local maxHealth = math.max(mech:GetAttribute("MaxHealth") or 1, 1)
	local shield = mech:GetAttribute("Shield") or 0
	local maxShield = math.max(mech:GetAttribute("MaxShield") or 1, 1)
	local healthFrac = math.clamp(health / maxHealth, 0, 1)
	self.healthFill.Size = UDim2.fromScale(healthFrac, 1)
	-- Hull warnings (matching the sparks / smoke everyone else sees).
	local critical = healthFrac <= (self.config.MechAnimation.SmokeBelow or 0.25)
	local damaged = healthFrac <= (self.config.MechAnimation.SparkBelow or 0.5)
	local pulse = (math.sin(os.clock() * (if critical then 10 else 5)) + 1) / 2
	self.hullWarning.Visible = damaged and health > 0
	self.hullWarning.Text = if critical then "⚠ HULL CRITICAL" else "HULL DAMAGED"
	self.hullWarning.TextColor3 = if critical then HEALTH_LOW else HEALTH
	self.hullWarning.TextTransparency = if critical then pulse * 0.6 else 0.2 + pulse * 0.4
	self.healthFill.BackgroundColor3 = if critical then HEALTH_LOW:Lerp(WHITE, pulse * 0.5)
		elseif healthFrac < 0.3 then HEALTH_LOW
		else HEALTH
	self.shieldFill.Size = UDim2.fromScale(math.clamp(shield / maxShield, 0, 1), 1)
	self.healthText.Text = string.format("%d / %d   SHIELD %d", math.floor(health + 0.5), maxHealth, math.floor(shield + 0.5))

	local energy = controller:GetDashCharges()
	local color = if controller.jetting then JETS else DASH
	for i, fill in self.dashSegments do
		local amount = math.clamp(energy - (i - 1), 0, 1)
		fill.Size = UDim2.fromScale(amount, 1)
		fill.BackgroundColor3 = color
		fill.BackgroundTransparency = if amount < 1 then 0.45 else 0
	end
	self.dashLabel.TextColor3 = color

	self.spinFill.Size = UDim2.fromScale(math.clamp(spin, 0, 1), 1)
	self.spinBack.Visible = spin > 0.01

	local heat = math.clamp(gun.heat, 0, 1)
	self.heatFill.Size = UDim2.fromScale(heat, 1)
	if gun.overheated then
		self.blink = (self.blink + dt * 6) % 2
		local on = self.blink < 1
		self.heatFill.BackgroundColor3 = HEAT_HOT
		self.heatLabel.Text = "OVERHEATED"
		self.heatLabel.TextColor3 = if on then HEAT_HOT else WHITE
	else
		self.blink = 0
		self.heatFill.BackgroundColor3 = HEAT_COOL:Lerp(HEAT_HOT, math.clamp((heat - 0.5) * 2, 0, 1))
		self.heatLabel.Text = "HEAT"
		self.heatLabel.TextColor3 = WHITE
	end
	if not (self.mounts and self.mounts.ParryKeys) then
		self.punchLabel.TextTransparency = if punchReady >= 1 then 0 else 0.65
	end

	self.ejectBack.Visible = ejectProgress > 0
	self.ejectFill.Size = UDim2.fromScale(math.clamp(ejectProgress, 0, 1), 1)
end

function MechHud:Destroy()
	self.gui:Destroy()
	self.promptGui:Destroy()
end

return MechHud
