--[[
	MatchServer
	Type:     Script
	Location: ServerScriptService > Match > MatchServer

	Runs matches (MatchConfig; only when MatchConfig.Mode == "Match"):

	  WAITING -> PREP (5 min) -> BATTLE (5 min) -> ENDED -> next match

	  * 4 slots, one per base. Players take free slots; AI opponents fill the rest (and
	    hand their slot to a player who joins during prep).
	  * Every slot gets a mech parked in its base at the start. It's yours for the whole
	    match: no repairs (except Repair Drones), and if it's destroyed it's gone.
	  * PREP: pilots revive at their base. Farm scrap (Economy), bring it home to bank
	    it, spend it at your base's terminal (Shop; refits your mech in place).
	  * BATTLE: the shop closes, base turrets stand down (MatchConfig.Turret), and a
	    pilot who dies is ELIMINATED (their mech goes too). Last pilot standing wins;
	    at time-out the survivor whose mech has the most health left wins.
	  * Dying drops all the scrap you carry.

	State for clients: attributes on ReplicatedStorage.Match (Phase, PhaseEndsAt,
	Winner) and on each player (Slot, Carried, Banked, Eliminated, Kit*).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local MatchFolder = ReplicatedStorage:WaitForChild("Match")
local MatchConfig = require(MatchFolder:WaitForChild("MatchConfig"))
if MatchConfig.Mode ~= "Match" then
	return
end

local MechKit = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("MechKit"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local SpeedSanity = require(ServerScriptService:WaitForChild("Movement"):WaitForChild("SpeedSanity"))
local MechService = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechService"))
local MechRemotes = require(ServerScriptService.Mechs:WaitForChild("MechRemotes"))
local MapBuilder = require(script.Parent:WaitForChild("MapBuilder"))
local MatchRemotes = require(script.Parent:WaitForChild("MatchRemotes"))
local Economy = require(script.Parent:WaitForChild("Economy"))
local Shop = require(script.Parent:WaitForChild("Shop"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))
local Turrets = require(script.Parent:WaitForChild("Turrets"))
local Creeps = require(script.Parent:WaitForChild("Creeps"))
local Bots = require(script.Parent:WaitForChild("Bots"))

local P = MatchConfig.Phases
local E = MatchConfig.Economy

Players.CharacterAutoLoads = false

local participants: { [number]: any } = {} -- [slot] = participant
local layout = nil
local phase = "Waiting"
local phaseEndsAt = 0
local round = 0

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function now(): number
	return Workspace:GetServerTimeNow()
end

local function ownerId(p): number
	return if p.player then p.player.UserId else -p.slot
end

local function participantOf(player: Player)
	for _, p in participants do
		if p.player == player then
			return p
		end
	end
	return nil
end

local function pilotModel(p): Model?
	if p.player then
		return p.player.Character
	end
	return p.bot and p.bot.character
end

local function pilotHumanoid(p): Humanoid?
	local model = pilotModel(p)
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 then humanoid else nil
end

local function pilotRoot(p): BasePart?
	local humanoid = pilotHumanoid(p)
	local root = humanoid and humanoid.Parent:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function mechOf(p): Model?
	return MechService.Of(ownerId(p))
end

-- Is the pilot in their mech right now?
local function piloting(p): boolean
	local mech = mechOf(p)
	return mech ~= nil and mech:GetAttribute("PilotId") == ownerId(p)
end

local function inBase(p, position: Vector3): boolean
	local base = layout and layout.bases[p.slot]
	if not base then
		return false
	end
	local flat = Vector3.new(position.X - base.center.X, 0, position.Z - base.center.Z)
	return flat.Magnitude <= MatchConfig.Map.BaseRadius + 6
end

-- Where the participant is (their mech if piloting, else their pilot).
local function position(p): Vector3?
	if piloting(p) then
		local mech = mechOf(p)
		return mech and mech.PrimaryPart and mech.PrimaryPart.Position
	end
	local root = pilotRoot(p)
	return root and root.Position
end

local function sync(p)
	local player = p.player
	if player then
		player:SetAttribute("Slot", p.slot)
		player:SetAttribute("Carried", math.floor(p.carried + 0.5))
		player:SetAttribute("Banked", math.floor(p.banked + 0.5))
		player:SetAttribute("Eliminated", p.eliminated)
		MechKit.Write(player, p.loadout)
	end
	local base = layout and layout.bases[p.slot]
	if base then
		base.folder:SetAttribute("OwnerName", p.name)
		base.folder:SetAttribute("Eliminated", p.eliminated)
	end
end
Economy.OnChanged = sync

local function announce(text: string, color: Color3?)
	MatchRemotes.Announce:FireAllClients(text, color)
end

local function setPhase(name: string, duration: number)
	phase = name
	phaseEndsAt = now() + duration
	MatchFolder:SetAttribute("Phase", name)
	MatchFolder:SetAttribute("PhaseEndsAt", phaseEndsAt)
end

local function newParticipant(slot: number, player: Player?)
	local p = {
		slot = slot,
		player = player,
		bot = nil,
		name = if player then player.DisplayName else MatchConfig.Bots.Names[slot] or ("Bot " .. slot),
		carried = 0,
		banked = 0,
		loadout = MechKit.Default(),
		eliminated = false,
	}
	participants[slot] = p
	return p
end

--------------------------------------------------------------------------------
-- The API the AI opponents, turrets and creeps use
--------------------------------------------------------------------------------
local api = {}
function api.Phase(): string
	return phase
end
function api.PhaseRemaining(): number
	return phaseEndsAt - now()
end
function api.Layout()
	return layout
end
function api.Participants()
	return participants
end
api.OwnerId = ownerId
api.MechOf = mechOf
api.InBase = inBase
api.PilotRoot = pilotRoot
api.PilotModel = pilotModel
api.Piloting = piloting
function api.Purchase(p, action, category, optionId)
	return api._purchase(p, action, category, optionId)
end

-- Everything hostile things can shoot at: { model, position, ownerSlot, isMech }.
function api.Targets()
	local list = {}
	for _, p in participants do
		if not p.eliminated then
			local mech = mechOf(p)
			if mech and mech.PrimaryPart and not mech:GetAttribute("Destroyed") then
				local hull = mech:FindFirstChild("Hull")
				table.insert(list, {
					model = mech,
					position = if hull and hull:IsA("BasePart") then hull.Position else mech.PrimaryPart.Position,
					ownerSlot = p.slot,
					isMech = true,
				})
			end
			local humanoid = pilotHumanoid(p)
			local root = pilotRoot(p)
			if humanoid and root and not humanoid.SeatPart then
				table.insert(list, { model = humanoid.Parent, position = root.Position, ownerSlot = p.slot, isMech = false })
			end
		end
	end
	return list
end

-- Turrets are on in prep (and in battle only if configured).
function api.TurretsActive(): boolean
	return phase == "Prep" or (phase == "Battle" and MatchConfig.Turret.ActiveInBattle)
end

--------------------------------------------------------------------------------
-- Pilots: spawning, dying, elimination
--------------------------------------------------------------------------------
local endMatch -- forward

local function checkWin()
	if phase ~= "Battle" then
		return
	end
	local alive = {}
	for _, p in participants do
		if not p.eliminated then
			table.insert(alive, p)
		end
	end
	if #alive <= 1 then
		endMatch(alive[1])
	end
end

local function eliminate(p, reason: string?)
	if p.eliminated then
		return
	end
	p.eliminated = true
	local mech = mechOf(p)
	if mech then
		MechService.Destroy(mech, true)
	end
	if p.bot then
		p.bot:Destroy()
		p.bot = nil
	end
	sync(p)
	announce(string.format("%s %s", p.name, reason or "was eliminated"), Color3.fromRGB(255, 120, 90))
	checkWin()
end

local function spawnPilot(p)
	if p.eliminated or not layout then
		return
	end
	if p.player then
		p.player:LoadCharacter()
	elseif p.bot then
		p.bot:Spawn(layout.bases[p.slot].spawn)
	end
end

local function onPilotDied(p, where: Vector3?)
	if where then
		Economy.DropCarried(p, where)
	else
		p.carried = 0
		sync(p)
	end
	if phase == "Battle" then
		eliminate(p)
	elseif phase == "Prep" then
		task.delay(P.PrepRespawnDelay, function()
			if participants[p.slot] == p and phase == "Prep" then
				spawnPilot(p)
			end
		end)
	end
end
api.OnPilotDied = onPilotDied

local function onCharacter(player: Player, character: Model)
	local p = participantOf(player)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	if not humanoid or not root then
		return
	end
	if p and layout then
		while not character:IsDescendantOf(Workspace) do
			character.AncestryChanged:Wait()
		end
		SpeedSanity.Teleport(player, layout.bases[p.slot].spawn)
	end
	humanoid.Died:Connect(function()
		local current = participantOf(player)
		if current then
			onPilotDied(current, root.Position)
		end
	end)
end

--------------------------------------------------------------------------------
-- Shop
--------------------------------------------------------------------------------
function api._purchase(p, action, category, optionId)
	if phase ~= "Prep" then
		return false, "The shop is closed"
	end
	if not mechOf(p) then
		return false, "Your mech was destroyed - nothing to upgrade"
	end
	local where = position(p)
	if not where or not inBase(p, where) then
		return false, "Return to your base to upgrade"
	end
	local ok, message, loadout = Shop.Purchase(p, action, category, optionId)
	if ok then
		sync(p)
		local mech = mechOf(p)
		if mech then
			MechService.Refit(mech, loadout)
		end
	end
	return ok, message
end

local lastShop: { [Player]: number } = {}
MatchRemotes.Shop.OnServerEvent:Connect(function(player: Player, action, category, optionId)
	local p = participantOf(player)
	if not p or p.eliminated then
		return
	end
	local t = os.clock()
	if lastShop[player] and t - lastShop[player] < 0.25 then
		return
	end
	lastShop[player] = t
	local ok, message = api._purchase(p, action, category, optionId)
	MatchRemotes.ShopResult:FireClient(player, ok, message)
end)

local function hookTerminal(base)
	local prompt = base.terminal:FindFirstChild("ShopPrompt")
	if not prompt then
		return
	end
	prompt.Triggered:Connect(function(player: Player)
		local p = participantOf(player)
		if not p or p.slot ~= base.index then
			MatchRemotes.ShopResult:FireClient(player, false, "That's not your base")
		elseif phase ~= "Prep" then
			MatchRemotes.ShopResult:FireClient(player, false, "Upgrades are only during prep")
		else
			MatchRemotes.ShopOpen:FireClient(player)
		end
	end)
end

--------------------------------------------------------------------------------
-- Match flow
--------------------------------------------------------------------------------
local function cleanup()
	Turrets.Stop()
	Creeps.Stop()
	Projectiles.Clear()
	Economy.Stop()
	for _, p in participants do
		if p.bot then
			p.bot:Destroy()
			p.bot = nil
		end
	end
	for _, mech in MechService.Folder:GetChildren() do
		if mech:IsA("Model") then
			MechService.Destroy(mech, false)
		end
	end
	table.clear(participants)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("Slot", nil)
		player:SetAttribute("Eliminated", nil)
	end
end

local function startMatch()
	round += 1
	layout = MapBuilder.Build()
	for _, base in layout.bases do
		hookTerminal(base)
	end

	-- Players first (in join order), then AI in the empty slots.
	local slot = 0
	for _, player in Players:GetPlayers() do
		if slot < MatchConfig.Slots then
			slot += 1
			newParticipant(slot, player)
		end
	end
	for s = 1, MatchConfig.Slots do
		if not participants[s] and MatchConfig.Bots.Enabled then
			local p = newParticipant(s, nil)
			p.bot = Bots.Create(p, api)
		end
	end

	for _, p in participants do
		local base = layout.bases[p.slot]
		MechService.Spawn(ownerId(p), base.mechSpot, p.loadout, p.name .. "'s Mech")
		sync(p)
	end
	Economy.Start(layout.crystalSpots)
	Turrets.Start(layout, api)
	Creeps.Start(layout.doors, api)
	MatchFolder:SetAttribute("Winner", "")
	setPhase("Prep", P.PrepTime)
	for _, p in participants do
		spawnPilot(p)
	end
	for _, player in Players:GetPlayers() do
		if not participantOf(player) then
			player:SetAttribute("Eliminated", true) -- spectating this one
		end
	end
	announce("PREP - farm scrap, bank it, upgrade your mech", Color3.fromRGB(110, 255, 220))
end

local function startBattle()
	setPhase("Battle", P.BattleTime)
	-- Base forcefields drop: bases are fair game now.
	for _, base in layout.bases do
		if base.shield and base.shield.Parent then
			base.shield:Destroy()
		end
	end
	announce("BATTLE - shields down, no more revives. Last pilot standing wins!", Color3.fromRGB(255, 150, 60))
	for _, p in participants do
		-- Anyone waiting on a prep revive at the switch gets it now.
		if not p.eliminated and not pilotHumanoid(p) then
			spawnPilot(p)
		end
		if p.bot then
			p.bot:OnBattle()
		end
	end
	checkWin()
end

endMatch = function(winner)
	if phase == "Ended" then
		return
	end
	if not winner then
		-- Time-out: best mech health among the survivors.
		local bestScore = -math.huge
		for _, p in participants do
			if not p.eliminated then
				local mech = mechOf(p)
				local score = if mech then (mech:GetAttribute("Health") or 0) / math.max(mech:GetAttribute("MaxHealth") or 1, 1) else -1
				if score > bestScore then
					bestScore, winner = score, p
				end
			end
		end
	end
	local name = if winner then winner.name else "Nobody"
	MatchFolder:SetAttribute("Winner", name)
	setPhase("Ended", P.EndTime)
	announce(name .. " wins!", Color3.fromRGB(255, 230, 120))
end

local function advance()
	if phase == "Waiting" then
		startMatch()
	elseif phase == "Prep" then
		startBattle()
	elseif phase == "Battle" then
		endMatch(nil)
	elseif phase == "Ended" then
		cleanup()
		setPhase("Waiting", 1)
	end
end

--------------------------------------------------------------------------------
-- Players joining / leaving
--------------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		task.spawn(onCharacter, player, character)
	end)
	if phase == "Prep" then
		-- Take over an AI's slot (its base, mech and scrap) if there is one.
		for _, p in participants do
			if not p.player and not p.eliminated then
				if p.bot then
					p.bot:Destroy()
					p.bot = nil
				end
				local mech = mechOf(p)
				p.player = player
				p.name = player.DisplayName
				if mech then
					MechService.Transfer(mech, player.UserId)
				end
				sync(p)
				spawnPilot(p)
				return
			end
		end
	end
	player:SetAttribute("Eliminated", phase ~= "Waiting")
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	lastShop[player] = nil
	local p = participantOf(player)
	if not p then
		return
	end
	p.player = nil
	if phase == "Battle" then
		eliminate(p, "left")
	elseif not p.eliminated and MatchConfig.Bots.Enabled and layout then
		-- An AI takes the slot over.
		p.name = MatchConfig.Bots.Names[p.slot] or p.name
		local mech = mechOf(p) or MechService.Of(player.UserId)
		if mech then
			MechService.Transfer(mech, -p.slot)
		end
		p.bot = Bots.Create(p, api)
		spawnPilot(p)
		sync(p)
	end
end)

--------------------------------------------------------------------------------
-- Dev shortcuts (Studio only)
--------------------------------------------------------------------------------
MatchRemotes.Dev.OnServerEvent:Connect(function(player: Player, action)
	if not RunService:IsStudio() or not MatchConfig.Dev.StudioShortcuts then
		return
	end
	if action == "Skip" then
		advance()
	elseif action == "Scrap" then
		local p = participantOf(player)
		if p then
			p.banked += MatchConfig.Dev.GiveScrapAmount
			sync(p)
		end
	end
end)

--------------------------------------------------------------------------------
-- Tick: phase timer, pickups, banking
--------------------------------------------------------------------------------
local collectTimer = 0
setPhase("Waiting", P.WaitTime)

RunService.Heartbeat:Connect(function(dt)
	if now() >= phaseEndsAt then
		advance()
	end
	if phase ~= "Prep" and phase ~= "Battle" then
		return
	end
	collectTimer += dt
	if collectTimer < 0.1 then
		return
	end
	collectTimer = 0

	local collectors = {}
	for _, p in participants do
		if not p.eliminated then
			if piloting(p) then
				local mech = mechOf(p)
				if mech and mech.PrimaryPart then
					table.insert(collectors, { participant = p, position = mech.PrimaryPart.Position, radius = E.MechPickupRadius })
				end
			else
				local root = pilotRoot(p)
				if root then
					table.insert(collectors, { participant = p, position = root.Position, radius = E.PilotPickupRadius })
				end
			end
			-- Bring it home: banked on entering your base.
			if E.BankOnEnter and p.carried > 0 then
				local where = position(p)
				if where and inBase(p, where) then
					Economy.Bank(p)
				end
			end
		end
	end
	Economy.Collect(collectors)
end)

-- Mechs that die with their AI pilot inside: the AI keeps fighting on foot (handled by
-- Bots); a player's pilot is thrown clear by MechService.
MechService.Destroyed.Event:Connect(function(mech: Model, owner: number)
	local _ = mech
	for _, p in participants do
		if ownerId(p) == owner and p.player then
			MechRemotes.Effect:FireClient(p.player, "MechLost", {})
		end
	end
end)

-- AI pilots in their mech are hittable through the cockpit.
api.RegisterBotPilot = function(mech: Model, humanoid: Humanoid?)
	DamageService.BotPilots[mech] = humanoid
end
