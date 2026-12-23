--[[
	Dashing
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Dashing

	Short burst in the input direction (or camera-forward). Works on the ground and
	in the air (flat, no gravity). Exits with max(entry speed, Dash.ExitSpeed) so a
	dash redirects momentum without ever slowing a fast player down. A grounded dash
	can be jump-cancelled.

	Up-dash (Dash.UpDash): dashing while looking up past MinPitch launches you straight
	up at UpDash.Speed (with a little forward drift) and you leave carrying ExitUpKeep
	of it - for scaling buildings.

	Dash.Mode = "Blink" (mech kit): instead of a burst, the body teleports up to
	BlinkDistance along the dash direction (stopping short of walls) and leaves at
	max(entry speed, BlinkExitSpeed). The state ends the same frame.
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

	local U = D.UpDash
	local look = input.look
	if U and U.Enabled and look and look.Y >= math.sin(math.rad(U.MinPitch)) then
		local forward = input.lookFlat * U.ForwardSpeed
		ctrl.dash = {
			dir = input.lookFlat,
			speed = U.ForwardSpeed,
			entrySpeed = 0,
			finished = false,
			up = true,
			upSpeed = U.Speed,
			forward = forward,
		}
		ctrl.dashTimer = U.Duration
		ctrl:SpendDashEnergy(1)
		ctrl.dashBuffer = 0
		if not ctrl.grounded then
			ctrl.airDashesUsed += 1
		end
		-- Leave the ground like a jump.
		ctrl.grounded = false
		ctrl.floorVelocity = Vector3.zero
		ctrl.floorPart = nil
		ctrl.jumpLock = C.Jump.GroundIgnoreTime
		ctrl.coyote = 0
		ctrl.velocity = forward
		ctrl.vy = U.Speed
		ctrl.body:Jump(U.Speed)
		ctrl.DashStarted:Fire(Vector3.yAxis)
		return
	end

	if D.Mode == "Blink" and ctrl.body.Teleport then
		local body = ctrl.body
		local from = body:GetPosition()
		local distance = body:SweepClearance(dir, D.BlinkDistance, D.BlinkRadius)
		local to = from + dir * distance
		body:Teleport(to)
		local exitSpeed = math.max(entrySpeed, D.BlinkExitSpeed or D.ExitSpeed)
		ctrl.dash = { dir = dir, speed = exitSpeed, entrySpeed = exitSpeed, finished = false, blink = true }
		ctrl.dashTimer = 0 -- over this frame
		ctrl:SpendDashEnergy(1)
		ctrl.dashBuffer = 0
		if not ctrl.grounded then
			ctrl.airDashesUsed += 1
		end
		ctrl.velocity = dir * exitSpeed
		ctrl.DashStarted:Fire(dir)
		ctrl.Blinked:Fire(from, to)
		return
	end

	local speed = math.min(math.max(D.Speed, entrySpeed + D.MinGain), C.Caps.HardCap)

	ctrl.dash = {
		dir = dir,
		speed = speed,
		entrySpeed = entrySpeed,
		finished = false,
	}
	ctrl.dashTimer = D.Duration
	ctrl:SpendDashEnergy(1)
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
	if dash.up then
		ctrl.velocity = dash.forward
		ctrl.vy = dash.upSpeed
		return
	end
	-- Re-assert the dash every sub-step; wall clipping afterwards turns it into a wall-slide.
	ctrl.velocity = dash.dir * dash.speed
	if ctrl.config.Dash.LockVertical and not ctrl.grounded then
		ctrl.vy = 0
	end
end

return Dashing
