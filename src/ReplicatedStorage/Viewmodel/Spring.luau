--[[
	Spring
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > Spring

	Damped Vector3 spring pulled toward zero. Kick(amplitude) adds an impulse sized
	so the resulting peak displacement equals `amplitude` on each axis, whatever the
	stiffness/damping - so config values read as "how far it moves".
]]

local Spring = {}
Spring.__index = Spring

local SUBSTEP = 1 / 240

local function measurePeak(k: number, d: number): number
	local x, v, peak = 0, 1, 0
	for _ = 1, 240 do
		v += (-k * x - d * v) * SUBSTEP
		x += v * SUBSTEP
		peak = math.max(peak, math.abs(x))
	end
	return math.max(peak, 1e-4)
end

function Spring.new(stiffness: number, damping: number)
	return setmetatable({
		position = Vector3.zero,
		velocity = Vector3.zero,
		k = stiffness,
		d = damping,
		peakPerImpulse = measurePeak(stiffness, damping),
	}, Spring)
end

function Spring:Update(dt: number)
	local steps = math.max(1, math.ceil(dt / SUBSTEP))
	local h = dt / steps
	for _ = 1, steps do
		self.velocity += (-self.k * self.position - self.d * self.velocity) * h
		self.position += self.velocity * h
	end
end

-- Raw velocity impulse (continuous forces such as look sway).
function Spring:Impulse(v: Vector3)
	self.velocity += v
end

-- Impulse that peaks at `amplitude`.
function Spring:Kick(amplitude: Vector3)
	self.velocity += amplitude / self.peakPerImpulse
end

function Spring:Clamp(max: number)
	local p = self.position
	self.position = Vector3.new(math.clamp(p.X, -max, max), math.clamp(p.Y, -max, max), math.clamp(p.Z, -max, max))
end

function Spring:Reset()
	self.position = Vector3.zero
	self.velocity = Vector3.zero
end

return Spring
