--[[
	LaserPulse (Sunder Laser special)
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > Abilities > LaserPulse

	Activate starts the charge (LaserCharging = true: everyone sees the chest glow; the
	pilot is slowed). After ChargeTime the pilot's client sends Fire { origin,
	direction }; the server checks the charge really ran (and wasn't cancelled by an
	EMP), then sweeps a thick beam down the aim: it pierces mechs and pilots (MaxPierce)
	and stops at walls, raised barriers and domes.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LaserPulse = {}
local ctx

-- [mech] = { started, token }
local charging = {}

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.RespectCanCollide = false -- barriers / domes don't collide but must stop it

function LaserPulse.Init(context)
	ctx = context
end

function LaserPulse.Activate(_player: Player, mech: Model, _payload): boolean
	if mech:GetAttribute("LaserCharging") then
		return false
	end
	local L = ctx.Kit.LaserPulse
	local token = {}
	charging[mech] = { started = os.clock(), token = token }
	mech:SetAttribute("LaserCharging", true)
	-- Never fired (pilot left, lag): give up.
	task.delay(L.ChargeTime + 1.5, function()
		local info = charging[mech]
		if info and info.token == token then
			charging[mech] = nil
			if mech.Parent then
				mech:SetAttribute("LaserCharging", false)
			end
		end
	end)
	return true
end

local function isFinite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e6
end

function LaserPulse.Action(player: Player, mech: Model, action: string, payload)
	if action ~= "Fire" or typeof(payload) ~= "table" then
		return
	end
	local L = ctx.Kit.LaserPulse
	local info = charging[mech]
	if not info or not mech:GetAttribute("LaserCharging") then
		return -- not charging / cancelled
	end
	-- The Fire can land early if the Activate was held up by a lag spike: wait out the
	-- rest of the minimum charge instead of eating the shot (still cancellable by EMP).
	local early = L.ChargeTime * 0.75 - (os.clock() - info.started)
	if early > 0 then
		if early > 0.5 then
			return -- far too early: not a real charge
		end
		task.wait(early)
		if charging[mech] ~= info or not mech:GetAttribute("LaserCharging") then
			return
		end
	end
	charging[mech] = nil
	mech:SetAttribute("LaserCharging", false)

	local origin, direction = payload.origin, payload.direction
	local root = mech.PrimaryPart
	if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" or not root then
		return
	end
	if not isFinite(origin) or not isFinite(direction) or direction.Magnitude < 0.5 then
		return
	end
	if (origin - root.Position).Magnitude > ctx.DamageService.MechSlack(player, mech, root, 24) then
		return
	end
	direction = direction.Unit
	local power = ctx.MechKit.Scale(mech).SpecialPower

	local exclude = { mech, ctx.EffectsFolder }
	if player.Character then
		table.insert(exclude, player.Character)
	end
	for _, other in Players:GetPlayers() do
		-- Pilots inside mechs aren't separately hittable; the mech is.
		local otherMech = ctx.DamageService.PilotedMech(other)
		if otherMech and other.Character then
			table.insert(exclude, other.Character)
		end
	end
	local remaining = L.Range
	local position = origin
	local pierced = 0
	local endPoint = origin + direction * L.Range
	for _ = 1, 24 do
		params.FilterDescendantsInstances = exclude
		local result = Workspace:Spherecast(position, L.Radius, direction * remaining, params)
		if not result then
			break
		end
		local part = result.Instance :: BasePart
		local hitPoint = position + direction * result.Distance
		local stop = false
		local target = ctx.DamageService.FindMech(part)
		if not target then
			local humanoid = ctx.DamageService.FindHumanoid(part)
			target = humanoid and humanoid.Health > 0 and humanoid.Parent
		end
		if part:GetAttribute("BaseShield") then
			stop = true -- base forcefield
		elseif part:GetAttribute("DomeHealth") or part:GetAttribute("MechZone") == "Barrier" then
			local result2 = ctx.DamageService.ApplyHit(player, part, L.PilotDamage * power, {
				mechMultiplier = L.MechDamage / L.PilotDamage,
				direction = direction,
			})
			ctx.Combat.Confirm(player, result2)
			stop = true
		elseif target then
			local hit = ctx.DamageService.ApplyHit(player, part, L.PilotDamage * power, {
				flat = true,
				mechMultiplier = L.MechDamage / L.PilotDamage,
				direction = direction,
			})
			ctx.Combat.Confirm(player, hit)
			table.insert(exclude, target)
			pierced += 1
			stop = pierced >= L.MaxPierce
		elseif part:GetAttribute("WallHealth") then
			-- Building wall: blast it; if it breaks, the beam carries on.
			if ctx.DamageService.DamageWall(part, L.MechDamage * power) then
				table.insert(exclude, part)
			else
				stop = true
			end
		elseif part.CanCollide then
			stop = true -- a wall
		else
			table.insert(exclude, part) -- decoration: pass through
		end
		if stop then
			endPoint = hitPoint
			break
		end
		remaining -= result.Distance
		position = hitPoint
		if remaining <= 0 then
			break
		end
	end
	ctx.Remotes.Effect:FireAllClients("Laser", {
		from = origin,
		to = endPoint,
		radius = L.Radius,
		stars = mech:GetAttribute("KitSpecialStars") or 1,
	})
end

-- EMP: cancels a charge.
function LaserPulse.Cancel(mech: Model)
	charging[mech] = nil
end

return LaserPulse
