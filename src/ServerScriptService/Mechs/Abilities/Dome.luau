--[[
	Dome (Bastion Dome special)
	Type:     ModuleScript
	Location: ServerScriptService > Mechs > Abilities > Dome

	A forcefield sphere where you stand, for Duration seconds or until its DomeHealth
	runs out. Anyone can walk through it. Shots from OUTSIDE hit it (it's a queryable
	part; DamageService soaks the damage); shots from inside pass out, because a ray
	that starts inside a part doesn't hit it. Rockets and the laser are stopped too.
	Lives in Workspace.MechDomes; EMP bursts pop enemy domes.
]]

local Debris = game:GetService("Debris")

local Dome = {}
local ctx

function Dome.Init(context)
	ctx = context
end

function Dome.Activate(player: Player, mech: Model, _payload): boolean
	local D = ctx.Kit.Dome
	local power = ctx.MechKit.Scale(mech).SpecialPower
	local hull = mech:FindFirstChild("Hull")
	local center = if hull and hull:IsA("BasePart") then hull.Position else mech:GetPivot().Position
	center -= Vector3.new(0, 4, 0)

	local dome = Instance.new("Part")
	dome.Name = "Dome"
	dome.Shape = Enum.PartType.Ball
	dome.Size = Vector3.one * D.Radius * 2
	dome.CFrame = CFrame.new(center)
	dome.Anchored = true
	dome.CanCollide = false
	dome.CanTouch = false
	dome.CanQuery = true
	dome.CastShadow = false
	dome.Material = Enum.Material.ForceField
	dome.Color = D.Color
	dome.Transparency = 0.15
	dome:SetAttribute("DomeHealth", D.Health * power)
	dome:SetAttribute("MaxDomeHealth", D.Health * power)
	dome:SetAttribute("Owner", player.UserId)
	dome:SetAttribute("Radius", D.Radius)
	dome.Parent = ctx.DomesFolder
	Debris:AddItem(dome, D.Duration * power)
	ctx.Remotes.Effect:FireAllClients("DomeUp", { position = center, radius = D.Radius, stars = mech:GetAttribute("KitSpecialStars") or 1 })
	return true
end

return Dome
