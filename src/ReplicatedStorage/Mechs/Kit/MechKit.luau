--[[
	MechKit
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Kit > MechKit

	Shared helpers for the mech kit (used by server and client the same way, so both
	sides agree on what a loadout means):

	  MechKit.Default()                     -> loadout with the first option of each category
	  MechKit.Sanitize(table)               -> valid loadout (unknown picks -> default)
	  MechKit.Read(instance)                -> loadout from Kit* attributes (player or mech)
	  MechKit.Write(instance, loadout)      -> sets the Kit* attributes
	  MechKit.Option(category, id)          -> catalog entry
	  MechKit.BuildConfig(loadout)          -> per-mech config (MechConfig + kit changes), cached
	  MechKit.Mounts(loadout)               -> who does what on which button (see below)
	  MechKit.Now()                         -> server-synchronised clock (status timestamps)
	  MechKit.IsStunned(mech)               -> EMP stun active?

	A loadout is { Defense = id, Weapon = id, Movement = id, Special = id } plus star
	levels { DefenseStars, WeaponStars, MovementStars, SpecialStars } (1-5; a Special
	of "None" is 0 stars). MechKit.Scale(mech) -> the multipliers the stars give
	(Damage, Defense, Movement, SpecialPower, SpecialCooldown).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local KitConfig = require(script.Parent:WaitForChild("KitConfig"))

local MechKit = {}
MechKit.Config = KitConfig

local ATTRIBUTE_PREFIX = "Kit"

local function deepCopy(t)
	local copy = {}
	for key, value in t do
		copy[key] = if typeof(value) == "table" then deepCopy(value) else value
	end
	return copy
end

function MechKit.Option(category: string, id: string)
	for _, option in KitConfig.Options[category] or {} do
		if option.Id == id then
			return option
		end
	end
	return nil
end

function MechKit.Default()
	local loadout = {}
	for _, category in KitConfig.Categories do
		local id = KitConfig.Options[category][1].Id
		loadout[category] = id
		loadout[category .. "Stars"] = MechKit.MinStars(category, id)
	end
	return loadout
end

-- No special = 0 stars; everything else starts at 1.
function MechKit.MinStars(category: string, id: string): number
	return if category == "Special" and id == "None" then 0 else 1
end

function MechKit.Sanitize(raw)
	local loadout = MechKit.Default()
	if typeof(raw) ~= "table" then
		return loadout
	end
	for _, category in KitConfig.Categories do
		local id = raw[category]
		if typeof(id) == "string" and MechKit.Option(category, id) then
			loadout[category] = id
		end
		local minStars = MechKit.MinStars(category, loadout[category])
		local stars = raw[category .. "Stars"]
		loadout[category .. "Stars"] = if typeof(stars) == "number" and stars == stars
			then math.clamp(math.floor(stars), minStars, if minStars == 0 then 0 else KitConfig.Stars.Max)
			else minStars
	end
	return loadout
end

function MechKit.Read(instance: Instance)
	local raw = {}
	for _, category in KitConfig.Categories do
		raw[category] = instance:GetAttribute(ATTRIBUTE_PREFIX .. category)
		raw[category .. "Stars"] = instance:GetAttribute(ATTRIBUTE_PREFIX .. category .. "Stars")
	end
	return MechKit.Sanitize(raw)
end

function MechKit.Write(instance: Instance, loadout)
	for _, category in KitConfig.Categories do
		instance:SetAttribute(ATTRIBUTE_PREFIX .. category, loadout[category])
		instance:SetAttribute(ATTRIBUTE_PREFIX .. category .. "Stars", loadout[category .. "Stars"])
	end
end

function MechKit.Key(loadout): string
	local parts = {}
	for _, category in KitConfig.Categories do
		table.insert(parts, loadout[category] .. (loadout[category .. "Stars"] or 0))
	end
	return table.concat(parts, "/")
end

--[[
	Per-mech config: MechConfig with the kit's stat changes applied. Same loadout ->
	same table (cached), so don't mutate it.
]]
local configCache = {}
function MechKit.BuildConfig(loadout)
	loadout = MechKit.Sanitize(loadout)
	local key = MechKit.Key(loadout)
	local cached = configCache[key]
	if cached then
		return cached
	end
	local config = deepCopy(MechConfig)
	local D = config.Dash
	local S = KitConfig.Stars
	local function above(category: string): number
		return math.max(0, (loadout[category .. "Stars"] or 1) - 1)
	end

	-- Star multipliers (read by the server for damage / effects, by clients for display).
	config.KitScale = {
		Damage = 1 + S.Damage * above("Weapon"),
		Defense = 1 + S.DefenseEffect * above("Defense"),
		Movement = 1 + S.MovementEffect * above("Movement"),
		SpecialPower = 1 + S.SpecialPower * above("Special"),
		SpecialCooldown = math.max(0.3, 1 - S.SpecialCooldown * above("Special")),
	}
	config.Mech.Health *= 1 + S.Health * above("Defense")
	D.Cooldown *= (1 - S.DashCooldown) ^ above("Movement")
	for _, at in S.DashChargesAt do
		if (loadout.MovementStars or 1) >= at then
			D.Charges += 1
		end
	end

	if loadout.Defense == "Fortified" then
		config.Mech.Health *= KitConfig.Fortified.HealthMultiplier
		D.Charges = math.max(1, D.Charges - KitConfig.Fortified.DashChargePenalty)
	end
	if loadout.Weapon == "Sword" then
		D.Charges += KitConfig.Sword.ExtraDashCharges
	end
	D.MaxAirDashes = D.Charges
	D.Mode = loadout.Movement -- "None" | "Blink" | "FireTrail" | "Impact" (read by the Dashing state)
	if loadout.Movement == "FireTrail" then
		D.Duration *= KitConfig.FireTrail.DashDurationMultiplier
	end
	if loadout.Movement == "Blink" then
		D.BlinkDistance = KitConfig.Blink.Distance * config.KitScale.Movement
		D.BlinkRadius = KitConfig.Blink.Radius
		D.BlinkExitSpeed = KitConfig.Blink.ExitSpeed
	end

	config.Kit = loadout
	configCache[key] = config
	return config
end

--[[
	Buttons and mounted weapons for a loadout:
	  Primary     : left click - "MechMinigun" | "MechShotgun" | "MechBeam" | "Sword"
	  Secondary   : right-click weapon (shoulder mount) - "MechShotgun" | "MechBeam" | nil
	  RightClick  : "Secondary" | "Barrier" | "Parry" | nil
	  ParryKeys   : keys that parry when right click is taken by the barrier (sword + barrier)
	  Punch       : false when F is used for the parry
	  Guns        : set of WeaponConfig ids this mech may fire (server check)

	Rules: the minigun is the left-click weapon and the weapon pick goes on right click.
	Picking the Barrier gives right click to the shield, so the weapon pick moves onto
	left click instead of the minigun. The sword always replaces the minigun; its parry
	is on right click (or F, with the Barrier).
]]
local WEAPON_IDS = { Shotgun = "MechShotgun", Beam = "MechBeam" }

function MechKit.Mounts(loadout)
	local weapon = loadout.Weapon
	local barrier = loadout.Defense == "Barrier"
	local mounts = { Primary = "MechMinigun", Secondary = nil, RightClick = nil, ParryKeys = nil, Punch = true, Guns = {} }

	if weapon == "Sword" then
		mounts.Primary = "Sword"
		if barrier then
			mounts.RightClick = "Barrier"
			mounts.ParryKeys = KitConfig.Keys.ParryFallback
			mounts.Punch = false
		else
			mounts.RightClick = "Parry"
		end
	elseif WEAPON_IDS[weapon] then
		if barrier then
			mounts.Primary = WEAPON_IDS[weapon]
			mounts.RightClick = "Barrier"
		else
			mounts.Secondary = WEAPON_IDS[weapon]
			mounts.RightClick = "Secondary"
		end
	elseif barrier then
		mounts.RightClick = "Barrier"
	end

	for _, id in { mounts.Primary, mounts.Secondary } do
		if id and id ~= "Sword" then
			mounts.Guns[id] = true
		end
	end
	return mounts
end

-- Star multipliers for a mech (see BuildConfig).
-- Swarm Rockets at a Special star level: { count, interval, splashRadius, splashFraction }.
-- The lock limit is the count.
function MechKit.RocketVolley(stars: number?)
	local R = KitConfig.Rockets
	local above = math.max(0, math.clamp(stars or 1, 1, KitConfig.Stars.Max) - 1)
	local count = R.Count + R.CountPerStar * above
	return {
		count = count,
		interval = math.min(R.FireInterval, R.Volley / count),
		splashRadius = R.SplashRadius + R.SplashRadiusPerStar * above,
		splashFraction = R.SplashFraction + R.SplashFractionPerStar * above,
	}
end

function MechKit.Scale(mech: Instance)
	return MechKit.BuildConfig(MechKit.Read(mech)).KitScale
end

-- What `loadout` has cost so far in `category` (option purchase + stars), for refunds.
function MechKit.SpentOn(loadout, category: string): number
	local S = KitConfig.Stars
	local id = loadout[category]
	local spent = if id == KitConfig.Options[category][1].Id then 0 else S.OptionCost[category]
	local stars = loadout[category .. "Stars"] or 1
	for star = 2, stars do
		spent += S.UpgradeCost[star - 1] or 0
	end
	return spent
end

function MechKit.Now(): number
	return Workspace:GetServerTimeNow()
end

function MechKit.IsStunned(mech: Instance): boolean
	return (mech:GetAttribute("StunUntil") or 0) > Workspace:GetServerTimeNow()
end

return MechKit
