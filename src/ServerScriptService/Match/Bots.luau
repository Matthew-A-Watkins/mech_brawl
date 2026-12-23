--[[
	Bots
	Type:     ModuleScript
	Location: ServerScriptService > Match > Bots

	AI opponents that fill empty base slots. Server-controlled R15 pilots:

	  PREP   farm: walk (pathfinding) to the nearest crystal, shoot it apart, pick up
	         the shards; once carrying CarryTarget (or prep is nearly over) head home to
	         bank it, then buy random affordable upgrades at the terminal. They shoot
	         grunts and enemy pilots that get close.
	  BATTLE climb into their mech and hunt the nearest enemy: close in, circle-strafe,
	         fire, dash now and then. If the mech is lost they fight on foot.

	Kept deliberately simple: AI only buys things it can use (hull / gatling / dash
	stars, Fortified, Electrified, Scorch Dash) and never uses specials.

	Bots.Create(participant, matchApi) -> bot   (bot:Spawn(cframe), bot:OnBattle(), bot:Destroy())
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local MechKit = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("MechKit"))
local MechService = require(ServerScriptService:WaitForChild("Mechs"):WaitForChild("MechService"))
local Projectiles = require(script.Parent:WaitForChild("Projectiles"))
local Economy = require(script.Parent:WaitForChild("Economy"))
local Shop = require(script.Parent:WaitForChild("Shop"))

local B = MatchConfig.Bots

local Bots = {}
Bots.__index = Bots

local bots = {}
local rng = Random.new()

-- What the AI may buy (it can't aim specials, raise a barrier or swing a sword).
local ALLOWED = {
	Defense = { Upgrade = true, Fortified = true, Electrified = true },
	Weapon = { Upgrade = true },
	Movement = { Upgrade = true, FireTrail = true },
	Special = {},
}

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.RespectCanCollide = true

local function getFolder(): Folder
	local f = Workspace:FindFirstChild("Bots")
	if not f then
		f = Instance.new("Folder")
		f.Name = "Bots"
		f.Parent = Workspace
	end
	return f :: Folder
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Bots.Create(participant, api)
	local self = setmetatable({}, Bots)
	self.p = participant
	self.api = api
	self.character = nil
	self.humanoid = nil
	self.mode = "Farm"
	self.waypoints = nil
	self.waypointIndex = 0
	self.goal = nil
	self.pathToken = 0
	self.nextPath = 0
	self.nextShot = 0
	self.nextShop = 0
	self.thinkTimer = rng:NextNumber(0, B.ThinkInterval)
	self.dashUntil = 0
	bots[self] = true
	return self
end

--------------------------------------------------------------------------------
-- Body
--------------------------------------------------------------------------------
function Bots:Spawn(cframe: CFrame)
	if self.character then
		self.character:Destroy()
		self.character = nil
	end
	local base = self.api.Layout().bases[self.p.slot]
	local description = Instance.new("HumanoidDescription")
	local color = base.color
	description.TorsoColor = color
	description.LeftArmColor = color:Lerp(Color3.new(0, 0, 0), 0.3)
	description.RightArmColor = color:Lerp(Color3.new(0, 0, 0), 0.3)
	description.LeftLegColor = Color3.fromRGB(50, 52, 60)
	description.RightLegColor = Color3.fromRGB(50, 52, 60)
	description.HeadColor = Color3.fromRGB(230, 200, 170)
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model or not bots[self] then
		return
	end
	model.Name = self.p.name
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = self.p.name .. " [AI]"
	humanoid.WalkSpeed = 22
	-- Animated (with a rifle in hand) by every client's CharacterAnimator.
	model:SetAttribute("Weapon", "Rifle")
	model:SetAttribute("Aiming", false)
	model:SetAttribute("Shots", 0)
	model:PivotTo(cframe)
	-- Stream the whole body in and out at once (CharacterAnimator needs every joint).
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model.Parent = getFolder()
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	self.character = model
	model:SetAttribute("Unspent", math.floor(self.p.carried + self.p.banked + 0.5))
	self.humanoid = humanoid
	self.waypoints = nil
	self.mode = if self.api.Phase() == "Battle" then "Board" else "Farm"
	humanoid.Died:Connect(function()
		if self.character ~= model then
			return
		end
		self.api.OnPilotDied(self.p, root.Position)
		task.delay(3, function()
			if model.Parent then
				model:Destroy()
			end
		end)
	end)
end

function Bots:Destroy()
	bots[self] = nil
	if self.character then
		self.character:Destroy()
		self.character = nil
	end
end

function Bots:OnBattle()
	self.mode = "Board"
	self.waypoints = nil
end

function Bots:_root(): BasePart?
	local humanoid = self.humanoid
	if not humanoid or humanoid.Health <= 0 or not self.character then
		return nil
	end
	return self.character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

--------------------------------------------------------------------------------
-- Walking (pathfinding)
--------------------------------------------------------------------------------
function Bots:_goTo(goal: Vector3, t: number)
	local root = self:_root()
	if not root then
		return
	end
	-- Close and in plain sight: just walk there (no path, no stutter).
	if (goal - root.Position).Magnitude < 14 then
		losParams.FilterDescendantsInstances = { self.character, MechService.Folder }
		if not Workspace:Raycast(root.Position, goal - root.Position, losParams) then
			self.waypoints = nil
			self.goal = goal
			if not self.lastMoveTo or (self.lastMoveTo - goal).Magnitude > 1 then
				self.lastMoveTo = goal
				self.humanoid:MoveTo(goal)
			end
			return
		end
	end
	-- Re-plan only when the goal moves a lot, or now and then.
	if self.goal and (self.goal - goal).Magnitude < 10 and t < self.nextPath and self.waypoints then
		return -- the Heartbeat keeps following the current path
	end
	self.goal = goal
	self.nextPath = t + 4
	self.pathToken += 1
	local token = self.pathToken
	local start = root.Position
	task.spawn(function()
		local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
		local ok = pcall(function()
			path:ComputeAsync(start, goal)
		end)
		if token ~= self.pathToken then
			return
		end
		local waypoints
		if ok and path.Status == Enum.PathStatus.Success then
			waypoints = path:GetWaypoints()
		else
			waypoints = { { Position = goal, Action = Enum.PathWaypointAction.Walk } }
		end
		-- The bot kept walking while the path was computed: start from the waypoint
		-- nearest to where it is NOW (not back at the beginning), then the next one.
		local here = self:_root()
		local index = 1
		if here then
			local best = math.huge
			for i, waypoint in waypoints do
				local d = flat(waypoint.Position - here.Position).Magnitude
				if d < best then
					best, index = d, i
				end
			end
			if best < 4 then
				index += 1
			end
		end
		self.waypoints = waypoints
		self.waypointIndex = math.min(index, #waypoints)
		self.lastMoveTo = nil
		self:_follow()
	end)
end

-- Stand still (and forget the path, so walking resumes cleanly afterwards).
function Bots:_stop()
	if self.humanoid then
		self.humanoid:Move(Vector3.zero)
	end
	self.waypoints = nil
	self.lastMoveTo = nil
end

function Bots:_follow()
	local waypoints = self.waypoints
	local root = self:_root()
	if not waypoints or not root then
		return
	end
	local waypoint = waypoints[self.waypointIndex]
	if not waypoint then
		return
	end
	-- Advance a little early so the walk flows from one waypoint into the next.
	while waypoint and flat(waypoint.Position - root.Position).Magnitude < 4 do
		self.waypointIndex += 1
		waypoint = waypoints[self.waypointIndex]
	end
	if not waypoint then
		self.waypoints = nil
		return
	end
	if waypoint.Action == Enum.PathWaypointAction.Jump then
		self.humanoid.Jump = true
	end
	-- (MoveTo gives up after 8s, so re-issue it now and then.)
	local now = os.clock()
	if self.lastMoveTo ~= waypoint.Position or now - (self.lastMoveAt or 0) > 4 then
		self.lastMoveTo = waypoint.Position
		self.lastMoveAt = now
		self.humanoid:MoveTo(waypoint.Position)
	end
end

--------------------------------------------------------------------------------
-- Shooting (slow lasers, like everyone else's AI)
--------------------------------------------------------------------------------
function Bots:_visible(from: Vector3, target): boolean
	losParams.FilterDescendantsInstances = { self.character, target.model, MechService.Folder }
	return Workspace:Raycast(from, target.position - from, losParams) == nil
end

function Bots:_shootAt(from: Vector3, at: Vector3, damage: number, mechDamage: number, ignore: { Instance }, speed: number)
	local character = self.character
	if character and character.Parent then
		-- On foot: raise the rifle, aim it, kick it (CharacterAnimator).
		local to = at - from
		character:SetAttribute("Aiming", true)
		character:SetAttribute("AimPitch", math.floor(math.deg(math.atan2(to.Y, Vector3.new(to.X, 0, to.Z).Magnitude)) + 0.5))
		character:SetAttribute("Shots", (character:GetAttribute("Shots") or 0) + 1)
		self.lastShotAt = os.clock()
	end
	local spread = CFrame.Angles(math.rad(rng:NextNumber(-B.Spread, B.Spread)), math.rad(rng:NextNumber(-B.Spread, B.Spread)), 0)
	local direction = (CFrame.lookAt(from, at) * spread).LookVector
	Projectiles.Fire({
		origin = from + direction * 2,
		direction = direction,
		speed = speed,
		range = B.FireRange + 40,
		pilotDamage = damage,
		mechDamage = mechDamage,
		ignore = ignore,
		hitsCreeps = true,
		color = self.api.Layout().bases[self.p.slot].color,
		width = 0.35,
	})
end

-- Nearest hostile thing: enemy pilots / mechs (api.Targets) and grunts.
function Bots:_nearestEnemy(from: Vector3, range: number, mechsOnly: boolean?)
	local best, bestDistance = nil, range
	for _, target in self.api.Targets() do
		if target.ownerSlot ~= self.p.slot and (not mechsOnly or target.isMech) then
			local distance = (target.position - from).Magnitude
			if distance < bestDistance then
				best, bestDistance = target, distance
			end
		end
	end
	if not mechsOnly then
		local creeps = Workspace:FindFirstChild("Creeps")
		for _, creep in (if creeps then creeps:GetChildren() else {}) do
			local humanoid = creep:FindFirstChildOfClass("Humanoid")
			local root = creep:FindFirstChild("HumanoidRootPart")
			if humanoid and humanoid.Health > 0 and root then
				local distance = (root.Position - from).Magnitude
				if distance < bestDistance then
					best, bestDistance = { model = creep, position = root.Position, isMech = false }, distance
				end
			end
		end
	end
	return best, bestDistance
end

--------------------------------------------------------------------------------
-- Prep: farm, bank, shop
--------------------------------------------------------------------------------
function Bots:_shop(t: number)
	if t < self.nextShop then
		return
	end
	self.nextShop = t + 0.6
	local offers = {}
	for _, offer in Shop.Offers(self.p) do
		local allowed = ALLOWED[offer.category]
		if allowed[offer.action] or (offer.optionId and allowed[offer.optionId]) then
			table.insert(offers, offer)
		end
	end
	if #offers == 0 then
		self.mode = "Farm"
		return
	end
	local offer = offers[rng:NextInteger(1, #offers)]
	self.api.Purchase(self.p, offer.action, offer.category, offer.optionId)
end

-- Lower the rifle a moment after the last shot.
function Bots:_relax()
	local character = self.character
	if character and self.lastShotAt and os.clock() - self.lastShotAt > 1.2 then
		self.lastShotAt = nil
		character:SetAttribute("Aiming", false)
	end
end

function Bots:_prep(t: number, root: BasePart)
	self:_relax()
	local p = self.p
	local base = self.api.Layout().bases[p.slot]
	local remaining = self.api.PhaseRemaining()

	-- Defend yourself against anything close.
	local enemy, distance = self:_nearestEnemy(root.Position, 40)
	if enemy and not enemy.isMech and t >= self.nextShot and self:_visible(root.Position + Vector3.new(0, 1.5, 0), enemy) then
		self.nextShot = t + 0.45
		self:_shootAt(root.Position + Vector3.new(0, 1.5, 0), enemy.position, 12, 6, { self.character }, 220)
	end
	local _ = distance

	if self.mode == "Shop" then
		if self.api.InBase(p, root.Position) then
			self:_stop()
			self:_shop(t)
		else
			self:_goTo(base.spawn.Position, t)
		end
		return
	end

	local goHome = p.carried >= B.CarryTarget or (p.carried > 0 and remaining < 45)
	if goHome or (self.mode == "Return") then
		self.mode = "Return"
		if self.api.InBase(p, root.Position) then
			self.mode = "Shop" -- banked by the Match server on arrival
			self.waypoints = nil
		else
			self:_goTo(base.spawn.Position, t)
		end
		return
	end

	-- Shards lying around nearby first.
	local nearestShard, shardDistance = nil, 45
	for _, shard in Economy.Shards() do
		local d = (shard.position - root.Position).Magnitude
		if d < shardDistance then
			nearestShard, shardDistance = shard, d
		end
	end
	if nearestShard then
		self:_goTo(nearestShard.position, t)
		return
	end

	-- Then the best crystal or deposit: nearest, but a richer one is worth a detour.
	local nearest, nearestDistance, bestScore = nil, math.huge, math.huge
	for _, crystal in Economy.Crystals() do
		local d = (crystal.position - root.Position).Magnitude
		local score = d / math.sqrt(math.max(crystal.value or 40, 1) / 40)
		if score < bestScore then
			nearest, nearestDistance, bestScore = crystal, d, score
		end
	end
	if not nearest then
		if p.carried > 0 then
			self.mode = "Return"
		end
		return
	end
	local eye = root.Position + Vector3.new(0, 1.5, 0)
	local target = nearest.position + Vector3.new(0, 2, 0)
	losParams.FilterDescendantsInstances = { self.character, Workspace:FindFirstChild("Scrap") :: Instance }
	local blocked = Workspace:Raycast(eye, target - eye, losParams)
	local clear = blocked == nil or blocked.Instance:GetAttribute("CrystalId") == nearest.id
	if nearestDistance <= B.HarvestRange + 4 and clear then
		self:_stop()
		Economy.DamageCrystal(nearest.id, B.HarvestDamagePerSecond * B.ThinkInterval)
		if t >= self.nextShot then
			self.nextShot = t + 0.3
			-- Visual only: a harmless bolt into the crystal.
			self:_shootAt(eye, target, 0, 0, { self.character }, 300)
		end
	else
		self:_goTo(nearest.position, t)
	end
end

--------------------------------------------------------------------------------
-- Battle: board and fight
--------------------------------------------------------------------------------
function Bots:_battle(t: number, root: BasePart)
	self:_relax()
	local p = self.p
	local mech = self.api.MechOf(p)
	local ownerId = self.api.OwnerId(p)

	if mech and mech:GetAttribute("PilotId") ~= ownerId then
		-- Walk to the mech and climb in.
		local mechRoot = mech.PrimaryPart
		if mechRoot and (mechRoot.Position - root.Position).Magnitude <= 14 * (mech:GetAttribute("Scale") or 1) then
			if MechService.SeatHumanoid(self.humanoid, mech, ownerId) then
				self.api.RegisterBotPilot(mech, self.humanoid)
			end
		elseif mechRoot then
			self:_goTo(mechRoot.Position, t)
		end
		return
	end

	if mech then
		self:_drive(t, mech)
		return
	end

	-- No mech (wrecked or stolen): go and take the nearest empty one.
	local free, freeDistance = nil, 260
	for _, other in MechService.Folder:GetChildren() do
		local otherRoot = other:IsA("Model") and other.PrimaryPart
		if otherRoot and not other:GetAttribute("Destroyed") and other:GetAttribute("PilotId") == 0 then
			local d = (otherRoot.Position - root.Position).Magnitude
			if d < freeDistance then
				free, freeDistance = other, d
			end
		end
	end
	if free then
		if freeDistance <= 14 * (free:GetAttribute("Scale") or 1) then
			if MechService.SeatHumanoid(self.humanoid, free, ownerId) then
				self.api.RegisterBotPilot(free, self.humanoid)
			end
		else
			self:_goTo(free.PrimaryPart.Position, t)
		end
		return
	end

	-- No mech: fight on foot.
	if self.humanoid.Sit then
		self.humanoid.Sit = false -- thrown clear of a wrecked mech
	end
	local enemy, distance = self:_nearestEnemy(root.Position, 160)
	if not enemy then
		return
	end
	if distance > 50 then
		self:_goTo(enemy.position, t)
	else
		self:_stop()
	end
	local eye = root.Position + Vector3.new(0, 1.5, 0)
	if t >= self.nextShot and self:_visible(eye, enemy) then
		self.nextShot = t + 0.4
		self:_shootAt(eye, enemy.position, 14, 8, { self.character }, 240)
	end
end

function Bots:_drive(t: number, mech: Model)
	local mechHumanoid = mech:FindFirstChildOfClass("Humanoid")
	local mechRoot = mech.PrimaryPart
	if not mechHumanoid or not mechRoot then
		return
	end
	local config = MechKit.BuildConfig(MechKit.Read(mech))
	mechHumanoid.WalkSpeed = config.Ground.SprintSpeed * 0.85
	mechHumanoid.AutoRotate = false

	local enemy, distance = self:_nearestEnemy(mechRoot.Position, 1000, true)
	if not enemy then
		enemy, distance = self:_nearestEnemy(mechRoot.Position, 1000)
	end
	if not enemy then
		mechHumanoid:Move(Vector3.zero)
		mech:SetAttribute("Spin", 0)
		return
	end

	local to = flat(enemy.position - mechRoot.Position)
	local dir = if to.Magnitude > 0.1 then to.Unit else mechRoot.CFrame.LookVector
	-- Close in, then circle-strafe at mid range.
	local move
	if distance > B.FireRange * 0.7 then
		move = dir
	else
		local side = if math.floor(t / 3) % 2 == 0 then 1 else -1
		move = (Vector3.new(-dir.Z, 0, dir.X) * side + dir * (if distance > 60 then 0.4 else -0.3)).Unit
	end
	mechHumanoid:Move(move)
	-- Turn smoothly toward the target (a constraint, not a CFrame snap).
	local align = mechRoot:FindFirstChild("BotAim") :: AlignOrientation?
	if not align then
		local attachment = Instance.new("Attachment")
		attachment.Name = "BotAimAttachment"
		attachment.Parent = mechRoot
		local newAlign = Instance.new("AlignOrientation")
		newAlign.Name = "BotAim"
		newAlign.Mode = Enum.OrientationAlignmentMode.OneAttachment
		newAlign.Attachment0 = attachment
		newAlign.MaxTorque = math.huge
		newAlign.Responsiveness = 12
		newAlign.PrimaryAxisOnly = false
		newAlign.Parent = mechRoot
		align = newAlign
	end
	(align :: AlignOrientation).CFrame = CFrame.lookAt(Vector3.zero, dir)

	local dashing = t < self.dashUntil
	if not dashing and rng:NextNumber() < B.DashChance * B.ThinkInterval then
		self.dashUntil = t + config.Dash.Duration
		mechRoot.AssemblyLinearVelocity += move * config.Dash.Speed * 0.8
		dashing = true
	end
	mech:SetAttribute("MoveState", if dashing then "Dashing" else "Sprinting")

	-- Fire when in range and in sight.
	local muzzle = mech:FindFirstChild("Muzzle", true)
	local from = if muzzle and muzzle:IsA("BasePart") then muzzle.Position else mechRoot.Position + Vector3.new(0, 4, 0)
	if distance <= B.FireRange and self:_visible(from, enemy) then
		mech:SetAttribute("Spin", 1)
		if t >= self.nextShot then
			self.nextShot = t + B.FireInterval
			local damage = B.Damage * config.KitScale.Damage
			self:_shootAt(from, enemy.position, damage, damage, { mech, self.character }, 500)
		end
	else
		mech:SetAttribute("Spin", 0)
	end
end

--------------------------------------------------------------------------------
-- Tick
--------------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt)
	local t = os.clock()
	for bot in bots do
		-- Follow the current path every frame (smooth), think every ThinkInterval.
		if bot.waypoints and bot.humanoid and bot.humanoid.Health > 0 and not bot.humanoid.SeatPart then
			bot:_follow()
		end
		bot.thinkTimer -= dt
		if bot.thinkTimer > 0 then
			continue
		end
		bot.thinkTimer = B.ThinkInterval
		local root = bot:_root()
		if not root then
			continue
		end
		local phase = bot.api.Phase()
		if phase == "Prep" then
			bot:_prep(t, root)
		elseif phase == "Battle" then
			bot:_battle(t, root)
		end
	end
end)

return Bots
