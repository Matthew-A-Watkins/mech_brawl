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
local CRYSTAL_COLOR = Color3.fromRGB(110, 255, 220)
local SHARD_COLOR = Color3.fromRGB(150, 255, 230)

local Economy = {}
Economy.OnChanged = function(_participant) end

local rng = Random.new()
local spots: { CFrame } = {}
local spotUsed: { [number]: boolean } = {}
local crystals: { [string]: any } = {} -- [id] = { id, model, health, spot, position }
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
	crystals[id] = { id = id, model = model, health = E.CrystalHealth, spot = index, position = base.Position }
end

local function breakCrystal(crystal)
	crystals[crystal.id] = nil
	local position = crystal.position + Vector3.new(0, 1, 0)
	crystal.model:Destroy()
	-- Shards burst out around it.
	local each = math.floor(E.CrystalValue / E.ShardsPerCrystal)
	Economy.Drop(position, each * E.ShardsPerCrystal, E.ShardsPerCrystal, 3)
	task.delay(E.RespawnTime, function()
		spotUsed[crystal.spot] = nil
		if running then
			spawnCrystal()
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
		table.insert(list, { id = id, position = crystal.position })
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
function Economy.Drop(position: Vector3, total: number, count: number?, scatter: number?, pile: boolean?)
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
		shard.Color = SHARD_COLOR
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

function Economy.Start(crystalSpots: { CFrame }, scrapSpots: { Vector3 }?)
	Economy.Stop()
	spots = crystalSpots
	pileSpots = scrapSpots or {}
	running = true
	for _ = 1, math.min(E.ActiveCrystals, #spots) do
		spawnCrystal()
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
	local f = Workspace:FindFirstChild("Scrap")
	if f then
		f:ClearAllChildren()
	end
end

return Economy
