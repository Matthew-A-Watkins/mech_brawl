--[[
	Projectiles
	Type:     ModuleScript
	Location: ServerScriptService > Match > Projectiles

	Slow, dodgeable laser bolts fired by the server (base turrets, grunts, AI mechs).
	Simulated here (a raycast per step), drawn on every client by KitEffects from
	Effect("Bolt") / Effect("BoltHit").

	Projectiles.Fire({
		origin, direction, speed, range,
		pilotDamage, mechDamage,          -- damage to characters / to mechs
		ignore = { Instance },            -- the shooter (and its friends)
		hitsCreeps = boolean?,            -- false (default): passes through grunts
		color, width?, length?,
		splash = {                        -- optional: a rocket. Explodes on impact.
			radius, factor,               -- splash damage = factor x damage, within radius
			mechStun,                     -- seconds a mech it hits (or splashes) is stunned
		}?,
	})
]]

local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MechRemotes = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechRemotes"))
local MechCombat = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechCombat"))
local StatusService = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("StatusService"))

local Projectiles = {}

local bolts = {}
local nextId = 0

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude

function Projectiles.Fire(spec)
	nextId += 1
	local direction = spec.direction.Unit
	local bolt = {
		id = nextId,
		position = spec.origin,
		velocity = direction * spec.speed,
		remaining = spec.range,
		spec = spec,
	}
	bolts[bolt.id] = bolt
	MechRemotes.Effect:FireAllClients("Bolt", {
		id = bolt.id,
		origin = spec.origin,
		velocity = bolt.velocity,
		color = spec.color,
		width = spec.width or 0.45,
		length = spec.length,
		rocket = spec.splash ~= nil,
		range = spec.range,
	})
end

function Projectiles.Clear()
	table.clear(bolts)
end

-- A rocket going off: half damage (splash.factor) to everything else in the radius that
-- isn't behind a wall; mechs it touches are stunned. Grunts don't hurt each other.
local function explode(bolt, position: Vector3, direct: Instance?)
	local spec = bolt.spec
	local splash = spec.splash
	DamageService.DamageWallsInRadius(position, splash.radius, (spec.mechDamage or 0) * 0.5)
	local exclude = {}
	for _, instance in spec.ignore or {} do
		table.insert(exclude, instance)
	end
	local creeps = Workspace:FindFirstChild("Creeps")
	if creeps then
		table.insert(exclude, creeps)
	end
	for target, part in MechCombat.CollectRadius(position, splash.radius, exclude) do
		if target ~= direct and MechCombat.Clear(position, target, part) then
			local away = MechCombat.TargetPosition(target, part) - position
			away = Vector3.new(away.X, 0, away.Z)
			MechCombat.Strike(nil, target, part, {
				mechDamage = (spec.mechDamage or 0) * (splash.factor or 0.5),
				pilotDamage = (spec.pilotDamage or 0) * (splash.factor or 0.5),
				direction = if away.Magnitude > 0.1 then away.Unit else nil,
				knockback = 30,
				knockbackUp = 18,
				silent = true,
			})
			if splash.mechStun and target:GetAttribute("IsMech") then
				StatusService.Stun(target :: Model, splash.mechStun)
			end
		end
	end
end

local function hit(bolt, result: RaycastResult)
	local spec = bolt.spec
	local part = result.Instance :: BasePart
	local mech = DamageService.FindMech(part)
	local damage = if mech then spec.mechDamage else spec.pilotDamage
	-- Forcefields, domes and raised barriers take the whole rocket: no splash behind them.
	local shielded = part:GetAttribute("BaseShield") ~= nil
		or part:GetAttribute("DomeHealth") ~= nil
		or part:GetAttribute("MechZone") == "Barrier"
	if damage and damage > 0 then
		DamageService.ApplyHit(nil, part, damage, {
			flat = true,
			direction = bolt.velocity.Unit,
			parryable = spec.splash == nil, -- a rocket can't be swatted back
		})
	end
	local direct: Instance? = mech
	if not direct then
		local humanoid = DamageService.FindHumanoid(part)
		direct = humanoid and humanoid.Parent
	end
	if spec.splash and not shielded then
		if mech and spec.splash.mechStun then
			StatusService.Stun(mech, spec.splash.mechStun)
		end
		explode(bolt, result.Position, direct)
	end
	MechRemotes.Effect:FireAllClients("BoltHit", {
		id = bolt.id,
		position = result.Position,
		radius = if spec.splash then spec.splash.radius else nil,
	})
end

RunService.Heartbeat:Connect(function(dt)
	for id, bolt in bolts do
		local step = bolt.velocity * dt
		local length = math.min(step.Magnitude, bolt.remaining)
		local spec = bolt.spec
		local ignore = {}
		for _, name in { "Scrap", "MechEffects", "Creeps" } do
			local f = Workspace:FindFirstChild(name)
			if f and not spec.hitsCreeps then
				table.insert(ignore, f)
			elseif f and name ~= "Creeps" then
				table.insert(ignore, f)
			end
		end
		for _, instance in spec.ignore or {} do
			table.insert(ignore, instance)
		end
		params.FilterDescendantsInstances = ignore
		local result = Workspace:Raycast(bolt.position, bolt.velocity.Unit * length, params)
		if result then
			bolts[id] = nil
			hit(bolt, result)
			continue
		end
		bolt.position += bolt.velocity.Unit * length
		bolt.remaining -= length
		if bolt.remaining <= 0 then
			bolts[id] = nil
			MechRemotes.Effect:FireAllClients("BoltHit", { id = bolt.id })
		end
	end
end)

return Projectiles
