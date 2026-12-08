--[[
	MechCombat
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > MechCombat

	Server helpers for area / melee attacks used by the mech kit (punch, sword, dash
	slash, ram, stomp, electrified field, rockets, EMP, laser):

	  CollectBox(cframe, size, exclude)        -> { [target] = part }  (targets: mechs and character models)
	  CollectRadius(position, radius, exclude) -> same
	  Clear(from, target, part)                -> walls between? (characters / mechs don't block)
	  Strike(attacker, target, part, opts)     -> result   damage + knockback + hit marker
	  Knock(target, impulse)                   -> push a mech / character (whoever simulates it)

	Strike opts:
	  mechDamage, pilotDamage   damage to a mech / to a character on foot
	  mechZone                  "Body" (default), "Vent", or "Auto" (from behind = vent)
	  direction                 flat direction of the attack (for "Auto" and knockback)
	  knockback, knockbackUp    impulse; mechs get it x mechKnockbackMultiplier (default 0.5)
	  melee                     true: an Electrified mech shocks the attacker back
	  zoneLabel                 overrides the zone shown in the attacker's damage number
	  silent                    true: no HitConfirmed
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local KitConfig = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("KitConfig"))
local MechKit = require(ReplicatedStorage.Mechs.Kit:WaitForChild("MechKit"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local SpeedSanity = require(ServerScriptService:WaitForChild("Movement"):WaitForChild("SpeedSanity"))
local MechRemotes = require(script.Parent:WaitForChild("MechRemotes"))
local HitConfirmed = ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("Remotes"):WaitForChild("HitConfirmed")

local MechCombat = {}

local function addTarget(targets, part: BasePart)
	local target = DamageService.FindMech(part)
	if not target then
		local humanoid = DamageService.FindHumanoid(part)
		if humanoid and humanoid.Health > 0 then
			target = humanoid.Parent
		end
	end
	if target and not targets[target] and not (target:GetAttribute("IsMech") and target:GetAttribute("Destroyed")) then
		targets[target] = part
	end
end

local function overlap(exclude: { Instance }): OverlapParams
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	return params
end

function MechCombat.CollectBox(cframe: CFrame, size: Vector3, exclude: { Instance })
	local targets = {}
	for _, part in Workspace:GetPartBoundsInBox(cframe, size, overlap(exclude)) do
		addTarget(targets, part)
	end
	return targets
end

function MechCombat.CollectRadius(position: Vector3, radius: number, exclude: { Instance })
	local targets = {}
	for _, part in Workspace:GetPartBoundsInRadius(position, radius, overlap(exclude)) do
		addTarget(targets, part)
	end
	return targets
end

function MechCombat.TargetPosition(target: Instance, part: BasePart): Vector3
	if target:IsA("Model") and target.PrimaryPart then
		return target.PrimaryPart.Position
	end
	return part.Position
end

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

-- True if nothing solid (walls, base forcefields) is between `from` and the target.
function MechCombat.Clear(from: Vector3, target: Instance, part: BasePart): boolean
	if DamageService.ShieldBlocks(from, MechCombat.TargetPosition(target, part)) then
		return false
	end
	local exclude = { target }
	local mechs = Workspace:FindFirstChild("Mechs")
	if mechs then
		table.insert(exclude, mechs)
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	losParams.FilterDescendantsInstances = exclude
	local to = MechCombat.TargetPosition(target, part)
	return Workspace:Raycast(from, to - from, losParams) == nil
end

-- Push a mech or character. Players simulate their own bodies (and their mech), so the
-- impulse goes to their client; unpiloted mechs / NPCs get it directly.
function MechCombat.Knock(target: Instance, impulse: Vector3)
	local victim
	local root
	if target:GetAttribute("IsMech") then
		victim = DamageService.PilotOf(target :: Model)
		root = (target :: Model).PrimaryPart
	else
		victim = Players:GetPlayerFromCharacter(target)
		root = target:FindFirstChild("HumanoidRootPart")
	end
	if victim then
		MechRemotes.Knockback:FireClient(victim, impulse)
		SpeedSanity.Exempt(victim, 1.5)
	elseif root and root:IsA("BasePart") and not root.Anchored then
		root.AssemblyLinearVelocity += impulse
	end
end

-- The player's body that's in the fight: their mech if piloting, else their character.
function MechCombat.BodyOf(player: Player): Model?
	return DamageService.PilotedMech(player) or player.Character
end

local function confirm(player: Player?, result)
	if player and result then
		HitConfirmed:FireClient(player, result.damage, result.zone, result.killed, result.humanoid)
	end
end
MechCombat.Confirm = confirm

-- Electrified hull: whoever hit it in melee gets shocked and thrown off.
function MechCombat.Retaliate(defender: Model, attacker: Player)
	if MechKit.Read(defender).Defense ~= "Electrified" or MechKit.IsStunned(defender) then
		return
	end
	local E = KitConfig.Electrified
	local body = MechCombat.BodyOf(attacker)
	local defenderRoot = defender.PrimaryPart
	if not body or not defenderRoot then
		return
	end
	local owner = DamageService.PilotOf(defender)
	local power = MechKit.Scale(defender).Defense
	local result
	if body:GetAttribute("IsMech") then
		result = DamageService.DamageMech(owner, body, "Body", E.RetaliationMechDamage * power, nil)
	else
		local humanoid = body:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then
			local damage = math.floor(E.RetaliationPilotDamage * power + 0.5)
			humanoid:TakeDamage(damage)
			result = { damage = damage, zone = "Body", killed = humanoid.Health <= 0, humanoid = humanoid }
		end
	end
	confirm(owner, result)
	local bodyRoot = body.PrimaryPart or body:FindFirstChild("HumanoidRootPart")
	if bodyRoot and bodyRoot:IsA("BasePart") then
		local away = bodyRoot.Position - defenderRoot.Position
		away = Vector3.new(away.X, 0, away.Z)
		away = if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis
		MechCombat.Knock(body, away * E.RetaliationKnockback + Vector3.new(0, E.RetaliationKnockback * 0.4, 0))
		MechRemotes.Effect:FireAllClients("Shock", {
			from = defenderRoot.Position + Vector3.new(0, 4, 0),
			to = bodyRoot.Position,
			stars = defender:GetAttribute("KitDefenseStars") or 1,
		})
	end
end

function MechCombat.Strike(attacker: Player?, target: Instance, part: BasePart, opts)
	local result
	local direction = opts.direction
	if target:GetAttribute("IsMech") then
		local mech = target :: Model
		local zone = opts.mechZone or "Body"
		if zone == "Auto" then
			local root = mech.PrimaryPart
			-- Attacking the same way the target faces = from behind = the vent.
			zone = if root and direction and direction:Dot(root.CFrame.LookVector) > KitConfig.Sword.Parry.FrontDot + 0.1
				then "Vent"
				else "Body"
		end
		result = DamageService.DamageMech(attacker, mech, zone, opts.mechDamage or 0, direction)
	else
		result = DamageService.ApplyHit(attacker, part, opts.pilotDamage or 0, { flat = true, direction = direction })
	end
	if not result then
		return nil
	end
	if opts.zoneLabel then
		result.zone = opts.zoneLabel
	end
	if not opts.silent then
		confirm(attacker, result)
	end

	if opts.knockback and direction then
		local impulse = direction * opts.knockback + Vector3.new(0, opts.knockbackUp or 0, 0)
		if target:GetAttribute("IsMech") then
			impulse *= opts.mechKnockbackMultiplier or 0.5
		end
		MechCombat.Knock(target, impulse)
	end
	if opts.melee and attacker and target:GetAttribute("IsMech") then
		MechCombat.Retaliate(target :: Model, attacker)
	end
	return result
end

return MechCombat
