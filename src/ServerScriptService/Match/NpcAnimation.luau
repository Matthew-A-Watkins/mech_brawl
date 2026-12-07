--[[
	NpcAnimation
	Type:     ModuleScript
	Location: ServerScriptService > Match > NpcAnimation

	Walk / run / idle / jump / fall animations for server-controlled R15 characters (AI
	opponents and grunts). The default Animate script is a LocalScript and doesn't run
	for NPCs, so without this they slide around stiffly. Played on the server's Animator,
	which replicates to every client.

	NpcAnimation.Attach(humanoid)
]]

local NpcAnimation = {}

-- Roblox's default R15 animations.
local IDS = {
	Idle = "rbxassetid://507766388",
	Run = "rbxassetid://913376220",
	Jump = "rbxassetid://507765000",
	Fall = "rbxassetid://507767968",
}

function NpcAnimation.Attach(humanoid: Humanoid)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local tracks = {}
	for name, id in IDS do
		local animation = Instance.new("Animation")
		animation.AnimationId = id
		local ok, track = pcall(function()
			return (animator :: Animator):LoadAnimation(animation)
		end)
		if ok and track then
			track.Priority = if name == "Idle" then Enum.AnimationPriority.Idle else Enum.AnimationPriority.Movement
			track.Looped = name == "Idle" or name == "Run"
			tracks[name] = track
		end
	end
	local current = nil
	local function play(name: string, speed: number?)
		local track = tracks[name]
		if not track then
			return
		end
		if current ~= track then
			if current then
				current:Stop(0.2)
			end
			track:Play(0.2)
			current = track
		end
		if speed then
			track:AdjustSpeed(speed)
		end
	end
	play("Idle")
	humanoid.Running:Connect(function(speed)
		if speed > 0.75 then
			play("Run", math.clamp(speed / 16, 0.6, 1.6))
		else
			play("Idle")
		end
	end)
	humanoid.StateChanged:Connect(function(_, state)
		if state == Enum.HumanoidStateType.Jumping then
			play("Jump")
		elseif state == Enum.HumanoidStateType.Freefall then
			play("Fall")
		elseif state == Enum.HumanoidStateType.Seated then
			if current then
				current:Stop(0.2)
				current = nil
			end
		end
	end)
end

return NpcAnimation
