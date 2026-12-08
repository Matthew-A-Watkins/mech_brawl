--[[
	LanceBeamFX
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > LanceBeamFX

	Draws a Lance Beam that grows the longer it stays locked on one target, like an
	inferno beam. `ramp` (0..1) is the lock time over WeaponConfig MechBeam.RampTime
	(the same ramp that multiplies its damage):

	  0.00  a thin, wavering violet thread
	  0.33  thickens; a second strand starts twisting around it; hot pink
	  0.66  thick and orange with a white-hot core; three strands; the target glows
	        and starts burning
	  1.00  full blast: the target is engulfed in fire, lightning crackles along the
	        beam, it shudders

	Weapon stars make every stage wider and hotter. Used for your own beam (MechBeam,
	ramp tracked locally) and other players' (MechAnimator, ramp from the mech's
	BeamRamp attribute, which WeaponServer keeps up to date).

	  local fx = LanceBeamFX.new()
	  fx:Draw(from, to, ramp, stars, dt)   -- every frame while on
	  fx:Hide()                            -- when off
	  fx:Destroy()
]]

local Workspace = game:GetService("Workspace")

local MechFX = require(script.Parent:WaitForChild("MechFX"))

local LanceBeamFX = {}
LanceBeamFX.__index = LanceBeamFX

local BASE_WIDTH = 0.7
local STRANDS = 3
local SEGMENTS = 24 -- per strand
local STAGES = {
	{ at = 0, color = Color3.fromRGB(150, 110, 255) }, -- violet
	{ at = 0.45, color = Color3.fromRGB(255, 80, 170) }, -- hot pink
	{ at = 1, color = Color3.fromRGB(255, 140, 40) }, -- inferno orange
}
local WHITE = Color3.new(1, 1, 1)

local function rampColor(ramp: number): Color3
	for i = 1, #STAGES - 1 do
		local a, b = STAGES[i], STAGES[i + 1]
		if ramp <= b.at then
			return a.color:Lerp(b.color, (ramp - a.at) / (b.at - a.at))
		end
	end
	return STAGES[#STAGES].color
end

local function newPart(name: string, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	if shape then
		p.Shape = shape
	end
	return p
end

function LanceBeamFX.new()
	local self = setmetatable({}, LanceBeamFX)
	self.folder = Instance.new("Folder")
	self.folder.Name = "LanceBeamFX"
	self.outer = newPart("Outer", Enum.PartType.Cylinder)
	self.outer.Transparency = 0.25
	self.outer.Parent = self.folder
	self.core = newPart("Core", Enum.PartType.Cylinder)
	self.core.Color = WHITE
	self.core.Parent = self.folder
	self.strands = {}
	for s = 1, STRANDS do
		local strand = {}
		for i = 1, SEGMENTS do
			local seg = newPart("Strand" .. s .. "_" .. i)
			seg.Transparency = 0.2
			seg.Parent = self.folder
			strand[i] = seg
		end
		self.strands[s] = strand
	end
	-- The target end: a glowing knot that swells, with fire once it's hot.
	self.knot = newPart("Knot", Enum.PartType.Ball)
	self.knot.Transparency = 0.15
	self.knot.Parent = self.folder
	self.fire = Instance.new("ParticleEmitter")
	self.fire.Color = ColorSequence.new(Color3.fromRGB(255, 230, 150), Color3.fromRGB(255, 80, 20))
	self.fire.LightEmission = 1
	self.fire.Lifetime = NumberRange.new(0.25, 0.5)
	self.fire.Speed = NumberRange.new(6, 14)
	self.fire.SpreadAngle = Vector2.new(70, 70)
	self.fire.Acceleration = Vector3.new(0, 18, 0)
	self.fire.EmissionDirection = Enum.NormalId.Top
	self.fire.Enabled = false
	self.fire.Parent = self.knot
	self.light = Instance.new("PointLight")
	self.light.Range = 16
	self.light.Parent = self.knot
	self.time = 0
	self.nextSpark = 0
	self.nextBolt = 0
	self.visible = false
	return self
end

function LanceBeamFX:Draw(from: Vector3, to: Vector3, ramp: number, stars: number, dt: number)
	local length = (to - from).Magnitude
	if length < 0.1 then
		self:Hide()
		return
	end
	ramp = math.clamp(ramp, 0, 1)
	self.time += dt
	local t = self.time
	local power = MechFX.Power(stars)
	local color = MechFX.Tint(rampColor(ramp), stars)
	local axis = CFrame.lookAt(from, to)
	local mid = from:Lerp(to, 0.5)
	local cylinder = CFrame.lookAt(mid, to) * CFrame.Angles(0, math.pi / 2, 0)

	-- Width: thin and wavering at first, fat and steady at full lock.
	local waver = 1 + math.sin(t * (30 + 30 * ramp)) * (0.25 - 0.15 * ramp)
	local width = BASE_WIDTH * power * (0.55 + 2.1 * ramp ^ 1.2) * waver
	self.outer.Color = color
	self.outer.Size = Vector3.new(length, width, width)
	self.outer.CFrame = cylinder
	local coreWidth = width * (0.15 + 0.3 * ramp)
	self.core.Size = Vector3.new(length, coreWidth, coreWidth)
	self.core.CFrame = cylinder
	self.core.Transparency = 0.35 - 0.35 * ramp

	-- Twisting strands: one more for each third of the ramp (the first after 1/3).
	local active = math.clamp(math.floor(ramp * 3 + 0.0001), 0, STRANDS)
	local radius = width * 0.75
	local spin = t * (6 + 10 * ramp)
	local turns = length / 14 -- one twist every ~14 studs
	for s = 1, STRANDS do
		local strand = self.strands[s]
		local on = s <= active
		for i = 1, SEGMENTS do
			local seg = strand[i]
			if on then
				local a = (i - 1) / SEGMENTS
				local b = i / SEGMENTS
				local function point(f: number): Vector3
					local angle = f * turns * math.pi * 2 + spin + s * (math.pi * 2 / STRANDS)
					return axis * Vector3.new(math.cos(angle) * radius, math.sin(angle) * radius, -f * length)
				end
				local p0, p1 = point(a), point(b)
				local segLength = (p1 - p0).Magnitude
				seg.Size = Vector3.new(0.18 * power, 0.18 * power, segLength + 0.05)
				seg.CFrame = CFrame.lookAt(p0:Lerp(p1, 0.5), p1)
				seg.Color = color:Lerp(WHITE, 0.35)
				seg.Transparency = 0.2
			elseif seg.Transparency < 1 then
				seg.Transparency = 1
			end
		end
	end

	-- Target end: swelling knot, burning when hot.
	local knotSize = (1 + 4 * ramp) * power * (1 + math.sin(t * 25) * 0.1)
	self.knot.Size = Vector3.one * knotSize
	self.knot.CFrame = CFrame.new(to)
	self.knot.Color = color:Lerp(WHITE, 0.3 * ramp)
	self.light.Color = color
	self.light.Brightness = 1 + 5 * ramp
	self.fire.Enabled = ramp > 0.55
	self.fire.Rate = 30 + 120 * ramp * power
	self.fire.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2 * power), NumberSequenceKeypoint.new(1, 0) })

	-- Sparks at the target (faster as it heats); lightning along the beam at full lock.
	if t >= self.nextSpark then
		self.nextSpark = t + 0.18 - 0.12 * ramp
		MechFX.Impact(to, (from - to).Unit, color, stars, 0.6 + 0.8 * ramp)
	end
	if ramp > 0.9 and t >= self.nextBolt then
		self.nextBolt = t + 0.12
		local at = from:Lerp(to, math.random())
		MechFX.Lightning(at, at + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 8, color, 0.25 * power, 0.12)
	end

	if not self.visible then
		self.visible = true
		self.folder.Parent = Workspace.CurrentCamera
	end
end

function LanceBeamFX:Hide()
	if self.visible then
		self.visible = false
		self.folder.Parent = nil
		self.fire.Enabled = false
	end
end

function LanceBeamFX:Destroy()
	self.folder:Destroy()
end

return LanceBeamFX
