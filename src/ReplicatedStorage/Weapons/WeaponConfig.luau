--[[
	WeaponConfig
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > WeaponConfig

	Every weapon tuning value. Shared by client (feel, visuals) and server (validation,
	damage), so both always agree on fire rate, magazine size, reload time, etc.
	Angles in degrees, speeds in studs/s, times in seconds.
]]

local Config = {}

--------------------------------------------------------------------------------
-- LOADOUT / KEYS
--------------------------------------------------------------------------------
Config.Loadout = { "Rifle", "Pistol", "Knife", "Sniper" } -- 1 = AR, 2 = Pistol, 3 = Knife, 4 = Sniper.
Config.DefaultSlot = 3 -- You spawn holding the knife. Set to 1 to spawn with the AR out.

Config.Keys = {
	Slots = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four },
	Reload = Enum.KeyCode.R,
	Fire = Enum.UserInputType.MouseButton1,
	Aim = Enum.UserInputType.MouseButton2,
}

-- Aiming down sights (weapons with an Aim table, currently the AR).
Config.Aiming = {
	Mode = "Hold", -- "Hold" right mouse to aim, or "Toggle" it on/off (CS-scope style).
	ScaleSensitivity = true, -- Lower mouse sensitivity while zoomed so turning feels the same (see Aim.Sensitivity per weapon).
}

-- You can't sprint and shoot: firing drops you out of a sprint, and sprint stays blocked
-- this long after your last shot. Walking, sliding, air and dashing are unaffected.
Config.SprintBlock = {
	AfterShot = 0.35,
	WhileAiming = true,
}

--------------------------------------------------------------------------------
-- DAMAGE MODEL
--------------------------------------------------------------------------------
-- Damage = weapon Damage x hit-zone multiplier x range falloff.
-- Zones: Head (Head), Body (torso / root), Limb (arms, legs, hands, feet). Hats and other
-- accessories count as the body part they're attached to. A weapon can override these
-- with its own ZoneMultipliers table.
Config.ZoneMultipliers = {
	Head = 2,
	Body = 1,
	Limb = 0.75,
}

-- Floating damage numbers: hits on the same target add into one number (so you see the
-- total), then it fades out LingerTime after your last hit.
Config.DamageNumbers = {
	LingerTime = 0.5, -- From the last hit until the number is gone.
	FadeTime = 0.3, -- The last part of LingerTime is a fade.
	PopScale = 1.4, -- Each new hit pops the number to this size...
	PopTime = 0.12, -- ...and it settles back over this long.
	Size = Vector2.new(140, 46), -- Pixels.
	HeightOffset = 2.6, -- Studs above the target's head.
	BodyColor = Color3.fromRGB(255, 255, 255),
	HeadColor = Color3.fromRGB(255, 210, 60),
	LimbColor = Color3.fromRGB(190, 190, 190),
	WeakColor = Color3.fromRGB(255, 210, 60), -- Mech vent weak point.
	ShieldColor = Color3.fromRGB(110, 220, 255), -- Mech cockpit shield absorbed it.
	PilotColor = Color3.fromRGB(255, 120, 60), -- Went through the cockpit into the pilot.
	BurnColor = Color3.fromRGB(255, 150, 40), -- Fire / burn ticks.
	DeflectColor = Color3.fromRGB(200, 200, 255), -- A parry sent it back at the shooter.
	KillColor = Color3.fromRGB(255, 70, 70),
}

--------------------------------------------------------------------------------
-- WEAPONS
--------------------------------------------------------------------------------
Config.Weapons = {
	Knife = {
		Kind = "Melee",
		DisplayName = "KNIFE",
		DrawTime = 0.4,

		-- CS-style light slash: left click alternates right-to-left / left-to-right.
		Damage = 35,
		SwingInterval = 0.42, -- Time between slashes (holding the button keeps slashing).
		SwingDuration = 0.45, -- Length of the slash animation.
		HitTime = 0.16, -- When in the swing the blade connects.
		Range = 5.5, -- Studs from the camera.
		-- Rays fanned across the swing (yaw degrees, checked centre-first) so a slash
		-- catches a target that isn't exactly on the crosshair.
		FanAngles = { 0, -10, 10, -20, 20, -28, 28 },
		FanPitch = { 0, -8 },
	},

	Pistol = {
		Kind = "Gun",
		DisplayName = "PISTOL",
		FireMode = "Semi", -- One shot per click.
		DrawTime = 0.5, -- Can't fire until the draw animation finishes.

		MagazineSize = 12,
		ReloadTime = 1.05, -- Infinite reserve: a reload always fills the magazine.
		FireInterval = 0.14, -- Semi-auto: one shot per click, at most ~7 per second.
		FireBuffer = 0.1, -- Clicking this early still fires the moment the gun is ready.

		Damage = 24,
		-- Short range: full damage to 20 studs, down to 50% at 70+.
		Falloff = { Start = 20, End = 70, Min = 0.5 },

		BulletSpeed = 700, -- Real travel time: ~0.4s to cross the 300-stud arena.
		Range = 900,

		-- Accuracy cone (degrees). Movement-shooter friendly: accurate on the move,
		-- a little looser in the air, and spamming blooms it.
		Spread = {
			Base = 0.35,
			Moving = 0.9, -- Added at sprint speed (scales with speed).
			Air = 1.1, -- Added while airborne.
			PerShot = 0.6, -- Bloom added per shot...
			Recovery = 7, -- ...recovering at this many degrees per second.
			Max = 4,
		},

		Recoil = {
			ViewPitch = 1.1, -- Camera kick (degrees, springs back - no permanent aim drift).
			KickPosition = Vector3.new(0, 0.012, 0.09), -- Viewmodel kick (studs at scale 1).
			KickRotation = Vector3.new(5, 0, 0),
			KickRandomYaw = 1.2,
			KickRandomRoll = 2,
			ViewYaw = 0, -- Random horizontal camera kick (+/- degrees).
			BlowbackGroup = "Slide", -- Viewmodel group that blows back (and locks back on empty).
			BlowbackTravel = 0.2,
			BlowbackReturnTime = 0.07,
		},

		Bullet = {
			Color = Color3.fromRGB(255, 150, 60), -- Retro amber bolt.
			Width = 0.14,
			Length = 3.2,
			ConvergeTime = 0.06, -- Visual starts at the muzzle and merges onto the true (camera) path.
		},
	},

	Rifle = {
		Kind = "Gun",
		DisplayName = "AR",
		FireMode = "Auto", -- Hold to fire.
		DrawTime = 0.65,

		MagazineSize = 30,
		ReloadTime = 1.65, -- Two-handed reload: left hand swaps the magazine.
		FireInterval = 0.1, -- 600 rounds per minute.
		FireBuffer = 0.1,

		Damage = 20,
		-- Medium range: full damage to 60 studs, down to 65% at 160+.
		Falloff = { Start = 60, End = 160, Min = 0.65 },

		BulletSpeed = 950,
		Range = 1000,

		-- Right mouse: aim through the holo sight.
		Aim = {
			Fov = 50, -- Zoomed field of view (base is 70).
			Time = 0.16, -- Seconds to fully aim in / out.
			SpreadMultiplier = 0.3, -- Spread while fully aimed (x total spread).
			RecoilMultiplier = 0.6, -- View kick while fully aimed.
			Sensitivity = 1, -- Extra mouse sensitivity multiplier while aimed (on top of the zoom scaling).
		},

		-- First shot is accurate; holding the trigger blooms. Worse on the move than the pistol.
		Spread = {
			Base = 0.4,
			Moving = 1.5,
			Air = 2.2,
			PerShot = 0.32,
			Recovery = 5,
			Max = 5,
		},

		-- The view kick springs accumulate while you hold the trigger, so the aim climbs
		-- (and wobbles sideways) during a spray, then settles when you let go.
		Recoil = {
			ViewPitch = 0.6,
			ViewYaw = 0.3,
			KickPosition = Vector3.new(0, 0.008, 0.06),
			KickRotation = Vector3.new(2.2, 0, 0),
			KickRandomYaw = 0.8,
			KickRandomRoll = 1.2,
			BlowbackGroup = "Bolt",
			BlowbackTravel = 0.16,
			BlowbackReturnTime = 0.05,
		},

		Bullet = {
			Color = Color3.fromRGB(90, 220, 255), -- Cyan pulse bolts.
			Width = 0.12,
			Length = 4,
			ConvergeTime = 0.06,
		},
	},

	Sniper = {
		Kind = "Gun",
		DisplayName = "SNIPER",
		FireMode = "Semi",
		DrawTime = 0.8,

		-- One shot, then it cycles: drops out of the scope, ejects the cell, loads a new one.
		MagazineSize = 1,
		ReloadTime = 1.15, -- The bolt cycle.
		AutoReload = true, -- Starts reloading on its own after each shot...
		AutoReloadDelay = 0.12, -- ...after this long (so you see the shot land).
		FireInterval = 0.2,
		FireBuffer = 0.1,

		-- 110 body = one shot from 100 HP. Limbs 0.7x = 77 = two shots. Head 2.5x = 275.
		Damage = 110,
		ZoneMultipliers = { Head = 2.5, Body = 1, Limb = 0.7 },
		Falloff = nil, -- No falloff: full damage at any range.

		BulletSpeed = 2500,
		Range = 3000,

		-- Hopeless from the hip, laser when scoped and steady.
		Spread = {
			Base = 3.5,
			Moving = 2.5,
			Air = 4,
			PerShot = 0,
			Recovery = 10,
			Max = 9,
		},

		Aim = {
			Fov = 20, -- ~3.5x zoom.
			Time = 0.22,
			SpreadMultiplier = 0.01, -- Scoped + still = ~0.04 deg.
			RecoilMultiplier = 0.8,
			Sensitivity = 0.75, -- Scoped turning is 75% of zoom-matched: slower for fine aim.
			Overlay = true, -- Full-screen scope overlay; the viewmodel hides when fully scoped.
		},

		Recoil = {
			ViewPitch = 7,
			ViewYaw = 1.5,
			FovPunch = 6, -- FOV kick on each shot.
			KickPosition = Vector3.new(0, 0.04, 0.35),
			KickRotation = Vector3.new(14, 0, 0),
			KickRandomYaw = 2,
			KickRandomRoll = 4,
			BlowbackGroup = "Bolt",
			BlowbackTravel = 0.25,
			BlowbackReturnTime = 0.08,
		},

		Bullet = {
			Color = Color3.fromRGB(235, 170, 255), -- White-hot violet.
			Width = 0.24,
			Length = 9,
			ConvergeTime = 0.04,
			ImpactSize = 1.4,
			Trail = { Width = 0.1, Lifetime = 0.45 }, -- Lingering beam along the shot.
		},
	},

	-- Mech arm gun. Mounted = only usable from a mech's pilot seat (not in the Loadout).
	MechMinigun = {
		Kind = "Gun",
		Mounted = "Mech",
		DisplayName = "LASER MINIGUN",
		FireMode = "Auto",
		DrawTime = 0,
		MagazineSize = math.huge, -- No ammo, no reloads.
		ReloadTime = 1,
		FireInterval = 0.05, -- 20 bolts/s once spun up.
		FireBuffer = 0,
		SpinUpTime = 0.35, -- Hold to spin the barrels up before it fires...
		SpinDownTime = 0.6, -- ...and they wind down after you let go.

		-- Heat: every bolt adds heat; at 100% the gun overheats and locks until it has
		-- fully cooled. Let go early and it cools quickly after a short delay.
		Heat = {
			PerShot = 1 / 60, -- 60 bolts (3s of fire) from cold to overheated.
			CoolDelay = 0.35, -- Seconds after the last bolt before cooling starts...
			CoolRate = 0.55, -- ...then this much heat per second (about 1.8s from full).
			OverheatCoolRate = 0.4, -- Overheated: locked out while it vents (2.5s from full).
		},

		Damage = 9,
		Falloff = { Start = 120, End = 320, Min = 0.6 },
		ZoneMultipliers = { Head = 1.5, Body = 1, Limb = 0.8 },

		BulletSpeed = 1400,
		Range = 1200,

		Spread = {
			Base = 0.6,
			Moving = 0.8,
			Air = 1.0,
			PerShot = 0.04,
			Recovery = 3,
			Max = 3,
		},

		Bullet = {
			Color = Color3.fromRGB(255, 70, 60), -- Red laser bolts.
			Width = 0.2,
			Length = 7,
			ConvergeTime = 0,
			ImpactSize = 0.7,
		},
	},

	-- Mech kit weapon: Scatter Cannon (right click, or left click with the Barrier).
	MechShotgun = {
		Kind = "Gun",
		Mounted = "Mech",
		DisplayName = "SCATTER CANNON",
		FireMode = "Semi",
		DrawTime = 0,
		MagazineSize = math.huge,
		ReloadTime = 1,
		FireInterval = 0.8, -- One blast per 0.8s.
		FireBuffer = 0.15,
		Pellets = 10, -- Each blast is this many bolts (the server accepts a volley this size).
		PelletSpread = 6, -- Degrees: the cone the pellets fill.

		Damage = 16, -- Per pellet: 160 for a point-blank blast.
		Falloff = { Start = 20, End = 70, Min = 0.25 },
		ZoneMultipliers = { Head = 1.5, Body = 1, Limb = 0.8 },

		BulletSpeed = 900,
		Range = 300,
		Recoil = 3, -- Camera kick (degrees).

		Spread = { Base = 0, Moving = 0, Air = 0, PerShot = 0, Recovery = 1, Max = 0 },

		Bullet = {
			Color = Color3.fromRGB(255, 190, 80),
			Width = 0.25,
			Length = 4,
			ConvergeTime = 0,
			ImpactSize = 0.6,
		},
	},

	-- Mech kit weapon: Lance Beam (continuous; damage ramps on the same target; overheats).
	MechBeam = {
		Kind = "Beam",
		Mounted = "Mech",
		DisplayName = "LANCE BEAM",
		TickInterval = 0.1, -- Damage ticks while the beam is on.
		Damage = 10, -- Per tick at first (100/s)...
		RampTime = 1.5, -- ...ramping over this long on the same target...
		RampMultiplier = 3, -- ...up to 3x (300/s). Switching target resets it.
		Range = 170,
		ZoneMultipliers = { Head = 1.25, Body = 1, Limb = 0.9 },
		Heat = {
			PerSecond = 0.3, -- ~3.3s of beam from cold to overheated.
			CoolDelay = 0.4,
			CoolRate = 0.5,
			OverheatCoolRate = 0.35,
		},
		Color = Color3.fromRGB(150, 110, 255),
		Width = 0.7,
	},
}

--------------------------------------------------------------------------------
-- EFFECTS / SOUNDS
--------------------------------------------------------------------------------
Config.Effects = {
	MuzzleFlashTime = 0.05,
	ImpactLifetime = 0.3,
	ImpactSize = 0.5,
	FirePitchVariation = 0.04, -- Each shot's pitch varies by up to +/-4% so sprays don't sound mechanical.
}

-- Fill with "rbxassetid://..." when you have them. Empty = silent.
-- Fire sounds are generated by tools/generate_sfx.py into assets/sfx/ (upload them, paste the ids).
Config.Sounds = {
	Pistol = {
		Fire = "rbxassetid://95393693892622", -- assets/sfx/pistol_blaster.wav
		DryFire = "",
		Draw = "",
		MagOut = "",
		MagIn = "",
		SlideRack = "",
	},
	Rifle = {
		Fire = "rbxassetid://83435152284938", -- assets/sfx/rifle_pulse.wav
		DryFire = "",
		Draw = "",
		MagOut = "",
		MagIn = "",
		SlideRack = "", -- bolt rack
	},
	Sniper = {
		Fire = "rbxassetid://72338602541364", -- assets/sfx/sniper_laser.wav
		DryFire = "",
		Draw = "",
		MagOut = "", -- spent cell ejects
		MagIn = "", -- new cell seated
		SlideRack = "", -- bolt slams home
	},
	MechMinigun = {
		Fire = "",
		Overheat = "",
	},
	MechShotgun = {
		Fire = "",
	},
	MechBeam = {
		Fire = "", -- Played when the beam starts.
		Overheat = "",
	},
	Knife = {
		Draw = "",
		Swing = "",
		HitFlesh = "",
		HitWall = "",
	},
	HitMarker = "",
	Kill = "",
}

--------------------------------------------------------------------------------
-- HUD
--------------------------------------------------------------------------------
Config.Hud = {
	CrosshairColor = Color3.fromRGB(255, 255, 255),
	CrosshairLength = 7,
	CrosshairThickness = 2,
	CrosshairMinGap = 4, -- Pixels; the rest of the gap comes from the real spread.
	HitMarkerColor = Color3.fromRGB(255, 255, 255),
	HeadshotColor = Color3.fromRGB(255, 210, 60),
	KillColor = Color3.fromRGB(255, 70, 70),
	HitMarkerTime = 0.18,
	AccentColor = Color3.fromRGB(255, 150, 60),
}

--------------------------------------------------------------------------------
-- SERVER VALIDATION (generous on purpose: lag must never eat legit shots)
--------------------------------------------------------------------------------
Config.Server = {
	FireRateTolerance = 0.7, -- Accept shots this fraction of FireInterval apart (packets bunch up).
	ReloadTolerance = 0.75, -- A reload counts as finished after this fraction of ReloadTime.
	DrawTolerance = 0.6,
	MaxOriginOffset = 12, -- Shot origin must be this close to the shooter's head (studs).
	MaxMountedOriginOffset = 24, -- Mech guns: origin must be this close to the mech's root.
	HitRayTolerance = 2, -- Reported hit must lie within this distance of the shot's ray.
	HitTargetTolerance = 14, -- ...and within this distance of the target part's server position.
	TravelTolerance = 0.6, -- Extra seconds of bullet travel allowed (latency).
	ShotMemory = 4, -- Seconds a shot stays eligible for a hit report.
	MeleeRateTolerance = 0.7, -- Accept slashes this fraction of SwingInterval apart.
	MeleeRangeTolerance = 3, -- Extra studs of knife reach allowed (latency / movement).
	HeatTolerance = 0.15, -- Mounted guns: the server locks the gun at 100% + this much heat...
	HeatCoolTolerance = 1.25, -- ...cools it this much faster than the client (and halves CoolDelay)...
	HeatRecoverAt = 0.1, -- ...and unlocks it below this heat.
	VolleyWindow = 0.1, -- Multi-pellet guns: pellets of one blast must arrive within this.
	BeamRateTolerance = 0.7, -- Beam ticks this fraction of TickInterval apart are accepted.
	BeamOriginOffset = 24, -- Beam origin must be this close to the mech's root.
}

return Config
