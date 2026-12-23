--[[
	Airborne
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Airborne

	Quake/Source air acceleration (strafe + turn to gain speed), CPMA-style forward
	steering, extra gravity for a non-floaty arc. Landing resolves straight into the
	right ground state - including Sliding if crouch is held, and an immediate
	re-jump if jump is buffered/held (the bhop: zero ground friction).

	Optional abilities (enabled per config, e.g. the mech):
	  * Wall running: latch onto a wall you're moving along (-> WallRunning)
	  * Stomp: press crouch high in the air to slam down (-> Stomping)
	  * Jump jets: press jump in the air to thrust up, burning the dash meter
]]

local Core = script.Parent.Parent
local Physics = require(Core.MovementPhysics)

local Airborne = {
	Name = "Airborne",
	Crouched = false,
}

function Airborne.Enter(_ctrl, _input, _previous) end

function Airborne.Exit(ctrl, _input, _next)
	ctrl:SetJetting(false)
end

function Airborne.Transition(ctrl, input): string?
	local C = ctrl.config
	if ctrl.grounded then
		return ctrl:ResolveGroundState(input, true)
	end
	if ctrl:WantsDash() then
		return "Dashing"
	end
	if ctrl:FindWallRunWall(input) then
		return "WallRunning"
	end
	local S = C.Stomp
	if S.Enabled and input.crouchPressed and not ctrl:IsAbilityLocked() and ctrl.body:HeightAboveGround(S.MinHeight + 1) >= S.MinHeight then
		return "Stomping"
	end
	if ctrl.coyote > 0 and ctrl.jumpBuffer > 0 then
		ctrl:Jump("Coyote")
		return nil
	end

	-- Jump jets: a fresh jump press in the air ignites them; they burn while jump is held.
	local J = C.Jets
	if J.Enabled then
		-- (airTime check: the press that made a ground jump must not also ignite the jets)
		local canJet = not ctrl:IsAbilityLocked() and ctrl.dashEnergy >= J.MinEnergyToStart
		if not ctrl.jetting and input.jumpPressed and ctrl.airTime > 0.05 and canJet then
			ctrl:SetJetting(true)
			ctrl.jumpBuffer = 0 -- don't also queue a jump for landing
		elseif ctrl.jetting and (not input.jumpHeld or ctrl.dashEnergy <= 0) then
			ctrl:SetJetting(false)
		end
	end
	return nil
end

function Airborne.Move(ctrl, input, dt)
	local C = ctrl.config
	local A = C.Air
	local J = C.Jets
	local v = ctrl.velocity
	local startSpeed = v.Magnitude
	local control = if ctrl.jetting then J.AirControlMultiplier else 1

	local wish = input.moveDir
	local wishMag = math.min(wish.Magnitude, 1)
	if wishMag > 0.01 then
		local wishDir = wish / wish.Magnitude
		local wishSpeed = C.Ground.SprintSpeed * wishMag

		-- Source air acceleration (strafe gain lives here).
		v = Physics.AirAccelerate(v, wishDir, wishSpeed, A.Acceleration * control, A.SpeedCap, dt)

		-- Plain low-speed air control.
		if A.LowSpeedControl > 0 then
			local along = v:Dot(wishDir)
			if along < A.LowSpeedControl then
				v += wishDir * math.min(A.LowSpeedAcceleration * control * dt, A.LowSpeedControl - along)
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
					dir = Physics.RotateTowards(dir, wishDir, A.SteerRate * control * alignment * alignment * dt)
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

	-- Jets: thrust up to MaxRiseSpeed, burning the dash meter.
	if ctrl.jetting then
		if ctrl.vy < J.MaxRiseSpeed then
			ctrl.vy = math.min(J.MaxRiseSpeed, ctrl.vy + J.Acceleration * dt)
		end
		ctrl:SpendDashEnergy(J.DrainPerSecond * dt)
	end
end

return Airborne
