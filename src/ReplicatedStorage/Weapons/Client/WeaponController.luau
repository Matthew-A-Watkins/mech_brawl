--[[
	WeaponController
	Type:     ModuleScript
	Location: ReplicatedStorage > Weapons > Client > WeaponController

	Client half of the weapon system. Owns everything about how weapons FEEL:
	  * switching (1 / 2 / 3) with per-item draw animations
	  * knife: CS-style alternating slashes (click, or hold to keep slashing)
	  * guns: semi-auto (pistol) or full-auto (AR) fire with a click buffer
	  * ammo and reloads (R, or automatically on an empty trigger pull), one-handed
	    (pistol) or two-handed with the left hand swapping the magazine (AR)
	  * recoil, spread, slide/bolt blowback and hold-open on empty, muzzle flash
	  * aim down sights (right mouse): AR holo sight, sniper full-screen scope overlay
	  * single-shot weapons (sniper) that cycle/reload on their own after each shot
	  * damage numbers above targets from server-confirmed hits
	  * no running and gunning: firing / aiming blocks sprint (walk, slide, air, dash still fine)

	The server owns OUTCOMES: it validates every shot, slash and hit (WeaponServer) and
	applies damage. Actions show instantly here and are confirmed with a hit marker.

	API
	  WeaponController.new(config, { viewmodel, camera, items })
	  :Attach(character, movementController, slot?)
	  :EquipSlot(slot)
	  :Detach()
	  Shared with other weapon users (e.g. the mech minigun):
	  .hud, .bullets, .remotes, :NextShotId(), :ReportHit(shotId, result), :PlaySound(weaponId, name)
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local BulletRenderer = require(script.Parent.BulletRenderer)
local DamageNumbers = require(script.Parent.DamageNumbers)
local WeaponHud = require(script.Parent.WeaponHud)

local ACTION_SLOT = "Weapon_Slot"
local ACTION_RELOAD = "Weapon_Reload"
local BIND_NAME = "Weapon_Update"
-- Before the viewmodel renders (Camera + 2), so layer/group changes show this frame.
local BIND_PRIORITY = Enum.RenderPriority.Camera.Value + 1
local TAU = math.pi * 2

-- Reload timelines (fractions of ReloadTime), chosen by the item's Reload.Style.
local RELOAD_STYLES = {
	-- Pistol: gun rolls over, cell drops out of the grip, new one slides in.
	OneHand = {
		TiltIn = 0.18,
		TiltOutStart = 0.82,
		MagOutStart = 0.12,
		MagOutEnd = 0.32,
		MagInStart = 0.42,
		MagInEnd = 0.68,
		RackStart = 0.8,
		RackEnd = 0.88,
	},
	-- AR: left hand reaches the mag, pulls it, brings a new one up, returns to the handguard.
	TwoHand = {
		TiltIn = 0.15,
		TiltOutStart = 0.82,
		ReachStart = 0.08,
		ReachEnd = 0.22,
		MagOutStart = 0.24,
		MagOutEnd = 0.4,
		MagInStart = 0.42,
		MagInEnd = 0.62,
		ReturnStart = 0.64,
		ReturnEnd = 0.8,
		RackStart = 0.76,
		RackEnd = 0.86,
	},
}

local function smoothstep(a: number, b: number, t: number): number
	local x = math.clamp((t - a) / (b - a), 0, 1)
	return x * x * (3 - 2 * x)
end

local function crossed(previous: number, current: number, mark: number?): boolean
	return mark ~= nil and previous < mark and current >= mark
end

-- Random direction inside a cone of `degrees` around the camera's look direction.
local function spreadDirection(cameraCFrame: CFrame, degrees: number): Vector3
	local angle = math.rad(degrees) * math.sqrt(math.random()) -- uniform over the disc
	local roll = math.random() * TAU
	return (cameraCFrame.Rotation * CFrame.Angles(0, 0, roll) * CFrame.Angles(angle, 0, 0)).LookVector
end

local function findHumanoid(instance: Instance): Humanoid?
	local node = instance.Parent
	while node and node ~= Workspace do
		if node:IsA("Model") then
			local humanoid = node:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return humanoid
			end
		end
		node = node.Parent
	end
	return nil
end

local function randomSigned(amount: number): number
	return (math.random() * 2 - 1) * amount
end

local WeaponController = {}
WeaponController.__index = WeaponController

function WeaponController.new(config, deps)
	local self = setmetatable({}, WeaponController)
	self.config = config
	self.viewmodel = deps.viewmodel
	self.camera = deps.camera
	self.items = deps.items

	self.hud = WeaponHud.new(config)
	self.bullets = BulletRenderer.new(config)
	self.damageNumbers = DamageNumbers.new(config)
	self.sounds = self:_loadSounds()

	self.character = nil
	self.movement = nil
	self.equippedId = nil
	self.def = nil
	self.item = nil
	self.ammo = {}
	self.shotId = 0
	self.lastSlot = config.DefaultSlot
	self.triggerHeld = false
	self.aimHeld = false
	self.aimToggled = false
	self.baseSensitivity = nil
	self.swingIndex = 0
	self._connections = {}
	self:_resetWeaponState()

	self.meleeParams = RaycastParams.new()
	self.meleeParams.FilterType = Enum.RaycastFilterType.Exclude

	-- First-person shooter defaults: no Roblox hotbar on 1-9, no mouse arrow over the crosshair.
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
	UserInputService.MouseIconEnabled = false

	-- Remotes are created by WeaponServer.
	local remotes = ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("Remotes")
	self.remotes = {}
	for _, name in { "Equip", "Fire", "Reload", "Hit", "Melee", "Beam", "ShotReplicated", "HitConfirmed" } do
		self.remotes[name] = remotes:WaitForChild(name)
	end

	self:_bindInput()

	table.insert(
		self._connections,
		self.remotes.ShotReplicated.OnClientEvent:Connect(function(shooter, weaponId, origin, direction)
			self:_onReplicatedShot(shooter, weaponId, origin, direction)
		end)
	)
	table.insert(
		self._connections,
		self.remotes.HitConfirmed.OnClientEvent:Connect(function(damage, zone, killed, humanoid)
			self.hud:ShowHit(zone == "Head" or zone == "Weak" or zone == "ShieldBreak", killed)
			self.damageNumbers:Add(humanoid, damage, zone, killed)
			self:_play(if killed then self.sounds.Kill else self.sounds.HitMarker)
		end)
	)

	RunService:BindToRenderStep(BIND_NAME, BIND_PRIORITY, function(dt)
		self:_update(dt)
	end)
	return self
end

--------------------------------------------------------------------------------
-- Setup
--------------------------------------------------------------------------------
function WeaponController:_loadSounds()
	local sounds = {}
	local function make(id: string): Sound?
		if id == "" then
			return nil
		end
		local sound = Instance.new("Sound")
		sound.SoundId = id
		sound.Parent = SoundService
		return sound
	end
	for key, value in self.config.Sounds do
		if typeof(value) == "table" then
			sounds[key] = {}
			for name, id in value do
				sounds[key][name] = make(id)
			end
		else
			sounds[key] = make(value)
		end
	end
	return sounds
end

function WeaponController:_play(sound: Sound?)
	if sound then
		SoundService:PlayLocalSound(sound)
	end
end

function WeaponController:_weaponSound(name: string)
	local set = self.equippedId and self.sounds[self.equippedId]
	if set then
		self:_play(set[name])
	end
end

function WeaponController:_bindInput()
	local K = self.config.Keys
	ContextActionService:BindActionAtPriority(ACTION_SLOT, function(_, state, input)
		if state == Enum.UserInputState.Begin then
			local slot = table.find(K.Slots, input.KeyCode)
			if slot then
				self:EquipSlot(slot)
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, table.unpack(K.Slots))

	ContextActionService:BindActionAtPriority(ACTION_RELOAD, function(_, state)
		if state == Enum.UserInputState.Begin then
			self:Reload()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, K.Reload)

	table.insert(
		self._connections,
		UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if not gameProcessed and input.UserInputType == K.Fire then
				self.triggerHeld = true
				self:_primary(false)
			end
		end)
	)
	table.insert(
		self._connections,
		UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == K.Fire then
				self.triggerHeld = false
			end
		end)
	)
	table.insert(
		self._connections,
		UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if not gameProcessed and input.UserInputType == K.Aim then
				self.aimHeld = true
				self.aimToggled = not self.aimToggled
			end
		end)
	)
	table.insert(
		self._connections,
		UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == K.Aim then
				self.aimHeld = false
			end
		end)
	)
	table.insert(
		self._connections,
		UserInputService.WindowFocusReleased:Connect(function()
			self.triggerHeld = false
			self.aimHeld = false
		end)
	)
end

function WeaponController:_resetWeaponState()
	self.drawTimer = 0
	self.fireCooldown = 0
	self.fireBuffer = 0
	self.bloom = 0
	self.flashTimer = 0
	self.blowbackTimer = math.huge
	self.reloading = false
	self.reloadElapsed = 0
	self.reloadWasEmpty = false
	self.swing = nil
	self.aimAlpha = 0
	self.aimToggled = false
	self.sinceShot = math.huge
	self.autoReloadTimer = nil
end

function WeaponController:NextShotId(): number
	self.shotId += 1
	return self.shotId
end

-- Report a client-side hit on a humanoid/mech to the server (shared with the mech minigun).
function WeaponController:ReportHit(shotId: number, result: RaycastResult)
	self:_onLocalHit(shotId, result)
end

function WeaponController:PlaySound(weaponId: string, name: string)
	local set = self.sounds[weaponId]
	if set then
		self:_play(set[name])
	end
end

function WeaponController:Attach(character: Model, movement, slot: number?)
	self.character = character
	self.movement = movement
	self.equippedId = nil
	self.def = nil
	self.item = nil
	table.clear(self.ammo)
	for id, def in self.config.Weapons do
		if def.Kind == "Gun" then
			self.ammo[id] = def.MagazineSize
		end
	end
	self.meleeParams.FilterDescendantsInstances = { character, Workspace.CurrentCamera, self.bullets:GetFolder() }
	self.hud:SetVisible(true)
	self:EquipSlot(slot or self.config.DefaultSlot)
end

function WeaponController:Detach()
	self:_clearAnimations()
	self:_resetWeaponState()
	self:_applyAim()
	if self.movement then
		self.movement:SetSprintBlocked("Weapon", false)
	end
	self.character = nil
	self.movement = nil
	self.equippedId = nil
	self.def = nil
	self.item = nil
	self.triggerHeld = false
	self.hud:SetVisible(false)
end

--------------------------------------------------------------------------------
-- Switching
--------------------------------------------------------------------------------
function WeaponController:EquipSlot(slot: number)
	local id = self.config.Loadout[slot]
	if not id or not self.character or id == self.equippedId then
		return
	end
	self:_clearAnimations()
	self:_resetWeaponState()
	self:_applyAim()

	local def = self.config.Weapons[id]
	self.equippedId = id
	self.lastSlot = slot
	self.def = def
	self.item = self.items[id]
	self.drawTimer = def.DrawTime

	self.viewmodel:Equip(self.item)
	self.remotes.Equip:FireServer(id)
	self:_weaponSound("Draw")

	local isGun = def.Kind == "Gun"
	self.hud:SetWeapon(def.DisplayName or id, isGun)
	if isGun then
		self.hud:SetAmmo(self.ammo[id], def.MagazineSize)
	end
end

--------------------------------------------------------------------------------
-- Primary action (left click)
--------------------------------------------------------------------------------
-- `fromHold` = triggered by holding the button (auto fire / repeated slashes), not a fresh click.
function WeaponController:_primary(fromHold: boolean)
	local def = self.def
	if not def or not self.character then
		return
	end
	if def.Kind == "Melee" then
		self:_trySwing(fromHold)
	elseif def.Kind == "Gun" then
		self:_tryFire(fromHold)
	end
end

function WeaponController:_ready(): boolean
	return self.drawTimer <= 0 and self.fireCooldown <= 0 and not self.reloading
end

--------------------------------------------------------------------------------
-- Knife
--------------------------------------------------------------------------------
function WeaponController:_trySwing(fromHold: boolean)
	local def = self.def
	if not self:_ready() then
		if not fromHold then
			self.fireBuffer = 0.1
		end
		return
	end
	self.fireCooldown = def.SwingInterval
	self.fireBuffer = 0
	self.swingIndex = self.swingIndex % #self.item.Slash.Swings + 1
	self.swing = { elapsed = 0, index = self.swingIndex, hitDone = false }
	self:_weaponSound("Swing")
end

-- Fan of short rays across the swing; the first humanoid wins, otherwise the first wall.
function WeaponController:_meleeTrace(): (RaycastResult?, boolean)
	local def = self.def
	local cameraCFrame = Workspace.CurrentCamera.CFrame
	local worldHit = nil
	for _, yaw in def.FanAngles do
		for _, pitch in def.FanPitch do
			local direction = (
				cameraCFrame.Rotation
				* CFrame.Angles(0, math.rad(yaw), 0)
				* CFrame.Angles(math.rad(pitch), 0, 0)
			).LookVector
			local result = Workspace:Raycast(cameraCFrame.Position, direction * def.Range, self.meleeParams)
			if result then
				local humanoid = findHumanoid(result.Instance)
				if humanoid and humanoid.Parent ~= self.character and humanoid.Health > 0 then
					return result, true
				end
				if result.Instance:GetAttribute("CrystalId") or result.Instance:GetAttribute("WallHealth") then
					return result, true -- scrap crystal / building wall
				end
				worldHit = worldHit or result
			end
		end
	end
	return worldHit, false
end

function WeaponController:_meleeImpact()
	local result, isTarget = self:_meleeTrace()
	if not result then
		return
	end
	if isTarget then
		self.remotes.Melee:FireServer(result.Instance, result.Position)
		self:_weaponSound("HitFlesh")
		self.viewmodel:Kick(Vector3.new(0, 0, 0.05), Vector3.new(-3, 0, 0))
	else
		-- Blade glances off a wall: sparks and a small bounce.
		self.bullets:Impact(result.Position, result.Normal, Color3.fromRGB(255, 230, 180))
		self:_weaponSound("HitWall")
		self.viewmodel:Kick(Vector3.new(0, 0.02, 0.08), Vector3.new(4, 0, 0))
	end
end

function WeaponController:_animateSwing(dt: number)
	local swing = self.swing
	if not swing then
		return
	end
	local def = self.def
	local S = self.item.Slash
	swing.elapsed += dt
	local t = math.min(swing.elapsed / def.SwingDuration, 1)

	if not swing.hitDone and swing.elapsed >= def.HitTime then
		swing.hitDone = true
		self:_meleeImpact()
	end

	local keys = S.Swings[swing.index]
	local position, rotation
	if t < S.WindupEnd then
		local a = 1 - (1 - t / S.WindupEnd) ^ 2 -- ease out into the wind-up
		position, rotation = keys.Windup.Position * a, keys.Windup.Rotation * a
	elseif t < S.StrikeEnd then
		local a = smoothstep(S.WindupEnd, S.StrikeEnd, t)
		position = keys.Windup.Position:Lerp(keys.Strike.Position, a)
		rotation = keys.Windup.Rotation:Lerp(keys.Strike.Rotation, a)
	else
		local a = smoothstep(S.StrikeEnd, 1, t)
		position, rotation = keys.Strike.Position * (1 - a), keys.Strike.Rotation * (1 - a)
	end
	self.viewmodel:SetLayer("Swing", position, rotation)

	if t >= 1 then
		self.swing = nil
		self.viewmodel:SetLayer("Swing", nil)
	end
end

--------------------------------------------------------------------------------
-- Guns
--------------------------------------------------------------------------------
function WeaponController:_currentSpread(): number
	local S = self.def.Spread
	local spread = S.Base + self.bloom
	local movement = self.movement
	if movement then
		local speedFactor = math.clamp(movement:GetSpeed() / movement.config.Ground.SprintSpeed, 0, 1.5)
		spread += S.Moving * speedFactor
		if not movement.grounded then
			spread += S.Air
		end
	end
	local aim = self.def.Aim
	if aim and self.aimAlpha > 0 then
		spread *= 1 + (aim.SpreadMultiplier - 1) * self.aimAlpha
	end
	return math.min(spread, S.Max)
end

function WeaponController:_tryFire(fromHold: boolean)
	local def = self.def
	if not self:_ready() then
		if not fromHold then
			self.fireBuffer = def.FireBuffer -- fire as soon as the gun is ready
		end
		return
	end

	local id = self.equippedId
	if self.ammo[id] <= 0 then
		self.fireBuffer = 0
		self:_weaponSound("DryFire")
		self:Reload()
		return
	end

	self.ammo[id] -= 1
	self.fireCooldown = def.FireInterval
	self.fireBuffer = 0
	self.sinceShot = 0
	-- Shooting drops you out of a sprint immediately (also re-asserted every frame in _update).
	if self.movement then
		self.movement:SetSprintBlocked("Weapon", true)
	end

	-- Aim from the camera so bullets land on the crosshair.
	local camera = Workspace.CurrentCamera
	local origin = camera.CFrame.Position
	local direction = spreadDirection(camera.CFrame, self:_currentSpread())
	local shotId = self:NextShotId()
	self.remotes.Fire:FireServer(shotId, origin, direction)

	local muzzle = self.viewmodel:GetMuzzleCFrame()
	self.bullets:Spawn({
		origin = origin,
		direction = direction,
		speed = def.BulletSpeed,
		range = def.Range,
		visualStart = if muzzle then muzzle.Position else origin,
		style = def.Bullet,
		ignore = { self.character },
		onHit = function(result: RaycastResult)
			self:_onLocalHit(shotId, result)
		end,
	})

	-- Feel: bloom, recoil, blowback, muzzle flash.
	local S, R = def.Spread, def.Recoil
	self.bloom = math.min(self.bloom + S.PerShot, S.Max)
	self.viewmodel:Kick(
		R.KickPosition,
		R.KickRotation + Vector3.new(0, randomSigned(R.KickRandomYaw), randomSigned(R.KickRandomRoll))
	)
	local recoilScale = if def.Aim then 1 + (def.Aim.RecoilMultiplier - 1) * self.aimAlpha else 1
	self.camera:Recoil(R.ViewPitch * recoilScale, randomSigned(R.ViewYaw or 0) * recoilScale)
	if R.FovPunch then
		self.camera:FovPunch(R.FovPunch)
	end
	self.blowbackTimer = 0
	self.flashTimer = self.config.Effects.MuzzleFlashTime
	self.viewmodel:SetGroupVisible("Flash", true)
	self:_weaponSound("Fire")
	self.hud:SetAmmo(self.ammo[id], def.MagazineSize)

	-- Single-shot weapons cycle on their own (after a beat, so you see the shot land).
	if def.AutoReload and self.ammo[id] <= 0 then
		self.autoReloadTimer = def.AutoReloadDelay or 0
	end
end

function WeaponController:_onLocalHit(shotId: number, result: RaycastResult)
	local humanoid = findHumanoid(result.Instance)
	if humanoid and humanoid.Parent ~= self.character and humanoid.Health > 0 then
		self.remotes.Hit:FireServer(shotId, result.Instance, result.Position)
	elseif
		result.Instance:GetAttribute("DomeHealth")
		or result.Instance:GetAttribute("CrystalId")
		or result.Instance:GetAttribute("WallHealth")
	then
		self.remotes.Hit:FireServer(shotId, result.Instance, result.Position) -- forcefield dome / scrap crystal
	end
end

function WeaponController:Reload()
	local def = self.def
	if not def or def.Kind ~= "Gun" or self.reloading or self.drawTimer > 0 then
		return
	end
	local id = self.equippedId
	if self.ammo[id] >= def.MagazineSize then
		return
	end
	self.reloading = true
	self.reloadElapsed = 0
	self.reloadWasEmpty = self.ammo[id] == 0
	self.fireBuffer = 0
	self.remotes.Reload:FireServer()
end

function WeaponController:_clearAnimations()
	self.reloading = false
	self.reloadElapsed = 0
	self.swing = nil
	local viewmodel = self.viewmodel
	viewmodel:SetLayer("Reload", nil)
	viewmodel:SetLayer("Swing", nil)
	viewmodel:SetGroupOffset("Magazine", nil)
	viewmodel:SetGroupOffset("LeftArm", nil)
	self.hud:SetReload(nil)
end

function WeaponController:_finishReload()
	local def = self.def
	self.ammo[self.equippedId] = def.MagazineSize
	self:_clearAnimations()
	self.hud:SetAmmo(def.MagazineSize, def.MagazineSize)
end

function WeaponController:_animateReload(previous: number, t: number)
	local viewmodel = self.viewmodel
	local info = self.item.Reload
	local T = RELOAD_STYLES[info.Style]

	-- Tilt the gun to present the magazine, then bring it back.
	local tilt = smoothstep(0, T.TiltIn, t) * (1 - smoothstep(T.TiltOutStart, 1, t))
	viewmodel:SetLayer("Reload", info.TiltPosition * tilt, info.TiltRotation * tilt)

	-- Old mag drops (accelerating), new mag comes in (decelerating).
	local drop
	if t < T.MagInStart then
		local out = math.clamp((t - T.MagOutStart) / (T.MagOutEnd - T.MagOutStart), 0, 1)
		drop = info.MagDrop * out * out
	else
		drop = info.MagDrop * (1 - smoothstep(T.MagInStart, T.MagInEnd, t))
	end
	local magOffset = info.MagAxis * drop
	viewmodel:SetGroupOffset("Magazine", CFrame.new(magOffset))

	-- Two-handed: the left hand travels to the mag, carries it out and back in, returns.
	if T.ReachStart and info.HandToMag then
		local reach = smoothstep(T.ReachStart, T.ReachEnd, t) * (1 - smoothstep(T.ReturnStart, T.ReturnEnd, t))
		viewmodel:SetGroupOffset("LeftArm", CFrame.new(info.HandToMag * reach + magOffset))
	end

	if crossed(previous, t, T.MagOutStart) then
		self:_weaponSound("MagOut")
	end
	if crossed(previous, t, T.MagInEnd) then
		self:_weaponSound("MagIn")
		viewmodel:Kick(Vector3.new(0, 0.03, 0), Vector3.new(-3, 0, 0))
	end
	if self.reloadWasEmpty and crossed(previous, t, T.RackEnd) then
		self:_weaponSound("SlideRack")
		viewmodel:Kick(Vector3.new(0, 0, 0.04), Vector3.new(2, 0, -2))
	end
end

-- How far the slide / bolt sits back right now.
function WeaponController:_blowback(t: number?): number
	local R = self.def.Recoil
	local travel = R.BlowbackTravel
	if self.reloading and self.reloadWasEmpty and t then
		local T = RELOAD_STYLES[self.item.Reload.Style]
		return travel * (1 - smoothstep(T.RackStart, T.RackEnd, t)) -- held open, then released
	end
	if self.ammo[self.equippedId] <= 0 then
		return travel -- holds open on empty
	end
	if self.blowbackTimer < R.BlowbackReturnTime then
		return travel * (1 - self.blowbackTimer / R.BlowbackReturnTime)
	end
	return 0
end

--------------------------------------------------------------------------------
-- Replicated shots from other players (visual only)
--------------------------------------------------------------------------------
function WeaponController:_onReplicatedShot(shooter: Player, weaponId: string, origin: Vector3, direction: Vector3)
	if shooter == Players.LocalPlayer then
		return
	end
	local def = self.config.Weapons[weaponId]
	if not def or def.Kind ~= "Gun" then
		return
	end
	self.bullets:Spawn({
		origin = origin,
		direction = direction,
		speed = def.BulletSpeed,
		range = def.Range,
		visualStart = origin,
		style = def.Bullet,
		ignore = { shooter.Character },
	})

	local sounds = self.sounds[weaponId]
	local fire = sounds and sounds.Fire
	if fire then
		-- 3D sound at the shooter's position.
		local attachment = Instance.new("Attachment")
		attachment.WorldPosition = origin
		attachment.Parent = Workspace.Terrain
		local sound = fire:Clone()
		sound.Parent = attachment
		sound:Play()
		task.delay(3, function()
			attachment:Destroy()
		end)
	end
end

--------------------------------------------------------------------------------
-- Aiming down sights
--------------------------------------------------------------------------------
function WeaponController:_wantsAim(): boolean
	local def = self.def
	if not def or not def.Aim or not (self.item and self.item.Aim) then
		return false
	end
	if self.drawTimer > 0 or self.reloading then
		return false
	end
	if self.config.Aiming.Mode == "Toggle" then
		return self.aimToggled
	end
	return self.aimHeld
end

-- Pushes the current aim blend to the viewmodel, camera zoom, crosshair and mouse sensitivity.
function WeaponController:_applyAim()
	local alpha = self.aimAlpha
	local aim = self.def and self.def.Aim
	self.viewmodel:SetAim(alpha)
	self.camera:SetAim(if aim then aim.Fov else nil, if aim then alpha else 0)
	self.hud:SetAimAlpha(if aim then alpha else 0)

	-- Full-screen scope (sniper): once fully scoped, show the overlay and hide the gun.
	local overlay = aim ~= nil and aim.Overlay == true and alpha >= 0.95
	self.hud:SetScope(overlay)
	self.viewmodel:SetHidden(overlay)

	if not self.config.Aiming.ScaleSensitivity then
		return
	end
	if alpha > 0 and aim then
		self.baseSensitivity = self.baseSensitivity or UserInputService.MouseDeltaSensitivity
		-- Scale by the zoom so the same mouse movement covers the same part of the screen.
		local baseFov = if self.movement then self.movement.config.Camera.BaseFov else 70
		local ratio = math.tan(math.rad(aim.Fov) / 2) / math.tan(math.rad(baseFov) / 2)
		local scale = 1 + (ratio - 1) * alpha
		pcall(function()
			UserInputService.MouseDeltaSensitivity = self.baseSensitivity * scale
		end)
	elseif self.baseSensitivity then
		local base = self.baseSensitivity
		self.baseSensitivity = nil
		pcall(function()
			UserInputService.MouseDeltaSensitivity = base
		end)
	end
end

--------------------------------------------------------------------------------
-- Per-frame
--------------------------------------------------------------------------------
function WeaponController:_update(dt: number)
	local def = self.def
	if not def then
		return
	end
	dt = math.min(dt, 0.1)
	self.drawTimer = math.max(0, self.drawTimer - dt)
	self.fireCooldown = math.max(0, self.fireCooldown - dt)
	self.fireBuffer = math.max(0, self.fireBuffer - dt)
	self.sinceShot += dt

	if self.autoReloadTimer then
		self.autoReloadTimer -= dt
		if self.autoReloadTimer <= 0 then
			self.autoReloadTimer = nil
			self:Reload()
		end
	end

	-- Aim blend (in over Aim.Time, out at the same rate).
	local aimTarget = if self:_wantsAim() then 1 else 0
	if def.Aim and self.aimAlpha ~= aimTarget then
		local step = dt / def.Aim.Time
		self.aimAlpha = if aimTarget > self.aimAlpha
			then math.min(aimTarget, self.aimAlpha + step)
			else math.max(aimTarget, self.aimAlpha - step)
		self:_applyAim()
	end

	-- No running and gunning: sprint is blocked right after shooting and while aiming.
	if self.movement then
		local SB = self.config.SprintBlock
		local blocked = self.sinceShot < SB.AfterShot or (SB.WhileAiming and self.aimAlpha > 0)
		self.movement:SetSprintBlocked("Weapon", blocked)
	end

	-- Buffered clicks fire the moment we're ready; holding repeats for auto guns and the knife.
	local holdRepeats = def.Kind == "Melee" or def.FireMode == "Auto"
	if self:_ready() then
		if self.fireBuffer > 0 then
			self:_primary(false)
		elseif self.triggerHeld and holdRepeats then
			self:_primary(true)
		end
	end

	if def.Kind == "Melee" then
		self:_animateSwing(dt)
		self.hud:SetSpread(0)
		return
	end

	self.bloom = math.max(0, self.bloom - def.Spread.Recovery * dt)

	if self.flashTimer > 0 then
		self.flashTimer -= dt
		if self.flashTimer <= 0 then
			self.viewmodel:SetGroupVisible("Flash", false)
		end
	end

	local reloadT = nil
	if self.reloading then
		local previous = self.reloadElapsed / def.ReloadTime
		self.reloadElapsed += dt
		reloadT = math.min(self.reloadElapsed / def.ReloadTime, 1)
		self:_animateReload(previous, reloadT)
		self.hud:SetReload(reloadT)
	end

	self.blowbackTimer += dt
	self.viewmodel:SetGroupOffset(def.Recoil.BlowbackGroup, CFrame.new(0, 0, self:_blowback(reloadT)))

	if reloadT and reloadT >= 1 then
		self:_finishReload()
	end

	self.hud:SetSpread(self:_currentSpread())
end

function WeaponController:Destroy()
	self:Detach()
	RunService:UnbindFromRenderStep(BIND_NAME)
	ContextActionService:UnbindAction(ACTION_SLOT)
	ContextActionService:UnbindAction(ACTION_RELOAD)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self.hud:Destroy()
	self.bullets:Destroy()
	self.damageNumbers:Destroy()
end

return WeaponController
