--[[
	Drones (Repair Drones special)
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > Abilities > Drones

	Deploys Count drones that orbit the mech (MechAnimator flies them) and heal it by
	HealPerSecond each for Duration seconds. Each drone has DroneHealth and can be shot
	down (DamageService); EMP bursts knock them all out.
]]

local Drones = {}
local ctx

-- [mech] = { folder, expires }
local active = {}

function Drones.Init(context)
	ctx = context
	task.spawn(function()
		local interval = 0.25
		while true do
			task.wait(interval)
			local now = os.clock()
			for mech, info in active do
				local folder = info.folder
				if not mech.Parent or mech:GetAttribute("Destroyed") or now >= info.expires or not folder.Parent then
					active[mech] = nil
					if folder.Parent then
						folder:Destroy()
					end
					continue
				end
				local alive = 0
				for _, drone in folder:GetChildren() do
					if (drone:GetAttribute("DroneHealth") or 0) > 0 then
						alive += 1
					end
				end
				if alive == 0 then
					active[mech] = nil
					folder:Destroy()
					continue
				end
				local health = mech:GetAttribute("Health") or 0
				local maxHealth = mech:GetAttribute("MaxHealth") or health
				if health > 0 and health < maxHealth then
					local heal = ctx.Kit.Drones.HealPerSecond * info.power
					mech:SetAttribute("Health", math.min(maxHealth, health + heal * alive * interval))
				end
			end
		end
	end)
end

function Drones.Activate(_player: Player, mech: Model, _payload): boolean
	local D = ctx.Kit.Drones
	local power = ctx.MechKit.Scale(mech).SpecialPower
	local folder = ctx.MechBuilder.BuildDrones(mech, D.Count, D.Health * power)
	if not folder then
		return false
	end
	active[mech] = { folder = folder, expires = os.clock() + D.Duration, power = power }
	mech:SetAttribute("DronesUntil", ctx.MechKit.Now() + D.Duration)
	return true
end

-- EMP: knock out a mech's drones.
function Drones.Disable(mech: Model)
	local info = active[mech]
	active[mech] = nil
	local folder = if info then info.folder else mech:FindFirstChild("Drones")
	if folder and folder.Parent then
		folder:Destroy()
	end
end

return Drones
