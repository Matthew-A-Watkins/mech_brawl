--[[
	ShopWindow
	Type:     ModuleScript
	Location: ReplicatedStorage > Match > Client > ShopWindow

	The upgrade bay, opened from your base's terminal ([F] at the terminal, prep only).
	One card per part (Defense / Weapon / Movement / Special):
	  * your current pick and its stars, with an UPGRADE button (cost rises per star,
	    max 5 stars)
	  * every other option with a SWITCH button: its price, minus the 50% refund of
	    what you've put into the current pick
	Everything is checked again on the server (Shop). Your mech is refitted in place.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local MatchFolder = ReplicatedStorage:WaitForChild("Match")
local MatchConfig = require(MatchFolder:WaitForChild("MatchConfig"))
local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))
local Kit = ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit")
local MechKit = require(Kit:WaitForChild("MechKit"))
local KitConfig = require(Kit:WaitForChild("KitConfig"))

local PANEL = Color3.fromRGB(22, 24, 30)
local CARD = Color3.fromRGB(36, 39, 48)
local BUTTON = Color3.fromRGB(52, 56, 68)
local ACCENT = Color3.fromRGB(255, 150, 60)
local GOOD = Color3.fromRGB(110, 255, 220)
local TEXT = Color3.fromRGB(235, 235, 240)
local MUTED = Color3.fromRGB(150, 155, 165)
local STAR = Color3.fromRGB(255, 210, 70)

local ShopWindow = {}
ShopWindow.__index = ShopWindow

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

local function stars(count: number): string
	if count <= 0 then
		return "—"
	end
	return string.rep("★", count) .. string.rep("☆", KitConfig.Stars.Max - count)
end

-- deps = { mechCamera = MechCamera? (to free the mouse while piloting),
--          notify = (text) -> ()? (shop messages while the window is shut) }
function ShopWindow.new(deps)
	local self = setmetatable({}, ShopWindow)
	self.mechCamera = deps.mechCamera
	self.notify = deps.notify
	self.open = false
	local player = Players.LocalPlayer
	self.player = player
	local remotes = MatchFolder:WaitForChild("Remotes")
	self.shopRemote = remotes:WaitForChild("Shop")

	local gui = make("ScreenGui", {
		Name = "ShopWindow",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 65,
		Enabled = false,
	})
	self.gui = gui
	make("TextButton", { Name = "Modal", Modal = true, BackgroundTransparency = 1, Text = "", Size = UDim2.fromScale(0, 0) }, gui)
	make("Frame", { BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.5, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0 }, gui)
	local panel = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(980, 560),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, gui)
	corner(panel, 10)
	self.panel = panel
	Controls.FitToScreen(panel) -- (phones)
	make("TextLabel", {
		Text = "UPGRADE BAY",
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = ACCENT,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.fromOffset(400, 30),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	self.bankLabel = make("TextLabel", {
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextColor3 = GOOD,
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -324, 0, 14),
		Size = UDim2.fromOffset(300, 30),
		TextXAlignment = Enum.TextXAlignment.Right,
	}, panel)
	self.message = make("TextLabel", {
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = MUTED,
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 24, 1, -40),
		Size = UDim2.new(1, -200, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	local close = make("TextButton", {
		Text = "CLOSE",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = TEXT,
		BackgroundColor3 = BUTTON,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -14),
		Size = UDim2.fromOffset(140, 36),
	}, panel)
	corner(close, 6)
	close.Activated:Connect(function()
		self:SetOpen(false)
	end)

	self.cards = {}
	local width = (980 - 48 - 3 * 12) / 4
	for i, category in KitConfig.Categories do
		local card = make("Frame", {
			Name = category,
			BackgroundColor3 = CARD,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(24 + (i - 1) * (width + 12), 56),
			Size = UDim2.fromOffset(width, 446),
		}, panel)
		corner(card, 8)
		make("TextLabel", {
			Text = string.upper(category),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = MUTED,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 8),
			Size = UDim2.new(1, -24, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, card)
		local current = make("TextLabel", {
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextColor3 = TEXT,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 28),
			Size = UDim2.new(1, -24, 0, 22),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, card)
		local starLabel = make("TextLabel", {
			Font = Enum.Font.GothamBold,
			TextSize = 18,
			TextColor3 = STAR,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 52),
			Size = UDim2.new(1, -24, 0, 22),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, card)
		local upgrade = make("TextButton", {
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = PANEL,
			BackgroundColor3 = ACCENT,
			AutoButtonColor = true,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(12, 80),
			Size = UDim2.new(1, -24, 0, 38),
		}, card)
		corner(upgrade, 6)
		upgrade.Activated:Connect(function()
			self.shopRemote:FireServer("Upgrade", category)
		end)
		local description = make("TextLabel", {
			Font = Enum.Font.Gotham,
			TextSize = 13,
			TextColor3 = MUTED,
			TextWrapped = true,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(12, 124),
			Size = UDim2.new(1, -24, 0, 70),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		}, card)
		local options = {}
		local y = 200
		for _, option in KitConfig.Options[category] do
			local button = make("TextButton", {
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				TextColor3 = TEXT,
				BackgroundColor3 = BUTTON,
				AutoButtonColor = true,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(12, y),
				Size = UDim2.new(1, -24, 0, 36),
				TextWrapped = true,
			}, card)
			corner(button, 6)
			button.Activated:Connect(function()
				self.shopRemote:FireServer("Buy", category, option.Id)
			end)
			local function describe()
				description.Text = option.Name .. ": " .. option.Description
			end
			button.MouseEnter:Connect(describe)
			button.SelectionGained:Connect(describe) -- (controller)
			options[option.Id] = button
			y += 40
		end
		self.cards[category] = {
			current = current,
			stars = starLabel,
			upgrade = upgrade,
			description = description,
			options = options,
		}
	end
	gui.Parent = player:WaitForChild("PlayerGui")

	self._connections = {
		remotes:WaitForChild("ShopOpen").OnClientEvent:Connect(function()
			self:SetOpen(true)
		end),
		remotes:WaitForChild("ShopResult").OnClientEvent:Connect(function(ok, message)
			self.message.Text = tostring(message)
			self.message.TextColor3 = if ok then GOOD else Color3.fromRGB(255, 120, 100)
			if not self.open and not ok and self.notify then
				self.notify(tostring(message)) -- e.g. "That's not your base"
			end
		end),
		player.AttributeChanged:Connect(function()
			if self.open then
				self:_refresh()
			end
		end),
		RunService.Heartbeat:Connect(function()
			local phase = MatchFolder:GetAttribute("Phase")
			local allowed = phase == "Prep" or (phase == "Battle" and MatchFolder:GetAttribute("TestShopAnyPhase") == true)
			if self.open and not allowed then
				self:SetOpen(false)
			end
		end),
		UserInputService.InputBegan:Connect(function(input, processed)
			if self.open and (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB) then
				self:SetOpen(false)
			end
			-- Testing (Studio): open the upgrade bay anywhere with the shop key.
			local key = MatchConfig.Testing and MatchConfig.Testing.ShopKey
			if not processed and key and input.KeyCode == key and MatchFolder:GetAttribute("TestShopAnywhere") == true then
				local phase = MatchFolder:GetAttribute("Phase")
				if self.open then
					self:SetOpen(false)
				elseif phase == "Prep" or (phase == "Battle" and MatchFolder:GetAttribute("TestShopAnyPhase") == true) then
					self:SetOpen(true)
				end
			end
		end),
	}
	return self
end

function ShopWindow:IsOpen(): boolean
	return self.open
end

function ShopWindow:SetOpen(open: boolean)
	if self.open == open then
		return
	end
	self.open = open
	self.gui.Enabled = open
	if self.mechCamera then
		self.mechCamera:SetMouseFree(open)
	end
	UserInputService.MouseIconEnabled = true
	if open then
		self.message.Text = "Upgrades refit your mech where it stands. Its damage stays."
		self.message.TextColor3 = MUTED
		self:_refresh()
		Controls.SelectFirst(self.panel) -- controller: navigate with the D-pad, A buys, B closes
	else
		Controls.ClearSelection(self.gui)
	end
end

function ShopWindow:_refresh()
	local player = self.player
	local loadout = MechKit.Read(player)
	local banked = player:GetAttribute("Banked") or 0
	self.bankLabel.Text = string.format("BANKED  %d", banked)
	local S = KitConfig.Stars
	for _, category in KitConfig.Categories do
		local card = self.cards[category]
		local id = loadout[category]
		local option = MechKit.Option(category, id)
		local starCount = loadout[category .. "Stars"] or 0
		card.current.Text = if option then option.Name else id
		card.stars.Text = stars(starCount)
		card.description.Text = if option then option.Description else ""

		local cost = if starCount > 0 and starCount < S.Max then S.UpgradeCost[starCount] else nil
		if starCount <= 0 then
			card.upgrade.Text = "BUY A SPECIAL BELOW"
			card.upgrade.BackgroundColor3 = BUTTON
		elseif not cost then
			card.upgrade.Text = "MAXED"
			card.upgrade.BackgroundColor3 = BUTTON
		else
			card.upgrade.Text = string.format("UPGRADE ★  ·  %d", cost)
			card.upgrade.BackgroundColor3 = if banked >= cost then ACCENT else BUTTON
		end

		local refund = math.floor(MechKit.SpentOn(loadout, category) * S.RefundFraction)
		for optionId, button in card.options do
			local opt = MechKit.Option(category, optionId)
			if optionId == id then
				button.Text = opt.Name .. "  ·  EQUIPPED"
				button.BackgroundColor3 = Color3.fromRGB(70, 60, 40)
			else
				local price = (if optionId == KitConfig.Options[category][1].Id then 0 else S.OptionCost[category]) - refund
				local priceText = if price >= 0 then tostring(price) else string.format("+%d back", -price)
				button.Text = string.format("%s  ·  %s", opt.Name, priceText)
				button.BackgroundColor3 = if price <= banked then BUTTON else Color3.fromRGB(40, 40, 46)
			end
		end
	end
end

return ShopWindow
