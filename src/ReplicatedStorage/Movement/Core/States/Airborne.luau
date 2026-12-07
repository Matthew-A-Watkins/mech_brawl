--[[
	Airborne
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Airborne

	Quake/Source air acceleration (strafe + turn to gain speed), CPMA-style forward
	steering, extra gravity for a non-floaty arc. Landing resolves straight into the
	right ground state - including Sliding if crouch is held, and an immediate
	re-jump if jump is buffered/held (the bhop: zero ground friction).
]]

local Core = script.Parent.Parent
local Physics = require(Core.MovementPhysics)

local Airborne = {
	Name = "Airborne",
	Crouched = false,
}

function Airborne.Enter(_ctrl, _input, _previous) end

function Airborne.Exit(_ctrl, _input, _next) end

function Airborne.Transition(ctrl, input): string?
	if ctrl.grounded then
		return ctrl:ResolveGroundState(input, true)
	end
	if ctrl:WantsDash() then
		return "Dashing"
	end
	if ctrl.coyote > 0 and ctrl.jumpBuffer > 0 then
		ctrl:Jump("Coyote")
	end
	return nil
end

function Airborne.Move(ctrl, input, dt)
	local C = ctrl.config
	local A = C.Air
	local v = ctrl.velocity
	local startSpeed = v.Magnitude

	local wish = input.moveDir
	local wishMag = math.min(wish.Magnitude, 1)
	if wishMag > 0.01 then
		local wishDir = wish / wish.Magnitude
		local wishSpeed = C.Ground.SprintSpeed * wishMag

		-- Source air acceleration (strafe gain lives here).
		v = Physics.AirAccelerate(v, wishDir, wishSpeed, A.Acceleration, A.SpeedCap, dt)

		-- Plain low-speed air control.
		if A.LowSpeedControl > 0 then
			local along = v:Dot(wishDir)
			if along < A.LowSpeedControl then
				v += wishDir * math.min(A.LowSpeedAcceleration * dt, A.LowSpeedControl - along)
			end
		end

		-- Never lose speed faster than MaxBrake (air control < ground control).
		local newSpeed = v.Magnitude
		local minSpeed = startSpeed - A.MaxBrake * dt
		if newSpeed < minSpeed and newSpeed > 1e-3 then
			v = v * (minSpeed / newSpeed)
		end

		-- Forward-only steering: W + mouse turns your velocity without adding speed.
		local raw = input.rawMove
		if A.SteerRate > 0 and math.abs(raw.X) < 0.01 and raw.Y > 0 then
			local speed = v.Magnitude
			if speed > 1 then
				local dir = v / speed
				local alignment = dir:Dot(wishDir)
				if alignment > 0 then
					dir = Physics.RotateTowards(dir, wishDir, A.SteerRate * alignment * alignment * dt)
					v = dir * speed
				end
			end
		end
	end

	if A.Drag > 0 then
		v *= math.exp(-A.Drag * dt)
	end
	ctrl.velocity = v

	-- Engine applies Workspace.Gravity; we add the difference.
	local multiplier = if ctrl.vy < 0 then C.Jump.FallGravityMultiplier else C.Jump.GravityMultiplier
	ctrl.vy -= ctrl.gravity * (multiplier - 1) * dt
end

return Airborne
