--[[
	MovementInput
	Type:     ModuleScript
	Location: ReplicatedStorage > Movement > Client > MovementInput

	Keyboard/mouse input -> an immutable snapshot per frame.
	- Disables Roblox's default ControlModule (so it never calls Humanoid:Move/Jump).
	- Binds all movement keys through ContextActionService at high priority and
	  sinks them, so default jump and Shift-lock can't fire on them either.
	- Holds are read with UserInputService:IsKeyDown (never "stuck"); presses are
	  edge-triggered and consumed by Poll().
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Controls = require(ReplicatedStorage:WaitForChild("Settings"):WaitForChild("Controls"))

local ACTION = "Movement"
local MOVE_IDS = { "Forward", "Backward", "Left", "Right", "Jump", "Sprint", "Crouch", "Dash" }
local PRIORITY = Enum.ContextActionPriority.High.Value + 100

local MovementInput = {}
MovementInput.__index = MovementInput

function MovementInput.new(config)
	local self = setmetatable({}, MovementInput)
	self.config = config
	self._edges = { Jump = false, Crouch = false, Dash = false }
	self._controls = nil
	self._connections = {}

	-- Every movement key and controller button (and the touch buttons) through Controls;
	-- sunk so default jump / shift-lock never see them. Rebinding is handled there.
	Controls.Bind(ACTION, MOVE_IDS, PRIORITY, function(id, state)
		if state == Enum.UserInputState.Begin and self._edges[id] ~= nil then
			self._edges[id] = true
		end
		return Enum.ContextActionResult.Sink
	end)

	table.insert(
		self._connections,
		UserInputService.WindowFocusReleased:Connect(function()
			self:ClearEdges()
		end)
	)

	self:_disableDefaultControls()
	return self
end

function MovementInput:_disableDefaultControls()
	task.spawn(function()
		local playerScripts = Players.LocalPlayer:WaitForChild("PlayerScripts")
		local playerModule = playerScripts:WaitForChild("PlayerModule", 10)
		if not playerModule then
			warn("[Movement] PlayerModule not found; default controls not disabled")
			return
		end
		local ok, module = pcall(require, playerModule)
		if ok and module and module.GetControls then
			self._controls = module:GetControls()
			self._controls:Disable()
		else
			warn("[Movement] Could not disable default controls:", module)
		end
	end)
end

-- ControlModule can re-enable itself on respawn; call this on every CharacterAdded.
function MovementInput:OnCharacterAdded()
	self:ClearEdges()
	task.defer(function()
		if self._controls then
			self._controls:Disable()
		end
	end)
end

function MovementInput:ClearEdges()
	for key in self._edges do
		self._edges[key] = false
	end
end

function MovementInput:Poll()
	local typing = UserInputService:GetFocusedTextBox() ~= nil
	local held = Controls.IsHeld -- keys, controller buttons and touch buttons

	-- Keys are digital; the left stick / touch joystick add an analog move on top.
	local forward = (if held("Forward") then 1 else 0) - (if held("Backward") then 1 else 0)
	local right = (if held("Right") then 1 else 0) - (if held("Left") then 1 else 0)
	local rawMove = Vector2.new(right, forward)
	if not typing then
		rawMove += Controls.Move()
	end
	if rawMove.Magnitude > 1 then
		rawMove = rawMove.Unit
	end

	local camera = Workspace.CurrentCamera
	local cf = if camera then camera.CFrame else CFrame.identity
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if look.Magnitude < 1e-3 then
		-- Looking straight down/up: the camera's up vector points "forward".
		look = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
	end
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	local rightVec = Vector3.new(-look.Z, 0, look.X)

	local snapshot = {
		moveDir = look * rawMove.Y + rightVec * rawMove.X,
		rawMove = rawMove,
		lookFlat = look,
		look = cf.LookVector, -- full camera direction (up-dash checks the pitch)
		jumpHeld = held("Jump"),
		sprintHeld = held("Sprint"),
		crouchHeld = held("Crouch"),
		jumpPressed = self._edges.Jump and not typing,
		crouchPressed = self._edges.Crouch and not typing,
		dashPressed = self._edges.Dash and not typing,
	}
	self:ClearEdges()
	return snapshot
end

function MovementInput:Destroy()
	Controls.Unbind(ACTION)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	if self._controls then
		self._controls:Enable()
	end
end

return MovementInput
