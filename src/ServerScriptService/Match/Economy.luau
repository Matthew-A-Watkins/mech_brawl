--[[
	Economy
	Type:     ModuleScript
	Location: ServerScriptService > Match > Economy

	Scrap:
	  * Crystals grow at random spots in the town (mostly inside the buildings). Shoot
	    or knife them (DamageService routes hits on parts with a CrystalId here). A
	    broken crystal bursts into scrap shards; a new one grows at a random free spot
	    RespawnTime later.
	  * Shards are collected by walking (or driving a mech) over them -> CARRIED.
	  * Carried scrap is BANKED when you get it home (enter your base zone). Only banked
	    scrap can be spent (Shop).
	  * Dying drops everything you carry as shards where you fell.
	  * Scrap deposits (MatchConfig.Deposits) are glowing ore mounds out in the streets,
	    tiered blue < green < red < yellow by how much scrap they hold. Richer tiers
	    only grow toward the centre of the city. They take hits exactly like crystals
	    (their parts carry a CrystalId), so every weapon, melee and the AI can mine them.

	Participants (one per base slot, player or AI) are tables owned by the Match server:
	  { slot, player?, bot?, carried, banked, ... }. Economy.OnChanged(participant) is
	  called whenever their numbers change (the Match server mirrors them to attributes).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MatchRemotes = require(script.Parent:WaitForChild("MatchRemotes"))

local E = MatchConfig.Economy
local D = MatchConfig.Deposits
local TIER_ORDER = { "Blue", "Green", "Red", "Yellow" }
local CRYSTAL_COLOR = Color3.fromRGB(110, 255, 220)
local SHARD_COLOR = Color3.fromRGB(150, 255, 230)

local Economy = {}
Economy.OnChanged = function(_participant) end

local rng = Random.new()
local spots: { CFrame } = {}
local spotUsed: { [number]: boolean } = {}
local crystals: { [string]: any } = {} -- [id] = { id, model, health, spot, position, value, shards, kind, tier?, color }
local shards: { [BasePart]: number } = {} -- [part] = value
local nextId = 0
local running = false
local folder: Folder

local function getFolder(): Folder
	if not folder or not folder.Parent then
		folder = Workspace:FindFirstChild("Scrap") :: Folder
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = "Scrap"
			folder.Parent = Workspace
		end
	end
	return folder
end

--------------------------------------------------------------------------------
-- Crystals
--------------------------------------------------------------------------------
local function spawnCrystal()
	local free = {}
	for i in spots do
		if not spotUsed[i] then
			table.insert(free, i)
		end
	end
	if #free == 0 then
		return
	end
	local index = free[rng:NextInteger(1, #free)]
	spotUsed[index] = true
	nextId += 1
	local id = "C" .. nextId
	local base = spots[index] * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)

	local model = Instance.new("Model")
	model.Name = "Crystal"
	local shapes = {
		{ size = Vector3.new(1.8, 5, 1.8), offset = CFrame.new(0, 2.5, 0) },
		{ size = Vector3.new(1.3, 3.4, 1.3), offset = CFrame.new(1.2, 1.5, 0.4) * CFrame.Angles(0, 0, -0.4) },
		{ size = Vector3.new(1.2, 3, 1.2), offset = CFrame.new(-1, 1.3, -0.6) * CFrame.Angles(0.3, 0, 0.45) },
		{ size = Vector3.new(1, 2.2, 1), offset = CFrame.new(0.2, 1, -1.3) * CFrame.Angles(-0.5, 0, 0) },
	}
	for _, shape in shapes do
		local p = Instance.new("Part")
		p.Name = "CrystalShard"
		p.Size = shape.size
		p.CFrame = base * shape.offset
		p.Anchored = true
		p.CanCollide = true
		p.CanQuery = true
		p.CanTouch = false
		p.Material = Enum.Material.Glass
		p.Color = CRYSTAL_COLOR
		p.Transparency = 0.15
		p.Reflectance = 0.1
		p:SetAttribute("CrystalId", id)
		p.Parent = model
	end
	local glow = Instance.new("PointLight")
	glow.Color = CRYSTAL_COLOR
	glow.Range = 12
	glow.Brightness = 1.2
	glow.Parent = model:FindFirstChildWhichIsA("BasePart")
	model:SetAttribute("CrystalId", id)
	model:SetAttribute("CrystalHealth", E.CrystalHealth)
	model.Parent = getFolder()
	crystals[id] = {
		id = id,
		model = model,
		health = E.CrystalHealth,
		spot = index,
		position = base.Position,
		value = E.CrystalValue,
		shards = E.ShardsPerCrystal,
		kind = "Crystal",
		color = SHARD_COLOR,
	}
end

--------------------------------------------------------------------------------
-- Scrap deposits
--------------------------------------------------------------------------------
local deposit = {
	spots = {} :: { CFrame },
	used = {} :: { [number]: boolean },
	center = Vector3.zero,
	halfSize = Vector2.new(1, 1),
}

-- 0 at the dead centre of the city, 1 at its edge (elliptical: the city isn't square).
local function centrality(position: Vector3): number
	local offset = position - deposit.center
	return math.sqrt((offset.X / deposit.halfSize.X) ^ 2 + (offset.Z / deposit.halfSize.Y) ^ 2)
end

local function aliveOfTier(tier: string): number
	local n = 0
	for _, crystal in crystals do
		if crystal.tier == tier then
			n += 1
		end
	end
	return n
end

local function rollTier(distance: number): string
	local weights = D.Bands[#D.Bands].weights
	for _, band in D.Bands do
		if distance <= band.upTo then
			weights = band.weights
			break
		end
	end
	local total = 0
	local usable = {}
	for _, tier in TIER_ORDER do
		local w = weights[tier] or 0
		local cap = D.Tiers[tier].maxAlive
		if w > 0 and (cap == nil or aliveOfTier(tier) < cap) then
			table.insert(usable, { tier = tier, weight = w })
			total += w
		end
	end
	if total <= 0 then
		return "Blue"
	end
	local roll = rng:NextNumber() * total
	for _, entry in usable do
		roll -= entry.weight
		if roll <= 0 then
			return entry.tier
		end
	end
	return usable[#usable].tier
end

local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Exclude
overlapParams.RespectCanCollide = true
local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.RespectCanCollide = true

-- Somewhere free and clear (no car, rubble or player in the way), on the ground.
-- `central`: try the spots nearest the dead centre first.
local function findDepositSpot(central: boolean?): (number?, Vector3?)
	local free = {}
	for i in deposit.spots do
		if not deposit.used[i] then
			table.insert(free, i)
		end
	end
	if central then
		table.sort(free, function(a, b)
			return centrality(deposit.spots[a].Position) < centrality(deposit.spots[b].Position)
		end)
	end
	overlapParams.FilterDescendantsInstances = { getFolder() }
	groundParams.FilterDescendantsInstances = { getFolder(), Workspace:FindFirstChild("Mechs") :: Instance }
	for _ = 1, math.min(8, #free) do
		local pick = if central then 1 else rng:NextInteger(1, #free)
		local index = free[pick]
		table.remove(free, pick)
		local spot = deposit.spots[index].Position
		local blocked = Workspace:GetPartBoundsInBox(CFrame.new(spot + Vector3.new(0, 4, 0)), Vector3.new(14, 6, 14), overlapParams)
		if #blocked == 0 then
			local hit = Workspace:Raycast(spot + Vector3.new(0, 12, 0), Vector3.new(0, -30, 0), groundParams)
			return index, if hit then hit.Position else spot
		end
	end
	return nil, nil
end

-- `jackpot`: grow the yellow one in the dead centre (match start, and after it's cracked).
local function spawnDeposit(jackpot: boolean?)
	local index, ground = findDepositSpot(jackpot)
	if not index or not ground then
		return
	end
	deposit.used[index] = true
	local tier = if jackpot and aliveOfTier("Yellow") < (D.Tiers.Yellow.maxAlive or 1) then "Yellow" else rollTier(centrality(ground))
	local def = D.Tiers[tier]
	local k = def.scale
	nextId += 1
	local id = "D" .. nextId
	local base = CFrame.new(ground) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)

	local model = Instance.new("Model")
	model.Name = tier .. "Deposit"
	local function piece(name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size * k
		p.CFrame = base * CFrame.new(cframe.Position * k) * cframe.Rotation
		p.Anchored = true
		p.CanCollide = true
		p.CanQuery = true
		p.CanTouch = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Material = material
		p.Color = color
		p:SetAttribute("CrystalId", id)
		p.Parent = model
		return p
	end
	-- A low, broken rock mound...
	local rock = Color3.fromRGB(64, 60, 58)
	piece("Rock", Vector3.new(6, 2.2, 5), CFrame.new(0, 0.9, 0) * CFrame.Angles(0.08, 0, -0.06), rock, Enum.Material.Slate)
	piece("Rock", Vector3.new(3.6, 2.4, 3.2), CFrame.new(1.8, 1.4, 1.2) * CFrame.Angles(0.2, 0.6, 0.3), rock, Enum.Material.Slate)
	piece("Rock", Vector3.new(3, 1.8, 3.4), CFrame.new(-2, 1.1, -1) * CFrame.Angles(-0.25, -0.4, -0.2), rock, Enum.Material.Slate)
	-- ...with ore spikes glowing in the tier's colour.
	local core = piece("Ore", Vector3.new(1.4, 4, 1.4), CFrame.new(0, 3, 0) * CFrame.Angles(0.15, 0, 0.1), def.color, Enum.Material.Neon)
	piece("Ore", Vector3.new(1, 2.8, 1), CFrame.new(1.6, 2.6, -0.4) * CFrame.Angles(0, 0, -0.55), def.color, Enum.Material.Neon)
	piece("Ore", Vector3.new(0.9, 2.4, 0.9), CFrame.new(-1.4, 2.3, 0.8) * CFrame.Angles(0.4, 0, 0.5), def.color, Enum.Material.Neon)
	piece("Ore", Vector3.new(0.8, 2, 0.8), CFrame.new(0.4, 2.1, 1.8) * CFrame.Angles(-0.6, 0, 0), def.color, Enum.Material.Neon)
	local glow = Instance.new("PointLight")
	glow.Color = def.color
	glow.Range = 10 + 6 * k
	glow.Brightness = 1 + 0.5 * k
	glow.Parent = core
	if tier == "Red" or tier == "Yellow" then
		local sparkle = Instance.new("ParticleEmitter")
		sparkle.Name = "Glint"
		sparkle.Color = ColorSequence.new(def.color)
		sparkle.LightEmission = 1
		sparkle.Rate = if tier == "Yellow" then 14 else 6
		sparkle.Lifetime = NumberRange.new(0.6, 1.2)
		sparkle.Speed = NumberRange.new(2, 5)
		sparkle.SpreadAngle = Vector2.new(60, 60)
		sparkle.Size = NumberSequence.new(0.35, 0)
		sparkle.Parent = core
	end
	model:SetAttribute("CrystalId", id)
	model:SetAttribute("CrystalHealth", def.health)
	model:SetAttribute("Tier", tier)
	model.Parent = getFolder()
	crystals[id] = {
		id = id,
		model = model,
		health = def.health,
		spot = index,
		position = ground,
		value = def.value,
		shards = def.shards,
		kind = "Deposit",
		tier = tier,
		color = def.color,
	}
end

local function breakCrystal(crystal)
	crystals[crystal.id] = nil
	local position = crystal.position + Vector3.new(0, 1, 0)
	crystal.model:Destroy()
	-- Shards burst out around it.
	local each = math.floor(crystal.value / crystal.shards)
	local scatter = if crystal.kind == "Deposit" then 3 + crystal.shards * 0.4 else 3
	Economy.Drop(position, each * crystal.shards, crystal.shards, scatter, false, crystal.color)
	local tierDef = if crystal.tier then D.Tiers[crystal.tier] else nil
	local respawn = if crystal.kind == "Deposit" then (tierDef and tierDef.respawnTime or D.RespawnTime) else E.RespawnTime
	local token = Economy._token
	task.delay(respawn, function()
		if Economy._token ~= token then
			return -- a new round started since; its spots are fresh
		end
		if crystal.kind == "Deposit" then
			deposit.used[crystal.spot] = nil
			if running then
				spawnDeposit(crystal.tier == "Yellow")
			end
		else
			spotUsed[crystal.spot] = nil
			if running then
				spawnCrystal()
			end
		end
	end)
end

-- Damage a crystal by id. Returns the damage dealt (0 if it's gone).
function Economy.DamageCrystal(id: string, damage: number): number
	local crystal = crystals[id]
	if not crystal or damage <= 0 then
		return 0
	end
	local dealt = math.min(crystal.health, damage)
	crystal.health -= dealt
	crystal.model:SetAttribute("CrystalHealth", crystal.health)
	if crystal.health <= 0 then
		breakCrystal(crystal)
	end
	return dealt
end

-- For AI: every live crystal { id, position }.
function Economy.Crystals()
	local list = {}
	for id, crystal in crystals do
		table.insert(list, { id = id, position = crystal.position, value = crystal.value })
	end
	return list
end

-- For AI: every shard on the ground { part, position }.
function Economy.Shards()
	local list = {}
	for part in shards do
		if part.Parent then
			table.insert(list, { part = part, position = part.Position })
		end
	end
	return list
end

-- Hits on crystals from any weapon land here (see DamageService.ApplyHit).
DamageService.OnCrystalHit = function(part: BasePart, _attacker, damage: number)
	local id = part:GetAttribute("CrystalId")
	if typeof(id) ~= "string" then
		return nil
	end
	local dealt = Economy.DamageCrystal(id, damage)
	if dealt <= 0 then
		return nil
	end
	return { damage = math.floor(dealt + 0.5), zone = "Body", killed = crystals[id] == nil, humanoid = nil }
end

--------------------------------------------------------------------------------
-- Shards
--------------------------------------------------------------------------------
-- Scatter `total` scrap in `count` shards around `position` (`scatter` studs).
-- `pile`: loose scrap that stays until it's picked up (no lifetime).
-- `color`: tint the shards (deposits drop their tier's colour).
function Economy.Drop(position: Vector3, total: number, count: number?, scatter: number?, pile: boolean?, color: Color3?)
	if total <= 0 then
		return
	end
	count = count or math.clamp(math.floor(total / 10), 1, 12)
	scatter = scatter or E.DropScatter
	local value = total / count
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { getFolder(), Workspace:FindFirstChild("Mechs") :: Instance }
	params.RespectCanCollide = true
	for _ = 1, count do
		local offset = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * scatter
		local from = position + offset + Vector3.new(0, 4, 0)
		local hit = Workspace:Raycast(from, Vector3.new(0, -60, 0), params)
		local ground = if hit then hit.Position else position + offset
		local shard = Instance.new("Part")
		shard.Name = "ScrapShard"
		shard.Size = Vector3.new(1, 1, 1)
		shard.CFrame = CFrame.new(ground + Vector3.new(0, 0.8, 0)) * CFrame.Angles(rng:NextNumber(0, 3), rng:NextNumber(0, 3), 0)
		shard.Anchored = true
		shard.CanCollide = false
		shard.CanQuery = false
		shard.CanTouch = false
		shard.Material = Enum.Material.Neon
		shard.Color = color or SHARD_COLOR
		shard:SetAttribute("Value", value)
		if pile then
			shard:SetAttribute("Pile", true)
		end
		shard.Parent = getFolder()
		shards[shard] = value
		if not pile then
			task.delay(E.ShardLifetime, function()
				if shards[shard] then
					shards[shard] = nil
					shard:Destroy()
				end
			end)
		end
	end
end

-- Credit a participant's carried scrap.
function Economy.Add(participant, amount: number, kind: string?)
	participant.carried += amount
	Economy.OnChanged(participant)
	if participant.player then
		MatchRemotes.Scrap:FireClient(participant.player, math.floor(amount + 0.5), kind or "Pickup")
	end
end

function Economy.Bank(participant)
	local amount = participant.carried
	if amount <= 0 then
		return
	end
	participant.carried = 0
	participant.banked += amount
	Economy.OnChanged(participant)
	if participant.player then
		MatchRemotes.Scrap:FireClient(participant.player, math.floor(amount + 0.5), "Banked")
	end
end

-- Drop everything a participant carries (they died).
function Economy.DropCarried(participant, position: Vector3)
	local amount = participant.carried
	if amount <= 0 then
		return
	end
	participant.carried = 0
	Economy.OnChanged(participant)
	Economy.Drop(position, amount)
	if participant.player then
		MatchRemotes.Scrap:FireClient(participant.player, math.floor(amount + 0.5), "Dropped")
	end
end

--[[
	Pickups: `collectors()` returns { { participant, position, radius } } - pilots on
	foot and piloted mechs. Call every ~0.1s.
]]
function Economy.Collect(collectors)
	for shard, value in shards do
		if not shard.Parent then
			shards[shard] = nil
			continue
		end
		local position = shard.Position
		for _, collector in collectors do
			if (collector.position - position).Magnitude <= collector.radius then
				shards[shard] = nil
				shard:Destroy()
				Economy.Add(collector.participant, value)
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Round lifecycle
--------------------------------------------------------------------------------
-- Loose scrap: keep about ScrapPiles piles on the ground at the given spots.
local pileSpots: { Vector3 } = {}
local function refillPiles()
	if #pileSpots == 0 then
		return
	end
	local present = 0
	for shard in shards do
		if shard.Parent and shard:GetAttribute("Pile") then
			present += 1
		end
	end
	local missing = (E.ScrapPiles or 0) - math.floor(present / 2)
	for _ = 1, missing do
		local spot = pileSpots[rng:NextInteger(1, #pileSpots)]
		Economy.Drop(spot, E.ScrapPileValue or 20, 2, 2.5, true)
	end
end

-- `deposits`: { spots = { CFrame }, center = Vector3, halfSize = Vector2 } (from the map layout).
function Economy.Start(crystalSpots: { CFrame }, scrapSpots: { Vector3 }?, deposits: any?)
	Economy.Stop()
	spots = crystalSpots
	pileSpots = scrapSpots or {}
	running = true
	for _ = 1, math.min(E.ActiveCrystals, #spots) do
		spawnCrystal()
	end
	if deposits and #deposits.spots > 0 then
		deposit.spots = deposits.spots
		deposit.center = deposits.center
		deposit.halfSize = deposits.halfSize
		-- The centre always starts with its yellow jackpot; the rest at random.
		spawnDeposit(true)
		for _ = 2, math.min(D.Active, #deposit.spots) do
			spawnDeposit()
		end
	end
	refillPiles()
	task.spawn(function()
		local token = {}
		Economy._token = token
		while running and Economy._token == token do
			task.wait(E.ScrapPileRefill or 20)
			if running and Economy._token == token then
				refillPiles()
			end
		end
	end)
end

function Economy.Stop()
	running = false
	for _, crystal in crystals do
		crystal.model:Destroy()
	end
	table.clear(crystals)
	for shard in shards do
		shard:Destroy()
	end
	table.clear(shards)
	table.clear(spotUsed)
	table.clear(deposit.used)
	local f = Workspace:FindFirstChild("Scrap")
	if f then
		f:ClearAllChildren()
	end
end

return Economy
