--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer :: Player
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

-- Список ScreenGui, при появлении которых мышь должна быть свободной
local UI_SCREEN_NAMES = {
	"MainMenuGui",
	"SetupScreenGui",
	"InGameSettingsGui",
	"CreditsInteractiveGui",
}

local existingCursor = playerGui:FindFirstChild("CustomDiamondCursorGui")
if existingCursor then existingCursor:Destroy() end

-- Создаём единый кастомный курсор-ромб (как в инвентаре) поверх всех интерфейсов
local cursorGui = Instance.new("ScreenGui")
cursorGui.Name = "CustomDiamondCursorGui"
cursorGui.IgnoreGuiInset = true
cursorGui.ResetOnSpawn = false
cursorGui.DisplayOrder = 999
cursorGui.Enabled = false
cursorGui.Parent = playerGui

local diamondCursor = Instance.new("Frame")
diamondCursor.Name = "DiamondCursor"
diamondCursor.AnchorPoint = Vector2.new(0.5, 0.5)
diamondCursor.Size = UDim2.fromOffset(10, 10)
diamondCursor.Rotation = 45
diamondCursor.BackgroundColor3 = WHITE
diamondCursor.BorderSizePixel = 0
diamondCursor.ZIndex = 100
diamondCursor.Parent = cursorGui

local stroke = Instance.new("UIStroke")
stroke.Color = BLACK
stroke.Thickness = 2
stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
stroke.LineJoinMode = Enum.LineJoinMode.Miter
stroke.Parent = diamondCursor

local function isAnyMenuOpen(): boolean
	-- В первые 2 фазы катсцены (пока курсор ещё не разблокирован) мышь не показываем
	if player:GetAttribute("InCutscene") == true and player:GetAttribute("CutsceneCursorUnlocked") ~= true then
		return false
	end

	if player:GetAttribute("UIOverlayOpen") == true then
		return true
	end

	for _, guiName in UI_SCREEN_NAMES do
		local gui = playerGui:FindFirstChild(guiName)
		if gui and gui:IsA("ScreenGui") and gui.Enabled then
			return true
		end
	end

	return false
end

-- Выполняем позже всех камер (Last + 50), чтобы гарантированно освобождать курсор и рисовать ромб
RunService:BindToRenderStep("GlobalMouseUnlockOverride", Enum.RenderPriority.Last.Value + 50, function()
	if isAnyMenuOpen() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = false

		local mPos = UserInputService:GetMouseLocation()
		diamondCursor.Position = UDim2.fromOffset(mPos.X, mPos.Y)
		cursorGui.Enabled = true
	else
		cursorGui.Enabled = false
	end
end)

-- StarterCharacterScripts runs again for every character; do not retain old GUIs/bindings.
local cleaned = false
local function cleanup()
	if cleaned then return end
	cleaned = true
	if playerGui:FindFirstChild("CustomDiamondCursorGui") == cursorGui then
		RunService:UnbindFromRenderStep("GlobalMouseUnlockOverride")
	end
	cursorGui:Destroy()
end
script.Destroying:Connect(cleanup)
local character = script.Parent
character.AncestryChanged:Connect(function(_: Instance, parent: Instance?)
	if not parent then cleanup() end
end)
