--[[
	KitEffects
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > KitEffects

	Draws the mech kit's server events (Mechs > Remotes > Effect) on this client:
	  Rocket / RocketHit   homing rockets, flown with the same steering as the server
	  Laser                Sunder Laser beam
	  Emp                  expanding shockwave
	  DomeUp               flash as a dome forms (the dome itself is a real part)
	  Blink                afterimage at the start, flash at the end
	  Shock                electric arc (Electrified hull retaliation)
	  Deflect              a parried bolt flying back
	  BarrierBreak         shards where a barrier shattered
	  Bolt / BoltHit       slow server lasers (base turrets, grunts, AI)
	  WallBreak            a destroyed building wall piece bursting into chunks + dust
	Everything is local, anchored, non-queryable and cleaned up after itself.
]]

local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local KitEffects = {}
KitEffects.__index = KitEffects

local function rotateTowards(current: Vector3, target: Vector3, maxAngle: number): Vector3
	local angle = math.acos(math.clamp(current:Dot(target), -1, 1))
	if angle <= maxAngle or angle < 1e-4 then
		return target
	end
	local axis = current:Cross(target)
	if axis.Magnitude < 1e-4 then
		return current
	end
	return (CFrame.fromAxisAngle(axis.Unit, maxAngle) * current).Unit
end

function KitEffects.new(kitConfig, effectRemote: RemoteEvent)
	local self = setmetatable({}, KitEffects)
	self.kit = kitConfig
	self.rockets = {}
	self.bolts = {}
	self.folder = Instance.new("Folder")
	self.folder.Name = "KitEffects"
	self.folder.Parent = Workspace.CurrentCamera
	self._connections = {
		effectRemote.OnClientEvent:Connect(function(kind, payload)
			if typeof(kind) == "string" and typeof(payload) == "table" then
				self:Play(kind, payload)
			end
		end),
		RunService.RenderStepped:Connect(function(dt)
			self:_stepRockets(math.min(dt, 0.1))
			self:_stepBolts(math.min(dt, 0.1))
		end),
	}
	return self
end

function KitEffects:_part(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	local writable: any = p
	for key, value in props do
		writable[key] = value
	end
	p.Parent = self.folder
	return p
end

function KitEffects:_fade(part: BasePart, time: number, goal)
	goal = goal or {}
	goal.Transparency = 1
	TweenService:Create(part, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
	Debris:AddItem(part, time + 0.05)
end

-- A straight bar of light between two points.
function KitEffects:Line(from: Vector3, to: Vector3, width: number, color: Color3, time: number)
	local length = (to - from).Magnitude
	if length < 0.05 then
		return
	end
	local part = self:_part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(length, width, width),
		CFrame = CFrame.lookAt(from:Lerp(to, 0.5), to) * CFrame.Angles(0, math.pi / 2, 0),
		Color = color,
		Transparency = 0.1,
	})
	self:_fade(part, time, { Size = Vector3.new(length, width * 0.2, width * 0.2) })
end

-- A jagged arc (electric) between two points.
function KitEffects:Arc(from: Vector3, to: Vector3, color: Color3)
	local points = { from }
	local segments = 6
	for i = 1, segments - 1 do
		local p = from:Lerp(to, i / segments)
		table.insert(points, p + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 2.5)
	end
	table.insert(points, to)
	for i = 1, #points - 1 do
		self:Line(points[i], points[i + 1], 0.35, color, 0.25)
	end
end

function KitEffects:Burst(position: Vector3, radius: number, color: Color3, time: number)
	local ball = self:_part({
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 1,
		CFrame = CFrame.new(position),
		Color = color,
		Transparency = 0.2,
	})
	self:_fade(ball, time, { Size = Vector3.one * radius * 2 })
end

function KitEffects:Play(kind: string, payload)
	local K = self.kit
	if kind == "Rocket" then
		self:_spawnRocket(payload)
	elseif kind == "RocketHit" then
		local rocket = self.rockets[payload.id]
		if rocket then
			self.rockets[payload.id] = nil
			rocket.part:Destroy()
		end
		if typeof(payload.position) == "Vector3" then
			self:Burst(payload.position, K.Rockets.SplashRadius, K.Rockets.Color, 0.35)
		end
	elseif kind == "Laser" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			local L = K.LaserPulse
			self:Line(payload.from, payload.to, L.Radius * 2, L.Color, L.BeamTime)
			self:Line(payload.from, payload.to, L.Radius * 0.7, Color3.new(1, 1, 1), L.BeamTime * 0.7)
			self:Burst(payload.to, 6, L.Color, 0.3)
		end
	elseif kind == "Emp" then
		if typeof(payload.position) == "Vector3" then
			local E = K.Emp
			local ring = self:_part({
				Shape = Enum.PartType.Ball,
				Material = Enum.Material.ForceField,
				Size = Vector3.one * 2,
				CFrame = CFrame.new(payload.position),
				Color = E.Color,
				Transparency = 0,
			})
			self:_fade(ring, 0.5, { Size = Vector3.one * E.Radius * 2 })
			self:Burst(payload.position, 6, E.Color, 0.25)
		end
	elseif kind == "DomeUp" then
		if typeof(payload.position) == "Vector3" then
			self:Burst(payload.position, payload.radius or K.Dome.Radius, K.Dome.Color, 0.4)
		end
	elseif kind == "Blink" then
		self:Blink(payload.from, payload.to)
	elseif kind == "Shock" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			self:Arc(payload.from, payload.to, K.Electrified and Color3.fromRGB(120, 200, 255) or Color3.new(1, 1, 1))
		end
	elseif kind == "Deflect" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			self:Line(payload.from, payload.to, 0.3, Color3.fromRGB(200, 240, 255), 0.2)
			self:Burst(payload.from, 2.5, Color3.fromRGB(200, 240, 255), 0.15)
		end
	elseif kind == "Bolt" then
		if typeof(payload.origin) == "Vector3" and typeof(payload.velocity) == "Vector3" then
			local width = payload.width or 0.45
			local color = if typeof(payload.color) == "Color3" then payload.color else Color3.new(1, 0.3, 0.3)
			local part = self:_part({
				Size = Vector3.new(width, width, 5),
				CFrame = CFrame.lookAt(payload.origin, payload.origin + payload.velocity),
				Color = color,
			})
			local speed = payload.velocity.Magnitude
			self.bolts[payload.id] = {
				part = part,
				position = payload.origin,
				velocity = payload.velocity,
				life = (payload.range or 200) / math.max(speed, 1),
				color = color,
			}
		end
	elseif kind == "BoltHit" then
		local bolt = self.bolts[payload.id]
		if bolt then
			self.bolts[payload.id] = nil
			bolt.part:Destroy()
			if typeof(payload.position) == "Vector3" then
				self:Burst(payload.position, 1.6, bolt.color, 0.15)
			end
		end
	elseif kind == "WallBreak" then
		if typeof(payload.cframe) == "CFrame" and typeof(payload.size) == "Vector3" then
			self:WallBreak(payload.cframe, payload.size, if typeof(payload.color) == "Color3" then payload.color else Color3.fromRGB(150, 140, 125))
		end
	elseif kind == "BarrierBreak" then
		local mech = payload.mech
		local barrier = typeof(mech) == "Instance" and mech:FindFirstChild("Barrier", true)
		if barrier and barrier:IsA("BasePart") then
			for _ = 1, 10 do
				local shard = self:_part({
					Size = Vector3.new(1.5, 1.5, 0.2),
					CFrame = barrier.CFrame * CFrame.new((math.random() - 0.5) * 12, (math.random() - 0.5) * 12, 0),
					Color = Color3.fromRGB(110, 220, 255),
					Transparency = 0.2,
				})
				local drift = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 8
				self:_fade(shard, 0.5, { CFrame = shard.CFrame + drift })
			end
		end
	end
end

function KitEffects:WallBreak(cframe: CFrame, size: Vector3, color: Color3)
	local count = math.clamp(math.floor(size.X * size.Y / 12), 4, 12)
	for _ = 1, count do
		local chunk = Vector3.new(math.random() * 1.6 + 0.6, math.random() * 1.2 + 0.5, math.random() * 1.2 + 0.4)
		local start = cframe * CFrame.new((math.random() - 0.5) * size.X, (math.random() - 0.5) * size.Y, 0)
		local piece = self:_part({
			Size = chunk,
			CFrame = start * CFrame.Angles(math.random() * 3, math.random() * 3, 0),
			Color = color,
			Material = Enum.Material.Concrete,
			Transparency = 0,
		})
		local fling = Vector3.new((math.random() - 0.5) * 8, -math.random() * 6 - 2, (math.random() - 0.5) * 8)
		self:_fade(piece, 0.9, {
			CFrame = start * CFrame.new(fling) * CFrame.Angles(math.random() * 6, math.random() * 6, 0),
		})
	end
	-- A puff of dust.
	local dust = self:_part({
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 2,
		CFrame = cframe,
		Color = Color3.fromRGB(170, 160, 145),
		Material = Enum.Material.SmoothPlastic,
		Transparency = 0.4,
	})
	self:_fade(dust, 0.7, { Size = Vector3.one * math.max(size.X, size.Y) * 1.2 })
end

function KitEffects:Blink(from, to)
	if typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" then
		return
	end
	local color = Color3.fromRGB(90, 255, 230)
	-- Afterimage where you were, a streak, and a flash where you land.
	local ghost = self:_part({
		Size = Vector3.new(8, 16, 6),
		CFrame = CFrame.lookAt(from, to),
		Color = color,
		Material = Enum.Material.ForceField,
		Transparency = 0.1,
	})
	self:_fade(ghost, 0.4)
	self:Line(from, to, 1.2, color, 0.25)
	self:Burst(to, 7, color, 0.3)
end

--------------------------------------------------------------------------------
-- Rockets (same steering as the server; RocketHit snaps them to the real result)
--------------------------------------------------------------------------------
function KitEffects:_spawnRocket(payload)
	if typeof(payload.origin) ~= "Vector3" or typeof(payload.velocity) ~= "Vector3" then
		return
	end
	local R = self.kit.Rockets
	local part = self:_part({
		Size = Vector3.new(0.6, 0.6, 2.2),
		CFrame = CFrame.lookAt(payload.origin, payload.origin + payload.velocity),
		Color = R.Color,
	})
	local trail = Instance.new("Trail")
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.25, 1)
	a0.Parent = part
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.25, 1)
	a1.Parent = part
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = 0.35
	trail.Color = ColorSequence.new(R.Color, Color3.fromRGB(90, 90, 90))
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.LightEmission = 0.6
	trail.Parent = part
	self.rockets[payload.id] = {
		part = part,
		position = payload.origin,
		velocity = payload.velocity,
		target = payload.target,
		aimPoint = payload.aimPoint,
		age = 0,
	}
end

local function targetPosition(target: Instance?): Vector3?
	if typeof(target) ~= "Instance" or not target.Parent then
		return nil
	end
	local hull = target:FindFirstChild("Hull")
	if hull and hull:IsA("BasePart") then
		return hull.Position
	end
	local root = (if target:IsA("Model") then target.PrimaryPart else nil) or target:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

function KitEffects:_stepRockets(dt: number)
	local R = self.kit.Rockets
	local maxTurn = math.rad(R.TurnRate) * dt
	for id, rocket in self.rockets do
		rocket.age += dt
		if rocket.age > R.Lifetime + 1 then
			self.rockets[id] = nil
			rocket.part:Destroy()
			continue
		end
		local aim = targetPosition(rocket.target) or rocket.aimPoint
		local dir = rocket.velocity.Unit
		local speed = math.min(R.Speed, rocket.velocity.Magnitude + R.Speed * 2 * dt)
		if typeof(aim) == "Vector3" then
			local to = aim - rocket.position
			if to.Magnitude > 0.5 then
				dir = rotateTowards(dir, to.Unit, maxTurn)
			end
		end
		rocket.velocity = dir * speed
		rocket.position += rocket.velocity * dt
		rocket.part.CFrame = CFrame.lookAt(rocket.position, rocket.position + dir)
	end
end

function KitEffects:_stepBolts(dt: number)
	for id, bolt in self.bolts do
		bolt.life -= dt
		if bolt.life <= 0 then
			self.bolts[id] = nil
			bolt.part:Destroy()
			continue
		end
		bolt.position += bolt.velocity * dt
		bolt.part.CFrame = CFrame.lookAt(bolt.position, bolt.position + bolt.velocity)
	end
end

function KitEffects:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self.folder:Destroy()
end

return KitEffects
