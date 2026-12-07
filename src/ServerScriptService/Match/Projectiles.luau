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
		color, width?,
	})
]]

local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MechRemotes = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechRemotes"))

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
		range = spec.range,
	})
end

function Projectiles.Clear()
	table.clear(bolts)
end

local function hit(bolt, result: RaycastResult)
	local spec = bolt.spec
	local part = result.Instance :: BasePart
	local mech = DamageService.FindMech(part)
	local damage = if mech then spec.mechDamage else spec.pilotDamage
	if damage and damage > 0 then
		DamageService.ApplyHit(nil, part, damage, {
			flat = true,
			direction = bolt.velocity.Unit,
			parryable = true,
		})
	end
	MechRemotes.Effect:FireAllClients("BoltHit", { id = bolt.id, position = result.Position })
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
