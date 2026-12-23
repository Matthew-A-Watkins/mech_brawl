--[[
	Rockets (Swarm Rockets special)
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > Abilities > Rockets

	The client locks targets (hold R), then sends Activate { targets, direction } on
	release. The server checks the targets, then launches Count rockets from the pod,
	shared between the locks (no locks: they fly at the crosshair). Rockets are
	simulated here: they home at TurnRate (a dash can shake them), and explode on the
	first thing they touch - full damage to what they hit, half to anything else in
	SplashRadius. Domes and raised barriers stop them. Clients draw the same flight from
	the Effect("Rocket") / Effect("RocketHit") events.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Rockets = {}

local rockets = {}
local nextId = 0
local ctx

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude

local function targetPosition(target: Instance): Vector3?
	if not target.Parent then
		return nil
	end
	local root = if target:IsA("Model") then target.PrimaryPart else nil
	if target:GetAttribute("IsMech") then
		local hull = target:FindFirstChild("Hull")
		if hull and hull:IsA("BasePart") then
			return hull.Position
		end
	end
	root = root or target:FindFirstChild("HumanoidRootPart") :: BasePart?
	return if root then root.Position else nil
end

local function validTarget(player: Player, mech: Model, target): boolean
	if typeof(target) ~= "Instance" or not target:IsA("Model") or not target:IsDescendantOf(Workspace) then
		return false
	end
	if target == mech or target == player.Character then
		return false
	end
	if target:GetAttribute("IsMech") then
		return not target:GetAttribute("Destroyed")
	end
	local humanoid = target:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function rotateTowards(current: Vector3, target: Vector3, maxAngle: number): Vector3
	local dot = math.clamp(current:Dot(target), -1, 1)
	local angle = math.acos(dot)
	if angle <= maxAngle or angle < 1e-4 then
		return target
	end
	local axis = current:Cross(target)
	if axis.Magnitude < 1e-4 then
		return current
	end
	return (CFrame.fromAxisAngle(axis.Unit, maxAngle) * current).Unit
end

local function explode(rocket, position: Vector3, hitPart: BasePart?)
	rockets[rocket.id] = nil
	local R = ctx.Kit.Rockets
	local volley = rocket.volley
	ctx.Remotes.Effect:FireAllClients("RocketHit", {
		id = rocket.id,
		position = position,
		radius = volley.splashRadius,
		stars = rocket.mech:GetAttribute("KitSpecialStars") or 1, -- bigger blasts with stars
	})

	-- Blasts break building walls nearby (not through a base forcefield).
	if not (hitPart and hitPart:GetAttribute("BaseShield")) then
		ctx.DamageService.DamageWallsInRadius(position, volley.splashRadius, R.MechDamage * rocket.power)
	end

	local owner = rocket.owner
	if owner.Parent ~= Players then
		return
	end
	local exclude = { rocket.mech, owner.Character }
	local direct = nil
	if hitPart then
		if hitPart:GetAttribute("BaseShield") then
			return -- base forcefield: nothing gets through
		end
		if hitPart:GetAttribute("DomeHealth") or hitPart:GetAttribute("MechZone") == "Barrier" then
			-- Shields take the hit; nothing behind them is splashed.
			local result = ctx.DamageService.ApplyHit(owner, hitPart, R.PilotDamage * rocket.power, {
				mechMultiplier = R.MechDamage / R.PilotDamage,
				direction = rocket.velocity.Unit,
			})
			ctx.Combat.Confirm(owner, result)
			return
		end
		direct = ctx.DamageService.FindMech(hitPart)
		if not direct then
			local humanoid = ctx.DamageService.FindHumanoid(hitPart)
			direct = humanoid and humanoid.Parent
		end
		if direct then
			local result = ctx.DamageService.ApplyHit(owner, hitPart, R.PilotDamage * rocket.power, {
				mechMultiplier = R.MechDamage / R.PilotDamage,
				direction = rocket.velocity.Unit,
			})
			ctx.Combat.Confirm(owner, result)
		end
	end
	for target, part in ctx.Combat.CollectRadius(position, volley.splashRadius, exclude) do
		if target ~= direct and ctx.Combat.Clear(position, target, part) then
			local away = ctx.Combat.TargetPosition(target, part) - position
			away = Vector3.new(away.X, 0, away.Z)
			ctx.Combat.Strike(owner, target, part, {
				mechDamage = R.MechDamage * volley.splashFraction * rocket.power,
				pilotDamage = R.PilotDamage * volley.splashFraction * rocket.power,
				direction = if away.Magnitude > 0.1 then away.Unit else nil,
				knockback = 25 + 4 * volley.splashRadius,
				knockbackUp = 15 + 2 * volley.splashRadius,
			})
		end
	end
end

local function step(dt: number)
	local R = ctx.Kit.Rockets
	local maxTurn = math.rad(R.TurnRate) * dt
	for _, rocket in rockets do
		rocket.age += dt
		if rocket.age > R.Lifetime or not rocket.mech.Parent then
			explode(rocket, rocket.position, nil)
			continue
		end
		local aim = rocket.aimPoint
		if rocket.target then
			aim = targetPosition(rocket.target) or aim
		end
		local dir = rocket.velocity.Unit
		local speed = math.min(R.Speed, rocket.velocity.Magnitude + R.Speed * 2 * dt)
		if aim then
			local to = aim - rocket.position
			if to.Magnitude > 0.5 then
				dir = rotateTowards(dir, to.Unit, maxTurn)
			end
		end
		rocket.velocity = dir * speed
		local move = rocket.velocity * dt

		local result = nil
		if rocket.age >= R.ArmTime then
			params.FilterDescendantsInstances = { rocket.mech, ctx.EffectsFolder, rocket.owner.Character }
			result = Workspace:Raycast(rocket.position, move, params)
		end
		if result then
			explode(rocket, result.Position, result.Instance :: BasePart)
		else
			rocket.position += move
		end
	end
end

function Rockets.Init(context)
	ctx = context
	RunService.Heartbeat:Connect(step)
end

function Rockets.Activate(player: Player, mech: Model, payload): boolean
	local R = ctx.Kit.Rockets
	local root = mech.PrimaryPart
	if not root then
		return false
	end
	payload = if typeof(payload) == "table" then payload else {}
	local direction = payload.direction
	if typeof(direction) ~= "Vector3" or direction.Magnitude < 0.5 or direction.X ~= direction.X then
		direction = root.CFrame.LookVector
	end
	direction = direction.Unit

	-- Special stars: more rockets (and as many locks), bigger, nastier blasts.
	local volley = ctx.MechKit.RocketVolley(mech:GetAttribute("KitSpecialStars"))
	local targets = {}
	if typeof(payload.targets) == "table" then
		for _, target in payload.targets do
			if #targets >= volley.count then
				break
			end
			if validTarget(player, mech, target) and not table.find(targets, target) then
				local position = targetPosition(target)
				if position and (position - root.Position).Magnitude <= R.LockRange + 30 then
					table.insert(targets, target)
				end
			end
		end
	end

	local power = ctx.MechKit.Scale(mech).SpecialPower
	local pod = mech:FindFirstChild("RocketPod", true)
	task.spawn(function()
		for i = 1, volley.count do
			if not mech.Parent or mech:GetAttribute("Destroyed") then
				return
			end
			local podPosition = if pod and pod:IsA("BasePart") then pod.Position else root.Position + Vector3.new(0, 8, 0)
			local origin = podPosition + Vector3.new(0, 1.5, 0)
			-- Burst up and out, then curve onto the target.
			local spread = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 0.9
			local launch = (direction * 0.7 + Vector3.new(0, 0.8, 0) + spread).Unit * R.Speed * 0.6
			nextId += 1
			local target = if #targets > 0 then targets[(i - 1) % #targets + 1] else nil
			local rocket = {
				id = nextId,
				owner = player,
				mech = mech,
				position = origin,
				velocity = launch,
				target = target,
				aimPoint = origin + direction * R.LockRange,
				age = 0,
				power = power,
				volley = volley,
			}
			rockets[rocket.id] = rocket
			ctx.Remotes.Effect:FireAllClients("Rocket", {
				id = rocket.id,
				origin = origin,
				velocity = launch,
				target = target,
				aimPoint = rocket.aimPoint,
				stars = mech:GetAttribute("KitSpecialStars") or 1,
			})
			task.wait(volley.interval)
		end
	end)
	return true
end

return Rockets
