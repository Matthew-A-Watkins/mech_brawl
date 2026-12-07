--[[
	Grounded  (walking / idle)
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Grounded

	STATE MODULE CONTRACT (all states follow it):
		Name: string
		Crouched: boolean                         -- body hitbox lowered in this state?
		Enter(ctrl, input, previousName)
		Exit(ctrl, input, nextName)
		Transition(ctrl, input) -> string?        -- next state name, or nil to stay
		Move(ctrl, input, dt)                     -- integrate ctrl.velocity / ctrl.vy (called per sub-step)

	To add a state (wallrun, mantle, grapple...): create a module with this shape and
	register it in MovementController's `States` table.
]]

local Grounded = {
	Name = "Grounded",
	Crouched = false,
}

function Grounded.Enter(_ctrl, _input, _previous) end

function Grounded.Exit(_ctrl, _input, _next) end

function Grounded.Transition(ctrl, input): string?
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
	if resolved ~= Grounded.Name then
		return resolved
	end
	return nil
end

function Grounded.Move(ctrl, input, dt)
	ctrl:GroundMove(input, ctrl.config.Ground.WalkSpeed, dt)
end

return Grounded
