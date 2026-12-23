--[[
	MechFX
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechFX

	The loud, flashy effects for mechs: muzzle flashes, ejected casings, spark-spraying
	impacts, fireball explosions with shockwave rings and smoke, ground shockwaves,
	lightning, afterimages, and screen shake for anyone close. Shared by MountedGun,
	MechBeam, MechClient, MechAnimator, KitEffects and WeaponController (other players'
	mech shots). Everything is local, anchored, non-queryable and cleans itself up.

	STAR LEVELS make it all bigger and hotter. Each effect takes a star level (1-5) for
	the kit category that's doing it (weapons -> WeaponStars, specials -> SpecialStars,
	dashes / jets / stomps -> MovementStars, hull effects -> DefenseStars):
	  Power(stars)  1.0 at 1 star -> 2.4 at 5 (size, light, particle counts)
	  Tint(c, stars) colours run hotter toward white
	  3+ stars: tracers leave trails, explosions add a second ring
	  4+ stars: lightning crackles off impacts and explosions
	  5 stars:  everything adds a white-hot core flash
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local MechFX = {}

local WHITE = Color3.new(1, 1, 1)
local folder: Folder? = nil
local shakeHandler: ((Vector3) -> ())? = nil
local styleCache = {}

local function getFolder(): Folder
	if not folder or not folder.Parent then
		folder = Instance.new("Folder")
		folder.Name = "MechFX"
		folder.Parent = Workspace.CurrentCamera
	end
	return folder :: Folder
end

local function part(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	local writable: any = p
	for key, value in props do
		writable[key] = value
	end
	p.Parent = getFolder()
	return p
end

local function fade(p: BasePart, time: number, goal, style: Enum.EasingStyle?)
	goal = goal or {}
	goal.Transparency = 1
	TweenService:Create(p, TweenInfo.new(time, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
	Debris:AddItem(p, time + 0.05)
end

local function flashLight(position: Vector3, color: Color3, brightness: number, range: number, time: number)
	local holder = part({ Size = Vector3.one * 0.1, CFrame = CFrame.new(position), Transparency = 1 })
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = math.min(range, 60)
	light.Shadows = false
	light.Parent = holder
	TweenService:Create(light, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
	Debris:AddItem(holder, time + 0.05)
end

-- One-shot particle burst at a point.
local function burst(position: Vector3, props, count: number, lifetime: number)
	local holder = part({ Size = Vector3.one * 0.1, CFrame = CFrame.new(position), Transparency = 1 })
	local emitter = Instance.new("ParticleEmitter")
	emitter.Rate = 0
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	local writable: any = emitter
	for key, value in props do
		writable[key] = value
	end
	emitter.Parent = holder
	emitter:Emit(math.max(1, math.floor(count)))
	Debris:AddItem(holder, lifetime + 0.1)
end

local function sparks(position: Vector3, direction: Vector3?, color: Color3, count: number, speed: number)
	burst(position, {
		Color = ColorSequence.new(WHITE, color),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) }),
		Lifetime = NumberRange.new(0.15, 0.45),
		Speed = NumberRange.new(speed * 0.5, speed),
		SpreadAngle = if direction then Vector2.new(55, 55) else Vector2.new(180, 180),
		Acceleration = Vector3.new(0, -60, 0),
		Drag = 3,
		EmissionDirection = Enum.NormalId.Top,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Squash = NumberSequence.new(1.5),
	}, count, 0.5)
end

local function smoke(position: Vector3, radius: number, count: number)
	burst(position, {
		Color = ColorSequence.new(Color3.fromRGB(70, 64, 60), Color3.fromRGB(130, 122, 112)),
		LightEmission = 0,
		LightInfluence = 1,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, radius * 0.4), NumberSequenceKeypoint.new(1, radius * 1.1) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
		Lifetime = NumberRange.new(1.2, 2.2),
		Speed = NumberRange.new(radius * 0.3, radius * 0.8),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, radius * 0.4, 0),
		Drag = 2,
		RotSpeed = NumberRange.new(-40, 40),
		Rotation = NumberRange.new(0, 360),
	}, count, 2.3)
end

--------------------------------------------------------------------------------
-- Star levels
--------------------------------------------------------------------------------
-- A mech's star level for a kit category ("Weapon", "Special", "Movement", "Defense").
function MechFX.Stars(mech: Instance?, category: string): number
	if not mech then
		return 1
	end
	local stars = mech:GetAttribute("Kit" .. category .. "Stars")
	return if typeof(stars) == "number" then math.clamp(stars, 1, 5) else 1
end

function MechFX.Power(stars: number?): number
	return 1 + (math.clamp(stars or 1, 1, 5) - 1) * 0.35
end

function MechFX.Tint(color: Color3, stars: number?): Color3
	return color:Lerp(WHITE, (math.clamp(stars or 1, 1, 5) - 1) * 0.07)
end

-- The mech a player is piloting (for other players' mech shots).
function MechFX.MechOf(player: Player): Model?
	local mechs = Workspace:FindFirstChild("Mechs")
	if not mechs then
		return nil
	end
	for _, mech in mechs:GetChildren() do
		if mech:GetAttribute("PilotId") == player.UserId then
			return mech
		end
	end
	return nil
end

-- Screen shake: MechClient registers a handler (rotation kick in degrees).
function MechFX.SetShakeHandler(handler: ((Vector3) -> ())?)
	shakeHandler = handler
end

-- Shake the local camera if it's within `radius` of `position` (falls off with distance).
function MechFX.Shake(position: Vector3, strength: number, radius: number)
	local camera = Workspace.CurrentCamera
	if not shakeHandler or not camera then
		return
	end
	local distance = (camera.CFrame.Position - position).Magnitude
	if distance > radius then
		return
	end
	local k = strength * (1 - distance / radius) ^ 1.5
	shakeHandler(Vector3.new(-k, (math.random() * 2 - 1) * k * 0.5, (math.random() * 2 - 1) * k * 0.7))
end

--------------------------------------------------------------------------------
-- Guns
--------------------------------------------------------------------------------
-- A mech weapon's bullet style at a star level: thicker, longer, hotter, trailing at
-- 3+, and its impacts go through MechFX.Impact.
function MechFX.BulletStyle(base, stars: number)
	local key = tostring(base) .. ":" .. stars
	local cached = styleCache[key]
	if cached then
		return cached
	end
	local power = MechFX.Power(stars)
	local color = MechFX.Tint(base.Color, stars)
	local style = {
		Color = color,
		Width = base.Width * power ^ 0.8 * 1.3,
		Length = base.Length * power ^ 0.5,
		ConvergeTime = base.ConvergeTime,
		ImpactSize = (base.ImpactSize or 0.6) * power,
		Trail = if stars >= 3 then { Width = base.Width * 0.45 * power, Lifetime = 0.08 + 0.04 * stars } else base.Trail,
		OnImpact = function(position: Vector3, normal: Vector3)
			MechFX.Impact(position, normal, color, stars, base.ImpactSize or 0.6)
		end,
	}
	styleCache[key] = style
	return style
end

-- Muzzle flash: a star of light at the barrel, sparks out the front, a light pulse.
function MechFX.MuzzleFlash(muzzle: CFrame, color: Color3, stars: number, size: number?)
	local power = MechFX.Power(stars)
	local s = (size or 1) * power
	local hot = MechFX.Tint(color, stars + 1)
	local at = muzzle.Position + muzzle.LookVector * 0.8 * s
	local core = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.6 * s, CFrame = CFrame.new(at), Color = WHITE, Transparency = 0.05 })
	fade(core, 0.07, { Size = Vector3.one * 0.4 * s })
	for i = 0, 2 do
		local petal = part({
			Size = Vector3.new(0.35 * s, 0.35 * s, 3.2 * s),
			CFrame = CFrame.lookAt(at, at + muzzle.LookVector) * CFrame.Angles(0, 0, i * math.pi / 3) * CFrame.Angles(math.rad(14), 0, 0) * CFrame.new(0, 0, -1.2 * s),
			Color = hot,
			Transparency = 0.15,
		})
		fade(petal, 0.06, { Size = Vector3.new(0.05, 0.05, 4.2 * s) })
	end
	local spike = part({ Size = Vector3.new(0.5 * s, 0.5 * s, 5 * s), CFrame = CFrame.lookAt(at, at + muzzle.LookVector) * CFrame.new(0, 0, -2.2 * s), Color = color, Transparency = 0.2 })
	fade(spike, 0.05)
	flashLight(at, color, 6 * power, 18 * power, 0.08)
	if stars >= 2 then
		sparks(at, muzzle.LookVector, color, 2 + stars, 40 * power)
	end
end

-- Spent casing / heat cell flung from the side of the gun in a tumbling arc, glowing
-- and cooling as it goes.
function MechFX.Casing(from: CFrame, color: Color3, stars: number)
	local casing = part({
		Size = Vector3.new(0.3, 0.3, 0.7),
		CFrame = from,
		Color = MechFX.Tint(color, stars),
	})
	local side = from.RightVector * (5 + math.random() * 3)
	local apex = from.Position + side * 0.5 + Vector3.new(0, 3 + math.random() * 1.5, 0)
	local land = from.Position + side + Vector3.new(0, -4, 0)
	local spin = CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
	local up = TweenService:Create(casing, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(apex) * spin,
	})
	up.Completed:Connect(function()
		if casing.Parent then
			TweenService:Create(casing, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				CFrame = CFrame.new(land) * spin * spin,
				Transparency = 1,
			}):Play()
		end
	end)
	up:Play()
	TweenService:Create(casing, TweenInfo.new(0.45), { Color = Color3.fromRGB(60, 50, 45) }):Play()
	Debris:AddItem(casing, 0.55)
end

-- A hit: hot core, spark spray off the surface, a flash, lightning crackle at 4+.
function MechFX.Impact(position: Vector3, normal: Vector3, color: Color3, stars: number, size: number?)
	local power = MechFX.Power(stars)
	local s = (size or 0.6) * power
	local at = position + normal * 0.1
	local core = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * s * 1.4, CFrame = CFrame.new(at), Color = WHITE, Transparency = 0.05 })
	fade(core, 0.18, { Size = Vector3.one * s * 3.2 })
	local glow = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * s * 2.4, CFrame = CFrame.new(at), Color = color, Transparency = 0.35 })
	fade(glow, 0.3, { Size = Vector3.one * s * 5 })
	sparks(at, normal, color, 4 + stars * 3, 35 * power)
	if stars >= 3 then
		flashLight(at, color, 3 * power, 10 * power, 0.12)
	end
	if stars >= 4 then
		for _ = 1, stars - 3 do
			local out = (normal + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5)).Unit
			MechFX.Lightning(at, at + out * (3 + math.random() * 3) * power, color, 0.15 * power, 0.12)
		end
	end
end

--------------------------------------------------------------------------------
-- Explosions, shockwaves, lightning
--------------------------------------------------------------------------------
-- A ring lying flat on the ground (or facing `up`) that blasts outward.
function MechFX.Shockwave(position: Vector3, radius: number, color: Color3, time: number, thickness: number?, up: Vector3?)
	local axis = up or Vector3.yAxis
	local ring = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(thickness or 0.4, radius * 0.2, radius * 0.2),
		CFrame = CFrame.lookAt(position, position + axis) * CFrame.Angles(0, math.pi / 2, 0),
		Color = color,
		Transparency = 0.2,
		Material = Enum.Material.ForceField,
	})
	fade(ring, time, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Quint)
	local edge = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.15, radius * 0.2, radius * 0.2),
		CFrame = CFrame.lookAt(position, position + axis) * CFrame.Angles(0, math.pi / 2, 0),
		Color = MechFX.Tint(color, 4),
		Transparency = 0.5,
	})
	fade(edge, time * 0.8, { Size = Vector3.new(0.05, radius * 2.1, radius * 2.1) }, Enum.EasingStyle.Quint)
end

-- Fireball, shockwave(s), smoke, sparks, a light flash and screen shake.
function MechFX.Explosion(position: Vector3, radius: number, color: Color3, stars: number)
	local power = MechFX.Power(stars)
	local r = radius * (0.8 + 0.2 * power)
	local fire = Color3.fromRGB(255, 150, 50)
	local core = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * r * 0.5, CFrame = CFrame.new(position), Color = WHITE, Transparency = 0 })
	fade(core, 0.2, { Size = Vector3.one * r * 1.4 })
	local ball = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * r * 0.6, CFrame = CFrame.new(position), Color = fire:Lerp(color, 0.4), Transparency = 0.1 })
	fade(ball, 0.45, { Size = Vector3.one * r * 2.2 })
	local outer = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * r, CFrame = CFrame.new(position), Color = color, Transparency = 0.4, Material = Enum.Material.ForceField })
	fade(outer, 0.55, { Size = Vector3.one * r * 2.8 })
	MechFX.Shockwave(position, r * 1.8, color, 0.45)
	if stars >= 3 then
		MechFX.Shockwave(position + Vector3.new(0, 0.5, 0), r * 2.6, fire, 0.7, 0.25)
	end
	sparks(position, nil, fire, 12 + stars * 6, 60 * power)
	smoke(position, r, 6 + stars * 2)
	flashLight(position, fire, 12 * power, 30 * power, 0.35)
	if stars >= 4 then
		for _ = 1, 2 + stars do
			local out = Vector3.new(math.random() - 0.5, math.random() * 0.6, math.random() - 0.5).Unit
			MechFX.Lightning(position, position + out * r * (1.2 + math.random()), color, 0.25, 0.2)
		end
	end
	MechFX.Shake(position, 4 * power, r * 8)
end

-- A jagged electric bolt between two points.
function MechFX.Lightning(from: Vector3, to: Vector3, color: Color3, width: number, time: number)
	local points = { from }
	local segments = math.clamp(math.floor((to - from).Magnitude / 2), 3, 10)
	local jitter = math.max((to - from).Magnitude / segments, 0.6)
	for i = 1, segments - 1 do
		local p = from:Lerp(to, i / segments)
		table.insert(points, p + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * jitter)
	end
	table.insert(points, to)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local length = (b - a).Magnitude
		if length > 0.05 then
			local bolt = part({ Size = Vector3.new(width, width, length), CFrame = CFrame.lookAt(a:Lerp(b, 0.5), b), Color = WHITE, Transparency = 0 })
			fade(bolt, time, { Size = Vector3.new(width * 0.2, width * 0.2, length) })
			local halo = part({ Size = Vector3.new(width * 3, width * 3, length), CFrame = bolt.CFrame, Color = color, Transparency = 0.5 })
			fade(halo, time * 1.3)
		end
	end
end

-- Neon ghost of a model's big parts, left behind and fading (dashes, blinks).
function MechFX.Afterimage(model: Model, color: Color3, time: number, maxParts: number?)
	local count = 0
	local limit = maxParts or 30
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Transparency < 0.9 and descendant.Size.Magnitude > 2 then
			count += 1
			if count > limit then
				break
			end
			local ghost = part({ Size = descendant.Size, CFrame = descendant.CFrame, Color = color, Transparency = 0.45, Material = Enum.Material.ForceField })
			fade(ghost, time, { Size = descendant.Size * 1.08 })
		end
	end
end

-- Dust kicked up off the ground in a ring (footfalls, landings, stomps).
function MechFX.Dust(position: Vector3, radius: number, count: number)
	burst(position, {
		Color = ColorSequence.new(Color3.fromRGB(150, 138, 118)),
		LightEmission = 0,
		LightInfluence = 1,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, radius * 0.25), NumberSequenceKeypoint.new(1, radius * 0.7) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) }),
		Lifetime = NumberRange.new(0.6, 1.2),
		Speed = NumberRange.new(radius * 1.5, radius * 3),
		SpreadAngle = Vector2.new(80, 80),
		EmissionDirection = Enum.NormalId.Top,
		Drag = 4,
		Acceleration = Vector3.new(0, 2, 0),
	}, count, 1.3)
end

-- Is this player the one we're drawing for?
function MechFX.IsLocal(player: Player?): boolean
	return player == Players.LocalPlayer
end

return MechFX
