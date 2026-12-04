--!strict
-- Install as a LocalScript inside StarterPack.Fists (Tool), not StarterPlayerScripts.
-- Client prediction only: damage and block validation remain server responsibilities.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local tool = script.Parent
assert(tool:IsA("Tool"), "FistsClient must be parented to the Fists Tool")
local fistsTool = tool :: Tool
local interactEvent = ReplicatedStorage:WaitForChild("Events"):WaitForChild("InteractEvent") :: RemoteEvent
local Config = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("Config"))

local LIGHT_ATTACK_COOLDOWN = 0.36
local HEAVY_ATTACK_COOLDOWN = 0.52
local TAP_THRESHOLD = 0.16
local FULL_CHARGE_TIME = 0.65
local PUNCH_RADIUS = 0.48

local character: Model? = nil
local humanoid: Humanoid? = nil
local isEquipped = false
local isBlocking = false
local isCharging = false
local windowFocused = true
local destroyed = false
local chargeStartTime = 0
-- Preserve cooldown across equip cycles so swapping tools cannot skip recovery.
local nextAttackTime = 0
local nextArmIsLeft = false
local equipConnections: { RBXScriptConnection } = {}
local lifetimeConnections: { RBXScriptConnection } = {}

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function disconnectAll(connections: { RBXScriptConnection })
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)
end

local function inputBlocked(): boolean
	local currentCharacter = character
	local currentHumanoid = humanoid
	return destroyed or not isEquipped or not windowFocused
		or currentCharacter == nil or currentHumanoid == nil
		or (currentHumanoid ~= nil and currentHumanoid.Health <= 0)
		or fistsTool.Parent ~= currentCharacter
		or player.Character ~= currentCharacter
		or player:GetAttribute("UIOverlayOpen") == true
		or player:GetAttribute("GestureMenuOpen") == true
		or player:GetAttribute("InCutscene") == true
		or player:GetAttribute("SceneCameraTaken") == true
		or player:GetAttribute("CanMove") == false
		or (currentCharacter ~= nil and currentCharacter:GetAttribute("CanMove") == false)
		or UserInputService:GetFocusedTextBox() ~= nil
end

local function setBlockingState(state: boolean)
	if isBlocking == state then
		return
	end
	isBlocking = state
	if character then
		character:SetAttribute("MeleeBlocking", if state then true else nil)
		if state then
			character:SetAttribute("ForceStopSprint", true)
		end
	end
	interactEvent:FireServer("MeleeBlock", state)
end

local function clearChargeState(cancelServer: boolean?)
	if isCharging and cancelServer ~= false then
		interactEvent:FireServer("MeleeChargeCancel")
	end
	isCharging = false
	chargeStartTime = 0
	if character then
		character:SetAttribute("MeleeCharge", nil)
	end
end

local function cancelInput()
	clearChargeState()
	setBlockingState(false)
end

local function playSound(name: string, speed: number)
	local sound = fistsTool:FindFirstChild(name)
	if sound and sound:IsA("Sound") then
		sound.PlaybackSpeed = speed
		sound:Play()
	end
end

local function performPunch(chargeRatio: number)
	if inputBlocked() then
		return
	end
	local currentCharacter = character
	local camera = Workspace.CurrentCamera
	if not currentCharacter or not camera then
		return
	end
	local now = os.clock()
	if now < nextAttackTime then
		return
	end
	local charge = math.clamp(chargeRatio, 0, 1)
	local isHeavy = charge >= 0.35
	local cooldown = if isHeavy then HEAVY_ATTACK_COOLDOWN else LIGHT_ATTACK_COOLDOWN
	nextAttackTime = now + math.max(cooldown, Config.Melee.Fists.Cooldown)
	setBlockingState(false)

	local armName = if nextArmIsLeft then "Left" else "Right"
	nextArmIsLeft = not nextArmIsLeft
	currentCharacter:SetAttribute("MeleeNextArm", if nextArmIsLeft then "Left" else "Right")
	currentCharacter:SetAttribute("MeleeSwingArm", armName)
	currentCharacter:SetAttribute("MeleeSwingCharge", charge)
	currentCharacter:SetAttribute("MeleeSwingStamp", now)
	currentCharacter:SetAttribute("ForceStopSprint", true)
	if isHeavy then
		currentCharacter:SetAttribute("WeaponRecoilKick", now)
	end

	local head = currentCharacter:FindFirstChild("Head")
	local origin = if head and head:IsA("BasePart") then head.Position else camera.CFrame.Position
	local direction = camera.CFrame.LookVector
	interactEvent:FireServer("MeleeAttack", origin, direction, charge)

	-- Prediction is cosmetic, not a confirmation of server damage.
	rayParams.FilterDescendantsInstances = { currentCharacter, camera }
	local hit = Workspace:Spherecast(origin, PUNCH_RADIUS, direction * Config.Melee.Fists.Range, rayParams)
	local hitSound = fistsTool:FindFirstChild("HitSound")
	if hit and hitSound and hitSound:IsA("Sound") then
		playSound("HitSound", if isHeavy then 0.85 else 0.98 + math.random() * 0.14)
	else
		playSound("SwingSound", if isHeavy then 0.82 else 1.02 + math.random() * 0.15)
	end
end

local function onUnequipped()
	isEquipped = false
	cancelInput()
	disconnectAll(equipConnections)
	if character then
		for _, attribute in ipairs({ "MeleeNextArm", "MeleeBlocking", "MeleeCharge", "MeleeSwingArm", "MeleeSwingCharge", "MeleeSwingStamp" }) do
			character:SetAttribute(attribute, nil)
		end
	end
	character = nil
	humanoid = nil
end

local function onEquipped()
	onUnequipped()
	if destroyed then
		return
	end
	local model = fistsTool.Parent
	if not model or not model:IsA("Model") or model ~= player.Character then
		return
	end
	local modelHumanoid = model:FindFirstChildOfClass("Humanoid")
	if not modelHumanoid or modelHumanoid.Health <= 0 then
		return
	end
	character = model
	humanoid = modelHumanoid
	isEquipped = true
	nextArmIsLeft = false
	model:SetAttribute("MeleeNextArm", "Right")
	model:SetAttribute("MeleeBlocking", nil)
	model:SetAttribute("MeleeCharge", nil)

	table.insert(equipConnections, modelHumanoid.Died:Connect(onUnequipped))
	for _, attribute in ipairs({ "UIOverlayOpen", "GestureMenuOpen", "InCutscene", "SceneCameraTaken", "CanMove" }) do
		table.insert(equipConnections, player:GetAttributeChangedSignal(attribute):Connect(function()
			if inputBlocked() then
				cancelInput()
			end
		end))
	end
	table.insert(equipConnections, model:GetAttributeChangedSignal("CanMove"):Connect(function()
		if inputBlocked() then
			cancelInput()
		end
	end))
	table.insert(equipConnections, UserInputService.TextBoxFocused:Connect(cancelInput))
	table.insert(equipConnections, UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or inputBlocked() then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if isCharging or os.clock() < nextAttackTime then
				return
			end
			setBlockingState(false)
			isCharging = true
			chargeStartTime = os.clock()
			interactEvent:FireServer("MeleeChargeStart")
			model:SetAttribute("ForceStopSprint", true)
			model:SetAttribute("MeleeCharge", 0)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			clearChargeState()
			setBlockingState(true)
		end
	end))
	table.insert(equipConnections, UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if not isCharging then
				return
			end
			local duration = os.clock() - chargeStartTime
			clearChargeState(false)
			if inputBlocked() then
				interactEvent:FireServer("MeleeChargeCancel")
				return
			end
			local charge = if duration <= TAP_THRESHOLD then 0
				else math.clamp((duration - TAP_THRESHOLD) / (FULL_CHARGE_TIME - TAP_THRESHOLD), 0.15, 1)
			performPunch(charge)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			setBlockingState(false)
		end
	end))
	table.insert(equipConnections, RunService.RenderStepped:Connect(function()
		if inputBlocked() then
			cancelInput()
		elseif isCharging then
			local duration = os.clock() - chargeStartTime
			model:SetAttribute("MeleeCharge", math.clamp((duration - TAP_THRESHOLD) / (FULL_CHARGE_TIME - TAP_THRESHOLD), 0, 1))
		end
	end))
end

local function cleanup()
	if destroyed then
		return
	end
	destroyed = true
	onUnequipped()
	disconnectAll(lifetimeConnections)
end

table.insert(lifetimeConnections, fistsTool.Equipped:Connect(onEquipped))
table.insert(lifetimeConnections, fistsTool.Unequipped:Connect(onUnequipped))
table.insert(lifetimeConnections, fistsTool.AncestryChanged:Connect(function()
	if isEquipped and fistsTool.Parent ~= character then
		onUnequipped()
	end
end))
table.insert(lifetimeConnections, UserInputService.WindowFocusReleased:Connect(function()
	windowFocused = false
	cancelInput()
end))
table.insert(lifetimeConnections, UserInputService.WindowFocused:Connect(function()
	windowFocused = true
end))
table.insert(lifetimeConnections, script.Destroying:Connect(cleanup))
table.insert(lifetimeConnections, fistsTool.Destroying:Connect(cleanup))
if fistsTool.Parent == player.Character then
	onEquipped()
end
