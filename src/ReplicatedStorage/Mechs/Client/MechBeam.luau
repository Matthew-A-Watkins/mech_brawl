--[[
	MechBeam
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechBeam

	Lance Beam (WeaponConfig.Weapons.MechBeam), on the right arm or the shoulder mount.
	Hold the trigger: a continuous beam from the muzzle to whatever is under the
	crosshair. Every TickInterval it reports what it's touching (Beam remote); the
	server validates it and ramps the damage while it stays on the same target. Heat
	builds while it's on (Heat.PerSecond); at 100% it overheats and locks until cool.

	The beam you see is drawn here every frame; other players see it from the mech's
	BeamOn / BeamEnd attributes (MechAnimator).
]]

local Workspace = game:GetService("Workspace")

local MechBeam = {}
MechBeam.__index = MechBeam

function MechBeam.new(weaponId: string, weaponConfig, deps)
	local self = setmetatable({}, MechBeam)
	self.id = weaponId
	self.def = weaponConfig.Weapons[weaponId]
	self.weapons = deps.weapons
	self.camera = deps.camera
	self.active = false
	self.triggerHeld = false
	self.on = false
	self.tick = 0
	self.spin = 0
	self.heat = 0
	self.overheated = false
	self.sinceOn = math.huge
	self.params = RaycastParams.new()
	self.params.FilterType = Enum.RaycastFilterType.Exclude
	return self
end

function MechBeam:Attach(mech: Model, character: Model, _controller, muzzleName: string, primary: boolean)
	self.mech = mech
	self.character = character
	self.primary = primary
	self.muzzle = mech:FindFirstChild(muzzleName, true)
	self.params.FilterDescendantsInstances = {
		mech,
		character,
		Workspace.CurrentCamera,
		self.weapons.bullets:GetFolder(),
	}
	if self.detachedAt then
		self:_cool(os.clock() - self.detachedAt)
		self.detachedAt = nil
	end
	self.active = true
	self.triggerHeld = false
	if primary then
		local hud = self.weapons.hud
		hud:SetVisible(true)
		hud:SetWeapon(self.def.DisplayName, true, false)
		hud:SetAimAlpha(0)
		hud:SetScope(false)
		hud:SetSpread(0.5)
	end
end

function MechBeam:Detach()
	if not self.active then
		return
	end
	self:_setOn(false)
	self.active = false
	self.detachedAt = os.clock()
	if self.primary then
		self.weapons.hud:SetVisible(false)
	end
	self.mech = nil
end

function MechBeam:SetTrigger(held: boolean)
	self.triggerHeld = held
end

function MechBeam:GetReady(): number
	return if self.overheated then 0 else 1
end

function MechBeam:_visual(): BasePart
	local part = self.beamPart
	if not part then
		part = Instance.new("Part")
		part.Name = "LanceBeam"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Color = self.def.Color
		part.Shape = Enum.PartType.Cylinder
		self.beamPart = part
	end
	return part
end

function MechBeam:_setOn(on: boolean)
	if self.on == on then
		return
	end
	self.on = on
	if on then
		self.tick = 0
		self.weapons:PlaySound(self.id, "Fire")
	else
		if self.beamPart then
			self.beamPart.Parent = nil
		end
		self.weapons.remotes.Beam:FireServer(self.id) -- off
	end
end

function MechBeam:_cool(dt: number)
	local H = self.def.Heat
	self.sinceOn += dt
	if self.overheated then
		self.heat = math.max(0, self.heat - H.OverheatCoolRate * dt)
		if self.heat <= 0 then
			self.overheated = false
		end
	elseif self.sinceOn >= H.CoolDelay then
		self.heat = math.max(0, self.heat - H.CoolRate * dt)
	end
end

function MechBeam:Update(dt: number, blocked: boolean?)
	if not self.active then
		return
	end
	local def = self.def
	local wants = self.triggerHeld and not self.overheated and not blocked and self.muzzle ~= nil
	self:_setOn(wants)
	if not wants then
		self:_cool(dt)
		return
	end

	self.sinceOn = 0
	self.heat = math.min(1, self.heat + def.Heat.PerSecond * dt)
	if self.heat >= 1 then
		self.overheated = true
		self:_setOn(false)
		self.camera:Kick(Vector3.new(1.5, 0, 0.8))
		self.weapons:PlaySound(self.id, "Overheat")
		return
	end

	-- Aim: camera ray finds the point under the crosshair; the beam runs muzzle -> there.
	local origin = self.muzzle.Position
	local cameraCFrame = Workspace.CurrentCamera.CFrame
	local aim = Workspace:Raycast(cameraCFrame.Position, cameraCFrame.LookVector * (def.Range + 40), self.params)
	local aimPoint = if aim then aim.Position else cameraCFrame.Position + cameraCFrame.LookVector * (def.Range + 40)
	local toAim = aimPoint - origin
	local direction = if toAim.Magnitude > 1 then toAim.Unit else cameraCFrame.LookVector
	local result = Workspace:Raycast(origin, direction * def.Range, self.params)
	local endPoint = if result then result.Position else origin + direction * def.Range

	local part = self:_visual()
	local length = (endPoint - origin).Magnitude
	local pulse = 1 + math.sin(os.clock() * 40) * 0.12
	part.Size = Vector3.new(length, def.Width * pulse, def.Width * pulse)
	part.CFrame = CFrame.lookAt(origin:Lerp(endPoint, 0.5), endPoint) * CFrame.Angles(0, math.pi / 2, 0)
	part.Parent = Workspace.CurrentCamera
	self.camera:Kick(Vector3.new(0.04, (math.random() - 0.5) * 0.06, 0))

	self.tick -= dt
	if self.tick <= 0 then
		self.tick += def.TickInterval
		self.tick = math.max(self.tick, 0)
		self.weapons.remotes.Beam:FireServer(
			self.id,
			origin,
			direction,
			if result then result.Instance else nil,
			if result then result.Position else nil
		)
		if result then
			self.weapons.bullets:Impact(result.Position, result.Normal, def.Color, 0.5)
		end
	end
end

return MechBeam
