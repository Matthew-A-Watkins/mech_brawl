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
	  Stomp                a mech's ground slam: shockwave rings, dust, sparks, shake
	Everything is local, anchored, non-queryable and cleaned up after itself.

	The big kit moments go through MechFX and scale with the `stars` the server sends
	(the star level of the category doing it): rocket fireballs with shockwaves, a
	thick laser with a white-hot core and lightning, EMP rings and arcs, blink streaks,
	electric arcs, slams.
]]

local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local MechFX = require(script.Parent:WaitForChild("MechFX"))

local KitEffects = {}
KitEffects.__index = KitEffects

local function starsOf(payload): number
	return if typeof(payload.stars) == "number" then math.clamp(payload.stars, 1, 5) else 1
end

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
			local radius = if typeof(payload.radius) == "number" then payload.radius else K.Rockets.SplashRadius
			MechFX.Explosion(payload.position, radius, K.Rockets.Color, starsOf(payload))
		end
	elseif kind == "Laser" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			self:Kamehameha(payload.from, payload.to, starsOf(payload), payload.radius)
		end
	elseif kind == "Emp" then
		if typeof(payload.position) == "Vector3" then
			local E = K.Emp
			local stars = starsOf(payload)
			local power = MechFX.Power(stars)
			local radius = if typeof(payload.radius) == "number" then payload.radius else E.Radius
			local ring = self:_part({
				Shape = Enum.PartType.Ball,
				Material = Enum.Material.ForceField,
				Size = Vector3.one * 2,
				CFrame = CFrame.new(payload.position),
				Color = E.Color,
				Transparency = 0,
			})
			self:_fade(ring, 0.5, { Size = Vector3.one * radius * 2 })
			MechFX.Shockwave(payload.position, radius, E.Color, 0.5, 0.6)
			if stars >= 3 then
				MechFX.Shockwave(payload.position + Vector3.new(0, 4, 0), radius * 0.8, E.Color, 0.35, 0.3, Vector3.new(0.3, 1, 0.2).Unit)
			end
			-- Lightning forks out to the edge of the pulse.
			for i = 1, 4 + stars * 2 do
				local angle = i / (4 + stars * 2) * math.pi * 2 + math.random() * 0.4
				local out = Vector3.new(math.cos(angle), math.random() * 0.5 - 0.1, math.sin(angle))
				MechFX.Lightning(payload.position + Vector3.new(0, 4, 0), payload.position + out * radius * (0.6 + math.random() * 0.4), E.Color, 0.25 * power, 0.3)
			end
			self:Burst(payload.position, 8 * power, Color3.new(1, 1, 1), 0.2)
			MechFX.Shake(payload.position, 3 * power, radius * 3)
		end
	elseif kind == "DomeUp" then
		if typeof(payload.position) == "Vector3" then
			local radius = payload.radius or K.Dome.Radius
			self:Burst(payload.position, radius, K.Dome.Color, 0.4)
			MechFX.Shockwave(payload.position, radius * 1.3, K.Dome.Color, 0.5, 0.5)
		end
	elseif kind == "Blink" then
		self:Blink(payload.from, payload.to, starsOf(payload))
	elseif kind == "Shock" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			local stars = starsOf(payload)
			local color = Color3.fromRGB(120, 200, 255)
			for _ = 1, 1 + math.floor(stars / 2) do
				MechFX.Lightning(payload.from, payload.to, color, 0.3 * MechFX.Power(stars), 0.3)
			end
			MechFX.Impact(payload.to, Vector3.yAxis, color, stars, 1)
		end
	elseif kind == "Deflect" then
		if typeof(payload.from) == "Vector3" and typeof(payload.to) == "Vector3" then
			local stars = starsOf(payload)
			local color = MechFX.Tint(Color3.fromRGB(200, 240, 255), stars)
			self:Line(payload.from, payload.to, 0.3 * MechFX.Power(stars), color, 0.2)
			MechFX.Impact(payload.from, (payload.to - payload.from).Unit, color, stars, 0.8)
		end
	elseif kind == "Stomp" then
		if typeof(payload.position) == "Vector3" then
			-- Ground slam: rings tearing outward, dust, sparks, a jolt for everyone near.
			local stars = starsOf(payload)
			local power = MechFX.Power(stars)
			local radius = if typeof(payload.radius) == "number" then payload.radius else 20
			local color = MechFX.Tint(Color3.fromRGB(255, 170, 80), stars)
			local ground = payload.position + Vector3.new(0, 0.3, 0)
			MechFX.Shockwave(ground, radius * (0.9 + 0.15 * power), color, 0.45, 0.6)
			if stars >= 3 then
				MechFX.Shockwave(ground, radius * 1.5, Color3.fromRGB(200, 190, 170), 0.8, 0.3)
			end
			MechFX.Dust(ground, 3 * power, 14 + stars * 4)
			self:Burst(ground, 5 * power, Color3.new(1, 1, 1), 0.18)
			if stars >= 5 then
				for i = 1, 8 do
					local angle = i / 8 * math.pi * 2
					MechFX.Lightning(ground, ground + Vector3.new(math.cos(angle), 0.1, math.sin(angle)) * radius, color, 0.3, 0.3)
				end
			end
			MechFX.Shake(ground, 5 * power, radius * 5)
		end
	elseif kind == "Bolt" then
		if typeof(payload.origin) == "Vector3" and typeof(payload.velocity) == "Vector3" then
			local width = payload.width or 0.45
			local color = if typeof(payload.color) == "Color3" then payload.color else Color3.new(1, 0.3, 0.3)
			local part = self:_part({
				Size = Vector3.new(width, width, payload.length or 5),
				CFrame = CFrame.lookAt(payload.origin, payload.origin + payload.velocity),
				Color = color,
			})
			if payload.rocket then
				-- Grunt rocket: a smoke trail so you can see it coming and dodge.
				local smoke = Instance.new("ParticleEmitter")
				smoke.Color = ColorSequence.new(Color3.fromRGB(120, 115, 110))
				smoke.Rate = 60
				smoke.Lifetime = NumberRange.new(0.5, 0.9)
				smoke.Speed = NumberRange.new(0.5, 1.5)
				smoke.Size = NumberSequence.new(0.6, 2)
				smoke.Transparency = NumberSequence.new(0.3, 1)
				smoke.EmissionDirection = Enum.NormalId.Back
				smoke.Parent = part
			end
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
				if typeof(payload.radius) == "number" then
					self:Burst(payload.position, payload.radius, Color3.fromRGB(255, 140, 60), 0.35)
					self:Burst(payload.position, payload.radius * 0.5, Color3.fromRGB(255, 230, 160), 0.2)
				else
					self:Burst(payload.position, 1.6, bolt.color, 0.15)
				end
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

--[[
	Sunder Laser: a sustained, massive beam. Swells in fast, holds and rolls with energy
	rings racing down it, blasts at the muzzle and at the end (several times while it
	holds), shakes everyone nearby, then collapses. Stars make it fatter and hotter.
]]
function KitEffects:Kamehameha(from: Vector3, to: Vector3, stars: number, hitRadius: number?)
	local L = self.kit.LaserPulse
	local power = MechFX.Power(stars)
	local color = MechFX.Tint(L.Color, stars)
	local length = (to - from).Magnitude
	if length < 1 then
		return
	end
	local direction = (to - from).Unit
	local width = math.max((hitRadius or L.Radius) * 2, 4) * (1.1 + 0.25 * power)
	local hold = L.BeamTime
	local grow, shrink = 0.07, 0.3
	local total = grow + hold + shrink
	local mid = from:Lerp(to, 0.5)
	local cylinder = CFrame.lookAt(mid, to) * CFrame.Angles(0, math.pi / 2, 0)

	local layers = {
		{ part = self:_part({ Shape = Enum.PartType.Cylinder, Color = color, Transparency = 0.45, Material = Enum.Material.ForceField }), scale = 1.35 },
		{ part = self:_part({ Shape = Enum.PartType.Cylinder, Color = color, Transparency = 0.15 }), scale = 1 },
		{ part = self:_part({ Shape = Enum.PartType.Cylinder, Color = color:Lerp(Color3.new(1, 1, 1), 0.6), Transparency = 0.05 }), scale = 0.6 },
		{ part = self:_part({ Shape = Enum.PartType.Cylinder, Color = Color3.new(1, 1, 1), Transparency = 0 }), scale = 0.3 },
	}
	-- Big energy ball at the muzzle and a shockwave blown back off it.
	local ball = self:_part({ Shape = Enum.PartType.Ball, Color = Color3.new(1, 1, 1), Transparency = 0.05 })
	local ballGlow = self:_part({ Shape = Enum.PartType.Ball, Color = color, Transparency = 0.35 })
	MechFX.Shockwave(from, width * 2.2, color, 0.4, 0.5, direction)
	MechFX.Shockwave(from - direction * 3, width * 1.5, Color3.new(1, 1, 1), 0.3, 0.3, direction)
	MechFX.Explosion(to, width * 0.9, color, stars)
	MechFX.Shake(from, 9 * power, 260)

	local started = os.clock()
	local nextRing, nextBlast, nextBolt = 0, 0.18, 0
	local connection: RBXScriptConnection? = nil
	local function step()
		local t = os.clock() - started
		if t >= total then
			if connection then
				connection:Disconnect()
			end
			for _, layer in layers do
				layer.part:Destroy()
			end
			ball:Destroy()
			ballGlow:Destroy()
			return
		end
		-- Width envelope: snap open (overshooting), hold with a rolling pulse, collapse.
		local k
		if t < grow then
			local x = t / grow
			k = 1 + 0.25 * math.sin(x * math.pi) - (1 - x) ^ 2
		elseif t < grow + hold then
			k = 1 + math.sin(t * 38) * 0.06 + math.sin(t * 11) * 0.05
		else
			local x = (t - grow - hold) / shrink
			k = (1 - x) ^ 2
		end
		for _, layer in layers do
			local w = width * layer.scale * math.max(k, 0.02)
			layer.part.Size = Vector3.new(length, w, w)
			layer.part.CFrame = cylinder
		end
		local b = width * 1.3 * math.max(k, 0.02)
		ball.Size = Vector3.one * b * 0.8
		ball.CFrame = CFrame.new(from)
		ballGlow.Size = Vector3.one * b * 1.3
		ballGlow.CFrame = CFrame.new(from)

		if t < grow + hold then
			-- Energy rings racing down the beam.
			if t >= nextRing then
				nextRing = t + 0.06
				local ring = self:_part({
					Shape = Enum.PartType.Cylinder,
					Size = Vector3.new(0.4, width * 1.6, width * 1.6),
					CFrame = CFrame.lookAt(from, to) * CFrame.Angles(0, math.pi / 2, 0),
					Color = color:Lerp(Color3.new(1, 1, 1), 0.4),
					Transparency = 0.3,
					Material = Enum.Material.ForceField,
				})
				local travel = math.min(length, 140)
				TweenService:Create(ring, TweenInfo.new(0.35, Enum.EasingStyle.Linear), {
					CFrame = CFrame.lookAt(from + direction * travel, to) * CFrame.Angles(0, math.pi / 2, 0),
					Size = Vector3.new(0.2, width * 2.4, width * 2.4),
					Transparency = 1,
				}):Play()
				Debris:AddItem(ring, 0.4)
			end
			-- The end keeps detonating while it holds.
			if t >= nextBlast then
				nextBlast = t + 0.16
				MechFX.Explosion(to + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * width * 0.6, width * 0.6, color, math.max(1, stars - 1))
			end
			-- Lightning crawling over the beam (more with stars).
			if t >= nextBolt then
				nextBolt = t + 0.1 - 0.012 * stars
				local at = from:Lerp(to, math.random())
				local out = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5).Unit
				MechFX.Lightning(at + out * width * 0.4, at + out * width * (1 + math.random()), color, 0.35 * power, 0.12)
			end
			MechFX.Shake(from, 1.2 * power, 200)
		end
	end
	step() -- sized and placed before the first frame draws
	connection = RunService.RenderStepped:Connect(step)
end

function KitEffects:Blink(from, to, stars: number?)
	if typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" then
		return
	end
	stars = stars or 1
	local color = MechFX.Tint(Color3.fromRGB(90, 255, 230), stars)
	MechFX.Shockwave(to, 6 + 3 * MechFX.Power(stars), color, 0.35, 0.3, (to - from).Unit)
	if stars >= 3 then
		MechFX.Lightning(from, to, color, 0.3, 0.3)
	end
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
	local stars = starsOf(payload)
	local power = MechFX.Power(stars)
	local part = self:_part({
		Size = Vector3.new(0.6, 0.6, 2.2) * power ^ 0.6,
		CFrame = CFrame.lookAt(payload.origin, payload.origin + payload.velocity),
		Color = MechFX.Tint(R.Color, stars),
	})
	-- Exhaust: sparks streaming out the back, more with stars.
	local exhaust = Instance.new("ParticleEmitter")
	exhaust.Color = ColorSequence.new(Color3.new(1, 1, 1), R.Color)
	exhaust.LightEmission = 1
	exhaust.Rate = 40 + 20 * stars
	exhaust.Lifetime = NumberRange.new(0.15, 0.3)
	exhaust.Speed = NumberRange.new(8, 14)
	exhaust.SpreadAngle = Vector2.new(12, 12)
	exhaust.EmissionDirection = Enum.NormalId.Back
	exhaust.Size = NumberSequence.new(0.5 * power, 0)
	exhaust.Parent = part
	local trail = Instance.new("Trail")
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.25, 1)
	a0.Parent = part
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.25, 1)
	a1.Parent = part
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	a0.Position = Vector3.new(0, 0.25 * power, 1)
	a1.Position = Vector3.new(0, -0.25 * power, 1)
	trail.Lifetime = 0.35 + 0.1 * stars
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
