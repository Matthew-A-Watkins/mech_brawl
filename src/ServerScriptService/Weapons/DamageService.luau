--[[
	DamageService
	Type:     ModuleScript
	Location: ServerScriptService > Weapons > DamageService

	The one place damage is applied (bullets, knife, mech minigun, stomp). It decides
	what a hit MEANS:

	  Characters / dummies : zone (head / body / limb) x the weapon's zone multipliers
	  Pilots in a mech     : can't be hit directly - only through the cockpit
	  Mechs                : Body = 1x mech health, Vent (back) = VentMultiplier,
	                         Cockpit (front only) = shield first; once the shield is
	                         broken, the pilot takes PilotDamageMultiplier of it.

	Mech kit additions:
	  Barrier (MechZone "Barrier") : the raised frontal shield soaks hits (BarrierHealth)
	  Drones (DroneHealth attribute): repair drones can be shot down
	  Domes (DomeHealth attribute)  : forcefield domes soak hits from outside
	  Parry (ParryUntil attribute)  : with opts.parryable (bullets), hits from the front
	                                  are deflected back at the attacker (OnDeflect hook)

	ApplyHit returns { damage, zone, killed, humanoid } for hit markers and damage
	numbers, or nil if nothing was damaged. Zones reported to the client: Head, Body,
	Limb, Weak (vent), Shield, Pilot (+ Burn, Deflect from the kit).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local WeaponDamage = require(ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("WeaponDamage"))
local MechConfig = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("MechConfig"))

local KitConfig = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("KitConfig"))

local DamageService = {}

-- Optional hook (KitServer): a building wall piece was destroyed. (part) -> () - for effects.
DamageService.OnWallBroken = nil :: ((BasePart) -> ())?

--[[
	Destructible building walls (match map): wall pieces carry WallHealth. Returns true
	if the piece broke (it's removed). No hit markers / damage numbers for walls.
]]
function DamageService.DamageWall(part: BasePart, damage: number): boolean
	local health = part:GetAttribute("WallHealth")
	if typeof(health) ~= "number" or damage <= 0 or not part.Parent then
		return false
	end
	-- Grouped pieces (a flight of stairs: steps + ramp) share one health pool.
	local group = part:GetAttribute("WallGroup")
	local pieces = { part }
	if typeof(group) == "string" and part.Parent then
		pieces = {}
		for _, sibling in part.Parent:GetChildren() do
			if sibling:IsA("BasePart") and sibling:GetAttribute("WallGroup") == group then
				table.insert(pieces, sibling)
			end
		end
	end
	local remaining = health - damage
	if remaining > 0 then
		for _, piece in pieces do
			piece:SetAttribute("WallHealth", remaining)
		end
		return false
	end
	for _, piece in pieces do
		piece:SetAttribute("WallHealth", 0)
		if DamageService.OnWallBroken and piece.CanQuery then
			DamageService.OnWallBroken(piece)
		end
		piece:Destroy()
	end
	return true
end

-- Every wall piece touching a box / sphere takes `damage` (explosions, mech melee).
function DamageService.DamageWallsInBox(cframe: CFrame, size: Vector3, damage: number)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local map = Workspace:FindFirstChild("MatchMap")
	if not map then
		return
	end
	params.FilterDescendantsInstances = { map }
	for _, part in Workspace:GetPartBoundsInBox(cframe, size, params) do
		if part:GetAttribute("WallHealth") then
			DamageService.DamageWall(part, damage)
		end
	end
end

function DamageService.DamageWallsInRadius(position: Vector3, radius: number, damage: number)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	local map = Workspace:FindFirstChild("MatchMap")
	if not map then
		return
	end
	params.FilterDescendantsInstances = { map }
	for _, part in Workspace:GetPartBoundsInRadius(position, radius, params) do
		if part:GetAttribute("WallHealth") then
			DamageService.DamageWall(part, damage)
		end
	end
end

-- Optional hook set by the match Economy: scrap crystals. (part, attacker, damage) -> result?
DamageService.OnCrystalHit = nil :: ((BasePart, Player?, number) -> any)?

-- Optional hook set by KitServer: (defenderMech, attacker, reflectedDamage, direction)
DamageService.OnDeflect = nil :: ((Model, Player?, number, Vector3) -> ())?

-- [mech] = the AI pilot's Humanoid (AI opponents aren't Players, so PilotOf can't find them).
DamageService.BotPilots = setmetatable({}, { __mode = "k" }) :: { [Model]: Humanoid }

-- [mech] = os.clock() of the last cockpit hit (shield regen waits on this).
DamageService.LastCockpitHit = setmetatable({}, { __mode = "k" })

local function round(x: number): number
	return math.floor(x + 0.5)
end

function DamageService.FindMech(instance: Instance): Model?
	local node = instance
	while node and node ~= Workspace do
		if node:IsA("Model") and node:GetAttribute("IsMech") then
			return node
		end
		node = node.Parent
	end
	return nil
end

--[[
	Base forcefields (match prep): spheres in Workspace.MatchMap.SpawnShields. A shot or
	attack from OUTSIDE one to a point INSIDE it is blocked (shooting out is fine).
]]
function DamageService.ShieldBlocks(from: Vector3, to: Vector3): boolean
	local map = Workspace:FindFirstChild("MatchMap")
	local shields = map and map:FindFirstChild("SpawnShields")
	if not shields then
		return false
	end
	for _, shield in shields:GetChildren() do
		if shield:IsA("BasePart") and shield:GetAttribute("BaseShield") then
			local radius = shield:GetAttribute("Radius") or shield.Size.X / 2
			local center = shield.Position
			if (to - center).Magnitude < radius and (from - center).Magnitude >= radius then
				return true
			end
		end
	end
	return false
end

function DamageService.FindHumanoid(instance: Instance): Humanoid?
	local node = instance.Parent
	while node and node ~= Workspace do
		if node:IsA("Model") then
			local humanoid = node:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return humanoid
			end
		end
		node = node.Parent
	end
	return nil
end

-- The mech a player is currently sitting in, if any.
function DamageService.PilotedMech(player: Player): Model?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat and seat:GetAttribute("MechSeat") then
		return DamageService.FindMech(seat)
	end
	return nil
end

--[[
	Lag allowance for anything a client reports (shot origins, hit points). The
	server's copy of a moving body trails what the client sees by about its ping plus
	Roblox's interpolation buffer, so a fixed distance check drops legit shots from
	anyone moving fast on a real connection. Capped so a stalled client gains nothing.
]]
function DamageService.LagWindow(player: Player): number
	local ok, ping = pcall(player.GetNetworkPing, player)
	local seconds = if ok and typeof(ping) == "number" then ping else 0.1
	return math.clamp(seconds, 0, 0.6) + 0.2
end

-- How far a reported point may sit from the server's copy of `part`: a base distance
-- plus how far that part travels within the player's lag window.
function DamageService.Slack(player: Player, part: BasePart, base: number): number
	return base + part.AssemblyLinearVelocity.Magnitude * DamageService.LagWindow(player) * 1.25
end

-- Mech origin checks (guns, beam, laser, punches): tolerances are tuned for a 1x mech.
function DamageService.MechSlack(player: Player, mech: Model, root: BasePart, base: number): number
	return DamageService.Slack(player, root, base * (mech:GetAttribute("Scale") or 1))
end

function DamageService.PilotOf(mech: Model): Player?
	local pilotId = mech:GetAttribute("PilotId")
	if not pilotId or pilotId == 0 then
		return nil
	end
	return Players:GetPlayerByUserId(pilotId)
end

local function isOwnMech(attacker: Player?, mech: Model): boolean
	if not attacker then
		return false
	end
	return mech:GetAttribute("PilotId") == attacker.UserId or mech:GetAttribute("Owner") == attacker.UserId
end

--[[
	Damage a mech. `zone` is the part's MechZone ("Cockpit", "Vent" or "Body");
	`direction` (the shot's travel direction) is used to make sure cockpit hits come
	from the front.
]]
function DamageService.DamageMech(attacker: Player?, mech: Model, zone: string, damage: number, direction: Vector3?, parryable: boolean?)
	if mech:GetAttribute("Destroyed") or isOwnMech(attacker, mech) or damage <= 0 then
		return nil
	end
	local M = MechConfig.Mech
	local root = mech.PrimaryPart
	local mechHumanoid = mech:FindFirstChildOfClass("Humanoid")

	-- Sword parry: bullets from the front bounce back at whoever fired them.
	if parryable and direction and root and (mech:GetAttribute("ParryUntil") or 0) > Workspace:GetServerTimeNow() then
		if direction.Unit:Dot(root.CFrame.LookVector) < -KitConfig.Sword.Parry.FrontDot then
			local reflected = damage * KitConfig.Sword.Parry.ReflectMultiplier
			if DamageService.OnDeflect then
				DamageService.OnDeflect(mech, attacker, reflected, direction)
			end
			return nil
		end
	end

	-- Raised barrier shield.
	if zone == "Barrier" then
		local barrier = mech:GetAttribute("BarrierHealth") or 0
		if mech:GetAttribute("BarrierUp") and barrier > 0 then
			local absorbed = math.min(barrier, damage)
			mech:SetAttribute("BarrierHealth", barrier - absorbed)
			mech:SetAttribute("BarrierHitAt", os.clock())
			return { damage = round(absorbed), zone = "Shield", killed = false, humanoid = mechHumanoid }
		end
		zone = "Body" -- it went down before the shot landed
	end

	if zone == "Cockpit" and direction and root then
		-- Shots travelling the same way the mech faces came from behind: not the cockpit.
		if direction.Unit:Dot(root.CFrame.LookVector) > -M.CockpitFrontDot then
			zone = "Body"
		end
	end

	if zone == "Cockpit" then
		DamageService.LastCockpitHit[mech] = os.clock()
		local shield = mech:GetAttribute("Shield") or 0
		if shield > 0 then
			local absorbed = math.min(shield, damage)
			mech:SetAttribute("Shield", shield - absorbed)
			-- "ShieldBreak": this hit cracked the shield (the client shows a break symbol).
			local zone = if shield - absorbed <= 0 then "ShieldBreak" else "Shield"
			return { damage = round(absorbed), zone = zone, killed = false, humanoid = mechHumanoid }
		end
		local pilot = DamageService.PilotOf(mech)
		local pilotHumanoid = pilot and pilot.Character and pilot.Character:FindFirstChildOfClass("Humanoid")
		if not pilotHumanoid and mech:GetAttribute("PilotId") ~= 0 then
			pilotHumanoid = DamageService.BotPilots[mech]
		end
		if pilotHumanoid and pilotHumanoid.Health > 0 then
			local dealt = round(damage * M.PilotDamageMultiplier)
			pilotHumanoid:TakeDamage(dealt)
			return { damage = dealt, zone = "Pilot", killed = pilotHumanoid.Health <= 0, humanoid = mechHumanoid }
		end
		zone = "Body" -- empty mech: the cockpit is just armour
	end

	local multiplier = if zone == "Vent" then M.VentMultiplier else 1
	local dealt = round(damage * multiplier)
	local health = math.max(0, (mech:GetAttribute("Health") or 0) - dealt)
	mech:SetAttribute("Health", health)
	return {
		damage = dealt,
		zone = if zone == "Vent" then "Weak" else "Body",
		killed = health <= 0,
		humanoid = mechHumanoid,
	}
end

--[[
	Apply `baseDamage` (already including range falloff) to whatever `hitPart` belongs to.
	opts:
	  zoneMultipliers : head/body/limb multipliers for characters (ignored if flat)
	  flat            : no character zones (knife, explosions)
	  direction       : travel direction of the attack (cockpit front check)
	  mechMultiplier  : scale damage against mechs (e.g. stomp)
]]
function DamageService.ApplyHit(attacker: Player?, hitPart: BasePart, baseDamage: number, opts)
	opts = opts or {}

	-- Base forcefield: soaks everything.
	if hitPart:GetAttribute("BaseShield") then
		return nil
	end

	-- Destructible building wall.
	if hitPart:GetAttribute("WallHealth") then
		DamageService.DamageWall(hitPart, baseDamage * (opts.mechMultiplier or 1))
		return nil
	end

	-- Scrap crystal (match economy).
	if hitPart:GetAttribute("CrystalId") then
		return if DamageService.OnCrystalHit then DamageService.OnCrystalHit(hitPart, attacker, baseDamage) else nil
	end

	-- Forcefield dome (Bastion Dome special): soaks everything from outside.
	local domeHealth = hitPart:GetAttribute("DomeHealth")
	if domeHealth then
		if attacker and hitPart:GetAttribute("Owner") == attacker.UserId then
			return nil -- your own dome just blocks your shot
		end
		local damage = baseDamage * (opts.mechMultiplier or 1)
		local remaining = domeHealth - damage
		hitPart:SetAttribute("DomeHealth", math.max(0, remaining))
		if remaining <= 0 then
			hitPart:Destroy()
		end
		return { damage = round(math.min(damage, domeHealth)), zone = "Shield", killed = remaining <= 0, humanoid = nil }
	end

	local mech = DamageService.FindMech(hitPart)
	if mech then
		-- Repair drone: shoot it down.
		local droneHealth = hitPart:GetAttribute("DroneHealth")
		if droneHealth then
			if mech:GetAttribute("Destroyed") or isOwnMech(attacker, mech) then
				return nil
			end
			local damage = baseDamage * (opts.mechMultiplier or 1)
			local remaining = droneHealth - damage
			hitPart:SetAttribute("DroneHealth", math.max(0, remaining))
			if remaining <= 0 then
				hitPart:Destroy()
			end
			return {
				damage = round(math.min(damage, droneHealth)),
				zone = "Weak",
				killed = false,
				humanoid = mech:FindFirstChildOfClass("Humanoid"),
			}
		end
		local zone = hitPart:GetAttribute("MechZone") or "Body"
		return DamageService.DamageMech(
			attacker,
			mech,
			zone,
			baseDamage * (opts.mechMultiplier or 1),
			opts.direction,
			opts.parryable
		)
	end

	local humanoid = DamageService.FindHumanoid(hitPart)
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	if attacker and attacker.Character == humanoid.Parent then
		return nil
	end
	-- A pilot sealed in their mech is only reachable through the cockpit.
	local seat = humanoid.SeatPart
	if seat and seat:GetAttribute("MechSeat") then
		return nil
	end

	local damage, zone = baseDamage, "Body"
	if not opts.flat then
		zone = WeaponDamage.Zone(hitPart)
		local multipliers = opts.zoneMultipliers or {}
		damage = baseDamage * (multipliers[zone] or 1)
	end
	damage = round(damage)
	humanoid:TakeDamage(damage)
	return { damage = damage, zone = zone, killed = humanoid.Health <= 0, humanoid = humanoid }
end

return DamageService
