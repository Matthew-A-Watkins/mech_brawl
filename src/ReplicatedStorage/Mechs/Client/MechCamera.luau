--[[
	MechCamera
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechCamera

	Third-person, over-the-right-shoulder camera for piloting (Scriptable camera, mouse
	locked to the centre). It follows the mech with a tight spring, pulls in when a wall
	is behind you, widens FOV with speed, rolls away from the wall while wall running,
	and shakes on dashes, landings, stomps and minigun fire. Activating it blends from
	wherever the camera was (e.g. your first-person view while boarding).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

local Spring = require(ReplicatedStorage:WaitForChild("Viewmodel"):WaitForChild("Spring"))

local BIND_NAME = "MechCamera"
local BIND_PRIORITY = Enum.RenderPriority.Camera.Value + 1

local function expLerp(current, target, sharpness: number, dt: number)
	return target + (current - target) * math.exp(-sharpness * dt)
end

local function smoothstep(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local MechCamera = {}
MechCamera.__index = MechCamera

function MechCamera.new(config)
	local self = setmetatable({}, MechCamera)
	self.config = config
	local C = config.MechCamera
	self.active = false
	self.mech = nil
	self.controller = nil
	self.yaw = 0
	self.pitch = 0
	self.focus = nil
	self.fov = C.BaseFov
	self.tilt = 0
	self.transition = 1
	self.startCFrame = nil
	self.startFov = C.BaseFov
	self.shake = Spring.new(C.SpringStiffness, C.SpringDamping) -- degrees (pitch, yaw, roll)
	self.fovPunch = Spring.new(C.SpringStiffness, C.SpringDamping)
	self.params = RaycastParams.new()
	self.params.FilterType = Enum.RaycastFilterType.Exclude
	self.params.RespectCanCollide = true

	RunService:BindToRenderStep(BIND_NAME, BIND_PRIORITY, function(dt)
		self:_update(dt)
	end)
	return self
end

function MechCamera:Activate(mech: Model, pilotCharacter: Model?)
	self.mech = mech
	self.params.FilterDescendantsInstances = { mech, pilotCharacter }
	if self.active then
		return
	end
	self.active = true
	local camera = Workspace.CurrentCamera
	self.startCFrame = camera.CFrame
	self.startFov = camera.FieldOfView
	self.fov = camera.FieldOfView
	local look = camera.CFrame.LookVector
	self.yaw = math.atan2(-look.X, -look.Z)
	self.pitch = math.asin(math.clamp(look.Y, -1, 1))
	self.focus = nil
	self.transition = 0
	self.tilt = 0
	self.shake:Reset()
	self.fovPunch:Reset()

	local player = Players.LocalPlayer
	self.savedCameraMode = player.CameraMode
	player.CameraMode = Enum.CameraMode.Classic
	camera.CameraType = Enum.CameraType.Scriptable
end

function MechCamera:SetController(controller)
	self.controller = controller
end

function MechCamera:Deactivate()
	if not self.active then
		return
	end
	self.active = false
	self.mech = nil
	self.controller = nil
	local camera = Workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Custom
	Players.LocalPlayer.CameraMode = self.savedCameraMode or Enum.CameraMode.LockFirstPerson
end

-- Camera shake: degrees of (pitch, yaw, roll) at the peak.
-- Free the mouse (menus): no mouse look, cursor visible.
function MechCamera:SetMouseFree(free: boolean)
	self.mouseFree = free
end

function MechCamera:Kick(rotation: Vector3)
	self.shake:Kick(rotation)
end

function MechCamera:FovPunch(degrees: number)
	self.fovPunch:Kick(Vector3.new(degrees, 0, 0))
end

-- Where the camera is aiming (degrees above the horizon) - drives the gun arm.
function MechCamera:GetAimPitch(): number
	return math.deg(self.pitch)
end

function MechCamera:_update(dt: number)
	if not self.active then
		return
	end
	local mech = self.mech
	local root = mech and mech.PrimaryPart
	if not root then
		return
	end
	local C = self.config.MechCamera
	local camera = Workspace.CurrentCamera
	dt = math.min(dt, 0.1)

	-- Keep control of the camera (the default camera scripts can try to take it back).
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	if self.mouseFree then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default -- a menu is open
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		-- Mouse look, plus touch drags (like a mouse, a bit faster) and the right stick
		-- (a turn rate, eased so small nudges aim finely).
		local delta = UserInputService:GetMouseDelta() + Controls.ConsumeLook() * (C.TouchSensitivity or 1.6)
		local stick = Controls.PadLook()
		local rate = math.rad(C.PadLookSpeed or 260) * dt
		local yawStep = delta.X * C.Sensitivity + math.sign(stick.X) * stick.X * stick.X * rate
		local pitchStep = delta.Y * C.Sensitivity - math.sign(stick.Y) * stick.Y * stick.Y * rate * 0.75
		self.yaw -= yawStep
		self.pitch = math.clamp(self.pitch - pitchStep, math.rad(C.MinPitch), math.rad(C.MaxPitch))
	end

	-- Follow the mech.
	local target = root.Position + Vector3.new(0, C.PivotHeight, 0)
	self.focus = if self.focus then self.focus:Lerp(target, 1 - math.exp(-C.FollowSharpness * dt)) else target

	self.shake:Update(dt)
	self.fovPunch:Update(dt)

	-- Roll away from the wall while wall running.
	local controller = self.controller
	local tiltTarget = 0
	if controller and controller.stateName == "WallRunning" then
		tiltTarget = (controller.wallSide or 0) * C.WallRunTilt
	end
	self.tilt = expLerp(self.tilt, tiltTarget, C.TiltSmoothing, dt)

	-- Over-the-shoulder position, pulled in if something's behind.
	local rotation = CFrame.fromEulerAnglesYXZ(self.pitch, self.yaw, 0)
	local offset = rotation:VectorToWorldSpace(Vector3.new(C.Shoulder, 0, C.Distance))
	local hit = Workspace:Spherecast(self.focus, C.CollisionRadius, offset, self.params)
	if hit then
		offset = offset.Unit * math.max(hit.Distance - 0.2, 1)
	end
	local shake = self.shake.position
	local final = CFrame.new(self.focus + offset)
		* rotation
		* CFrame.Angles(math.rad(shake.X), math.rad(shake.Y), math.rad(self.tilt + shake.Z))

	-- FOV widens with speed.
	local speed = if controller then controller:GetSpeed() else 0
	local t = math.clamp((speed - C.FovStartSpeed) / (C.FovFullSpeed - C.FovStartSpeed), 0, 1)
	local fovTarget = C.BaseFov + (C.MaxFov - C.BaseFov) * (1 - (1 - t) * (1 - t))
	self.fov = expLerp(self.fov, fovTarget, C.FovSmoothing, dt)
	local fov = self.fov + self.fovPunch.position.X

	-- Blend in from wherever the camera was.
	if self.transition < 1 then
		self.transition = math.min(1, self.transition + dt / C.TransitionTime)
		local e = smoothstep(self.transition)
		final = self.startCFrame:Lerp(final, e)
		fov = self.startFov + (fov - self.startFov) * e
	end

	camera.CFrame = final
	camera.Focus = CFrame.new(self.focus)
	camera.FieldOfView = math.clamp(fov, 1, 120)
end

function MechCamera:Destroy()
	self:Deactivate()
	RunService:UnbindFromRenderStep(BIND_NAME)
end

return MechCamera
