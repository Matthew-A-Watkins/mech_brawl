--[[
	Stomping
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > States > Stomping

	Press crouch high enough in the air (Stomp.MinHeight) to slam straight down at
	Stomp.Speed, keeping a little horizontal momentum. On touchdown the controller fires
	Stomped(position, impactSpeed); the game decides what that does (the mech sends it to
	the server for area damage and knockback).
]]

local Stomping = {
	Name = "Stomping",
	Crouched = false,
}

function Stomping.Enter(ctrl, _input, _previous)
	local S = ctrl.config.Stomp
	ctrl:SetJetting(false)
	ctrl.velocity *= S.HorizontalKeep
	ctrl.vy = -S.Speed
end

function Stomping.Exit(_ctrl, _input, _next) end

function Stomping.Transition(ctrl, input): string?
	if ctrl.grounded then
		ctrl.Stomped:Fire(ctrl.body:GetPosition(), ctrl.config.Stomp.Speed)
		return ctrl:ResolveGroundState(input, false)
	end
	return nil
end

function Stomping.Move(ctrl, _input, _dt)
	-- Committed: no air control, constant slam speed.
	ctrl.vy = -ctrl.config.Stomp.Speed
end

return Stomping
