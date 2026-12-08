--[[
	MountedGun
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MountedGun

	One mech-mounted gun (WeaponConfig.Weapons.MechMinigun / MechShotgun): the laser
	minigun on the right arm, or the Scatter Cannon on the arm or the left-shoulder
	mount. MechClient owns the buttons and calls SetTrigger.

	  Auto (minigun): hold; the barrels spin up over SpinUpTime, then it fires
	                  FireInterval-spaced bolts. Heat: each bolt adds Heat.PerShot;
	                  at 100% it overheats and is locked until fully cooled.
	  Semi (shotgun): each press fires one blast of Pellets bolts spread over
	                  PelletSpread degrees, then waits FireInterval.

	Bolts leave the muzzle toward whatever is under the crosshair (a camera ray finds
	the aim point), and go through the same server checks / hit reports as every gun.

	Feel (MechFX, scaled by the mech's Weapon stars): muzzle flash and light, glowing
	casings spat out of the minigun, thicker / hotter tracers (trails at 3+ stars),
	spark-spraying impacts, and a heavier camera kick.
]]

local Workspace = game:GetService("Workspace")

local MechFX = require(script.Parent:WaitForChild("MechFX"))

local TAU = math.pi * 2
local MAX_SHOTS_PER_FRAME = 3

local function spreadDirection(base: CFrame, degrees: number): Vector3
	local angle = math.rad(degrees) * math.sqrt(math.random())
	local roll = math.random() * TAU
	return (base.Rotation * CFrame.Angles(0, 0, roll) * CFrame.Angles(angle, 0, 0)).LookVector
end

local MountedGun = {}
MountedGun.__index = MountedGun

-- deps = { weapons = WeaponController, camera = MechCamera, mechConfig = MechConfig }
function MountedGun.new(weaponId: string, weaponConfig, deps)
	local self = setmetatable({}, MountedGun)
	self.id = weaponId
	self.def = weaponConfig.Weapons[weaponId]
	self.weapons = deps.weapons
	self.camera = deps.camera
	self.mechConfig = deps.mechConfig
	self.active = false
	self.triggerHeld = false
	self.pressBuffer = 0
	self.spin = 0
	self.cooldown = 0
	self.bloom = 0
	self.heat = 0
	self.overheated = false
	self.sinceShot = math.huge
	self.params = RaycastParams.new()
	self.params.FilterType = Enum.RaycastFilterType.Exclude
	return self
end

-- `primary`: this gun drives the crosshair / weapon name on the HUD.
function MountedGun:Attach(mech: Model, character: Model, controller, muzzleName: string, primary: boolean)
	self.mech = mech
	self.character = character
	self.controller = controller
	self.primary = primary
	self.muzzle = mech:FindFirstChild(muzzleName, true)
	self.params.FilterDescendantsInstances = {
		mech,
		character,
		Workspace.CurrentCamera,
		self.weapons.bullets:GetFolder(),
	}
	self.spin = 0
	self.cooldown = 0
	self.bloom = 0
	self.triggerHeld = false
	self.pressBuffer = 0
	-- Heat carries over (the server remembers it too); cool for the time spent outside.
	if self.detachedAt then
		self:_cool(os.clock() - self.detachedAt)
		self.detachedAt = nil
	end
	self.active = true

	if primary then
		local hud = self.weapons.hud
		hud:SetVisible(true)
		hud:SetWeapon(self.def.DisplayName, true, false)
		hud:SetAimAlpha(0)
		hud:SetScope(false)
	end
end

function MountedGun:Detach()
	if not self.active then
		return
	end
	self.active = false
	self.spin = 0
	self.triggerHeld = false
	self.detachedAt = os.clock()
	self.mech = nil
	self.controller = nil
	if self.primary then
		self.weapons.hud:SetVisible(false)
	end
end

function MountedGun:SetTrigger(held: boolean)
	if held and not self.triggerHeld then
		self.pressBuffer = self.def.FireBuffer or 0
		self.pressed = true
	end
	self.triggerHeld = held
end

-- 0..1: how ready the next shot is (semi guns), for the HUD.
function MountedGun:GetReady(): number
	if self.overheated then
		return 0
	end
	return 1 - math.clamp(self.cooldown / self.def.FireInterval, 0, 1)
end

function MountedGun:_currentSpread(): number
	local S = self.def.Spread
	local spread = S.Base + self.bloom
	local controller = self.controller
	if controller then
		spread += S.Moving * math.clamp(controller:GetSpeed() / controller.config.Ground.SprintSpeed, 0, 1.5)
		if not controller.grounded then
			spread += S.Air
		end
	end
	return math.min(spread, S.Max)
end

function MountedGun:_aim(origin: Vector3): CFrame
	local def = self.def
	local cameraCFrame = Workspace.CurrentCamera.CFrame
	local aim = Workspace:Raycast(cameraCFrame.Position, cameraCFrame.LookVector * def.Range, self.params)
	local aimPoint = if aim then aim.Position else cameraCFrame.Position + cameraCFrame.LookVector * def.Range
	local toAim = aimPoint - origin
	if toAim.Magnitude < 1 then
		toAim = cameraCFrame.LookVector
	end
	return CFrame.lookAt(origin, origin + toAim)
end

function MountedGun:_shoot(origin: Vector3, direction: Vector3)
	local def = self.def
	local weapons = self.weapons
	local shotId = weapons:NextShotId()
	weapons.remotes.Fire:FireServer(shotId, origin, direction, self.id)
	weapons.bullets:Spawn({
		origin = origin,
		direction = direction,
		speed = def.BulletSpeed,
		range = def.Range,
		visualStart = origin,
		style = MechFX.BulletStyle(def.Bullet, MechFX.Stars(self.mech, "Weapon")),
		ignore = { self.mech, self.character },
		onHit = function(result: RaycastResult)
			weapons:ReportHit(shotId, result)
		end,
	})
end

function MountedGun:_fire()
	local def = self.def
	local muzzle = self.muzzle
	if not muzzle then
		return
	end
	local origin = muzzle.Position
	local base = self:_aim(origin)
	local stars = MechFX.Stars(self.mech, "Weapon")
	local power = MechFX.Power(stars)

	if def.Pellets then
		for _ = 1, def.Pellets do
			self:_shoot(origin, spreadDirection(base, def.PelletSpread))
		end
		local kick = (def.Recoil or 2) * (1 + 0.6 * power)
		self.camera:Kick(Vector3.new(kick, (math.random() * 2 - 1) * kick * 0.4, (math.random() * 2 - 1) * kick * 0.3))
		self.camera:FovPunch(1.5 + power)
		MechFX.MuzzleFlash(base, def.Bullet.Color, stars, 1.6)
	else
		self:_shoot(origin, spreadDirection(base, self:_currentSpread()))
		self.bloom = math.min(self.bloom + def.Spread.PerShot, def.Spread.Max)
		local shake = self.mechConfig.MechCamera.FireShake * (0.8 + 0.4 * power)
		self.camera:Kick(Vector3.new(shake, (math.random() * 2 - 1) * shake * 0.6, (math.random() * 2 - 1) * shake * 0.4))
		MechFX.MuzzleFlash(base, def.Bullet.Color, stars, 0.9)
		if def.Heat then
			MechFX.Casing(muzzle.CFrame * CFrame.new(0, 0.6, 3), def.Bullet.Color, stars)
		end
	end

	self.sinceShot = 0
	if def.Heat then
		self.heat = math.min(1, self.heat + def.Heat.PerShot)
		if self.heat >= 1 then
			self:_overheat()
		end
	end
	self.weapons:PlaySound(self.id, "Fire")
end

function MountedGun:_overheat()
	self.overheated = true
	self.heat = 1
	local shake = self.mechConfig.MechCamera.OverheatShake
	self.camera:Kick(Vector3.new(shake, 0, shake * 0.5))
	self.weapons:PlaySound(self.id, "Overheat")
end

function MountedGun:_cool(dt: number)
	local H = self.def.Heat
	self.sinceShot += dt
	if not H then
		return
	end
	if self.overheated then
		self.heat = math.max(0, self.heat - H.OverheatCoolRate * dt)
		if self.heat <= 0 then
			self.overheated = false
		end
	elseif self.sinceShot >= H.CoolDelay then
		self.heat = math.max(0, self.heat - H.CoolRate * dt)
	end
end

-- Call every frame while piloting. `blocked` (stunned): nothing fires, barrels wind down.
function MountedGun:Update(dt: number, blocked: boolean?)
	if not self.active then
		return
	end
	local def = self.def
	self:_cool(dt)
	self.bloom = math.max(0, self.bloom - def.Spread.Recovery * dt)
	self.cooldown -= dt
	self.pressBuffer = math.max(0, self.pressBuffer - dt)

	if def.FireMode == "Auto" then
		local wantsFire = self.triggerHeld and not self.overheated and not blocked
		if def.SpinUpTime then
			if wantsFire then
				self.spin = math.min(1, self.spin + dt / def.SpinUpTime)
			else
				self.spin = math.max(0, self.spin - dt / def.SpinDownTime)
			end
		else
			self.spin = if wantsFire then 1 else 0
		end
		if wantsFire and self.spin >= 1 then
			local shots = 0
			while self.cooldown <= 0 and shots < MAX_SHOTS_PER_FRAME and not self.overheated do
				self:_fire()
				self.cooldown += def.FireInterval
				shots += 1
			end
		end
		self.cooldown = math.max(self.cooldown, -def.FireInterval)
	else
		-- Semi: one shot per press (a press slightly early is buffered).
		self.cooldown = math.max(self.cooldown, 0)
		if self.pressed and self.cooldown <= 0 and not self.overheated and not blocked then
			self.pressed = false
			self:_fire()
			self.cooldown = def.FireInterval
		elseif self.pressed and self.pressBuffer <= 0 then
			self.pressed = false
		end
	end

	if self.primary then
		self.weapons.hud:SetSpread(self:_currentSpread())
	end
end

return MountedGun
