--[[
	ViewmodelController
	Type:     ModuleScript
	Location: ReplicatedStorage > Viewmodel > ViewmodelController

	First-person hands + held item. Local only (parented to the Camera, never
	replicated). All motion is procedural and driven by the MovementController, so
	the hands react to exactly what the movement system is doing:

	  hold pose (item)  +  state pose (sprint/slide/crouch/dash)
	  + walk bob + idle breathing + look sway + air lag + strafe lean
	  + spring kicks (jump/land/dash/slide/recoil) + draw animation
	  + animation layers set by gameplay code (e.g. the reload tilt)

	Items can contain sub-Models ("groups", e.g. Slide, Magazine, Flash) that gameplay
	code animates independently with SetGroupOffset / SetGroupVisible. Items that set
	`LeftHand` (a CFrame in item space) get a left arm, animatable as group "LeftArm".

	The final hand CFrame is relative to the camera after MovementCamera has applied
	its kicks/tilt, so camera roll during slides tilts the hands with it.

	API
	  ViewmodelController.new(config)
	  :Attach(movementController, character, item?)  -- per character
	  :Equip(item?)                                  -- swap items, replays the item's draw animation
	  :SetLayer(name, position?, rotation?)          -- additive hand offset (studs / degrees, camera axes); nil clears
	  :SetGroupOffset(group, cframe?)                -- move a group in item space; nil = rest pose
	  :SetGroupVisible(group, visible)
	  :Kick(position, rotation)                      -- spring impulse peaking at these values
	  :SetAim(alpha)                                 -- 0..1 blend to the item's Aim.Hold (aim down sights)
	  :SetHidden(hidden)                             -- hide the viewmodel (e.g. behind a scope overlay)
	  :GetMuzzleCFrame(): CFrame?                    -- world CFrame of the item's "Muzzle" part, if visible
	  :Detach()
	  :Destroy()
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Builder = require(script.Parent.ViewmodelBuilder)
local Spring = require(script.Parent.Spring)

local BIND_NAME = "Viewmodel_Render"
-- After the default camera (Camera.Value) and MovementCamera's offsets (Camera.Value + 1).
local BIND_PRIORITY = Enum.RenderPriority.Camera.Value + 2

local TAU = math.pi * 2
local IDENTITY = CFrame.identity

local function expLerp(current, target, sharpness: number, dt: number)
	return target + (current - target) * math.exp(-sharpness * dt)
end

local function anglesDeg(v: Vector3): CFrame
	return CFrame.Angles(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
end

local function scaled(cf: CFrame, scale: number): CFrame
	return CFrame.new(cf.Position * scale) * cf.Rotation
end

-- Name of the sub-Model directly under `itemModel` that contains `part`, if any.
local function groupOf(part: Instance, itemModel: Instance): string?
	local node = part.Parent
	local group = nil
	while node and node ~= itemModel do
		if node:IsA("Model") then
			group = node.Name
		end
		node = node.Parent
	end
	return group
end

local ViewmodelController = {}
ViewmodelController.__index = ViewmodelController

function ViewmodelController.new(config)
	local self = setmetatable({}, ViewmodelController)
	self.config = config
	self.movement = nil
	self.character = nil
	self.item = nil

	self.model = nil
	self.parts = {}
	self.entries = {}
	self.cframes = {}
	self.muzzlePart = nil
	self.visible = false
	self._connections = {}

	self.layers = {}
	self.groupOffsets = {}
	self.aimAlpha = 0
	self.hidden = false

	local S = config.Spring
	self.kickPosition = Spring.new(S.Stiffness, S.Damping)
	self.kickRotation = Spring.new(S.Stiffness, S.Damping)
	self.sway = Spring.new(config.Sway.Stiffness, config.Sway.Damping)

	self:_resetMotion()

	RunService:BindToRenderStep(BIND_NAME, BIND_PRIORITY, function(dt)
		self:_render(dt)
	end)
	return self
end

function ViewmodelController:_resetMotion()
	self.time = 0
	self.bobPhase = 0
	self.bobAmount = 0
	self.posePosition = Vector3.zero
	self.poseRotation = Vector3.zero
	self.airOffset = 0
	self.strafe = 0
	self.forward = 0
	self.equipTime = 0
	self.lastCameraCFrame = nil
	self.kickPosition:Reset()
	self.kickRotation:Reset()
	self.sway:Reset()
	table.clear(self.layers)
	table.clear(self.groupOffsets)
	self.aimAlpha = 0
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------
function ViewmodelController:Attach(movement, character: Model, item)
	self:Detach()
	self.movement = movement
	self.character = character

	local K = self.config.Kicks
	local function connect(signal, handler)
		table.insert(self._connections, signal:Connect(handler))
	end
	connect(movement.Jumped, function()
		self:Kick(K.JumpPosition, K.JumpRotation)
	end)
	connect(movement.Landed, function(impact)
		local strength = math.clamp(impact / K.LandFullImpact, 0, 1)
		if strength > 0.05 then
			self:Kick(K.LandPosition * strength, K.LandRotation * strength)
		end
	end)
	connect(movement.DashStarted, function()
		self:Kick(K.DashPosition, K.DashRotation)
	end)
	connect(movement.SlideStarted, function()
		self:Kick(K.SlidePosition, K.SlideRotation)
	end)

	self:Equip(item)
end

function ViewmodelController:Equip(item)
	self:_destroyModel()
	self.item = item
	self:_resetMotion()
	if not item then
		return
	end

	local scale = self.config.Scale
	local model = Instance.new("Model")
	model.Name = "Viewmodel"

	local arms = Builder.BuildArms(self.character, self.config)
	arms.Parent = model
	local itemModel = item.Build()
	itemModel.Parent = model

	--[[
		Each entry knows how to place its part relative to the hand:
		  arms parts:          hand space, static
		  ungrouped item part: Grip * rest, static
		  grouped item part:   Grip * groupOffset * rest, recomputed per frame
	]]
	local parts, entries, cframes = {}, {}, {}
	local function add(part: BasePart, rest: CFrame, inItem: boolean, forcedGroup: string?)
		local group = forcedGroup or (if inItem then groupOf(part, itemModel) else nil)
		local entry = {
			part = part,
			rest = rest,
			group = group,
			static = if group then nil else scaled(if inItem then item.Grip * rest else rest, scale),
			transparency = part.Transparency,
		}
		part.Size *= scale
		table.insert(parts, part)
		table.insert(entries, entry)
		table.insert(cframes, IDENTITY)
		if part.Name == "Muzzle" then
			self.muzzlePart = part
		end
	end
	for _, descendant in arms:GetDescendants() do
		if descendant:IsA("BasePart") then
			add(descendant, descendant.CFrame, false)
		end
	end
	for _, descendant in itemModel:GetDescendants() do
		if descendant:IsA("BasePart") then
			add(descendant, descendant.CFrame, true)
		end
	end

	-- Two-handed items: a left arm gripping the item at item.LeftHand (item space).
	-- It's an item group ("LeftArm"), so it follows the item and can be animated
	-- (e.g. reaching for the magazine during a reload).
	if item.LeftHand then
		local leftArm = Builder.BuildArm(self.character, self.config, "Left")
		leftArm.Parent = model
		for _, descendant in leftArm:GetDescendants() do
			if descendant:IsA("BasePart") then
				add(descendant, item.LeftHand * descendant.CFrame, true, "LeftArm")
			end
		end
	end

	self.model = model
	self.parts = parts
	self.entries = entries
	self.cframes = cframes
	self.visible = false

	-- Groups flagged HiddenByDefault (e.g. muzzle flash) start invisible.
	for _, child in itemModel:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("HiddenByDefault") then
			self:SetGroupVisible(child.Name, false)
		end
	end
end

function ViewmodelController:Detach()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	self:_destroyModel()
	self.movement = nil
	self.character = nil
	self.item = nil
end

function ViewmodelController:_destroyModel()
	if self.model then
		self.model:Destroy()
	end
	self.model = nil
	self.parts = {}
	self.entries = {}
	self.cframes = {}
	self.muzzlePart = nil
	self.visible = false
end

function ViewmodelController:Destroy()
	self:Detach()
	RunService:UnbindFromRenderStep(BIND_NAME)
end

--------------------------------------------------------------------------------
-- Gameplay hooks
--------------------------------------------------------------------------------
function ViewmodelController:SetLayer(name: string, position: Vector3?, rotation: Vector3?)
	if not position and not rotation then
		self.layers[name] = nil
		return
	end
	self.layers[name] = { position = position or Vector3.zero, rotation = rotation or Vector3.zero }
end

function ViewmodelController:SetGroupOffset(group: string, cframe: CFrame?)
	self.groupOffsets[group] = cframe
end

function ViewmodelController:SetGroupVisible(group: string, visible: boolean)
	for _, entry in self.entries do
		if entry.group == group then
			entry.part.Transparency = if visible then entry.transparency else 1
			local light = entry.part:FindFirstChildWhichIsA("Light")
			if light then
				light.Enabled = visible
			end
		end
	end
end

function ViewmodelController:SetHidden(hidden: boolean)
	self.hidden = hidden
end

function ViewmodelController:SetAim(alpha: number)
	self.aimAlpha = math.clamp(alpha, 0, 1)
end

function ViewmodelController:Kick(position: Vector3, rotation: Vector3)
	self.kickPosition:Kick(position)
	self.kickRotation:Kick(rotation)
end

function ViewmodelController:GetMuzzleCFrame(): CFrame?
	if self.visible and self.muzzlePart then
		return self.muzzlePart.CFrame
	end
	return nil
end

--------------------------------------------------------------------------------
-- Per-frame
--------------------------------------------------------------------------------
function ViewmodelController:_setVisible(visible: boolean, camera: Camera)
	if visible == self.visible then
		return
	end
	self.visible = visible
	self.model.Parent = if visible then camera else nil
	if visible then
		self.lastCameraCFrame = nil -- don't turn the time hidden into a huge sway
	end
end

function ViewmodelController:_render(dt: number)
	local model = self.model
	local movement = self.movement
	local camera = Workspace.CurrentCamera
	if not model or not movement or not camera then
		return
	end

	local C = self.config
	-- First person = the camera sits on its own focus point (zoom ~0.5 studs). This is the
	-- same test Roblox uses to hide your body, and unlike the Head part it isn't moved
	-- around by the character's run animation.
	local firstPerson = (camera.CFrame.Position - camera.Focus.Position).Magnitude <= C.FirstPersonDistance
	self:_setVisible(C.Enabled and firstPerson and not self.hidden, camera)
	if not self.visible then
		return
	end

	dt = math.min(dt, 0.1)
	self.time += dt
	self.equipTime += dt

	local item = self.item
	local motion = item.Motion
	local movementConfig = movement.config
	local sprintSpeed = movementConfig.Ground.SprintSpeed
	local cameraCFrame = camera.CFrame
	local state = movement.stateName
	local speed = movement:GetSpeed()

	-- LOOK SWAY: hands lag behind camera rotation.
	if self.lastCameraCFrame then
		local pitch, yaw = self.lastCameraCFrame:ToObjectSpace(cameraCFrame):ToEulerAnglesYXZ()
		if math.abs(pitch) < 0.5 and math.abs(yaw) < 0.5 then -- ignore snaps (respawn/teleport)
			local strength = C.Sway.Strength * motion.Sway
			local p, y = math.deg(pitch), math.deg(yaw)
			self.sway:Impulse(Vector3.new(-p, -y, -y * C.Sway.RollFactor) * strength)
		end
	end
	self.lastCameraCFrame = cameraCFrame
	self.sway:Update(dt)
	self.sway:Clamp(C.Sway.MaxAngle)
	self.kickPosition:Update(dt)
	self.kickRotation:Update(dt)

	-- WALK BOB
	local B = C.Bob
	local walking = movement.grounded and (state == "Grounded" or state == "Sprinting" or state == "Crouching")
	local bobTarget = 0
	if walking then
		local multiplier = if state == "Sprinting"
			then B.SprintMultiplier
			elseif state == "Crouching" then B.CrouchMultiplier
			else 1
		bobTarget = math.clamp(speed / sprintSpeed, 0, 1.25) * multiplier
		self.bobPhase = (self.bobPhase + speed * dt * TAU / B.StudsPerCycle) % TAU
	end
	self.bobAmount = expLerp(self.bobAmount, bobTarget, B.Smoothing, dt)
	local bob = self.bobAmount * motion.Bob
	local phase = self.bobPhase
	local bobPosition = Vector3.new(math.sin(phase) * B.AmountX, -math.cos(2 * phase) * B.AmountY, 0) * bob
	local bobRotation = Vector3.new(0, 0, math.sin(phase) * B.Roll * bob)

	-- IDLE BREATHING (fades out while moving)
	local idle = Vector3.new(
		0,
		math.sin(self.time * C.Idle.BreathRate) * C.Idle.BreathAmount * math.max(0, 1 - self.bobAmount),
		0
	)

	-- STATE POSE
	local pose = C.Poses[state]
	local targetPosePosition = if pose then pose.Position else Vector3.zero
	local targetPoseRotation = if pose then pose.Rotation else Vector3.zero
	self.posePosition = expLerp(self.posePosition, targetPosePosition, C.PoseSmoothing, dt)
	self.poseRotation = expLerp(self.poseRotation, targetPoseRotation, C.PoseSmoothing, dt)

	-- AIR: rising -> hands drop, falling -> hands lift.
	local A = C.Air
	local airTarget = 0
	if not movement.grounded then
		airTarget = math.clamp(-movement.vy * A.VelocityFactor, -A.MaxOffset, A.MaxOffset)
	end
	self.airOffset = expLerp(self.airOffset, airTarget, A.Smoothing, dt)

	-- STRAFE LEAN / FORWARD PULL (velocity relative to where you're looking)
	local St = C.Strafe
	local right = Vector3.new(cameraCFrame.RightVector.X, 0, cameraCFrame.RightVector.Z)
	local look = Vector3.new(cameraCFrame.LookVector.X, 0, cameraCFrame.LookVector.Z)
	local velocity = movement.velocity
	local lateral, forward = 0, 0
	if right.Magnitude > 1e-3 and look.Magnitude > 1e-3 then
		lateral = math.clamp(velocity:Dot(right.Unit) / sprintSpeed, -1.5, 1.5)
		forward = math.clamp(velocity:Dot(look.Unit) / sprintSpeed, -1.5, 1.5)
	end
	self.strafe = expLerp(self.strafe, lateral, St.Smoothing, dt)
	self.forward = expLerp(self.forward, forward, St.Smoothing, dt)

	-- DRAW ANIMATION (ease-out cubic). Items may define their own.
	local E = item.Equip or C.Equip
	local t = math.clamp(self.equipTime / E.Duration, 0, 1)
	local remaining = (1 - t) ^ 3
	local equipPosition = E.Offset * remaining
	local equipRotation = E.Rotation * remaining

	-- GAMEPLAY LAYERS (reload tilt etc.)
	local layerPosition, layerRotation = Vector3.zero, Vector3.zero
	for _, layer in self.layers do
		layerPosition += layer.position
		layerRotation += layer.rotation
	end

	-- AIM: while aiming down sights, movement motion is mostly suppressed (steady sight)
	-- and the hold pose blends to the item's Aim.Hold.
	local aim = if item.Aim then self.aimAlpha else 0
	local steady = 1 - aim * C.Aim.MotionReduction
	local kickScale = 1 - aim * C.Aim.KickReduction

	-- COMBINE
	local swayRotation = self.sway.position * steady
	local swayPosition = Vector3.new(-swayRotation.Y, swayRotation.X, 0) * C.Sway.PositionFactor

	local motionPosition = self.posePosition
		+ bobPosition
		+ idle
		+ Vector3.new(-self.strafe * St.Shift, self.airOffset, math.max(self.forward, 0) * St.PullBack)
	local motionRotation = self.poseRotation + bobRotation + Vector3.new(0, 0, -self.strafe * St.Roll)

	local position = motionPosition * steady
		+ self.kickPosition.position * kickScale
		+ swayPosition
		+ equipPosition
		+ layerPosition
	local rotation = motionRotation * steady
		+ self.kickRotation.position * kickScale
		+ swayRotation
		+ equipRotation
		+ layerRotation

	-- Offsets rotate about the hand (pivot), in camera axes. Everything is authored at
	-- scale 1; scaling the hand position (and the parts, at build time) keeps the image identical.
	local scale = C.Scale
	local hold = item.Hold
	if aim > 0 then
		local eased = aim * aim * (3 - 2 * aim)
		hold = hold:Lerp(item.Aim.Hold, eased)
	end
	local hand = CFrame.new((hold.Position + position) * scale) * anglesDeg(rotation) * hold.Rotation

	-- Keep on-screen size constant as FOV changes with speed.
	if C.CompensateFov then
		local baseFov = movementConfig.Camera.BaseFov
		local k = math.tan(math.rad(baseFov) / 2) / math.tan(math.rad(camera.FieldOfView) / 2)
		local p = hand.Position
		hand = CFrame.new(p.X, p.Y, p.Z * k) * hand.Rotation
	end

	local world = cameraCFrame * hand
	local grip = item.Grip
	local groupOffsets = self.groupOffsets
	local cframes = self.cframes
	for i, entry in self.entries do
		local handSpace = entry.static
		if not handSpace then
			handSpace = scaled(grip * (groupOffsets[entry.group] or IDENTITY) * entry.rest, scale)
		end
		cframes[i] = world * handSpace
	end
	Workspace:BulkMoveTo(self.parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

return ViewmodelController
