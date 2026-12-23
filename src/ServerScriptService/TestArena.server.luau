--[[
	TestArena
	Type:     Script
	Location: ServerScriptService > TestArena

	Builds a movement test arena in Workspace.TestArena every time the server starts.
	Everything is generated from code, so it stays in sync through Rojo. By default it
	only builds in Studio, so it never ships to the live game by accident.

	To keep a copy in your place: press Play, copy Workspace.TestArena, stop, paste.

	LAYOUT (you spawn at the centre facing north / -Z)
	  North  : Sprint/bhop runway with distance markers, slide lane with bars to slide under
	  East   : Slope ramps 10-60 deg, slide hill, drop tower with ladder, conveyor,
	           moving platform, elevator
	  West   : Crouch tunnels (7 / 5.5 / 4.5 / 4 studs), long low tunnel, ceiling bonk,
	           gap jumps
	  South  : Walls - long wall, angled walls, V corners, pillar field, obstacle
	           heights, stair heights
	  S-East : Shooting range - dummies at 25/50/100/175 studs, a strafing dummy, backstop
	  Far S  : Mech targets - unpiloted dummy mechs (plain, Electrified, strafing Fortified)
	           facing north (vent on the back). They rebuild 3s after being destroyed.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local SETTINGS = {
	Enabled = true,
	StudioOnly = true, -- Only build when playtesting in Studio.
	Origin = Vector3.new(0, 20, 0), -- Arena floor height. Raised so it never z-fights a Baseplate.
	DisableOtherSpawns = true, -- Spawn on the arena instead of the place's other SpawnLocations.
	RespawnPlayers = true, -- Respawn anyone who loaded in before the arena existed.
}

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
if MatchConfig.Mode ~= "TestArena" then
	return -- a match builds its own map (ServerScriptService > Match)
end
if not SETTINGS.Enabled or (SETTINGS.StudioOnly and not RunService:IsStudio()) then
	return
end

local O = SETTINGS.Origin
local RAMP_THICKNESS = 1

local COLORS = {
	Floor = Color3.fromRGB(92, 94, 100),
	Spawn = Color3.fromRGB(60, 160, 255),
	Runway = Color3.fromRGB(255, 255, 255),
	RunwayAlt = Color3.fromRGB(255, 170, 40),
	Slope = Color3.fromRGB(120, 180, 110),
	Steep = Color3.fromRGB(200, 80, 70),
	Slide = Color3.fromRGB(90, 140, 220),
	Tunnel = Color3.fromRGB(150, 120, 200),
	Wall = Color3.fromRGB(170, 170, 160),
	Obstacle = Color3.fromRGB(220, 160, 80),
	Gap = Color3.fromRGB(230, 220, 90),
	Moving = Color3.fromRGB(80, 200, 200),
	Tower = Color3.fromRGB(140, 140, 150),
	Sign = Color3.fromRGB(35, 35, 40),
}

--------------------------------------------------------------------------------
-- Helpers (all positions are relative to SETTINGS.Origin; floor top is y = 0)
--------------------------------------------------------------------------------
local function makePart(className: string, props): BasePart
	local part = Instance.new(className) :: BasePart
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.SmoothPlastic
	local writable: any = part
	local parent = props.Parent
	for key, value in props do
		if key ~= "Parent" then
			writable[key] = value
		end
	end
	part.Parent = parent
	return part
end

-- Visual-only part: no collision, invisible to raycasts (so movement probes ignore it).
local function ghost(props): BasePart
	props.CanCollide = false
	props.CanQuery = false
	props.CanTouch = false
	return makePart("Part", props)
end

local function folder(name: string, parent: Instance): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

-- Axis-aligned box between two corners.
local function block(parent: Instance, name: string, a: Vector3, b: Vector3, color: Color3): BasePart
	local min = a:Min(b)
	local max = a:Max(b)
	return makePart("Part", {
		Name = name,
		Size = max - min,
		CFrame = CFrame.new(O + (min + max) / 2),
		Color = color,
		Parent = parent,
	})
end

-- Vertical wall from point a to point b (y ignored) standing on the floor.
local function wall(parent: Instance, name: string, a: Vector3, b: Vector3, height: number, thickness: number, color: Color3)
	local flatA = Vector3.new(a.X, 0, a.Z)
	local flatB = Vector3.new(b.X, 0, b.Z)
	local center = O + (flatA + flatB) / 2 + Vector3.new(0, height / 2, 0)
	return makePart("Part", {
		Name = name,
		Size = Vector3.new(thickness, height, (flatB - flatA).Magnitude),
		CFrame = CFrame.lookAt(center, center + (flatB - flatA)),
		Color = color,
		Parent = parent,
	})
end

--[[
	Sloped slab whose TOP surface runs exactly from `low` to `high` along its centreline,
	so the low end meets the floor flush and the high end meets a plateau flush.
]]
local function ramp(parent: Instance, name: string, low: Vector3, high: Vector3, width: number, color: Color3)
	local direction = high - low
	local center = O + (low + high) / 2
	local cframe = CFrame.lookAt(center, center + direction) * CFrame.new(0, -RAMP_THICKNESS / 2, 0)
	return makePart("Part", {
		Name = name,
		Size = Vector3.new(width, RAMP_THICKNESS, direction.Magnitude),
		CFrame = cframe,
		Color = color,
		Parent = parent,
	})
end

local function label(adornee: BasePart, text: string, studsOffset: Vector3, size: Vector2?)
	local s = size or Vector2.new(16, 3.5)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.new(s.X, 0, s.Y, 0) -- scale = studs: stays world-sized
	gui.StudsOffset = studsOffset
	gui.MaxDistance = 300
	gui.LightInfluence = 0
	gui.Parent = adornee

	local text_ = Instance.new("TextLabel")
	text_.Size = UDim2.fromScale(1, 1)
	text_.BackgroundColor3 = Color3.new(0, 0, 0)
	text_.BackgroundTransparency = 0.35
	text_.TextColor3 = Color3.new(1, 1, 1)
	text_.TextScaled = true
	text_.Font = Enum.Font.GothamBold
	text_.Text = text
	text_.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.15, 0)
	corner.Parent = text_
end

-- Signpost standing at `base` with a floating label.
local function sign(parent: Instance, text: string, base: Vector3, height: number?)
	local h = height or 6
	local post = ghost({
		Name = "Sign",
		Size = Vector3.new(0.4, h, 0.4),
		CFrame = CFrame.new(O + base + Vector3.new(0, h / 2, 0)),
		Color = COLORS.Sign,
		Parent = parent,
	})
	label(post, text, Vector3.new(0, h / 2 + 2, 0))
	return post
end

-- Physically moving platform on a servo PrismaticConstraint (so characters ride it).
local function slider(parent: Instance, name: string, size: Vector3, center: Vector3, axis: CFrame, color: Color3)
	local anchor = ghost({
		Name = name .. "Anchor",
		Size = Vector3.one,
		CFrame = CFrame.new(O + center),
		Transparency = 1,
		Parent = parent,
	})
	local platform = makePart("Part", {
		Name = name,
		Size = size,
		CFrame = CFrame.new(O + center),
		Color = color,
		Anchored = false,
		Parent = parent,
	})
	local a0 = Instance.new("Attachment")
	a0.CFrame = axis -- an Attachment's X axis is the prismatic's slide axis
	a0.Parent = anchor
	local a1 = Instance.new("Attachment")
	a1.CFrame = axis
	a1.Parent = platform

	local prismatic = Instance.new("PrismaticConstraint")
	prismatic.Attachment0 = a0
	prismatic.Attachment1 = a1
	prismatic.ActuatorType = Enum.ActuatorType.Servo
	prismatic.ServoMaxForce = 1e9
	prismatic.Speed = 12
	prismatic.Parent = platform
	return platform, prismatic
end

local function oscillate(prismatic: PrismaticConstraint, a: number, b: number, pause: number)
	task.spawn(function()
		local target = b
		while prismatic.Parent do
			prismatic.TargetPosition = target
			task.wait(math.abs(b - a) / prismatic.Speed + pause)
			target = if target == b then a else b
		end
	end)
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------
local existing = Workspace:FindFirstChild("TestArena")
if existing then
	existing:Destroy()
end
local arena = Instance.new("Folder")
arena.Name = "TestArena"

-- FLOOR + SPAWN ---------------------------------------------------------------
local base = folder("Base", arena)
block(base, "Floor", Vector3.new(-350, -2, -350), Vector3.new(350, 0, 350), COLORS.Floor)
local spawn = Instance.new("SpawnLocation")
spawn.Name = "ArenaSpawn"
spawn.Anchored = true
spawn.Size = Vector3.new(10, 1, 10)
spawn.CFrame = CFrame.new(O + Vector3.new(0, -0.3, 0)) -- 0.2 above the floor, faces north (-Z)
spawn.Color = COLORS.Spawn
spawn.Material = Enum.Material.SmoothPlastic
spawn.TopSurface = Enum.SurfaceType.Smooth
spawn.Neutral = true
spawn.Duration = 0
spawn.Parent = base
sign(base, "SPAWN\nN: runway  E: slopes  W: tunnels  S: walls", Vector3.new(6, 0, 6), 5)

-- NORTH: RUNWAY ---------------------------------------------------------------
do
	local runway = folder("Runway", arena)
	sign(runway, "RUNWAY 500 studs\nsprint / bhop / strafe", Vector3.new(-14, 0, -18))
	for d = 0, 500, 25 do
		local z = -20 - d
		local color = if d % 100 == 0 then COLORS.RunwayAlt else COLORS.Runway
		for _, x in { -12, 12 } do
			local pole = ghost({
				Name = "Marker" .. d,
				Size = Vector3.new(0.6, 3, 0.6),
				CFrame = CFrame.new(O + Vector3.new(x, 1.5, z)),
				Color = color,
				Material = Enum.Material.Neon,
				Parent = runway,
			})
			if x == 12 and d % 50 == 0 then
				label(pole, tostring(d), Vector3.new(0, 3, 0), Vector2.new(4, 2))
			end
		end
		if d > 0 and d % 100 == 0 then
			-- Overhead arch (non-colliding) so you can feel speed in your peripheral vision.
			ghost({
				Name = "Arch" .. d,
				Size = Vector3.new(25, 0.8, 0.8),
				CFrame = CFrame.new(O + Vector3.new(0, 14, z)),
				Color = COLORS.RunwayAlt,
				Material = Enum.Material.Neon,
				Parent = runway,
			})
		end
	end

	-- Slide lane: bars with their underside at 4.4 studs; standing height is ~5.2.
	local lane = folder("SlideLane", arena)
	sign(lane, "SLIDE LANE\nbars at 4.4: slide or crouch under", Vector3.new(-24, 0, -40))
	for z = -60, -460, -50 do
		block(lane, "Bar", Vector3.new(-30, 4.4, z - 0.5), Vector3.new(-18, 5.2, z + 0.5), COLORS.Slide)
		block(lane, "PostL", Vector3.new(-31, 0, z - 0.5), Vector3.new(-30, 5.2, z + 0.5), COLORS.Slide)
		block(lane, "PostR", Vector3.new(-18, 0, z - 0.5), Vector3.new(-17, 5.2, z + 0.5), COLORS.Slide)
	end
end

-- EAST: SLOPES ----------------------------------------------------------------
do
	local slopes = folder("Slopes", arena)
	local height = 12
	for i, angle in { 10, 20, 30, 40, 50, 60 } do
		local x = 40 + (i - 1) * 20
		local length = height / math.tan(math.rad(angle))
		local startZ = -30
		local topZ = startZ - length
		local color = if angle > 50 then COLORS.Steep else COLORS.Slope
		ramp(slopes, "Ramp" .. angle, Vector3.new(x, 0, startZ), Vector3.new(x, height, topZ), 14, color)
		block(slopes, "Top" .. angle, Vector3.new(x - 7, 0, topZ - 16), Vector3.new(x + 7, height, topZ), color)
		local text = angle .. "°"
		if angle == 50 then
			text ..= "\n(walk limit)"
		elseif angle > 50 then
			text ..= "\n(too steep)"
		end
		sign(slopes, text, Vector3.new(x, 0, startZ + 6), 4)
	end

	-- Slide hill: walk up 15 deg, slide down 25 deg into a long runout.
	local hill = folder("SlideHill", arena)
	local hx, h = 175, 30
	local upEnd = -30 - h / math.tan(math.rad(15))
	local downStart = upEnd - 20
	local downEnd = downStart - h / math.tan(math.rad(25))
	ramp(hill, "Up15", Vector3.new(hx, 0, -30), Vector3.new(hx, h, upEnd), 24, COLORS.Slope)
	block(hill, "Plateau", Vector3.new(hx - 12, 0, downStart), Vector3.new(hx + 12, h, upEnd), COLORS.Slope)
	ramp(hill, "Down25", Vector3.new(hx, 0, downEnd), Vector3.new(hx, h, downStart), 24, COLORS.Slide)
	sign(hill, "SLIDE HILL\nwalk up 15°, slide down 25°", Vector3.new(hx, 0, -22))

	-- Drop tower: climb the truss, jump off ledges at 15 / 30 / 45 / 60.
	local tower = folder("DropTower", arena)
	block(tower, "Core", Vector3.new(224, 0, -66), Vector3.new(236, 60, -54), COLORS.Tower)
	-- Flush with the ladder face (z = -54) so climbers don't bonk on an overhang at the top.
	block(tower, "Top", Vector3.new(220, 59, -70), Vector3.new(240, 60, -54), COLORS.Tower)
	makePart("TrussPart", {
		Name = "Ladder",
		Size = Vector3.new(2, 60, 2),
		CFrame = CFrame.new(O + Vector3.new(230, 30, -53)),
		Color = COLORS.Tower,
		Parent = tower,
	})
	for _, ledge in { 15, 30, 45 } do
		local part = block(tower, "Ledge" .. ledge, Vector3.new(222, ledge - 1, -54), Vector3.new(228, ledge, -46), COLORS.Obstacle)
		label(part, ledge .. " stud drop", Vector3.new(0, 2.5, 0), Vector2.new(8, 2))
	end
	sign(tower, "DROP TOWER\nclimb the ladder (tests hand-off)\nland hard (tests landing kick)", Vector3.new(238, 0, -44))

	-- Moving things: conveyor, sliding platform, elevator.
	local moving = folder("Moving", arena)
	local conveyor = block(moving, "Conveyor", Vector3.new(274, 0, -100), Vector3.new(286, 1, -20), COLORS.Moving)
	conveyor.AssemblyLinearVelocity = Vector3.new(0, 0, -20) -- anchored + velocity = conveyor
	sign(moving, "CONVEYOR 20 st/s north", Vector3.new(280, 0, -14))

	local _, sliding = slider(moving, "MovingPlatform", Vector3.new(14, 1, 14), Vector3.new(290, 3, -150), CFrame.identity, COLORS.Moving)
	oscillate(sliding, -25, 25, 1.5)
	sign(moving, "MOVING PLATFORM\njump on, run, jump off", Vector3.new(290, 0, -138))

	local _, lift = slider(
		moving,
		"Elevator",
		Vector3.new(10, 1, 10),
		Vector3.new(320, 0.6, -60),
		CFrame.Angles(0, 0, math.pi / 2), -- slide axis = up
		COLORS.Moving
	)
	oscillate(lift, 0, 25, 2)
	block(moving, "ElevatorLanding", Vector3.new(326, 0, -65), Vector3.new(336, 26.1, -55), COLORS.Tower)
	sign(moving, "ELEVATOR", Vector3.new(320, 0, -50))
end

-- WEST: TUNNELS, CEILINGS, GAPS -------------------------------------------------
do
	local tunnels = folder("Tunnels", arena)
	for i, clear in { 7, 5.5, 4.5, 4 } do
		local x = -60 - (i - 1) * 20
		local color = if clear < 5.2 then COLORS.Tunnel else COLORS.Wall
		block(tunnels, "WallL", Vector3.new(x - 6, 0, -70), Vector3.new(x - 5, clear, -30), color)
		block(tunnels, "WallR", Vector3.new(x + 5, 0, -70), Vector3.new(x + 6, clear, -30), color)
		block(tunnels, "Roof", Vector3.new(x - 6, clear, -70), Vector3.new(x + 6, clear + 1, -30), color)
		local text = "CEILING " .. clear .. "\n" .. (if clear < 5.2 then "crouch / slide" else "stand")
		sign(tunnels, text, Vector3.new(x, 0, -24), 4)
	end

	-- Long low tunnel: release crouch inside; you should stay crouched until you're out.
	local lx = -150
	block(tunnels, "LongWallL", Vector3.new(lx - 6, 0, -150), Vector3.new(lx - 5, 4, -30), COLORS.Tunnel)
	block(tunnels, "LongWallR", Vector3.new(lx + 5, 0, -150), Vector3.new(lx + 6, 4, -30), COLORS.Tunnel)
	block(tunnels, "LongRoof", Vector3.new(lx - 6, 4, -150), Vector3.new(lx + 6, 5, -30), COLORS.Tunnel)
	sign(tunnels, "LONG LOW TUNNEL (4)\nslide in, release crouch:\nyou must stay crouched", Vector3.new(lx, 0, -24), 4)

	-- Ceiling bonk: jump under a 7-stud ceiling.
	local bonk = folder("CeilingBonk", arena)
	block(bonk, "Ceiling", Vector3.new(-95, 7, -115), Vector3.new(-65, 8, -85), COLORS.Tunnel)
	for _, corner in { Vector2.new(-95, -115), Vector2.new(-66, -115), Vector2.new(-95, -86), Vector2.new(-66, -86) } do
		block(bonk, "Post", Vector3.new(corner.X, 0, corner.Y), Vector3.new(corner.X + 1, 7, corner.Y + 1), COLORS.Tunnel)
	end
	sign(bonk, "CEILING BONK (7)\njump under it", Vector3.new(-80, 0, -80), 4)

	-- Gap jumps: platforms 6 high, gaps growing. ~12 = sprint jump, ~18 = needs momentum, 26 = dash.
	local gaps = folder("GapJumps", arena)
	local gx = -200
	ramp(gaps, "Ramp", Vector3.new(gx, 0, -30 + 6 / math.tan(math.rad(20))), Vector3.new(gx, 6, -30), 16, COLORS.Gap)
	block(gaps, "Start", Vector3.new(gx - 8, 0, -50), Vector3.new(gx + 8, 6, -30), COLORS.Gap)
	sign(gaps, "GAP JUMPS\n~12 sprint · ~18 momentum · 26 dash", Vector3.new(gx, 0, -8))
	local z = -50
	for _, gap in { 8, 12, 15, 18, 22, 26 } do
		z -= gap
		local platform = block(gaps, "Gap" .. gap, Vector3.new(gx - 8, 0, z - 12), Vector3.new(gx + 8, 6, z), COLORS.Gap)
		label(platform, gap .. " stud gap", Vector3.new(0, 5, 0), Vector2.new(8, 2))
		z -= 12
	end
end

-- SOUTH: WALLS ------------------------------------------------------------------
do
	local walls = folder("Walls", arena)

	-- Long wall: run along it / angle into it; you should slide, not stick.
	wall(walls, "LongWall", Vector3.new(-40, 0, 40), Vector3.new(-40, 0, 260), 14, 2, COLORS.Wall)
	sign(walls, "LONG WALL\nrun into it at an angle: slide, don't stick", Vector3.new(-30, 0, 44))

	-- Angled walls across your path at 30 and 60 degrees.
	for i, angle in { 30, 60 } do
		local center = Vector3.new((i - 1) * 40, 0, 90)
		local dir = Vector3.new(math.sin(math.rad(angle)), 0, math.cos(math.rad(angle)))
		wall(walls, "Angled" .. angle, center - dir * 20, center + dir * 20, 12, 2, COLORS.Wall)
		sign(walls, angle .. "° WALL", center + Vector3.new(0, 0, -16), 4)
	end

	-- V corners opening toward spawn: 90 and 45 degree.
	for i, opening in { 90, 45 } do
		local apex = Vector3.new(80 + (i - 1) * 50, 0, 130)
		local half = math.rad(opening / 2)
		for _, side in { -1, 1 } do
			local arm = Vector3.new(side * math.sin(half), 0, -math.cos(half)) * 30
			wall(walls, "Corner" .. opening, apex, apex + arm, 12, 2, COLORS.Wall)
		end
		sign(walls, opening .. "° CORNER\nrun into it", apex + Vector3.new(0, 0, -34), 4)
	end

	-- Pillar field: thin geometry the wall probes can miss.
	local pillars = folder("PillarField", walls)
	for x = -10, 30, 5 do
		for zz = 150, 190, 5 do
			block(pillars, "Pillar", Vector3.new(x - 0.3, 0, zz - 0.3), Vector3.new(x + 0.3, 12, zz + 0.3), COLORS.Wall)
		end
	end
	sign(walls, "PILLAR FIELD\nthin poles: weave / strafe through", Vector3.new(10, 0, 143))

	-- Obstacle heights: which can you step onto, which block you?
	for i, h in { 0.5, 1, 1.5, 2, 2.5, 3 } do
		local x = -10 + (i - 1) * 12
		local crate = block(walls, "Obstacle" .. h, Vector3.new(x - 4, 0, 220), Vector3.new(x + 4, h, 224), COLORS.Obstacle)
		label(crate, h .. " tall", Vector3.new(0, h / 2 + 2, 0), Vector2.new(6, 1.8))
	end
	sign(walls, "OBSTACLE HEIGHTS\nstep-up vs. blocked", Vector3.new(-22, 0, 214))

	-- Stairs with different step heights.
	for i, step in { 0.5, 1, 1.5 } do
		local x = 60 + (i - 1) * 20
		for k = 1, 8 do
			block(walls, "Step", Vector3.new(x - 5, 0, 160 + (k - 1) * 2.5), Vector3.new(x + 5, k * step, 160 + k * 2.5), COLORS.Obstacle)
		end
		block(walls, "Landing", Vector3.new(x - 5, 0, 180), Vector3.new(x + 5, 8 * step, 190), COLORS.Obstacle)
		sign(walls, "STAIRS\n" .. step .. " per step", Vector3.new(x, 0, 154), 4)
	end
end

-- SOUTH-EAST: SHOOTING RANGE -----------------------------------------------------
do
	local range = folder("ShootingRange", arena)
	local DUMMY_COLOR = Color3.fromRGB(200, 205, 215)
	local HEAD_COLOR = Color3.fromRGB(255, 170, 70)

	-- Simple target rig: Humanoid + R6-style body. Respawns 2s after dying.
	-- `placement()` returns where to stand it (re-evaluated on respawn, so moving targets work).
	local function dummy(parent: Instance, name: string, placement: () -> CFrame, weldTo: BasePart?)
		local function build()
			local base = placement()
			local model = Instance.new("Model")
			model.Name = name
			local parts = {}
			local function body(partName: string, size: Vector3, offset: Vector3, color: Color3)
				local p = makePart("Part", {
					Name = partName,
					Size = size,
					CFrame = base * CFrame.new(offset),
					Color = color,
					Anchored = weldTo == nil,
					Massless = true,
					Parent = model,
				})
				table.insert(parts, p)
				return p
			end
			local root = body("HumanoidRootPart", Vector3.new(2, 2, 1), Vector3.new(0, 3, 0), DUMMY_COLOR)
			root.Transparency = 1
			root.CanCollide = false
			body("Torso", Vector3.new(2, 2, 1), Vector3.new(0, 3, 0), DUMMY_COLOR)
			body("Head", Vector3.new(1.2, 1.2, 1.2), Vector3.new(0, 4.6, 0), HEAD_COLOR)
			body("Left Arm", Vector3.new(1, 2, 1), Vector3.new(-1.5, 3, 0), DUMMY_COLOR)
			body("Right Arm", Vector3.new(1, 2, 1), Vector3.new(1.5, 3, 0), DUMMY_COLOR)
			body("Left Leg", Vector3.new(1, 2, 1), Vector3.new(-0.5, 1, 0), DUMMY_COLOR)
			body("Right Leg", Vector3.new(1, 2, 1), Vector3.new(0.5, 1, 0), DUMMY_COLOR)
			model.PrimaryPart = root

			if weldTo then
				for _, p in parts do
					local weld = Instance.new("WeldConstraint")
					weld.Part0 = weldTo
					weld.Part1 = p
					weld.Parent = p
				end
			end

			local humanoid = Instance.new("Humanoid")
			humanoid.RequiresNeck = false -- no joints in this rig
			humanoid.EvaluateStateMachine = false -- it's a target, not a character
			humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
			humanoid.DisplayName = "Dummy"
			humanoid.Parent = model

			local respawning = false
			humanoid.HealthChanged:Connect(function(health)
				if health <= 0 and not respawning then
					respawning = true
					task.delay(2, function()
						model:Destroy()
						if parent.Parent then
							build()
						end
					end)
				end
			end)

			model.Parent = parent
			if weldTo then
				for _, p in parts do
					if p:IsDescendantOf(Workspace) then
						p:SetNetworkOwner(nil)
					end
				end
			end
		end
		build()
	end

	-- Firing line (visual strip, no collision) and backstop.
	ghost({
		Name = "FiringLine",
		Size = Vector3.new(120, 0.05, 0.6),
		CFrame = CFrame.new(O + Vector3.new(250, 0.03, 50)),
		Color = COLORS.RunwayAlt,
		Material = Enum.Material.Neon,
		Parent = range,
	})
	block(range, "Backstop", Vector3.new(180, 0, 240), Vector3.new(320, 20, 242), COLORS.Wall)
	sign(range, "SHOOTING RANGE (face south)\n1 AR · 2 pistol · 3 knife · 4 sniper · RMB aim", Vector3.new(184, 0, 46))

	-- Static dummies in rows at 25 / 50 / 100 / 175 studs from the firing line.
	for _, distance in { 25, 50, 100, 175 } do
		local z = 50 + distance
		for _, x in { 220, 250, 280 } do
			local cf = CFrame.new(O + Vector3.new(x, 0, z))
			dummy(range, "Dummy" .. distance, function()
				return cf
			end)
		end
		sign(range, distance .. " studs", Vector3.new(200, 0, z), 3)
	end

	-- Strafing dummy on a moving platform at 75 studs.
	local platform, strafer = slider(range, "StrafePlatform", Vector3.new(4, 1, 4), Vector3.new(250, 0.6, 125), CFrame.identity, COLORS.Moving)
	oscillate(strafer, -40, 40, 0.5)
	dummy(range, "StrafingDummy", function()
		return platform.CFrame * CFrame.new(0, 0.5, 0)
	end, platform)
	sign(range, "MOVING TARGET", Vector3.new(200, 0, 125), 3)
end

arena.Parent = Workspace

-- Moving platforms simulate on the server so every client sees the same motion.
for _, descendant in arena:GetDescendants() do
	if descendant:IsA("BasePart") and not descendant.Anchored then
		descendant:SetNetworkOwner(nil)
	end
end

--------------------------------------------------------------------------------
-- Spawning
--------------------------------------------------------------------------------
if SETTINGS.DisableOtherSpawns then
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("SpawnLocation") and not descendant:IsDescendantOf(arena) then
			descendant.Enabled = false
		end
	end
end

if SETTINGS.RespawnPlayers then
	for _, player in Players:GetPlayers() do
		if player.Character then
			player:LoadCharacter()
		end
	end
end

--------------------------------------------------------------------------------
-- Mech targets: unpiloted dummy mechs to test the mech kit against
--------------------------------------------------------------------------------
do
	local Mechs = ReplicatedStorage:WaitForChild("Mechs")
	local MechBuilder = require(Mechs:WaitForChild("MechBuilder"))
	local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
	local CharacterBody = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("Bodies"):WaitForChild("CharacterBody"))
	local mechsFolder = Workspace:WaitForChild("Mechs")
	local targets = folder("MechTargets", arena)
	sign(targets, "MECH TARGETS\nplain · electrified (don't touch) · strafing fortified\nvent on the back", Vector3.new(60, 0, 268), 5)

	local function spawnDummy(name: string, position: Vector3, kit, strafe: boolean)
		local loadout = MechKit.Sanitize(kit)
		local config = MechKit.BuildConfig(loadout)
		local feet = O + position
		local mech = MechBuilder.Build(config, 0, CFrame.lookAt(feet, feet + Vector3.new(0, 0, -1)))
		mech.Name = name
		mech.Parent = mechsFolder
		CharacterBody.ApplyPhysicalProperties(mech, config)
		local root = mech.PrimaryPart
		if root then
			pcall(function()
				root:SetNetworkOwner(nil)
			end)
		end
		local humanoid = mech:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.AutoRotate = false
		end
		if strafe and humanoid then
			humanoid.WalkSpeed = 22
			task.spawn(function()
				local direction = 1
				while mech.Parent and not mech:GetAttribute("Destroyed") do
					humanoid:Move(Vector3.new(direction, 0, 0), false)
					task.wait(2.5)
					direction = -direction
				end
			end)
		end
		mech.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				task.delay(3, spawnDummy, name, position, kit, strafe)
			end
		end)
	end

	spawnDummy("TargetMech", Vector3.new(80, 0, 300), {}, false)
	spawnDummy("ElectrifiedMech", Vector3.new(130, 0, 300), { Defense = "Electrified" }, false)
	spawnDummy("StrafingMech", Vector3.new(180, 0, 330), { Defense = "Fortified" }, true)
end

print("[TestArena] Built at", O)
