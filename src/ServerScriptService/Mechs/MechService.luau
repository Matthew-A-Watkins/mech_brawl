--[[
	MechService
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > MechService

	Mech lifecycle, shared by MechServer (remotes, test mode), the Match server (one
	mech per base, refits from the shop) and the AI opponents:

	  MechService.Folder                         Workspace.Mechs
	  MechService.Spawn(ownerId, cframe, loadout, name?) -> Model   feet at cframe
	  MechService.Of(ownerId) -> Model?          the live mech an owner has
	  MechService.Destroy(mech, explode)         wreck it (or remove it quietly)
	  MechService.Refit(mech, loadout) -> Model  rebuild in place with a new kit,
	                                             keeping its health fraction
	  MechService.Board(player, mech, checkDistance)   the boarding sequence
	  MechService.SeatHumanoid(humanoid, mech, ownerId) seat a bot pilot instantly
	  MechService.Unseat(player?, mech)          let the pilot go
	  MechService.Transfer(mech, newOwnerId)     change who owns it
	  MechService.Destroyed                      BindableEvent (mech, ownerId)

	Owner ids: players use their UserId; AI opponents use negative ids.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Mechs = ReplicatedStorage:WaitForChild("Mechs")
local MechConfig = require(Mechs:WaitForChild("MechConfig"))
local MechBuilder = require(Mechs:WaitForChild("MechBuilder"))
local MechKit = require(Mechs:WaitForChild("Kit"):WaitForChild("MechKit"))
local CharacterBody = require(ReplicatedStorage:WaitForChild("Movement"):WaitForChild("Bodies"):WaitForChild("CharacterBody"))
local DamageService = require(ServerScriptService:WaitForChild("Weapons"):WaitForChild("DamageService"))
local SpeedSanity = require(ServerScriptService:WaitForChild("Movement"):WaitForChild("SpeedSanity"))
local MechRemotes = require(script.Parent:WaitForChild("MechRemotes"))

local M = MechConfig.Mech

local MechService = {}

local folder = Workspace:FindFirstChild("Mechs")
if not folder then
	folder = Instance.new("Folder")
	folder.Name = "Mechs"
	folder.Parent = Workspace
end
MechService.Folder = folder

MechService.Destroyed = Instance.new("BindableEvent")
-- Fired when someone climbs into a mech they didn't own: (mech, oldOwnerId, newOwnerId).
-- Mechs and pilots are separate: anyone can take an empty mech.
MechService.Stolen = Instance.new("BindableEvent")

local mechOf: { [number]: Model } = {}
local boarding: { [Player]: boolean } = {}

local function aliveHumanoid(player: Player): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		return character, humanoid
	end
	return nil, nil
end

function MechService.SetNetworkOwner(mech: Model, player: Player?)
	local root = mech.PrimaryPart
	if root and root:IsDescendantOf(Workspace) and not root.Anchored then
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
end

function MechService.Of(ownerId: number): Model?
	local mech = mechOf[ownerId]
	if mech and (not mech.Parent or mech:GetAttribute("Destroyed")) then
		mechOf[ownerId] = nil
		return nil
	end
	return mech
end

-- Hand a mech to a new owner (a player taking over an AI's base, a stolen mech...).
-- If the new owner already had a different mech, that one is left ownerless (Owner 0)
-- for anyone to take.
function MechService.Transfer(mech: Model, newOwnerId: number)
	local oldOwner = mech:GetAttribute("Owner") or 0
	if mechOf[oldOwner] == mech then
		mechOf[oldOwner] = nil
	end
	local previous = mechOf[newOwnerId]
	if previous and previous ~= mech and previous.Parent then
		previous:SetAttribute("Owner", 0)
	end
	mech:SetAttribute("Owner", newOwnerId)
	mechOf[newOwnerId] = mech
end

-- Whoever sits in a mech owns it from then on.
local function claim(mech: Model, newOwnerId: number)
	local oldOwner = mech:GetAttribute("Owner") or 0
	if oldOwner == newOwnerId then
		return
	end
	MechService.Transfer(mech, newOwnerId)
	MechService.Stolen:Fire(mech, oldOwner, newOwnerId)
end

function MechService.IsBoarding(player: Player): boolean
	return boarding[player] == true
end

--------------------------------------------------------------------------------
-- Seat / unseat
--------------------------------------------------------------------------------
function MechService.Unseat(player: Player?, mech: Model)
	local seat = mech:FindFirstChild("PilotSeat", true)
	local weld = seat and seat:FindFirstChild("SeatWeld")
	if weld then
		weld:Destroy()
	end
	if player then
		local _, humanoid = aliveHumanoid(player)
		if humanoid then
			humanoid.Sit = false
		end
		SpeedSanity.Exempt(player, 2) -- the eject launch is fast on purpose
	end
	mech:SetAttribute("PilotId", 0)
	mech:SetAttribute("Jets", false)
	mech:SetAttribute("Spin", 0)
	mech:SetAttribute("Heat", 0)
	mech:SetAttribute("BarrierUp", false)
	mech:SetAttribute("BeamOn", false)
	mech:SetAttribute("LaserCharging", false)
	mech:SetAttribute("ParryUntil", 0)
	mech:SetAttribute("MoveState", "Grounded")
	MechService.SetNetworkOwner(mech, nil)
	mech:SetAttribute("CanopyOpen", true)
	task.delay(0.6, function()
		if mech.Parent then
			mech:SetAttribute("CanopyOpen", false)
		end
	end)
end

function MechService.Destroy(mech: Model, explode: boolean)
	if mech:GetAttribute("Destroyed") then
		return
	end
	mech:SetAttribute("Destroyed", true)
	local pilot = DamageService.PilotOf(mech)
	if pilot then
		MechService.Unseat(pilot, mech)
	else
		-- AI pilot (not a Player): just release the seat.
		local seat = mech:FindFirstChild("PilotSeat", true)
		local weld = seat and seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
		mech:SetAttribute("PilotId", 0)
	end
	local ownerId = mech:GetAttribute("Owner") or 0
	if mechOf[ownerId] == mech then
		mechOf[ownerId] = nil
	end
	MechService.Destroyed:Fire(mech, ownerId)
	if not explode then
		mech:Destroy()
		return
	end

	-- Wreck: blast effect (no physics damage), mech sinks and goes dark, then removed.
	local hull = mech:FindFirstChild("Hull")
	local explosion = Instance.new("Explosion")
	explosion.Position = if hull and hull:IsA("BasePart") then hull.Position else mech:GetPivot().Position
	explosion.BlastPressure = 0
	explosion.BlastRadius = 14
	explosion.DestroyJointPercentage = 0
	explosion.ExplosionType = Enum.ExplosionType.NoCraters
	explosion.Parent = Workspace
	local humanoid = mech:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.HipHeight = 2
	end
	for _, descendant in mech:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Material == Enum.Material.Neon then
			descendant.Color = Color3.fromRGB(40, 30, 30)
		end
	end
	Debris:AddItem(mech, M.WreckTime)
end

--------------------------------------------------------------------------------
-- Spawning / refits
--------------------------------------------------------------------------------
local function watchHealth(mech: Model)
	mech:GetAttributeChangedSignal("Health"):Connect(function()
		if (mech:GetAttribute("Health") or 0) <= 0 then
			MechService.Destroy(mech, true)
		end
	end)
end

-- Every mech in the folder (players', AI, test dummies) is destroyed at 0 health.
folder.ChildAdded:Connect(function(mech)
	if mech:IsA("Model") and mech:GetAttribute("IsMech") then
		watchHealth(mech)
	end
end)
for _, mech in folder:GetChildren() do
	if mech:IsA("Model") and mech:GetAttribute("IsMech") then
		watchHealth(mech)
	end
end

function MechService.Spawn(ownerId: number, cframe: CFrame, loadout, name: string?): Model
	local old = MechService.Of(ownerId)
	if old then
		MechService.Destroy(old, false)
	end
	local config = MechKit.BuildConfig(loadout)
	local mech = MechBuilder.Build(config, ownerId, cframe)
	mech.Name = name or ("Mech_" .. ownerId)
	mech.Parent = folder
	CharacterBody.ApplyPhysicalProperties(mech, MechConfig)
	MechService.SetNetworkOwner(mech, nil)
	mechOf[ownerId] = mech
	return mech
end

-- Rebuild `mech` where it stands with a new kit. Health keeps its fraction (no free
-- repairs from upgrading). The pilot, if any, is put straight back in.
function MechService.Refit(mech: Model, loadout): Model
	local ownerId = mech:GetAttribute("Owner") or 0
	local fraction = math.clamp((mech:GetAttribute("Health") or 1) / math.max(mech:GetAttribute("MaxHealth") or 1, 1), 0, 1)
	local shieldFraction = math.clamp((mech:GetAttribute("Shield") or 0) / math.max(mech:GetAttribute("MaxShield") or 1, 1), 0, 1)
	local root = mech.PrimaryPart
	local humanoid = mech:FindFirstChildOfClass("Humanoid")
	local float = if root and humanoid then humanoid.HipHeight + root.Size.Y / 2 else 9
	local feet = if root then root.CFrame * CFrame.new(0, -float, 0) else mech:GetPivot()
	local look = Vector3.new(feet.LookVector.X, 0, feet.LookVector.Z)
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	local pilot = DamageService.PilotOf(mech)
	if pilot then
		MechService.Unseat(pilot, mech)
	end
	local name = mech.Name
	mechOf[ownerId] = nil
	mech:Destroy()

	local fresh = MechService.Spawn(ownerId, CFrame.lookAt(feet.Position, feet.Position + look), loadout, name)
	fresh:SetAttribute("Health", (fresh:GetAttribute("MaxHealth") or 1) * fraction)
	fresh:SetAttribute("Shield", (fresh:GetAttribute("MaxShield") or 0) * shieldFraction)
	if pilot then
		task.defer(MechService.Board, pilot, fresh, false)
	end
	return fresh
end

--------------------------------------------------------------------------------
-- Boarding
--------------------------------------------------------------------------------
local function canBoard(player: Player, mech: Model?, checkDistance: boolean): boolean
	if not mech or not mech.Parent or mech:GetAttribute("Destroyed") then
		return false
	end
	if mech:GetAttribute("PilotId") ~= 0 or boarding[player] then
		return false
	end
	if M.OnlyOwnerCanBoard and mech:GetAttribute("Owner") ~= player.UserId then
		return false
	end
	local character, humanoid = aliveHumanoid(player)
	if not character or not humanoid or humanoid.SeatPart then
		return false
	end
	if checkDistance then
		local root = character:FindFirstChild("HumanoidRootPart")
		if not root or not mech.PrimaryPart then
			return false
		end
		if (root.Position - mech.PrimaryPart.Position).Magnitude > M.BoardDistance + 6 then
			return false
		end
	end
	return true
end

function MechService.Board(player: Player, mech: Model, checkDistance: boolean)
	if not canBoard(player, mech, checkDistance) then
		return
	end
	boarding[player] = true
	mech:SetAttribute("Kneel", true)
	mech:SetAttribute("CanopyOpen", true)
	MechRemotes.BoardStart:FireClient(player, mech, M.BoardTime)

	task.delay(M.BoardTime, function()
		boarding[player] = nil
		local _, humanoid = aliveHumanoid(player)
		local seat = mech:FindFirstChild("PilotSeat", true)
		if not humanoid or not seat or not mech.Parent or mech:GetAttribute("Destroyed") or mech:GetAttribute("PilotId") ~= 0 then
			if mech.Parent then
				mech:SetAttribute("Kneel", false)
				mech:SetAttribute("CanopyOpen", false)
			end
			return
		end
		seat:Sit(humanoid) -- welds the pilot in; the client sees SeatPart change and takes over
		mech:SetAttribute("PilotId", player.UserId)
		-- An AI's steering constraint would fight the player's controller.
		local aim = mech.PrimaryPart and mech.PrimaryPart:FindFirstChild("BotAim")
		if aim then
			aim:Destroy()
		end
		claim(mech, player.UserId)
		mech:SetAttribute("Kneel", false)
		MechService.SetNetworkOwner(mech, player)
		task.delay(0.35, function()
			if mech.Parent and mech:GetAttribute("PilotId") == player.UserId then
				mech:SetAttribute("CanopyOpen", false)
			end
		end)
	end)
end

-- AI pilots: seated instantly; the server keeps simulating the mech.
function MechService.SeatHumanoid(humanoid: Humanoid, mech: Model, ownerId: number): boolean
	local seat = mech:FindFirstChild("PilotSeat", true)
	if not seat or not seat:IsA("Seat") or mech:GetAttribute("PilotId") ~= 0 or mech:GetAttribute("Destroyed") then
		return false
	end
	seat:Sit(humanoid)
	mech:SetAttribute("PilotId", ownerId)
	claim(mech, ownerId)
	return true
end

-- Between matches: remove every mech (live ones and wrecks) right now and forget all
-- ownership / boarding state, so the next match starts clean.
function MechService.Reset()
	for _, mech in folder:GetChildren() do
		if mech:IsA("Model") then
			local seat = mech:FindFirstChild("PilotSeat", true)
			local weld = seat and seat:FindFirstChild("SeatWeld")
			if weld then
				weld:Destroy()
			end
		end
		mech:Destroy()
	end
	table.clear(mechOf)
	table.clear(boarding)
	table.clear(DamageService.LastCockpitHit)
	table.clear(DamageService.BotPilots)
end

Players.PlayerRemoving:Connect(function(player)
	boarding[player] = nil
end)

return MechService
