--[[
	Emp (EMP Burst special)
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > Abilities > Emp

	An instant pulse around the mech:
	  * enemy mechs: stunned for StunTime (StatusService.Stun: no dash / jets / stomp /
	    weapons / abilities, half speed, barrier and parry dropped, electric field off),
	    their repair drones knocked out and laser charge cancelled, plus MechDamage
	  * pilots on foot: slowed (PilotSlowMultiplier for PilotSlowTime) + PilotDamage
	  * enemy domes whose shell is inside the burst pop
]]

local Emp = {}
local ctx

function Emp.Init(context)
	ctx = context
end

function Emp.Activate(player: Player, mech: Model, _payload): boolean
	local E = ctx.Kit.Emp
	local power = ctx.MechKit.Scale(mech).SpecialPower
	local radius = E.Radius * (1 + (power - 1) * 0.5)
	local hull = mech:FindFirstChild("Hull")
	local center = if hull and hull:IsA("BasePart") then hull.Position else mech:GetPivot().Position

	for target, part in ctx.Combat.CollectRadius(center, radius, { mech, player.Character }) do
		if ctx.DamageService.ShieldBlocks(center, ctx.Combat.TargetPosition(target, part)) then
			continue -- inside a base forcefield
		end
		local isMech = target:GetAttribute("IsMech") == true
		ctx.Combat.Strike(player, target, part, {
			mechDamage = E.MechDamage * power,
			pilotDamage = E.PilotDamage * power,
		})
		if isMech then
			ctx.Status.Stun(target, E.StunTime * power)
			ctx.Abilities.Drones.Disable(target)
			ctx.Abilities.LaserPulse.Cancel(target)
		else
			ctx.Status.Slow(target, E.PilotSlowTime, E.PilotSlowMultiplier)
		end
	end

	for _, dome in ctx.DomesFolder:GetChildren() do
		if dome:IsA("BasePart") and dome:GetAttribute("Owner") ~= player.UserId then
			local domeRadius = dome:GetAttribute("Radius") or dome.Size.X / 2
			if (dome.Position - center).Magnitude <= radius + domeRadius then
				dome:Destroy()
			end
		end
	end

	ctx.Remotes.Effect:FireAllClients("Emp", { position = center, radius = radius, stars = mech:GetAttribute("KitSpecialStars") or 1 })
	return true
end

return Emp
