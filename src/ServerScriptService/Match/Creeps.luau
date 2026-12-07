--[[
	Creeps
	Type:     ModuleScript
	Location: ServerScriptService > Match > Creeps

	Grunts: farmable AI soldiers that come out of the city's buildings. Each spawns just
	inside a random door, walks out and patrols the street in front of it; when a pilot
	or mech comes into sight they close in to FireRange and shoot bursts of slow lasers
	(Projectiles), so you can strafe and use cover. Kill one and it drops CreepBounty
	scrap. A replacement walks out of a random building RespawnTime later.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))
local Economy = require(script.Parent:WaitForChild("Economy"))
local NpcAnimation = require(script.Parent:WaitForChild("NpcAnimation"))

local C = MatchConfig.Creeps

local Creeps = {}

local api
local doors: { { inside: Vector3, outside: Vector3 } } = {}
local creeps = {}
local running = false
local folder: Folder?
local connection: RBXScriptConnection?
local rng = Random.new()

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

local function getFolder(): Folder
	if not folder or not folder.Parent then
		folder = Instance.new("Folder")
		folder.Name = "Creeps"
		folder.Parent = Workspace
	end
	return folder :: Folder
end

local function makeBody(): Model?
	local description = Instance.new("HumanoidDescription")
	local olive = Color3.fromRGB(96, 102, 70)
	description.HeadColor = Color3.fromRGB(60, 62, 56)
	description.TorsoColor = olive
	description.LeftArmColor = olive
	description.RightArmColor = olive
	description.LeftLegColor = Color3.fromRGB(70, 72, 60)
	description.RightLegColor = Color3.fromRGB(70, 72, 60)
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model then
		warn("[Creeps] couldn't build a grunt:", model)
		return nil
	end
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		local visor = Instance.new("Part")
		visor.Name = "Visor"
		visor.Size = Vector3.new(1.1, 0.25, 0.3)
		visor.CFrame = head.CFrame * CFrame.new(0, 0.1, -0.55)
		visor.Material = Enum.Material.Neon
		visor.Color = C.Color
		visor.CanCollide = false
		visor.CanQuery = false
		visor.Massless = true
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = head
		weld.Part1 = visor
		weld.Parent = visor
		visor.Parent = model
	end
	return model
end

local function spawnCreep()
	if not running or #doors == 0 then
		return
	end
	local door = doors[rng:NextInteger(1, #doors)]
	local home = door.outside
	local model = makeBody()
	if not model or not running then
		if model then
			model:Destroy()
		end
		return
	end
	model.Name = "Grunt"
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = "Grunt"
	humanoid.MaxHealth = C.Health
	humanoid.Health = C.Health
	humanoid.WalkSpeed = C.WalkSpeed
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	model:PivotTo(CFrame.lookAt(door.inside, Vector3.new(home.X, door.inside.Y, home.Z)))
	model.Parent = getFolder()
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	NpcAnimation.Attach(humanoid)
	-- Turning to face a target while standing and shooting: a constraint (smooth), not
	-- CFrame snaps. Off while walking (the Humanoid turns itself then).
	local attachment = Instance.new("Attachment")
	attachment.Parent = root
	local aim = Instance.new("AlignOrientation")
	aim.Name = "Aim"
	aim.Mode = Enum.OrientationAlignmentMode.OneAttachment
	aim.Attachment0 = attachment
	aim.MaxTorque = math.huge
	aim.Responsiveness = 15
	aim.Enabled = false
	aim.Parent = root
	local creep = {
		model = model,
		humanoid = humanoid,
		root = root,
		home = home,
		nextWander = os.clock() + 2.5, -- walk out of the door first
		nextShot = 0,
		burstLeft = C.BurstCount,
	}
	creeps[model] = creep
	humanoid:MoveTo(home)
	humanoid.Died:Connect(function()
		creeps[model] = nil
		if running then
			Economy.Drop(root.Position, C.Bounty or MatchConfig.Economy.CreepBounty, 2, 3)
		end
		task.delay(2, function()
			model:Destroy()
		end)
		task.delay(C.RespawnTime, function()
			if running then
				spawnCreep()
			end
		end)
	end)
end

local function think(creep, t: number)
	local root = creep.root
	local head = creep.model:FindFirstChild("Head") :: BasePart?
	local eye = if head then head.Position else root.Position + Vector3.new(0, 1.5, 0)

	-- Nearest visible target.
	local best, bestDistance = nil, C.SightRange
	for _, target in api.Targets() do
		local distance = (target.position - eye).Magnitude
		if distance < bestDistance then
			losParams.FilterDescendantsInstances = { getFolder(), target.model }
			if not Workspace:Raycast(eye, target.position - eye, losParams) then
				best, bestDistance = target, distance
			end
		end
	end

	if not best then
		local idleAim = root:FindFirstChild("Aim") :: AlignOrientation?
		if idleAim and idleAim.Enabled then
			idleAim.Enabled = false
			creep.humanoid.AutoRotate = true
		end
		creep.chasing = nil
		if t >= creep.nextWander then
			creep.nextWander = t + rng:NextNumber(3, 6)
			local offset = Vector3.new(rng:NextNumber(-14, 14), 0, rng:NextNumber(-14, 14))
			creep.humanoid:MoveTo(creep.home + offset)
		end
		return
	end

	local flat = Vector3.new(best.position.X - root.Position.X, 0, best.position.Z - root.Position.Z)
	local aim = root:FindFirstChild("Aim") :: AlignOrientation?
	if bestDistance > C.FireRange * 0.8 then
		if aim then
			aim.Enabled = false
		end
		creep.humanoid.AutoRotate = true
		if not creep.chasing or (creep.chasing - best.position).Magnitude > 6 then
			creep.chasing = best.position
			creep.humanoid:MoveTo(best.position)
		end
	else
		creep.chasing = nil
		creep.humanoid:Move(Vector3.zero)
		if aim and flat.Magnitude > 0.1 then
			creep.humanoid.AutoRotate = false
			aim.CFrame = CFrame.lookAt(Vector3.zero, flat)
			aim.Enabled = true
		end
	end

	if bestDistance <= C.FireRange and t >= creep.nextShot then
		local spread = CFrame.Angles(math.rad(rng:NextNumber(-C.Spread, C.Spread)), math.rad(rng:NextNumber(-C.Spread, C.Spread)), 0)
		local direction = (CFrame.lookAt(eye, best.position) * spread).LookVector
		Projectiles.Fire({
			origin = eye + direction * 1.5,
			direction = direction,
			speed = C.BoltSpeed,
			range = C.FireRange + 30,
			pilotDamage = C.PilotDamage,
			mechDamage = C.MechDamage,
			ignore = { getFolder() },
			color = C.Color,
			width = 0.35,
		})
		creep.burstLeft -= 1
		if creep.burstLeft <= 0 then
			creep.burstLeft = C.BurstCount
			creep.nextShot = t + C.BurstPause
		else
			creep.nextShot = t + C.FireInterval * 0.35
		end
	end
end

-- `buildingDoors` = MapBuilder layout.doors ({ inside, outside } per door).
function Creeps.Start(buildingDoors, matchApi)
	Creeps.Stop()
	api = matchApi
	doors = buildingDoors
	running = true
	for _ = 1, C.Count do
		task.spawn(spawnCreep)
	end
	local timer = 0
	connection = RunService.Heartbeat:Connect(function(dt)
		timer += dt
		if timer < 0.2 then
			return
		end
		timer = 0
		local t = os.clock()
		for _, creep in creeps do
			if creep.humanoid.Health > 0 then
				think(creep, t)
			end
		end
	end)
end

function Creeps.Stop()
	running = false
	if connection then
		connection:Disconnect()
		connection = nil
	end
	table.clear(creeps)
	if folder then
		folder:ClearAllChildren()
	end
end

return Creeps
