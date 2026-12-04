--!strict
-- Setup: выбор позывного ("WHO ARE YOU?") и общее окно SYSTEM SETTINGS (~).
-- Связан с серверным CharacterSwitcher для выдачи выбранной модели (GHOST / FEAR / EGO).
-- Расположение: ReplicatedStorage > Modules > Client > Setup

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")

local Setup = {}

export type CallsignChoice = "GHOST" | "FEAR" | "EGO"
export type SetupResult = CallsignChoice | "BackToMenu"

local CALLSIGN_CARDS: {
	{
		Id: CallsignChoice,
		Label: string,
		IdleSprite: string,
		HoverFrames: { string },
	}
} = {
	{
		Id = "GHOST",
		Label = "GHOST",
		IdleSprite = "rbxassetid://131658489631821",
		HoverFrames = {
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
		},
	},
	{
		Id = "FEAR",
		Label = "FEAR",
		IdleSprite = "rbxassetid://131658489631821",
		HoverFrames = {
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
		},
	},
	{
		Id = "EGO",
		Label = "EGO",
		IdleSprite = "rbxassetid://131658489631821",
		HoverFrames = {
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
			"rbxassetid://99691178252839",
		},
	},
}

local HOVER_FRAME_INTERVAL = 0.8
local MELT_COLUMNS = 36

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local rng = Random.new()

local settingsGui: ScreenGui? = nil
local settingsConnections: { RBXScriptConnection } = {}

local function getSelectCharacterEvent(): RemoteEvent?
	local eventsFolder = ReplicatedStorage:FindFirstChild("Events")
	if not eventsFolder then
		return nil
	end
	local ev = eventsFolder:FindFirstChild("SelectCharacter")
	if ev and ev:IsA("RemoteEvent") then
		return ev
	end
	return nil
end

local function applyTextConstraint(label: TextLabel | TextButton, minSize: number, maxSize: number)
	label.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = label
end

local function addSharpBorder(parent: GuiObject, color: Color3?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or WHITE
	stroke.Thickness = 2
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.Parent = parent
	return stroke
end

local function bindSharpButton(
	connList: { RBXScriptConnection },
	btn: TextButton,
	onClick: () -> ()
)
	table.insert(connList, btn.MouseEnter:Connect(function()
		btn.BackgroundColor3 = WHITE
		btn.TextColor3 = BLACK
	end))
	table.insert(connList, btn.MouseLeave:Connect(function()
		btn.BackgroundColor3 = BLACK
		btn.TextColor3 = WHITE
	end))
	table.insert(connList, btn.Activated:Connect(onClick))
end

-- ============================================================================
-- ОБЩЕЕ ОКНО SYSTEM SETTINGS (для главного меню и внутриигровой клавиши ~)
-- ============================================================================
function Setup.BuildSettingsContent(
	player: Player,
	modal: Frame,
	connList: { RBXScriptConnection },
	includeExitButton: boolean,
	onExitToMenu: (() -> ())?
)
	local sensValues = { 0.0014, 0.0022, 0.0032, 0.0044 }
	local sensNames = { "LOW", "DEFAULT", "HIGH", "EXTREME" }
	local currentSensIdx = (player:GetAttribute("SensPresetIndex") :: number?) or 2

	local fovValues = { 86, 94, 102, 110 }
	local currentFovIdx = (player:GetAttribute("FovPresetIndex") :: number?) or 2

	local volValues = { 0, 0.25, 0.5, 0.75, 1.0 }
	local volNames = { "MUTE (0%)", "25%", "50%", "75%", "100%" }
	local currentVolIdx = (player:GetAttribute("VolumePresetIndex") :: number?) or 5

	local grainValues = { 1.0, 0.96, 0.93, 0.89 }
	local grainNames = { "OFF", "LOW", "DEFAULT", "HEAVY" }
	local currentGrainIdx = (player:GetAttribute("GrainPresetIndex") :: number?) or 3

	local rowHeight = if includeExitButton then 0.12 else 0.145
	local rowGap = if includeExitButton then 0.025 else 0.035
	local nextY = 0.215

	local function createSettingRow(initialText: string, onClick: (btn: TextButton) -> ())
		local btn = Instance.new("TextButton")
		btn.Position = UDim2.fromScale(0.04, nextY)
		btn.Size = UDim2.fromScale(0.92, rowHeight)
		btn.BackgroundColor3 = BLACK
		btn.BorderSizePixel = 0
		btn.Text = " " .. initialText
		btn.TextColor3 = WHITE
		btn.Font = Enum.Font.RobotoMono
		btn.TextXAlignment = Enum.TextXAlignment.Left
		btn.AutoButtonColor = false
		btn.ZIndex = modal.ZIndex + 1
		applyTextConstraint(btn, 14, 24)
		btn.Parent = modal
		addSharpBorder(btn, WHITE)

		bindSharpButton(connList, btn, function()
			onClick(btn)
		end)

		nextY += rowHeight + rowGap
	end

	-- 1. Чувствительность мыши
	createSettingRow("LOOK SENSITIVITY: " .. sensNames[currentSensIdx], function(btn)
		currentSensIdx = (currentSensIdx % #sensValues) + 1
		player:SetAttribute("SensPresetIndex", currentSensIdx)
		player:SetAttribute("CustomSensitivity", sensValues[currentSensIdx])
		btn.Text = " LOOK SENSITIVITY: " .. sensNames[currentSensIdx]
	end)

	-- 2. Поле зрения FOV
	createSettingRow("CAMERA FOV: " .. tostring(fovValues[currentFovIdx]), function(btn)
		currentFovIdx = (currentFovIdx % #fovValues) + 1
		player:SetAttribute("FovPresetIndex", currentFovIdx)
		player:SetAttribute("CustomFOV", fovValues[currentFovIdx])
		btn.Text = " CAMERA FOV: " .. tostring(fovValues[currentFovIdx])
	end)

	-- 3. Общая громкость звука
	createSettingRow("MASTER VOLUME: " .. volNames[currentVolIdx], function(btn)
		currentVolIdx = (currentVolIdx % #volValues) + 1
		player:SetAttribute("VolumePresetIndex", currentVolIdx)
		local vol = volValues[currentVolIdx]
		player:SetAttribute("MasterVolume", vol)
		SoundService.RespectFilteringEnabled = true
		for _, inst in ipairs(SoundService:GetDescendants()) do
			if inst:IsA("SoundGroup") then
				inst.Volume = vol
			end
		end
		btn.Text = " MASTER VOLUME: " .. volNames[currentVolIdx]
	end)

	-- 4. Интенсивность зернистости камеры
	createSettingRow("FILM GRAIN: " .. grainNames[currentGrainIdx], function(btn)
		currentGrainIdx = (currentGrainIdx % #grainValues) + 1
		player:SetAttribute("GrainPresetIndex", currentGrainIdx)
		player:SetAttribute("CustomGrainTransparency", grainValues[currentGrainIdx])
		btn.Text = " FILM GRAIN: " .. grainNames[currentGrainIdx]
	end)

	-- 5. Кнопка выхода в главное меню (только внутри уровня)
	if includeExitButton and onExitToMenu then
		local exitBtn = Instance.new("TextButton")
		exitBtn.AnchorPoint = Vector2.new(0, 1)
		exitBtn.Position = UDim2.fromScale(0.04, 0.96)
		exitBtn.Size = UDim2.fromScale(0.92, 0.13)
		exitBtn.BackgroundColor3 = BLACK
		exitBtn.BorderSizePixel = 0
		exitBtn.Text = " < EXIT TO MAIN MENU"
		exitBtn.TextColor3 = WHITE
		exitBtn.Font = Enum.Font.RobotoMono
		exitBtn.TextXAlignment = Enum.TextXAlignment.Left
		exitBtn.AutoButtonColor = false
		exitBtn.ZIndex = modal.ZIndex + 1
		applyTextConstraint(exitBtn, 15, 25)
		exitBtn.Parent = modal
		addSharpBorder(exitBtn, WHITE)

		bindSharpButton(connList, exitBtn, onExitToMenu)
	end
end

function Setup.IsSettingsOpen(): boolean
	return settingsGui ~= nil and settingsGui.Parent ~= nil
end

function Setup.CloseSettings(player: Player)
	for _, c in settingsConnections do
		c:Disconnect()
	end
	table.clear(settingsConnections)

	if settingsGui then
		settingsGui:Destroy()
		settingsGui = nil
	end

	local playerGui = player:FindFirstChild("PlayerGui")
	local hasSetupScreen = playerGui and playerGui:FindFirstChild("SetupScreenGui") ~= nil
	local hasMainMenu = playerGui and playerGui:FindFirstChild("MainMenuGui") ~= nil

	if not hasSetupScreen and not hasMainMenu then
		player:SetAttribute("UIOverlayOpen", nil)
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = false
	end
end

function Setup.ToggleSettings(player: Player, onExitToMenu: (() -> ())?)
	if Setup.IsSettingsOpen() then
		Setup.CloseSettings(player)
		return
	end

	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	if playerGui:FindFirstChild("SetupScreenGui") or playerGui:FindFirstChild("MainMenuGui") then
		return
	end

	player:SetAttribute("UIOverlayOpen", true)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true

	local gui = Instance.new("ScreenGui")
	gui.Name = "InGameSettingsGui"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 104
	gui.Parent = playerGui
	settingsGui = gui

	local dim = Instance.new("Frame")
	dim.Name = "Backdrop"
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = BLACK
	dim.BackgroundTransparency = 0.45
	dim.BorderSizePixel = 0
	dim.ZIndex = 1
	dim.Parent = gui

	local modal = Instance.new("Frame")
	modal.Name = "InGameSettingsModal"
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.5)
	modal.Size = UDim2.fromScale(0.56, 0.64)
	modal.BackgroundColor3 = BLACK
	modal.BorderSizePixel = 0
	modal.ZIndex = 2
	modal.Parent = gui
	addSharpBorder(modal, WHITE)

	local header = Instance.new("TextLabel")
	header.Position = UDim2.fromScale(0.04, 0.03)
	header.Size = UDim2.fromScale(0.68, 0.12)
	header.BackgroundTransparency = 1
	header.Text = "SYSTEM SETTINGS"
	header.TextColor3 = WHITE
	header.Font = Enum.Font.RobotoMono
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.ZIndex = 3
	applyTextConstraint(header, 18, 32)
	header.Parent = modal

	local closeBtn = Instance.new("TextButton")
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.fromScale(0.96, 0.035)
	closeBtn.Size = UDim2.fromScale(0.24, 0.11)
	closeBtn.BackgroundColor3 = BLACK
	closeBtn.BorderSizePixel = 0
	closeBtn.Text = "[~] RESUME"
	closeBtn.TextColor3 = WHITE
	closeBtn.Font = Enum.Font.RobotoMono
	closeBtn.AutoButtonColor = false
	closeBtn.ZIndex = 3
		applyTextConstraint(closeBtn, 14, 22)
	closeBtn.Parent = modal
	addSharpBorder(closeBtn, WHITE)
	bindSharpButton(settingsConnections, closeBtn, function()
		Setup.CloseSettings(player)
	end)
	local divider = Instance.new("Frame")
	divider.Position = UDim2.fromScale(0, 0.175)
	divider.Size = UDim2.new(1, 0, 0, 2)
	divider.BackgroundColor3 = WHITE
	divider.BorderSizePixel = 0
	divider.ZIndex = 3
	divider.Parent = modal
	Setup.BuildSettingsContent(player, modal, settingsConnections, true, function()
		Setup.CloseSettings(player)
		if onExitToMenu then
			onExitToMenu()
		end
	end)
end
-- ============================================================================
-- СТАРТОВЫЙ ЭКРАН ПРИ ВХОДЕ НА КАРТУ: "WHO ARE YOU?" (GHOST / FEAR / EGO)
-- ============================================================================
local function runCallsignStage(root: Frame): CallsignChoice | "BackToMenu"
	local stageGroup = Instance.new("Frame")
	stageGroup.Name = "CallsignStageGroup"
	stageGroup.Size = UDim2.fromScale(1, 1)
	stageGroup.BackgroundTransparency = 1
	stageGroup.BorderSizePixel = 0
	stageGroup.Parent = root
	local connections: { RBXScriptConnection } = {}
	local selectedResult: (CallsignChoice | "BackToMenu")? = nil
	local choiceEvent = Instance.new("BindableEvent")
	local topLeftBtn = Instance.new("TextButton")
	topLeftBtn.Name = "BackToMenuBtn"
	topLeftBtn.Position = UDim2.fromScale(0.025, 0.06)
	topLeftBtn.Size = UDim2.fromScale(0.22, 0.065)
	topLeftBtn.BackgroundColor3 = BLACK
	topLeftBtn.BorderSizePixel = 0
	topLeftBtn.Text = "< MAIN MENU"
	topLeftBtn.TextColor3 = WHITE
	topLeftBtn.Font = Enum.Font.RobotoMono
	topLeftBtn.AutoButtonColor = false
	topLeftBtn.ZIndex = 10
	applyTextConstraint(topLeftBtn, 14, 24)
	topLeftBtn.Parent = stageGroup
	addSharpBorder(topLeftBtn, WHITE)
	bindSharpButton(connections, topLeftBtn, function()
		if selectedResult ~= nil then return end
		selectedResult = "BackToMenu"
		choiceEvent:Fire("BackToMenu")
	end)
	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "CallsignTitle"
	titleLabel.AnchorPoint = Vector2.new(0.5, 0)
	titleLabel.Position = UDim2.fromScale(0.5, 0.10)
	titleLabel.Size = UDim2.fromScale(0.75, 0.14)
	titleLabel.BackgroundTransparency = 1
	titleLabel.BorderSizePixel = 0
	titleLabel.Text = "WHO ARE YOU?"
	titleLabel.TextColor3 = WHITE
	titleLabel.Font = Enum.Font.RobotoMono
	titleLabel.TextXAlignment = Enum.TextXAlignment.Center
	titleLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(titleLabel, 24, 54)
	titleLabel.Parent = stageGroup
	local positionsX = { 0.20, 0.50, 0.80 }
	for idx, cardCfg in ipairs(CALLSIGN_CARDS) do
		local posX = positionsX[idx] or 0.5
		local button = Instance.new("TextButton")
		button.Name = cardCfg.Id .. "_CardButton"
		button.AnchorPoint = Vector2.new(0.5, 0.5)
		button.Position = UDim2.fromScale(posX, 0.60)
		button.Size = UDim2.fromScale(0.26, 0.48)
		button.BackgroundColor3 = BLACK
		button.BackgroundTransparency = 0
		button.BorderSizePixel = 0
		button.Text = ""
		button.AutoButtonColor = false
		button.Parent = stageGroup
		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.AspectRatio = 0.80
		aspect.Parent = button
		addSharpBorder(button, WHITE)
		local spriteArea = Instance.new("Frame")
		spriteArea.Name = "SpriteArea"
		spriteArea.Position = UDim2.fromScale(0, 0)
		spriteArea.Size = UDim2.fromScale(1, 0.80)
		spriteArea.BackgroundTransparency = 1
		spriteArea.BorderSizePixel = 0
		spriteArea.Parent = button
		local sprite = Instance.new("ImageLabel")
		sprite.Name = "PreviewSprite"
		sprite.AnchorPoint = Vector2.new(0.5, 0.5)
		sprite.Position = UDim2.fromScale(0.5, 0.5)
		sprite.Size = UDim2.fromScale(0.82, 0.82)
		sprite.BackgroundTransparency = 1
		sprite.BorderSizePixel = 0
		sprite.ScaleType = Enum.ScaleType.Fit
		sprite.ResampleMode = Enum.ResamplerMode.Pixelated
		sprite.Image = cardCfg.IdleSprite
		sprite.Parent = spriteArea
		local divider = Instance.new("Frame")
		divider.Name = "DividerLine"
		divider.AnchorPoint = Vector2.new(0, 0.5)
		divider.Position = UDim2.fromScale(0, 0.80)
		divider.Size = UDim2.new(1, 0, 0, 2)
		divider.BackgroundColor3 = WHITE
		divider.BorderSizePixel = 0
		divider.Parent = button
		local nameLabel = Instance.new("TextLabel")
		nameLabel.Name = "CallsignLabel"
		nameLabel.Position = UDim2.fromScale(0, 0.80)
		nameLabel.Size = UDim2.fromScale(1, 0.20)
		nameLabel.BackgroundTransparency = 1
		nameLabel.BorderSizePixel = 0
		nameLabel.Text = cardCfg.Label
		nameLabel.TextColor3 = WHITE
		nameLabel.Font = Enum.Font.RobotoMono
		nameLabel.TextXAlignment = Enum.TextXAlignment.Center
		nameLabel.TextYAlignment = Enum.TextYAlignment.Center
		applyTextConstraint(nameLabel, 18, 36)
		nameLabel.Parent = button
		local isHovered = false
		local frameIndex = 1
		local frameTimer = 0
		table.insert(connections, button.MouseEnter:Connect(function()
			isHovered = true
			frameIndex = 1
			frameTimer = 0
			button.BackgroundColor3 = WHITE
			divider.BackgroundColor3 = BLACK
			nameLabel.TextColor3 = BLACK
			if #cardCfg.HoverFrames > 0 then
				sprite.Image = cardCfg.HoverFrames[frameIndex]
			end
		end))
		table.insert(connections, button.MouseLeave:Connect(function()
			isHovered = false
			frameIndex = 1
			frameTimer = 0
			button.BackgroundColor3 = BLACK
			divider.BackgroundColor3 = WHITE
			nameLabel.TextColor3 = WHITE
			sprite.Image = cardCfg.IdleSprite
		end))
		table.insert(connections, RunService.RenderStepped:Connect(function(dt: number)
			if not isHovered or #cardCfg.HoverFrames <= 1 then
				return
			end
			frameTimer += dt
			if frameTimer >= HOVER_FRAME_INTERVAL then
				frameTimer = 0
				frameIndex = (frameIndex % #cardCfg.HoverFrames) + 1
				sprite.Image = cardCfg.HoverFrames[frameIndex]
			end
		end))
		table.insert(connections, button.Activated:Connect(function()
			if selectedResult ~= nil then
				return
			end
			selectedResult = cardCfg.Id
			choiceEvent:Fire(cardCfg.Id)
		end))
	end
	local chosen: CallsignChoice | "BackToMenu" = choiceEvent.Event:Wait()
	choiceEvent:Destroy()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	stageGroup:Destroy()
	return chosen
end
local function waitForCharacterSwitch(player: Player, targetCallsign: string)
	local deadline = os.clock() + 3.0
	while os.clock() < deadline do
		local char = player.Character
		if char and char.Parent and char:GetAttribute("AppliedCallsignRig") == targetCallsign then
			return
		end
		task.wait(0.05)
	end
end
local function runInitialSetupScreen(player: Player): SetupResult
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	if playerGui:FindFirstChild("SetupScreenGui") then
		local existingCallsign = player:GetAttribute("SelectedCallsign")
		if existingCallsign == "GHOST" or existingCallsign == "FEAR" or existingCallsign == "EGO" then
			return existingCallsign
		end
		return "EGO"
	end
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local savedWalkSpeed = if humanoid then humanoid.WalkSpeed else 10
	if humanoid then
		humanoid.WalkSpeed = 0
	end
	player:SetAttribute("UIOverlayOpen", true)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
	local gui = Instance.new("ScreenGui")
	gui.Name = "SetupScreenGui"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 105
	gui.Parent = playerGui
	local root = Instance.new("Frame")
	root.Name = "RootContainer"
	root.Size = UDim2.fromScale(1, 1)
	root.Position = UDim2.fromScale(0, 0)
	root.BackgroundColor3 = BLACK
	root.BackgroundTransparency = 0
	root.BorderSizePixel = 0
	root.Parent = gui
	local callsignResult = runCallsignStage(root)
	if callsignResult == "BackToMenu" then
		if humanoid and humanoid.Parent then
			humanoid.WalkSpeed = savedWalkSpeed
		end
		player:SetAttribute("UIOverlayOpen", nil)
		gui:Destroy()
		return "BackToMenu"
	end
	-- Фиксируем выбор на клиенте и отправляем команду серверному CharacterSwitcher
	player:SetAttribute("SelectedCallsign", callsignResult)
	player:SetAttribute("SetupCompleted", true)
	local selectEv = getSelectCharacterEvent()
	if selectEv then
		selectEv:FireServer(callsignResult)
	end
	root.BackgroundTransparency = 0
	local alrightLabel = Instance.new("TextLabel")
	alrightLabel.Name = "AlrightLabel"
	alrightLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	alrightLabel.Position = UDim2.fromScale(0.5, 0.5)
	alrightLabel.Size = UDim2.fromScale(0.8, 0.25)
	alrightLabel.BackgroundTransparency = 1
	alrightLabel.BorderSizePixel = 0
	alrightLabel.Text = "Alright."
	alrightLabel.TextColor3 = WHITE
	alrightLabel.TextTransparency = 0
	alrightLabel.Font = Enum.Font.RobotoMono
	alrightLabel.TextXAlignment = Enum.TextXAlignment.Center
	alrightLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(alrightLabel, 28, 64)
	alrightLabel.Parent = root
	-- Ждём выдачи новой модели персонажа сервером во время заставки "Alright."
	waitForCharacterSwitch(player, callsignResult)
	local updatedChar = player.Character
	local updatedHum = if updatedChar then updatedChar:FindFirstChildOfClass("Humanoid") else nil
	if updatedHum and updatedHum.Parent then
		updatedHum.WalkSpeed = savedWalkSpeed
	end
	player:SetAttribute("UIOverlayOpen", nil)
	UserInputService.MouseIconEnabled = false
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	local fadeSteps = { 0, 0.25, 0.5, 0.75, 1 }
	for _, alpha in fadeSteps do
		alrightLabel.TextTransparency = alpha
		task.wait(0.3)
	end
	local meltContainer = Instance.new("Frame")
	meltContainer.Name = "DoomMeltContainer"
	meltContainer.Size = UDim2.fromScale(1, 1)
	meltContainer.BackgroundTransparency = 1
	meltContainer.BorderSizePixel = 0
	meltContainer.Parent = gui
	local strips: { Frame } = table.create(MELT_COLUMNS)
	local delays: { number } = table.create(MELT_COLUMNS)
	local stepHeight = rng:NextInteger(0, 6)
	local maxDelay = 0
	for i = 1, MELT_COLUMNS do
		stepHeight = math.clamp(stepHeight + rng:NextInteger(-1, 1), 0, 9)
		local delaySec = stepHeight * 0.035
		delays[i] = delaySec
		if delaySec > maxDelay then
			maxDelay = delaySec
		end
		local strip = Instance.new("Frame")
		strip.Name = "MeltStrip_" .. i
		strip.Position = UDim2.fromScale((i - 1) / MELT_COLUMNS, 0)
		strip.Size = UDim2.new(1 / MELT_COLUMNS, 1, 1, 0)
		strip.BackgroundColor3 = BLACK
		strip.BackgroundTransparency = 0
		strip.BorderSizePixel = 0
		strip.Parent = meltContainer
		strips[i] = strip
	end
	root:Destroy()
	local dropDuration = 0.55
	local dropTweenInfo = TweenInfo.new(dropDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	for i = 1, MELT_COLUMNS do
		local strip = strips[i]
		task.delay(delays[i], function()
			if strip.Parent then
				TweenService:Create(strip, dropTweenInfo, {
					Position = UDim2.fromScale((i - 1) / MELT_COLUMNS, 1),
				}):Play()
			end
		end)
	end
	task.wait(maxDelay + dropDuration + 0.05)
	gui:Destroy()
	return callsignResult
end
function Setup.Run(player: Player): SetupResult
	if player:GetAttribute("SetupCompleted") == true then
		local existing = player:GetAttribute("SelectedCallsign")
		if existing == "GHOST" or existing == "FEAR" or existing == "EGO" then
			return existing
		end
		return "EGO"
	end
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local menuGui = playerGui:FindFirstChild("MainMenuGui")
	while menuGui and menuGui.Parent do
		task.wait(0.05)
	end
	return runInitialSetupScreen(player)
end
return Setup