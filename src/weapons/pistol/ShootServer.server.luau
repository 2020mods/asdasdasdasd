--!strict
-- Install as a Script inside PistolA1 (Tool).
-- Effects are driven ONLY by the server-owned ServerShotAccepted BindableEvent.
-- The legacy CreateBullet RemoteEvent stays in the Tool for compatibility but is not trusted.
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")

local tool = script.Parent
assert(tool:IsA("Tool"), "ShootServer must be parented to a Tool")
local weapon = tool :: Tool
-- Do not connect CreateBullet.OnServerEvent: clients cannot authorize effects.
local accepted = weapon:FindFirstChild("ServerShotAccepted")
if not accepted then
	accepted = Instance.new("BindableEvent")
	accepted.Name = "ServerShotAccepted"
	accepted.Parent = weapon
end
assert(accepted:IsA("BindableEvent"), "ServerShotAccepted must be a BindableEvent")
local acceptedEvent = accepted :: BindableEvent
local MAX_EFFECT_PARTS = 256
local destroyed = false
local connections: { RBXScriptConnection } = {}

local function isFiniteVector(value: unknown): boolean
	return typeof(value) == "Vector3"
		and value.X == value.X and value.Y == value.Y and value.Z == value.Z
		and math.abs(value.X) < math.huge
		and math.abs(value.Y) < math.huge
		and math.abs(value.Z) < math.huge
end

local function getBulletsFolder(): Folder?
	local existing = Workspace:FindFirstChild("BulletsFolder")
	if existing then
		if existing:IsA("Folder") then
			return existing
		end
		-- Do not create ambiguous duplicate names over an incompatible object.
		return nil
	end
	local folder = Instance.new("Folder")
	folder.Name = "BulletsFolder"
	folder.Parent = Workspace
	return folder
end

local function getPart(name: string): BasePart?
	local instance = weapon:FindFirstChild(name)
	if instance and instance:IsA("BasePart") then
		return instance
	end
	return nil
end

local function prepareEffect(part: Part)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
end

local function createEffects(folder: Folder, hitPosition: Vector3?, handle: BasePart?)
	-- Shared budget across all copies of this tool. No yields during allocation.
	local remaining = MAX_EFFECT_PARTS - #folder:GetChildren()
	if remaining <= 0 then
		return
	end
	if hitPosition then
		local bullet = Instance.new("Part")
		bullet.Name = "Bullet"
		bullet.Size = Vector3.new(0.12, 0.12, 0.12)
		bullet.Color = Color3.fromRGB(20, 20, 20)
		bullet.Material = Enum.Material.SmoothPlastic
		prepareEffect(bullet)
		bullet.Anchored = true
		bullet.CFrame = CFrame.new(hitPosition)
		bullet.Parent = folder
		Debris:AddItem(bullet, 2.5)
		remaining -= 1
	end
	if not handle or remaining < 1 then return end
	local shell = Instance.new("Part")
	shell.Name = "Shell"
	shell.Size = Vector3.new(0.15, 0.4, 0.15)
	shell.Color = Color3.fromRGB(218, 178, 84)
	shell.Material = Enum.Material.Metal
	prepareEffect(shell)
	shell.CFrame = handle.CFrame * CFrame.new(0.18, 0.2, 0) * CFrame.Angles(math.rad(90), 0, 0)
	-- Physics properties are assigned after the part enters Workspace.
	shell.Parent = folder
	shell.AssemblyLinearVelocity = -handle.CFrame.RightVector * 8
		+ Vector3.new(0, 9, 0)
		+ Vector3.new(math.random(-2, 2), 0, math.random(-2, 2))
	shell.AssemblyAngularVelocity = Vector3.new(math.random(-20, 20), 45, math.random(-20, 20))
	Debris:AddItem(shell, 1.2)
end

local function onAcceptedShot(position: Vector3?)
	if destroyed or (position ~= nil and not isFiniteVector(position)) then return end
	local folder = getBulletsFolder()
	if not folder then return end
	createEffects(folder, position, getPart("Handle") or getPart("WeaponMesh"))
end

local function cleanup()
	if destroyed then
		return
	end
	destroyed = true
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)
end

table.insert(connections, acceptedEvent.Event:Connect(onAcceptedShot))
table.insert(connections, weapon.Destroying:Connect(cleanup))
table.insert(connections, script.Destroying:Connect(cleanup))
