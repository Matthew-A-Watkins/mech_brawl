--[[
	StatusService
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > StatusService

	Status effects from the mech kit. Stored as attributes (server-synchronised time,
	Workspace:GetServerTimeNow()) so every client can read them:

	  StunUntil   (mech)       EMP: the pilot's client locks dash / jets / stomp /
	                           weapons / abilities and halves speed; the server rejects
	                           shots, melee and abilities; barrier and parry drop.
	  SlowUntil, SlowMultiplier (character)   EMP on a pilot on foot.
	  BurnUntil   (mech or character)         fire: damage over time, credited to whoever lit it.

	The server also puts simple particle effects on burning / stunned targets.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local KitConfig = require(ReplicatedStorage:WaitForChild("Mechs"):WaitForChild("Kit"):WaitForChild("KitConfig"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MechCombat = require(script.Parent:WaitForChild("MechCombat"))

local StatusService = {}

-- [target] = { source, mechDps, pilotDps }
local burning: { [Instance]: any } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function effectRoot(target: Instance): BasePart?
	if target:GetAttribute("IsMech") then
		local hull = target:FindFirstChild("Hull")
		if hull and hull:IsA("BasePart") then
			return hull
		end
	end
	local root = (target :: any).PrimaryPart or target:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- Attach a particle emitter named `name` until `untilTime` (server time).
local function showEffect(target: Instance, name: string, untilTime: number, build: () -> Instance)
	local root = effectRoot(target)
	if not root then
		return
	end
	local existing = root:FindFirstChild(name)
	if not existing then
		existing = build()
		existing.Name = name
		existing.Parent = root
	end
	task.delay(math.max(0, untilTime - now()) + 0.05, function()
		if existing.Parent and (target:GetAttribute(name .. "Until") or 0) <= now() then
			existing:Destroy()
		end
	end)
end

-- Between matches: forget everything that's burning.
function StatusService.Reset()
	table.clear(burning)
end

function StatusService.Stun(mech: Model, seconds: number)
	local untilTime = math.max(mech:GetAttribute("StunUntil") or 0, now() + seconds)
	mech:SetAttribute("StunUntil", untilTime)
	mech:SetAttribute("BarrierUp", false)
	mech:SetAttribute("ParryUntil", 0)
	mech:SetAttribute("LaserCharging", false)
	mech:SetAttribute("BeamOn", false)
	showEffect(mech, "Stun", untilTime, function()
		local sparks = Instance.new("ParticleEmitter")
		sparks.Color = ColorSequence.new(KitConfig.Emp.Color)
		sparks.LightEmission = 1
		sparks.Rate = 40
		sparks.Lifetime = NumberRange.new(0.15, 0.3)
		sparks.Speed = NumberRange.new(8, 16)
		sparks.SpreadAngle = Vector2.new(180, 180)
		sparks.Size = NumberSequence.new(0.5, 0)
		return sparks
	end)
end

function StatusService.Slow(character: Model, seconds: number, multiplier: number)
	character:SetAttribute("SlowUntil", math.max(character:GetAttribute("SlowUntil") or 0, now() + seconds))
	character:SetAttribute("SlowMultiplier", multiplier)
end

function StatusService.Burn(target: Instance, source: Player?, seconds: number, mechDps: number, pilotDps: number)
	local untilTime = math.max(target:GetAttribute("BurnUntil") or 0, now() + seconds)
	target:SetAttribute("BurnUntil", untilTime)
	burning[target] = { source = source, mechDps = mechDps, pilotDps = pilotDps }
	showEffect(target, "Burn", untilTime, function()
		local fire = Instance.new("ParticleEmitter")
		fire.Color = ColorSequence.new(Color3.fromRGB(255, 190, 70), Color3.fromRGB(255, 70, 20))
		fire.LightEmission = 0.8
		fire.Rate = 30
		fire.Lifetime = NumberRange.new(0.3, 0.6)
		fire.Speed = NumberRange.new(4, 8)
		fire.Acceleration = Vector3.new(0, 12, 0)
		fire.SpreadAngle = Vector2.new(40, 40)
		fire.Size = NumberSequence.new(1.6, 0)
		fire.Transparency = NumberSequence.new(0.2, 1)
		return fire
	end)
end

-- Burn ticks.
task.spawn(function()
	local interval = KitConfig.Status.BurnTickInterval
	while true do
		task.wait(interval)
		local t = now()
		for target, info in burning do
			if not target.Parent or (target:GetAttribute("BurnUntil") or 0) <= t then
				burning[target] = nil
				continue
			end
			local source = info.source
			if source and source.Parent ~= Players then
				source = nil
			end
			if target:GetAttribute("IsMech") then
				local result = DamageService.DamageMech(source, target :: Model, "Body", info.mechDps * interval, nil)
				if result then
					result.zone = "Burn"
					MechCombat.Confirm(source, result)
				end
			else
				local humanoid = target:FindFirstChildOfClass("Humanoid")
				local seat = humanoid and humanoid.SeatPart
				if humanoid and humanoid.Health > 0 and not (seat and seat:GetAttribute("MechSeat")) then
					local damage = math.floor(info.pilotDps * interval + 0.5)
					humanoid:TakeDamage(damage)
					MechCombat.Confirm(source, { damage = damage, zone = "Burn", killed = humanoid.Health <= 0, humanoid = humanoid })
				end
			end
		end
	end
end)

return StatusService
