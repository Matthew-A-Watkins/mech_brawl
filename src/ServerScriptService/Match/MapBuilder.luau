--[[
	MapBuilder
	Type:     ModuleScript
	Location: ServerScriptService > Match > MapBuilder

	Generates the match map (MatchConfig.Map) into Workspace.MatchMap + Terrain:

	  * 4 bases on the diagonals, each a flat bowl ringed by mountains (Terrain rock,
	    taller than a mech can jet) with one opening facing the city. Each base has a
	    spawn pad, a mech bay, an upgrade terminal (ProximityPrompt), a turret spot and,
	    until the battle starts, a forcefield dome that stops shots from outside.
	  * Recently hit by a catastrophe: some collapsed top storeys and blast holes,
	    burnt / flipped cars among the abandoned ones, dead or toppled streetlights,
	    craters, rubble, smoke columns, fires and a dusty haze (knobs in
	    MatchConfig.Map). The ground is terrain (grass outside, asphalt in the city).
	  * The city in the middle: a 5 x 4 grid of big blocks with 40-stud asphalt streets
	    (mechs fit in the streets, not the buildings or the 12-stud alleys). Commercial
	    blocks: 2-4 walk-in buildings of 2-4 storeys plus a roof, split by alleys.
	    Residential blocks: rows of 1-2 storey houses with pitched roofs, yards, picket
	    fences and a back alley. Plus parks, plazas and a parking lot. Lane markings,
	    crosswalks, streetlights, abandoned cars, hydrants, dumpsters, barriers.
	  * Building walls are destructible (WallHealth on each wall piece).
	  * Plains between the city and the bases: rolling hills, rock clusters, groves of
	    trees and bushes for cover; the straight lanes from the base openings stay clear.
	  * A mountain wall + invisible barrier around the whole map.

	Build() returns the layout the match needs:
	  { bases = { { index, center, toTown, spawn: CFrame, mechSpot: CFrame,
	                terminal: BasePart, turretPosition, color, folder, shield } },
	    crystalSpots = { CFrame },                -- inside buildings + the square
	    doors = { { inside: Vector3, outside: Vector3 } },   -- grunts come out of these
	    depositSpots = { CFrame },                -- out in the open: streets, plazas, lots
	    cityHalfSize = Vector2,                   -- for "how central is this spot"
	    townCenter }

	Note: this clears Workspace.Terrain when the match starts.
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))

local MapBuilder = {}

local BASE_COLORS = {
	Color3.fromRGB(235, 80, 70),
	Color3.fromRGB(70, 150, 255),
	Color3.fromRGB(90, 220, 110),
	Color3.fromRGB(250, 205, 60),
}
MapBuilder.BaseColors = BASE_COLORS

local COLORS = {
	Ground = Color3.fromRGB(104, 104, 72), -- dried-out park grass
	Road = Color3.fromRGB(66, 63, 60), -- dusty, cracked asphalt
	Marking = Color3.fromRGB(230, 225, 210),
	Sidewalk = Color3.fromRGB(150, 146, 136),
	Wall = {
		Color3.fromRGB(196, 178, 150),
		Color3.fromRGB(170, 150, 130),
		Color3.fromRGB(150, 160, 170),
		Color3.fromRGB(205, 196, 180),
		Color3.fromRGB(120, 125, 135),
		Color3.fromRGB(160, 110, 90),
	},
	Glass = Color3.fromRGB(40, 60, 80),
	Roof = Color3.fromRGB(70, 64, 62),
	Floor = Color3.fromRGB(120, 104, 86),
	Crate = Color3.fromRGB(140, 104, 60),
	Pad = Color3.fromRGB(80, 82, 90),
	Siding = {
		Color3.fromRGB(196, 186, 160),
		Color3.fromRGB(150, 170, 180),
		Color3.fromRGB(180, 150, 130),
		Color3.fromRGB(200, 200, 190),
		Color3.fromRGB(160, 175, 140),
	},
	Shingles = { Color3.fromRGB(90, 50, 44), Color3.fromRGB(60, 62, 70), Color3.fromRGB(100, 80, 60) },
	Rubble = { Color3.fromRGB(128, 122, 112), Color3.fromRGB(100, 96, 90), Color3.fromRGB(150, 140, 125), Color3.fromRGB(80, 76, 72) },
	Metal = Color3.fromRGB(62, 66, 76),
	Trunk = Color3.fromRGB(96, 70, 48),
	Leaves = { Color3.fromRGB(70, 120, 60), Color3.fromRGB(60, 105, 55), Color3.fromRGB(95, 135, 65) },
	Neon = {
		Color3.fromRGB(255, 80, 180),
		Color3.fromRGB(80, 220, 255),
		Color3.fromRGB(255, 200, 70),
		Color3.fromRGB(140, 255, 120),
		Color3.fromRGB(255, 110, 60),
	},
	Cars = {
		Color3.fromRGB(200, 50, 50),
		Color3.fromRGB(40, 90, 170),
		Color3.fromRGB(230, 230, 225),
		Color3.fromRGB(30, 30, 34),
		Color3.fromRGB(230, 180, 40),
		Color3.fromRGB(110, 120, 130),
	},
}

local rng = Random.new()

local function part(parent: Instance, props): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	local writable: any = p
	for key, value in props do
		if key ~= "ClassName" then
			writable[key] = value
		end
	end
	p.Parent = parent
	return p
end

local function folder(name: string, parent: Instance): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

-- Destructible building piece (walls, floors, stairs): health from its area.
local function destructible(piece: BasePart, area: number)
	local Map = MatchConfig.Map
	piece:SetAttribute("WallHealth", math.clamp(area * (Map.WallHealthPerArea or 4), Map.WallHealthMin or 60, Map.WallHealthMax or 500))
end

local stairGroups = 0

local function pick(list)
	return list[rng:NextInteger(1, #list)]
end

--[[
	A wall from local x = -length/2 .. length/2 (height `height`, thickness `t`), placed
	with `cframe` (centre of the wall's base). `openings` = { { x, width, bottom, top } }.
	Built from solid pieces around the openings.
]]
local function wall(parent: Instance, cframe: CFrame, length: number, height: number, t: number, color: Color3, openings, jagged: boolean?)
	table.sort(openings, function(a, b)
		return a.x < b.x
	end)
	local cursor = -length / 2
	local Map = MatchConfig.Map
	local function solid(x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 0.05 or y1 - y0 < 0.05 then
			return
		end
		local piece = part(parent, {
			Name = "Wall",
			Size = Vector3.new(x1 - x0, y1 - y0, t),
			CFrame = cframe * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, 0),
			Color = color,
			Material = Enum.Material.Concrete,
		})
		-- Destructible (DamageService): health from the piece's area.
		destructible(piece, (x1 - x0) * (y1 - y0))
	end
	local function piece(x0: number, x1: number, y0: number, y1: number)
		if not jagged or y1 < height - 0.01 then
			solid(x0, x1, y0, y1)
			return
		end
		-- Broken top: split into narrow chunks of random height (a collapsed storey).
		local x = x0
		while x < x1 - 0.05 do
			local nx = math.min(x1, x + rng:NextNumber(1.5, 4))
			solid(x, nx, y0, math.max(y0 + 0.5, height * rng:NextNumber(0.25, 0.9)))
			x = nx
		end
	end
	for _, o in openings do
		local x0, x1 = o.x - o.width / 2, o.x + o.width / 2
		piece(cursor, x0, 0, height)
		piece(x0, x1, 0, o.bottom)
		piece(x0, x1, o.top, height)
		cursor = x1
	end
	piece(cursor, length / 2, 0, height)
end

-- A heap of broken concrete (and the odd rebar) - cover, and catastrophe set dressing.
local function rubble(parent: Instance, center: Vector3, radius: number, count: number, maxSize: number)
	for _ = 1, count do
		local size = Vector3.new(rng:NextNumber(1, maxSize), rng:NextNumber(0.6, maxSize * 0.6), rng:NextNumber(1, maxSize))
		local offset = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * radius
		part(parent, {
			Name = "Rubble",
			Size = size,
			CFrame = CFrame.new(center + offset + Vector3.new(0, size.Y * 0.35, 0))
				* CFrame.Angles(rng:NextNumber(-0.6, 0.6), rng:NextNumber(0, math.pi), rng:NextNumber(-0.6, 0.6)),
			Color = pick(COLORS.Rubble),
			Material = pick({ Enum.Material.Concrete, Enum.Material.Slate, Enum.Material.Cobblestone }),
		})
	end
	if rng:NextNumber() < 0.5 then
		part(parent, {
			Name = "Rebar",
			Size = Vector3.new(0.25, 0.25, rng:NextNumber(4, 8)),
			CFrame = CFrame.new(center + Vector3.new(0, 1, 0)) * CFrame.Angles(rng:NextNumber(-0.8, -0.2), rng:NextNumber(0, math.pi), 0),
			Color = Color3.fromRGB(90, 60, 45),
			Material = Enum.Material.CorrodedMetal,
			CanCollide = false,
		})
	end
end

-- A blackened blast mark on a flat surface whose top is at `y` (sits 0.02 above it).
local function scorch(parent: Instance, position: Vector3, radius: number)
	part(parent, {
		Name = "Scorch",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(position + Vector3.new(0, 0.045, 0)) * CFrame.Angles(0, 0, math.pi / 2),
		Color = Color3.fromRGB(28, 26, 24),
		Material = Enum.Material.Slate,
		Transparency = 0.15,
		CanCollide = false,
		CanQuery = false,
	})
end

local function smoke(parent: BasePart, big: boolean)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Smoke"
	emitter.Color = ColorSequence.new(Color3.fromRGB(70, 66, 62), Color3.fromRGB(140, 130, 120))
	emitter.LightInfluence = 1
	emitter.Rate = if big then 6 else 3
	emitter.Lifetime = NumberRange.new(6, 10)
	emitter.Speed = NumberRange.new(4, 8)
	emitter.Acceleration = Vector3.new(2, 1.5, 0)
	emitter.SpreadAngle = Vector2.new(12, 12)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, if big then 6 else 3),
		NumberSequenceKeypoint.new(1, if big then 22 else 12),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.RotSpeed = NumberRange.new(-20, 20)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Parent = parent
end

local function fire(parent: BasePart)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Fire"
	emitter.Color = ColorSequence.new(Color3.fromRGB(255, 200, 90), Color3.fromRGB(255, 70, 20))
	emitter.LightEmission = 0.9
	emitter.Rate = 25
	emitter.Lifetime = NumberRange.new(0.4, 0.9)
	emitter.Speed = NumberRange.new(3, 6)
	emitter.SpreadAngle = Vector2.new(20, 20)
	emitter.Size = NumberSequence.new(2.4, 0)
	emitter.Transparency = NumberSequence.new(0.2, 1)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Parent = parent
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 130, 50)
	light.Range = 16
	light.Brightness = 2
	light.Parent = parent
end

--------------------------------------------------------------------------------
-- Props
--------------------------------------------------------------------------------
local function tree(parent: Instance, position: Vector3, scale: number, dead: boolean?)
	local height = rng:NextNumber(9, 15) * scale
	local lean = if dead then CFrame.Angles(rng:NextNumber(-0.25, 0.25), 0, rng:NextNumber(-0.25, 0.25)) else CFrame.identity
	local baseCf = CFrame.new(position) * lean
	part(parent, {
		Name = "Trunk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, 1.6 * scale, 1.6 * scale),
		CFrame = baseCf * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, 0, math.pi / 2),
		Color = if dead then Color3.fromRGB(70, 64, 58) else COLORS.Trunk,
		Material = Enum.Material.Wood,
	})
	if dead then
		-- Bare branches.
		for _ = 1, rng:NextInteger(2, 4) do
			local length = rng:NextNumber(3, 6) * scale
			part(parent, {
				Name = "Branch",
				Size = Vector3.new(0.5 * scale, 0.5 * scale, length),
				CFrame = baseCf
					* CFrame.new(0, height * rng:NextNumber(0.55, 0.95), 0)
					* CFrame.Angles(rng:NextNumber(-1, -0.4), rng:NextNumber(0, math.pi * 2), 0)
					* CFrame.new(0, 0, -length / 2),
				Color = Color3.fromRGB(70, 64, 58),
				Material = Enum.Material.Wood,
				CanCollide = false,
			})
		end
		return
	end
	-- Leaves stop bullets (cover) but mechs push through them.
	for i = 1, rng:NextInteger(2, 4) do
		local r = rng:NextNumber(4.5, 7.5) * scale
		part(parent, {
			Name = "Leaves",
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * r * 2,
			CFrame = CFrame.new(position + Vector3.new(rng:NextNumber(-3, 3), height - 1 + i * 1.6, rng:NextNumber(-3, 3))),
			Color = pick(COLORS.Leaves),
			Material = Enum.Material.LeafyGrass,
			CanCollide = false,
		})
	end
end

local function bush(parent: Instance, position: Vector3)
	local r = rng:NextNumber(2, 3.5)
	part(parent, {
		Name = "Bush",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(r * 2.4, r * 1.6, r * 2.2),
		CFrame = CFrame.new(position + Vector3.new(0, r * 0.5, 0)),
		Color = pick(COLORS.Leaves),
		Material = Enum.Material.LeafyGrass,
		CanCollide = false,
	})
end

-- An abandoned car: rusted or burnt out, sometimes on its roof or nose-down.
local function car(parent: Instance, cframe: CFrame)
	local model = Instance.new("Model")
	model.Name = "Wreck"
	model.Parent = parent
	local burnt = rng:NextNumber() < 0.15
	local color = if burnt then Color3.fromRGB(38, 34, 32) else pick(COLORS.Cars):Lerp(Color3.fromRGB(150, 140, 120), rng:NextNumber(0.1, 0.3)) -- dusty
	local pose = cframe * CFrame.new(0, 0.15, 0) -- a hair above the surface
	local roll = rng:NextNumber()
	if roll < 0.05 then
		-- On its roof: the cabin top (4.5 up) rests on the ground.
		pose = cframe * CFrame.new(0, 4.55, 0) * CFrame.Angles(0, 0, math.pi)
	elseif roll < 0.15 then
		-- Slumped on flat tyres: tilt about the body's centre and lift it so no corner
		-- dips below the ground.
		local pitch, rollAngle = rng:NextNumber(-0.06, 0.06), rng:NextNumber(-0.1, 0.1)
		local lift = math.abs(math.sin(pitch)) * 4.75 + math.abs(math.sin(rollAngle)) * 2.3
		pose = cframe * CFrame.new(0, 1.6 + lift, 0) * CFrame.Angles(pitch, 0, rollAngle) * CFrame.new(0, -1.5, 0)
	end
	part(model, {
		Name = "Body",
		Size = Vector3.new(4.6, 2.2, 9.5),
		CFrame = pose * CFrame.new(0, 1.6, 0),
		Color = color,
		Material = if burnt then Enum.Material.CorrodedMetal else Enum.Material.Metal,
	})
	part(model, {
		Name = "Cabin",
		Size = Vector3.new(4.2, 1.8, 5),
		CFrame = pose * CFrame.new(0, 3.6, 0.4),
		Color = if burnt then Color3.fromRGB(30, 28, 26) else COLORS.Glass,
		Material = if burnt then Enum.Material.CorrodedMetal else Enum.Material.Glass,
		Transparency = if burnt then 0 else 0.35,
	})
	if not burnt or rng:NextNumber() < 0.5 then
		for _, z in { -3.2, 3.2 } do
			for _, x in { -2.2, 2.2 } do
				if rng:NextNumber() < 0.85 then
					part(model, {
						Name = "Wheel",
						Shape = Enum.PartType.Cylinder,
						Size = Vector3.new(0.8, 2, 2),
						CFrame = pose * CFrame.new(x, 1, z),
						Color = Color3.fromRGB(25, 25, 28),
						CanCollide = false,
					})
				end
			end
		end
	end
	return model
end

-- Streetlights: most are dead, some lean or lie in the road.
local function streetlight(parent: Instance, position: Vector3, facing: Vector3)
	local state = rng:NextNumber()
	local pole = CFrame.new(position)
	if state < 0.06 then
		-- Fallen across the road.
		local yaw = rng:NextNumber(0, math.pi * 2)
		part(parent, {
			Name = "FallenLamp",
			Size = Vector3.new(0.6, 0.6, 14),
			CFrame = CFrame.new(position + Vector3.new(0, 0.5, 0)) * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0, -7),
			Color = COLORS.Metal,
			Material = Enum.Material.CorrodedMetal,
		})
		return
	elseif state < 0.18 then
		pole = pole * CFrame.Angles(rng:NextNumber(-0.3, 0.3), 0, rng:NextNumber(-0.3, 0.3)) -- leaning
	end
	part(parent, {
		Name = "LampPost",
		Size = Vector3.new(0.6, 14, 0.6),
		CFrame = pole * CFrame.new(0, 7, 0),
		Color = COLORS.Metal,
		Material = Enum.Material.CorrodedMetal,
	})
	local top = pole * CFrame.new(0, 14, 0)
	local head = top.Position + facing * 2
	part(parent, {
		Name = "LampArm",
		Size = Vector3.new(0.4, 0.4, 4),
		CFrame = CFrame.lookAt(top.Position + facing * 1, head + facing),
		Color = COLORS.Metal,
		Material = Enum.Material.CorrodedMetal,
		CanCollide = false,
	})
	local working = rng:NextNumber() < 0.45
	local bulb = part(parent, {
		Name = "LampBulb",
		Size = Vector3.new(1.4, 0.4, 1.4),
		CFrame = CFrame.new(head),
		Color = if working then Color3.fromRGB(255, 225, 170) else Color3.fromRGB(70, 70, 66),
		Material = if working then Enum.Material.Neon else Enum.Material.Glass,
		CanCollide = false,
		CanQuery = false,
	})
	if working then
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Bottom
		light.Range = 22
		light.Angle = 100
		light.Brightness = 1.2
		light.Color = Color3.fromRGB(255, 205, 140)
		light.Parent = bulb
	end
end

local function rockCluster(terrain: Terrain, parent: Instance, center: Vector3)
	for _ = 1, rng:NextInteger(2, 5) do
		local offset = Vector3.new(rng:NextNumber(-10, 10), 0, rng:NextNumber(-10, 10))
		terrain:FillBall(center + offset, rng:NextNumber(4, 10), pick({ Enum.Material.Rock, Enum.Material.Slate, Enum.Material.Basalt }))
	end
	if rng:NextNumber() < 0.6 then
		local s = rng:NextNumber(4, 8)
		part(parent, {
			Name = "Boulder",
			Size = Vector3.new(s * 1.3, s, s * 1.1),
			CFrame = CFrame.new(center + Vector3.new(rng:NextNumber(-8, 8), s * 0.35, rng:NextNumber(-8, 8)))
				* CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, math.pi), rng:NextNumber(-0.3, 0.3)),
			Color = Color3.fromRGB(110, 108, 104),
			Material = Enum.Material.Rock,
		})
	end
end

--------------------------------------------------------------------------------
-- Buildings
--------------------------------------------------------------------------------
-- A horizontal slab (w x d, thickness 1, top at y) with an optional rectangular hole
-- { x0, x1, z0, z1 } (stairwell). Built from the pieces around the hole.
local function slab(parent: Instance, base: CFrame, w: number, d: number, y: number, hole, color: Color3, material: Enum.Material)
	local function piece(x0: number, x1: number, z0: number, z1: number)
		if x1 - x0 < 0.05 or z1 - z0 < 0.05 then
			return
		end
		local piece = part(parent, {
			Name = "Slab",
			Size = Vector3.new(x1 - x0, 1, z1 - z0),
			CFrame = base * CFrame.new((x0 + x1) / 2, y - 0.5, (z0 + z1) / 2),
			Color = color,
			Material = material,
		})
		destructible(piece, (x1 - x0) * (z1 - z0)) -- floors can be blown out too
	end
	if not hole then
		piece(-w / 2, w / 2, -d / 2, d / 2)
		return
	end
	piece(-w / 2, hole.x0, -d / 2, d / 2)
	piece(hole.x1, w / 2, -d / 2, d / 2)
	piece(hole.x0, hole.x1, -d / 2, hole.z0)
	piece(hole.x0, hole.x1, hole.z1, d / 2)
end

--[[
	A walk-in building of `floors` storeys + a walkable roof (parapet). Ground floor:
	doors front and back, small windows. Upper floors: big windows on every side (shoot
	out at mechs). Each floor has stairs up to the next (alternating sides, stairwell
	hole in the slab above); the top flight comes out on the roof.
	Returns (crystal spots, doors).
]]
local STEPS = 10
local STEP_RUN = 2

local function building(parent: Instance, center: Vector3, w: number, d: number, floors: number, rotation: number, index: number, house: boolean?)
	local Map = MatchConfig.Map
	local P = Map.FloorHeight
	local model = Instance.new("Model")
	model.Name = (if house then "House" else "Building") .. index
	model.Parent = parent
	local base = CFrame.new(center) * CFrame.Angles(0, rotation, 0)
	local t = 1
	-- Dusty walls (recently abandoned - not decades of grime).
	local color = pick(if house then COLORS.Siding else COLORS.Wall):Lerp(Color3.fromRGB(90, 84, 76), rng:NextNumber(0.05, 0.2))
	local trim = color:Lerp(Color3.new(0, 0, 0), 0.25)
	local door = { width = Map.DoorWidth, bottom = 0, top = Map.DoorHeight }
	local run = STEPS * STEP_RUN
	local spots = {}
	-- Some buildings lost their top storey: jagged walls, open to the sky, no roof.
	local collapsed = floors >= 2 and rng:NextNumber() < (Map.CollapseChance or 0) * (if house then 0.6 else 1)

	part(model, {
		Name = "Floor",
		Size = Vector3.new(w, 0.4, d),
		CFrame = base * CFrame.new(0, -0.15, 0), -- top 0.05 above the sidewalk (no z-fighting)
		Color = COLORS.Floor,
		Material = Enum.Material.WoodPlanks,
	})

	local function windows(length: number, avoid: number?, big: boolean)
		local list = {}
		local spacing = if big then 9 else 12
		local count = math.floor(length / spacing)
		for i = 1, count do
			local x = -length / 2 + (i - 0.5) * (length / count)
			if not avoid or math.abs(x - avoid) > Map.DoorWidth then
				if big then
					table.insert(list, { x = x, width = 4.5, bottom = 3, top = 7.5 })
				else
					table.insert(list, { x = x, width = 3.5, bottom = 4, top = 7 })
				end
			end
		end
		return list
	end

	-- Stairs from floor f up to floor f+1 (f = 0 is the ground floor): along a side wall.
	local function stairs(f: number)
		local side = if f % 2 == 0 then -1 else 1
		local sx = side * (w / 2 - t - 3)
		local y0 = f * P
		-- The whole flight (steps + ramp) shares one health pool and breaks together.
		stairGroups += 1
		local group = "Stairs" .. stairGroups
		local stairHealth = MatchConfig.Map.StairHealth or 300
		-- Visual steps (no collision)...
		for i = 1, STEPS do
			local h = i * (P / STEPS)
			local step = part(model, {
				Name = "Step",
				Size = Vector3.new(5, h, STEP_RUN),
				CFrame = base * CFrame.new(sx, y0 + h / 2, -run / 2 + (i - 0.5) * STEP_RUN),
				Color = trim,
				Material = Enum.Material.Concrete,
				CanCollide = false,
			})
			step:SetAttribute("WallHealth", stairHealth)
			step:SetAttribute("WallGroup", group)
		end
		-- ...and a smooth invisible ramp over them that you actually walk on (step-ups
		-- snag the movement controller; a ~31 degree slope doesn't). Its top surface runs
		-- from the floor at the bottom step to the next floor at the top one.
		local angle = math.atan2(P, run)
		local length = math.sqrt(run * run + P * P)
		local thickness = 1
		local ramp = part(model, {
			Name = "StairRamp",
			Size = Vector3.new(5, thickness, length),
			CFrame = base
				* CFrame.new(sx, y0 + P / 2, 0)
				* CFrame.Angles(-angle, 0, 0)
				* CFrame.new(0, -thickness / 2, 0),
			Transparency = 1,
			CanQuery = false,
		})
		ramp:SetAttribute("WallHealth", stairHealth)
		ramp:SetAttribute("WallGroup", group)
		-- Hole in the slab above (head room + the way up).
		return { x0 = sx - 3, x1 = sx + 3, z0 = -run / 2 - 0.5, z1 = run / 2 }
	end

	local frontDoorX = rng:NextNumber(-w / 5, w / 5)
	local backDoorX = rng:NextNumber(-w / 5, w / 5)
	for f = 0, floors - 1 do
		local y0 = f * P
		local floorBase = base * CFrame.new(0, y0, 0)
		local big = f > 0
		local front = windows(w, if f == 0 then frontDoorX else nil, big)
		if f == 0 and not house then
			-- Storefront: big display windows along the street side.
			front = {}
			local count = math.floor(w / 10)
			for i = 1, count do
				local x = -w / 2 + (i - 0.5) * (w / count)
				if math.abs(x - frontDoorX) > Map.DoorWidth / 2 + 4 then
					table.insert(front, { x = x, width = math.min(7, w / count - 2), bottom = 1.5, top = 7.5 })
				end
			end
		end
		local back = windows(w, if f == 0 then backDoorX else nil, big)
		local left = windows(d - 2 * t, nil, big)
		local right = windows(d - 2 * t, nil, big)
		if f == 0 then
			table.insert(front, { x = frontDoorX, width = door.width, bottom = door.bottom, top = door.top })
			table.insert(back, { x = backDoorX, width = door.width, bottom = door.bottom, top = door.top })
		end
		-- Blast holes in the upper storeys (front / back only; the stairs run along the sides).
		if f > 0 then
			for _, list in { front, back } do
				if rng:NextNumber() < (Map.BlastHoleChance or 0) then
					local width = rng:NextNumber(7, 10)
					local x = rng:NextNumber(-w / 2 + width / 2 + 2, w / 2 - width / 2 - 2)
					for i = #list, 1, -1 do
						if math.abs(list[i].x - x) < (width + list[i].width) / 2 + 0.5 then
							table.remove(list, i)
						end
					end
					table.insert(list, { x = x, width = width, bottom = rng:NextNumber(0.5, 2), top = rng:NextNumber(8, 10.5) })
				end
			end
		end
		local ruined = collapsed and f == floors - 1
		local frontCf = floorBase * CFrame.new(0, 0, -d / 2 + t / 2)
		local backCf = floorBase * CFrame.new(0, 0, d / 2 - t / 2)
		local leftCf = floorBase * CFrame.new(-w / 2 + t / 2, 0, 0) * CFrame.Angles(0, math.pi / 2, 0)
		local rightCf = floorBase * CFrame.new(w / 2 - t / 2, 0, 0) * CFrame.Angles(0, math.pi / 2, 0)
		wall(model, frontCf, w, P, t, color, front, ruined)
		wall(model, backCf, w, P, t, color, back, ruined)
		wall(model, leftCf, d - 2 * t, P, t, color, left, ruined)
		wall(model, rightCf, d - 2 * t, P, t, color, right, ruined)
		-- Boarded-up ground-floor windows (planks inside the opening: cover from outside).
		if f == 0 then
			for _, pair in { { frontCf, front }, { backCf, back }, { leftCf, left }, { rightCf, right } } do
				for _, o in pair[2] do
					if o.bottom > 0 and rng:NextNumber() < (Map.BoardedChance or 0) then
						for k = -1, 1, 2 do
							part(model, {
								Name = "Plank",
								Size = Vector3.new(o.width + 1, 0.6, 0.25),
								CFrame = pair[1] * CFrame.new(o.x, (o.bottom + o.top) / 2 + k * 0.8, 0) * CFrame.Angles(0, 0, rng:NextNumber(-0.25, 0.25)),
								Color = Color3.fromRGB(110, 90, 66),
								Material = Enum.Material.WoodPlanks,
							})
						end
					end
				end
			end
		end
		-- A trim band between storeys: four strips on the OUTSIDE of the walls only
		-- (a solid band would cover the stairwells). Front/back strips span the corners;
		-- the side strips stop at them, so nothing overlaps.
		if f > 0 then
			local band = 0.8
			local depth = 0.3
			for _, z in { -d / 2 - depth / 2, d / 2 + depth / 2 } do
				part(model, {
					Name = "Trim",
					Size = Vector3.new(w + 2 * depth, band, depth),
					CFrame = floorBase * CFrame.new(0, 0, z),
					Color = trim,
					Material = Enum.Material.Concrete,
					CanQuery = false,
				})
			end
			for _, x in { -w / 2 - depth / 2, w / 2 + depth / 2 } do
				part(model, {
					Name = "Trim",
					Size = Vector3.new(depth, band, d),
					CFrame = floorBase * CFrame.new(x, 0, 0),
					Color = trim,
					Material = Enum.Material.Concrete,
					CanQuery = false,
				})
			end
		end

		-- Stairs up and the slab above (the last one is the roof) - unless this is a
		-- collapsed top storey, which is open to the sky with rubble everywhere.
		if ruined then
			for _ = 1, 3 do
				rubble(model, (floorBase * CFrame.new(rng:NextNumber(-w / 3, w / 3), 0, rng:NextNumber(-d / 3, d / 3))).Position, 5, 6, 3.5)
			end
		elseif house and f == floors - 1 then
			-- Houses: no roof access; a solid ceiling under the pitched roof.
			slab(model, base, w - 2 * t, d - 2 * t, y0 + P, nil, COLORS.Floor, Enum.Material.WoodPlanks)
		else
			local hole = stairs(f)
			slab(model, base, w - 2 * t, d - 2 * t, y0 + P, hole, COLORS.Floor, Enum.Material.WoodPlanks)
		end

		-- Crystal spots first, then crates for cover kept clear of them (and of each
		-- other, the stairs band and the doorways).
		local inner = w / 2 - 9
		local taken = {}
		-- (A collapsed storey is all rubble: no crystals or crates up there.)
		local count = if ruined then 0 elseif f == 0 then 2 else rng:NextInteger(1, 2)
		for i = 1, count do
			local sx = -inner + 2 * inner * ((i - 0.5) / count)
			local sz = rng:NextNumber(-d / 2 + 7, d / 2 - 7)
			table.insert(spots, floorBase * CFrame.new(sx, 0, sz))
			table.insert(taken, Vector2.new(sx, sz))
		end
		for _ = 1, if ruined then 0 else rng:NextInteger(1, 3) do
			local size = rng:NextNumber(3, 4.5)
			for _ = 1, 8 do
				local cx = rng:NextNumber(-inner, inner)
				local cz = rng:NextNumber(-d / 2 + 7, d / 2 - 7)
				local spot = Vector2.new(cx, cz)
				local clear = true
				for _, other in taken do
					if (other - spot).Magnitude < 6.5 then
						clear = false
						break
					end
				end
				if clear then
					table.insert(taken, spot)
					part(model, {
						Name = "Crate",
						Size = Vector3.new(size, size, size),
						CFrame = floorBase * CFrame.new(cx, size / 2, cz) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0),
						Color = COLORS.Crate,
						Material = Enum.Material.Wood,
					})
					break
				end
			end
		end
	end

	-- Roof: parapet and rooftop clutter (the last stairs come up through the roof slab).
	local roofY = floors * P
	local roofTop = (base * CFrame.new(0, if collapsed then (floors - 1) * P else roofY, 0)).Position
	if house and not collapsed then
		-- Pitched roof: two sloped panels over an attic block, stepped gables at the ends.
		local theta = math.rad(30)
		local halfSpan = d / 2 + 1
		local rise = halfSpan * math.tan(theta)
		local length = halfSpan / math.cos(theta)
		local shingle = pick(COLORS.Shingles)
		for _, side in { -1, 1 } do
			part(model, {
				Name = "RoofPanel",
				Size = Vector3.new(w + 2, 0.6, length),
				CFrame = base * CFrame.new(0, roofY + rise / 2 + 0.3, side * halfSpan / 2) * CFrame.Angles(side * theta, 0, 0),
				Color = shingle,
				Material = Enum.Material.Slate,
			})
		end
		part(model, {
			Name = "Attic",
			Size = Vector3.new(w - 0.4, rise * 0.6, d * 0.6),
			CFrame = base * CFrame.new(0, roofY + rise * 0.3, 0),
			Color = color,
			Material = Enum.Material.WoodPlanks,
		})
		for _, x in { -w / 2 + 0.3, w / 2 - 0.3 } do
			for k = 1, 4 do
				part(model, {
					Name = "Gable",
					Size = Vector3.new(0.6, rise / 5, (d + 2) * (1 - k / 5)),
					CFrame = base * CFrame.new(x, roofY + rise * (k - 0.5) / 5, 0),
					Color = color,
					Material = Enum.Material.WoodPlanks,
				})
			end
		end
	elseif not collapsed then
	wall(model, base * CFrame.new(0, roofY, -d / 2 + t / 2), w, 3, t, trim, {})
	wall(model, base * CFrame.new(0, roofY, d / 2 - t / 2), w, 3, t, trim, {})
	wall(model, base * CFrame.new(-w / 2 + t / 2, roofY, 0) * CFrame.Angles(0, math.pi / 2, 0), d - 2 * t, 3, t, trim, {})
	wall(model, base * CFrame.new(w / 2 - t / 2, roofY, 0) * CFrame.Angles(0, math.pi / 2, 0), d - 2 * t, 3, t, trim, {})
	for _ = 1, rng:NextInteger(1, 3) do
		local s = Vector3.new(rng:NextNumber(3, 6), rng:NextNumber(2, 4), rng:NextNumber(3, 6))
		part(model, {
			Name = "RooftopUnit",
			Size = s,
			CFrame = base * CFrame.new(rng:NextNumber(-w / 2 + 12, w / 2 - 12), roofY + s.Y / 2, rng:NextNumber(-d / 2 + 5, d / 2 - 5)),
			Color = COLORS.Metal,
			Material = Enum.Material.DiamondPlate,
		})
	end
	end

	-- Shop awnings over the doors (a few knocked askew) and a sign - half still lit.
	for _, info in { { x = frontDoorX, z = -d / 2 - 1.5 }, { x = backDoorX, z = d / 2 + 1.5 } } do
		if not house and rng:NextNumber() < 0.85 then
			local askew = rng:NextNumber() < 0.25
			part(model, {
				Name = "Awning",
				Size = Vector3.new(door.width + 3, 0.3, 3),
				CFrame = base * CFrame.new(info.x, Map.DoorHeight + 1.2, info.z)
					* (if askew then CFrame.Angles(rng:NextNumber(-0.35, 0.35), 0, rng:NextNumber(-0.25, 0.25)) else CFrame.Angles(-0.15, 0, 0)),
				Color = pick(COLORS.Neon):Lerp(Color3.fromRGB(70, 64, 58), 0.45),
				Material = Enum.Material.Fabric,
				CanCollide = false,
			})
		end
	end
	if not house then
		-- Shop fascia: a coloured band above the storefront.
		part(model, {
			Name = "Fascia",
			Size = Vector3.new(w - 1, 1.6, 0.4),
			CFrame = base * CFrame.new(0, Map.DoorHeight + 2.4, -d / 2 - 0.2),
			Color = pick(COLORS.Neon):Lerp(Color3.fromRGB(60, 58, 56), 0.5),
			Material = Enum.Material.SmoothPlastic,
			CanCollide = false,
			CanQuery = false,
		})
		-- A rooftop billboard on some buildings.
		if not collapsed and rng:NextNumber() < (Map.BillboardChance or 0) then
			local boardY = roofY + 9
			for _, x in { -w / 5, w / 5 } do
				part(model, {
					Name = "BillboardPost",
					Size = Vector3.new(0.8, 9, 0.8),
					CFrame = base * CFrame.new(x, roofY + 4.5, d / 4),
					Color = COLORS.Metal,
					Material = Enum.Material.Metal,
				})
			end
			local boardColor = pick(COLORS.Neon)
			local board = part(model, {
				Name = "Billboard",
				Size = Vector3.new(math.min(w * 0.7, 30), 9, 0.6),
				CFrame = base * CFrame.new(0, boardY + 4.5, d / 4),
				Color = boardColor:Lerp(Color3.fromRGB(230, 230, 220), 0.35),
				Material = if rng:NextNumber() < 0.4 then Enum.Material.Neon else Enum.Material.SmoothPlastic,
			})
			board:SetAttribute("WallHealth", 200)
		end
	end
	if not house and floors >= 2 and not (collapsed and floors == 2) then
		local signColor = pick(COLORS.Neon)
		local lit = rng:NextNumber() < 0.5
		local sign = part(model, {
			Name = "Sign",
			Size = Vector3.new(math.min(w * 0.5, 16), 2.6, 0.4),
			CFrame = base * CFrame.new(0, P + 10.2, -d / 2 - 0.3) * CFrame.Angles(0, 0, rng:NextNumber(-0.12, 0.12)),
			Color = if lit then signColor else signColor:Lerp(Color3.fromRGB(40, 38, 36), 0.75),
			Material = if lit then Enum.Material.Neon else Enum.Material.Glass,
			CanCollide = false,
			CanQuery = false,
		})
		if lit then
			local glow = Instance.new("SurfaceLight")
			glow.Face = Enum.NormalId.Front
			glow.Color = signColor
			glow.Range = 12
			glow.Brightness = 0.8
			glow.Parent = sign
		end
	end
	local doors = {
		{ inside = (base * CFrame.new(frontDoorX, 3, -d / 2 + 4)).Position, outside = (base * CFrame.new(frontDoorX, 3, -d / 2 - 9)).Position },
		{ inside = (base * CFrame.new(backDoorX, 3, d / 2 - 4)).Position, outside = (base * CFrame.new(backDoorX, 3, d / 2 + 9)).Position },
	}
	return spots, doors, roofTop
end

local function mountainRing(terrain: Terrain, center: Vector3, radius: number, skipDirection: Vector3?, skipAngle: number)
	local height = MatchConfig.Map.MountainHeight
	local steps = math.max(12, math.floor(2 * math.pi * radius / 34))
	for i = 0, steps - 1 do
		local a = i / steps * 2 * math.pi
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		if skipDirection and math.acos(math.clamp(dir:Dot(skipDirection), -1, 1)) < skipAngle then
			continue
		end
		local p = center + dir * radius
		local jitter = rng:NextNumber(0.85, 1.15)
		terrain:FillBall(p, 46 * jitter, Enum.Material.Rock)
		terrain:FillBall(p + Vector3.new(0, height * 0.42, 0) + dir * 10, 38 * jitter, Enum.Material.Rock)
		terrain:FillBall(p + Vector3.new(0, height * 0.75, 0) + dir * 18, 28 * jitter, Enum.Material.Slate)
		if rng:NextNumber() < 0.5 then
			terrain:FillBall(p + Vector3.new(0, height * 0.95, 0) + dir * 22, 16, Enum.Material.Snow)
		end
	end
end

-- Late-afternoon light through dust: an orange haze that thickens with distance and
-- washed-out colours. (Changes Lighting while a match runs.)
local savedLighting = nil

local function applyAtmosphere()
	if not savedLighting then
		savedLighting = {
			ClockTime = Lighting.ClockTime,
			Brightness = Lighting.Brightness,
			Ambient = Lighting.Ambient,
			OutdoorAmbient = Lighting.OutdoorAmbient,
			HadAtmosphere = Lighting:FindFirstChildOfClass("Atmosphere") ~= nil,
		}
	end
	Lighting.ClockTime = 16.8
	Lighting.Brightness = 2
	Lighting.Ambient = Color3.fromRGB(70, 62, 55)
	Lighting.OutdoorAmbient = Color3.fromRGB(125, 110, 95)
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere")
	atmosphere.Density = 0.36
	atmosphere.Offset = 0.12
	atmosphere.Color = Color3.fromRGB(196, 168, 128)
	atmosphere.Decay = Color3.fromRGB(120, 92, 68)
	atmosphere.Glare = 0.25
	atmosphere.Haze = 2.2
	atmosphere.Parent = Lighting
	local grade = Lighting:FindFirstChild("MatchGrade") or Instance.new("ColorCorrectionEffect")
	grade.Name = "MatchGrade"
	grade.Saturation = -0.28
	grade.Contrast = 0.1
	grade.Brightness = -0.02
	grade.TintColor = Color3.fromRGB(255, 238, 218)
	grade.Parent = Lighting
end

-- Remove the match map and terrain and put the lighting back (Studio lobby tests).
function MapBuilder.Clear()
	local old = Workspace:FindFirstChild("MatchMap")
	if old then
		old:Destroy()
	end
	Workspace.Terrain:Clear()
	if savedLighting then
		Lighting.ClockTime = savedLighting.ClockTime
		Lighting.Brightness = savedLighting.Brightness
		Lighting.Ambient = savedLighting.Ambient
		Lighting.OutdoorAmbient = savedLighting.OutdoorAmbient
		local grade = Lighting:FindFirstChild("MatchGrade")
		if grade then
			grade:Destroy()
		end
		if not savedLighting.HadAtmosphere then
			local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
			if atmosphere then
				atmosphere:Destroy()
			end
		end
		savedLighting = nil
	end
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------
function MapBuilder.Build()
	local Map = MatchConfig.Map
	if Map.Atmosphere then
		applyAtmosphere()
	end
	local O = Map.Origin
	local old = Workspace:FindFirstChild("MatchMap")
	if old then
		old:Destroy()
	end
	local root = folder("MatchMap", Workspace)
	local terrain = Workspace.Terrain
	terrain:Clear()

	-- Ground: terrain, so hills and rock clusters blend into it (a flat ground part
	-- crossing the terrain surface flickers). Filled in voxel-aligned chunks with its
	-- top at y = 0.
	local span = Map.HalfSize * 2 + 200
	local half = math.ceil(span / 2 / 4) * 4
	local chunk = 512
	for x = -half, half - 1, chunk do
		for z = -half, half - 1, chunk do
			local size = Vector3.new(math.min(chunk, half - x), 4, math.min(chunk, half - z))
			terrain:FillBlock(CFrame.new(O + Vector3.new(x + size.X / 2, -2, z + size.Z / 2)), size, Enum.Material.Grass)
		end
	end
	-- City footprint: blocks + streets between them + a ring street around the edge.
	local cols, rows = Map.CityBlocks.X, Map.CityBlocks.Y
	local BW, BD, S, A = Map.BlockSize.X, Map.BlockSize.Y, Map.StreetWidth, Map.AlleyWidth
	local innerHalfW = (cols * BW + (cols - 1) * S) / 2
	local innerHalfD = (rows * BD + (rows - 1) * S) / 2
	local cityHalfW = innerHalfW + S
	local cityHalfD = innerHalfD + S
	-- Streets: a real part with its top exactly at y = 0, NOT terrain. Smooth terrain
	-- doesn't draw its surface exactly where it's filled (it sits a little above), which
	-- buried the bottom of every prop placed at ground level. The terrain under the city
	-- is cut away (voxel-aligned, so no half-filled voxels at the edge) and the slab
	-- fills the hole exactly; the grass stays outside.
	local slabHalfW = math.ceil(cityHalfW / 4) * 4
	local slabHalfD = math.ceil(cityHalfD / 4) * 4
	local slabSize = Vector3.new(slabHalfW * 2, 4, slabHalfD * 2)
	terrain:FillBlock(CFrame.new(O + Vector3.new(0, -2, 0)), slabSize, Enum.Material.Air)
	part(root, {
		Name = "Streets",
		Size = slabSize,
		CFrame = CFrame.new(O + Vector3.new(0, -2, 0)),
		Color = COLORS.Road,
		Material = Enum.Material.Asphalt,
	})
	-- Dry, scorched colours for the wasteland.
	terrain:SetMaterialColor(Enum.Material.Grass, Color3.fromRGB(112, 108, 72))
	terrain:SetMaterialColor(Enum.Material.Rock, Color3.fromRGB(102, 96, 90))
	terrain:SetMaterialColor(Enum.Material.Slate, Color3.fromRGB(84, 80, 78))
	for _, side in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		local normal = Vector3.new(side[1], 0, side[2])
		part(root, {
			Name = "Boundary",
			Size = Vector3.new(if side[1] ~= 0 then 4 else span, 600, if side[2] ~= 0 then 4 else span),
			CFrame = CFrame.new(O + normal * Map.HalfSize + Vector3.new(0, 300, 0)),
			Transparency = 1,
			CanQuery = false,
		})
		local tangent = Vector3.new(normal.Z, 0, normal.X)
		for t = -Map.HalfSize, Map.HalfSize, 70 do
			local p = O + normal * (Map.HalfSize + 20) + tangent * t
			terrain:FillBall(p, 60, Enum.Material.Rock)
			terrain:FillBall(p + Vector3.new(0, 70, 0) + normal * 20, 45, Enum.Material.Slate)
		end
	end

	-- Lanes from each base opening to the city stay clear of cover.
	local laneDirs = {}
	for i = 1, 4 do
		local a = math.rad(45 + (i - 1) * 90)
		table.insert(laneDirs, Vector3.new(math.cos(a), 0, math.sin(a)))
	end
	local function onLane(p: Vector3, width: number): boolean
		for _, laneDir in laneDirs do
			local along = (p - O):Dot(laneDir)
			if along > 0 and ((p - O) - laneDir * along).Magnitude < width then
				return true
			end
		end
		return false
	end
	local function inCity(p: Vector3, margin: number): boolean
		return math.abs(p.X - O.X) < cityHalfW + margin and math.abs(p.Z - O.Z) < cityHalfD + margin
	end

	-- Bases.
	local layout = { bases = {}, crystalSpots = {}, doors = {}, depositSpots = {}, townCenter = O }
	local basesFolder = folder("Bases", root)
	local shieldsFolder = folder("SpawnShields", root)
	local baseCenters = {}
	for index = 1, 4 do
		local outward = laneDirs[index]
		local center = O + outward * Map.BaseDistance
		table.insert(baseCenters, center)
		local toTown = -outward
		local color = BASE_COLORS[index]
		local f = folder("Base" .. index, basesFolder)
		f:SetAttribute("Slot", index)
		f:SetAttribute("Center", center)
		f:SetAttribute("Radius", Map.BaseRadius)
		f:SetAttribute("Color", color)

		local ringRadius = Map.BaseRadius + 34
		local skip = math.asin(math.clamp((Map.OpeningWidth / 2) / ringRadius, 0, 1)) + 46 / ringRadius
		mountainRing(terrain, center, ringRadius, toTown, skip)
		local facing = CFrame.lookAt(center, center + toTown)
		terrain:FillCylinder(CFrame.new(center + Vector3.new(0, 40, 0)), 80, Map.BaseRadius + 4, Enum.Material.Air)
		terrain:FillBlock(facing * CFrame.new(0, 40, -ringRadius), Vector3.new(Map.OpeningWidth, 80, 96), Enum.Material.Air)

		local right = facing.RightVector
		part(f, {
			Name = "Pad",
			Size = Vector3.new(54, 0.4, 54),
			CFrame = CFrame.new(center + Vector3.new(0, 0.2, 0)),
			Color = COLORS.Pad,
			Material = Enum.Material.Concrete,
		})
		part(f, {
			Name = "PadRing",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.3, Map.BaseRadius * 2, Map.BaseRadius * 2),
			CFrame = CFrame.new(center + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = color,
			Material = Enum.Material.Neon,
			Transparency = 0.85,
			CanCollide = false,
			CanQuery = false,
		})
		local spawnPosition = center - toTown * 18 + right * -14 + Vector3.new(0, 3, 0)
		-- A real SpawnLocation (MatchServer sets each pilot's RespawnLocation to it), so
		-- Roblox spawns the character here in the first place. Moving it after it loads
		-- races the client, which already owns it, and loses live.
		local spawnPad = part(f, {
			ClassName = "SpawnLocation",
			Name = "PilotSpawn",
			Size = Vector3.new(6, 1, 6),
			CFrame = CFrame.lookAt(spawnPosition - Vector3.new(0, 3.5, 0), spawnPosition - Vector3.new(0, 3.5, 0) + toTown),
			Transparency = 1,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		}) :: SpawnLocation
		spawnPad.Neutral = true
		spawnPad.AllowTeamChangeOnTouch = false
		spawnPad.Duration = 0 -- no spawn forcefield (the base shield does that job)
		local decal = spawnPad:FindFirstChildOfClass("Decal")
		if decal then
			decal:Destroy()
		end
		local mechFeet = center + toTown * 4 + right * 12
		local terminalPosition = center - toTown * 22 + right * 14

		local terminal = part(f, {
			Name = "UpgradeTerminal",
			Size = Vector3.new(4, 5, 2),
			CFrame = CFrame.lookAt(terminalPosition + Vector3.new(0, 2.5, 0), terminalPosition + Vector3.new(0, 2.5, 0) + toTown),
			Color = COLORS.Metal,
			Material = Enum.Material.Metal,
		})
		part(f, {
			Name = "TerminalScreen",
			Size = Vector3.new(3.2, 2.2, 0.2),
			CFrame = terminal.CFrame * CFrame.new(0, 0.8, -1.05),
			Color = color,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanQuery = false,
		})
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "ShopPrompt"
		prompt.ActionText = "Upgrade mech"
		prompt.ObjectText = "Upgrade Bay"
		prompt.KeyboardKeyCode = Enum.KeyCode.F
		prompt.GamepadKeyCode = Enum.KeyCode.DPadUp -- (X is reload on a controller; touch just taps it)
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 10
		prompt.RequiresLineOfSight = false
		prompt.Parent = terminal

		local turretBase = center + toTown * (Map.BaseRadius - 12) + right * (Map.OpeningWidth / 2 + 6)
		part(f, {
			Name = "TurretPillar",
			Size = Vector3.new(5, 12, 5),
			CFrame = CFrame.new(turretBase + Vector3.new(0, 6, 0)),
			Color = COLORS.Metal,
			Material = Enum.Material.Metal,
		})
		part(f, {
			Name = "MechBay",
			Size = Vector3.new(16, 0.1, 16),
			CFrame = CFrame.new(mechFeet + Vector3.new(0, 0.45, 0)),
			Color = color,
			Material = Enum.Material.Neon,
			Transparency = 0.6,
			CanCollide = false,
			CanQuery = false,
		})

		-- Spawn forcefield: blocks shots from outside until the battle (MatchServer drops it).
		local shield = part(shieldsFolder, {
			Name = "SpawnShield" .. index,
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * Map.SpawnShieldRadius * 2,
			CFrame = CFrame.new(center),
			Color = color,
			Material = Enum.Material.ForceField,
			Transparency = 0.35,
			CanCollide = false,
			CanTouch = false,
			CanQuery = true,
			CastShadow = false,
		})
		shield:SetAttribute("BaseShield", true)
		shield:SetAttribute("Slot", index)
		shield:SetAttribute("Radius", Map.SpawnShieldRadius)

		table.insert(layout.bases, {
			index = index,
			center = center,
			toTown = toTown,
			color = color,
			folder = f,
			shield = shield,
			spawn = CFrame.lookAt(spawnPosition, spawnPosition + toTown),
			spawnLocation = spawnPad,
			mechSpot = CFrame.lookAt(mechFeet, mechFeet - toTown), -- faces the pilot's spawn side
			terminal = terminal,
			turretPosition = turretBase + Vector3.new(0, 14, 0),
		})
	end

	local function nearBase(p: Vector3, margin: number): boolean
		for _, c in baseCenters do
			if (Vector3.new(p.X, 0, p.Z) - Vector3.new(c.X, 0, c.Z)).Magnitude < Map.BaseRadius + 80 + margin then
				return true
			end
		end
		return false
	end
	local function plainsPoint(margin: number): Vector3?
		for _ = 1, 20 do
			local p = O + Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * (Map.HalfSize - 70)
			if not inCity(p, 30 + margin) and not nearBase(p, margin) and not onLane(p, 34) then
				return p
			end
		end
		return nil
	end

	-- Plains: rolling hills, rock clusters, groves and bushes.
	local nature = folder("Nature", root)
	for _ = 1, Map.Hills do
		local p = plainsPoint(30)
		if p then
			local r = rng:NextNumber(30, 55)
			terrain:FillBall(p - Vector3.new(0, r * 0.72, 0), r, Enum.Material.Grass)
		end
	end
	for _ = 1, Map.RockClusters do
		local p = plainsPoint(0)
		if p then
			rockCluster(terrain, nature, p)
		end
	end
	local trees = 0
	while trees < Map.Trees do
		local p = plainsPoint(0)
		if not p then
			break
		end
		-- Groves of 3-6.
		for _ = 1, rng:NextInteger(3, 6) do
			local q = p + Vector3.new(rng:NextNumber(-22, 22), 0, rng:NextNumber(-22, 22))
			if not onLane(q, 30) and not inCity(q, 20) then
				tree(nature, q, rng:NextNumber(0.9, 1.35), rng:NextNumber() < 0.25)
				trees += 1
			end
		end
		for _ = 1, rng:NextInteger(2, 5) do
			bush(nature, p + Vector3.new(rng:NextNumber(-26, 26), 0, rng:NextNumber(-26, 26)))
		end
	end

	-- City: a grid of big blocks with streets between them. Block kinds are shuffled:
	-- residential (houses + back alley), parks, plazas, a parking lot, and the rest
	-- commercial (2-4 multi-storey buildings split by alleys).
	local town = folder("City", root)
	local blockXs, blockZs = {}, {}
	for i = 0, cols - 1 do
		table.insert(blockXs, -innerHalfW + BW / 2 + i * (BW + S))
	end
	for i = 0, rows - 1 do
		table.insert(blockZs, -innerHalfD + BD / 2 + i * (BD + S))
	end
	-- Street centre lines (between blocks, plus the ring street).
	local streetXs = { -innerHalfW - S / 2 }
	for i = 1, #blockXs - 1 do
		table.insert(streetXs, blockXs[i] + BW / 2 + S / 2)
	end
	table.insert(streetXs, innerHalfW + S / 2)
	local streetZs = { -innerHalfD - S / 2 }
	for i = 1, #blockZs - 1 do
		table.insert(streetZs, blockZs[i] + BD / 2 + S / 2)
	end
	table.insert(streetZs, innerHalfD + S / 2)

	local kinds = {}
	for _ = 1, Map.Residential or 0 do
		table.insert(kinds, "Residential")
	end
	for _ = 1, Map.Parks or 0 do
		table.insert(kinds, "Park")
	end
	for _ = 1, Map.Plazas or 0 do
		table.insert(kinds, "Plaza")
	end
	for _ = 1, Map.ParkingLots or 0 do
		table.insert(kinds, "Parking")
	end
	while #kinds < cols * rows do
		table.insert(kinds, "Commercial")
	end
	for i = #kinds, 2, -1 do
		local j = rng:NextInteger(1, i)
		kinds[i], kinds[j] = kinds[j], kinds[i]
	end

	local roofs = {}
	local buildingIndex = 0
	local margin = 4 -- sidewalk strip between the street and the lots
	local function addBuilding(position: Vector3, w: number, d: number, floors: number, rotation: number, house: boolean?)
		buildingIndex += 1
		local spots, doors, roofTop = building(town, position + Vector3.new(0, 0.4, 0), w, d, floors, rotation, buildingIndex, house)
		for _, spot in spots do
			table.insert(layout.crystalSpots, spot)
		end
		for _, door in doors do
			table.insert(layout.doors, door)
		end
		table.insert(roofs, roofTop)
	end
	local function dumpster(position: Vector3, yaw: number)
		part(town, {
			Name = "Dumpster",
			Size = Vector3.new(6, 4, 3.5),
			CFrame = CFrame.new(position + Vector3.new(0, 2.4, 0)) * CFrame.Angles(0, yaw, 0),
			Color = pick({ Color3.fromRGB(46, 84, 58), Color3.fromRGB(60, 70, 96), Color3.fromRGB(110, 60, 40) }),
			Material = Enum.Material.Metal,
		})
	end
	local function bench(position: Vector3, yaw: number)
		part(town, {
			Name = "Bench",
			Size = Vector3.new(5, 0.4, 1.6),
			CFrame = CFrame.new(position + Vector3.new(0, 1.6, 0)) * CFrame.Angles(0, yaw, 0),
			Color = Color3.fromRGB(110, 86, 60),
			Material = Enum.Material.WoodPlanks,
		})
		part(town, {
			Name = "BenchBack",
			Size = Vector3.new(5, 1.4, 0.3),
			CFrame = CFrame.new(position + Vector3.new(0, 2.4, 0)) * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0, 0.7),
			Color = Color3.fromRGB(110, 86, 60),
			Material = Enum.Material.WoodPlanks,
		})
	end

	for index, kind in kinds do
		local cx = blockXs[(index - 1) % cols + 1]
		local cz = blockZs[(index - 1) // cols + 1]
		local c = O + Vector3.new(cx, 0, cz)
		local surface = if kind == "Park" then COLORS.Ground elseif kind == "Parking" then Color3.fromRGB(62, 60, 58) else COLORS.Sidewalk
		part(town, {
			Name = "Block",
			Size = Vector3.new(BW, 0.5, BD),
			CFrame = CFrame.new(c + Vector3.new(0, 0.15, 0)),
			Color = surface,
			Material = if kind == "Park" then Enum.Material.Grass elseif kind == "Parking" then Enum.Material.Asphalt else Enum.Material.Concrete,
		})

		if kind == "Commercial" then
			local lotD = (BD - 2 * margin - A) / 2
			local rowZ = A / 2 + lotD / 2
			if rng:NextNumber() < 0.5 then
				-- Four buildings around a cross of alleys.
				local lotW = (BW - 2 * margin - A) / 2
				local colX = A / 2 + lotW / 2
				for _, sx in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local w = rng:NextNumber(math.min(40, lotW - 4), lotW - 2)
						local d = rng:NextNumber(32, lotD - 2)
						addBuilding(c + Vector3.new(sx * colX, 0, sz * rowZ), w, d, rng:NextInteger(Map.Floors[1], Map.Floors[2]), if sz < 0 then 0 else math.pi)
					end
				end
				for _ = 1, rng:NextInteger(1, 3) do
					dumpster(c + Vector3.new(rng:NextNumber(-2, 2), 0, rng:NextNumber(-lotD, lotD)), rng:NextNumber(0, 0.3) + math.pi / 2)
				end
			else
				-- Two long buildings back to back across an alley.
				for _, sz in { -1, 1 } do
					local w = rng:NextNumber(70, BW - 2 * margin - 4)
					local d = rng:NextNumber(32, lotD - 2)
					addBuilding(c + Vector3.new(rng:NextNumber(-4, 4), 0, sz * rowZ), w, d, rng:NextInteger(Map.Floors[1], Map.Floors[2]), if sz < 0 then 0 else math.pi)
				end
			end
			for _ = 1, rng:NextInteger(1, 3) do
				dumpster(c + Vector3.new(rng:NextNumber(-BW / 2 + 10, BW / 2 - 10), 0, rng:NextNumber(-2, 2)), rng:NextNumber(-0.3, 0.3))
			end
		elseif kind == "Residential" then
			-- Two rows of houses facing the streets, a back alley between them.
			local lotD = (BD - 2 * margin - A) / 2
			local perRow = 3
			local lotW = (BW - 2 * margin) / perRow
			for _, sz in { -1, 1 } do
				for k = 1, perRow do
					local lx = -BW / 2 + margin + (k - 0.5) * lotW
					local w = rng:NextNumber(26, math.min(32, lotW - 5))
					local d = 28
					-- Set back toward the alley, leaving a front yard on the street side.
					local hz = sz * (A / 2 + d / 2 + 1)
					addBuilding(c + Vector3.new(lx, 0, hz), w, d, rng:NextInteger(Map.HouseFloors[1], Map.HouseFloors[2]), if sz < 0 then 0 else math.pi, true)
					-- Yard and a picket fence along the street.
					local yardDepth = lotD - d - 1
					local yardZ = sz * (A / 2 + d + 1 + yardDepth / 2)
					part(town, {
						Name = "Yard",
						Size = Vector3.new(lotW - 1.5, 0.1, yardDepth),
						CFrame = CFrame.new(c + Vector3.new(lx, 0.45, yardZ)),
						Color = COLORS.Ground,
						Material = Enum.Material.Grass,
						CanQuery = false,
					})
					local fenceZ = sz * (BD / 2 - margin - 0.5)
					local gate = 5
					for _, half in { -1, 1 } do
						local length = (lotW - 1.5 - gate) / 2
						part(town, {
							Name = "Fence",
							Size = Vector3.new(length, 3, 0.4),
							CFrame = CFrame.new(c + Vector3.new(lx + half * (gate / 2 + length / 2), 1.9, fenceZ)),
							Color = Color3.fromRGB(220, 214, 200),
							Material = Enum.Material.WoodPlanks,
						})
					end
					if rng:NextNumber() < 0.5 then
						bush(town, c + Vector3.new(lx + rng:NextNumber(-lotW / 3, lotW / 3), 0.4, yardZ))
					end
				end
			end
			for _ = 1, rng:NextInteger(1, 2) do
				dumpster(c + Vector3.new(rng:NextNumber(-BW / 2 + 10, BW / 2 - 10), 0, rng:NextNumber(-2, 2)), rng:NextNumber(-0.3, 0.3))
			end
		elseif kind == "Park" then
			for k, dir in { Vector3.xAxis, Vector3.zAxis } do
				part(town, {
					Name = "Path",
					Size = if dir == Vector3.xAxis then Vector3.new(BW, 0.1, 5) else Vector3.new(5, 0.1, BD),
					-- (the second path sits a hair higher so the crossing doesn't flicker)
					CFrame = CFrame.new(c + Vector3.new(0, 0.45 + (k - 1) * 0.02, 0)),
					Color = COLORS.Sidewalk,
					Material = Enum.Material.Concrete,
					CanQuery = false,
				})
			end
			for _ = 1, 10 do
				local p = c + Vector3.new(rng:NextNumber(-BW / 2 + 8, BW / 2 - 8), 0.4, rng:NextNumber(-BD / 2 + 8, BD / 2 - 8))
				if math.abs(p.X - c.X) > 5 and math.abs(p.Z - c.Z) > 5 then
					tree(town, p, rng:NextNumber(0.9, 1.25), rng:NextNumber() < 0.15)
				end
			end
			for _ = 1, 12 do
				bush(town, c + Vector3.new(rng:NextNumber(-BW / 2 + 4, BW / 2 - 4), 0.4, rng:NextNumber(-BD / 2 + 4, BD / 2 - 4)))
			end
			for _, offset in { Vector3.new(10, 0, 4), Vector3.new(-10, 0, -4) } do
				bench(c + offset + Vector3.new(0, 0.4, 0), 0)
			end
		elseif kind == "Plaza" then
			local broken = rng:NextNumber() < 0.5
			part(town, {
				Name = "Monument",
				Size = Vector3.new(7, if broken then 12 else 22, 7),
				CFrame = CFrame.new(c + Vector3.new(0, if broken then 6.4 else 11.4, 0)) * (if broken then CFrame.Angles(0.05, 0.3, -0.04) else CFrame.identity),
				Color = COLORS.Sidewalk,
				Material = Enum.Material.Marble,
			})
			if broken then
				part(town, {
					Name = "MonumentTop",
					Size = Vector3.new(7, 10, 7),
					CFrame = CFrame.new(c + Vector3.new(10, 3.8, -5)) * CFrame.Angles(math.pi / 2 - 0.1, 0.6, 0),
					Color = COLORS.Sidewalk,
					Material = Enum.Material.Marble,
				})
				rubble(town, c + Vector3.new(5, 0.4, 2), 5, 6, 2.5)
			end
			for k = 1, 6 do
				local a = k / 6 * math.pi * 2
				local p = c + Vector3.new(math.cos(a) * 30, 0, math.sin(a) * 24)
				part(town, {
					Name = "Planter",
					Size = Vector3.new(7, 2.5, 7),
					CFrame = CFrame.new(p + Vector3.new(0, 1.6, 0)),
					Color = COLORS.Sidewalk,
					Material = Enum.Material.Concrete,
				})
				bush(town, p + Vector3.new(0, 2.8, 0))
				table.insert(layout.crystalSpots, CFrame.new(c + Vector3.new(math.cos(a + 0.5) * 16, 0.4, math.sin(a + 0.5) * 13)))
			end
			for k = 1, 3 do
				bench(c + Vector3.new(-30 + k * 15, 0.4, 40), math.pi)
			end
		else -- Parking lot: rows of abandoned cars (cover for pilots).
			for row = -2, 2 do
				if row ~= 0 then
					for col = -6, 6 do
						if rng:NextNumber() < 0.6 then
							car(town, CFrame.new(c + Vector3.new(col * 8, 0.4, row * 18)) * CFrame.Angles(0, if row > 0 then 0 else math.pi, 0))
						end
					end
				end
			end
		end

		-- Streetlights on two corners of every block.
		streetlight(town, c + Vector3.new(BW / 2 - 2, 0.4, -BD / 2 + 2), Vector3.new(1, 0, 0))
		streetlight(town, c + Vector3.new(-BW / 2 + 2, 0.4, BD / 2 - 2), Vector3.new(-1, 0, 0))
		-- A hydrant or two.
		for _ = 1, rng:NextInteger(0, 2) do
			local side = if rng:NextNumber() < 0.5 then -1 else 1
			part(town, {
				Name = "Hydrant",
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(2.4, 1.1, 1.1),
				CFrame = CFrame.new(c + Vector3.new(rng:NextNumber(-BW / 2 + 6, BW / 2 - 6), 1.6, side * (BD / 2 - 1.5))) * CFrame.Angles(0, 0, math.pi / 2),
				Color = Color3.fromRGB(190, 50, 40),
				Material = Enum.Material.Metal,
			})
		end
	end

	-- Street markings: dashed centre lines (not through intersections) and crosswalks.
	local function nearAny(value: number, list, within: number): boolean
		for _, v in list do
			if math.abs(value - v) < within then
				return true
			end
		end
		return false
	end
	local marking = Color3.fromRGB(220, 190, 80)
	for _, x in streetXs do
		local z = -cityHalfD
		while z < cityHalfD do
			if not nearAny(z + 3, streetZs, S / 2 + 12) then -- clear of intersections and crosswalks
				part(town, {
					Name = "LaneMark",
					Size = Vector3.new(0.6, 0.05, 6),
					CFrame = CFrame.new(O + Vector3.new(x, 0.06, z + 3)),
					Color = marking,
					Transparency = 0.25,
					CanCollide = false,
					CanQuery = false,
				})
			end
			z += 16
		end
	end
	for _, z in streetZs do
		local x = -cityHalfW
		while x < cityHalfW do
			if not nearAny(x + 3, streetXs, S / 2 + 12) then
				part(town, {
					Name = "LaneMark",
					Size = Vector3.new(6, 0.05, 0.6),
					CFrame = CFrame.new(O + Vector3.new(x + 3, 0.06, z)),
					Color = marking,
					Transparency = 0.25,
					CanCollide = false,
					CanQuery = false,
				})
			end
			x += 16
		end
	end
	for _, x in streetXs do
		for _, z in streetZs do
			for _, approach in { Vector3.new(0, 0, 1), Vector3.new(1, 0, 0) } do
				local center = O + Vector3.new(x, 0.06, z) + approach * (S / 2 + 4)
				if math.abs(center.X - O.X) > cityHalfW - 4 or math.abs(center.Z - O.Z) > cityHalfD - 4 then
					continue -- past the edge of the city
				end
				for k = -2, 2 do
					local offset = Vector3.new(approach.Z, 0, approach.X) * (k * 3.4)
					part(town, {
						Name = "Crosswalk",
						Size = if approach.Z ~= 0 then Vector3.new(1.8, 0.05, 6) else Vector3.new(6, 0.05, 1.8),
						CFrame = CFrame.new(center + offset),
						Color = COLORS.Marking,
						Transparency = rng:NextNumber(0.2, 0.45),
						CanCollide = false,
						CanQuery = false,
					})
				end
			end
		end
	end

	-- Traffic lights at the intersections (dead), bus shelters along the streets.
	for i, x in streetXs do
		for j, z in streetZs do
			if (i + j) % 2 == 0 then
				local corner = O + Vector3.new(x + S / 2 - 2, 0, z + S / 2 - 2)
				part(town, {
					Name = "TrafficPole",
					Size = Vector3.new(0.6, 12, 0.6),
					CFrame = CFrame.new(corner + Vector3.new(0, 6.4, 0)) * (if rng:NextNumber() < 0.15 then CFrame.Angles(0.2, 0, 0.15) else CFrame.identity),
					Color = COLORS.Metal,
					Material = Enum.Material.Metal,
				})
				local box = part(town, {
					Name = "TrafficLight",
					Size = Vector3.new(1.4, 3.6, 1.2),
					CFrame = CFrame.new(corner + Vector3.new(-2.5, 11, 0)),
					Color = Color3.fromRGB(40, 40, 36),
					Material = Enum.Material.Metal,
					CanCollide = false,
				})
				for k, color in { Color3.fromRGB(90, 20, 20), Color3.fromRGB(90, 70, 20), Color3.fromRGB(20, 70, 30) } do
					part(town, {
						Name = "Lamp",
						Shape = Enum.PartType.Ball,
						Size = Vector3.new(0.8, 0.8, 0.8),
						CFrame = box.CFrame * CFrame.new(0, 1.1 - (k - 1) * 1.1, -0.5),
						Color = color,
						Material = Enum.Material.Glass,
						CanCollide = false,
						CanQuery = false,
					})
				end
			end
		end
	end
	for _ = 1, 6 do
		local bx = blockXs[rng:NextInteger(1, #blockXs)]
		local bz = blockZs[rng:NextInteger(1, #blockZs)]
		local side = if rng:NextNumber() < 0.5 then -1 else 1
		local p = O + Vector3.new(bx + rng:NextNumber(-BW / 4, BW / 4), 0.4, bz + side * (BD / 2 - 2.5))
		part(town, {
			Name = "ShelterRoof",
			Size = Vector3.new(9, 0.4, 3.4),
			CFrame = CFrame.new(p + Vector3.new(0, 7.2, 0)),
			Color = COLORS.Metal,
			Material = Enum.Material.Metal,
		})
		part(town, {
			Name = "ShelterBack",
			Size = Vector3.new(9, 5.5, 0.2),
			CFrame = CFrame.new(p + Vector3.new(0, 3.75, -side * 1.6)),
			Color = Color3.fromRGB(160, 190, 200),
			Material = Enum.Material.Glass,
			Transparency = 0.5,
		})
		for _, sx in { -4.3, 4.3 } do
			part(town, {
				Name = "ShelterPost",
				Size = Vector3.new(0.3, 7, 0.3),
				CFrame = CFrame.new(p + Vector3.new(sx, 3.5, -side * 1.4)),
				Color = COLORS.Metal,
				Material = Enum.Material.Metal,
			})
		end
	end

	-- Abandoned cars along the curbs, barriers mid-street.
	for _ = 1, 90 do
		local horizontal = rng:NextNumber() < 0.5
		local lane = (if rng:NextNumber() < 0.5 then -1 else 1) * (S / 2 - 5)
		if horizontal then
			local z = streetZs[rng:NextInteger(1, #streetZs)]
			local x = rng:NextNumber(-cityHalfW + 10, cityHalfW - 10)
			if not nearAny(x, streetXs, S / 2 + 10) then
				car(town, CFrame.new(O + Vector3.new(x, 0, z + lane)) * CFrame.Angles(0, math.pi / 2 + (if rng:NextNumber() < 0.5 then 0 else math.pi), 0))
			end
		else
			local x = streetXs[rng:NextInteger(1, #streetXs)]
			local z = rng:NextNumber(-cityHalfD + 10, cityHalfD - 10)
			if not nearAny(z, streetZs, S / 2 + 10) then
				car(town, CFrame.new(O + Vector3.new(x + lane, 0, z)) * CFrame.Angles(0, if rng:NextNumber() < 0.5 then 0 else math.pi, 0))
			end
		end
	end
	for _ = 1, 24 do
		local x = streetXs[rng:NextInteger(1, #streetXs)]
		local z = rng:NextNumber(-cityHalfD + 10, cityHalfD - 10)
		local tipped = rng:NextNumber() < 0.3
		part(town, {
			Name = "Barrier",
			Size = Vector3.new(8, 3.5, 1.5),
			CFrame = CFrame.new(O + Vector3.new(x + rng:NextNumber(-4, 4), if tipped then 0.75 else 1.75, z))
				* CFrame.Angles(0, rng:NextNumber(0, math.pi), 0)
				* (if tipped then CFrame.Angles(math.pi / 2, 0, 0) else CFrame.identity),
			Color = Color3.fromRGB(180, 175, 165),
			Material = Enum.Material.Concrete,
		})
	end

	-- The catastrophe (recent: still burning): craters, rubble, smoke, fires.
	local function streetPoint(): Vector3
		if rng:NextNumber() < 0.5 then
			return O + Vector3.new(streetXs[rng:NextInteger(1, #streetXs)] + rng:NextNumber(-10, 10), 0, rng:NextNumber(-cityHalfD, cityHalfD))
		end
		return O + Vector3.new(rng:NextNumber(-cityHalfW, cityHalfW), 0, streetZs[rng:NextInteger(1, #streetZs)] + rng:NextNumber(-10, 10))
	end
	local function anchor(position: Vector3): BasePart
		return part(town, {
			Name = "EffectAnchor",
			Size = Vector3.new(2, 1, 2),
			CFrame = CFrame.new(position),
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
		})
	end
	local hotSpots = {}
	for _ = 1, Map.Craters or 0 do
		local p = streetPoint()
		local radius = rng:NextNumber(8, 14)
		scorch(town, p, radius)
		for k = 1, 8 do
			local a = k / 8 * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
			rubble(town, p + Vector3.new(math.cos(a), 0, math.sin(a)) * radius * 0.9, 2, 2, 3)
		end
		table.insert(hotSpots, p)
	end
	for _ = 1, Map.RubbleHeaps or 0 do
		local p = streetPoint()
		rubble(town, p, rng:NextNumber(3, 6), rng:NextInteger(5, 10), rng:NextNumber(2.5, 4.5))
		table.insert(hotSpots, p)
	end
	for i = #roofs, 2, -1 do
		local j = rng:NextInteger(1, i)
		roofs[i], roofs[j] = roofs[j], roofs[i]
	end
	for i = 1, math.min(Map.SmokeColumns or 0, #roofs) do
		smoke(anchor(roofs[i] + Vector3.new(rng:NextNumber(-6, 6), 1, rng:NextNumber(-6, 6))), true)
	end
	for _ = 1, math.min(Map.Fires or 0, #hotSpots) do
		local spot = hotSpots[rng:NextInteger(1, #hotSpots)]
		local burning = anchor(spot + Vector3.new(0, 1, 0))
		fire(burning)
		smoke(burning, false)
	end

	-- Scrap deposit spots: down the middle of the streets (the curbs have the cars),
	-- plus a cluster around the dead centre so the richest tiers have somewhere to grow.
	-- Economy picks the tier from how central the spot is.
	layout.cityHalfSize = Vector2.new(cityHalfW, cityHalfD)
	for _ = 1, Map.DepositSpots or 160 do
		local x, z
		if rng:NextNumber() < 0.5 then
			x = streetXs[rng:NextInteger(1, #streetXs)] + rng:NextNumber(-8, 8)
			z = rng:NextNumber(-cityHalfD + 12, cityHalfD - 12)
		else
			x = rng:NextNumber(-cityHalfW + 12, cityHalfW - 12)
			z = streetZs[rng:NextInteger(1, #streetZs)] + rng:NextNumber(-8, 8)
		end
		table.insert(layout.depositSpots, CFrame.new(O + Vector3.new(x, 0, z)))
	end
	local nearestX, nearestZ = streetXs[1], streetZs[1]
	for _, x in streetXs do
		if math.abs(x) < math.abs(nearestX) then
			nearestX = x
		end
	end
	for _, z in streetZs do
		if math.abs(z) < math.abs(nearestZ) then
			nearestZ = z
		end
	end
	for k = 1, 8 do
		-- Along whichever street runs closest to the centre, within ~50 studs of it.
		local along = rng:NextNumber(-50, 50)
		local across = rng:NextNumber(-8, 8)
		local spot = if k % 2 == 0 then Vector3.new(nearestX + across, 0, along) else Vector3.new(along, 0, nearestZ + across)
		table.insert(layout.depositSpots, CFrame.new(O + spot))
	end

	return layout
end

return MapBuilder
