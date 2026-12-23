--[[
	MovementController
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Core > MovementController

	Body-agnostic movement state machine. It owns the velocity model and the states;
	everything that touches a specific rig (Humanoid, HipHeight, raycasts sized to
	the character) lives in a "body" adapter (see Bodies/CharacterBody). A mech only
	needs its own body adapter + config to reuse all of this.

	BODY INTERFACE (what the controller calls):
		body:IsAlive(): boolean
		body:IsControllable(): boolean              -- false while climbing/seated/swimming/etc.
		body:BeginFrame(dt)                         -- clear per-frame caches, sample position
		body:GetVelocity(): Vector3                 -- raw physics velocity (used for vertical)
		body:GetMeasuredVelocity(): Vector3         -- velocity from actual position change
		body:IsObstructed(direction): boolean       -- solid obstacle touching the body that way?
		body:GetPosition(): Vector3
		body:ProbeWall(direction, distance) -> RaycastResult?   -- wall beside the body (wall running)
		body:HeightAboveGround(maxDistance): number -- feet height, math.huge if nothing within range
		body:GetGravity(): number
		body:ProbeGround(wasGrounded, suppressed) -> { grounded, normal, floorVelocity, part, material }
		body:ClipVelocity(planarVelocity, dt): Vector3
		body:CanStand(): boolean
		body:IsCrouched(): boolean
		body:SetCrouched(boolean)
		body:Jump(verticalVelocity)
		body:ApplyMotion(worldPlanarVelocity, verticalVelocity, relativePlanarVelocity)
		body:Face(flatLookVector)
		body:Passthrough(input)                     -- hand control back to the native controller
		body:Update(dt)
		body:Teleport(position)                     -- optional: blink dashes (Dash.Mode = "Blink")
		body:SweepClearance(direction, distance, radius): number  -- optional: free distance for a blink

	INPUT SNAPSHOT (from MovementInput:Poll()):
		moveDir: Vector3       camera-relative planar direction, magnitude 0..1
		rawMove: Vector2       X = right, Y = forward
		lookFlat: Vector3      planar camera forward (unit)
		jumpHeld, jumpPressed, sprintHeld, crouchHeld, crouchPressed, dashPressed: boolean

	VELOCITY CONVENTION
		self.velocity is planar (Y = 0). While grounded it is RELATIVE to the floor
		(so moving platforms carry you); in the air it is world-space. Conversions happen
		exactly once on take-off / landing.
]]

local Core = script.Parent
local Physics = require(Core.MovementPhysics)
local Signal = require(Core.Signal)

local StatesFolder = Core.States
local States = {
	Grounded = require(StatesFolder.Grounded),
	Sprinting = require(StatesFolder.Sprinting),
	Crouching = require(StatesFolder.Crouching),
	Sliding = require(StatesFolder.Sliding),
	Airborne = require(StatesFolder.Airborne),
	Dashing = require(StatesFolder.Dashing),
	WallRunning = require(StatesFolder.WallRunning),
	Stomping = require(StatesFolder.Stomping),
}

local function noop() end

-- Internal state used while the native controller has control (ladders, seats, water, ragdoll).
States.Suspended = {
	Name = "Suspended",
	Crouched = false,
	Enter = noop,
	Exit = noop,
	Transition = function()
		return nil
	end,
	Move = noop,
}

local ZERO = Vector3.zero
local UP = Vector3.yAxis
local MAX_TRANSITIONS_PER_STEP = 4

local MovementController = {}
MovementController.__index = MovementController
MovementController.States = States

function MovementController.new(body, config)
	local self = setmetatable({}, MovementController)

	self.body = body
	self.config = config

	-- Kinematics
	self.velocity = Physics.Flatten(body:GetVelocity())
	self.vy = 0
	self.prevVy = 0
	self.gravity = body:GetGravity()

	-- Ground
	self.grounded = false
	self.groundNormal = UP
	self.floorVelocity = ZERO
	self.floorPart = nil
	self.floorMaterial = Enum.Material.Air
	self.groundTime = 0
	self.airTime = 0
	self.lastAirDuration = 0

	-- Timers
	self.clock = 0
	self.stateTime = 0
	self.jumpBuffer = 0
	self.jumpLock = 0
	self.coyote = 0
	self.lastJumpPressTime = -math.huge
	self.dashBuffer = 0
	self.dashEnergy = config.Dash.Charges -- the dash meter, in charges (fractional while refilling)
	self.dashRechargeDelay = 0
	self.dashTimer = 0
	self.wallRunCooldown = 0
	self.slideBoostCooldown = 0
	self.blockedTime = 0

	-- Counters
	self.hopChain = 0
	self.airDashesUsed = 0
	self.dash = nil

	-- Abilities
	self.jetting = false
	self.wallNormal = nil -- set while WallRunning
	self.wallSide = 0 -- -1 = wall on the left, 1 = wall on the right
	self._pendingVy = nil

	self.lastInput = nil
	self._pendingLanding = nil
	self.sprintBlocks = {} -- [reason] = true; any entry prevents sprinting (e.g. firing a gun)
	self.abilityLocks = {} -- [reason] = true; any entry: no dash, jets or stomp (e.g. EMP stun)
	self.speedMultipliers = {} -- [reason] = multiplier on ground target speed (slows)

	-- Signals (hook animations, sounds, camera, gameplay here)
	self.StateChanged = Signal.new() -- (newState, oldState)
	self.Jumped = Signal.new() -- (kind: "Ground"|"Slide"|"Coyote"|"Dash", perfectHop: boolean, hopChain: number)
	self.Landed = Signal.new() -- (impactSpeed, airTime, bhopped: boolean)
	self.DashStarted = Signal.new() -- (direction: Vector3)
	self.DashEnded = Signal.new() -- ()
	self.SlideStarted = Signal.new() -- (boosted: boolean)
	self.SlideEnded = Signal.new() -- ()
	self.JetChanged = Signal.new() -- (jetting: boolean)
	self.Stomped = Signal.new() -- (position: Vector3, impactSpeed: number) - slam landed
	self.Blinked = Signal.new() -- (from: Vector3, to: Vector3) - a blink dash teleported us

	self.stateName = "Airborne"
	self.state = States.Airborne

	return self
end

--------------------------------------------------------------------------------
-- Main step. Call once per frame from RunService.PreSimulation.
--------------------------------------------------------------------------------
function MovementController:Step(input, dt: number)
	local C = self.config
	local body = self.body
	if not body:IsAlive() then
		return
	end

	-- Real frame time for position measurement; clamped time for the simulation.
	body:BeginFrame(dt)
	dt = math.min(dt, C.Simulation.MaxDeltaTime)
	self.lastInput = input
	self.clock += dt
	self.gravity = body:GetGravity()
	self:_tickTimers(dt)

	if input.jumpPressed then
		self.jumpBuffer = C.Jump.BufferTime
		self.lastJumpPressTime = self.clock
	end
	if input.dashPressed then
		self.dashBuffer = C.Dash.BufferTime
	end

	-- Native controller has control (ladder, seat, water...)
	if not body:IsControllable() then
		if self.stateName ~= "Suspended" then
			self:SetState("Suspended", input)
		end
		body:SetCrouched(false)
		body:Update(dt)
		body:Passthrough(input)
		return
	end

	self.vy = body:GetVelocity().Y
	if self._pendingVy then
		self.vy = self._pendingVy -- a Launch / impulse this frame overrides measured vertical speed
		self._pendingVy = nil
	end

	if self.stateName == "Suspended" then
		-- Resume from whatever the native controller left us with.
		self.grounded = false
		self.velocity = Physics.Flatten(body:GetMeasuredVelocity())
		self:SetState("Airborne", input)
	end

	-- 1. Sense
	self:_updateGrounding(body:ProbeGround(self.grounded, self.jumpLock > 0))
	self:_detectBlocked(dt)

	-- 2. Transitions (a landing can resolve into a jump in the same frame -> zero friction)
	for _ = 1, MAX_TRANSITIONS_PER_STEP do
		local nextName = self.state.Transition(self, input)
		if not nextName or nextName == self.stateName then
			break
		end
		self:SetState(nextName, input)
	end

	-- 3. Integrate velocity in fixed sub-steps
	local steps = math.max(1, math.ceil(dt * C.Simulation.SubstepRate - 1e-4))
	local h = dt / steps
	local caps = C.Caps
	for _ = 1, steps do
		self.state.Move(self, input, h)
		if self.stateName ~= "Dashing" then
			self.velocity = Physics.ApplySoftCap(self.velocity, caps, h)
		end
	end
	self.velocity = Physics.ClampMagnitude(self.velocity, caps.HardCap)

	-- 4. Collide: slide along walls instead of sticking
	self.velocity = body:ClipVelocity(self.velocity, dt)

	-- 5. Vertical: glue to slopes so you don't launch off them at speed
	local vy = self.vy
	if self.grounded then
		local slopeCos = math.cos(math.rad(C.Ground.SlopeFollowMinAngle))
		if self.groundNormal.Y < slopeCos then
			vy = Physics.SlopeFollowVelocity(self.velocity, self.groundNormal) + self.floorVelocity.Y
		end
	end
	self.vy = vy
	self.prevVy = vy

	-- 6. Write to the body
	body:SetCrouched(self.state.Crouched == true)
	body:Update(dt)
	local worldPlanar = self.velocity
	if self.grounded then
		worldPlanar += Physics.Flatten(self.floorVelocity)
	end
	body:ApplyMotion(worldPlanar, vy, self.velocity)
	body:Face(input.lookFlat)

	-- Landing event is fired after transitions so listeners know whether it was a bhop.
	local landing = self._pendingLanding
	if landing then
		self._pendingLanding = nil
		self.Landed:Fire(landing.impact, landing.airTime, not self.grounded)
	end
end

--------------------------------------------------------------------------------
-- State machine
--------------------------------------------------------------------------------
function MovementController:SetState(name: string, input)
	local nextState = States[name]
	assert(nextState, "Unknown movement state: " .. tostring(name))
	local previousName = self.stateName
	self.state.Exit(self, input, name)
	self.stateName = name
	self.state = nextState
	self.stateTime = 0
	nextState.Enter(self, input, previousName)
	self.StateChanged:Fire(name, previousName)
end

-- Which grounded state should we be in right now?
function MovementController:ResolveGroundState(input, allowSlide: boolean): string
	if input.crouchHeld and self.config.Crouch.Enabled ~= false then
		if allowSlide and self:CanSlide() then
			return "Sliding"
		end
		return "Crouching"
	end
	if self.body:IsCrouched() and not self.body:CanStand() then
		return "Crouching"
	end
	if self:WantsSprint(input) then
		return "Sprinting"
	end
	return "Grounded"
end

--------------------------------------------------------------------------------
-- Queries used by states
--------------------------------------------------------------------------------
function MovementController:GetSpeed(): number
	return self.velocity.Magnitude
end

function MovementController:WantsJump(input): boolean
	return self.jumpBuffer > 0 or (self.config.Bhop.AutoHop and input.jumpHeld)
end

-- Other systems (weapons, abilities) can block sprint without touching movement code.
-- Blocking only stops Sprinting; walking, sliding, air movement and dashing are unaffected.
function MovementController:SetSprintBlocked(reason: string, blocked: boolean)
	self.sprintBlocks[reason] = if blocked then true else nil
end

function MovementController:IsSprintBlocked(): boolean
	return next(self.sprintBlocks) ~= nil
end

function MovementController:WantsSprint(input): boolean
	if not input.sprintHeld or next(self.sprintBlocks) ~= nil then
		return false
	end
	local raw = input.rawMove
	if raw.Magnitude < 0.1 then
		return false
	end
	local S = self.config.Sprint
	if S.RequiresForward then
		return raw.Unit.Y >= S.ForwardThreshold
	end
	return true
end

-- Movement abilities (dash, jets, stomp) can be locked by other systems (stuns).
function MovementController:SetAbilityLocked(reason: string, locked: boolean)
	self.abilityLocks[reason] = if locked then true else nil
	if locked then
		self:SetJetting(false)
	end
end

function MovementController:IsAbilityLocked(): boolean
	return next(self.abilityLocks) ~= nil
end

-- Slows: multiplies the ground target speed. nil / 1 removes it.
function MovementController:SetSpeedMultiplier(reason: string, multiplier: number?)
	self.speedMultipliers[reason] = if multiplier and multiplier ~= 1 then multiplier else nil
end

function MovementController:GetSpeedMultiplier(): number
	local m = 1
	for _, value in self.speedMultipliers do
		m *= value
	end
	return m
end

function MovementController:CanDash(): boolean
	local D = self.config.Dash
	if not D.Enabled or self.dashEnergy < 1 - 1e-3 or next(self.abilityLocks) ~= nil then
		return false
	end
	if not self.grounded and (not D.AllowInAir or self.airDashesUsed >= D.MaxAirDashes) then
		return false
	end
	return true
end

function MovementController:WantsDash(): boolean
	return self.dashBuffer > 0 and self:CanDash()
end

function MovementController:CanSlide(): boolean
	local S = self.config.Slide
	return S.Enabled ~= false and self.velocity.Magnitude >= S.StartSpeed
end

-- Dash meter as (current charges, max charges). Current is fractional while refilling.
function MovementController:GetDashCharges(): (number, number)
	return self.dashEnergy, self.config.Dash.Charges
end

-- Spend dash meter (dashes, jets). Refill waits RechargeDelay afterwards.
function MovementController:SpendDashEnergy(amount: number)
	self.dashEnergy = math.max(0, self.dashEnergy - amount)
	self.dashRechargeDelay = self.config.Dash.RechargeDelay or 0
end

function MovementController:SetJetting(jetting: boolean)
	if self.jetting == jetting then
		return
	end
	self.jetting = jetting
	self.JetChanged:Fire(jetting)
end

-- World-space velocity right now (floor velocity included).
function MovementController:GetWorldVelocity(): Vector3
	local planar = self.velocity
	if self.grounded then
		planar += Physics.Flatten(self.floorVelocity)
	end
	return planar + Vector3.new(0, self.vy, 0)
end

--[[
	Throws the body: sets its world velocity (planar + vertical) and puts it in the air.
	Used for ejecting, knockback, launch pads. AddImpulse adds to the current velocity.
]]
function MovementController:Launch(velocity: Vector3)
	self.velocity = Physics.Flatten(velocity)
	self.vy = velocity.Y
	self._pendingVy = velocity.Y
	self.grounded = false
	self.floorVelocity = ZERO
	self.floorPart = nil
	self.groundNormal = UP
	self.jumpLock = self.config.Jump.GroundIgnoreTime
	self.coyote = 0
	if self.stateName ~= "Airborne" and self.stateName ~= "Suspended" then
		self:SetState("Airborne", self.lastInput)
	end
	self.body:Jump(math.max(velocity.Y, 0))
end

function MovementController:AddImpulse(impulse: Vector3)
	self:Launch(self:GetWorldVelocity() + impulse)
end

--[[
	Wall running: looks for a wall beside the direction of travel that we're moving
	roughly parallel to. Returns (result, flatNormal, side) or nil.
]]
function MovementController:FindWallRunWall(input)
	local W = self.config.WallRun
	if not W.Enabled or self.wallRunCooldown > 0 then
		return nil
	end
	local v = self.velocity
	local speed = v.Magnitude
	if speed < W.MinSpeed then
		return nil
	end
	if self.body:HeightAboveGround(W.MinHeight + 0.5) < W.MinHeight then
		return nil
	end
	local dir = v / speed
	local right = Vector3.new(-dir.Z, 0, dir.X)
	local maxDot = math.sin(math.rad(W.MaxAngle))
	for _, side in { 1, -1 } do
		local result = self.body:ProbeWall(right * side, W.ProbeDistance)
		if result and math.abs(result.Normal.Y) < 0.3 then
			local normal = Physics.Flatten(result.Normal).Unit
			local pushingAway = input and input.moveDir:Dot(normal) > 0.5
			if math.abs(dir:Dot(normal)) < maxDot and not pushingAway then
				return result, normal, side
			end
		end
	end
	return nil
end

function MovementController:CanStand(): boolean
	return self.body:CanStand()
end

function MovementController:GetWishDir(input): Vector3
	return Physics.SafeUnit(input.moveDir)
end

--------------------------------------------------------------------------------
-- Actions used by states
--------------------------------------------------------------------------------
function MovementController:Jump(kind: string)
	local C = self.config
	local B = C.Bhop
	local wasGrounded = self.grounded

	local perfect = false
	if kind == "Ground" and wasGrounded then
		local landTime = self.clock - self.groundTime
		local timedPress = self.lastJumpPressTime >= landTime - C.Jump.BufferTime - 1e-3
		perfect = self.groundTime <= B.Window
			and self.lastAirDuration >= B.MinAirTime
			and (timedPress or B.AutoHopGetsBonus)
	end

	if perfect then
		self.hopChain += 1
		local speed = self.velocity.Magnitude
		if speed >= B.MinSpeedForGain then
			local gain = B.BaseGain * B.GainDecay ^ (self.hopChain - 1)
			gain = Physics.ScaleGain(speed, gain, C.Caps)
			self.velocity = self.velocity / speed * (speed + gain)
		end
	elseif kind == "Ground" then
		self.hopChain = 0
	end

	-- Leaving the floor: its velocity becomes ours.
	local inheritedVy = 0
	if wasGrounded then
		self.velocity += Physics.Flatten(self.floorVelocity)
		inheritedVy = math.max(self.floorVelocity.Y, 0)
	end

	local jumpVelocity = C.Jump.Velocity
	if kind == "Slide" then
		jumpVelocity *= C.Slide.JumpVelocityMultiplier
	end

	self.vy = jumpVelocity + inheritedVy
	self.grounded = false
	self.floorVelocity = ZERO
	self.floorPart = nil
	self.groundNormal = UP
	self.jumpLock = C.Jump.GroundIgnoreTime
	self.jumpBuffer = 0
	self.coyote = 0
	self.airTime = 0

	self.body:Jump(jumpVelocity)
	self.Jumped:Fire(kind, perfect, self.hopChain)
end

--[[
	Shared ground movement (Grounded / Sprinting / Crouching).
	Two regimes:
	  * At or below target speed: move velocity toward wishDir * target with a high
	    acceleration (tight), but speed above WalkSpeed only ramps at SprintAcceleration.
	  * Above target speed (momentum from hops/slides/dashes): keep speed, steer at
	    OverspeedTurnRate, and bleed the excess with OverspeedFriction - except inside
	    the bhop window, where no friction applies at all.
]]
function MovementController:GroundMove(input, targetSpeed: number, dt: number)
	local G = self.config.Ground
	local v = self.velocity
	local speed = v.Magnitude
	local frictionActive = self.groundTime > self.config.Bhop.Window

	local wish = input.moveDir
	local wishMag = math.min(wish.Magnitude, 1)
	if wishMag < 0.01 then
		if frictionActive then
			self.velocity = Physics.MoveTowards(v, ZERO, G.Deceleration * dt)
		end
		return
	end

	local wishDir = wish / wish.Magnitude
	targetSpeed *= wishMag * self:GetSpeedMultiplier()

	if speed > targetSpeed + 0.01 then
		local dir = v / speed
		if dir:Dot(wishDir) < G.ReverseDot then
			self.velocity = Physics.MoveTowards(v, wishDir * targetSpeed, G.BrakeDeceleration * dt)
		else
			dir = Physics.RotateTowards(dir, wishDir, G.OverspeedTurnRate * dt)
			local newSpeed = speed
			if frictionActive then
				newSpeed = math.max(targetSpeed, speed - G.OverspeedFriction * dt)
			end
			self.velocity = dir * newSpeed
		end
		return
	end

	-- At or below target speed. Speed and direction are handled separately so turning the
	-- camera or switching keys never costs speed (a plain vector move-towards cuts the
	-- corner on every turn, which reads as constant drag in first person).
	local allowed = math.min(targetSpeed, math.max(G.WalkSpeed, speed + G.SprintAcceleration * dt))
	if speed < 0.05 then
		self.velocity = wishDir * math.min(allowed, G.Acceleration * dt)
		return
	end
	local dir = v / speed
	if dir:Dot(wishDir) < G.ReverseDot then
		-- Reversing (e.g. A -> D): brake through zero, then accelerate the other way.
		self.velocity = Physics.MoveTowards(v, wishDir * allowed, G.Acceleration * dt)
		return
	end
	dir = Physics.RotateTowards(dir, wishDir, G.TurnRate * dt)
	self.velocity = dir * Physics.MoveTowardsNumber(speed, allowed, G.Acceleration * dt)
end

-- Ends a dash, converting dash speed into exit momentum. Safe to call twice.
function MovementController:FinishDash()
	local dash = self.dash
	if not dash or dash.finished then
		return
	end
	dash.finished = true
	if dash.up then
		-- Up-dash: keep the drift and part of the climb.
		self.velocity = dash.forward
		self.vy = dash.upSpeed * (self.config.Dash.UpDash.ExitUpKeep or 0.5)
		self.dashTimer = 0
		self.DashEnded:Fire()
		return
	end
	local current = self.velocity
	local m = current.Magnitude
	-- If a wall ate part of the dash, keep the same fraction of the exit speed.
	local ratio = math.clamp(m / dash.speed, 0, 1)
	local exitSpeed = math.max(dash.entrySpeed, self.config.Dash.ExitSpeed) * ratio
	local dir = if m > 0.01 then current / m else dash.dir
	self.velocity = dir * exitSpeed
	self.dashTimer = 0
	self.DashEnded:Fire()
end

--------------------------------------------------------------------------------
-- Internals
--------------------------------------------------------------------------------
function MovementController:_tickTimers(dt: number)
	local function dec(value)
		return math.max(0, value - dt)
	end
	self.jumpBuffer = dec(self.jumpBuffer)
	self.jumpLock = dec(self.jumpLock)
	self.coyote = dec(self.coyote)
	self.dashBuffer = dec(self.dashBuffer)
	self.wallRunCooldown = dec(self.wallRunCooldown)
	-- Dash meter refill (paused while jets burn and for RechargeDelay after spending).
	local D = self.config.Dash
	if self.dashRechargeDelay > 0 then
		self.dashRechargeDelay = dec(self.dashRechargeDelay)
	elseif not self.jetting and self.dashEnergy < D.Charges then
		self.dashEnergy = math.min(D.Charges, self.dashEnergy + dt / D.Cooldown)
	end
	self.dashTimer = dec(self.dashTimer)
	self.slideBoostCooldown = dec(self.slideBoostCooldown)
	self.stateTime += dt

	if self.grounded then
		self.groundTime += dt
		-- Stayed on the ground past the window: the chain is broken (slides keep it alive).
		if self.groundTime > self.config.Bhop.Window and self.stateName ~= "Sliding" then
			self.hopChain = 0
		end
	else
		self.airTime += dt
	end
end

function MovementController:_updateGrounding(probe)
	local was = self.grounded
	local now = probe.grounded

	if now then
		self.groundNormal = probe.normal
		self.floorPart = probe.part
		self.floorMaterial = probe.material
		if not was then
			-- Landed: world velocity -> floor-relative velocity.
			self.lastAirDuration = self.airTime
			self:SetJetting(false)
			self.velocity = Physics.Flatten(self.velocity - probe.floorVelocity)
			self.groundTime = 0
			self.airDashesUsed = 0
			self._pendingLanding = {
				impact = math.max(-self.prevVy, 0),
				airTime = self.airTime,
			}
		end
		self.floorVelocity = probe.floorVelocity
	else
		if was then
			-- Walked/slid off a ledge: floor-relative -> world velocity.
			self.velocity += Physics.Flatten(self.floorVelocity)
			self.coyote = self.config.Jump.CoyoteTime
			self.airTime = 0
		end
		self.floorVelocity = ZERO
		self.groundNormal = UP
		self.floorPart = nil
		self.floorMaterial = Enum.Material.Air
	end

	self.grounded = now
end

--[[
	Safety net for obstacles the wall probes missed (low crates, odd geometry, players).
	Fires only when ALL of these hold:
	  1. Real speed (measured from position change) along our direction stays below
	     BlockedSpeedRatio of intended speed for BlockedTime.
	  2. The body probe confirms something solid is actually there.
	Then it removes only the part of our velocity pointing into the obstacle, so the
	tangential part survives (grazing a crate keeps you moving along it).
]]
function MovementController:_detectBlocked(dt: number)
	local K = self.config.Collision
	local desired = self.velocity
	local speed = desired.Magnitude
	if speed < K.BlockedMinSpeed then
		self.blockedTime = 0
		return
	end

	local actual = Physics.Flatten(self.body:GetMeasuredVelocity())
	if self.grounded then
		actual -= Physics.Flatten(self.floorVelocity)
	end
	if actual:Dot(desired / speed) >= speed * K.BlockedSpeedRatio then
		self.blockedTime = 0
		return
	end

	self.blockedTime += dt
	if self.blockedTime < K.BlockedTime then
		return
	end
	self.blockedTime = 0

	-- The velocity physics refused to deliver points into whatever stopped us.
	local lost = desired - actual
	if lost.Magnitude < 1e-3 then
		return
	end
	local pushDirection = lost.Unit
	if not self.body:IsObstructed(pushDirection) then
		return -- Nothing there: the measurement is off, keep our velocity.
	end
	self.velocity = Physics.ClipPlanar(desired, -pushDirection)
end

function MovementController:Destroy()
	for _, key in {
		"StateChanged",
		"Jumped",
		"Landed",
		"DashStarted",
		"DashEnded",
		"SlideStarted",
		"SlideEnded",
		"JetChanged",
		"Stomped",
		"Blinked",
	} do
		self[key]:DisconnectAll()
	end
	self.body = nil
end

return MovementController
