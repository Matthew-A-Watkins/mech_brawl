--[[
	Sliding
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Sliding

	Low friction, lowered hitbox, gravity pulls you downhill. Ends when speed drops
	below Slide.EndSpeed, crouch is released (and you can stand), or you jump.
	Jumping out keeps 100% of your momentum.
]]

local Core = script.Parent.Parent
local Physics = require(Core.MovementPhysics)

local Sliding = {
	Name = "Sliding",
	Crouched = true,
}

function Sliding.Enter(ctrl, _input, _previous)
	local S = ctrl.config.Slide
	local speed = ctrl.velocity.Magnitude
	local boosted = false
	if ctrl.slideBoostCooldown <= 0 and speed > 1e-3 and speed < S.BoostMaxSpeed then
		local gain = Physics.ScaleGain(speed, S.Boost, ctrl.config.Caps)
		ctrl.velocity = ctrl.velocity / speed * (speed + gain)
		ctrl.slideBoostCooldown = S.BoostCooldown
		boosted = true
	end
	ctrl.SlideStarted:Fire(boosted)
end

function Sliding.Exit(ctrl, _input, _next)
	ctrl.SlideEnded:Fire()
end

function Sliding.Transition(ctrl, input): string?
	if not ctrl.grounded then
		return "Airborne"
	end
	if ctrl.config.Slide.AllowDash and ctrl:WantsDash() then
		return "Dashing"
	end
	if ctrl:WantsJump(input) and ctrl:CanStand() then
		ctrl:Jump("Slide")
		return "Airborne"
	end
	if ctrl:GetSpeed() < ctrl.config.Slide.EndSpeed then
		return ctrl:ResolveGroundState(input, false)
	end
	if not input.crouchHeld and ctrl:CanStand() then
		return ctrl:ResolveGroundState(input, false)
	end
	return nil
end

function Sliding.Move(ctrl, input, dt)
	local S = ctrl.config.Slide
	local v = ctrl.velocity

	-- Downhill pull (and uphill drag).
	v += Physics.SlopeAcceleration(ctrl.groundNormal, ctrl.gravity) * S.GravityMultiplier * dt

	local speed = v.Magnitude
	if speed < 1e-3 then
		ctrl.velocity = Vector3.zero
		return
	end
	local dir = v / speed

	speed = math.max(0, speed - S.Friction * dt)

	local wish = input.moveDir
	if wish.Magnitude > 0.01 then
		local wishDir = wish.Unit
		if dir:Dot(wishDir) < ctrl.config.Ground.ReverseDot then
			speed = math.max(0, speed - S.BrakeDeceleration * dt)
		else
			dir = Physics.RotateTowards(dir, wishDir, S.SteerRate * dt)
		end
	end

	ctrl.velocity = dir * speed
end

return Sliding
