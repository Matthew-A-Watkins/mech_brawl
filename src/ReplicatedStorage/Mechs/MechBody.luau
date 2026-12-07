--[[
	MechBody
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > MechBody

	Body adapter for a mech, so the shared MovementController can drive it. It's a
	CharacterBody pointed at the mech's model and Humanoid (same ground probes, wall
	sliding, measured velocity and Humanoid-agreement trick), with mech specifics:
	  * the seated pilot is ignored by every probe
	  * height comes from the mech's HeadTop attribute
	  * the mech turns toward the camera at Character.TurnRate (not an instant snap);
	    the torso and gun aim instantly via MechAnimator
	  * no crouching, no native-controller hand-off
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Movement = ReplicatedStorage:WaitForChild("Movement")
local CharacterBody = require(Movement:WaitForChild("Bodies"):WaitForChild("CharacterBody"))
local Physics = require(Movement:WaitForChild("Core"):WaitForChild("MovementPhysics"))

local MechBody = setmetatable({}, { __index = CharacterBody })
MechBody.__index = MechBody

function MechBody.new(mech: Model, config, pilotCharacter: Model?)
	local self = CharacterBody.new(mech, config, { pilotCharacter })
	setmetatable(self, MechBody)
	self.mech = mech
	self.headTop = mech:GetAttribute("HeadTop") or self.headTop
	self._dt = 1 / 60
	return self
end

function MechBody:IsAlive(): boolean
	return self.mech.Parent ~= nil and self.root.Parent ~= nil and not self.mech:GetAttribute("Destroyed")
end

function MechBody:IsControllable(): boolean
	return self:IsAlive() and not self.root.Anchored
end

function MechBody:SetCrouched(_crouched: boolean)
	-- Mechs don't crouch.
end

function MechBody:Update(dt: number)
	self._dt = dt
end

-- Turn the hull toward the camera's heading at a limited rate.
function MechBody:Face(lookFlat: Vector3)
	local humanoid = self.humanoid
	if humanoid.AutoRotate then
		humanoid.AutoRotate = false
	end
	if lookFlat.Magnitude < 0.5 then
		return
	end
	local root = self.root
	local current = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	if current.Magnitude < 1e-3 then
		return
	end
	current = current.Unit
	local target = lookFlat.Unit
	if current:Dot(target) > 0.99999 then
		return
	end
	local maxStep = math.rad(self.config.Character.TurnRate or 360) * self._dt
	local facing = Physics.RotateTowards(current, target, maxStep)
	local position = root.Position
	root.CFrame = CFrame.lookAt(position, position + facing)
end

function MechBody:Passthrough(_input)
	self.humanoid:Move(Vector3.zero, false)
end

return MechBody
