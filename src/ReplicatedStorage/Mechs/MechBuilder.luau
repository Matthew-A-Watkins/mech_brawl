--[[
	MechBuilder
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > MechBuilder

	Builds the base mech (server calls Build; clients use the name constants to find
	joints and parts for animation). Retro-futuristic: cream armour, gunmetal frame,
	teal glow, amber thrusters and weak-point vent, cyan cockpit shield.

	Rig (Motor6Ds, animated procedurally by MechAnimator on every client):
	  HumanoidRootPart -RootJoint-> Pelvis -Waist-> Hull
	  Hull -RightShoulder-> RightUpperArm (+ minigun)   Hull -LeftShoulder-> LeftUpperArm
	  Pelvis -LeftHip/RightHip-> Thigh -Knee-> Shin -Ankle-> Foot
	  Hull -Canopy-> Cockpit glass (hinge)              MinigunBody -BarrelSpin-> BarrelHub

	Collision: only the Hull collides (walls, ceilings); legs/arms are visual. The
	Humanoid floats the root at HipHeight, so the mech steps over small obstacles.

	Damage zones (part attribute MechZone): "Cockpit" (front glass + shield), "Vent"
	(back weak point); everything else is Body.

	Model attributes: IsMech, Owner, PilotId, Health, MaxHealth, Shield, MaxShield,
	MovementMaxSpeed, HeadTop, Destroyed, plus animation state replicated from the pilot
	(MoveState, Jets, Spin, AimPitch, WallSide) and server state (Kneel, CanopyOpen).

	Kit (config.Kit, see Kit/KitConfig): Kit* attributes, and the parts for the picks -
	the right arm carries the left-click weapon (minigun / scatter cannon / lance beam /
	arc blade, "Muzzle"), a left-shoulder mount carries a right-click gun
	("SecondaryMuzzle"), plus the Barrier plate (MechZone "Barrier", hidden until raised),
	electrified coils, armour plates, rocket pod ("RocketPod"), laser emitter
	("LaserEmitter"), EMP coil, drone dock, ram plate.
]]

local MechKit = require(script.Parent:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(script.Parent.Kit:WaitForChild("KitConfig"))

local MechBuilder = {}

MechBuilder.Joints = {
	"RootJoint",
	"Waist",
	"LeftShoulder",
	"RightShoulder",
	"LeftHip",
	"RightHip",
	"LeftKnee",
	"RightKnee",
	"LeftAnkle",
	"RightAnkle",
	"Canopy",
	"BarrelSpin",
}

local CREAM = Color3.fromRGB(226, 218, 196)
local GUNMETAL = Color3.fromRGB(62, 66, 76)
local DARK = Color3.fromRGB(34, 34, 42)
local TEAL_GLASS = Color3.fromRGB(70, 200, 210)
local GLOW_TEAL = Color3.fromRGB(90, 255, 230)
local GLOW_AMBER = Color3.fromRGB(255, 150, 60)
local GLOW_RED = Color3.fromRGB(255, 80, 70)
local SHIELD = Color3.fromRGB(110, 220, 255)
local ELECTRIC = Color3.fromRGB(120, 200, 255)
local BLADE = Color3.fromRGB(200, 240, 255)
local BEAM = Color3.fromRGB(150, 110, 255)
local HEAL = Color3.fromRGB(110, 255, 150)

local ALONG_Z = CFrame.Angles(0, math.pi / 2, 0) -- cylinders are built along X; turn them to Z

local function part(model: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, props: { [string]: any }?)
	local p = Instance.new(if props and props.ClassName then props.ClassName else "Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = false
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	local writable: any = p
	for key, value in props or {} do
		if key ~= "ClassName" then
			writable[key] = value
		end
	end
	p.Parent = model
	return p
end

local function weld(part0: BasePart, part1: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = part0
	w.Part1 = part1
	w.Parent = part1
end

local function motor(name: string, part0: BasePart, part1: BasePart, pivot: CFrame): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = part0.CFrame:Inverse() * pivot
	m.C1 = part1.CFrame:Inverse() * pivot
	m.Parent = part0
	return m
end

--[[
	Builds a mech standing with its feet at `cframe` (facing cframe.LookVector).
	Returns the Model (not parented). `config` is MechConfig.
]]
function MechBuilder.Build(config, ownerUserId: number, cframe: CFrame): Model
	local M = config.Mech
	local loadout = MechKit.Sanitize(config.Kit)
	local mounts = MechKit.Mounts(loadout)
	local model = Instance.new("Model")
	model.Name = "Mech"
	-- Stream the whole mech in at once (with StreamingEnabled, parts could otherwise
	-- arrive piecemeal and clients would see a mech without its joints).
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic

	-- Built facing -Z with feet at y = 0, then pivoted into place at the end.
	local function at(x, y, z)
		return CFrame.new(x, y, z)
	end

	-- ROOT + HUMANOID ------------------------------------------------------------
	local root = part(model, "HumanoidRootPart", Vector3.new(4, 4, 4), at(0, 9, 0), DARK, {
		Transparency = 1,
		Massless = false,
		RootPriority = 127, -- stays the assembly root even with a pilot welded in
	})
	model.PrimaryPart = root

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15 -- R15 = HipHeight is absolute
	humanoid.HipHeight = 7 -- root centre = HipHeight + root.Size.Y / 2 = 9
	humanoid.AutomaticScalingEnabled = false
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.Parent = model

	-- BODY ------------------------------------------------------------------------
	local pelvis = part(model, "Pelvis", Vector3.new(5, 2, 4), at(0, 9, 0), GUNMETAL, { Material = Enum.Material.Metal })
	motor("RootJoint", root, pelvis, at(0, 9, 0))

	local hull = part(model, "Hull", Vector3.new(8, 6, 6), at(0, 13, 0), CREAM, {
		CanCollide = true,
		Massless = false,
	})
	motor("Waist", pelvis, hull, at(0, 10, 0))
	weld(hull, part(model, "HullStripe", Vector3.new(8.05, 0.4, 6.05), at(0, 11.2, 0), GLOW_TEAL, { Material = Enum.Material.Neon }))
	weld(hull, part(model, "HullFrame", Vector3.new(8.2, 0.8, 6.2), at(0, 10.2, 0), GUNMETAL, { Material = Enum.Material.Metal }))

	-- Cockpit: hinged glass on the front, shield bubble in front of it.
	local cockpit = part(model, "Cockpit", Vector3.new(5, 2.6, 0.5), at(0, 13.8, -3.2), TEAL_GLASS, {
		Transparency = 0.3,
		Reflectance = 0.2,
		Material = Enum.Material.Glass,
	})
	cockpit:SetAttribute("MechZone", "Cockpit")
	motor("Canopy", hull, cockpit, at(0, 15.1, -3.2))
	local shield = part(model, "CockpitShield", Vector3.new(6.2, 3.8, 0.25), at(0, 13.8, -3.9), SHIELD, {
		Transparency = 0.6,
		Material = Enum.Material.ForceField,
	})
	shield:SetAttribute("MechZone", "Cockpit")
	weld(hull, shield)

	-- Weak-point vent on the back.
	local vent = part(model, "Vent", Vector3.new(4.2, 3, 0.8), at(0, 13, 3.3), GLOW_AMBER, { Material = Enum.Material.Neon })
	vent:SetAttribute("MechZone", "Vent")
	weld(hull, vent)
	for i, y in { 12.2, 13, 13.8 } do
		local bar = part(model, "VentBar" .. i, Vector3.new(4.3, 0.25, 0.9), at(0, y, 3.3), DARK)
		bar:SetAttribute("MechZone", "Vent")
		weld(hull, bar)
	end

	-- Sensor head (deliberately not named "Head": Humanoid treats that name specially).
	local sensor = part(model, "SensorHead", Vector3.new(2.6, 1.6, 2.4), at(0, 16.8, -0.6), DARK)
	weld(hull, sensor)
	weld(hull, part(model, "Visor", Vector3.new(2.2, 0.4, 0.1), at(0, 16.9, -1.85), GLOW_TEAL, { Material = Enum.Material.Neon }))

	-- Jump-jet thrusters on the back (flames shown by the animator).
	for _, x in { -2.3, 2.3 } do
		weld(hull, part(model, "Thruster", Vector3.new(1.4, 1.6, 1.4), at(x, 11.2, 3.6), DARK, { Material = Enum.Material.Metal }))
		local flame = part(model, "Flame", Vector3.new(1, 2.6, 1), at(x, 9.4, 3.9), GLOW_AMBER, {
			Material = Enum.Material.Neon,
			Transparency = 1,
			CanQuery = false,
		})
		local light = Instance.new("PointLight")
		light.Color = GLOW_AMBER
		light.Brightness = 3
		light.Range = 14
		light.Enabled = false
		light.Parent = flame
		weld(hull, flame)
	end

	-- Pilot seat inside the hull, and the hatch point the pilot leaps to / ejects from.
	local seat = part(model, "PilotSeat", Vector3.new(2, 0.4, 2), at(0, 12.2, 0.5), DARK, {
		ClassName = "Seat",
		Transparency = 1,
		CanQuery = false,
	})
	seat:SetAttribute("MechSeat", true)
	weld(hull, seat)
	local hatch = Instance.new("Attachment")
	hatch.Name = "Hatch"
	hatch.Position = Vector3.new(0, 4.5, -4) -- above the front of the hull (hull space)
	hatch.Parent = hull

	-- ARMS ------------------------------------------------------------------------
	-- Right: the left-click weapon.
	local rightArm = part(model, "RightUpperArm", Vector3.new(1.8, 3.6, 1.8), at(5.3, 13, 0), GUNMETAL, { Material = Enum.Material.Metal })
	motor("RightShoulder", hull, rightArm, at(5.3, 15, 0))
	weld(rightArm, part(model, "RightShoulderPad", Vector3.new(2.6, 2.4, 3.4), at(5.3, 15, 0), CREAM))
	if mounts.Primary == "MechMinigun" then
		local gunBody = part(model, "MinigunBody", Vector3.new(2.4, 2.4, 3.6), at(5.3, 10.6, -1.2), DARK, { Material = Enum.Material.Metal })
		weld(rightArm, gunBody)
		weld(gunBody, part(model, "MinigunStripe", Vector3.new(2.45, 0.3, 3), at(5.3, 11.4, -1.2), GLOW_RED, { Material = Enum.Material.Neon }))
		local hub = part(model, "BarrelHub", Vector3.new(1.4, 1.4, 0.6), at(5.3, 10.6, -3.3), GUNMETAL, { Material = Enum.Material.Metal })
		motor("BarrelSpin", gunBody, hub, at(5.3, 10.6, -3.3))
		for i = 0, 5 do
			local a = i * math.pi / 3
			local barrel = part(
				model,
				"Barrel",
				Vector3.new(4, 0.4, 0.4),
				CFrame.new(5.3 + math.cos(a) * 0.55, 10.6 + math.sin(a) * 0.55, -5.3) * ALONG_Z,
				GUNMETAL,
				{ Shape = Enum.PartType.Cylinder, Material = Enum.Material.Metal }
			)
			weld(hub, barrel)
		end
		weld(gunBody, part(model, "MuzzleRing", Vector3.new(0.25, 1.9, 1.9), CFrame.new(5.3, 10.6, -7.35) * ALONG_Z, GLOW_RED, {
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
		}))
		weld(gunBody, part(model, "Muzzle", Vector3.new(0.2, 0.2, 0.2), at(5.3, 10.6, -7.6), DARK, {
			Transparency = 1,
			CanQuery = false,
		}))
	elseif mounts.Primary == "Sword" then
		MechBuilder._buildSword(model, rightArm, at)
	else
		MechBuilder._buildGun(model, rightArm, at, mounts.Primary, Vector3.new(5.3, 10.6, -1.2), "Muzzle", 1)
	end
	if mounts.Secondary then
		-- Right-click gun on a left-shoulder mount (fixed to the hull; bolts still aim at the crosshair).
		local mount = part(model, "SecondaryMount", Vector3.new(1.6, 0.8, 1.6), at(-4.6, 16.4, 0.4), GUNMETAL, { Material = Enum.Material.Metal })
		weld(hull, mount)
		MechBuilder._buildGun(model, hull, at, mounts.Secondary, Vector3.new(-4.6, 17.4, -0.4), "SecondaryMuzzle", 0.7)
	end

	-- Left: armoured arm with a big fist.
	local leftArm = part(model, "LeftUpperArm", Vector3.new(1.8, 3.6, 1.8), at(-5.3, 13, 0), GUNMETAL, { Material = Enum.Material.Metal })
	motor("LeftShoulder", hull, leftArm, at(-5.3, 15, 0))
	weld(leftArm, part(model, "LeftShoulderPad", Vector3.new(2.6, 2.4, 3.4), at(-5.3, 15, 0), CREAM))
	weld(leftArm, part(model, "LeftForearm", Vector3.new(2, 3.2, 2), at(-5.3, 9.6, -0.6), CREAM))
	weld(leftArm, part(model, "LeftFist", Vector3.new(2.4, 2, 2.4), at(-5.3, 7.6, -0.8), GUNMETAL, { Material = Enum.Material.Metal }))

	-- LEGS ------------------------------------------------------------------------
	for _, side in { -1, 1 } do
		local name = if side < 0 then "Left" else "Right"
		local x = side * 2.3
		local thigh = part(model, name .. "Thigh", Vector3.new(2, 4.4, 2.4), at(x, 6.2, 0), GUNMETAL, { Material = Enum.Material.Metal })
		motor(name .. "Hip", pelvis, thigh, at(x, 8.4, 0))
		local shin = part(model, name .. "Shin", Vector3.new(1.8, 3.6, 2), at(x, 2.2, 0), CREAM)
		motor(name .. "Knee", thigh, shin, at(x, 4.1, 0))
		weld(shin, part(model, name .. "KneePad", Vector3.new(2.2, 1.4, 1), at(x, 4.1, -1.3), CREAM))
		weld(shin, part(model, name .. "ShinGlow", Vector3.new(0.3, 2.4, 0.1), at(x, 2.4, -1.05), GLOW_TEAL, { Material = Enum.Material.Neon }))
		local foot = part(model, name .. "Foot", Vector3.new(2.8, 0.8, 4.2), at(x, 0.4, -0.5), DARK, { Material = Enum.Material.Metal })
		motor(name .. "Ankle", shin, foot, at(x, 0.7, 0))
	end

	MechBuilder._buildKit(model, hull, at, loadout)

	-- ATTRIBUTES ------------------------------------------------------------------
	model:SetAttribute("IsMech", true)
	model:SetAttribute("Owner", ownerUserId)
	model:SetAttribute("PilotId", 0)
	model:SetAttribute("Health", M.Health)
	model:SetAttribute("MaxHealth", M.Health)
	model:SetAttribute("Shield", M.Shield)
	model:SetAttribute("MaxShield", M.Shield)
	model:SetAttribute("MovementMaxSpeed", M.MovementMaxSpeed)
	-- Size: everything above is built at 1x; scale the finished model (parts, joints,
	-- attachments, effects) and the Humanoid's float height with it.
	local S = M.Scale or 1
	if S ~= 1 then
		model:ScaleTo(S)
		humanoid.HipHeight = 7 * S
	end
	model:SetAttribute("Scale", S)
	model:SetAttribute("HeadTop", (17.6 - 9) * S) -- top of the sensor head above the root centre
	model:SetAttribute("Destroyed", false)
	model:SetAttribute("Kneel", false)
	model:SetAttribute("CanopyOpen", false)
	model:SetAttribute("MoveState", "Grounded")
	model:SetAttribute("Jets", false)
	model:SetAttribute("Spin", 0)
	model:SetAttribute("Heat", 0)
	model:SetAttribute("Punch", 0)
	model:SetAttribute("AimPitch", 0)
	model:SetAttribute("WallSide", 0)
	MechKit.Write(model, loadout)
	model:SetAttribute("Swing", 0)
	model:SetAttribute("SpecialReadyAt", 0)
	model:SetAttribute("StunUntil", 0)
	model:SetAttribute("ParryUntil", 0)
	model:SetAttribute("LaserCharging", false)
	model:SetAttribute("BeamOn", false)
	if loadout.Defense == "Barrier" then
		model:SetAttribute("BarrierUp", false)
		local barrierHealth = KitConfig.Barrier.Health * (if config.KitScale then config.KitScale.Defense else 1)
		model:SetAttribute("BarrierHealth", barrierHealth)
		model:SetAttribute("BarrierMax", barrierHealth)
	end

	model:PivotTo(cframe * CFrame.new(0, 9 * S, 0)) -- pivot = root; feet land on `cframe`
	return model
end

-- A gun on the right arm (scale 1) or the shoulder mount (smaller). `base` = gun body centre.
function MechBuilder._buildGun(model: Model, anchor: BasePart, at, weaponId: string, base: Vector3, muzzleName: string, scale: number)
	local x, y, z = base.X, base.Y, base.Z
	local function s(v: Vector3)
		return v * scale
	end
	local body = part(model, muzzleName .. "Body", s(Vector3.new(2.6, 2.4, 3.6)), at(x, y, z), DARK, { Material = Enum.Material.Metal })
	weld(anchor, body)
	local muzzleZ
	if weaponId == "MechShotgun" then
		-- Scatter cannon: two fat, short barrels and an amber band.
		for _, dx in { -0.55, 0.55 } do
			weld(body, part(model, "ShotgunBarrel", s(Vector3.new(2.8, 1, 1)), CFrame.new(x + dx * scale, y, z - 3 * scale) * ALONG_Z, GUNMETAL, {
				Shape = Enum.PartType.Cylinder,
				Material = Enum.Material.Metal,
			}))
		end
		weld(body, part(model, "ShotgunBand", s(Vector3.new(2.65, 0.4, 0.6)), at(x, y + 0.6 * scale, z - 1.4 * scale), GLOW_AMBER, { Material = Enum.Material.Neon }))
		muzzleZ = z - 4.6 * scale
	else
		-- Lance beam: a long emitter with glowing rings.
		weld(body, part(model, "BeamLance", s(Vector3.new(5.5, 0.9, 0.9)), CFrame.new(x, y, z - 4.4 * scale) * ALONG_Z, GUNMETAL, {
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Metal,
		}))
		for i = 1, 3 do
			weld(body, part(model, "BeamRing", s(Vector3.new(0.3, 1.4, 1.4)), CFrame.new(x, y, z - (2.4 + i * 1.3) * scale) * ALONG_Z, BEAM, {
				Shape = Enum.PartType.Cylinder,
				Material = Enum.Material.Neon,
			}))
		end
		muzzleZ = z - 7.3 * scale
	end
	weld(body, part(model, muzzleName, Vector3.new(0.2, 0.2, 0.2), at(x, y, muzzleZ), DARK, {
		Transparency = 1,
		CanQuery = false,
	}))
end

-- Arc blade in the right hand, pointing forward.
function MechBuilder._buildSword(model: Model, arm: BasePart, at)
	local hilt = part(model, "SwordHilt", Vector3.new(1.1, 1.1, 2.6), at(5.3, 10.4, -1), DARK, { Material = Enum.Material.Metal })
	weld(arm, hilt)
	weld(hilt, part(model, "SwordGuard", Vector3.new(1.4, 3, 0.6), at(5.3, 10.4, -2.4), GUNMETAL, { Material = Enum.Material.Metal }))
	weld(hilt, part(model, "Blade", Vector3.new(0.4, 1.7, 12), at(5.3, 10.6, -8.7), BLADE, {
		Material = Enum.Material.Metal,
		Reflectance = 0.3,
	}))
	weld(hilt, part(model, "BladeEdge", Vector3.new(0.5, 0.35, 12), at(5.3, 9.65, -8.7), GLOW_TEAL, {
		Material = Enum.Material.Neon,
		CanQuery = false,
	}))
	weld(hilt, part(model, "Muzzle", Vector3.new(0.2, 0.2, 0.2), at(5.3, 10.6, -14.7), DARK, {
		Transparency = 1,
		CanQuery = false,
	}))
end

-- Everything else the kit adds to the hull.
function MechBuilder._buildKit(model: Model, hull: BasePart, at, loadout)
	local function bolt(name: string, size: Vector3, cframe: CFrame, color: Color3, props: { [string]: any }?)
		local p = part(model, name, size, cframe, color, props)
		weld(hull, p)
		return p
	end

	-- Defense
	if loadout.Defense == "Fortified" then
		for _, x in { -4.35, 4.35 } do
			bolt("ArmorPlate", Vector3.new(0.7, 4.6, 5.4), at(x, 13, 0), CREAM)
			bolt("ArmorRivet", Vector3.new(0.75, 0.4, 5.5), at(x, 14.2, 0), GUNMETAL, { Material = Enum.Material.Metal })
		end
		bolt("ArmorCollar", Vector3.new(8.4, 0.9, 6.4), at(0, 16.2, 0), GUNMETAL, { Material = Enum.Material.Metal })
	elseif loadout.Defense == "Electrified" then
		for _, x in { -4.15, 4.15 } do
			for i, y in { 11.6, 13, 14.4 } do
				bolt("Coil" .. i, Vector3.new(0.4, 0.35, 5.2), at(x, y, 0), ELECTRIC, { Material = Enum.Material.Neon, CanQuery = false })
			end
		end
		local field = Instance.new("ParticleEmitter")
		field.Name = "ElectricField"
		field.Color = ColorSequence.new(ELECTRIC)
		field.LightEmission = 1
		field.Rate = 18
		field.Lifetime = NumberRange.new(0.08, 0.18)
		field.Speed = NumberRange.new(10, 20)
		field.SpreadAngle = Vector2.new(180, 180)
		field.Size = NumberSequence.new(0.6, 0)
		field.Parent = hull
		local light = Instance.new("PointLight")
		light.Name = "ElectricLight"
		light.Color = ELECTRIC
		light.Brightness = 1.5
		light.Range = 16
		light.Parent = hull
	elseif loadout.Defense == "Barrier" then
		local B = KitConfig.Barrier
		local o = B.Offset
		local barrier = bolt("Barrier", B.Size, at(o.X, 13 + o.Y, o.Z), SHIELD, {
			Material = Enum.Material.ForceField,
			Transparency = 1,
			CanQuery = false, -- the server turns this on while it's raised
		})
		barrier:SetAttribute("MechZone", "Barrier")
		bolt("BarrierEmitter", Vector3.new(3, 0.5, 0.5), at(0, 10.4, -3.2), SHIELD, { Material = Enum.Material.Neon, CanQuery = false })
	end

	-- Movement
	if loadout.Movement == "Impact" then
		bolt("RamPlate", Vector3.new(6.4, 1.4, 1), at(0, 10.7, -3.5), GUNMETAL, { Material = Enum.Material.DiamondPlate })
	elseif loadout.Movement == "Blink" then
		for _, x in { -2.3, 2.3 } do
			bolt("BlinkFin", Vector3.new(0.3, 1.8, 1.2), at(x, 12.4, 3.6), GLOW_TEAL, { Material = Enum.Material.Neon, CanQuery = false })
		end
	elseif loadout.Movement == "FireTrail" then
		for _, x in { -2.3, 2.3 } do
			bolt("ScorchNozzle", Vector3.new(1.6, 0.5, 1.6), at(x, 10.2, 3.6), GLOW_AMBER, { Material = Enum.Material.Neon, CanQuery = false })
		end
	end

	-- Special
	local special = loadout.Special
	if special == "Rockets" then
		local pod = bolt("RocketPod", Vector3.new(2.6, 2, 3), at(3.2, 17.1, 1.6), GUNMETAL, { Material = Enum.Material.Metal })
		pod:SetAttribute("MechZone", "Body")
		for ix = 0, 1 do
			for iy = 0, 1 do
				bolt("RocketTube", Vector3.new(0.7, 0.7, 0.2), at(2.65 + ix * 1.1, 16.6 + iy * 1, 0.05), GLOW_AMBER, {
					Material = Enum.Material.Neon,
					CanQuery = false,
				})
			end
		end
	elseif special == "LaserPulse" then
		bolt("LaserEmitter", Vector3.new(0.4, 1.8, 1.8), CFrame.new(0, 11.4, -3.25) * ALONG_Z, Color3.fromRGB(255, 80, 200), {
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
			CanQuery = false,
		})
	elseif special == "Emp" then
		bolt("EmpCoil", Vector3.new(1.6, 1.6, 1.6), at(0, 16.6, 2.2), ELECTRIC, {
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Neon,
			CanQuery = false,
		})
	elseif special == "Drones" then
		bolt("DroneDock", Vector3.new(4, 0.8, 1.4), at(0, 16.2, 2.6), GUNMETAL, { Material = Enum.Material.Metal })
		bolt("DroneDockGlow", Vector3.new(3.6, 0.2, 1.2), at(0, 16.65, 2.6), HEAL, { Material = Enum.Material.Neon, CanQuery = false })
	elseif special == "Dome" then
		bolt("DomeProjector", Vector3.new(1.2, 1.4, 1.2), at(0, 17.6, 1.8), SHIELD, {
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.Neon,
			CanQuery = false,
		})
	end
end

--[[
	Repair drones (server, when the special is used): `count` drones on Motor6Ds from the
	hull, in a "Drones" folder; MechAnimator flies them in orbit. Each has DroneHealth.
]]
function MechBuilder.BuildDrones(mech: Model, count: number, health: number): Folder?
	local hull = mech:FindFirstChild("Hull")
	if not hull or not hull:IsA("BasePart") then
		return nil
	end
	local old = mech:FindFirstChild("Drones")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Drones"
	local scale = mech:GetAttribute("Scale") or 1
	local hullAttachment = hull:FindFirstChild("DroneBeamTarget") or Instance.new("Attachment")
	hullAttachment.Name = "DroneBeamTarget"
	hullAttachment.Parent = hull
	for i = 1, count do
		local drone = part(folder, "Drone", Vector3.new(1.6, 1, 1.6) * scale, hull.CFrame, HEAL, {
			Material = Enum.Material.Neon,
			CanQuery = true,
		})
		drone:SetAttribute("DroneHealth", health)
		drone:SetAttribute("DroneIndex", i)
		local m = Instance.new("Motor6D")
		m.Name = "DroneMotor"
		m.Part0 = hull
		m.Part1 = drone
		m.Parent = drone
		local attachment = Instance.new("Attachment")
		attachment.Parent = drone
		local beam = Instance.new("Beam")
		beam.Attachment0 = attachment
		beam.Attachment1 = hullAttachment
		beam.Color = ColorSequence.new(HEAL)
		beam.LightEmission = 1
		beam.Width0 = 0.3
		beam.Width1 = 0.1
		beam.Transparency = NumberSequence.new(0.3)
		beam.FaceCamera = true
		beam.Parent = drone
	end
	folder.Parent = mech
	return folder
end

return MechBuilder
