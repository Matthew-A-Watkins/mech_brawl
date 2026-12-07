--[[
	Sprinting
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Sprinting

	Hold Sprint while moving (forward, if Sprint.RequiresForward). Speed ramps from
	WalkSpeed to SprintSpeed at Ground.SprintAcceleration rather than snapping.
]]

local Sprinting = {
	Name = "Sprinting",
	Crouched = false,
}

function Sprinting.Enter(_ctrl, _input, _previous) end

function Sprinting.Exit(_ctrl, _input, _next) end

function Sprinting.Transition(ctrl, input): string?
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
	local resolved = ctrl:ResolveGroundState(input, true)
	if resolved ~= Sprinting.Name then
		return resolved
	end
	return nil
end

function Sprinting.Move(ctrl, input, dt)
	ctrl:GroundMove(input, ctrl.config.Ground.SprintSpeed, dt)
end

return Sprinting
