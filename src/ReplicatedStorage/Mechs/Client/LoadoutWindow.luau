--[[
	LoadoutWindow
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > LoadoutWindow

	Testing window for the mech kit: [L] (KitConfig.Window.Key) opens it, on foot or in
	the mech. One column per category; click an option to pick it (hover shows what it
	does), APPLY sends the kit to the server (SetLoadout). With
	KitConfig.Window.RebuildMechOnApply the server rebuilds your mech right away.

	Later this becomes the in-match upgrade screen (farm resources, spend them).
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(Mechs.Kit:WaitForChild("KitConfig"))
local Controls = require(game:GetService("ReplicatedStorage"):WaitForChild("Settings"):WaitForChild("Controls"))

local ACTION = "Mech_KitWindow"

local PANEL = Color3.fromRGB(22, 24, 30)
local CARD = Color3.fromRGB(40, 43, 52)
local CARD_SELECTED = Color3.fromRGB(255, 150, 60)
local TEXT = Color3.fromRGB(235, 235, 240)
local MUTED = Color3.fromRGB(160, 165, 175)

local LoadoutWindow = {}
LoadoutWindow.__index = LoadoutWindow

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

-- deps = { remote = SetLoadout RemoteEvent, camera = MechCamera }
function LoadoutWindow.new(deps)
	local self = setmetatable({}, LoadoutWindow)
	self.remote = deps.remote
	self.camera = deps.camera
	self.open = false
	self.buttons = {} -- [category][id] = button
	self.pending = MechKit.Read(Players.LocalPlayer)

	local gui = make("ScreenGui", {
		Name = "MechKitWindow",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 60,
		Enabled = false,
	})
	self.gui = gui

	-- A Modal button frees the mouse even in first person.
	make("TextButton", {
		Name = "Modal",
		Modal = true,
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromScale(0, 0),
	}, gui)
	make("Frame", {
		Name = "Dim",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
	}, gui)

	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(900, 470),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, gui)
	corner(panel, 10)
	self.panel = panel
	Controls.FitToScreen(panel) -- (phones)
	make("TextLabel", {
		Text = "MECH KIT  ·  TEST",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = CARD_SELECTED,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.new(1, -48, 0, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	make("TextLabel", {
		Text = string.format("[%s] to close", KitConfig.Window.Key.Name),
		Font = Enum.Font.Gotham,
		TextSize = 14,
		TextColor3 = MUTED,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.new(1, -48, 0, 28),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, panel)

	local columnWidth = (900 - 48 - 3 * 12) / 4
	for i, category in KitConfig.Categories do
		local column = make("Frame", {
			Name = category,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(24 + (i - 1) * (columnWidth + 12), 56),
			Size = UDim2.fromOffset(columnWidth, 300),
		}, panel)
		make("TextLabel", {
			Text = string.upper(category),
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = MUTED,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 22),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, column)
		self.buttons[category] = {}
		for j, option in KitConfig.Options[category] do
			local button = make("TextButton", {
				Name = option.Id,
				Text = option.Name,
				Font = Enum.Font.GothamBold,
				TextSize = 15,
				TextColor3 = TEXT,
				AutoButtonColor = true,
				BackgroundColor3 = CARD,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(0, 28 + (j - 1) * 44),
				Size = UDim2.new(1, 0, 0, 38),
			}, column)
			corner(button, 6)
			button.Activated:Connect(function()
				self.pending[category] = option.Id
				self:_refresh()
				self:_describe(category, option)
			end)
			local function describe()
				self:_describe(category, option)
			end
			button.MouseEnter:Connect(describe)
			button.SelectionGained:Connect(describe) -- (controller)
			self.buttons[category][option.Id] = button
		end
	end

	self.description = make("TextLabel", {
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 15,
		TextColor3 = TEXT,
		TextWrapped = true,
		BackgroundColor3 = CARD,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 340),
		Size = UDim2.new(1, -48 - 180, 0, 106),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, panel)
	corner(self.description, 6)
	make("UIPadding", {
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
		PaddingTop = UDim.new(0, 10),
	}, self.description)

	local apply = make("TextButton", {
		Name = "Apply",
		Text = if KitConfig.Window.RebuildMechOnApply then "APPLY + REBUILD" else "APPLY (NEXT LIFE)",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = PANEL,
		BackgroundColor3 = CARD_SELECTED,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 340),
		Size = UDim2.fromOffset(168, 50),
	}, panel)
	corner(apply, 6)
	apply.Activated:Connect(function()
		self.remote:FireServer(self.pending)
		self:SetOpen(false)
	end)
	local close = make("TextButton", {
		Name = "Close",
		Text = "CLOSE",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = TEXT,
		BackgroundColor3 = CARD,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 396),
		Size = UDim2.fromOffset(168, 50),
	}, panel)
	corner(close, 6)
	close.Activated:Connect(function()
		self:SetOpen(false)
	end)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
	if KitConfig.Window.Enabled and MatchConfig.Mode == "TestArena" then -- in a match, the base shop does this
		ContextActionService:BindActionAtPriority(ACTION, function(_, state)
			if state == Enum.UserInputState.Begin then
				self:SetOpen(not self.open)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, KitConfig.Window.Key)
	end
	return self
end

function LoadoutWindow:_describe(category: string, option)
	self.description.Text = string.format("%s  —  %s\n\n%s", string.upper(category), option.Name, option.Description)
end

function LoadoutWindow:_refresh()
	for category, buttons in self.buttons do
		for id, button in buttons do
			local selected = self.pending[category] == id
			button.BackgroundColor3 = if selected then CARD_SELECTED else CARD
			button.TextColor3 = if selected then PANEL else TEXT
		end
	end
end

function LoadoutWindow:IsOpen(): boolean
	return self.open
end

function LoadoutWindow:SetOpen(open: boolean)
	if open == self.open then
		return
	end
	self.open = open
	if open then
		self.pending = MechKit.Read(Players.LocalPlayer) -- start from what the server has
		self:_refresh()
		local first = KitConfig.Categories[1]
		local option = MechKit.Option(first, self.pending[first])
		if option then
			self:_describe(first, option)
		end
	end
	self.gui.Enabled = open
	self.camera:SetMouseFree(open)
	if open then
		Controls.SelectFirst(self.panel)
	else
		Controls.ClearSelection(self.gui)
	end
	UserInputService.MouseIconEnabled = true
end

return LoadoutWindow
