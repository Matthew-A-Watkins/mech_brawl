--[[
	WeaponHud
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > Client > WeaponHud

	Crosshair (gap = the real spread cone), hit markers, ammo counter, reload bar and the
	full-screen sniper scope overlay.
	Built in code. The crosshair gap is computed from the actual spread angle and the
	current FOV, so what you see is exactly where bullets can go.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

local WeaponHud = {}
WeaponHud.__index = WeaponHud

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

function WeaponHud.new(config)
	local self = setmetatable({}, WeaponHud)
	local H = config.Hud
	self.config = config
	self.spread = 0
	self.hitTimer = 0

	local gui = Instance.new("ScreenGui")
	gui.Name = "WeaponHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true -- true screen centre = camera centre
	gui.DisplayOrder = 50
	gui.Enabled = false
	self.gui = gui

	-- SCOPE OVERLAY (sniper). Built from plain frames - see _layoutScope.
	self.scope = frame({
		Name = "Scope",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 1,
	}, gui)
	self.scopeViewport = nil

	-- CROSSHAIR
	local center = frame({
		Name = "Crosshair",
		ZIndex = 2,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
	}, gui)
	self.dot = frame({
		Name = "Dot",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(H.CrosshairThickness, H.CrosshairThickness),
		BackgroundColor3 = H.CrosshairColor,
	}, center)
	self.lines = {}
	for _, dir in { Vector2.new(0, -1), Vector2.new(0, 1), Vector2.new(-1, 0), Vector2.new(1, 0) } do
		local vertical = dir.X == 0
		local line = frame({
			Name = "Line",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = if vertical
				then UDim2.fromOffset(H.CrosshairThickness, H.CrosshairLength)
				else UDim2.fromOffset(H.CrosshairLength, H.CrosshairThickness),
			BackgroundColor3 = H.CrosshairColor,
		}, center)
		table.insert(self.lines, { frame = line, dir = dir })
	end

	-- HIT MARKER: four short diagonal ticks
	self.hitMarker = frame({
		Name = "HitMarker",
		ZIndex = 3,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	self.hitTicks = {}
	for _, angle in { 45, 135, 225, 315 } do
		local r = math.rad(angle)
		local tick = frame({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(math.cos(r) * 11, math.sin(r) * 11),
			Size = UDim2.fromOffset(8, 2),
			Rotation = angle,
			BackgroundColor3 = H.HitMarkerColor,
		}, self.hitMarker)
		table.insert(self.hitTicks, tick)
	end

	-- AMMO PANEL (bottom right)
	local panel = frame({
		Name = "Ammo",
		ZIndex = 2,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -28, 1, -28),
		Size = UDim2.fromOffset(220, 74),
		BackgroundTransparency = 1,
	}, gui)
	Controls.Dock(panel) -- (moves up above the touch buttons on phones / tablets)
	Controls.Hud(panel) -- (bigger, inside the safe area on a TV; the crosshair stays as is)
	self.panel = panel

	local function text(name: string, props)
		local label = Instance.new("TextLabel")
		label.Name = name
		label.BackgroundTransparency = 1
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextStrokeTransparency = 0.6
		label.Font = Enum.Font.GothamBold
		label.TextXAlignment = Enum.TextXAlignment.Right
		local writable: any = label
		for key, value in props do
			writable[key] = value
		end
		label.Parent = panel
		return label
	end
	self.weaponLabel = text("Weapon", {
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 18),
		TextSize = 16,
		TextColor3 = H.AccentColor,
	})
	self.ammoLabel = text("Count", {
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 38,
		RichText = true,
	})
	local barBack = frame({
		Name = "ReloadBar",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.new(0, 120, 0, 4),
		BackgroundColor3 = Color3.fromRGB(40, 40, 40),
		Visible = false,
	}, panel)
	self.reloadBack = barBack
	self.reloadFill = frame({
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = H.AccentColor,
	}, barBack)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	self._connection = RunService.RenderStepped:Connect(function(dt)
		self:_update(dt)
	end)
	return self
end

function WeaponHud:SetVisible(visible: boolean)
	self.gui.Enabled = visible
end

-- showAmmo defaults to isGun; pass false for guns without ammo (e.g. the mech minigun).
function WeaponHud:SetWeapon(name: string, isGun: boolean, showAmmo: boolean?)
	self.weaponLabel.Text = string.upper(name)
	self.ammoLabel.Visible = isGun and showAmmo ~= false
	self.isGun = isGun
	for _, line in self.lines do
		line.frame.Visible = isGun
	end
	self:SetReload(nil)
end

function WeaponHud:SetAmmo(current: number, magazine: number)
	local color = if current == 0 then "#FF5A5A" elseif current <= magazine // 4 then "#FFB040" else "#FFFFFF"
	self.ammoLabel.Text = string.format('<font color="%s">%d</font> <font size="22" color="#AAAAAA">/ ∞</font>', color, current)
end

function WeaponHud:SetReload(progress: number?)
	self.reloadBack.Visible = progress ~= nil
	if progress then
		self.reloadFill.Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1)
	end
end

--[[
	Black scope mask with a circular window, crosshair lines and a centre dot. Roblox UI
	can't cut holes, so: four bars cover everything outside the circle's bounding square,
	and a ring of overlapping rotated blocks rounds off the square's corners.
]]
function WeaponHud:_layoutScope(viewport: Vector2)
	local scope = self.scope
	scope:ClearAllChildren()
	self.scopeViewport = viewport

	local black = Color3.new(0, 0, 0)
	local cx, cy = viewport.X / 2, viewport.Y / 2
	local r = math.floor(viewport.Y * 0.46)
	local function block(position: Vector2, size: Vector2, props)
		local f = frame({
			Position = UDim2.fromOffset(position.X, position.Y),
			Size = UDim2.fromOffset(size.X, size.Y),
			BackgroundColor3 = black,
			ZIndex = 1,
		}, scope)
		if props then
			local writable: any = f
			for key, value in props do
				writable[key] = value
			end
		end
		return f
	end

	-- Outside the bounding square.
	block(Vector2.new(0, 0), Vector2.new(viewport.X, cy - r))
	block(Vector2.new(0, cy + r), Vector2.new(viewport.X, viewport.Y - (cy + r)))
	block(Vector2.new(0, cy - r), Vector2.new(cx - r, 2 * r))
	block(Vector2.new(cx + r, cy - r), Vector2.new(viewport.X - (cx + r), 2 * r))

	-- Corners of the square: radial blocks from the circle's edge outward.
	local count = 72
	local width = (2 * math.pi * r / count) * 1.6 -- overlap so no gaps out to the corners
	local length = r * 0.45 -- reaches the square's corners (r * sqrt(2))
	for i = 0, count - 1 do
		local angle = i / count * 2 * math.pi
		local distance = r + length / 2
		block(
			Vector2.new(cx + math.cos(angle) * distance, cy + math.sin(angle) * distance),
			Vector2.new(width, length),
			{ AnchorPoint = Vector2.new(0.5, 0.5), Rotation = math.deg(angle) + 90 }
		)
	end

	-- Soft inner edge.
	local edge = frame({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(cx, cy),
		Size = UDim2.fromOffset(2 * r, 2 * r),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, scope)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = edge
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 10
	stroke.Transparency = 0.2
	stroke.Color = black
	stroke.Parent = edge

	-- Reticle: thin lines across the glass, a heavier post below, a glowing centre dot.
	block(Vector2.new(cx - r, cy - 0.5), Vector2.new(2 * r, 1), { BackgroundTransparency = 0.15 })
	block(Vector2.new(cx - 0.5, cy - r), Vector2.new(1, r), { BackgroundTransparency = 0.15 })
	block(Vector2.new(cx - 2, cy + r * 0.08), Vector2.new(4, r * 0.92), { BackgroundTransparency = 0.1 })
	block(Vector2.new(cx - 2, cy - 2), Vector2.new(4, 4), {
		BackgroundColor3 = self.config.Hud.AccentColor,
	})
end

function WeaponHud:SetScope(visible: boolean)
	if visible then
		local camera = Workspace.CurrentCamera
		local viewport = if camera then camera.ViewportSize else Vector2.new(1920, 1080)
		if self.scopeViewport ~= viewport then
			self:_layoutScope(viewport)
		end
	end
	self.scope.Visible = visible
end

-- Fades the crosshair out while aiming down sights (the sight's reticle takes over).
function WeaponHud:SetAimAlpha(alpha: number)
	local transparency = math.clamp(alpha, 0, 1)
	self.dot.BackgroundTransparency = transparency
	for _, line in self.lines do
		line.frame.BackgroundTransparency = transparency
	end
end

function WeaponHud:SetSpread(degrees: number)
	self.spread = degrees
end

function WeaponHud:ShowHit(headshot: boolean, killed: boolean)
	local H = self.config.Hud
	local color = if killed then H.KillColor elseif headshot then H.HeadshotColor else H.HitMarkerColor
	for _, tick in self.hitTicks do
		tick.BackgroundColor3 = color
		tick.BackgroundTransparency = 0
	end
	self.hitMarker.Visible = true
	self.hitTimer = H.HitMarkerTime * (if killed then 2 else 1)
end

function WeaponHud:_update(dt: number)
	if not self.gui.Enabled then
		return
	end
	local H = self.config.Hud
	local camera = Workspace.CurrentCamera

	if self.scope.Visible and camera and camera.ViewportSize ~= self.scopeViewport then
		self:_layoutScope(camera.ViewportSize)
	end

	-- Crosshair gap: project the spread cone onto the screen.
	if camera and self.isGun then
		local halfHeight = camera.ViewportSize.Y / 2
		local gap = math.tan(math.rad(self.spread)) / math.tan(math.rad(camera.FieldOfView / 2)) * halfHeight
		gap += H.CrosshairMinGap + H.CrosshairLength / 2
		for _, line in self.lines do
			line.frame.Position = UDim2.fromOffset(line.dir.X * gap, line.dir.Y * gap)
		end
	end

	if self.hitTimer > 0 then
		self.hitTimer -= dt
		local fade = math.clamp(1 - self.hitTimer / H.HitMarkerTime, 0, 1)
		for _, tick in self.hitTicks do
			tick.BackgroundTransparency = fade * fade
		end
		if self.hitTimer <= 0 then
			self.hitMarker.Visible = false
		end
	end
end

function WeaponHud:Destroy()
	self._connection:Disconnect()
	self.gui:Destroy()
end

return WeaponHud
