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
	Winner, CanVote, VotesAgain, VotesNeeded) and on each player (Slot, Carried,
	Banked, Eliminated, InMatch, Kit*).

	Modes:
	  Auto   (match place opened directly / no squad data): matches loop with whoever
	         is on the server.
	  Squad  (match place reached by teleport from the lobby): only the squad in the
	         TeleportData plays (AI fill if the host chose it). After the results there's
	         a play-again vote: if every squad member votes Again, a new match starts;
	         otherwise everyone goes back to the lobby place.
	  Studio (inside the lobby place, Studio only): idle until the lobby launches a
	         squad (LobbyBridge), then runs that match on the same server and hands the
	         players back to the lobby afterwards.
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
local PlaceRole = require(ReplicatedStorage:WaitForChild("PlaceRole"))
local LobbyConfig = require(ReplicatedStorage:WaitForChild("Lobby"):WaitForChild("LobbyConfig"))
-- In the lobby place, matches only run here in Studio (live: a reserved match server).
local HOSTED = PlaceRole == "Lobby"
if HOSTED and not LobbyConfig.LobbyHostsMatches() then
	return
end
local TeleportService = game:GetService("TeleportService")
local LobbyBridge = if HOSTED then require(ServerScriptService:WaitForChild("Lobby"):WaitForChild("LobbyBridge")) else nil

local MechKit = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("MechKit"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local SpeedSanity = require(ServerScriptService:WaitForChild("Movement"):WaitForChild("SpeedSanity"))
local MechService = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechService"))
local MechRemotes = require(ServerScriptService.Mechs:WaitForChild("MechRemotes"))
local StatusService = require(ServerScriptService.Mechs:WaitForChild("StatusService"))
local MapBuilder = require(script.Parent:WaitForChild("MapBuilder"))
local MatchRemotes = require(script.Parent:WaitForChild("MatchRemotes"))
local Economy = require(script.Parent:WaitForChild("Economy"))
local Shop = require(script.Parent:WaitForChild("Shop"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))
local Turrets = require(script.Parent:WaitForChild("Turrets"))
local Creeps = require(script.Parent:WaitForChild("Creeps"))
local Bots = require(script.Parent:WaitForChild("Bots"))

local P = MatchConfig.Phases

-- Testing switches (MatchConfig.Testing) only ever apply in Studio.
local T = MatchConfig.Testing or {}
local TESTING = T.Enabled == true and RunService:IsStudio()
MatchFolder:SetAttribute("Testing", TESTING)
MatchFolder:SetAttribute("TestShopAnywhere", TESTING and T.ShopAnywhere == true)
MatchFolder:SetAttribute("TestShopAnyPhase", TESTING and T.ShopAnyPhase == true)
local INFINITE_SCRAP = TESTING and T.InfiniteScrap == true
local PREP_TIME = if TESTING and T.PrepTime then T.PrepTime else P.PrepTime
local BATTLE_TIME = if TESTING and T.BattleTime then T.BattleTime else P.BattleTime
if TESTING then
	print("[Match] Testing switches on (MatchConfig.Testing): infinite scrap =", INFINITE_SCRAP,
		"| shop anywhere =", T.ShopAnywhere, "| any phase =", T.ShopAnyPhase, "| grunts =", T.Grunts ~= false)
end
local E = MatchConfig.Economy

if not HOSTED then
	Players.CharacterAutoLoads = false
end

local participants: { [number]: any } = {} -- [slot] = participant
local layout = nil
local phase = if HOSTED then "Idle" else "Waiting"
-- The squad this server plays for (Squad / Studio modes): { ids = { userId }, hostId, fillAI, firstSeen }
local squad = nil
local votes: { [Player]: boolean } = {}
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
	-- Unspent scrap (carried + banked): hoarders glow / show through walls (MatchHud).
	-- (Testing scrap doesn't count: you'd glow and show through walls all match.)
	local unspent = math.floor(p.carried + (if INFINITE_SCRAP and p.player then 0 else p.banked) + 0.5)
	if p.bot and p.bot.character then
		p.bot.character:SetAttribute("Unspent", unspent)
	end
	if player then
		player:SetAttribute("Unspent", unspent)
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
		banked = if INFINITE_SCRAP and player then T.Scrap or 99999 else 0,
		loadout = MechKit.Default(),
		eliminated = false,
	}
	participants[slot] = p
	if player then
		player:SetAttribute("InMatch", true)
		player:SetAttribute("Launching", nil)
	end
	return p
end

local function inSquad(player: Player): boolean
	return squad ~= nil and table.find(squad.ids, player.UserId) ~= nil
end

-- Squad members on this server right now, in squad order.
local function squadPlayers(): { Player }
	local list = {}
	if not squad then
		return list
	end
	for _, id in squad.ids do
		local player = Players:GetPlayerByUserId(id)
		if player then
			table.insert(list, player)
		end
	end
	return list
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
api.Position = position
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
	-- Their mech stays: it's anyone's for the taking now.
	local mech = mechOf(p)
	if mech and mech:GetAttribute("PilotId") == ownerId(p) then
		MechService.Unseat(p.player, mech)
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
		p.player.RespawnLocation = layout.bases[p.slot].spawnLocation
		p.player:LoadCharacter()
	elseif p.bot then
		p.bot:Spawn(layout.bases[p.slot].spawn)
	end
end

local function onPilotDied(p, where: Vector3?)
	-- A pilot who dies in a mech leaves it empty (players are unseated by MechServer;
	-- AI pilots aren't Players, so release them here).
	local mech = mechOf(p)
	if mech and mech:GetAttribute("PilotId") == ownerId(p) and not p.player then
		MechService.Unseat(nil, mech)
		DamageService.BotPilots[mech] = nil
	end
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
		local spawnAt = layout.bases[p.slot].spawn
		SpeedSanity.Teleport(player, spawnAt)
		-- Backup for the RespawnLocation: if the client's copy still ended up somewhere
		-- else (it owns its character's physics), put it back once it has settled.
		task.delay(0.4, function()
			if character.Parent and root.Parent and participantOf(player) == p and (root.Position - spawnAt.Position).Magnitude > 60 then
				SpeedSanity.Teleport(player, spawnAt)
			end
		end)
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
	local anyPhase = TESTING and T.ShopAnyPhase and (phase == "Prep" or phase == "Battle")
	if phase ~= "Prep" and not anyPhase then
		return false, "The shop is closed"
	end
	if not mechOf(p) then
		return false, "You don't have a mech - find one (or steal one)"
	end
	local where = position(p)
	if not (TESTING and T.ShopAnywhere) and (not where or not inBase(p, where)) then
		return false, "Return to your base to upgrade"
	end
	local ok, message, loadout = Shop.Purchase(p, action, category, optionId)
	if ok and INFINITE_SCRAP and p.player then
		p.banked = T.Scrap or 99999 -- topped right back up
	end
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
		elseif phase ~= "Prep" and not (TESTING and T.ShopAnyPhase and phase == "Battle") then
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
	-- Every mech goes (wrecks included), with all mech state.
	MechService.Reset()
	StatusService.Reset()
	table.clear(participants)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("Slot", nil)
		player:SetAttribute("Eliminated", nil)
	end
end

local function startMatch()
	round += 1
	MatchFolder:SetAttribute("Round", round) -- clients reset their mech-side state on this
	layout = MapBuilder.Build()
	for _, base in layout.bases do
		hookTerminal(base)
	end

	-- Players first (the squad, or everyone here), then AI in the empty slots.
	local slot = 0
	for _, player in (if squad then squadPlayers() else Players:GetPlayers()) do
		if slot < MatchConfig.Slots then
			slot += 1
			newParticipant(slot, player)
		end
	end
	local fillAI = MatchConfig.Bots.Enabled and (squad == nil or squad.fillAI ~= false)
	for s = 1, MatchConfig.Slots do
		if not participants[s] and fillAI then
			local p = newParticipant(s, nil)
			p.bot = Bots.Create(p, api)
		end
	end

	for _, p in participants do
		local base = layout.bases[p.slot]
		MechService.Spawn(ownerId(p), base.mechSpot, p.loadout, p.name .. "'s Mech")
		sync(p)
	end
	-- Loose scrap piles lie outside building doors (streets and alleys).
	local scrapSpots = {}
	for _, door in layout.doors do
		table.insert(scrapSpots, door.outside)
	end
	Economy.Start(layout.crystalSpots, scrapSpots, {
		spots = layout.depositSpots,
		center = layout.townCenter,
		halfSize = layout.cityHalfSize,
	})
	Turrets.Start(layout, api)
	if not (TESTING and T.Grunts == false) then
		Creeps.Start(layout.doors, api)
	end
	MatchFolder:SetAttribute("Winner", "")
	setPhase("Prep", PREP_TIME)
	for _, p in participants do
		spawnPilot(p)
	end
	for _, player in Players:GetPlayers() do
		if not participantOf(player) and not HOSTED then
			player:SetAttribute("Eliminated", true) -- spectating this one
		end
	end
	MatchFolder:SetAttribute("CanVote", false)
	announce("PREP - farm scrap, bank it, upgrade your mech", Color3.fromRGB(110, 255, 220))
end

local function startBattle()
	setPhase("Battle", BATTLE_TIME)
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
	-- Squad / Studio: results + a play-again vote.
	table.clear(votes)
	MatchFolder:SetAttribute("CanVote", squad ~= nil)
	MatchFolder:SetAttribute("VotesAgain", 0)
	MatchFolder:SetAttribute("VotesNeeded", #squadPlayers())
	setPhase("Ended", if squad then LobbyConfig.ResultsTime else P.EndTime)
	announce(name .. " wins!", Color3.fromRGB(255, 230, 120))
end

-- Send players back to the lobby (teleport, or in Studio hand them to LobbyServer).
local function returnToLobby(players: { Player })
	if #players == 0 then
		return
	end
	for _, player in players do
		player.RespawnLocation = nil
		player:SetAttribute("InMatch", nil)
		player:SetAttribute("Slot", nil)
		player:SetAttribute("Eliminated", nil)
	end
	if HOSTED then
		if LobbyBridge then
			LobbyBridge.MatchFinished:Fire(players)
		end
		return
	end
	if LobbyConfig.LobbyPlaceId == 0 then
		return -- nowhere to go (unpublished): they stay and spectate
	end
	task.spawn(function()
		for attempt = 1, 3 do
			local ok, err = pcall(function()
				TeleportService:TeleportAsync(LobbyConfig.LobbyPlaceId, players)
			end)
			if ok then
				return
			end
			warn("[Match] back-to-lobby teleport failed:", err)
			task.wait(attempt * 2)
		end
	end)
end

-- Has every squad member still here voted to play again?
local function everyoneAgain(): boolean
	local present = squadPlayers()
	if #present == 0 then
		return false
	end
	for _, player in present do
		if not votes[player] then
			return false
		end
	end
	return true
end

local function advance()
	if phase == "Waiting" then
		startMatch()
	elseif phase == "Prep" then
		startBattle()
	elseif phase == "Battle" then
		endMatch(nil)
	elseif phase == "Ended" then
		if not squad then
			cleanup()
			setPhase("Waiting", 1)
		elseif everyoneAgain() then
			-- Same squad, new match.
			cleanup()
			squad.firstSeen = os.clock()
			setPhase("Waiting", 1)
		else
			local present = squadPlayers()
			cleanup()
			returnToLobby(present)
			if HOSTED then
				MapBuilder.Clear()
				squad = nil
				if LobbyBridge then
					LobbyBridge.Busy = false
				end
				Players.CharacterAutoLoads = true
				setPhase("Idle", 1e6)
			else
				setPhase("Waiting", 1e6) -- the server empties and closes
			end
		end
	end
end

-- Waiting for the squad: start once everyone is here (or after PartyWaitTime).
local function squadReady(): boolean
	if not squad then
		return #Players:GetPlayers() > 0 -- (don't start an empty server)
	end
	local present = #squadPlayers()
	if present == 0 then
		return false
	end
	return present >= #squad.ids or os.clock() - squad.firstSeen >= LobbyConfig.PartyWaitTime
end

--------------------------------------------------------------------------------
-- Players joining / leaving
--------------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		task.spawn(onCharacter, player, character)
	end)
	if HOSTED then
		return -- lobby players; the lobby squad comes through LobbyBridge
	end
	-- Squad mode: the squad list arrives with the teleport.
	local joinData = player:GetJoinData()
	local data = joinData and joinData.TeleportData
	if not squad and typeof(data) == "table" and typeof(data.party) == "table" then
		local ids = {}
		for _, id in data.party do
			if typeof(id) == "number" then
				table.insert(ids, id)
			end
		end
		squad = { ids = ids, hostId = data.host, fillAI = data.fillAI ~= false, firstSeen = os.clock() }
	end
	if squad and not inSquad(player) then
		-- Not part of this squad: back to the lobby.
		player:SetAttribute("Eliminated", true)
		returnToLobby({ player })
		return
	end
	-- (A squad member arriving late during prep takes over an AI's slot below.)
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
		if phase ~= "Idle" then
			advance()
		end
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
local pingCount = 0
setPhase(phase, if HOSTED then 1e6 else P.WaitTime)

-- Play-again vote (Squad / Studio): "Again" or "Lobby" (leave right now).
MatchRemotes.Vote.OnServerEvent:Connect(function(player: Player, choice)
	if phase ~= "Ended" or not squad or not inSquad(player) then
		return
	end
	if choice == "Again" then
		votes[player] = true
	elseif choice == "Lobby" then
		votes[player] = nil
		local p = participantOf(player)
		if p then
			p.player = nil
		end
		returnToLobby({ player })
		local index = table.find(squad.ids, player.UserId)
		if index then
			table.remove(squad.ids, index)
		end
	end
	local again = 0
	for voter in votes do
		if voter.Parent == Players then
			again += 1
		end
	end
	MatchFolder:SetAttribute("VotesAgain", again)
	MatchFolder:SetAttribute("VotesNeeded", #squadPlayers())
	if everyoneAgain() then
		phaseEndsAt = now() -- everyone's in: go now
	end
end)

-- Studio: the lobby launched a squad on this server.
if HOSTED and LobbyBridge then
	LobbyBridge.StartMatch.Event:Connect(function(request)
		if squad then
			return
		end
		LobbyBridge.Busy = true
		local ids = {}
		for _, player in request.players do
			table.insert(ids, player.UserId)
		end
		squad = { ids = ids, hostId = request.hostId, fillAI = request.fillAI ~= false, firstSeen = os.clock() }
		Players.CharacterAutoLoads = false
		setPhase("Waiting", 0.5)
	end)
end

-- Base repair drone: pilots on foot in their own base heal. The pilot's HealDrone
-- attribute ("Idle" hovering / "Healing" beam on / nil) drives every client's drone.
local healTimer = 0
local function baseHeal(step: number, active: boolean)
	local H = MatchConfig.BaseHeal
	for _, p in participants do
		local model = pilotModel(p)
		local state = nil
		if active and H and H.Enabled and not p.eliminated and not piloting(p) then
			local humanoid = pilotHumanoid(p)
			local root = pilotRoot(p)
			if humanoid and root and inBase(p, root.Position) then
				if humanoid.Health < humanoid.MaxHealth then
					humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + H.PerSecond * step)
					state = "Healing"
				else
					state = "Idle"
				end
			end
		end
		if model and model:GetAttribute("HealDrone") ~= state then
			model:SetAttribute("HealDrone", state)
		end
	end
end

RunService.Heartbeat:Connect(function(dt)
	healTimer += dt
	local healTick = MatchConfig.BaseHeal and MatchConfig.BaseHeal.Tick or 0.25
	if healTimer >= healTick then
		baseHeal(math.min(healTimer, 1), phase == "Prep" or phase == "Battle")
		healTimer = 0
	end
	if now() >= phaseEndsAt then
		if phase == "Waiting" and not squadReady() then
			phaseEndsAt = now() + 0.5 -- keep waiting for the squad
		elseif phase ~= "Idle" then
			advance()
		end
	end
	if phase ~= "Prep" and phase ~= "Battle" then
		return
	end
	-- Battle ping: every Ping.Interval seconds, clients flash nearby pilots and grunts.
	if phase == "Battle" then
		local elapsed = BATTLE_TIME - (phaseEndsAt - now())
		local count = math.floor(elapsed / MatchConfig.Ping.Interval)
		if count > pingCount then
			pingCount = count
			MatchRemotes.Ping:FireAllClients()
		end
	else
		pingCount = 0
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

-- Stolen mechs: the kit (and its stars) goes with the mech.
MechService.Stolen.Event:Connect(function(mech: Model, oldOwner: number, newOwner: number)
	local thief, victim
	for _, p in participants do
		if ownerId(p) == newOwner then
			thief = p
		elseif ownerId(p) == oldOwner then
			victim = p
		end
	end
	if thief then
		thief.loadout = MechKit.Read(mech)
		sync(thief)
	end
	if victim then
		victim.loadout = MechKit.Default()
		sync(victim)
	end
	if thief and phase ~= "Waiting" then
		announce(
			if victim then string.format("%s stole %s's mech!", thief.name, victim.name) else string.format("%s claimed a mech", thief.name),
			Color3.fromRGB(255, 200, 80)
		)
	end
end)

-- AI pilots in their mech are hittable through the cockpit.
api.RegisterBotPilot = function(mech: Model, humanoid: Humanoid?)
	DamageService.BotPilots[mech] = humanoid
end
