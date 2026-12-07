--[[
	MovementPhysics
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > MovementPhysics

	Pure math helpers. No Roblox instances, no state - safe to unit test and to
	reuse for any body (character, mech, ...). All "planar" vectors have Y = 0.
]]

local Physics = {}

local ZERO = Vector3.zero
local UP = Vector3.yAxis

function Physics.Flatten(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Physics.SafeUnit(v: Vector3, fallback: Vector3?): Vector3
	local m = v.Magnitude
	if m < 1e-6 then
		return fallback or ZERO
	end
	return v / m
end

function Physics.MoveTowards(current: Vector3, target: Vector3, maxDelta: number): Vector3
	local delta = target - current
	local dist = delta.Magnitude
	if dist <= maxDelta or dist < 1e-6 then
		return target
	end
	return current + delta / dist * maxDelta
end

function Physics.MoveTowardsNumber(current: number, target: number, maxDelta: number): number
	if math.abs(target - current) <= maxDelta then
		return target
	end
	return current + math.sign(target - current) * maxDelta
end

function Physics.ClampMagnitude(v: Vector3, max: number): Vector3
	local m = v.Magnitude
	if m > max and m > 0 then
		return v * (max / m)
	end
	return v
end

-- Frame-rate independent exponential smoothing. `sharpness` ~ 1/time-constant.
function Physics.ExpLerp(current: number, target: number, sharpness: number, dt: number): number
	return target + (current - target) * math.exp(-sharpness * dt)
end

-- Rotates the planar unit vector `from` toward planar unit vector `to` about +Y by at
-- most `maxAngle` radians.
function Physics.RotateTowards(from: Vector3, to: Vector3, maxAngle: number): Vector3
	local dot = math.clamp(from:Dot(to), -1, 1)
	local angle = math.acos(dot)
	if angle <= maxAngle or angle < 1e-5 then
		return to
	end
	-- (from x to).Y; positive means a positive rotation about +Y reaches `to`.
	local crossY = from.Z * to.X - from.X * to.Z
	local sign = if crossY >= 0 then 1 else -1
	return CFrame.fromAxisAngle(UP, sign * maxAngle):VectorToWorldSpace(from)
end

--[[
	Quake/Source air acceleration.
	Only the component of velocity along wishDir is limited to `speedCap`, so turning
	the camera while holding a strafe key keeps finding "new" room to accelerate into,
	which is what makes air strafing gain speed.
]]
function Physics.AirAccelerate(
	v: Vector3,
	wishDir: Vector3,
	wishSpeed: number,
	accel: number,
	speedCap: number,
	dt: number
): Vector3
	local current = v:Dot(wishDir)
	local add = math.min(wishSpeed, speedCap) - current
	if add <= 0 then
		return v
	end
	local accelSpeed = math.min(accel * wishSpeed * dt, add)
	return v + wishDir * accelSpeed
end

-- Clips the part of planar velocity that goes into a wall (Source ClipVelocity, overbounce 1).
function Physics.ClipPlanar(v: Vector3, wallNormal: Vector3): Vector3
	local n = Vector3.new(wallNormal.X, 0, wallNormal.Z)
	local m = n.Magnitude
	if m < 1e-3 then
		return v
	end
	n /= m
	local into = v:Dot(n)
	if into >= 0 then
		return v
	end
	return v - n * into
end

-- Horizontal component of gravity along a surface (points downhill). Used for slides.
-- g_parallel = g - n(g.n) with g = (0,-G,0)  =>  horizontal part = G * n.Y * (n.X, 0, n.Z)
function Physics.SlopeAcceleration(normal: Vector3, gravity: number): Vector3
	return Vector3.new(normal.X, 0, normal.Z) * (gravity * normal.Y)
end

-- Vertical speed needed for planar velocity `v` to stay on the plane with `normal`.
function Physics.SlopeFollowVelocity(v: Vector3, normal: Vector3): number
	if normal.Y < 1e-3 then
		return 0
	end
	return -(normal.X * v.X + normal.Z * v.Z) / normal.Y
end

-- Excess speed above the soft cap decays exponentially; hard cap is absolute.
function Physics.ApplySoftCap(v: Vector3, caps, dt: number): Vector3
	local speed = v.Magnitude
	if speed <= caps.SoftCap then
		return v
	end
	local excess = (speed - caps.SoftCap) * math.exp(-caps.SoftCapDecay * dt)
	local newSpeed = math.min(caps.SoftCap + excess, caps.HardCap)
	return v * (newSpeed / speed)
end

-- Diminishing returns for discrete speed gains (hop bonus, slide boost).
function Physics.ScaleGain(currentSpeed: number, gain: number, caps): number
	if gain <= 0 then
		return 0
	end
	local result = gain
	if currentSpeed > caps.SoftCap then
		result = gain / (1 + (currentSpeed - caps.SoftCap) / caps.GainFalloff)
	end
	return math.min(result, math.max(caps.HardCap - currentSpeed, 0))
end

return Physics
