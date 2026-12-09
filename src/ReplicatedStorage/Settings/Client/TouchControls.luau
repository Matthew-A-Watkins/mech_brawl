--[[
	TouchControls
	Type:     ModuleScript
	Location: ReplicatedStorage > Settings > Client > TouchControls

	On-screen controls for phones and tablets (shown while the last input was touch).
	The movement system turns Roblox's default touch controls off (they'd fight it), so
	this replaces them, and drives the same actions as keys and controllers (Controls).

	  Left side     a floating joystick: put your thumb down anywhere on the left half
	                and drag. Push it all the way to sprint.
	  Right side    buttons, swapped for what you're doing:
	                  on foot   FIRE, AIM, JUMP, CROUCH, DASH, RELOAD, SWAP weapon,
	                            BOARD (only next to a mech you can board)
	                  in a mech FIRE, ALT (right hand), JETS, CROUCH, DASH, SPECIAL,
	                            PUNCH / PARRY, EJECT (hold)
	                  lobby     JUMP, CROUCH, DASH
	  Anywhere else drag to look (Roblox's camera on foot; the mech camera reads it from
	                Controls.ConsumeLook).

	Buttons are held: touching one presses the action, lifting releases it, so holds
	(fire, aim, crouch-slide, rocket lock, eject) work like keys.

	Controls.Dock(frame) moves bottom-right HUD panels up out of the way of the buttons
	while touch is active.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Settings = ReplicatedStorage:WaitForChild("Settings")
local Controls = require(Settings:WaitForChild("Controls"))

local IN_LOBBY = require(ReplicatedStorage:WaitForChild("PlaceRole")) == "Lobby"

local TouchControls = {}
TouchControls.__index = TouchControls

local STICK_RADIUS = 60 -- Drag this far for full speed.
local CLUSTER_HEIGHT = 300 -- How much room the buttons take at the bottom right (unscaled).

local FILL = Color3.fromRGB(22, 24, 30)
local EDGE = Color3.fromRGB(235, 235, 240)
local HOT = Color3.fromRGB(255, 150, 60)
local MECH = Color3.fromRGB(110, 255, 220)

-- Layout: centre offsets from the bottom-right corner, diameter, and when it shows.
-- show: "foot" (on foot in a match), "mech", "both" (foot + mech), "all" (+ lobby).
local BUTTONS = {
	{ id = "Fire", text = "FIRE", x = -110, y = -112, size = 108, show = "both", color = HOT },
	{ id = "Jump", text = "JUMP", mechText = "JETS", x = -232, y = -64, size = 78, show = "all" },
	{ id = "Aim", text = "AIM", mechText = "ALT", x = -60, y = -236, size = 64, show = "both" },
	{ id = "Crouch", text = "CROUCH", x = -258, y = -158, size = 62, show = "all" },
	{ id = "Dash", text = "DASH", x = -214, y = -240, size = 62, show = "all" },
	{ id = "Reload", text = "RELOAD", x = -136, y = -248, size = 56, show = "foot" },
	{ id = "NextWeapon", text = "SWAP", x = -320, y = -70, size = 56, show = "foot" },
	{ id = "Use", text = "BOARD", mechText = "EJECT", x = -320, y = -250, size = 62, show = "board", color = MECH },
	{ id = "Special", text = "SPECIAL", x = -136, y = -248, size = 62, show = "mech", color = MECH },
	{ id = "Punch", text = "PUNCH", x = -320, y = -70, size = 62, show = "mech" },
}

local function make(className: string, props, parent: Instance?)
	local instance = Instance.new(className)
	local writable: any = instance
	for key, value in props do
		writable[key] = value
	end
	instance.Parent = parent
	return instance
end

local function circle(parent: Instance)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, parent)
end

-- Piloting a mech?
local function piloting(): boolean
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	return seat ~= nil and seat:GetAttribute("MechSeat") == true
end

function TouchControls.new()
	local self = setmetatable({}, TouchControls)
	self.buttons = {} -- { def, frame, label, touches = { [InputObject] = true } }
	self.stickTouch = nil
	self.stickOrigin = Vector2.zero
	self.mode = nil

	local gui = make("ScreenGui", {
		Name = "TouchControls",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 40,
		Enabled = false,
	})
	self.gui = gui
	self.scale = make("UIScale", { Scale = 1 }, gui)

	-- Joystick zone: the left half, below the top bar.
	local zone = make("Frame", {
		Name = "StickZone",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, 0.3),
		Size = UDim2.fromScale(0.45, 0.7),
		Active = true,
	}, gui)
	self.zone = zone
	self.stickBase = make("Frame", {
		Name = "StickBase",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(STICK_RADIUS * 2 + 20, STICK_RADIUS * 2 + 20),
		BackgroundColor3 = FILL,
		BackgroundTransparency = 0.55,
		Visible = false,
	}, gui)
	circle(self.stickBase)
	make("UIStroke", { Color = EDGE, Transparency = 0.5, Thickness = 2 }, self.stickBase)
	self.stickKnob = make("Frame", {
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(56, 56),
		BackgroundColor3 = EDGE,
		BackgroundTransparency = 0.35,
		Visible = false,
	}, gui)
	circle(self.stickKnob)

	zone.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch and not self.stickTouch then
			self.stickTouch = input
			Controls.ClaimTouch(input, true)
			self.stickOrigin = Vector2.new(input.Position.X, input.Position.Y)
			self:_drawStick(self.stickOrigin)
		end
	end)

	-- Buttons.
	for _, def in BUTTONS do
		local frame = make("TextButton", {
			Name = def.id,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, def.x, 1, def.y),
			Size = UDim2.fromOffset(def.size, def.size),
			BackgroundColor3 = FILL,
			BackgroundTransparency = 0.4,
			AutoButtonColor = false,
			Text = "",
			Visible = false,
		}, gui) :: TextButton
		circle(frame)
		local stroke = make("UIStroke", { Color = def.color or EDGE, Transparency = 0.35, Thickness = 2 }, frame)
		local label = make("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Font = Enum.Font.GothamBlack,
			TextSize = math.clamp(math.floor(def.size / 5), 10, 18),
			TextColor3 = def.color or EDGE,
			Text = def.text,
		}, frame)
		local button = { def = def, frame = frame, label = label, stroke = stroke, touches = {} }
		frame.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.Touch or button.touches[input] then
				return
			end
			Controls.ClaimTouch(input, true)
			local wasDown = next(button.touches) ~= nil
			button.touches[input] = true
			if not wasDown then
				self:_press(button, true)
			end
		end)
		table.insert(self.buttons, button)
	end

	-- Touch tracking (moves and lifts can happen off the button / zone).
	UserInputService.TouchMoved:Connect(function(input)
		if input == self.stickTouch then
			self:_moveStick(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		if input == self.stickTouch then
			self.stickTouch = nil
			Controls.SetTouchMove(Vector2.zero)
			self.stickBase.Visible = false
			self.stickKnob.Visible = false
		end
		for _, button in self.buttons do
			if button.touches[input] then
				button.touches[input] = nil
				if next(button.touches) == nil then
					self:_press(button, false)
				end
			end
		end
	end)

	Controls.DeviceChanged:Connect(function()
		self:_refreshVisible()
	end)
	Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		self:_rescale()
	end)
	RunService.Heartbeat:Connect(function()
		if self.gui.Enabled then
			self:_refreshMode()
		end
	end)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	self:_rescale()
	self:_refreshVisible()
	return self
end

function TouchControls:_rescale()
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	-- Phones (short side ~360-430) get slightly smaller buttons; tablets full size.
	local short = math.min(viewport.X, viewport.Y)
	self.scale.Scale = math.clamp(short / 520, 0.72, 1.15)
	TouchControls.Inset = math.floor(CLUSTER_HEIGHT * self.scale.Scale)
	Controls.SetDockInset(if self.gui.Enabled then TouchControls.Inset else 0)
end

function TouchControls:_refreshVisible()
	local on = Controls.Device == "Touch"
	if self.gui.Enabled ~= on then
		self.gui.Enabled = on
		if not on then
			self:_releaseAll()
		end
	end
	Controls.SetDockInset(if on then TouchControls.Inset or 0 else 0)
	self:_refreshMode()
end

function TouchControls:_releaseAll()
	for _, button in self.buttons do
		if next(button.touches) ~= nil then
			table.clear(button.touches)
			self:_press(button, false)
		end
	end
	self.stickTouch = nil
	Controls.SetTouchMove(Vector2.zero)
	self.stickBase.Visible = false
	self.stickKnob.Visible = false
end

-- Which buttons show: lobby / on foot / in a mech (and BOARD only next to a mech).
function TouchControls:_refreshMode()
	local player = Players.LocalPlayer
	local inMech = piloting()
	local inLobby = IN_LOBBY and not player:GetAttribute("InMatch")
	local canBoard = player:GetAttribute("CanBoard") == true
	local mode = (if inLobby then "lobby" elseif inMech then "mech" else "foot") .. (if canBoard then "+board" else "")
	if mode == self.mode then
		return
	end
	self.mode = mode
	for _, button in self.buttons do
		local show = button.def.show
		local visible
		if inLobby then
			visible = show == "all"
		elseif show == "board" then
			visible = inMech or canBoard
		elseif inMech then
			visible = show == "mech" or show == "both" or show == "all"
		else
			visible = show == "foot" or show == "both" or show == "all"
		end
		if not visible and next(button.touches) ~= nil then
			table.clear(button.touches)
			self:_press(button, false)
		end
		button.frame.Visible = visible
		button.label.Text = if inMech and button.def.mechText then button.def.mechText else button.def.text
	end
end

function TouchControls:_press(button, down: boolean)
	button.frame.BackgroundTransparency = if down then 0.1 else 0.4
	button.stroke.Transparency = if down then 0 else 0.35
	local id = button.def.id
	if id == "Punch" and piloting() then
		-- Sword + Barrier kits parry instead (MechClient ignores whichever doesn't apply).
		Controls.Press("Parry", down)
	end
	Controls.Press(id, down)
end

function TouchControls:_drawStick(knob: Vector2)
	-- Touch positions are measured below the top bar; this ScreenGui ignores the inset.
	local inset = GuiService:GetGuiInset()
	local s = self.scale.Scale
	self.stickBase.Position = UDim2.fromOffset((self.stickOrigin.X + inset.X) / s, (self.stickOrigin.Y + inset.Y) / s)
	self.stickKnob.Position = UDim2.fromOffset((knob.X + inset.X) / s, (knob.Y + inset.Y) / s)
	self.stickBase.Visible = true
	self.stickKnob.Visible = true
end

function TouchControls:_moveStick(position: Vector2)
	local offset = position - self.stickOrigin
	local radius = STICK_RADIUS * self.scale.Scale
	if offset.Magnitude > radius then
		offset = offset.Unit * radius
	end
	self:_drawStick(self.stickOrigin + offset)
	-- Screen Y grows downward; forward is up.
	Controls.SetTouchMove(Vector2.new(offset.X / radius, -offset.Y / radius))
end

return TouchControls
