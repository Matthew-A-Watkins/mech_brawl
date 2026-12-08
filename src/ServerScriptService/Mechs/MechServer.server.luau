--[[
	MechServer
	Type:     Script
	Location: ServerScriptService > Mechs > MechServer

	Server side of mechs:
	  * Spawning / boarding / wrecks live in MechService. In a match the Match server
	    spawns one mech per base; in test mode (MatchConfig.Mode = "TestArena") every
	    life gets one mech, built in front of you, and you start climbing into it.
	  * Boarding: the mech kneels, the canopy opens, the client plays the pilot's leap;
	    after BoardTime the server seats the pilot and hands the mech's physics to them.
	  * Eject: unseats the pilot (the client throws itself out of the hatch).
	  * Stomp: area damage + knockback where a piloted mech slams down.
	  * Kit: your mech is built from your kit picks (player Kit* attributes); the test
	    window's SetLoadout stores them and (KitConfig.Window.RebuildMechOnApply)
	    rebuilds your mech. Punch, sword, abilities etc. live in KitServer.
	  * Health / shield: damage arrives via DamageService; the cockpit shield regenerates
	    here; at 0 health the mech is destroyed and the pilot is thrown clear (any mech
	    in Workspace.Mechs, including test dummies).
	  * Animation state: the pilot's client reports what the mech is doing (dashing,
	    jets, wall-run side, aim) and it's mirrored onto the mech's attributes so every
	    client animates it the same.

	Remotes: see MechRemotes.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local KitConfig = require(Mechs.Kit:WaitForChild("KitConfig"))
local MatchConfig = require(ReplicatedStorage:WaitForChild("Match"):WaitForChild("MatchConfig"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local MechRemotes = require(script.Parent:WaitForChild("MechRemotes"))
local MechCombat = require(script.Parent:WaitForChild("MechCombat"))
local MechService = require(script.Parent:WaitForChild("MechService"))

local M = MechConfig.Mech
local MATCH = MatchConfig.Mode == "Match" -- the Match server owns spawning; this only handles remotes

local mechsFolder = MechService.Folder
local lastStomp: { [Player]: number } = {}
local lastState: { [Player]: number } = {}

local MOVE_STATES = {
	Grounded = true,
	Sprinting = true,
	Crouching = true,
	Sliding = true,
	Airborne = true,
	Dashing = true,
	WallRunning = true,
	Stomping = true,
	Suspended = true,
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function isFiniteVector(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function aliveHumanoid(player: Player): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		return character, humanoid
	end
	return nil, nil
end

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.RespectCanCollide = true

local function groundBelow(position: Vector3): Vector3
	local exclude = { mechsFolder }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	groundParams.FilterDescendantsInstances = exclude
	local result = Workspace:Raycast(position + Vector3.new(0, 40, 0), Vector3.new(0, -200, 0), groundParams)
	return if result then result.Position else position
end

--------------------------------------------------------------------------------
-- Board / eject
--------------------------------------------------------------------------------
MechRemotes.Board.OnServerEvent:Connect(function(player: Player, mech)
	if typeof(mech) ~= "Instance" or not mech:IsDescendantOf(mechsFolder) then
		return
	end
	MechService.Board(player, mech, true)
end)

MechRemotes.Eject.OnServerEvent:Connect(function(player: Player)
	local mech = DamageService.PilotedMech(player)
	if mech then
		MechService.Unseat(player, mech)
	end
end)

--------------------------------------------------------------------------------
-- Stomp
--------------------------------------------------------------------------------
MechRemotes.Stomp.OnServerEvent:Connect(function(player: Player, position)
	if typeof(position) ~= "Vector3" or not isFiniteVector(position) then
		return
	end
	local mech = DamageService.PilotedMech(player)
	local root = mech and mech.PrimaryPart
	if not root or (position - root.Position).Magnitude > 25 or MechKit.IsStunned(mech) then
		return
	end
	local now = os.clock()
	local S = M.Stomp
	if lastStomp[player] and now - lastStomp[player] < S.Cooldown then
		return
	end
	lastStomp[player] = now

	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = { mech, player.Character }
	local targets = {}
	for _, part in Workspace:GetPartBoundsInRadius(position, S.Radius, overlap) do
		local target = DamageService.FindMech(part)
		if not target then
			local humanoid = DamageService.FindHumanoid(part)
			target = humanoid and humanoid.Parent
		end
		if target and not targets[target] then
			targets[target] = part
		end
	end

	-- Everyone sees the slam (shockwave, dust, debris, shake), bigger with Movement stars.
	MechRemotes.Effect:FireAllClients("Stomp", { position = position, radius = S.Radius, stars = mech:GetAttribute("KitMovementStars") or 1 })

	-- The slam caves in nearby building walls.
	DamageService.DamageWallsInRadius(position, S.Radius * 0.6, S.CenterDamage * (M.WallDamageMultiplier or 2))

	for target, part in targets do
		local center = MechCombat.TargetPosition(target, part)
		local flat = Vector3.new(center.X - position.X, 0, center.Z - position.Z)
		local t = math.clamp(flat.Magnitude / S.Radius, 0, 1)
		local damage = S.CenterDamage + (S.EdgeDamage - S.CenterDamage) * t
		local strength = 1 - 0.5 * t
		-- Knockback goes to whoever simulates that body (the player, or the mech's pilot).
		MechCombat.Strike(player, target, part, {
			mechDamage = damage * S.MechDamageMultiplier,
			pilotDamage = damage,
			direction = if flat.Magnitude > 0.1 then flat.Unit else Vector3.xAxis,
			knockback = S.Knockback * strength,
			knockbackUp = S.KnockbackUp * strength,
			mechKnockbackMultiplier = 1,
			melee = true, -- stomping an electrified mech shocks you
		})
	end
end)

--------------------------------------------------------------------------------
-- Animation state mirrored from the pilot
--------------------------------------------------------------------------------
MechRemotes.MechState.OnServerEvent:Connect(function(player: Player, state)
	if typeof(state) ~= "table" then
		return
	end
	local mech = DamageService.PilotedMech(player)
	if not mech then
		return
	end
	local now = os.clock()
	if lastState[player] and now - lastState[player] < 1 / 40 then
		return
	end
	lastState[player] = now

	local function set(name: string, value)
		if mech:GetAttribute(name) ~= value then
			mech:SetAttribute(name, value)
		end
	end
	if typeof(state.MoveState) == "string" and MOVE_STATES[state.MoveState] then
		set("MoveState", state.MoveState)
	end
	if typeof(state.Jets) == "boolean" then
		set("Jets", state.Jets)
	end
	if typeof(state.Spin) == "number" and state.Spin == state.Spin then
		set("Spin", math.clamp(math.floor(state.Spin * 10 + 0.5) / 10, 0, 1))
	end
	if typeof(state.Heat) == "number" and state.Heat == state.Heat then
		set("Heat", math.clamp(math.floor(state.Heat * 10 + 0.5) / 10, 0, 1))
	end
	if typeof(state.AimPitch) == "number" and state.AimPitch == state.AimPitch then
		set("AimPitch", math.clamp(math.floor(state.AimPitch + 0.5), -80, 80))
	end
	if typeof(state.WallSide) == "number" then
		set("WallSide", if state.WallSide > 0 then 1 elseif state.WallSide < 0 then -1 else 0)
	end
end)

--------------------------------------------------------------------------------
-- Test mode (MatchConfig.Mode = "TestArena"): a mech for every life, auto-boarded,
-- destroyed with its pilot; the kit window rebuilds it.
--------------------------------------------------------------------------------
local function spawnFor(player: Player, character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not root or player.Character ~= character then
		return
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	local ground = groundBelow(root.Position + look * M.SpawnDistance)
	-- The mech faces the pilot, so the cockpit hatch is on the side they board from.
	local mech = MechService.Spawn(player.UserId, CFrame.lookAt(ground, ground - look), MechKit.Read(player), player.Name .. "_Mech")
	if M.AutoBoardOnSpawn then
		task.delay(M.AutoBoardDelay, function()
			if MechService.Of(player.UserId) == mech then
				MechService.Board(player, mech, false)
			end
		end)
	end
end

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid then
		humanoid.Died:Connect(function()
			local mech = MechService.Of(player.UserId)
			if not mech then
				return
			end
			if MATCH then
				-- Match: the mech outlives its pilot (the Match server decides the rest).
				if DamageService.PilotOf(mech) == player then
					MechService.Unseat(player, mech)
				end
			else
				MechService.Destroy(mech, true) -- test mode: one mech per life
			end
		end)
	end
	if not MATCH and M.AutoSpawn then
		while not character:IsDescendantOf(Workspace) do
			character.AncestryChanged:Wait()
		end
		spawnFor(player, character)
	end
end

local function onPlayer(player: Player)
	MechKit.Write(player, MechKit.Read(player)) -- defaults for anything unset
	player.CharacterAdded:Connect(function(character)
		task.spawn(onCharacter, player, character)
	end)
	if player.Character then
		task.spawn(onCharacter, player, player.Character)
	end
end

-- Kit test window (test mode only; in a match the base shop sets your kit).
local lastLoadout: { [Player]: number } = {}
MechRemotes.SetLoadout.OnServerEvent:Connect(function(player: Player, raw)
	if MATCH or not KitConfig.Window.Enabled then
		return
	end
	local now = os.clock()
	if lastLoadout[player] and now - lastLoadout[player] < 0.5 then
		return
	end
	lastLoadout[player] = now
	MechKit.Write(player, MechKit.Sanitize(raw))
	if KitConfig.Window.RebuildMechOnApply then
		local character, humanoid = aliveHumanoid(player)
		if character and humanoid and not MechService.IsBoarding(player) then
			spawnFor(player, character)
		end
	end
end)

Players.PlayerAdded:Connect(onPlayer)
for _, player in Players:GetPlayers() do
	onPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	local mech = MechService.Of(player.UserId)
	if mech and not MATCH then -- in a match an AI takes the base (and mech) over
		MechService.Destroy(mech, false)
	end
	lastStomp[player] = nil
	lastState[player] = nil
	lastLoadout[player] = nil
end)

--------------------------------------------------------------------------------
-- Shield regeneration
--------------------------------------------------------------------------------
local accumulator = 0
RunService.Heartbeat:Connect(function(dt)
	accumulator += dt
	if accumulator < 0.1 then
		return
	end
	local interval = accumulator
	accumulator = 0
	local now = os.clock()
	for _, mech in mechsFolder:GetChildren() do
		if mech:GetAttribute("IsMech") and not mech:GetAttribute("Destroyed") then
			local shield = mech:GetAttribute("Shield") or 0
			local maxShield = mech:GetAttribute("MaxShield") or M.Shield
			local lastHit = DamageService.LastCockpitHit[mech] or 0
			if shield < maxShield and now - lastHit >= M.ShieldRegenDelay then
				mech:SetAttribute("Shield", math.min(maxShield, shield + M.ShieldRegenRate * interval))
			end
		end
	end
end)
