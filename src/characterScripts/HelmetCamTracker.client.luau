--!strict
-- HelmetCamTracker: нашлемная камера стандарта HELLMET.
-- Откалиброванная дистанция камеры от плеча, мгновенная смена перспективы на Q/E
-- и линейный наклон при удержании.
-- Расположение: StarterPlayer > StarterCharacterScripts > HelmetCamTracker

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local character = script.Parent :: Model
local head = character:WaitForChild("Head") :: BasePart
local torso = character:WaitForChild("Torso") :: BasePart
local hrp = character:WaitForChild("HumanoidRootPart") :: BasePart
local humanoid = character:WaitForChild("Humanoid") :: Humanoid
local neck = torso:WaitForChild("Neck") :: Motor6D
local rootJoint = hrp:WaitForChild("RootJoint") :: Motor6D
local camera = Workspace.CurrentCamera :: Camera

-- ============================================================================
-- НАСТРОЙКИ НАШЛЕМНОЙ КАМЕРЫ (Отодвинута от плеча для чистого обзора)
-- ============================================================================
local SENSITIVITY = 0.0022
local PITCH_UP_LIMIT = math.rad(72)
local PITCH_DOWN_LIMIT = math.rad(82)

local TORSO_PITCH_SHARE = 0.25
local NECK_PITCH_SHARE = 0.75

-- Оффсет камеры от головы: чуть дальше вбок (1.28), выше плеча (0.48) и вровень с передним краем (-0.12)
local SHOULDER_OFFSET = Vector3.new(1.28, 0.48, -0.12)

-- Параметры наклона (Lean) при удержании Q / E
local LEAN_HOLD_DELAY = 0.14
local LEAN_MAX_ANGLE = math.rad(18)
local LEAN_SIDE_SHIFT = 0.45
local LEAN_IN_RATE = 2.6
local LEAN_OUT_RATE = 6.0

local FOV = 94

local STEP_BOB_FREQ = 9.5
local STEP_BOB_AMP_Y = 0.024
local STEP_BOB_AMP_X = 0.014

local HIDDEN_WORLD_PARTS: { [string]: boolean } = {
	["Head"] = true,
	["Right Arm"] = true,
	["Left Arm"] = true,
}

local currentXOffset = SHOULDER_OFFSET.X

local qDownTime: number? = nil
local eDownTime: number? = nil
local currentLean = 0

local pitch = 0
local bodyYaw = 0

local originalNeckC0 = neck.C0
local originalRootC0 = rootJoint.C0

local stepBobPhase = 0
local lastKickStamp = 0
local camRecoilPitch = 0
local camRecoilRoll = 0

local parts: { BasePart } = {}
local connections: { RBXScriptConnection } = {}

local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Exclude
raycastParams.IgnoreWater = true

local function isHeadOrHeadAccessory(part: BasePart): boolean
	if part == head or part:GetAttribute("IsHelmetPart") == true then
		return true
	end

	local accessory = part:FindFirstAncestorOfClass("Accessory")
	if accessory then
		for _, child in ipairs(part:GetChildren()) do
			if child:IsA("Weld") or child:IsA("Motor6D") then
				if child.Part0 == head or child.Part1 == head then
					return true
				end
			end
		end

		if accessory.AccessoryType == Enum.AccessoryType.Hat
			or accessory.AccessoryType == Enum.AccessoryType.Hair
			or accessory.AccessoryType == Enum.AccessoryType.Face then
			return true
		end
	end

	return false
end

local function setupParts()
	table.clear(parts)
	for _, d in ipairs(character:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	raycastParams.FilterDescendantsInstances = { character }

	table.insert(connections, character.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end))

	table.insert(connections, character.DescendantRemoving:Connect(function(d: Instance)
		if d:IsA("BasePart") then
			local idx = table.find(parts, d)
			if idx then
				table.remove(parts, idx)
			end
		end
	end))
end

local function cleanup()
	RunService:UnbindFromRenderStep("HelmetCamOverride")
	character:SetAttribute("HelmetCamActive", nil)
	character:SetAttribute("AimPitch", nil)
	character:SetAttribute("AimYaw", nil)
	character:SetAttribute("CameraShoulderSide", nil)
	character:SetAttribute("BodyLeanAngle", nil)

	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)

	if neck and neck.Parent then
		neck.C0 = originalNeckC0
	end
	if rootJoint and rootJoint.Parent then
		rootJoint.C0 = originalRootC0
	end

	for _, part in ipairs(parts) do
		if part and part.Parent then
			part.LocalTransparencyModifier = 0
		end
	end
end

local function moveTowards(current: number, target: number, maxDelta: number): number
	if current < target then
		return math.min(current + maxDelta, target)
	elseif current > target then
		return math.max(current - maxDelta, target)
	end
	return target
end

local function init()
	cleanup()
	setupParts()

	originalNeckC0 = neck.C0
	originalRootC0 = rootJoint.C0

	local _, initialYaw, _ = hrp.CFrame:ToOrientation()
	bodyYaw = initialYaw
	pitch = 0
	currentXOffset = SHOULDER_OFFSET.X
	qDownTime = nil
	eDownTime = nil
	currentLean = 0
	stepBobPhase = 0
	lastKickStamp = 0
	camRecoilPitch = 0
	camRecoilRoll = 0

	humanoid.AutoRotate = false
	character:SetAttribute("HelmetCamActive", true)
	character:SetAttribute("CameraShoulderSide", 1)
	character:SetAttribute("BodyLeanAngle", 0)

	table.insert(connections, UserInputService.InputChanged:Connect(function(input: InputObject, gpe: boolean)
		if gpe or not script.Enabled then
			return
		end
		if player:GetAttribute("UIOverlayOpen") == true then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseMovement then
			local activeSens = (player:GetAttribute("CustomSensitivity") :: number?) or SENSITIVITY
			pitch = math.clamp(pitch - (input.Delta.Y * activeSens), -PITCH_DOWN_LIMIT, PITCH_UP_LIMIT)
			bodyYaw -= input.Delta.X * activeSens
		end
	end))

	table.insert(connections, UserInputService.InputBegan:Connect(function(input: InputObject, gpe: boolean)
		if gpe or not script.Enabled then
			return
		end
		if player:GetAttribute("UIOverlayOpen") == true or player:GetAttribute("GestureMenuOpen") == true then
			return
		end

		if input.KeyCode == Enum.KeyCode.Q then
			currentXOffset = -SHOULDER_OFFSET.X
			qDownTime = os.clock()
		elseif input.KeyCode == Enum.KeyCode.E then
			currentXOffset = SHOULDER_OFFSET.X
			eDownTime = os.clock()
		end
	end))

	table.insert(connections, UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Q then
			qDownTime = nil
		elseif input.KeyCode == Enum.KeyCode.E then
			eDownTime = nil
		end
	end))

	RunService:BindToRenderStep("HelmetCamOverride", Enum.RenderPriority.Last.Value, function(dt: number)
		if not script.Enabled or not character.Parent then
			return
		end

		if player:GetAttribute("InCutscene") == true then
			return
		end

		local isOverlayOpen = player:GetAttribute("UIOverlayOpen") == true
		camera.FieldOfView = (player:GetAttribute("CustomFOV") :: number?) or FOV
		camera.CameraType = Enum.CameraType.Scriptable
		if not isOverlayOpen then
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		end

		local now = os.clock()
		local holdingQ = qDownTime ~= nil and (now - (qDownTime :: number)) >= LEAN_HOLD_DELAY
		local holdingE = eDownTime ~= nil and (now - (eDownTime :: number)) >= LEAN_HOLD_DELAY

		local targetLean = 0
		if isOverlayOpen or player:GetAttribute("GestureMenuOpen") == true then
			targetLean = 0
		elseif holdingQ and not holdingE then
			targetLean = -1
		elseif holdingE and not holdingQ then
			targetLean = 1
		end

		local leanRate = if targetLean ~= 0 then LEAN_IN_RATE else LEAN_OUT_RATE
		currentLean = moveTowards(currentLean, targetLean, dt * leanRate)

		-- Отдача в нашлемную камеру при выстреле
		local kickStamp = (character:GetAttribute("WeaponRecoilKick") :: number?) or 0
		if kickStamp > lastKickStamp then
			lastKickStamp = kickStamp
			local isAiming = character:GetAttribute("PointShooting") == true
			local mult = if isAiming then 0.65 else 1.0
			camRecoilPitch = math.clamp(camRecoilPitch + math.rad(2.4) * mult, 0, math.rad(9))
			camRecoilRoll += ((math.random() - 0.5) * 2) * math.rad(1.4) * mult
		end

		local recoilDecay = math.clamp(dt * 18, 0, 1)
		camRecoilPitch += (0 - camRecoilPitch) * recoilDecay
		camRecoilRoll += (0 - camRecoilRoll) * recoilDecay

		local leanAngle = currentLean * LEAN_MAX_ANGLE
		local shoulderRatio = if currentXOffset >= 0 then 1 else -1
		character:SetAttribute("CameraShoulderSide", shoulderRatio)
		character:SetAttribute("BodyLeanAngle", leanAngle)

		-- Лёгкое покачивание при движении
		local horizVel = Vector3.new(hrp.AssemblyLinearVelocity.X, 0, hrp.AssemblyLinearVelocity.Z).Magnitude
		local bobOffset = Vector3.zero
		if horizVel > 0.6 and humanoid.MoveDirection.Magnitude > 0.05 then
			local speedScale = math.clamp(horizVel / 10.5, 0.45, 1.55)
			stepBobPhase += dt * STEP_BOB_FREQ * speedScale
			bobOffset = Vector3.new(
				math.sin(stepBobPhase * 0.5) * STEP_BOB_AMP_X,
				math.abs(math.cos(stepBobPhase * 0.5)) * -STEP_BOB_AMP_Y,
				0
			)
		else
			stepBobPhase = 0
		end

		-- 1. Мгновенный разворот корневого партового узла (Yaw тела) вместе с камерой
		hrp.CFrame = CFrame.new(hrp.Position) * CFrame.Angles(0, bodyYaw, 0)

		-- 2. Наклон корпуса (Pitch + Lean в RootJoint) и шеи (Neck)
		local torsoPitch = pitch * TORSO_PITCH_SHARE
		local neckPitch = pitch * NECK_PITCH_SHARE
		rootJoint.C0 = originalRootC0 * CFrame.Angles(-torsoPitch, leanAngle, 0)
		neck.C0 = originalNeckC0 * CFrame.Angles(-neckPitch, 0, 0)

		character:SetAttribute("AimPitch", pitch)
		character:SetAttribute("AimYaw", 0)

		-- 3. Точка крепления камеры (чуть выше и дальше от плеча для чистого обзора)
		local headAnchorPos = hrp.Position + Vector3.new(0, 1.5, 0)
		local headAimFrame = CFrame.new(headAnchorPos) * CFrame.fromOrientation(pitch, bodyYaw, 0)
		local leanOffset = Vector3.new(
			currentLean * LEAN_SIDE_SHIFT,
			-math.abs(currentLean) * 0.06,
			0
		)
		local localCamOffset = Vector3.new(currentXOffset, SHOULDER_OFFSET.Y, SHOULDER_OFFSET.Z)
			+ leanOffset
			+ bobOffset
			local desiredWorldPos = (headAimFrame * CFrame.new(localCamOffset)).Position
		-- Защита от проваливания камеры сквозь стены в CQB
		local rayDirection = desiredWorldPos - headAnchorPos
		local hit = Workspace:Raycast(headAnchorPos, rayDirection, raycastParams)
		local finalPos = if hit then (hit.Position - rayDirection.Unit * 0.18) else desiredWorldPos
		-- 4. Ориентация камеры
		local totalPitch = pitch + camRecoilPitch
		local totalRoll = -leanAngle + camRecoilRoll
		local stabilizedRot = CFrame.fromOrientation(totalPitch, bodyYaw, totalRoll)
		camera.CFrame = CFrame.new(finalPos) * stabilizedRot
		-- 5. Скрываем мировые Head / Arms / Tool (они рендерятся через ViewModelController),
		-- оставляя видимыми Torso и ноги при взгляде вниз
		for _, part in ipairs(parts) do
			if part == hrp then
				continue
			end
			if HIDDEN_WORLD_PARTS[part.Name]
				or isHeadOrHeadAccessory(part)
				or part:FindFirstAncestorOfClass("Tool") ~= nil then
				part.LocalTransparencyModifier = 1
			else
				part.LocalTransparencyModifier = 0
			end
		end
	end)
end
script:GetPropertyChangedSignal("Enabled"):Connect(function()
	if script.Enabled then
		init()
	else
		cleanup()
	end
end)
humanoid.Died:Connect(function()
	cleanup()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
end)
if script.Enabled then
	init()
end