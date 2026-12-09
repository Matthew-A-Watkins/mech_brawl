--[[
	MechClient
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechClient

	Client orchestration for mechs. Owns the switch between on-foot and piloting:

	  Boarding  : [E] near your mech (or automatically on spawn). The server kneels the
	              mech and opens the canopy; here the on-foot controller is paused, the
	              viewmodel hidden, the pilot leaps in on a ballistic arc and the camera
	              swings out to third person.
	  Piloting  : when the server seats you (Humanoid.SeatPart = the mech's seat) a
	              MovementController drives the mech through a MechBody with MechConfig.
	              Camera, HUD, laser minigun, sounds, stomp and animation-state
	              replication run while seated.
	  Eject     : hold [E]. When the seat lets go you're placed at the hatch and thrown
	              out keeping the mech's momentum; first person and your weapon return.

	Punch     : [F] / [V]. The left fist winds up and swings; at the end of the swing the
	            hit is sent to the server (Melee "Punch": origin + aim), which finds
	            what's in front of the mech. The mech lunges forward a little.

	Kit       : the mech's Kit* attributes decide its per-mech config (MechKit.BuildConfig)
	            and buttons (MechKit.Mounts): left click = primary (MountedGun minigun /
	            shotgun, MechBeam, or MechSword), right click = secondary gun, Barrier
	            (KitClient) or parry; R = special (KitClient); F = punch (or parry with
	            Sword + Barrier). KitEffects draws kit visuals; LoadoutWindow ([L]) picks
	            the kit for testing.

	Also applies stomp / punch knockback (server -> Knockback) to whatever you're controlling.

	deps = { input, movementCamera, viewmodel, weapons, debugHud,
	         getPilot = () -> { controller, paused } }  (the on-foot session)
]]

local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local MechBody = require(Mechs:WaitForChild("MechBody"))
local Client = Mechs:WaitForChild("Client")
local MechCamera = require(Client:WaitForChild("MechCamera"))
local MechAnimator = require(Client:WaitForChild("MechAnimator"))
local MechFX = require(Client:WaitForChild("MechFX"))
local MechHud = require(Client:WaitForChild("MechHud"))
local MountedGun = require(Client:WaitForChild("MountedGun"))
local MechBeam = require(Client:WaitForChild("MechBeam"))
local MechSword = require(Client:WaitForChild("MechSword"))
local KitClient = require(Client:WaitForChild("KitClient"))
local KitEffects = require(Client:WaitForChild("KitEffects"))
local LoadoutWindow = require(Client:WaitForChild("LoadoutWindow"))
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(Mechs.Kit:WaitForChild("KitConfig"))
local MovementController = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("Core"):WaitForChild("MovementController"))
local WeaponConfig = require(ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("WeaponConfig"))
local Keybinds = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Keybinds"))

local ACTION_USE = "Mech_Use"
local ACTION_PUNCH = "Mech_Punch"
local ACTION_SPECIAL = "Mech_Special"
local STATE_INTERVAL = 0.05

local function findMech(instance: Instance): Model?
	local node = instance
	while node and node ~= Workspace do
		if node:IsA("Model") and node:GetAttribute("IsMech") then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

local MechClient = {}
MechClient.__index = MechClient

function MechClient.new(deps)
	local self = setmetatable({}, MechClient)
	self.deps = deps
	self.config = MechConfig
	self.session = nil
	self.boarding = nil
	self.pilotSuspended = false
	self.character = nil
	self.humanoid = nil
	self.useHeld = false
	self.ejectHold = 0
	self.ejectSent = false
	self.stateTimer = 0
	self.lastState = nil
	self.punch = nil -- { started, hitSent } while a punch is playing
	self.lastPunch = -math.huge
	self._pilotConnections = {}
	self._connections = {}

	local remoteFolder = Mechs:WaitForChild("Remotes")
	self.remotes = {}
	for _, name in {
		"Board",
		"Eject",
		"Stomp",
		"MechState",
		"BoardStart",
		"Knockback",
		"Melee",
		"Barrier",
		"Parry",
		"Ability",
		"Effect",
		"SetLoadout",
	} do
		self.remotes[name] = remoteFolder:WaitForChild(name)
	end

	self.camera = MechCamera.new(MechConfig)
	self.hud = MechHud.new(MechConfig)
	self.guns = {} -- [weaponId] = MountedGun / MechBeam (kept so heat carries over)
	local function play(name: string)
		self:_play(name)
	end
	self.sword = MechSword.new({ kit = KitConfig, remotes = self.remotes, camera = self.camera, play = play })
	self.effects = KitEffects.new(KitConfig, self.remotes.Effect)
	self.kit = KitClient.new({ remotes = self.remotes, camera = self.camera, play = play, effects = self.effects })
	self.window = LoadoutWindow.new({ remote = self.remotes.SetLoadout, camera = self.camera })

	-- A new match: forget weapon heat, cooldowns and timers from the last one.
	local matchFolder = ReplicatedStorage:WaitForChild("Match")
	table.insert(
		self._connections,
		matchFolder:GetAttributeChangedSignal("Round"):Connect(function()
			self:ResetForNewMatch()
		end)
	)
	self.animator = MechAnimator.new(MechConfig, function(mech)
		return self:_localInfo(mech)
	end)
	-- Explosions, slams and beams shake whichever camera you're using.
	MechFX.SetShakeHandler(function(rotation: Vector3)
		if self.session then
			self.camera:Kick(rotation)
		else
			self.deps.movementCamera:Recoil(rotation.X * 0.6, rotation.Y * 0.6)
		end
	end)
	-- Your own mech's footfalls thump the camera (alternating roll per foot).
	self.animator.onFootfall = function(mech: Model, strength: number, side: number)
		local session = self.session
		if session and session.mech == mech then
			local shake = MechConfig.MechAnimation.FootfallShake * strength
			self.camera:Kick(Vector3.new(-shake, 0, shake * 0.6 * side))
		end
	end

	self.sounds = {}
	for name, id in MechConfig.MechSounds do
		if id ~= "" then
			local sound = Instance.new("Sound")
			sound.SoundId = id
			sound.Parent = SoundService
			self.sounds[name] = sound
		end
	end

	-- Use / punch / parry / special keys (bound again when changed in the settings menu).
	local function bindKeys()
		ContextActionService:UnbindAction(ACTION_USE)
		ContextActionService:UnbindAction(ACTION_PUNCH)
		ContextActionService:UnbindAction(ACTION_SPECIAL)
		local useKeys = Keybinds.Bindable(KitConfig.Keys.Use)
		local specialKeys = Keybinds.Bindable(KitConfig.Keys.Special)
		if #useKeys > 0 then
			ContextActionService:BindActionAtPriority(ACTION_USE, function(_, state)
				if state == Enum.UserInputState.Begin then
					self.useHeld = true
					if not self.session then
						self:_tryBoard()
					end
				elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
					self.useHeld = false
					self.ejectHold = 0
					self.ejectSent = false
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value, table.unpack(useKeys))
		end

		-- F / V: punch, or parry for Sword + Barrier (right click is the barrier then).
		local meleeKeys = Keybinds.Bindable(MechConfig.Mech.Punch.Keys)
		for _, key in KitConfig.Keys.ParryFallback do
			if not table.find(meleeKeys, key) then
				table.insert(meleeKeys, key)
			end
		end
		if #meleeKeys > 0 then
			ContextActionService:BindActionAtPriority(ACTION_PUNCH, function(_, state, input)
				local s = self.session
				if not s then
					return Enum.ContextActionResult.Pass -- on foot these keys are free
				end
				if state == Enum.UserInputState.Begin then
					local parryKeys = s.mounts.ParryKeys
					if parryKeys and table.find(parryKeys, input.KeyCode) then
						if not self.kit:IsBlocked() then
							self.sword:Parry()
						end
					elseif s.mounts.Punch and table.find(MechConfig.Mech.Punch.Keys, input.KeyCode) then
						self:_tryPunch()
					end
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value, table.unpack(meleeKeys))
		end

		-- R: the special (on foot, R is reload, so pass it through).
		if #specialKeys > 0 then
			ContextActionService:BindActionAtPriority(ACTION_SPECIAL, function(_, state)
				if not self.session then
					return Enum.ContextActionResult.Pass
				end
				if state == Enum.UserInputState.Begin then
					self.kit:SpecialInput(true)
				elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
					self.kit:SpecialInput(false)
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value, table.unpack(specialKeys))
		end
	end
	bindKeys()
	table.insert(self._connections, Keybinds.Changed:Connect(bindKeys))

	-- Mouse buttons while piloting.
	local function onMouse(input: InputObject, held: boolean)
		local s = self.session
		if not s then
			return
		end
		if Keybinds.Matches(input, WeaponConfig.Keys.Fire) then
			s.primary:SetTrigger(held)
		elseif Keybinds.Matches(input, WeaponConfig.Keys.Aim) then
			local mode = s.mounts.RightClick
			if mode == "Secondary" and s.secondary then
				s.secondary:SetTrigger(held)
			elseif mode == "Barrier" then
				self.kit:SetBarrierHeld(held)
			elseif mode == "Parry" and held and not self.kit:IsBlocked() then
				self.sword:Parry()
			end
		end
	end
	table.insert(
		self._connections,
		UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if not gameProcessed and not self.window:IsOpen() then
				onMouse(input, true)
			end
		end)
	)
	table.insert(
		self._connections,
		UserInputService.InputEnded:Connect(function(input)
			onMouse(input, false)
		end)
	)
	table.insert(
		self._connections,
		UserInputService.WindowFocusReleased:Connect(function()
			local s = self.session
			if s then
				s.primary:SetTrigger(false)
				if s.secondary then
					s.secondary:SetTrigger(false)
				end
				self.kit:SetBarrierHeld(false)
			end
		end)
	)

	table.insert(
		self._connections,
		self.remotes.BoardStart.OnClientEvent:Connect(function(mech, duration)
			self:_onBoardStart(mech, duration)
		end)
	)
	table.insert(
		self._connections,
		self.remotes.Knockback.OnClientEvent:Connect(function(impulse)
			self:_onKnockback(impulse)
		end)
	)
	-- Server -> client: your punch / slash / ram connected.
	table.insert(
		self._connections,
		self.remotes.Melee.OnClientEvent:Connect(function(profile)
			if self.session then
				local shake = MechConfig.MechCamera.PunchHitShake
				local scale = if profile == "DashSlash" then 0.5 else 1
				self.camera:Kick(Vector3.new(-shake * 0.4, 0, -shake) * scale)
				self.camera:FovPunch(-2 * scale)
				self:_play(if profile == "Punch" then "PunchHit" else "SwingHit")
				-- A burst of sparks and a ring where it landed, bigger with stars.
				local mech = self.session.mech
				local root = mech and mech.PrimaryPart
				if root then
					local category = if profile == "Ram" or profile == "Impact" then "Movement" else "Weapon"
					local stars = MechFX.Stars(mech, category)
					local color = if profile == "Punch" then Color3.fromRGB(255, 190, 90) else Color3.fromRGB(90, 255, 230)
					local at = root.Position + root.CFrame.LookVector * 11 + Vector3.new(0, 3, 0)
					MechFX.Impact(at, -root.CFrame.LookVector, color, stars, 2)
					MechFX.Shockwave(at, 5 * MechFX.Power(stars), color, 0.25, 0.3, root.CFrame.LookVector)
				end
			end
		end)
	)
	-- The mech controller steps right before physics, like the on-foot one.
	table.insert(
		self._connections,
		RunService.PreSimulation:Connect(function(dt)
			local s = self.session
			if s then
				s.controller:Step(deps.input:Poll(), dt)
			end
		end)
	)
	table.insert(
		self._connections,
		RunService.RenderStepped:Connect(function(dt)
			self:_update(math.min(dt, 0.1))
		end)
	)
	return self
end

--------------------------------------------------------------------------------
-- Pilot lifecycle (called by MovementClient)
--------------------------------------------------------------------------------
function MechClient:ResetForNewMatch()
	if self.session then
		self:_exit(false, false)
	end
	for _, gun in self.guns do
		gun:Detach()
	end
	self.guns = {}
	self.punch = nil
	self.lastPunch = -math.huge
	self.kit.localReadyAt = 0
	self.sword.lastSwing = -math.huge
	self.sword.lastParry = -math.huge
	self.boarding = nil
	self.useHeld = false
	self.ejectHold = 0
	self.ejectSent = false
end

function MechClient:AttachPilot(character: Model, humanoid: Humanoid)
	self:DetachPilot()
	self.character = character
	self.humanoid = humanoid
	table.insert(
		self._pilotConnections,
		humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
			self:_onSeatChanged()
		end)
	)
	if humanoid.SeatPart then
		self:_onSeatChanged()
	end
end

function MechClient:DetachPilot()
	for _, connection in self._pilotConnections do
		connection:Disconnect()
	end
	table.clear(self._pilotConnections)
	if self.session then
		self:_exit(false, false) -- pilot is going away (death/reset): nothing to resume
	end
	if self.boarding then
		self.boarding = nil
		self.camera:Deactivate()
	end
	self.deps.movementCamera:SetEnabled(true)
	self.pilotSuspended = false
	self.character = nil
	self.humanoid = nil
	self.hud:SetBoardPrompt(false)
end

--------------------------------------------------------------------------------
-- On-foot <-> mech hand-over
--------------------------------------------------------------------------------
function MechClient:_suspendPilot()
	if self.pilotSuspended then
		return
	end
	self.pilotSuspended = true
	local pilot = self.deps.getPilot()
	if pilot then
		pilot.paused = true
	end
	self.deps.weapons:Detach()
	self.deps.viewmodel:Equip(nil)
	self.deps.movementCamera:SetEnabled(false)
end

function MechClient:_resumePilot(launchVelocity: Vector3?)
	if not self.pilotSuspended then
		return
	end
	self.pilotSuspended = false
	self.deps.movementCamera:SetEnabled(true)
	local pilot = self.deps.getPilot()
	if pilot and pilot.controller and self.character then
		pilot.paused = false
		if launchVelocity then
			pilot.controller:Launch(launchVelocity)
		end
		self.deps.debugHud:Attach(pilot.controller)
		self.deps.weapons:Attach(self.character, pilot.controller, self.deps.weapons.lastSlot)
	end
end

function MechClient:_ownMechNearby(): Model?
	local character = self.character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local folder = Workspace:FindFirstChild("Mechs")
	if not root or not folder then
		return nil
	end
	-- Any empty mech in reach (yours first): pilots and mechs are separate, so you can
	-- take someone else's.
	local userId = Players.LocalPlayer.UserId
	local best, bestScore = nil, math.huge
	for _, mech in folder:GetChildren() do
		if
			mech:GetAttribute("IsMech")
			and not mech:GetAttribute("Destroyed")
			and mech:GetAttribute("PilotId") == 0
			and mech.PrimaryPart
			and (not MechConfig.Mech.OnlyOwnerCanBoard or mech:GetAttribute("Owner") == userId)
		then
			local distance = (mech.PrimaryPart.Position - root.Position).Magnitude
			if distance <= MechConfig.Mech.BoardDistance then
				local score = distance - (if mech:GetAttribute("Owner") == userId then 1000 else 0) -- prefer your own
				if score < bestScore then
					best, bestScore = mech, score
				end
			end
		end
	end
	return best
end

function MechClient:_tryBoard()
	if self.session or self.boarding or not self.humanoid or self.humanoid.Health <= 0 then
		return
	end
	local mech = self:_ownMechNearby()
	if mech then
		self.remotes.Board:FireServer(mech)
	end
end

-- Server accepted boarding: leap into the hatch while the camera swings out.
function MechClient:_onBoardStart(mech: Model, duration: number)
	local humanoid = self.humanoid
	local root = self.character and self.character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or typeof(mech) ~= "Instance" then
		return
	end
	self.boarding = { mech = mech, started = os.clock(), timeout = (duration or 1) + 1.5 }
	self:_suspendPilot()
	self.camera:Activate(mech, self.character)

	local hull = mech:FindFirstChild("Hull")
	local hatch = hull and hull:FindFirstChild("Hatch")
	if hatch then
		-- Ballistic arc that lands on the hatch in BoardJumpTime.
		local T = MechConfig.Mech.BoardJumpTime
		local g = Vector3.new(0, -Workspace.Gravity, 0)
		local velocity = (hatch.WorldPosition - root.Position) / T - g * (T / 2)
		humanoid.PlatformStand = true -- let the arc fly without the Humanoid steering
		root.AssemblyLinearVelocity = velocity
	end
	self:_play("Board")
end

function MechClient:_onSeatChanged()
	local humanoid = self.humanoid
	if not humanoid then
		return
	end
	local seat = humanoid.SeatPart
	if seat and seat:GetAttribute("MechSeat") then
		local mech = findMech(seat)
		if mech then
			self:_enter(mech)
		end
	elseif self.session then
		self:_exit(true, true)
	end
end

function MechClient:_enter(mech: Model)
	if self.session then
		if self.session.mech == mech then
			return
		end
		self:_exit(false, false)
	end
	self.boarding = nil
	if self.humanoid then
		self.humanoid.PlatformStand = false
	end
	self:_suspendPilot()

	local C = MechConfig.MechCamera
	local loadout = MechKit.Read(mech)
	local config = MechKit.BuildConfig(loadout)
	local mounts = MechKit.Mounts(loadout)
	local body = MechBody.new(mech, config, self.character)
	local controller = MovementController.new(body, config)
	local s = {
		mech = mech,
		body = body,
		controller = controller,
		connections = {},
		loadout = loadout,
		mounts = mounts,
		config = config,
	}
	self.session = s

	self.camera:Activate(mech, self.character)
	self.camera:SetController(controller)
	self.deps.debugHud:Attach(controller)

	-- Weapons for this kit.
	if mounts.Primary == "Sword" then
		s.primary = self.sword
		self.sword:Attach(mech, self.character, controller)
		local hud = self.deps.weapons.hud
		hud:SetVisible(true)
		hud:SetWeapon("ARC BLADE", false, false)
		hud:SetAimAlpha(0)
		hud:SetScope(false)
	else
		s.primary = self:_gun(mounts.Primary)
		s.primary:Attach(mech, self.character, controller, "Muzzle", true)
	end
	if mounts.Secondary then
		s.secondary = self:_gun(mounts.Secondary)
		s.secondary:Attach(mech, self.character, controller, "SecondaryMuzzle", false)
	end
	self.kit:Attach(mech, self.character, controller, loadout, mounts)

	self.hud:SetDashCharges(config.Dash.Charges)
	self.hud:SetKit(loadout, mounts)
	self.hud:SetVisible(true)
	self.hud:SetBoardPrompt(false)
	self.useHeld = false -- the E press that boarded must be released before an eject can start
	self.ejectHold = 0
	self.ejectSent = false
	self.lastState = nil
	self.punch = nil

	local function connect(signal, handler)
		table.insert(s.connections, signal:Connect(handler))
	end
	connect(controller.DashStarted, function()
		self:_play("Dash")
		self.camera:FovPunch(C.DashKick)
	end)
	connect(controller.JetChanged, function(on)
		if on then
			self:_play("Jets")
		end
	end)
	connect(controller.Landed, function(impact)
		if impact > 20 then
			self.camera:Kick(Vector3.new(-impact * C.LandShakePerSpeed, 0, 0))
		end
	end)
	connect(controller.Stomped, function(position)
		self.remotes.Stomp:FireServer(position)
		self.camera:Kick(Vector3.new(-C.StompShake, 0, C.StompShake * 0.3))
		self:_play("Stomp")
	end)
end

-- `launch`: throw the pilot out of the hatch. `resume`: hand control back on foot.
function MechClient:_exit(launch: boolean, resume: boolean)
	local s = self.session
	if not s then
		return
	end
	self.session = nil
	self.punch = nil
	for _, connection in s.connections do
		connection:Disconnect()
	end
	self.kit:Detach()
	s.primary:Detach()
	if s.secondary then
		s.secondary:Detach()
	end
	if s.primary == self.sword then
		self.deps.weapons.hud:SetVisible(false)
	end
	self.hud:SetVisible(false)

	local M = MechConfig.Mech
	local launchVelocity = nil
	local humanoid = self.humanoid
	local root = self.character and self.character:FindFirstChild("HumanoidRootPart")
	if launch and humanoid and humanoid.Health > 0 and root then
		local mechRoot = s.mech.PrimaryPart
		local look = flat(if mechRoot then mechRoot.CFrame.LookVector else root.CFrame.LookVector)
		local hull = s.mech:FindFirstChild("Hull")
		local hatch = hull and hull:FindFirstChild("Hatch")
		local position = if hatch then hatch.WorldPosition else root.Position + Vector3.new(0, 12, 0)
		local mechVelocity = if mechRoot then mechRoot.AssemblyLinearVelocity else Vector3.zero
		launchVelocity = mechVelocity * M.EjectMomentumKeep
			+ Vector3.new(0, M.EjectUpVelocity, 0)
			+ look * M.EjectForwardVelocity
		root.CFrame = CFrame.lookAt(position, position + look)
		root.AssemblyLinearVelocity = launchVelocity
		humanoid.PlatformStand = false
		humanoid:ChangeState(Enum.HumanoidStateType.Freefall)
		self:_play("Eject")
	end

	s.controller:Destroy()
	s.body:Destroy()
	self.camera:Deactivate()
	if resume then
		self:_resumePilot(launchVelocity)
	else
		self.deps.movementCamera:SetEnabled(true)
		self.pilotSuspended = false
	end
end

function MechClient:_onKnockback(impulse)
	if typeof(impulse) ~= "Vector3" then
		return
	end
	if self.session then
		self.session.controller:AddImpulse(impulse)
		return
	end
	local pilot = self.deps.getPilot()
	if pilot and pilot.controller and not pilot.paused then
		pilot.controller:AddImpulse(impulse)
	end
end

--------------------------------------------------------------------------------
-- Punch
--------------------------------------------------------------------------------
-- A mounted gun / beam for `weaponId`, created once and reused (heat persists).
function MechClient:_gun(weaponId: string)
	local gun = self.guns[weaponId]
	if not gun then
		local deps = { weapons = self.deps.weapons, camera = self.camera, mechConfig = MechConfig }
		if WeaponConfig.Weapons[weaponId].Kind == "Beam" then
			gun = MechBeam.new(weaponId, WeaponConfig, deps)
		else
			gun = MountedGun.new(weaponId, WeaponConfig, deps)
		end
		self.guns[weaponId] = gun
	end
	return gun
end

function MechClient:_tryPunch()
	local s = self.session
	local P = MechConfig.Mech.Punch
	local now = os.clock()
	if not s or self.punch or now - self.lastPunch < P.Cooldown or self.kit:IsBlocked() then
		return
	end
	self.lastPunch = now
	self.punch = { started = now, hitSent = false }

	-- Lunge: added to the controller's planar velocity (no hop; caps still apply).
	local look = flat(Workspace.CurrentCamera.CFrame.LookVector)
	s.controller.velocity += look * P.Lunge
	self:_play("Punch")
end

function MechClient:_punchProgress(): number
	local P = MechConfig.Mech.Punch
	return math.clamp((os.clock() - self.lastPunch) / P.Cooldown, 0, 1)
end

function MechClient:_updatePunch(s)
	local punch = self.punch
	if not punch then
		return
	end
	local P = MechConfig.Mech.Punch
	local t = os.clock() - punch.started
	if not punch.hitSent and t >= P.WindupTime + P.StrikeTime then
		punch.hitSent = true
		local hull = s.mech:FindFirstChild("Hull")
		local origin = if hull then hull.Position elseif s.mech.PrimaryPart then s.mech.PrimaryPart.Position else nil
		if origin then
			self.remotes.Melee:FireServer("Punch", origin, Workspace.CurrentCamera.CFrame.LookVector)
		end
		local shake = MechConfig.MechCamera.PunchShake
		self.camera:Kick(Vector3.new(-shake * 0.3, -shake * 0.5, -shake * 0.6))
	end
	if t >= P.WindupTime + P.StrikeTime + P.RecoverTime then
		self.punch = nil
	end
end

--------------------------------------------------------------------------------
-- Per-frame
--------------------------------------------------------------------------------
function MechClient:_localInfo(mech: Model)
	local s = self.session
	if s and s.mech == mech then
		local c = s.controller
		local sword = if s.primary == self.sword then self.sword else nil
		return {
			stateName = c.stateName,
			jetting = c.jetting,
			wallSide = c.wallSide or 0,
			spin = s.primary.spin,
			heat = s.primary.heat,
			aimPitch = self.camera:GetAimPitch(),
			punchTime = if self.punch then os.clock() - self.punch.started else nil,
			swingTime = if sword then sword:GetSwingTime() else nil,
			swingIndex = if sword then sword.swingIndex else 0,
			parryTime = if sword then sword:GetParryTime() else nil,
			chargeTime = self.kit:GetChargeTime(),
		}
	end
	return nil
end

function MechClient:_play(name: string)
	local sound = self.sounds[name]
	if sound then
		SoundService:PlayLocalSound(sound)
	end
end

function MechClient:_replicateState(s, dt: number)
	self.stateTimer += dt
	if self.stateTimer < STATE_INTERVAL then
		return
	end
	self.stateTimer = 0
	local c = s.controller
	local state = {
		MoveState = c.stateName,
		Jets = c.jetting,
		Spin = math.floor(s.primary.spin * 10 + 0.5) / 10,
		Heat = math.floor(s.primary.heat * 10 + 0.5) / 10,
		AimPitch = math.floor(self.camera:GetAimPitch() + 0.5),
		WallSide = c.wallSide or 0,
	}
	local last = self.lastState
	if
		last
		and last.MoveState == state.MoveState
		and last.Jets == state.Jets
		and last.Spin == state.Spin
		and last.Heat == state.Heat
		and last.AimPitch == state.AimPitch
		and last.WallSide == state.WallSide
	then
		return
	end
	self.lastState = state
	self.remotes.MechState:FireServer(state)
end

function MechClient:_update(dt: number)
	-- Boarding that never completed (mech destroyed mid-board, etc.): give control back.
	local boarding = self.boarding
	if boarding and not self.session and os.clock() - boarding.started > boarding.timeout then
		self.boarding = nil
		if self.humanoid then
			self.humanoid.PlatformStand = false
		end
		self.camera:Deactivate()
		self:_resumePilot(nil)
	end

	local s = self.session
	if not s then
		local nearby = if self.boarding == nil then self:_ownMechNearby() else nil
		self.hud:SetBoardPrompt(
			nearby ~= nil,
			if nearby and nearby:GetAttribute("Owner") ~= Players.LocalPlayer.UserId then "[" .. Keybinds.Label("Use") .. "]  STEAL MECH" else "[" .. Keybinds.Label("Use") .. "]  BOARD MECH"
		)
		local pilot = self.deps.getPilot()
		self.kit:UpdateOnFoot(dt, self.character, if pilot and not pilot.paused then pilot.controller else nil)
		return
	end
	if not s.mech.Parent then
		self:_exit(false, true)
		return
	end

	self.kit:Update(dt)
	local blocked = self.kit:IsBlocked() or self.window:IsOpen()
	s.primary:Update(dt, blocked)
	if s.secondary then
		s.secondary:Update(dt, blocked)
	end
	self:_updatePunch(s)

	-- Hold E to eject.
	local M = MechConfig.Mech
	if self.useHeld and not self.ejectSent then
		self.ejectHold += dt
		if self.ejectHold >= M.EjectHoldTime then
			self.ejectSent = true
			self.remotes.Eject:FireServer()
		end
	elseif not self.useHeld then
		self.ejectHold = 0
	end
	local ejectProgress = if self.ejectSent then 1 else self.ejectHold / M.EjectHoldTime

	self.hud:Update(s.mech, s.controller, s.primary, ejectProgress, self:_punchProgress(), dt)
	local specialReady, specialRemaining = self.kit:SpecialReady()
	self.hud:UpdateKit({
		secondary = s.secondary,
		primary = s.primary,
		sword = if s.primary == self.sword then self.sword else nil,
		specialReady = specialReady,
		specialRemaining = specialRemaining,
		charging = self.kit:GetChargeTime(),
		stunned = self.kit:IsStunned(),
	})
	self:_replicateState(s, dt)
end

return MechClient
