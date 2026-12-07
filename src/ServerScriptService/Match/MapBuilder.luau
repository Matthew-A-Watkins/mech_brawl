--[[
	MapBuilder
	Type:     ModuleScript
	Location: ServerScriptService > Match > MapBuilder

	Generates the match map (MatchConfig.Map) into Workspace.MatchMap + Terrain:

	  * 4 bases on the diagonals, each a flat bowl ringed by mountains (Terrain rock,
	    taller than a mech can jet) with one opening facing the city. Each base has a
	    spawn pad, a mech bay, an upgrade terminal (ProximityPrompt), a turret spot and,
	    until the battle starts, a forcefield dome that stops shots from outside.
	  * The city in the middle: a 6 x 5 grid of blocks with 40-stud streets (mechs fit
	    in the streets, not the buildings). Most blocks are walk-in buildings of 2-4
	    storeys plus a roof - pilot-sized doors, stairs inside, big upper windows to
	    shoot out of; two blocks are parks, one a square, two parking lots.
	    Streetlights, parked cars, crosswalks and barriers fill the streets.
	  * Plains between the city and the bases: rolling hills, rock clusters, groves of
	    trees and bushes for cover; the straight lanes from the base openings stay clear.
	  * A mountain wall + invisible barrier around the whole map.

	Build() returns the layout the match needs:
	  { bases = { { index, center, toTown, spawn: CFrame, mechSpot: CFrame,
	                terminal: BasePart, turretPosition, color, folder, shield } },
	    crystalSpots = { CFrame },                -- inside buildings + the square
	    doors = { { inside: Vector3, outside: Vector3 } },   -- grunts come out of these
	    townCenter }

	Note: this clears Workspace.Terrain when the match starts.
]]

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
	Ground = Color3.fromRGB(96, 120, 78),
	Road = Color3.fromRGB(52, 52, 56),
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

local function pick(list)
	return list[rng:NextInteger(1, #list)]
end

--[[
	A wall from local x = -length/2 .. length/2 (height `height`, thickness `t`), placed
	with `cframe` (centre of the wall's base). `openings` = { { x, width, bottom, top } }.
	Built from solid pieces around the openings.
]]
local function wall(parent: Instance, cframe: CFrame, length: number, height: number, t: number, color: Color3, openings)
	table.sort(openings, function(a, b)
		return a.x < b.x
	end)
	local cursor = -length / 2
	local function piece(x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 0.05 or y1 - y0 < 0.05 then
			return
		end
		part(parent, {
			Name = "Wall",
			Size = Vector3.new(x1 - x0, y1 - y0, t),
			CFrame = cframe * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, 0),
			Color = color,
			Material = Enum.Material.Concrete,
		})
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

--------------------------------------------------------------------------------
-- Props
--------------------------------------------------------------------------------
local function tree(parent: Instance, position: Vector3, scale: number)
	local height = rng:NextNumber(9, 15) * scale
	part(parent, {
		Name = "Trunk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, 1.6 * scale, 1.6 * scale),
		CFrame = CFrame.new(position + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.pi / 2),
		Color = COLORS.Trunk,
		Material = Enum.Material.Wood,
	})
	-- Leaves stop bullets (cover) but mechs push through them.
	for i = 1, rng:NextInteger(2, 4) do
		local r = rng:NextNumber(4.5, 7.5) * scale
		part(parent, {
			Name = "Leaves",
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * r * 2,
			CFrame = CFrame.new(position + Vector3.new(rng:NextNumber(-3, 3), height - 1 + i * 1.6, rng:NextNumber(-3, 3)) * 1),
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

local function car(parent: Instance, cframe: CFrame)
	local model = Instance.new("Model")
	model.Name = "Car"
	model.Parent = parent
	local color = pick(COLORS.Cars)
	part(model, {
		Name = "Body",
		Size = Vector3.new(4.6, 2.2, 9.5),
		CFrame = cframe * CFrame.new(0, 1.6, 0),
		Color = color,
		Material = Enum.Material.Metal,
	})
	part(model, {
		Name = "Cabin",
		Size = Vector3.new(4.2, 1.8, 5),
		CFrame = cframe * CFrame.new(0, 3.6, 0.4),
		Color = COLORS.Glass,
		Material = Enum.Material.Glass,
		Transparency = 0.2,
	})
	for _, z in { -3.2, 3.2 } do
		for _, x in { -2.2, 2.2 } do
			part(model, {
				Name = "Wheel",
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.8, 2, 2),
				CFrame = cframe * CFrame.new(x, 1, z),
				Color = Color3.fromRGB(25, 25, 28),
				CanCollide = false,
			})
		end
	end
end

local function streetlight(parent: Instance, position: Vector3, facing: Vector3)
	part(parent, {
		Name = "LampPost",
		Size = Vector3.new(0.6, 14, 0.6),
		CFrame = CFrame.new(position + Vector3.new(0, 7, 0)),
		Color = COLORS.Metal,
		Material = Enum.Material.Metal,
	})
	local head = position + Vector3.new(0, 14, 0) + facing * 2
	part(parent, {
		Name = "LampArm",
		Size = Vector3.new(0.4, 0.4, 4),
		CFrame = CFrame.lookAt(position + Vector3.new(0, 14, 0) + facing * 1, head + facing),
		Color = COLORS.Metal,
		Material = Enum.Material.Metal,
		CanCollide = false,
	})
	local bulb = part(parent, {
		Name = "LampBulb",
		Size = Vector3.new(1.4, 0.4, 1.4),
		CFrame = CFrame.new(head),
		Color = Color3.fromRGB(255, 235, 190),
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
	})
	local light = Instance.new("SpotLight")
	light.Face = Enum.NormalId.Bottom
	light.Range = 26
	light.Angle = 100
	light.Brightness = 2
	light.Color = Color3.fromRGB(255, 225, 170)
	light.Parent = bulb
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
		part(parent, {
			Name = "Slab",
			Size = Vector3.new(x1 - x0, 1, z1 - z0),
			CFrame = base * CFrame.new((x0 + x1) / 2, y - 0.5, (z0 + z1) / 2),
			Color = color,
			Material = material,
		})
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

local function building(parent: Instance, center: Vector3, w: number, d: number, floors: number, rotation: number, index: number)
	local Map = MatchConfig.Map
	local P = Map.FloorHeight
	local model = Instance.new("Model")
	model.Name = "Building" .. index
	model.Parent = parent
	local base = CFrame.new(center) * CFrame.Angles(0, rotation, 0)
	local t = 1
	local color = pick(COLORS.Wall)
	local trim = color:Lerp(Color3.new(0, 0, 0), 0.25)
	local door = { width = Map.DoorWidth, bottom = 0, top = Map.DoorHeight }
	local run = STEPS * STEP_RUN
	local spots = {}

	part(model, {
		Name = "Floor",
		Size = Vector3.new(w, 0.4, d),
		CFrame = base * CFrame.new(0, -0.2, 0),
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
		for i = 1, STEPS do
			local h = i * (P / STEPS)
			part(model, {
				Name = "Step",
				Size = Vector3.new(5, h, STEP_RUN),
				CFrame = base * CFrame.new(sx, y0 + h / 2, -run / 2 + (i - 0.5) * STEP_RUN),
				Color = trim,
				Material = Enum.Material.Concrete,
			})
		end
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
		local back = windows(w, if f == 0 then backDoorX else nil, big)
		if f == 0 then
			table.insert(front, { x = frontDoorX, width = door.width, bottom = door.bottom, top = door.top })
			table.insert(back, { x = backDoorX, width = door.width, bottom = door.bottom, top = door.top })
		end
		wall(model, floorBase * CFrame.new(0, 0, -d / 2 + t / 2), w, P, t, color, front)
		wall(model, floorBase * CFrame.new(0, 0, d / 2 - t / 2), w, P, t, color, back)
		wall(model, floorBase * CFrame.new(-w / 2 + t / 2, 0, 0) * CFrame.Angles(0, math.pi / 2, 0), d - 2 * t, P, t, color, windows(d - 2 * t, nil, big))
		wall(model, floorBase * CFrame.new(w / 2 - t / 2, 0, 0) * CFrame.Angles(0, math.pi / 2, 0), d - 2 * t, P, t, color, windows(d - 2 * t, nil, big))
		-- A trim band between storeys (outside).
		if f > 0 then
			part(model, {
				Name = "Trim",
				Size = Vector3.new(w + 0.6, 0.8, d + 0.6),
				CFrame = floorBase * CFrame.new(0, -0.2, 0),
				Color = trim,
				Material = Enum.Material.Concrete,
				CanQuery = false,
			})
		end

		local hole = stairs(f)
		-- The slab above this floor (the last one is the roof).
		slab(model, base, w - 2 * t, d - 2 * t, y0 + P, hole, COLORS.Floor, Enum.Material.WoodPlanks)

		-- Cover and crystal spots, away from the stairs band.
		local inner = w / 2 - 9
		for _ = 1, rng:NextInteger(1, 3) do
			local size = rng:NextNumber(3, 4.5)
			part(model, {
				Name = "Crate",
				Size = Vector3.new(size, size, size),
				CFrame = floorBase * CFrame.new(rng:NextNumber(-inner, inner), size / 2, rng:NextNumber(-d / 2 + 6, d / 2 - 6))
					* CFrame.Angles(0, rng:NextNumber(0, math.pi), 0),
				Color = COLORS.Crate,
				Material = Enum.Material.Wood,
			})
		end
		local count = if f == 0 then 2 else rng:NextInteger(1, 2)
		for i = 1, count do
			local sx = -inner + 2 * inner * ((i - 0.5) / count)
			table.insert(spots, floorBase * CFrame.new(sx, 0, rng:NextNumber(-d / 2 + 6, d / 2 - 6)))
		end
	end

	-- Roof: parapet and rooftop clutter (the last stairs come up through the roof slab).
	local roofY = floors * P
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

	-- Awnings over the doors and a neon sign on the street face.
	for _, info in { { x = frontDoorX, z = -d / 2 - 1.5 }, { x = backDoorX, z = d / 2 + 1.5 } } do
		part(model, {
			Name = "Awning",
			Size = Vector3.new(door.width + 3, 0.4, 3),
			CFrame = base * CFrame.new(info.x, Map.DoorHeight + 1.2, info.z),
			Color = pick(COLORS.Neon):Lerp(Color3.new(0.2, 0.2, 0.2), 0.45),
			Material = Enum.Material.Fabric,
			CanCollide = false,
		})
	end
	if floors >= 2 then
		local signColor = pick(COLORS.Neon)
		local sign = part(model, {
			Name = "Sign",
			Size = Vector3.new(math.min(w * 0.5, 16), 2.6, 0.4),
			CFrame = base * CFrame.new(0, P + 10.2, -d / 2 - 0.3),
			Color = signColor,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanQuery = false,
		})
		local glow = Instance.new("SurfaceLight")
		glow.Face = Enum.NormalId.Front
		glow.Color = signColor
		glow.Range = 14
		glow.Brightness = 1.2
		glow.Parent = sign
	end

	local doors = {
		{ inside = (base * CFrame.new(frontDoorX, 3, -d / 2 + 4)).Position, outside = (base * CFrame.new(frontDoorX, 3, -d / 2 - 9)).Position },
		{ inside = (base * CFrame.new(backDoorX, 3, d / 2 - 4)).Position, outside = (base * CFrame.new(backDoorX, 3, d / 2 + 9)).Position },
	}
	return spots, doors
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

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------
function MapBuilder.Build()
	local Map = MatchConfig.Map
	local O = Map.Origin
	local old = Workspace:FindFirstChild("MatchMap")
	if old then
		old:Destroy()
	end
	local root = folder("MatchMap", Workspace)
	local terrain = Workspace.Terrain
	terrain:Clear()

	-- Ground + world edge.
	local span = Map.HalfSize * 2 + 200
	part(root, {
		Name = "Ground",
		Size = Vector3.new(span, 4, span),
		CFrame = CFrame.new(O + Vector3.new(0, -2, 0)),
		Color = COLORS.Ground,
		Material = Enum.Material.Grass,
	})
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
		return math.abs(p.X - O.X) < Map.CityHalfWidth + margin and math.abs(p.Z - O.Z) < Map.CityHalfDepth + margin
	end

	-- Bases.
	local layout = { bases = {}, crystalSpots = {}, doors = {}, townCenter = O }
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
				tree(nature, q, rng:NextNumber(0.9, 1.35))
				trees += 1
			end
		end
		for _ = 1, rng:NextInteger(2, 5) do
			bush(nature, p + Vector3.new(rng:NextNumber(-26, 26), 0, rng:NextNumber(-26, 26)))
		end
	end

	-- City: a grid of blocks. Two are parks, one a square, two parking lots; the rest
	-- are walk-in buildings.
	local town = folder("City", root)
	local xs, zs = Map.CityColumns, Map.CityRows
	local blockW, blockD = Map.BlockSize.X, Map.BlockSize.Y
	part(town, {
		Name = "Asphalt",
		Size = Vector3.new(Map.CityHalfWidth * 2 + 50, 0.3, Map.CityHalfDepth * 2 + 50),
		CFrame = CFrame.new(O + Vector3.new(0, 0.05, 0)),
		Color = COLORS.Road,
		Material = Enum.Material.Asphalt,
	})
	local slots = {}
	for _, x in xs do
		for _, z in zs do
			table.insert(slots, O + Vector3.new(x, 0, z))
		end
	end
	for i = #slots, 2, -1 do
		local j = rng:NextInteger(1, i)
		slots[i], slots[j] = slots[j], slots[i]
	end
	local kinds = { "Park", "Park", "Square", "Parking", "Parking" }
	local buildingIndex = 0
	for i, center in slots do
		local kind = kinds[i] or "Building"
		part(town, {
			Name = "Sidewalk",
			Size = Vector3.new(blockW, 0.5, blockD),
			CFrame = CFrame.new(center + Vector3.new(0, 0.15, 0)),
			Color = if kind == "Park" then COLORS.Ground else COLORS.Sidewalk,
			Material = if kind == "Park" then Enum.Material.Grass else Enum.Material.Concrete,
		})
		if kind == "Building" then
			buildingIndex += 1
			local w = rng:NextNumber(38, blockW - 8)
			local d = rng:NextNumber(34, blockD - 8)
			local floors = rng:NextInteger(Map.Floors[1], Map.Floors[2])
			local spots, doors = building(town, center + Vector3.new(0, 0.4, 0), w, d, floors, if rng:NextNumber() < 0.5 then 0 else math.pi, buildingIndex)
			for _, spot in spots do
				table.insert(layout.crystalSpots, spot)
			end
			for _, door in doors do
				table.insert(layout.doors, door)
			end
		elseif kind == "Park" then
			for _ = 1, 7 do
				tree(town, center + Vector3.new(rng:NextNumber(-22, 22), 0.4, rng:NextNumber(-20, 20)), rng:NextNumber(0.9, 1.2))
			end
			for _ = 1, 7 do
				bush(town, center + Vector3.new(rng:NextNumber(-24, 24), 0.4, rng:NextNumber(-22, 22)))
			end
		elseif kind == "Square" then
			part(town, {
				Name = "Monument",
				Size = Vector3.new(7, 22, 7),
				CFrame = CFrame.new(center + Vector3.new(0, 11, 0)),
				Color = COLORS.Sidewalk,
				Material = Enum.Material.Marble,
			})
			for k = 1, 4 do
				local a = k * math.pi / 2 + math.pi / 4
				part(town, {
					Name = "Planter",
					Size = Vector3.new(7, 2.5, 7),
					CFrame = CFrame.new(center + Vector3.new(math.cos(a) * 18, 1.6, math.sin(a) * 16)),
					Color = COLORS.Sidewalk,
					Material = Enum.Material.Concrete,
				})
				bush(town, center + Vector3.new(math.cos(a) * 18, 2.8, math.sin(a) * 16))
				table.insert(layout.crystalSpots, CFrame.new(center + Vector3.new(math.cos(a + 0.8) * 12, 0.4, math.sin(a + 0.8) * 11)))
			end
		else -- Parking lot: rows of cars (cover for pilots).
			for row = -1, 1, 2 do
				for col = -3, 3 do
					if rng:NextNumber() < 0.7 then
						car(town, CFrame.new(center + Vector3.new(col * 7.5, 0.4, row * 11)) * CFrame.Angles(0, if row > 0 then 0 else math.pi, 0))
					end
				end
			end
		end
	end

	-- Streets run between the blocks (and around the edge).
	local streetXs = { xs[1] - (xs[2] - xs[1]) / 2 }
	for i = 1, #xs - 1 do
		table.insert(streetXs, (xs[i] + xs[i + 1]) / 2)
	end
	table.insert(streetXs, xs[#xs] + (xs[2] - xs[1]) / 2)
	local streetZs = { zs[1] - (zs[2] - zs[1]) / 2 }
	for i = 1, #zs - 1 do
		table.insert(streetZs, (zs[i] + zs[i + 1]) / 2)
	end
	table.insert(streetZs, zs[#zs] + (zs[2] - zs[1]) / 2)
	local rowPitch = zs[2] - zs[1]

	for _, x in streetXs do
		for _, z in streetZs do
			local corner = O + Vector3.new(x, 0.3, z)
			if rng:NextNumber() < 0.7 then
				streetlight(town, corner + Vector3.new(14, 0, 14), Vector3.new(-1, 0, 0))
			end
			for k = -3, 3 do
				part(town, {
					Name = "Crosswalk",
					Size = Vector3.new(1.6, 0.05, 7),
					CFrame = CFrame.new(corner + Vector3.new(k * 3, 0.02, 24)),
					Color = COLORS.Marking,
					CanCollide = false,
					CanQuery = false,
				})
			end
		end
	end
	for _ = 1, 40 do
		-- Parked along the north-south streets, nose to tail, clear of the crossings.
		local x = streetXs[rng:NextInteger(2, #streetXs - 1)] + (if rng:NextNumber() < 0.5 then -15 else 15)
		local z = rng:NextNumber(streetZs[1], streetZs[#streetZs])
		local fromCrossing = (z - streetZs[1]) % rowPitch
		if fromCrossing > 26 and fromCrossing < rowPitch - 26 then
			car(town, CFrame.new(O + Vector3.new(x, 0.3, z)) * CFrame.Angles(0, if rng:NextNumber() < 0.5 then 0 else math.pi, 0))
		end
	end
	for _ = 1, 22 do
		local x = streetXs[rng:NextInteger(1, #streetXs)]
		local z = rng:NextNumber(streetZs[1], streetZs[#streetZs])
		part(town, {
			Name = "Barrier",
			Size = Vector3.new(8, 3.5, 1.5),
			CFrame = CFrame.new(O + Vector3.new(x + rng:NextNumber(-8, 8), 1.9, z)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0),
			Color = Color3.fromRGB(200, 196, 186),
			Material = Enum.Material.Concrete,
		})
	end

	return layout
end

return MapBuilder
