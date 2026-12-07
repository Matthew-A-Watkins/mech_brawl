--[[
	Dashing
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Dashing

	Short burst in the input direction (or camera-forward). Works on the ground and
	in the air (flat, no gravity). Exits with max(entry speed, Dash.ExitSpeed) so a
	dash redirects momentum without ever slowing a fast player down. A grounded dash
	can be jump-cancelled.
]]

local Dashing = {
	Name = "Dashing",
	Crouched = false,
}

function Dashing.Enter(ctrl, input, _previous)
	local C = ctrl.config
	local D = C.Dash

	local dir = Vector3.zero
	if D.UseInputDirection then
		dir = ctrl:GetWishDir(input)
	end
	if dir.Magnitude < 0.5 then
		dir = input.lookFlat
	end

	local entrySpeed = ctrl.velocity.Magnitude
	local speed = math.min(math.max(D.Speed, entrySpeed + D.MinGain), C.Caps.HardCap)

	ctrl.dash = {
		dir = dir,
		speed = speed,
		entrySpeed = entrySpeed,
		finished = false,
	}
	ctrl.dashTimer = D.Duration
	ctrl.dashCooldown = D.Cooldown
	ctrl.dashBuffer = 0
	if not ctrl.grounded then
		ctrl.airDashesUsed += 1
		if D.LockVertical then
			ctrl.vy = 0
		end
	end
	ctrl.velocity = dir * speed
	ctrl.DashStarted:Fire(dir)
end

function Dashing.Exit(ctrl, _input, _next)
	ctrl:FinishDash()
end

function Dashing.Transition(ctrl, input): string?
	if ctrl.dashTimer <= 0 then
		if ctrl.grounded then
			return ctrl:ResolveGroundState(input, true)
		end
		return "Airborne"
	end
	if ctrl.config.Dash.JumpCancel and ctrl:WantsJump(input) and ctrl.grounded and ctrl:CanStand() then
		ctrl:FinishDash()
		ctrl:Jump("Dash")
		return "Airborne"
	end
	return nil
end

function Dashing.Move(ctrl, _input, _dt)
	local dash = ctrl.dash
	-- Re-assert the dash every sub-step; wall clipping afterwards turns it into a wall-slide.
	ctrl.velocity = dash.dir * dash.speed
	if ctrl.config.Dash.LockVertical and not ctrl.grounded then
		ctrl.vy = 0
	end
end

return Dashing
