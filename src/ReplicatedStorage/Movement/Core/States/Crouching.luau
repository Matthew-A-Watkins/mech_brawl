--[[
	Crouching  (crouch-walk)
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Crouching

	Entered when crouch is held below Slide.StartSpeed, when a slide runs out of
	speed, or when something above you prevents standing up. You stay here until
	crouch is released AND there's headroom.
]]

local Crouching = {
	Name = "Crouching",
	Crouched = true,
}

function Crouching.Enter(_ctrl, _input, _previous) end

function Crouching.Exit(_ctrl, _input, _next) end

function Crouching.Transition(ctrl, input): string?
	if not ctrl.grounded then
		return "Airborne"
	end
	if ctrl:WantsDash() then
		return "Dashing"
	end
	if ctrl:WantsJump(input) and ctrl:CanStand() then
		ctrl:Jump("Ground")
		return "Airborne"
	end
	-- A fresh crouch press while fast (e.g. carried downhill) can still start a slide.
	if input.crouchPressed and ctrl:CanSlide() then
		return "Sliding"
	end
	local resolved = ctrl:ResolveGroundState(input, false)
	if resolved ~= Crouching.Name then
		return resolved
	end
	return nil
end

function Crouching.Move(ctrl, input, dt)
	ctrl:GroundMove(input, ctrl.config.Ground.CrouchSpeed, dt)
end

return Crouching
