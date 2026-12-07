--[[
	WeaponDamage
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > WeaponDamage

	The damage model, shared so client and server agree:
	  damage = weapon.Damage x zone multiplier x range falloff

	Zones
	  Head : the Head part
	  Body : torso parts and the root
	  Limb : everything else on a character (arms, legs, hands, feet)
	  Accessories (hats, etc.) count as the body part their handle is welded to.
]]

local WeaponDamage = {}

local BODY_PARTS = {
	Torso = true, -- R6
	UpperTorso = true, -- R15
	LowerTorso = true,
	HumanoidRootPart = true,
}

-- Resolves an accessory handle to the body part it's attached to.
local function resolveAccessory(part: BasePart): BasePart
	local accessory = part.Parent
	if part.Name == "Handle" and accessory and accessory:IsA("Accessory") then
		for _, child in part:GetChildren() do
			if child:IsA("JointInstance") or child:IsA("WeldConstraint") then
				local other = if child.Part0 == part then child.Part1 else child.Part0
				if other and other:IsA("BasePart") then
					return other
				end
			end
		end
	end
	return part
end

function WeaponDamage.Zone(part: BasePart): string
	local resolved = resolveAccessory(part)
	if resolved.Name == "Head" then
		return "Head"
	end
	if BODY_PARTS[resolved.Name] then
		return "Body"
	end
	return "Limb"
end

-- Linear falloff from 1 at Start to Min at End (no falloff table = always 1).
function WeaponDamage.Falloff(def, distance: number): number
	local falloff = def.Falloff
	if not falloff then
		return 1
	end
	if distance <= falloff.Start then
		return 1
	end
	if distance >= falloff.End then
		return falloff.Min
	end
	local t = (distance - falloff.Start) / (falloff.End - falloff.Start)
	return 1 + (falloff.Min - 1) * t
end

-- Returns (damage, zone). `config` is WeaponConfig (for the default zone multipliers).
function WeaponDamage.Compute(config, def, part: BasePart, distance: number): (number, string)
	local zone = WeaponDamage.Zone(part)
	local multipliers = def.ZoneMultipliers or config.ZoneMultipliers
	local damage = def.Damage * (multipliers[zone] or 1) * WeaponDamage.Falloff(def, distance)
	return math.floor(damage + 0.5), zone
end

return WeaponDamage
