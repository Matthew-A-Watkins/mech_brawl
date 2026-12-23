--[[
	MovementCamera
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Client > MovementCamera

	Layered on top of Roblox's default camera (works in first and third person):
	- FOV widens smoothly with speed, plus a punch on dash.
	- Camera lowers and rolls while sliding; slight roll into strafes.
	- Spring-driven pitch kicks on dash and hard landings.

	Rotation offsets are applied right AFTER the default camera updates and removed
	right BEFORE it updates next frame, so they never accumulate into the camera
	module's own state.
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Physics = require(script.Parent.Parent.Core.MovementPhysics)

local BIND_RESTORE = "MovementCamera_Restore"
local BIND_APPLY = "MovementCamera_Apply"

--------------------------------------------------------------------------------
-- Damped spring with a "kick to amplitude" helper
--------------------------------------------------------------------------------
local Spring = {}
Spring.__index = Spring

function Spring.new(stiffness: number, damping: number)
	local self = setmetatable({ position = 0, velocity = 0, k = stiffness, d = damping }, Spring)
	-- Measure the peak displacement produced by a unit impulse, so Kick(amplitude)
	-- produces a peak of exactly `amplitude` for any stiffness/damping.
	local probe = setmetatable({ position = 0, velocity = 1, k = stiffness, d = damping }, Spring)
	local peak = 0
	for _ = 1, 240 do
		probe:Update(1 / 240)
		peak = math.max(peak, math.abs(probe.position))
	end
	self.peakPerImpulse = math.max(peak, 1e-4)
	return self
end

function Spring:Update(dt: number)
	local steps = math.max(1, math.ceil(dt * 240))
	local h = dt / steps
	for _ = 1, steps do
		local accel = -self.k * self.position - self.d * self.velocity
		self.velocity += accel * h
		self.position += self.velocity * h
	end
end

function Spring:Kick(amplitude: number)
	self.velocity += amplitude / self.peakPerImpulse
end

function Spring:Reset()
	self.position = 0
	self.velocity = 0
end

--------------------------------------------------------------------------------
-- Camera controller
--------------------------------------------------------------------------------
local MovementCamera = {}
MovementCamera.__index = MovementCamera

function MovementCamera.new(config)
	local self = setmetatable({}, MovementCamera)
	local C = config.Camera
	self.config = config
	self.controller = nil
	self.humanoid = nil
	self._connections = {}

	self.fov = C.BaseFov
	self.tilt = 0
	self.drop = 0
	self.aimFov = C.BaseFov
	self.aimAlpha = 0
	self.enabled = true
	self.pitchSpring = Spring.new(C.SpringStiffness, C.SpringDamping)
	self.fovSpring = Spring.new(C.SpringStiffness, C.SpringDamping)
	self.yawSpring = Spring.new(C.SpringStiffness, C.SpringDamping)

	self._applied = CFrame.identity
	self._lastResult = nil
	self.lookScale = 1
	self._preLook = nil

	RunService:BindToRenderStep(BIND_RESTORE, Enum.RenderPriority.Camera.Value - 1, function()
		self:_restore()
	end)
	RunService:BindToRenderStep(BIND_APPLY, Enum.RenderPriority.Camera.Value + 1, function(dt)
		self:_apply(dt)
	end)
	return self
end

function MovementCamera:Attach(controller, humanoid: Humanoid)
	self:Detach()
	self.controller = controller
	self.humanoid = humanoid
	local C = self.config.Camera

	table.insert(
		self._connections,
		controller.DashStarted:Connect(function()
			self.fovSpring:Kick(C.DashFovKick)
			self.pitchSpring:Kick(C.DashPitchKick)
		end)
	)
	table.insert(
		self._connections,
		controller.Landed:Connect(function(impact)
			if impact > C.LandKickMinSpeed then
				local amount = math.min((impact - C.LandKickMinSpeed) * C.LandKickPerSpeed, C.LandKickMax)
				self.pitchSpring:Kick(-amount)
			end
		end)
	)
end

-- Weapon view kick: pitches the view up by `pitchDegrees` (and sideways by `yawDegrees`)
-- at the peak, then springs back, so there's no permanent aim drift. Rapid kicks stack,
-- which is what makes a full-auto spray climb.
-- Aim-down-sights zoom: blends the field of view toward `fov` by `alpha` (0..1).
-- The weapon system drives alpha; pass alpha 0 to release.
function MovementCamera:SetAim(fov: number?, alpha: number)
	self.aimFov = fov or self.config.Camera.BaseFov
	self.aimAlpha = math.clamp(alpha, 0, 1)
end

-- Scales how far the mouse turns the view (1 = normal). Used for zoomed aiming.
-- Applied to the default camera's own rotation each frame, so it doesn't depend on
-- UserInputService.MouseDeltaSensitivity.
function MovementCamera:SetLookSensitivity(scale: number)
	self.lookScale = math.max(scale, 0)
end

-- Brief field-of-view punch (degrees, peak) - heavy weapons use this on each shot.
function MovementCamera:FovPunch(degrees: number)
	self.fovSpring:Kick(degrees)
end

function MovementCamera:Recoil(pitchDegrees: number, yawDegrees: number?)
	self.pitchSpring:Kick(pitchDegrees)
	if yawDegrees and yawDegrees ~= 0 then
		self.yawSpring:Kick(yawDegrees)
	end
end

function MovementCamera:Detach()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	if self.humanoid and self.humanoid.Parent then
		self.humanoid.CameraOffset = Vector3.zero
	end
	self.controller = nil
	self.humanoid = nil
	self.tilt = 0
	self.drop = 0
	self.aimAlpha = 0
	self.lookScale = 1
	self.pitchSpring:Reset()
	self.fovSpring:Reset()
	self.yawSpring:Reset()
end

-- Turn the on-foot camera effects off/on (e.g. while another camera, like the mech's, drives).
function MovementCamera:SetEnabled(enabled: boolean)
	if self.enabled == enabled then
		return
	end
	if not enabled then
		self:_restore() -- take our offset back out before handing the camera over
	end
	self.enabled = enabled
	self._preLook = nil -- (don't scale a turn made by the other camera)
end

function MovementCamera:_restore()
	local camera = Workspace.CurrentCamera
	if not camera or not self.enabled then
		return
	end
	-- Only undo our offset if nobody else has overwritten the camera since we applied it.
	if self._lastResult and camera.CFrame:FuzzyEq(self._lastResult, 1e-4) then
		camera.CFrame = camera.CFrame * self._applied:Inverse()
	end
	self._lastResult = nil
	-- Remember where the view points before the default camera turns it this frame.
	self._preLook = if self.lookScale ~= 1 then camera.CFrame.LookVector else nil
end

local function yawPitch(look: Vector3): (number, number)
	return math.atan2(-look.X, -look.Z), math.asin(math.clamp(look.Y, -1, 1))
end

-- The default camera keeps its rotation in Camera.CFrame, so scaling the turn it just
-- made (and writing it back) scales mouse sensitivity for the next frame too.
function MovementCamera:_scaleLook(camera: Camera)
	local before = self._preLook
	self._preLook = nil
	if not before or self.lookScale == 1 then
		return
	end
	local yaw0, pitch0 = yawPitch(before)
	local yaw1, pitch1 = yawPitch(camera.CFrame.LookVector)
	local deltaYaw = (yaw1 - yaw0 + math.pi) % (2 * math.pi) - math.pi
	local yaw = yaw0 + deltaYaw * self.lookScale
	local pitch = math.clamp(pitch0 + (pitch1 - pitch0) * self.lookScale, math.rad(-80), math.rad(80))

	-- Rotate about the focus so third person keeps orbiting the character.
	local focus = camera.Focus.Position
	local distance = (camera.CFrame.Position - focus).Magnitude
	camera.CFrame = CFrame.new(focus) * CFrame.fromEulerAnglesYXZ(pitch, yaw, 0) * CFrame.new(0, 0, distance)
end

function MovementCamera:_apply(dt: number)
	local camera = Workspace.CurrentCamera
	if not camera or not self.enabled then
		return
	end
	local C = self.config.Camera
	local controller = self.controller

	self:_scaleLook(camera)

	self.pitchSpring:Update(dt)
	self.fovSpring:Update(dt)
	self.yawSpring:Update(dt)

	local targetFov = C.BaseFov
	local targetTilt = 0
	local targetDrop = 0

	if controller then
		local speed = controller:GetSpeed()
		local t = math.clamp((speed - C.FovStartSpeed) / (C.FovFullSpeed - C.FovStartSpeed), 0, 1)
		t = 1 - (1 - t) * (1 - t) -- ease-out
		targetFov = C.BaseFov + (C.MaxFov - C.BaseFov) * t

		local input = controller.lastInput
		local strafe = if input then input.rawMove.X else 0
		targetTilt = -strafe * C.StrafeTilt -- positive roll = lean left
		if controller.stateName == "Sliding" then
			targetTilt += C.SlideTilt
			targetDrop = C.SlideDrop
		elseif controller.stateName == "WallRunning" then
			targetTilt = (controller.wallSide or 0) * (C.WallRunTilt or 0) -- lean away from the wall
		end
	end

	self.fov = Physics.ExpLerp(self.fov, targetFov, C.FovSmoothing, dt)
	self.tilt = Physics.ExpLerp(self.tilt, targetTilt, C.TiltSmoothing, dt)
	self.drop = Physics.ExpLerp(self.drop, targetDrop, C.DropSmoothing, dt)

	local humanoid = self.humanoid
	if humanoid and humanoid.Parent then
		humanoid.CameraOffset = Vector3.new(0, -self.drop, 0)
	end

	-- Aim zoom overrides the speed FOV in proportion to how far you're aimed in.
	local fov = self.fov + (self.aimFov - self.fov) * self.aimAlpha
	camera.FieldOfView = math.clamp(fov + self.fovSpring.position, 1, 120)

	local offset = CFrame.Angles(
		math.rad(self.pitchSpring.position),
		math.rad(self.yawSpring.position),
		math.rad(self.tilt)
	)
	camera.CFrame = camera.CFrame * offset
	self._applied = offset
	self._lastResult = camera.CFrame
end

function MovementCamera:Destroy()
	self:Detach()
	RunService:UnbindFromRenderStep(BIND_RESTORE)
	RunService:UnbindFromRenderStep(BIND_APPLY)
	local camera = Workspace.CurrentCamera
	if camera then
		camera.FieldOfView = self.config.Camera.BaseFov
	end
end

return MovementCamera
