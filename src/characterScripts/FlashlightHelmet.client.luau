--!strict
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")
local player = Players.LocalPlayer

local character = script.Parent :: Model
local head = character:WaitForChild("Head") :: BasePart
local humanoid = character:WaitForChild("Humanoid") :: Humanoid

-- ============================================================================
-- НАСТРОЙКИ ТАКТИЧЕСКОГО НАШЛЕМНОГО ФОНАРИКА (Сбалансированный луч от головы)
-- ============================================================================
local TOGGLE_KEY = Enum.KeyCode.T
local TARGET_BRIGHTNESS = 3.6
local BEAM_ANGLE = 42 -- Полноценный тактический конус (не точка и не прожектор)
local MAX_BEAM_RANGE = 28 -- Комфортная CQB-дальность для помещений и коридоров
local LIGHT_COLOR = Color3.fromRGB(245, 247, 255)

-- Точка выхода луча строго на правом виске шлема
local HELMET_MOUNT_OFFSET = Vector3.new(0.55, 0.15, -0.35)
local MIN_WALL_RANGE = 1.8

local isLightOn = false
local currentRange = MAX_BEAM_RANGE
local currentBrightness = TARGET_BRIGHTNESS

local flashlightAttachment: Attachment? = nil
local helmetSpotLight: SpotLight? = nil
local renderConnection: RBXScriptConnection? = nil
local inputConnection: RBXScriptConnection? = nil
local cleaned = false

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.FilterDescendantsInstances = { character }
rayParams.IgnoreWater = true

local function setupHelmetLight()
	flashlightAttachment = Instance.new("Attachment")
	flashlightAttachment.Name = "HelmetFlashlightAttachment"
	flashlightAttachment.Parent = Workspace.Terrain

	helmetSpotLight = Instance.new("SpotLight")
	helmetSpotLight.Name = "HelmetSpotLight"
	helmetSpotLight.Face = Enum.NormalId.Front
	helmetSpotLight.Angle = BEAM_ANGLE
	helmetSpotLight.Range = MAX_BEAM_RANGE
	helmetSpotLight.Color = LIGHT_COLOR
	helmetSpotLight.Shadows = true
	helmetSpotLight.Brightness = 0
	helmetSpotLight.Enabled = false
	helmetSpotLight.Parent = flashlightAttachment
end

-- Проверяем стену/дверь прямо по курсу луча, игнорируя невидимые триггеры и пол/потолок
local function getWallDistance(origin: Vector3, dir: Vector3, maxDist: number): number?
	local currentOrigin = origin
	local remaining = maxDist

	for _ = 1, 4 do
		local hit = Workspace:Raycast(currentOrigin, dir * remaining, rayParams)
		if not hit then
			return nil
		end

		local part = hit.Instance
		if part.Transparency >= 0.8 or not part.CanCollide then
			local step = hit.Distance + 0.05
			remaining -= step
			if remaining <= 0.5 then
				return nil
			end
			currentOrigin = hit.Position + dir * 0.05
			continue
		end

		-- Не обрезаем луч об пол или потолок при взгляде вниз/вверх
		if math.abs(hit.Normal.Y) > 0.65 then
			return nil
		end

		return (hit.Position - origin).Magnitude
	end

	return nil
end

local function updateHelmetLightTransform(dt: number?)
	if not flashlightAttachment or not helmetSpotLight or not head.Parent then
		return
	end

	local camera = Workspace.CurrentCamera
	local exclusions: { Instance } = { character }
	if camera then table.insert(exclusions, camera) end
	rayParams.FilterDescendantsInstances = exclusions
	local mountCFrame = head.CFrame * CFrame.new(HELMET_MOUNT_OFFSET)
	flashlightAttachment.CFrame = mountCFrame

	local wallDist = getWallDistance(mountCFrame.Position, mountCFrame.LookVector, MAX_BEAM_RANGE)

	local targetRange = MAX_BEAM_RANGE
	local targetBrightness = TARGET_BRIGHTNESS

	if wallDist then
		targetRange = math.clamp(wallDist + 0.25, MIN_WALL_RANGE, MAX_BEAM_RANGE)
		local closeRatio = math.clamp(wallDist / 4.5, 0.45, 1.0)
		targetBrightness = TARGET_BRIGHTNESS * closeRatio
	end

	local alpha = if dt then 1 - math.exp(-28 * dt) else 1
	currentRange += (targetRange - currentRange) * alpha
	currentBrightness += (targetBrightness - currentBrightness) * alpha

	helmetSpotLight.Range = currentRange
	helmetSpotLight.Brightness = currentBrightness
end

local function toggleFlashlight()
	if not helmetSpotLight then
		return
	end
	isLightOn = not isLightOn

	if isLightOn then
		updateHelmetLightTransform(nil)
		helmetSpotLight.Enabled = true

		if not renderConnection then
			renderConnection = RunService.RenderStepped:Connect(function(dt: number)
				updateHelmetLightTransform(dt)
			end)
		end
	else
		helmetSpotLight.Brightness = 0
		helmetSpotLight.Enabled = false

		if renderConnection then
			renderConnection:Disconnect()
			renderConnection = nil
		end
	end
end

inputConnection = UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if cleaned or gameProcessed or humanoid.Health <= 0
		or player:GetAttribute("UIOverlayOpen") == true
		or player:GetAttribute("GestureMenuOpen") == true
		or player:GetAttribute("InCutscene") == true
		or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	if input.KeyCode == TOGGLE_KEY then
		toggleFlashlight()
	end
end)

setupHelmetLight()

local function cleanup()
	if cleaned then return end
	cleaned = true
	if inputConnection then inputConnection:Disconnect(); inputConnection = nil end
	helmetSpotLight = nil
	if renderConnection then
		renderConnection:Disconnect()
		renderConnection = nil
	end
	if flashlightAttachment then
		flashlightAttachment:Destroy()
		flashlightAttachment = nil
	end
end

humanoid.Died:Connect(cleanup)
script.Destroying:Connect(cleanup)

character.AncestryChanged:Connect(function(_: Instance, parent: Instance?)
	if not parent then cleanup() end
end)
