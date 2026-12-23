--[[
	BulletRenderer
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > Client > BulletRenderer

	Client-side bullet simulation and visuals. Bullets are real projectiles: each
	frame they advance speed * dt along their path and a raycast covers that segment,
	so nothing is skipped at high speed or low FPS.

	The TRUE path starts at the camera (so shots land on the crosshair). The VISUAL
	bolt starts at the gun's muzzle and merges onto the true path within
	Bullet.ConvergeTime, so it looks like it leaves the barrel.

	Used for your own shots (with an onHit callback that reports to the server) and
	for other players' replicated shots (visual only).
]]

local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local BulletRenderer = {}
BulletRenderer.__index = BulletRenderer

function BulletRenderer.new(config)
	local self = setmetatable({}, BulletRenderer)
	self.config = config
	self.bullets = {}

	self.folder = Instance.new("Folder")
	self.folder.Name = "ClientBullets"
	self.folder.Parent = Workspace

	self._connection = RunService.RenderStepped:Connect(function(dt)
		self:_step(math.min(dt, 0.1))
	end)
	return self
end

--[[
	shot = {
		origin: Vector3, direction: Vector3 (unit), speed: number, range: number,
		visualStart: Vector3,          -- where the bolt is drawn from (muzzle)
		style: { Color, Width, Length, ConvergeTime, ImpactSize?, Trail: { Width, Lifetime }?,
		         OnImpact: ((position, normal) -> ())? },  -- custom impact (mech weapons: MechFX)
		ignore: { Instance },          -- e.g. the shooter's character
		onHit: ((RaycastResult) -> ())?,
	}
]]
function BulletRenderer:Spawn(shot)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = { self.folder, Workspace.CurrentCamera }
	for _, instance in shot.ignore or {} do
		table.insert(ignore, instance)
	end
	params.FilterDescendantsInstances = ignore

	local style = shot.style
	local part = Instance.new("Part")
	part.Name = "Bullet"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = style.Color
	part.Size = Vector3.new(style.Width, style.Width, 0.05)
	part.CFrame = CFrame.lookAt(shot.visualStart, shot.visualStart + shot.direction)
	part.Parent = self.folder

	-- Optional lingering trail from the muzzle to the bolt (fades after the bullet lands).
	local trail = nil
	if style.Trail then
		trail = part:Clone()
		trail.Name = "Trail"
		trail.Transparency = 0.35
		trail.Size = Vector3.new(style.Trail.Width, style.Trail.Width, 0.05)
		trail.Parent = self.folder
	end

	table.insert(self.bullets, {
		origin = shot.origin,
		direction = shot.direction,
		speed = shot.speed,
		range = shot.range,
		offset = shot.visualStart - shot.origin,
		style = style,
		params = params,
		onHit = shot.onHit,
		part = part,
		trail = trail,
		trailStart = shot.visualStart,
		t = 0,
	})
end

-- Spark at a surface. Public so other effects (knife hits) can reuse it.
function BulletRenderer:Impact(position: Vector3, normal: Vector3, color: Color3, size: number?)
	local E = self.config.Effects
	local impactSize = size or E.ImpactSize
	local spark = Instance.new("Part")
	spark.Name = "Impact"
	spark.Shape = Enum.PartType.Ball
	spark.Anchored = true
	spark.CanCollide = false
	spark.CanQuery = false
	spark.CanTouch = false
	spark.CastShadow = false
	spark.Material = Enum.Material.Neon
	spark.Color = color
	spark.Size = Vector3.one * impactSize
	spark.CFrame = CFrame.new(position + normal * 0.05)
	spark.Parent = self.folder

	TweenService:Create(
		spark,
		TweenInfo.new(E.ImpactLifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.one * 0.05, Transparency = 1 }
	):Play()
	Debris:AddItem(spark, E.ImpactLifetime + 0.05)
end

function BulletRenderer:_step(dt: number)
	local bullets = self.bullets
	for i = #bullets, 1, -1 do
		local b = bullets[i]
		local previous = math.min(b.speed * b.t, b.range)
		b.t += dt
		local distance = math.min(b.speed * b.t, b.range)

		local from = b.origin + b.direction * previous
		local to = b.origin + b.direction * distance
		local result = if distance > previous then Workspace:Raycast(from, to - from, b.params) else nil

		local headTrue = if result then result.Position else to
		local traveled = (headTrue - b.origin).Magnitude
		local finished = result ~= nil or distance >= b.range

		-- Visual: offset from the true path shrinks to zero over ConvergeTime.
		local style = b.style
		local converge = math.max(0, 1 - b.t / style.ConvergeTime)
		local head = headTrue + b.offset * converge
		local length = math.max(math.min(style.Length, traveled), 0.05)
		local center = head - b.direction * (length / 2)
		b.part.Size = Vector3.new(style.Width, style.Width, length)
		b.part.CFrame = CFrame.lookAt(center, center + b.direction)

		if b.trail then
			local span = head - b.trailStart
			if span.Magnitude > 0.05 then
				b.trail.Size = Vector3.new(style.Trail.Width, style.Trail.Width, span.Magnitude)
				b.trail.CFrame = CFrame.lookAt(b.trailStart + span / 2, head)
			end
		end

		if finished then
			if result then
				if style.OnImpact then
					style.OnImpact(result.Position, result.Normal)
				else
					self:Impact(result.Position, result.Normal, style.Color, style.ImpactSize)
				end
				if b.onHit then
					task.spawn(b.onHit, result)
				end
			end
			b.part:Destroy()
			if b.trail then
				local lifetime = style.Trail.Lifetime
				TweenService:Create(b.trail, TweenInfo.new(lifetime, Enum.EasingStyle.Quad), {
					Transparency = 1,
					Size = Vector3.new(0.02, 0.02, b.trail.Size.Z),
				}):Play()
				Debris:AddItem(b.trail, lifetime + 0.05)
			end
			table.remove(bullets, i)
		end
	end
end

function BulletRenderer:GetFolder(): Folder
	return self.folder
end

function BulletRenderer:Destroy()
	self._connection:Disconnect()
	self.folder:Destroy()
	table.clear(self.bullets)
end

return BulletRenderer
