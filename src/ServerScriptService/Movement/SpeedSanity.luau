--[[
	SpeedSanity
	Type:     ModuleScript
	Location: ServerScriptService > Movement > SpeedSanity

	Server-side sanity check for client-owned movement. It does NOT simulate
	movement; it watches each character's replicated position and flags speeds the
	movement system can't produce.

	Design (so legit high-speed play is never punished):
	  * Speed is averaged over a sliding window (default 1s), which absorbs network
	    bunching and short legit bursts (dashes).
	  * Limit = HardCap * Tolerance + Allowance + current floor speed. The client can
	    never exceed HardCap horizontally, so the margin is large.
	  * Only upward vertical motion is checked; falling is free.
	  * Violations add points that decay; you're flagged only after sustained abuse.
	  * Default action is "Flag" (event + warning). "Rubberband" is opt-in.

	API
	  SpeedSanity.Flagged: BindableEvent  -- :Connect(function(player, info) end)
	  SpeedSanity.Exempt(player, seconds)  -- call before launch pads, knockback, vehicles...
	  SpeedSanity.Teleport(player, cframe) -- server teleport that won't trip the check
	  SpeedSanity.Start()
	  Character attribute "MovementMaxSpeed" (number) overrides HardCap per character (mechs).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("MovementConfig"))
local AC = Config.AntiCheat

local SpeedSanity = {}
SpeedSanity.Flagged = Instance.new("BindableEvent")

local records: { [Player]: any } = {}
local started = false

local function newRecord()
	return {
		history = {},
		points = 0,
		exemptUntil = 0,
		lastGood = nil,
	}
end

local function getRecord(player: Player)
	local record = records[player]
	if not record then
		record = newRecord()
		records[player] = record
	end
	return record
end

function SpeedSanity.Exempt(player: Player, seconds: number)
	local record = getRecord(player)
	record.exemptUntil = math.max(record.exemptUntil, os.clock() + seconds)
	table.clear(record.history)
end

function SpeedSanity.Teleport(player: Player, cframe: CFrame)
	SpeedSanity.Exempt(player, 1)
	local character = player.Character
	if character then
		character:PivotTo(cframe)
	end
	getRecord(player).lastGood = cframe
end

local floorParams = RaycastParams.new()
floorParams.FilterType = Enum.RaycastFilterType.Exclude
floorParams.RespectCanCollide = true

local function floorSpeed(character: Model, root: BasePart): number
	floorParams.FilterDescendantsInstances = { character }
	local result = Workspace:Raycast(root.Position, Vector3.new(0, -8, 0), floorParams)
	if result and result.Instance:IsA("BasePart") then
		return result.Instance:GetVelocityAtPosition(result.Position).Magnitude
	end
	return 0
end

local function flag(player: Player, record, info)
	record.points = 0
	table.clear(record.history)
	if AC.LogToOutput then
		warn(
			string.format(
				"[SpeedSanity] %s flagged: %s %.1f st/s (limit %.1f)",
				player.Name,
				info.kind,
				info.speed,
				info.limit
			)
		)
	end
	SpeedSanity.Flagged:Fire(player, info)
	if AC.Action == "Rubberband" and record.lastGood and player.Character then
		SpeedSanity.Exempt(player, 0.5)
		player.Character:PivotTo(record.lastGood)
	end
end

local function sample(player: Player, record, now: number, interval: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	if not root or humanoid.Health <= 0 or root.Anchored or humanoid.SeatPart or now < record.exemptUntil then
		table.clear(record.history)
		return
	end

	local history = record.history
	local position = root.Position
	local previous = history[#history]
	table.insert(history, { t = now, p = position })
	while #history > 2 and now - history[1].t > AC.Window do
		table.remove(history, 1)
	end

	local maxSpeed = character:GetAttribute("MovementMaxSpeed")
	if typeof(maxSpeed) ~= "number" then
		maxSpeed = Config.Caps.HardCap
	end
	local carried = floorSpeed(character, root)
	local limit = maxSpeed * AC.Tolerance + AC.Allowance + carried
	local riseLimit = AC.MaxRiseSpeed + carried

	-- Instant teleport between two samples.
	if previous then
		local jump = position - previous.p
		local planarJump = Vector3.new(jump.X, 0, jump.Z).Magnitude
		if planarJump > AC.TeleportDistance + carried * interval then
			record.points += AC.PointsPerViolation * 3
			if record.points >= AC.FlagThreshold then
				flag(player, record, { kind = "teleport", speed = planarJump / interval, limit = limit })
				return
			end
		end
	end

	local oldest = history[1]
	local elapsed = now - oldest.t
	if elapsed >= AC.Window * 0.5 then
		local delta = position - oldest.p
		local planarSpeed = Vector3.new(delta.X, 0, delta.Z).Magnitude / elapsed
		local riseSpeed = math.max(delta.Y, 0) / elapsed

		local over = false
		if planarSpeed > limit then
			over = true
			record.points += AC.PointsPerViolation * math.min(planarSpeed / limit, 3)
			if record.points >= AC.FlagThreshold then
				flag(player, record, { kind = "horizontal", speed = planarSpeed, limit = limit })
				return
			end
		end
		if riseSpeed > riseLimit then
			over = true
			record.points += AC.PointsPerViolation * math.min(riseSpeed / riseLimit, 3)
			if record.points >= AC.FlagThreshold then
				flag(player, record, { kind = "vertical", speed = riseSpeed, limit = riseLimit })
				return
			end
		end
		if not over and record.points <= 0 then
			record.lastGood = root.CFrame
		end
	end
end

function SpeedSanity.Start()
	if started or not AC.Enabled then
		return
	end
	started = true

	local function onPlayer(player: Player)
		local record = getRecord(player)
		player.CharacterAdded:Connect(function()
			record.lastGood = nil
			SpeedSanity.Exempt(player, AC.GraceAfterSpawn)
		end)
		if player.Character then
			SpeedSanity.Exempt(player, AC.GraceAfterSpawn)
		end
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		onPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		records[player] = nil
	end)

	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < AC.SampleInterval then
			return
		end
		local interval = accumulator
		accumulator = 0
		local now = os.clock()
		for player, record in records do
			record.points = math.max(0, record.points - AC.PointDecayPerSecond * interval)
			sample(player, record, now, interval)
		end
	end)
end

return SpeedSanity
