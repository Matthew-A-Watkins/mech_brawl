--[[
	WallRunning
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > WallRunning

	Entered from Airborne when you're moving fast and roughly parallel to a wall beside
	you (MovementController:FindWallRunWall). Tuned to feel smooth rather than snappy:
	  * latching keeps your speed (EntrySpeedKeep) and turns it along the wall; upward
	    momentum is kept (up to EntryMaxRise), a fall is caught (to EntryMaxFall)
	  * along-wall speed builds toward RunSpeed; faster entries keep their speed
	  * gravity starts very low and eases in (Gravity -> EndGravity), so a run arcs down
	  * a gentle pull keeps you on the wall; brief gaps (windows, pillars) are forgiven
	    for LoseGrace seconds
	  * jump kicks you off: out + up + a push toward where you're looking
	  * dash leaves the wall in a dash (look up for an up-dash); crouch drops off
	Ends on the ground, when the wall really runs out, after MaxTime, when you slow down
	too much, or when you steer away from the wall.
]]

local Core = script.Parent.Parent
local Physics = require(Core.MovementPhysics)

local WallRunning = {
	Name = "WallRunning",
	Crouched = false,
}

function WallRunning.Enter(ctrl, input, _previous)
	local W = ctrl.config.WallRun
	local _, normal, side = ctrl:FindWallRunWall(input)
	ctrl.wallNormal = normal or ctrl.wallNormal or Vector3.xAxis
	ctrl.wallSide = side or 0
	ctrl.wallRunTime = 0
	ctrl.wallLostAt = nil

	-- Turn our momentum along the wall without bleeding it.
	local n = ctrl.wallNormal
	local entrySpeed = ctrl.velocity.Magnitude
	local along = ctrl.velocity - n * ctrl.velocity:Dot(n)
	local speed = math.max(along.Magnitude, entrySpeed * (W.EntrySpeedKeep or 0.9))
	local dir = if along.Magnitude > 1e-3 then along.Unit else Vector3.new(-n.Z, 0, n.X)
	ctrl.velocity = dir * speed
	ctrl.vy = math.clamp(ctrl.vy, -(W.EntryMaxFall or 2), W.EntryMaxRise or 14)
	ctrl._pendingVy = ctrl.vy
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
		-- Wall jump: out, up and toward where you're looking, keeping along-wall speed.
		ctrl.jumpBuffer = 0
		local look = input.lookFlat
		local lookBoost = if look:Dot(n) > -0.2 then look * (W.JumpLookBoost or 0) else Vector3.zero
		ctrl.velocity += n * W.JumpOutSpeed + lookBoost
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

	-- Still a wall there? Re-probe toward it (follows gently curving walls). Short gaps
	-- are forgiven so window frames and pillars don't knock you off.
	local result = ctrl.body:ProbeWall(-n, W.ProbeDistance + 1)
	local lost = not result or math.abs(result.Normal.Y) > 0.3
	if not lost then
		local newNormal = Physics.Flatten(result.Normal).Unit
		if newNormal:Dot(n) < 0.7 then
			lost = true -- sharp corner
		else
			ctrl.wallNormal = newNormal
			n = newNormal
			ctrl.wallLostAt = nil
		end
	end
	if lost then
		ctrl.wallLostAt = ctrl.wallLostAt or ctrl.clock
		if ctrl.clock - ctrl.wallLostAt > (W.LoseGrace or 0) then
			return "Airborne"
		end
	end

	if ctrl.wallRunTime >= W.MaxTime then
		return "Airborne"
	end
	if ctrl.velocity.Magnitude < W.MinSpeed * 0.5 then
		return "Airborne"
	end
	if input.moveDir:Dot(n) > 0.6 then
		return "Airborne" -- steering away from the wall
	end
	return nil
end

function WallRunning.Move(ctrl, input, dt)
	local W = ctrl.config.WallRun
	local n = ctrl.wallNormal
	ctrl.wallRunTime += dt

	-- Velocity along the wall.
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
	-- A gentle pull into the wall keeps contact (wall clipping removes it if we're touching).
	ctrl.velocity = dir * speed - n * (W.StickSpeed or 0)

	-- Gravity eases in over the run: hang at first, then arc down.
	local progress = math.clamp(ctrl.wallRunTime / W.MaxTime, 0, 1)
	local endGravity = W.EndGravity or W.Gravity
	local gravityFraction = W.Gravity + (endGravity - W.Gravity) * progress * progress
	-- The engine applies full gravity; give back the rest, and cap the slide down.
	ctrl.vy += ctrl.gravity * (1 - gravityFraction) * dt
	ctrl.vy = math.max(ctrl.vy, -W.MaxFallSpeed)
end

return WallRunning
