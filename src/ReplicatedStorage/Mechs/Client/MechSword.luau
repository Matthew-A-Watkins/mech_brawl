--[[
	MechSword
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > MechSword

	Arc Blade (KitConfig.Sword), replacing the minigun:
	  * Slash (left click, hold to keep swinging): every SwingInterval; swings alternate
	    direction. Each swing lunges you forward (SwingLunge, added to your speed - the
	    dash meter isn't touched). The hit is sent HitDelay after the click (Melee "Swing").
	  * Parry (right click, or F with the Barrier): a ParryWindow in which bullets from
	    the front deflect back at the shooter (server side). Cooldown between parries.
	  * Dash slash: while dashing, anything you pass through is cut (Melee "DashSlash").

	MechAnimator reads swingTime / swingIndex / parryTime (via MechClient) for the poses.
]]

local Workspace = game:GetService("Workspace")

local MechSword = {}
MechSword.__index = MechSword

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

-- deps = { kit = KitConfig, remotes = mech remotes, camera = MechCamera, play = (name) -> () }
function MechSword.new(deps)
	local self = setmetatable({}, MechSword)
	self.kit = deps.kit
	self.remotes = deps.remotes
	self.camera = deps.camera
	self.play = deps.play
	self.active = false
	self.triggerHeld = false
	self.spin = 0
	self.heat = 0
	self.overheated = false
	self.lastSwing = -math.huge
	self.swingIndex = 0
	self.pendingHit = nil
	self.lastParry = -math.huge
	self.dashSlashTimer = 0
	return self
end

function MechSword:Attach(mech: Model, _character: Model, controller)
	self.mech = mech
	self.controller = controller
	self.active = true
	self.triggerHeld = false
	self.pendingHit = nil
end

function MechSword:Detach()
	self.active = false
	self.triggerHeld = false
	self.mech = nil
	self.controller = nil
end

function MechSword:SetTrigger(held: boolean)
	self.triggerHeld = held
end

function MechSword:GetReady(): number
	local S = self.kit.Sword
	return math.clamp((os.clock() - self.lastParry) / S.Parry.Cooldown, 0, 1)
end

function MechSword:_origin(): Vector3?
	local mech = self.mech
	local hull = mech and mech:FindFirstChild("Hull")
	if hull and hull:IsA("BasePart") then
		return hull.Position
	end
	return mech and mech.PrimaryPart and mech.PrimaryPart.Position
end

function MechSword:Parry()
	local S = self.kit.Sword
	local now = os.clock()
	if not self.active or now - self.lastParry < S.Parry.Cooldown then
		return
	end
	self.lastParry = now
	self.remotes.Parry:FireServer()
	self.camera:FovPunch(-1.5)
	self.play("Parry")
end

function MechSword:_swing()
	local S = self.kit.Sword
	local now = os.clock()
	if now - self.lastSwing > S.ComboResetTime then
		self.swingIndex = 0
	end
	self.swingIndex += 1
	self.lastSwing = now
	self.pendingHit = now + S.HitDelay

	local look = flat(Workspace.CurrentCamera.CFrame.LookVector)
	if self.controller then
		self.controller.velocity += look * S.SwingLunge -- lunge; the dash meter isn't touched
	end
	local side = if self.swingIndex % 2 == 1 then 1 else -1
	self.camera:Kick(Vector3.new(-0.6, side * 1.4, side * 1.2))
	self.play("Swing")
end

-- Seconds since the current swing started (nil when not swinging), for the animator.
function MechSword:GetSwingTime(): number?
	local t = os.clock() - self.lastSwing
	return if t < self.kit.Sword.SwingInterval + 0.15 then t else nil
end

function MechSword:GetParryTime(): number?
	local t = os.clock() - self.lastParry
	return if t < self.kit.Sword.Parry.Window + 0.15 then t else nil
end

function MechSword:Update(dt: number, blocked: boolean?)
	if not self.active then
		return
	end
	local S = self.kit.Sword
	local now = os.clock()

	if self.triggerHeld and not blocked and now - self.lastSwing >= S.SwingInterval then
		self:_swing()
	end

	local origin = self:_origin()
	if self.pendingHit and now >= self.pendingHit then
		self.pendingHit = nil
		if origin and not blocked then
			self.remotes.Melee:FireServer("Swing", origin, Workspace.CurrentCamera.CFrame.LookVector)
		end
	end

	-- Dash slash: a few checks through every dash.
	local controller = self.controller
	if controller and controller.stateName == "Dashing" and origin and not blocked then
		self.dashSlashTimer -= dt
		if self.dashSlashTimer <= 0 then
			self.dashSlashTimer = 0.08
			self.remotes.Melee:FireServer("DashSlash", origin, Workspace.CurrentCamera.CFrame.LookVector)
		end
	else
		self.dashSlashTimer = 0
	end
end

return MechSword
