--[[
	KitConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Kit > KitConfig

	The mech kit: one pick per category (Defense, Weapon, Movement, Special) on top of
	the base mech everyone has. This file is the catalog (what can be picked, names,
	descriptions) and every tuning value for every option.

	Picks are stored as attributes (KitDefense, KitWeapon, KitMovement, KitSpecial) on
	the player (what you've chosen) and on the mech (what it was built with). MechKit
	turns a pick into a per-mech config, the input layout and the mounted weapons.

	Later the plan is to upgrade parts of the kit during a match (farm resources, spend
	them); for now a test window (KitConfig.Window.Key) lets you pick freely.
]]

local KitConfig = {}

--------------------------------------------------------------------------------
-- INPUT / TEST WINDOW
--------------------------------------------------------------------------------
-- Defaults; players rebind them in the settings menu (ReplicatedStorage.Settings.Keybinds).
KitConfig.Keys = {
	Use = { Enum.KeyCode.E }, -- Board your mech (or steal one); hold to eject.
	Special = { Enum.KeyCode.R },
	ParryFallback = { Enum.KeyCode.F }, -- Sword + Barrier: right click is the barrier, so parry moves here.
}

KitConfig.Window = {
	Enabled = true, -- Testing: open the kit window any time.
	Key = Enum.KeyCode.L,
	RebuildMechOnApply = true, -- Testing: applying rebuilds your mech right away (normally: next life).
}

--------------------------------------------------------------------------------
-- CATALOG (first option in each category is the default)
--------------------------------------------------------------------------------
KitConfig.Categories = { "Defense", "Weapon", "Movement", "Special" }

KitConfig.Options = {
	Defense = {
		{ Id = "None", Name = "Standard Hull", Description = "The base hull. Stars add health." },
		{
			Id = "Fortified",
			Name = "Fortified Hull",
			Description = "Double mech health. Heavier: one fewer dash charge.",
		},
		{
			Id = "Electrified",
			Name = "Electrified Hull",
			Description = "Anything touching the mech is shocked and pushed off. Punches, sword hits, stomps and rams against you shock the attacker.",
		},
		{
			Id = "Barrier",
			Name = "Barrier Shield",
			Description = "Hold right click to raise a frontal shield. You can fire through it. Breaks under heavy fire. Your weapon pick moves to left click.",
		},
	},
	Weapon = {
		{ Id = "None", Name = "Laser Gatling", Description = "Just the gatling (left click). Stars add damage to every weapon." },
		{
			Id = "Shotgun",
			Name = "Scatter Cannon",
			Description = "Right click: a shoulder shotgun. Brutal up close, weak at range.",
		},
		{
			Id = "Beam",
			Name = "Lance Beam",
			Description = "Right click: a continuous beam that ramps up the longer it stays on one target. Overheats.",
		},
		{
			Id = "Sword",
			Name = "Arc Blade",
			Description = "Replaces the minigun. Left click slashes, each swing lunging forward. Right click parries and deflects bullets. +1 dash charge; dashing slashes what you pass through.",
		},
	},
	Movement = {
		{ Id = "None", Name = "Standard Dash", Description = "The normal dash. Stars recharge it faster (+1 charge at 3 and 5 stars)." },
		{ Id = "Blink", Name = "Blink", Description = "Your dash teleports you forward instead." },
		{
			Id = "FireTrail",
			Name = "Scorch Dash",
			Description = "Dashing leaves fire behind for 2s. Anyone in it burns.",
		},
		{
			Id = "Impact",
			Name = "Ram Dash",
			Description = "Dashing into an enemy damages and knocks them back. Walls do nothing.",
		},
	},
	Special = {
		{ Id = "None", Name = "No Special", Description = "No special ability." },
		{
			Id = "Rockets",
			Name = "Swarm Rockets",
			Description = "Hold the special key to lock targets in front of you, release to fire a volley of homing rockets (more rockets and bigger blasts with stars).",
		},
		{
			Id = "Dome",
			Name = "Bastion Dome",
			Description = "A forcefield dome around you that blocks shots and rockets from outside.",
		},
		{
			Id = "Drones",
			Name = "Repair Drones",
			Description = "Deploy 3 drones that heal your mech. They can be shot down.",
		},
		{
			Id = "LaserPulse",
			Name = "Sunder Laser",
			Description = "Charge for 1s (slowed), then fire a devastating piercing laser.",
		},
		{
			Id = "Emp",
			Name = "EMP Burst",
			Description = "Stuns nearby mechs (no dash, jets, weapons) and slows pilots. Pops domes and drones.",
		},
	},
}

--------------------------------------------------------------------------------
-- STARS (upgrades bought at your base during a match)
--   Every category has a star level, 1-5 (Special: 0 until you buy one). Buying a
--   different option in a category starts it at 1 star and refunds RefundFraction of
--   what you'd spent on the old one (its purchase + its stars).
--------------------------------------------------------------------------------
KitConfig.Stars = {
	Max = 5,
	UpgradeCost = { 80, 140, 220, 320 }, -- Scrap to reach 2, 3, 4, 5 stars (5 stars on one part = 760).
	OptionCost = { Defense = 150, Weapon = 150, Movement = 150, Special = 200 }, -- Buy a different option.
	RefundFraction = 0.5,
	-- Per star above 1:
	Health = 0.15, -- Defense: +15% mech health.
	DefenseEffect = 0.2, -- Defense: electric field damage, barrier health / regen.
	Damage = 0.12, -- Weapon: +12% damage for every mech weapon and melee.
	DashCooldown = 0.1, -- Movement: dash charges refill 10% faster (compounding)...
	DashChargesAt = { 3, 5 }, -- ...and +1 charge at these star levels.
	MovementEffect = 0.15, -- Movement: blink distance, fire damage, ram damage.
	SpecialPower = 0.12, -- Special: damage / healing / duration / radius / health.
	SpecialCooldown = 0.08, -- Special: -8% cooldown.
}

--------------------------------------------------------------------------------
-- DEFENSE
--------------------------------------------------------------------------------
KitConfig.Fortified = {
	HealthMultiplier = 2,
	DashChargePenalty = 1, -- Set to 0 for pure double health.
}

KitConfig.Electrified = {
	TickInterval = 0.25,
	FieldSize = Vector3.new(15, 21, 13), -- Box around the mech (centred on the hull, lowered by FieldDrop).
	FieldDrop = 3,
	MechDamage = 25, -- Per tick (100/s) to mechs touching you...
	PilotDamage = 12, -- ...and to pilots (48/s).
	Knockback = 55, -- Pushed away from you...
	KnockbackUp = 20,
	-- Melee against you (punch, sword, dash slash, ram, stomp) shocks the attacker:
	RetaliationMechDamage = 120,
	RetaliationPilotDamage = 40,
	RetaliationKnockback = 70,
}

KitConfig.Barrier = {
	Health = 900,
	RegenDelay = 3, -- Seconds after the last hit (or after lowering it) before it refills...
	RegenRate = 150, -- ...per second.
	BreakLockout = 4, -- Broken: can't raise it for this long.
	SpeedMultiplier = 0.85, -- Movement while it's raised.
	Size = Vector3.new(15, 16, 0.6),
	Offset = Vector3.new(0, 1.5, -7.5), -- From the hull centre (hull space).
}

--------------------------------------------------------------------------------
-- WEAPON: Arc Blade (the shotgun and beam are in WeaponConfig as MechShotgun / MechBeam)
--------------------------------------------------------------------------------
KitConfig.Sword = {
	ExtraDashCharges = 1,
	SwingInterval = 0.42, -- Between swings.
	ComboResetTime = 0.9, -- Swings alternate direction; the combo resets after this idle time.
	HitDelay = 0.1, -- From click to the hit.
	SwingLunge = 36, -- Forward speed added per swing (doesn't touch the dash meter).
	MechDamage = 240,
	PilotDamage = 100,
	Reach = 17, -- Hit box in front of the hull (like the punch, but bigger).
	Width = 15,
	Height = 18,
	Drop = 4,
	Knockback = 40,
	KnockbackUp = 15,

	-- Dashing with the blade slashes everything you pass through.
	DashSlash = {
		MechDamage = 160,
		PilotDamage = 100,
		Radius = 9, -- Around the mech each check.
		Height = 18,
	},

	-- Parry: a short window that deflects bullets coming from the front back at the shooter.
	Parry = {
		Window = 0.5,
		Cooldown = 1.1, -- From one parry starting to the next.
		FrontDot = 0.25, -- How far round to the sides it covers (dot with the mech's facing).
		ReflectMultiplier = 0.5, -- Deflected shots hit the shooter for this much of their damage.
	},
}

--------------------------------------------------------------------------------
-- MOVEMENT (dash variants)
--------------------------------------------------------------------------------
KitConfig.Blink = {
	Distance = 32, -- A normal dash covers ~18 studs.
	Radius = 3.5, -- Clearance checked along the way: you can't blink through walls.
	ExitSpeed = 60, -- Minimum speed after the blink, along the blink direction.
}

KitConfig.FireTrail = {
	DashDurationMultiplier = 1.5, -- The Scorch Dash itself lasts longer (a normal dash covers ~18 studs, this ~27)...
	TrailAfterDash = 0.35, -- ...and keeps laying fire this long after it ends (~45 studs of fire in all).
	PatchSpacing = 5, -- Studs between fire patches along the path.
	PatchSize = Vector3.new(16, 3, 8), -- Width across the path x burn height x length along it.
	Lifetime = 2, -- Seconds each patch burns.
	BurnDuration = 2, -- Standing in fire keeps you burning; it carries on this long after.
	MechDps = 70,
	PilotDps = 18,
}

KitConfig.Impact = {
	MechDamage = 260, -- At full dash speed (scales down with speed, to MinSpeedFactor).
	PilotDamage = 100,
	MinSpeedFactor = 0.5,
	ProbeDistance = 7, -- How far ahead of the hull contact is checked.
	Width = 12,
	Height = 18,
	Knockback = 95,
	KnockbackUp = 35,
	Rebound = 0.3, -- You keep this fraction of your speed, bouncing back.
	RateLimit = 0.25, -- Server: at most one ram this often.
}

--------------------------------------------------------------------------------
-- SPECIALS
--------------------------------------------------------------------------------
KitConfig.Rockets = {
	Cooldown = 10,
	-- Rockets per volley: Count at 1 star, +CountPerStar per star above (6 / 9 / 12 /
	-- 15 / 18). You can lock as many targets as you have rockets; rockets are shared
	-- out between the locks (with fewer locks, each target gets several).
	Count = 6,
	CountPerStar = 3,
	Volley = 0.55, -- The whole volley leaves over about this long, however many rockets.
	FireInterval = 0.07, -- (Slowest gap between rockets.)
	LockRange = 320,
	LockAngle = 24, -- Degrees from the crosshair.
	LockTime = 0.25, -- Holding R on a target this long locks it.
	MaxHoldTime = 3, -- Fires automatically after this long.
	Speed = 170,
	TurnRate = 150, -- Degrees per second: a dash can shake them.
	Lifetime = 4,
	ArmTime = 0.12, -- Can't hit anything for this long after launch.
	MechDamage = 90,
	PilotDamage = 45,
	-- Full damage on a direct hit; SplashFraction of it to everything else in the blast.
	-- Stars make the blasts bigger and meaner (on top of the Special damage bonus).
	SplashRadius = 8,
	SplashRadiusPerStar = 1.5,
	SplashFraction = 0.5,
	SplashFractionPerStar = 0.08, -- 0.5 at 1 star -> 0.82 at 5.
	Color = Color3.fromRGB(255, 170, 60),
}

KitConfig.Dome = {
	Cooldown = 15,
	Radius = 22,
	Health = 1500,
	Duration = 7,
	Color = Color3.fromRGB(110, 200, 255),
}

KitConfig.Drones = {
	Cooldown = 20,
	Count = 3,
	Duration = 8,
	HealPerSecond = 45, -- Per drone.
	Health = 120, -- Each drone can be shot down.
	OrbitRadius = 8,
	OrbitHeight = 7, -- Above the hull centre.
	OrbitSpeed = 2.4, -- Radians per second.
}

KitConfig.LaserPulse = {
	Cooldown = 10,
	ChargeTime = 1,
	ChargeSpeedMultiplier = 0.4, -- Slowed while charging.
	Range = 450,
	Radius = 5, -- Width of the blast (a spherecast); the beam you see is drawn bigger still.
	MechDamage = 650,
	PilotDamage = 200,
	MaxPierce = 5, -- Pierces this many targets; walls, barriers and domes stop it.
	BeamTime = 0.9, -- How long the beam visibly holds (damage is instant).
	Color = Color3.fromRGB(255, 80, 200),
}

KitConfig.Emp = {
	Cooldown = 12,
	Radius = 32,
	StunTime = 2, -- Mechs: no dash, jets, stomp, weapons or abilities; half speed; electric field and barrier off.
	PilotSlowTime = 3, -- Pilots on foot are slowed...
	PilotSlowMultiplier = 0.55,
	MechDamage = 60,
	PilotDamage = 20,
	Color = Color3.fromRGB(120, 200, 255),
}

--------------------------------------------------------------------------------
-- STATUS EFFECTS
--------------------------------------------------------------------------------
KitConfig.Status = {
	StunSpeedMultiplier = 0.5,
	BurnTickInterval = 0.25,
}

--------------------------------------------------------------------------------
-- SIZE: kit ranges above are written for a 1x mech; scale them with the mech
-- (MechConfig.Mech.Scale). Barrier size/offset are in model space and scale with the
-- model itself, so they're left alone.
--------------------------------------------------------------------------------
do
	local MechConfig = require(script.Parent.Parent:WaitForChild("MechConfig"))
	local S = MechConfig.Mech.Scale or 1
	local Sw = KitConfig.Sword
	Sw.Reach *= S
	Sw.Width *= S
	Sw.Height *= S
	Sw.Drop *= S
	Sw.DashSlash.Radius *= S
	Sw.DashSlash.Height *= S
	local I = KitConfig.Impact
	I.ProbeDistance *= S
	I.Width *= S
	I.Height *= S
	local E = KitConfig.Electrified
	E.FieldSize *= S
	E.FieldDrop *= S
	KitConfig.Drones.OrbitRadius *= S
	KitConfig.Drones.OrbitHeight *= S
	KitConfig.Blink.Radius *= S
	KitConfig.Blink.Distance *= 1 + (S - 1) * 0.5
	KitConfig.LaserPulse.Radius *= 1 + (S - 1) * 0.5
	KitConfig.Dome.Radius *= 1 + (S - 1) * 0.6
	KitConfig.FireTrail.PatchSize *= Vector3.new(1 + (S - 1) * 0.5, S, 1 + (S - 1) * 0.5)
end

return KitConfig
