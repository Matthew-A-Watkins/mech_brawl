--[[
	WallRunning
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > WallRunning

	Entered from Airborne when you're moving fast and roughly parallel to a wall beside
	you (MovementController:FindWallRunWall). While running:
	  * velocity follows the wall; along-wall speed builds toward WallRun.RunSpeed and
	    faster entries keep their speed (momentum carries through)
	  * gravity is reduced, downward speed is capped
	  * jump kicks you off the wall (out + up, keeping along-wall speed)
	  * dash leaves the wall in a dash; crouch drops off
	Ends on the ground, when the wall runs out, after WallRun.MaxTime, when you slow
	down too much, or when you steer away from the wall.
]]

local Core = script.Parent.Parent
local Physics = require(Core.MovementPhysics)

local WallRunning = {
	Name = "WallRunning",
	Crouched = false,
}

function WallRunning.Enter(ctrl, input, _previous)
	local _, normal, side = ctrl:FindWallRunWall(input)
	ctrl.wallNormal = normal or ctrl.wallNormal or Vector3.xAxis
	ctrl.wallSide = side or 0
	ctrl.wallRunTime = 0
	-- Keep the along-wall part of our momentum; soften any fall so the latch feels grippy.
	local n = ctrl.wallNormal
	ctrl.velocity -= n * ctrl.velocity:Dot(n)
	if ctrl.vy < 0 then
		ctrl.vy *= 0.25
	end
	ctrl:SetJetting(false)
	ctrl.airDashesUsed = 0 -- touching a wall refunds air dashes
end

function WallRunning.Exit(ctrl, _input, _next)
	ctrl.wallRunCooldown = ctrl.config.WallRun.ReattachCooldown
	ctrl.wallSide = 0
	ctrl.wallNormal = nil
end

function WallRunning.Transition(ctrl, input): string?
	local W = ctrl.config.WallRun
	if ctrl.grounded then
		return ctrl:ResolveGroundState(input, true)
	end

	local n = ctrl.wallNormal
	if ctrl.jumpBuffer > 0 then
		-- Wall jump: out and up, keeping the speed we had along the wall.
		ctrl.jumpBuffer = 0
		ctrl.velocity += n * W.JumpOutSpeed
		ctrl.vy = W.JumpUpVelocity
		ctrl.jumpLock = ctrl.config.Jump.GroundIgnoreTime
		ctrl.airTime = 0
		ctrl.body:Jump(W.JumpUpVelocity)
		ctrl.Jumped:Fire("Wall", false, ctrl.hopChain)
		return "Airborne"
	end
	if ctrl:WantsDash() then
		return "Dashing"
	end
	if input.crouchPressed then
		return "Airborne"
	end

	-- Still a wall there? (re-probe toward it; follows gently curving walls)
	local result = ctrl.body:ProbeWall(-n, W.ProbeDistance + 0.5)
	if not result or math.abs(result.Normal.Y) > 0.3 then
		return "Airborne"
	end
	local newNormal = Physics.Flatten(result.Normal).Unit
	if newNormal:Dot(n) < 0.8 then
		return "Airborne" -- sharp corner: let go
	end
	ctrl.wallNormal = newNormal

	if ctrl.wallRunTime >= W.MaxTime then
		return "Airborne"
	end
	if ctrl.velocity.Magnitude < W.MinSpeed * 0.6 then
		return "Airborne"
	end
	if input.moveDir:Dot(newNormal) > 0.5 then
		return "Airborne" -- steering away from the wall
	end
	return nil
end

function WallRunning.Move(ctrl, input, dt)
	local W = ctrl.config.WallRun
	local n = ctrl.wallNormal
	ctrl.wallRunTime += dt

	-- Velocity along the wall only.
	local v = ctrl.velocity - n * ctrl.velocity:Dot(n)
	local speed = v.Magnitude
	local dir = if speed > 1e-3 then v / speed else Vector3.new(-n.Z, 0, n.X)

	-- Pressing back along the wall brakes; otherwise build toward RunSpeed (no friction).
	local along = input.moveDir:Dot(dir)
	if along < -0.5 then
		speed = math.max(0, speed - W.Acceleration * 2 * dt)
	elseif speed < W.RunSpeed then
		speed = math.min(W.RunSpeed, speed + W.Acceleration * dt)
	end
	ctrl.velocity = dir * speed

	-- Engine applies full gravity; give most of it back, and cap the slide down the wall.
	ctrl.vy += ctrl.gravity * (1 - W.Gravity) * dt
	ctrl.vy = math.max(ctrl.vy, -W.MaxFallSpeed)
end

return WallRunning
