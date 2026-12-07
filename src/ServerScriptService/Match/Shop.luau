--[[
	Shop
	Type:     ModuleScript
	Location: ServerScriptService > Match > Shop

	Spending banked scrap on your mech (KitConfig.Stars). Only during PREP, and only
	at home (the Match server checks you're in your base before calling Purchase).

	  "Upgrade", category          +1 star on your current pick (max 5), cost rises per star
	  "Buy", category, optionId    switch to another option at 1 star (OptionCost; the
	                               category's first option is free). You get back
	                               RefundFraction of what the old pick had cost you.

	Purchase(participant, action, category, optionId?) -> (ok, message, newLoadout?)
	Offers(participant) lists what's affordable (used by the AI's random shopping).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Kit = ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit")
local MechKit = require(Kit:WaitForChild("MechKit"))
local KitConfig = require(Kit:WaitForChild("KitConfig"))

local Shop = {}

function Shop.UpgradeCost(loadout, category: string): number?
	local stars = loadout[category .. "Stars"] or 0
	if stars <= 0 or stars >= KitConfig.Stars.Max then
		return nil
	end
	return KitConfig.Stars.UpgradeCost[stars]
end

function Shop.OptionCost(category: string, optionId: string): number
	if optionId == KitConfig.Options[category][1].Id then
		return 0
	end
	return KitConfig.Stars.OptionCost[category]
end

function Shop.Refund(loadout, category: string): number
	return math.floor(MechKit.SpentOn(loadout, category) * KitConfig.Stars.RefundFraction)
end

function Shop.Purchase(participant, action, category, optionId)
	if typeof(category) ~= "string" or not KitConfig.Options[category] then
		return false, "Unknown part"
	end
	local loadout = table.clone(participant.loadout)
	if action == "Upgrade" then
		local cost = Shop.UpgradeCost(loadout, category)
		if not cost then
			return false, if (loadout[category .. "Stars"] or 0) <= 0 then "Buy one first" else "Already maxed"
		end
		if participant.banked < cost then
			return false, "Not enough scrap"
		end
		participant.banked -= cost
		loadout[category .. "Stars"] += 1
	elseif action == "Buy" then
		if typeof(optionId) ~= "string" or not MechKit.Option(category, optionId) then
			return false, "Unknown option"
		end
		if loadout[category] == optionId then
			return false, "Already equipped"
		end
		local cost = Shop.OptionCost(category, optionId)
		local refund = Shop.Refund(loadout, category)
		if participant.banked + refund < cost then
			return false, "Not enough scrap"
		end
		participant.banked += refund - cost
		loadout[category] = optionId
		loadout[category .. "Stars"] = MechKit.MinStars(category, optionId)
	else
		return false, "Unknown action"
	end
	participant.loadout = MechKit.Sanitize(loadout)
	return true, "Installed", participant.loadout
end

-- Every purchase the participant can afford right now: { { action, category, optionId?, cost } }.
function Shop.Offers(participant)
	local offers = {}
	local loadout = participant.loadout
	for _, category in KitConfig.Categories do
		local cost = Shop.UpgradeCost(loadout, category)
		if cost and cost <= participant.banked then
			table.insert(offers, { action = "Upgrade", category = category, cost = cost })
		end
		for _, option in KitConfig.Options[category] do
			if option.Id ~= loadout[category] then
				local price = Shop.OptionCost(category, option.Id) - Shop.Refund(loadout, category)
				if price > 0 and price <= participant.banked then
					table.insert(offers, { action = "Buy", category = category, optionId = option.Id, cost = price })
				end
			end
		end
	end
	return offers
end

return Shop
