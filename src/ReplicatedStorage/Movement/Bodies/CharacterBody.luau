--[[
	CharacterBody
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Bodies > CharacterBody

	Body adapter for an R15 Humanoid character. Implements the body interface
	documented in MovementController.

	APPROACH: keep the Humanoid (grounding, step-up, slopes, moving platforms,
	animation states, replication) but own horizontal velocity completely. Every
	frame we write AssemblyLinearVelocity AND set Humanoid:Move(dir) + WalkSpeed to
	exactly the same velocity, so the Humanoid's internal controller agrees with us
	instead of fighting us.
]]

local Workspace = game:GetService("Workspace")

local Physics = require(script.Parent.Parent.Core.MovementPhysics)

local ZERO = Vector3.zero
local UP = Vector3.yAxis

-- A single-frame position change larger than this is a teleport, not movement.
local TELEPORT_DISTANCE = 30

local HST = Enum.HumanoidStateType
local NATIVE_STATES = {
	[HST.Climbing] = true,
	[HST.Seated] = true,
	[HST.Swimming] = true,
	[HST.PlatformStanding] = true,
	[HST.Physics] = true,
	[HST.Ragdoll] = true,
	[HST.FallingDown] = true,
	[HST.GettingUp] = true,
	[HST.Dead] = true,
}

-- Client-only; fetched lazily because this module is also required on the server.
local userGameSettings = nil
local function getUserGameSettings()
	if not userGameSettings then
		userGameSettings = UserSettings():GetService("UserGameSettings")
	end
	return userGameSettings
end

local CharacterBody = {}
CharacterBody.__index = CharacterBody

-- Also called from the server (MovementServer) so the authoritative copy matches.
function CharacterBody.ApplyPhysicalProperties(character: Model, config)
	if not config.Collision.ZeroFrictionCharacter then
		return nil
	end
	local function apply(part: Instance)
		if part:IsA("BasePart") then
			local current = part.CurrentPhysicalProperties
			-- Zero friction (weight 100 so it wins against any surface), no bounce.
			part.CustomPhysicalProperties = PhysicalProperties.new(current.Density, 0, 0, 100, 100)
		end
	end
	for _, descendant in character:GetDescendants() do
		apply(descendant)
	end
	return character.DescendantAdded:Connect(apply)
end

-- `extraIgnore`: more instances the body's probes should ignore (e.g. a pilot sitting in a mech).
function CharacterBody.new(character: Model, config, extraIgnore: { Instance }?)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	assert(humanoid, "CharacterBody: character has no Humanoid")
	local root = humanoid.RootPart or character:FindFirstChild("HumanoidRootPart")
	assert(root and root:IsA("BasePart"), "CharacterBody: character has no HumanoidRootPart")

	local self = setmetatable({}, CharacterBody)
	self.character = character
	self.humanoid = humanoid
	self.root = root
	self.config = config
	self._connections = {}

	-- Original Humanoid values, restored on Destroy.
	self._original = {
		WalkSpeed = humanoid.WalkSpeed,
		AutoRotate = humanoid.AutoRotate,
		HipHeight = humanoid.HipHeight,
		UseJumpPower = humanoid.UseJumpPower,
		JumpPower = humanoid.JumpPower,
		MaxSlopeAngle = humanoid.MaxSlopeAngle,
	}

	self.standHipHeight = humanoid.HipHeight
	self._writtenHip = humanoid.HipHeight
	self.wantCrouch = false
	self.walkableCos = math.cos(math.rad(config.Ground.MaxSlopeAngle))

	-- Height of the top of the head above the root centre (constant: HipHeight moves them together).
	local head = character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		self.headTop = (head.Position.Y + head.Size.Y / 2) - root.Position.Y
	else
		self.headTop = root.Size.Y / 2 + 3
	end

	self:_recomputeCrouchHeights()

	-- Raycast setup
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = { character }
	for _, instance in extraIgnore or {} do
		table.insert(ignore, instance)
	end
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	params.CollisionGroup = root.CollisionGroup
	self.params = params

	self._probe = {
		grounded = false,
		normal = UP,
		floorVelocity = ZERO,
		part = nil,
		material = Enum.Material.Air,
	}
	self._canStandCache = nil

	-- Position history for measured velocity (see BeginFrame).
	self._clock = 0
	self._samples = {}
	self.measuredVelocity = root.AssemblyLinearVelocity

	-- Humanoid configuration
	humanoid:SetStateEnabled(HST.FallingDown, false)
	humanoid:SetStateEnabled(HST.Ragdoll, false)
	if not config.Character.AllowClimbing then
		humanoid:SetStateEnabled(HST.Climbing, false)
	end
	humanoid.MaxSlopeAngle = config.Ground.MaxSlopeAngle
	humanoid.AutoRotate = true -- Face() switches this per frame as needed.
	humanoid.UseJumpPower = true
	humanoid.JumpPower = config.Jump.Velocity

	local frictionConnection = CharacterBody.ApplyPhysicalProperties(character, config)
	if frictionConnection then
		table.insert(self._connections, frictionConnection)
	end

	-- Respect external HipHeight changes (avatar scaling, HumanoidDescription reloads).
	table.insert(
		self._connections,
		humanoid:GetPropertyChangedSignal("HipHeight"):Connect(function()
			if math.abs(humanoid.HipHeight - self._writtenHip) > 1e-3 then
				self.standHipHeight = humanoid.HipHeight
				self._writtenHip = humanoid.HipHeight
				self:_recomputeCrouchHeights()
			end
		end)
	)

	return self
end

function CharacterBody:_recomputeCrouchHeights()
	local C = self.config.Crouch
	self.crouchHipHeight = math.max(0.25, self.standHipHeight - C.HeightReduction)
	-- Distance from root centre to the floor when standing.
	self.groundDistance = self.standHipHeight + self.root.Size.Y / 2
end

--------------------------------------------------------------------------------
-- Status
--------------------------------------------------------------------------------
function CharacterBody:IsAlive(): boolean
	return self.humanoid.Parent ~= nil and self.root.Parent ~= nil and self.humanoid.Health > 0
end

function CharacterBody:IsControllable(): boolean
	local humanoid = self.humanoid
	if humanoid.Health <= 0 or self.root.Anchored or humanoid.SeatPart ~= nil then
		return false
	end
	return not NATIVE_STATES[humanoid:GetState()]
end

--[[
	Called once per frame before anything reads the body.
	Measures real velocity from how far the root actually moved. On the ground the
	Humanoid can move the root without AssemblyLinearVelocity reflecting it, so the
	velocity property is not trustworthy as "what really happened". Positions are
	sampled over a short window because physics runs at a fixed 240 Hz, so a single
	frame's delta is jittery at high FPS.
]]
function CharacterBody:BeginFrame(dt: number)
	self._canStandCache = nil

	local K = self.config.Collision
	self._clock += dt
	local now = self._clock
	local position = self.root.Position
	local samples = self._samples

	local last = samples[#samples]
	if last and (position - last.p).Magnitude > TELEPORT_DISTANCE then
		-- Teleported (respawn point, PivotTo, rubberband): don't read that as speed.
		table.clear(samples)
	end

	table.insert(samples, { t = now, p = position })
	-- Keep the oldest sample at least MeasureWindow old.
	while #samples > 2 and now - samples[2].t >= K.MeasureWindow do
		table.remove(samples, 1)
	end

	local first = samples[1]
	local span = now - first.t
	if span > 1e-4 then
		self.measuredVelocity = (position - first.p) / span
	end
end

-- Raw physics velocity. Reliable for vertical motion; use GetMeasuredVelocity for "how fast am I really going".
function CharacterBody:GetVelocity(): Vector3
	return self.root.AssemblyLinearVelocity
end

-- World velocity measured from actual position change (see BeginFrame).
function CharacterBody:GetMeasuredVelocity(): Vector3
	return self.measuredVelocity
end

function CharacterBody:GetGravity(): number
	return Workspace.Gravity
end

function CharacterBody:IsCrouched(): boolean
	return self.humanoid.HipHeight < self.standHipHeight - 0.05
end

--------------------------------------------------------------------------------
-- Sensing
--------------------------------------------------------------------------------
function CharacterBody:ProbeGround(wasGrounded: boolean, suppressed: boolean)
	local probe = self._probe
	probe.grounded = false
	probe.normal = UP
	probe.floorVelocity = ZERO
	probe.part = nil
	probe.material = Enum.Material.Air

	if suppressed then
		return probe
	end

	local K = self.config.Collision
	local origin = self.root.Position
	-- Always reach to standing-feet depth (+ tolerance) so the crouch transition never reads as airborne.
	local reach = self.groundDistance + (if wasGrounded then K.GroundSnapDistance else K.GroundProbeTolerance)

	local result = Workspace:Raycast(origin, Vector3.new(0, -reach, 0), self.params)
	if not result then
		local r = K.GroundProbeRadius
		result = Workspace:Spherecast(origin, r, Vector3.new(0, -(reach - r), 0), self.params)
	end

	if not result then
		-- Very thin ledges: trust the Humanoid if it says it's standing on something.
		if self.humanoid.FloorMaterial ~= Enum.Material.Air and self.root.AssemblyLinearVelocity.Y <= 1 then
			probe.grounded = true
			probe.material = self.humanoid.FloorMaterial
		end
		return probe
	end

	if result.Normal.Y < self.walkableCos then
		return probe -- Too steep: that's a wall, not a floor.
	end

	local part = result.Instance
	probe.grounded = true
	probe.normal = result.Normal
	probe.part = part
	probe.material = result.Material
	if part:IsA("BasePart") then
		probe.floorVelocity = part:GetVelocityAtPosition(result.Position)
	end
	return probe
end

function CharacterBody:GetPosition(): Vector3
	return self.root.Position
end

-- Wall beside the body: a ray from the root sideways, out to the body's half-width
-- (WallProbeRadius) plus `distance`. Used for wall running.
function CharacterBody:ProbeWall(direction: Vector3, distance: number): RaycastResult?
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 then
		return nil
	end
	local reach = self.config.Collision.WallProbeRadius + distance
	return Workspace:Raycast(self.root.Position, flat.Unit * reach, self.params)
end

-- How far the body can travel along `direction` before a sphere of `radius` around the
-- root hits something solid (blink dashes use this so you can't teleport through walls).
function CharacterBody:SweepClearance(direction: Vector3, distance: number, radius: number): number
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 or distance <= 0 then
		return 0
	end
	local result = Workspace:Spherecast(self.root.Position, radius, flat.Unit * distance, self.params)
	if result then
		return math.max(0, result.Distance - 0.5)
	end
	return distance
end

-- Moves the body instantly, keeping its rotation (and velocity).
function CharacterBody:Teleport(position: Vector3)
	local root = self.root
	root.CFrame = CFrame.new(position) * root.CFrame.Rotation
	table.clear(self._samples) -- don't read the jump as speed
end

-- Height of the feet above whatever is below, or math.huge if nothing within maxDistance.
function CharacterBody:HeightAboveGround(maxDistance: number): number
	local feet = self.humanoid.HipHeight + self.root.Size.Y / 2
	local result = Workspace:Raycast(self.root.Position, Vector3.new(0, -(feet + maxDistance), 0), self.params)
	if not result then
		return math.huge
	end
	return math.max(0, result.Distance - feet)
end

-- Removes the component of planar velocity that would drive into walls, so you slide along them.
function CharacterBody:ClipVelocity(v: Vector3, dt: number): Vector3
	local K = self.config.Collision
	local r = K.WallProbeRadius
	local rootPos = self.root.Position

	-- Upper probe at the root centre; lower probe just above step height (if it's below the root).
	local currentGroundDistance = self.humanoid.HipHeight + self.root.Size.Y / 2
	local lowerY = -currentGroundDistance + K.StepHeight + r
	local origins = { rootPos }
	if lowerY < -0.25 then
		table.insert(origins, rootPos + Vector3.new(0, lowerY, 0))
	end

	for _ = 1, K.WallClipIterations do
		local speed = v.Magnitude
		if speed < 1e-3 then
			break
		end
		local direction = v / speed * (speed * dt + K.WallProbeSkin)

		local closest = nil
		for _, origin in origins do
			local hit = Workspace:Spherecast(origin, r, direction, self.params)
			if hit and hit.Normal.Y < self.walkableCos and (not closest or hit.Distance < closest.Distance) then
				closest = hit
			end
		end
		if not closest then
			break
		end

		local clipped = Physics.ClipPlanar(v, closest.Normal)
		if (clipped - v).Magnitude < 1e-4 then
			break
		end
		v = clipped
	end
	return v
end

--[[
	Is something solid right next to the body in `direction`? Used to confirm the blocked
	check: a slow measured speed only counts as "blocked" if there's an obstacle to blame.
	Casts a thin box covering the body from just above the feet to the top of the head.
	The box footprint is smaller than the body, so it never starts inside the obstacle
	we're pressed against (shapecasts ignore initial overlaps).
]]
function CharacterBody:IsObstructed(direction: Vector3): boolean
	local K = self.config.Collision
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 then
		return false
	end
	flat = flat.Unit

	local root = self.root
	local bottom = -(self.humanoid.HipHeight + root.Size.Y / 2) + K.ObstructionFloorClearance
	local top = self.headTop
	local height = top - bottom
	if height < 0.2 then
		return false
	end

	local center = root.Position + Vector3.new(0, (top + bottom) / 2, 0)
	local footprint = K.ObstructionFootprint
	local hit = Workspace:Blockcast(
		CFrame.lookAt(center, center + flat),
		Vector3.new(footprint, height, footprint),
		flat * K.ObstructionProbeDistance,
		self.params
	)
	-- A walkable slope ahead isn't an obstacle; the Humanoid walks up it.
	return hit ~= nil and hit.Normal.Y < self.walkableCos
end

function CharacterBody:CanStand(): boolean
	if self._canStandCache ~= nil then
		return self._canStandCache
	end
	local result = true
	local missing = self.standHipHeight - self.humanoid.HipHeight
	if missing > 0.02 then
		local C = self.config.Crouch
		local r = C.CeilingProbeRadius
		local travel = self.headTop + missing + C.HeadClearance - r
		if travel > 0 then
			local hit = Workspace:Spherecast(self.root.Position, r, Vector3.new(0, travel, 0), self.params)
			result = hit == nil
		end
	end
	self._canStandCache = result
	return result
end

--------------------------------------------------------------------------------
-- Actuation
--------------------------------------------------------------------------------
function CharacterBody:SetCrouched(crouched: boolean)
	self.wantCrouch = crouched
end

function CharacterBody:Update(dt: number)
	local humanoid = self.humanoid
	local current = humanoid.HipHeight
	local target = if self.wantCrouch then self.crouchHipHeight else self.standHipHeight
	if target > current and not self:CanStand() then
		target = current
	end
	if math.abs(target - current) > 1e-3 then
		local new = Physics.MoveTowardsNumber(current, target, self.config.Crouch.TransitionSpeed * dt)
		self._writtenHip = new
		humanoid.HipHeight = new
	end
end

function CharacterBody:Jump(verticalVelocity: number)
	local humanoid = self.humanoid
	humanoid.JumpPower = verticalVelocity
	-- Plays the jump animation and puts the Humanoid in the right state.
	humanoid:ChangeState(HST.Jumping)
end

function CharacterBody:ApplyMotion(worldPlanar: Vector3, verticalVelocity: number, relativePlanar: Vector3)
	self.root.AssemblyLinearVelocity = Vector3.new(worldPlanar.X, verticalVelocity, worldPlanar.Z)

	-- Make the Humanoid's own target velocity identical to ours (it is floor-relative).
	local humanoid = self.humanoid
	local speed = relativePlanar.Magnitude
	if speed > 0.05 then
		humanoid.WalkSpeed = speed
		humanoid:Move(relativePlanar / speed, false)
	else
		humanoid:Move(ZERO, false)
	end
end

function CharacterBody:Face(lookFlat: Vector3)
	local humanoid = self.humanoid
	if not self.config.Character.RotateToCamera then
		if not humanoid.AutoRotate then
			humanoid.AutoRotate = true
		end
		return
	end

	-- First person / shift-lock: the camera module sets RotationType to CameraRelative and
	-- the Humanoid turns the character toward the camera itself (smooth, no CFrame writes).
	if getUserGameSettings().RotationType == Enum.RotationType.CameraRelative then
		if not humanoid.AutoRotate then
			humanoid.AutoRotate = true
		end
		return
	end

	-- Third person: face the camera manually.
	if humanoid.AutoRotate then
		humanoid.AutoRotate = false
	end
	if lookFlat.Magnitude < 0.5 then
		return
	end
	local root = self.root
	local position = root.Position
	local current = root.CFrame.LookVector
	if Vector3.new(current.X, 0, current.Z).Unit:Dot(lookFlat) > 0.99999 then
		return -- Already facing; avoid redundant CFrame writes.
	end
	root.CFrame = CFrame.lookAt(position, position + lookFlat)
end

-- Native Humanoid control while climbing / seated / swimming.
function CharacterBody:Passthrough(input)
	local humanoid = self.humanoid
	humanoid.WalkSpeed = self.config.Ground.WalkSpeed
	humanoid.JumpPower = self.config.Jump.Velocity
	humanoid:Move(input.moveDir, false)
	humanoid.Jump = input.jumpHeld
end

function CharacterBody:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)

	local humanoid = self.humanoid
	if humanoid and humanoid.Parent then
		local original = self._original
		humanoid.WalkSpeed = original.WalkSpeed
		humanoid.AutoRotate = original.AutoRotate
		humanoid.HipHeight = self.standHipHeight
		humanoid.UseJumpPower = original.UseJumpPower
		humanoid.JumpPower = original.JumpPower
		humanoid.MaxSlopeAngle = original.MaxSlopeAngle
	end
end

return CharacterBody
