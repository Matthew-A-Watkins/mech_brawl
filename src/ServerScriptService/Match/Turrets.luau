--[[
	Turrets
	Type:     ModuleScript
	Location: ServerScriptService > Match > Turrets

	One auto turret per base, on the pillar by the opening. While active (prep, and
	battle only if MatchConfig.Turret.ActiveInBattle) it fires a single slow laser every
	FireInterval at the nearest intruder - any other participant's pilot or mech inside
	the base. It aims where you ARE (no lead), so strafing makes it miss. Turrets can't
	be destroyed.
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))

local T = MatchConfig.Turret

local Turrets = {}

local turrets = {}
local api
local connection: RBXScriptConnection?

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

local function build(base)
	local model = Instance.new("Model")
	model.Name = "Turret"
	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(4, 3, 5)
	head.CFrame = CFrame.lookAt(base.turretPosition, base.turretPosition + base.toTown)
	head.Anchored = true
	head.CanCollide = true
	head.Material = Enum.Material.Metal
	head.Color = Color3.fromRGB(62, 66, 76)
	head.Parent = model
	local barrel = Instance.new("Part")
	barrel.Name = "Barrel"
	barrel.Size = Vector3.new(0.8, 0.8, 4)
	barrel.Anchored = true
	barrel.CanCollide = false
	barrel.Material = Enum.Material.Metal
	barrel.Color = Color3.fromRGB(34, 34, 42)
	barrel.Parent = model
	local eye = Instance.new("Part")
	eye.Name = "Eye"
	eye.Size = Vector3.new(2.2, 0.6, 0.2)
	eye.Anchored = true
	eye.CanCollide = false
	eye.CanQuery = false
	eye.Material = Enum.Material.Neon
	eye.Color = base.color
	eye.Parent = model
	model.Parent = base.folder
	return { base = base, model = model, head = head, barrel = barrel, eye = eye, cooldown = 0, look = base.toTown }
end

local function place(turret)
	local position = turret.base.turretPosition
	local cf = CFrame.lookAt(position, position + turret.look)
	turret.head.CFrame = cf
	turret.barrel.CFrame = cf * CFrame.new(0, 0, -3.5)
	turret.eye.CFrame = cf * CFrame.new(0, 0.6, -2.55)
end

local function step(dt: number)
	local active = api.TurretsActive()
	local targets = if active then api.Targets() else {}
	local Map = MatchConfig.Map
	for _, turret in turrets do
		local base = turret.base
		turret.cooldown -= dt
		local best, bestDistance = nil, math.huge
		for _, target in targets do
			if target.ownerSlot ~= base.index then
				local flat = Vector3.new(target.position.X - base.center.X, 0, target.position.Z - base.center.Z)
				local distance = (target.position - base.turretPosition).Magnitude
				if flat.Magnitude <= Map.BaseRadius + 10 and distance <= T.Range and distance < bestDistance then
					losParams.FilterDescendantsInstances = { turret.model, target.model }
					if not Workspace:Raycast(base.turretPosition, target.position - base.turretPosition, losParams) then
						best, bestDistance = target, distance
					end
				end
			end
		end
		if best then
			local to = best.position - base.turretPosition
			turret.look = turret.look:Lerp(to.Unit, math.min(1, dt * 10))
			if turret.look.Magnitude < 1e-3 then
				turret.look = to.Unit
			end
			turret.look = turret.look.Unit
			place(turret)
			if turret.cooldown <= 0 then
				turret.cooldown = T.FireInterval
				local spread = CFrame.Angles(math.rad((math.random() - 0.5) * T.Spread), math.rad((math.random() - 0.5) * T.Spread), 0)
				local direction = (CFrame.lookAt(Vector3.zero, to) * spread).LookVector
				Projectiles.Fire({
					origin = turret.barrel.CFrame * Vector3.new(0, 0, -2.2),
					direction = direction,
					speed = T.BoltSpeed,
					range = T.Range + 20,
					pilotDamage = T.PilotDamage,
					mechDamage = T.MechDamage,
					ignore = { turret.model },
					color = T.Color,
					width = 0.6,
				})
			end
		end
		turret.eye.Transparency = if active then 0 else 0.7
	end
end

function Turrets.Start(layout, matchApi)
	Turrets.Stop()
	api = matchApi
	for _, base in layout.bases do
		local turret = build(base)
		place(turret)
		table.insert(turrets, turret)
	end
	connection = RunService.Heartbeat:Connect(step)
end

function Turrets.Stop()
	if connection then
		connection:Disconnect()
		connection = nil
	end
	for _, turret in turrets do
		turret.model:Destroy()
	end
	table.clear(turrets)
end

return Turrets
