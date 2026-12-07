--[[
	MovementFeedback
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Client > MovementFeedback

	Animation + sound hooks for a Humanoid character. Asset ids come from
	MovementConfig.Feedback; an empty id disables that asset but every hook still
	fires its signal, so you can drive VFX, material-based footsteps, etc.:

		feedback.Footstep:Connect(function(speed, material, intensity) ... end)
		feedback.HardLanding:Connect(function(impactSpeed) ... end)

	Built-in default Animate script keeps handling idle/run/jump/fall; these tracks
	play on top at Action priority.
]]

local Signal = require(script.Parent.Parent.Core.Signal)

local MovementFeedback = {}
MovementFeedback.__index = MovementFeedback

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function MovementFeedback.new(controller, body, config)
	local self = setmetatable({}, MovementFeedback)
	self.controller = controller
	self.body = body
	self.config = config
	self._connections = {}
	self.tracks = {}
	self.sounds = {}

	self.stepDistance = 0
	self.windVolume = 0

	-- Public hooks
	self.Footstep = Signal.new() -- (speed, material, intensity 0..1)
	self.HardLanding = Signal.new() -- (impactSpeed)

	self:_loadAnimations()
	self:_createSounds()
	self:_connect()
	return self
end

function MovementFeedback:_loadAnimations()
	local humanoid = self.body.humanoid
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return
	end
	local looped = { Slide = true, Crouch = true }
	for name, id in self.config.Feedback.Animations do
		if id ~= "" then
			local animation = Instance.new("Animation")
			animation.AnimationId = id
			local ok, track = pcall(function()
				return animator:LoadAnimation(animation)
			end)
			if ok and track then
				track.Priority = Enum.AnimationPriority.Action
				track.Looped = looped[name] == true
				self.tracks[name] = track
			else
				warn("[Movement] Failed to load animation", name, id, track)
			end
		end
	end
end

function MovementFeedback:_createSounds()
	local root = self.body.root
	local looped = { SlideScrape = true, Wind = true }
	for name, id in self.config.Feedback.Sounds do
		if id ~= "" then
			local sound = Instance.new("Sound")
			sound.Name = "Movement_" .. name
			sound.SoundId = id
			sound.Looped = looped[name] == true
			sound.Volume = if looped[name] then 0 else 0.6
			sound.Parent = root
			self.sounds[name] = sound
		end
	end
end

function MovementFeedback:_play(name: string, fadeTime: number?, speed: number?)
	local track = self.tracks[name]
	if track then
		track:Play(fadeTime or 0.1, 1, speed or 1)
	end
end

function MovementFeedback:_stop(name: string, fadeTime: number?)
	local track = self.tracks[name]
	if track and track.IsPlaying then
		track:Stop(fadeTime or 0.15)
	end
end

function MovementFeedback:_sound(name: string, volume: number?, pitch: number?)
	local sound = self.sounds[name]
	if sound then
		if volume then
			sound.Volume = volume
		end
		sound.PlaybackSpeed = pitch or 1
		sound:Play()
	end
end

function MovementFeedback:_connect()
	local controller = self.controller
	local F = self.config.Feedback

	table.insert(
		self._connections,
		controller.StateChanged:Connect(function(newState, oldState)
			if newState == "Crouching" then
				self:_play("Crouch", 0.15)
			elseif oldState == "Crouching" then
				self:_stop("Crouch")
			end
		end)
	)

	table.insert(
		self._connections,
		controller.SlideStarted:Connect(function()
			self:_stop("Crouch", 0.05)
			self:_play("Slide", 0.08)
			local scrape = self.sounds.SlideScrape
			if scrape then
				scrape.Volume = 0
				scrape:Play()
			end
		end)
	)
	table.insert(
		self._connections,
		controller.SlideEnded:Connect(function()
			self:_stop("Slide", 0.15)
			local scrape = self.sounds.SlideScrape
			if scrape then
				scrape:Stop()
			end
		end)
	)

	table.insert(
		self._connections,
		controller.DashStarted:Connect(function()
			self:_play("Dash", 0.05)
			self:_sound("DashWhoosh")
		end)
	)

	table.insert(
		self._connections,
		controller.Jumped:Connect(function(_kind, perfect)
			self:_sound("Jump", 0.5, if perfect then 1.08 else 1)
		end)
	)

	table.insert(
		self._connections,
		controller.Landed:Connect(function(impact, _airTime, bhopped)
			-- First footstep comes quickly after landing.
			self.stepDistance = math.huge
			if bhopped then
				return
			end
			if impact >= F.HardLandSpeed then
				self:_play("Land", 0.05)
				self:_sound("Land", math.clamp(impact / 120, 0.3, 1))
				self.HardLanding:Fire(impact)
			end
		end)
	)
end

-- Call every frame after controller:Step().
function MovementFeedback:Update(dt: number)
	local controller = self.controller
	local F = self.config.Feedback
	local G = self.config.Ground
	local state = controller.stateName
	local speed = controller:GetSpeed()

	-- Footsteps: distance-based, so cadence scales naturally with speed.
	local walking = controller.grounded and (state == "Grounded" or state == "Sprinting" or state == "Crouching")
	if walking and speed > F.FootstepMinSpeed then
		local stride = F.StrideBase + speed * F.StridePerSpeed
		self.stepDistance = math.min(self.stepDistance, stride) + speed * dt
		if self.stepDistance >= stride then
			self.stepDistance = 0
			local intensity = math.clamp((speed - G.WalkSpeed) / (G.SprintSpeed * 1.6 - G.WalkSpeed), 0, 1)
			if state == "Crouching" then
				intensity *= 0.3
			end
			self:_sound(
				"Footstep",
				lerp(F.FootstepVolume.Min, F.FootstepVolume.Max, intensity),
				lerp(F.FootstepPitch.Min, F.FootstepPitch.Max, intensity)
			)
			self.Footstep:Fire(speed, controller.floorMaterial, intensity)
		end
	end

	-- Crouch-walk animation speed follows movement.
	local crouchTrack = self.tracks.Crouch
	if crouchTrack and crouchTrack.IsPlaying then
		crouchTrack:AdjustSpeed(math.clamp(speed / math.max(G.CrouchSpeed, 1e-3), 0, 1.5))
	end

	-- Slide scrape volume follows slide speed.
	local scrape = self.sounds.SlideScrape
	if scrape and scrape.IsPlaying then
		scrape.Volume = F.SlideScrapeVolume * math.clamp(speed / F.SlideScrapeFullSpeed, 0.2, 1)
	end

	-- Wind: based on true 3D speed (falling counts).
	local wind = self.sounds.Wind
	if wind then
		local worldSpeed = self.body:GetMeasuredVelocity().Magnitude
		local t = math.clamp((worldSpeed - F.WindMinSpeed) / (F.WindFullSpeed - F.WindMinSpeed), 0, 1)
		local target = t * F.WindMaxVolume
		self.windVolume = target + (self.windVolume - target) * math.exp(-F.WindSmoothing * dt)
		wind.Volume = self.windVolume
		wind.PlaybackSpeed = 0.9 + 0.3 * t
		if self.windVolume > 0.01 and not wind.IsPlaying then
			wind:Play()
		elseif self.windVolume <= 0.01 and wind.IsPlaying then
			wind:Stop()
		end
	end
end

function MovementFeedback:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, track in self.tracks do
		track:Stop(0)
		track:Destroy()
	end
	for _, sound in self.sounds do
		sound:Destroy()
	end
	self.Footstep:DisconnectAll()
	self.HardLanding:DisconnectAll()
end

return MovementFeedback
