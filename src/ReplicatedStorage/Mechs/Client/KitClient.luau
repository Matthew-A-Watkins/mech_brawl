--[[
	KitClient
	Type:     ModuleScript
	Location: ReplicatedStorage > Mechs > Client > KitClient

	The pilot's side of the mech kit, everything except the weapons:
	  Special (R)  Swarm Rockets: hold to lock targets near the crosshair (markers),
	               release to fire. Sunder Laser: press to charge (slowed), fires itself
	               after ChargeTime. Dome / Drones / EMP: press. Cooldown from the
	               mech's SpecialReadyAt (server time) - shown on the HUD.
	  Barrier      hold (right click) -> Barrier(up); slowed while it's raised.
	  Ram Dash     while dashing, anything you're about to hit (a mech or a character,
	               never a wall) -> Melee("Impact") and the dash ends in a rebound.
	  Blink        tells the server so other players see the flash.
	  Status       EMP stun on your mech: dash / jets / stomp locked, half speed,
	               weapons blocked (MechClient asks IsBlocked). EMP slow on foot: slower
	               pilot + screen static.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(Mechs.Kit:WaitForChild("KitConfig"))

local KitClient = {}
KitClient.__index = KitClient

local MARKER_COLOR = Color3.fromRGB(255, 170, 60)

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

-- deps = { remotes, camera = MechCamera, play = (name) -> (), effects = KitEffects }
function KitClient.new(deps)
	local self = setmetatable({}, KitClient)
	self.remotes = deps.remotes
	self.camera = deps.camera
	self.play = deps.play
	self.effects = deps.effects
	self.session = nil
	self.localReadyAt = 0
	self.targetCache = {}
	self.targetCacheTime = -math.huge
	self.markers = {}

	-- Screen static while slowed by an EMP on foot.
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "EmpStatic"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 40
	gui.Enabled = false
	self.staticBars = {}
	for _ = 1, 14 do
		local bar = Instance.new("Frame")
		bar.BorderSizePixel = 0
		bar.BackgroundColor3 = Color3.fromRGB(170, 220, 255)
		bar.Parent = gui
		table.insert(self.staticBars, bar)
	end
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Text = "EMP"
	label.Font = Enum.Font.GothamBlack
	label.TextSize = 28
	label.TextColor3 = Color3.fromRGB(150, 210, 255)
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 90)
	label.Size = UDim2.fromOffset(200, 34)
	label.Parent = gui
	gui.Parent = playerGui
	self.staticGui = gui
	return self
end

--------------------------------------------------------------------------------
-- Session
--------------------------------------------------------------------------------
function KitClient:Attach(mech: Model, character: Model, controller, loadout, mounts)
	self:Detach()
	local s = {
		mech = mech,
		character = character,
		controller = controller,
		loadout = loadout,
		mounts = mounts,
		connections = {},
		barrierHeld = false,
		barrierSent = false,
		impactSent = false,
		locking = nil,
		charge = nil,
	}
	self.session = s
	table.insert(
		s.connections,
		controller.DashStarted:Connect(function()
			s.impactSent = false
		end)
	)
	table.insert(
		s.connections,
		controller.Blinked:Connect(function(from, to)
			self.effects:Blink(from, to, (s.mech and s.mech:GetAttribute("KitMovementStars")) or 1)
			self.remotes.Effect:FireServer("Blink", from, to)
			self.camera:FovPunch(6)
			self.play("Blink")
			if loadout.Weapon == "Sword" then
				self.remotes.Melee:FireServer("DashSlash", to, Workspace.CurrentCamera.CFrame.LookVector)
			end
		end)
	)
end

function KitClient:Detach()
	local s = self.session
	if not s then
		return
	end
	self.session = nil
	for _, connection in s.connections do
		connection:Disconnect()
	end
	if s.barrierSent then
		self.remotes.Barrier:FireServer(false)
	end
	if s.controller.body then
		s.controller:SetAbilityLocked("Stun", false)
		s.controller:SetSpeedMultiplier("Stun", nil)
		s.controller:SetSpeedMultiplier("Barrier", nil)
		s.controller:SetSpeedMultiplier("Laser", nil)
	end
	self:_clearMarkers()
end

function KitClient:IsStunned(): boolean
	local s = self.session
	return s ~= nil and MechKit.IsStunned(s.mech)
end

-- Anything that stops weapons / abilities right now.
function KitClient:IsBlocked(): boolean
	return self:IsStunned()
end

function KitClient:SetBarrierHeld(held: boolean)
	local s = self.session
	if s then
		s.barrierHeld = held
	end
end

--------------------------------------------------------------------------------
-- Special
--------------------------------------------------------------------------------
function KitClient:SpecialReady(): number
	local s = self.session
	if not s then
		return 0
	end
	local special = s.loadout.Special
	local def = KitConfig[special]
	if not def then
		return 0
	end
	local cooldown = def.Cooldown * MechKit.Scale(s.mech).SpecialCooldown
	local readyAt = math.max(s.mech:GetAttribute("SpecialReadyAt") or 0, self.localReadyAt)
	local remaining = readyAt - MechKit.Now()
	return 1 - math.clamp(remaining / cooldown, 0, 1), math.max(0, remaining)
end

function KitClient:_activate(payload)
	local s = self.session
	local def = KitConfig[s.loadout.Special]
	self.localReadyAt = MechKit.Now() + def.Cooldown * MechKit.Scale(s.mech).SpecialCooldown
	self.remotes.Ability:FireServer("Activate", payload)
	self.play("Special")
end

function KitClient:SpecialInput(began: boolean)
	local s = self.session
	if not s or s.loadout.Special == "None" then
		return
	end
	local special = s.loadout.Special
	if began then
		if self:IsBlocked() or self:SpecialReady() < 1 or s.charge or s.locking then
			return
		end
		if special == "Rockets" then
			s.locking = { started = os.clock(), targets = {}, candidate = nil, candidateTime = 0 }
		elseif special == "LaserPulse" then
			self:_activate(nil)
			s.charge = { started = os.clock() }
			s.controller:SetSpeedMultiplier("Laser", KitConfig.LaserPulse.ChargeSpeedMultiplier)
		else
			self:_activate(nil)
			if special == "Emp" then
				self.camera:Kick(Vector3.new(-2, 0, 1.5))
			end
		end
	elseif special == "Rockets" and s.locking then
		self:_fireRockets()
	end
end

function KitClient:_fireRockets()
	local s = self.session
	local locking = s.locking
	s.locking = nil
	self:_clearMarkers()
	if self:IsBlocked() then
		return
	end
	self:_activate({ targets = locking.targets, direction = Workspace.CurrentCamera.CFrame.LookVector })
	self.camera:Kick(Vector3.new(-1.2, 0, 0))
end

-- Possible lock targets: other mechs and living characters (refreshed now and then).
function KitClient:_candidates(): { Model }
	local now = os.clock()
	if now - self.targetCacheTime < 0.5 then
		return self.targetCache
	end
	self.targetCacheTime = now
	local list = {}
	local s = self.session
	local mechs = Workspace:FindFirstChild("Mechs")
	if mechs then
		for _, mech in mechs:GetChildren() do
			if mech:IsA("Model") and mech ~= s.mech and not mech:GetAttribute("Destroyed") then
				table.insert(list, mech)
			end
		end
	end
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("Humanoid") and descendant.Health > 0 then
			local model = descendant.Parent
			if model and model:IsA("Model") and model ~= s.character and not model:GetAttribute("IsMech") then
				local seat = descendant.SeatPart
				if not (seat and seat:GetAttribute("MechSeat")) then
					table.insert(list, model)
				end
			end
		end
	end
	self.targetCache = list
	return list
end

local function aimPoint(model: Model): Vector3?
	local hull = model:FindFirstChild("Hull")
	if hull and hull:IsA("BasePart") then
		return hull.Position
	end
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

function KitClient:_marker(model: Model, locked: boolean)
	local marker = self.markers[model]
	if not marker then
		marker = Instance.new("BillboardGui")
		marker.Name = "RocketLock"
		marker.AlwaysOnTop = true
		marker.Size = UDim2.fromOffset(46, 46)
		local frame = Instance.new("Frame")
		frame.BackgroundTransparency = 1
		frame.Size = UDim2.fromScale(1, 1)
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 3
		stroke.Color = MARKER_COLOR
		stroke.Parent = frame
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = frame
		frame.Parent = marker
		marker.Adornee = model:FindFirstChild("Hull") or model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
		marker.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
		self.markers[model] = marker
	end
	local stroke = marker:FindFirstChildWhichIsA("Frame"):FindFirstChildWhichIsA("UIStroke")
	stroke.Transparency = if locked then 0 else 0.55
	marker.Size = if locked then UDim2.fromOffset(46, 46) else UDim2.fromOffset(64, 64)
end

function KitClient:_clearMarkers()
	for _, marker in self.markers do
		marker:Destroy()
	end
	table.clear(self.markers)
end

function KitClient:_updateLocking(dt: number)
	local s = self.session
	local locking = s.locking
	local R = KitConfig.Rockets
	if self:IsBlocked() then
		s.locking = nil
		self:_clearMarkers()
		return
	end
	if os.clock() - locking.started >= R.MaxHoldTime then
		self:_fireRockets()
		return
	end
	-- As many locks as the volley has rockets (more with Special stars).
	local maxLocks = MechKit.RocketVolley(s.mech:GetAttribute("KitSpecialStars")).count
	if #locking.targets < maxLocks then
		local camera = Workspace.CurrentCamera.CFrame
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.RespectCanCollide = true
		local best, bestAngle = nil, math.rad(R.LockAngle)
		for _, model in self:_candidates() do
			if not table.find(locking.targets, model) and model.Parent then
				local point = aimPoint(model)
				if point then
					local to = point - camera.Position
					local distance = to.Magnitude
					local angle = math.acos(math.clamp(to.Unit:Dot(camera.LookVector), -1, 1))
					if distance <= R.LockRange and angle < bestAngle then
						params.FilterDescendantsInstances = { s.mech, s.character, model, Workspace:FindFirstChild("Mechs") :: Instance }
						if not Workspace:Raycast(camera.Position, to, params) then
							best, bestAngle = model, angle
						end
					end
				end
			end
		end
		if best ~= locking.candidate then
			if locking.candidate and self.markers[locking.candidate] then
				self.markers[locking.candidate]:Destroy()
				self.markers[locking.candidate] = nil
			end
			locking.candidate = best
			locking.candidateTime = 0
		end
		if best then
			locking.candidateTime += dt
			self:_marker(best, false)
			if locking.candidateTime >= R.LockTime then
				table.insert(locking.targets, best)
				self:_marker(best, true)
				locking.candidate = nil
				self.play("Lock")
			end
		end
	end
end

function KitClient:_updateCharge()
	local s = self.session
	local charge = s.charge
	local L = KitConfig.LaserPulse
	if self:IsBlocked() then
		s.charge = nil
		s.controller:SetSpeedMultiplier("Laser", nil)
		return
	end
	local t = os.clock() - charge.started
	-- The server confirms the charge with LaserCharging. If it never does (it turned
	-- the Activate down, e.g. a stun it saw first), stop charging and give the special
	-- back instead of shuddering into a shot that can't fire.
	if s.mech:GetAttribute("LaserCharging") then
		charge.confirmed = true
	elseif not charge.confirmed and t >= L.ChargeTime * 0.8 then
		s.charge = nil
		s.controller:SetSpeedMultiplier("Laser", nil)
		self.localReadyAt = 0
		return
	end
	-- The charge builds into a violent shudder.
	local build = (t / L.ChargeTime) ^ 2
	self.camera:Kick(Vector3.new((math.random() - 0.5) * 0.5 * build, (math.random() - 0.5) * 0.5 * build, (math.random() - 0.5) * 0.3 * build))
	if t >= L.ChargeTime then
		s.charge = nil
		s.controller:SetSpeedMultiplier("Laser", nil)
		local emitter = s.mech:FindFirstChild("LaserEmitter", true)
		local origin = if emitter and emitter:IsA("BasePart") then emitter.Position else s.mech:GetPivot().Position
		local camera = Workspace.CurrentCamera.CFrame
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { s.mech, s.character, Workspace.CurrentCamera }
		local hit = Workspace:Raycast(camera.Position, camera.LookVector * L.Range, params)
		local target = if hit then hit.Position else camera.Position + camera.LookVector * L.Range
		local direction = (target - origin)
		direction = if direction.Magnitude > 1 then direction.Unit else camera.LookVector
		self.remotes.Ability:FireServer("Fire", { origin = origin, direction = direction })
		self.camera:Kick(Vector3.new(-9, (math.random() - 0.5) * 3, (math.random() - 0.5) * 4))
		self.camera:FovPunch(14)
		self.play("Laser")
	end
end

-- Seconds into the laser charge (nil if not charging), for HUD / animation.
function KitClient:GetChargeTime(): number?
	local s = self.session
	return if s and s.charge then os.clock() - s.charge.started else nil
end

--------------------------------------------------------------------------------
-- Ram Dash contact
--------------------------------------------------------------------------------
function KitClient:_updateImpact()
	local s = self.session
	local controller = s.controller
	if s.loadout.Movement ~= "Impact" or controller.stateName ~= "Dashing" or s.impactSent or not controller.dash then
		return
	end
	local hull = s.mech:FindFirstChild("Hull")
	if not hull or not hull:IsA("BasePart") then
		return
	end
	local I = KitConfig.Impact
	local dir = controller.dash.dir
	local center = hull.Position + dir * (hull.Size.Z / 2 + I.ProbeDistance / 2) - Vector3.new(0, 4, 0)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { s.mech, s.character, Workspace.CurrentCamera }
	local found = false
	for _, part in Workspace:GetPartBoundsInBox(CFrame.lookAt(center, center + dir), Vector3.new(I.Width, I.Height, I.ProbeDistance), params) do
		local node: Instance? = part.Parent
		while node and node ~= Workspace do
			if node:IsA("Model") and (node:GetAttribute("IsMech") or node:FindFirstChildOfClass("Humanoid")) then
				if not node:GetAttribute("Destroyed") then
					found = true
				end
				break
			end
			node = node.Parent
		end
		if found then
			break
		end
	end
	if not found then
		return -- walls (and anything that isn't a target) do nothing
	end
	s.impactSent = true
	local speed = controller.dash.speed
	self.remotes.Melee:FireServer("Impact", hull.Position, dir, speed)
	controller:FinishDash()
	controller.velocity = -dir * speed * I.Rebound
	self.camera:Kick(Vector3.new(-3, 0, 2))
	self.camera:FovPunch(-4)
	self.play("Impact")
end

--------------------------------------------------------------------------------
-- Per frame
--------------------------------------------------------------------------------
function KitClient:Update(dt: number)
	local s = self.session
	if not s then
		return
	end
	local controller = s.controller
	local stunned = self:IsStunned()
	controller:SetAbilityLocked("Stun", stunned)
	controller:SetSpeedMultiplier("Stun", if stunned then KitConfig.Status.StunSpeedMultiplier else nil)

	-- Barrier: send changes; the server may refuse (broken / stunned).
	if s.mounts.RightClick == "Barrier" then
		local want = s.barrierHeld and not stunned
		if want ~= s.barrierSent then
			s.barrierSent = want
			self.remotes.Barrier:FireServer(want)
		end
		local up = s.mech:GetAttribute("BarrierUp") == true
		controller:SetSpeedMultiplier("Barrier", if up then KitConfig.Barrier.SpeedMultiplier else nil)
	end

	if s.locking then
		self:_updateLocking(dt)
	end
	if s.charge then
		self:_updateCharge()
	end
	self:_updateImpact()
end

-- On foot: EMP slow + static.
function KitClient:UpdateOnFoot(dt: number, character: Model?, pilotController)
	local slowUntil = if character then character:GetAttribute("SlowUntil") or 0 else 0
	local slowed = slowUntil > MechKit.Now()
	if pilotController then
		pilotController:SetSpeedMultiplier("Emp", if slowed then character:GetAttribute("SlowMultiplier") or 0.6 else nil)
	end
	self.staticGui.Enabled = slowed
	if slowed then
		for _, bar in self.staticBars do
			if math.random() < 0.5 then
				bar.Position = UDim2.fromScale(math.random() * 0.8, math.random())
				bar.Size = UDim2.new(math.random() * 0.4 + 0.1, 0, 0, math.random(2, 6))
				bar.BackgroundTransparency = 0.5 + math.random() * 0.4
			end
		end
	end
end

return KitClient
