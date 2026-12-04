--!strict
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TeleportService = game:GetService("TeleportService")
local SoundService = game:GetService("SoundService")

local Setup = require(script.Parent:WaitForChild("Setup"))
local Shop = require(script.Parent:WaitForChild("Shop"))

local MainMenu = {}

-- ============================================================================
-- НАСТРОЙКИ РЕЖИМА (Лобби vs Карта)
-- ============================================================================
local IS_LOBBY_PLACE = true

local MAPS: { { id: string, placeId: number, title: string, desc: string } } = {
	{ id = "TestFacility", placeId = 0, title = "01 TEST FACILITY", desc = "TRAINING GROUNDS" },
	{ id = "Warehouse", placeId = 0, title = "02 IN DEVELOPMENT", desc = "1" },
}

-- ============================================================================
-- НАСТРОЙКИ ЗВУКОВ И МУЗЫКИ (Вставь сюда свои rbxassetid://...)
-- ============================================================================
local MENU_MUSIC_ID = "rbxassetid://9043359885" -- Фоновая музыка главного меню
local MENU_MUSIC_VOLUME = 0.45

local BUTTON_CLICK_SOUND_ID = "rbxassetid://14627629619" -- Звук нажатия на кнопку
local BUTTON_HOVER_SOUND_ID = "rbxassetid://121708871485675" -- Звук наведения на кнопку (оставь 0, если не нужен)
local UI_SOUND_VOLUME = 0.6

local MAP_START_SOUND_ID = "rbxassetid://0" -- Звук на чёрном экране перед запуском Setup
local MAP_START_SOUND_VOLUME = 0.75
local MAP_START_BLACKOUT_TIME = 1.6 -- Длительность чёрного экрана (сек), если звук короче или не указан
local SHOP_BLACKOUT_TIME = 0.5 -- Длительность чёрного экрана при переходе в Shop

-- ============================================================================
-- НАСТРОЙКИ СПРАЙТОВ И ТАЙМЕРОВ
-- ============================================================================
local BACKGROUND_IMAGES: { string } = {
	"rbxassetid://113138578360963",
	"rbxassetid://113138578360963",
}
local BG_SWITCH_INTERVAL = 2.0 -- Резкая смена фона раз в 2 секунды

local HEAD_SPRITES: { string } = {
	"rbxassetid://88710939062257",
	"rbxassetid://131658489631821",
	"rbxassetid://132777923434408",
	"rbxassetid://93823768417637",
}
local HEAD_SWITCH_INTERVAL = 2.5 -- Резкая смена спрайта головы раз в 2.5 секунды

-- Покадровое появление кнопок (ровно 1 секунда, дискретные шаги)
local BUTTON_SLIDE_DURATION = 1.0
local BUTTON_STEP_COUNT = 8

-- Независимое дёрганное смещение элементов вокруг их центра
local JITTER_INTERVAL = 0.8 -- Раз в 0.8 секунды
local JITTER_MAX_PIXELS = 3 -- Не дальше 3 пикселей от центра

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local rng = Random.new()

local function isValidAssetId(id: string): boolean
	if id == "" or id == "rbxassetid://0" then
		return false
	end
	local num = string.match(id, "%d+$")
	return num ~= nil and num ~= "0"
end

local function playOneShotSound(soundId: string, volume: number): Sound?
	if not isValidAssetId(soundId) then
		return nil
	end
	local s = Instance.new("Sound")
	s.SoundId = soundId
	s.Volume = volume
	s.Parent = SoundService
	s:Play()
	s.Ended:Once(function()
		if s.Parent then
			s:Destroy()
		end
	end)
	return s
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

local function addDividerLine(parent: GuiObject, posY: number, color: Color3?): Frame
	local line = Instance.new("Frame")
	line.Name = "Divider"
	line.Position = UDim2.fromScale(0, posY)
	line.Size = UDim2.new(1, 0, 0, 2)
	line.BackgroundColor3 = color or WHITE
	line.BorderSizePixel = 0
	line.ZIndex = parent.ZIndex + 1
	line.Parent = parent
	return line
end

function MainMenu.Run(player: Player)
	if not IS_LOBBY_PLACE or player:GetAttribute("MainMenuCompleted") then
		return
	end

	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	if playerGui:FindFirstChild("MainMenuGui") then
		return
	end

	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local savedWalkSpeed = if humanoid then humanoid.WalkSpeed else 10
	if humanoid then
		humanoid.WalkSpeed = 0
	end

	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true

	-- Запускаем фоновую музыку меню
	local bgMusic: Sound? = nil
	if isValidAssetId(MENU_MUSIC_ID) then
		local music = Instance.new("Sound")
		music.Name = "MainMenuMusic"
		music.SoundId = MENU_MUSIC_ID
		music.Volume = MENU_MUSIC_VOLUME
		music.Looped = true
		music.Parent = SoundService
		music:Play()
		bgMusic = music
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MainMenuGui"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 110
	gui.Parent = playerGui

	-- Список элементов с независимым дёрганием вокруг своего центра
	type JitterNode = {
		element: GuiObject,
		basePos: UDim2,
		timer: number,
		active: boolean,
	}
	local jitterNodes: { JitterNode } = {}

	local function registerJitter(element: GuiObject, basePos: UDim2, startActive: boolean): JitterNode
		local node: JitterNode = {
			element = element,
			basePos = basePos,
			timer = rng:NextNumber(0, JITTER_INTERVAL * 0.85),
			active = startActive,
		}
		table.insert(jitterNodes, node)
		return node
	end

	-- ========================================================================
	-- 1. ФОН ИЗ СТАТИЧНЫХ КАРТИНОК (резкая смена раз в 2 сек)
	-- ========================================================================
	local bgImage = Instance.new("ImageLabel")
	bgImage.Name = "BackgroundSlideshow"
	bgImage.Size = UDim2.fromScale(1, 1)
	bgImage.Position = UDim2.fromScale(0, 0)
	bgImage.BackgroundColor3 = BLACK
	bgImage.BorderSizePixel = 0
	bgImage.ScaleType = Enum.ScaleType.Crop
	bgImage.Image = if #BACKGROUND_IMAGES > 0 then BACKGROUND_IMAGES[1] else ""
	bgImage.Parent = gui

	-- ========================================================================
	-- 2. ВЕРХНЯЯ ПЛАШКА ЗАГОЛОВКА (опущена ниже системных иконок Roblox)
	-- ========================================================================
	local headerBasePos = UDim2.fromScale(0.015, 0.085)
	local headerBox = Instance.new("Frame")
	headerBox.Name = "HeaderBox"
	headerBox.Position = headerBasePos
	headerBox.Size = UDim2.fromScale(0.66, 0.17)
	headerBox.BackgroundColor3 = BLACK
	headerBox.BorderSizePixel = 0
	headerBox.ZIndex = 2
	headerBox.Parent = gui
	addSharpBorder(headerBox, WHITE)
	registerJitter(headerBox, headerBasePos, true)

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "GameTitle"
	titleLabel.Position = UDim2.fromScale(0.025, 0.06)
	titleLabel.Size = UDim2.fromScale(0.95, 0.54)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Text = "Camera test Place"
	titleLabel.TextColor3 = WHITE
	titleLabel.Font = Enum.Font.RobotoMono
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextYAlignment = Enum.TextYAlignment.Center
	titleLabel.ZIndex = 3
	applyTextConstraint(titleLabel, 22, 54)
	titleLabel.Parent = headerBox

	addDividerLine(headerBox, 0.64, WHITE)

	local authorLabel = Instance.new("TextLabel")
	authorLabel.Name = "AuthorLabel"
	authorLabel.AnchorPoint = Vector2.new(1, 1)
	authorLabel.Position = UDim2.fromScale(0.975, 0.96)
	authorLabel.Size = UDim2.fromScale(0.55, 0.28)
	authorLabel.BackgroundTransparency = 1
	authorLabel.Text = "by 2020mods"
	authorLabel.TextColor3 = WHITE
	authorLabel.Font = Enum.Font.RobotoMono
	authorLabel.TextXAlignment = Enum.TextXAlignment.Right
	authorLabel.TextYAlignment = Enum.TextYAlignment.Center
	authorLabel.ZIndex = 3
	applyTextConstraint(authorLabel, 14, 28)
	authorLabel.Parent = headerBox

	-- ========================================================================
	-- 3. ПРАВЫЙ БЛОК С ГОЛОВОЙ (спрайт меняется каждые 2.5 секунды)
	-- ========================================================================
	local headBasePos = UDim2.fromScale(0.955, 0.28)
	local headBox = Instance.new("Frame")
	headBox.Name = "HeadPreviewBox"
	headBox.AnchorPoint = Vector2.new(1, 0)
	headBox.Position = headBasePos
	headBox.Size = UDim2.fromScale(0.36, 0.58)
	headBox.BackgroundColor3 = BLACK
	headBox.BorderSizePixel = 0
	headBox.ZIndex = 2
	headBox.Parent = gui
	addSharpBorder(headBox, WHITE)
	registerJitter(headBox, headBasePos, true)

	local headAspect = Instance.new("UIAspectRatioConstraint")
	headAspect.AspectRatio = 0.92
	headAspect.Parent = headBox

	local headSprite = Instance.new("ImageLabel")
	headSprite.Name = "HeadSprite"
	headSprite.AnchorPoint = Vector2.new(0.5, 0.5)
	headSprite.Position = UDim2.fromScale(0.5, 0.5)
	headSprite.Size = UDim2.fromScale(0.84, 0.84)
	headSprite.BackgroundTransparency = 1
	headSprite.ScaleType = Enum.ScaleType.Fit
	headSprite.ResampleMode = Enum.ResamplerMode.Pixelated
	headSprite.Image = if #HEAD_SPRITES > 0 then HEAD_SPRITES[1] else ""
	headSprite.ZIndex = 3
	headSprite.Parent = headBox

	-- ========================================================================
	-- 4. ЛЕВЫЙ БЛОК КНОПОК (покадровый выезд за 1 секунду + дёргание)
	-- ========================================================================
	local menuBasePos = UDim2.fromScale(0.025, 0.40)
	local menuPanel = Instance.new("Frame")
	menuPanel.Name = "LeftMenuPanel"
	menuPanel.Position = menuBasePos
	menuPanel.Size = UDim2.fromScale(0.39, 0.56)
	menuPanel.BackgroundColor3 = BLACK
	menuPanel.BorderSizePixel = 0
		menuPanel.ClipsDescendants = true
	menuPanel.ZIndex = 2
	menuPanel.Parent = gui
	addSharpBorder(menuPanel, WHITE)
	registerJitter(menuPanel, menuBasePos, true)
	local connections: { RBXScriptConnection } = {}
	local subModal: Frame? = nil
	local missionStartedEvent = Instance.new("BindableEvent")
	local isDeploying = false
	local isShopTransitioning = false
	local function closeSubModal()
		if subModal then
			subModal:Destroy()
			subModal = nil
		end
	end
	local function runBlackoutFlash(duration: number, onMidpoint: (() -> ())?)
		local blackout = Instance.new("Frame")
		blackout.Name = "ShortBlackoutTransition"
		blackout.Size = UDim2.fromScale(1, 1)
		blackout.Position = UDim2.fromScale(0, 0)
		blackout.BackgroundColor3 = BLACK
		blackout.BackgroundTransparency = 0
		blackout.BorderSizePixel = 0
		blackout.ZIndex = 100
		blackout.Parent = gui
		task.wait(duration)
		if onMidpoint then
			onMidpoint()
		end
		if blackout.Parent then
			blackout:Destroy()
		end
	end
	local function openShopWithTransition()
		if isDeploying or isShopTransitioning or Shop.IsOpen() then
			return
		end
		isShopTransitioning = true
		closeSubModal()
		task.spawn(function()
			runBlackoutFlash(SHOP_BLACKOUT_TIME, function()
				if gui.Parent then
					Shop.Open(player, gui, function()
						if gui.Parent then
							task.spawn(function()
								runBlackoutFlash(SHOP_BLACKOUT_TIME, nil)
							end)
						end
					end)
				end
			end)
			isShopTransitioning = false
		end)
	end
	local function startMission(mapInfo: { id: string, placeId: number, title: string, desc: string })
		if isDeploying then
			return
		end
		isDeploying = true
		Shop.Close()
		player:SetAttribute("SelectedMap", mapInfo.id)
		player:SetAttribute("MainMenuCompleted", true)
		for _, c in connections do
			c:Disconnect()
		end
		table.clear(connections)
		table.clear(jitterNodes)
		-- Останавливаем фоновую музыку меню
		if bgMusic then
			bgMusic:Stop()
			bgMusic:Destroy()
			bgMusic = nil
		end
		-- Чёрный экран перехода перед появлением Setup
		local blackout = Instance.new("Frame")
		blackout.Name = "BlackoutTransition"
		blackout.Size = UDim2.fromScale(1, 1)
		blackout.Position = UDim2.fromScale(0, 0)
		blackout.BackgroundColor3 = BLACK
		blackout.BackgroundTransparency = 0
		blackout.BorderSizePixel = 0
		blackout.ZIndex = 100
		blackout.Parent = gui
		-- Звук перехода на чёрном экране
		local startSound = playOneShotSound(MAP_START_SOUND_ID, MAP_START_SOUND_VOLUME)
		if startSound then
			local waitStart = os.clock()
			if startSound.TimeLength <= 0 then
				startSound.Loaded:Wait()
			end
			local duration = math.max(MAP_START_BLACKOUT_TIME, startSound.TimeLength)
			while os.clock() - waitStart < duration do
				task.wait(0.05)
			end
		else
			task.wait(MAP_START_BLACKOUT_TIME)
		end
		if mapInfo.placeId and mapInfo.placeId > 0 and mapInfo.placeId ~= game.PlaceId then
			local teleportOptions = Instance.new("TeleportOptions")
			teleportOptions:SetTeleportData({
				SelectedMap = mapInfo.id,
				CustomSensitivity = player:GetAttribute("CustomSensitivity"),
				CustomFOV = player:GetAttribute("CustomFOV"),
				MasterVolume = player:GetAttribute("MasterVolume"),
				CustomGrainTransparency = player:GetAttribute("CustomGrainTransparency"),
			})
			local ok, err = pcall(function()
				TeleportService:TeleportAsync(mapInfo.placeId, { player }, teleportOptions)
			end)
			if not ok then
				warn("Teleport failed: " .. tostring(err))
				isDeploying = false
			end
			return
		end
		if humanoid and humanoid.Parent then
			humanoid.WalkSpeed = savedWalkSpeed
		end
		gui:Destroy()
		missionStartedEvent:Fire()
	end
	local function bindSharpButton(btn: TextButton, onClick: () -> (), childLabels: { TextLabel }?, childLines: { Frame }?, playDefaultClick: boolean?)
		table.insert(connections, btn.MouseEnter:Connect(function()
			playOneShotSound(BUTTON_HOVER_SOUND_ID, UI_SOUND_VOLUME * 0.6)
			btn.BackgroundColor3 = WHITE
			btn.TextColor3 = BLACK
			if childLabels then
				for _, lbl in childLabels do
					lbl.TextColor3 = BLACK
				end
			end
			if childLines then
				for _, line in childLines do
					line.BackgroundColor3 = BLACK
				end
			end
		end))
		table.insert(connections, btn.MouseLeave:Connect(function()
			btn.BackgroundColor3 = BLACK
			btn.TextColor3 = WHITE
			if childLabels then
				for _, lbl in childLabels do
					lbl.TextColor3 = WHITE
				end
			end
			if childLines then
				for _, line in childLines do
					line.BackgroundColor3 = WHITE
				end
			end
		end))
		table.insert(connections, btn.Activated:Connect(function()
			if playDefaultClick ~= false then
				playOneShotSound(BUTTON_CLICK_SOUND_ID, UI_SOUND_VOLUME)
			end
			onClick()
		end))
	end
	local function openSubWindow(windowType: "Map" | "Settings" | "Credits")
		closeSubModal()
		local modal = Instance.new("Frame")
		modal.Name = "SubWindow_" .. windowType
		modal.AnchorPoint = Vector2.new(0.5, 0.5)
		modal.Position = UDim2.fromScale(0.5, 0.5)
		modal.Size = UDim2.fromScale(0.56, 0.62)
		modal.BackgroundColor3 = BLACK
		modal.BorderSizePixel = 0
		modal.ZIndex = 20
		modal.Parent = gui
		subModal = modal
		addSharpBorder(modal, WHITE)
		local header = Instance.new("TextLabel")
		header.Position = UDim2.fromScale(0.04, 0.03)
		header.Size = UDim2.fromScale(0.70, 0.12)
		header.BackgroundTransparency = 1
		header.Text = if windowType == "Map" then "SELECT OPERATION" elseif windowType == "Settings" then "SYSTEM SETTINGS" else "CREDITS"
		header.TextColor3 = WHITE
		header.Font = Enum.Font.RobotoMono
		header.TextXAlignment = Enum.TextXAlignment.Left
		header.ZIndex = 21
		applyTextConstraint(header, 18, 34)
		header.Parent = modal
		local closeBtn = Instance.new("TextButton")
		closeBtn.AnchorPoint = Vector2.new(1, 0)
		closeBtn.Position = UDim2.fromScale(0.96, 0.035)
		closeBtn.Size = UDim2.fromScale(0.20, 0.11)
		closeBtn.BackgroundColor3 = BLACK
		closeBtn.BorderSizePixel = 0
		closeBtn.Text = "[X] BACK"
		closeBtn.TextColor3 = WHITE
		closeBtn.Font = Enum.Font.RobotoMono
		closeBtn.AutoButtonColor = false
		closeBtn.ZIndex = 21
		applyTextConstraint(closeBtn, 14, 24)
		closeBtn.Parent = modal
		addSharpBorder(closeBtn, WHITE)
		bindSharpButton(closeBtn, closeSubModal)
		addDividerLine(modal, 0.175, WHITE)
		if windowType == "Map" then
			for i, mapInfo in MAPS do
				local yPos = 0.24 + (i - 1) * 0.28
				local mapBtn = Instance.new("TextButton")
				mapBtn.Position = UDim2.fromScale(0.04, yPos)
				mapBtn.Size = UDim2.fromScale(0.92, 0.23)
				mapBtn.BackgroundColor3 = BLACK
				mapBtn.BorderSizePixel = 0
				mapBtn.Text = ""
				mapBtn.AutoButtonColor = false
				mapBtn.ZIndex = 21
				mapBtn.Parent = modal
				addSharpBorder(mapBtn, WHITE)
				local mTitle = Instance.new("TextLabel")
				mTitle.Position = UDim2.fromScale(0.03, 0.06)
				mTitle.Size = UDim2.fromScale(0.94, 0.46)
				mTitle.BackgroundTransparency = 1
				mTitle.Text = mapInfo.title
				mTitle.TextColor3 = WHITE
				mTitle.Font = Enum.Font.RobotoMono
				mTitle.TextXAlignment = Enum.TextXAlignment.Left
				mTitle.ZIndex = 22
				applyTextConstraint(mTitle, 16, 28)
				mTitle.Parent = mapBtn
				local innerLine = addDividerLine(mapBtn, 0.55, WHITE)
				local mDesc = Instance.new("TextLabel")
				mDesc.Position = UDim2.fromScale(0.03, 0.60)
				mDesc.Size = UDim2.fromScale(0.94, 0.34)
				mDesc.BackgroundTransparency = 1
				mDesc.Text = mapInfo.desc
				mDesc.TextColor3 = WHITE
				mDesc.Font = Enum.Font.RobotoMono
				mDesc.TextXAlignment = Enum.TextXAlignment.Left
				mDesc.ZIndex = 22
				applyTextConstraint(mDesc, 12, 20)
				mDesc.Parent = mapBtn
				bindSharpButton(mapBtn, function()
					startMission(mapInfo)
				end, { mTitle, mDesc }, { innerLine }, false)
			end
		elseif windowType == "Settings" then
			Setup.BuildSettingsContent(player, modal, connections, false, nil, nil)
		elseif windowType == "Credits" then
			local creditsBox = Instance.new("Frame")
			creditsBox.Position = UDim2.fromScale(0.04, 0.24)
			creditsBox.Size = UDim2.fromScale(0.92, 0.68)
			creditsBox.BackgroundColor3 = BLACK
			creditsBox.BorderSizePixel = 0
			creditsBox.ZIndex = 21
			creditsBox.Parent = modal
			addSharpBorder(creditsBox, WHITE)
			local creditsText = Instance.new("TextLabel")
			creditsText.Position = UDim2.fromScale(0.04, 0.06)
			creditsText.Size = UDim2.fromScale(0.92, 0.88)
			creditsText.BackgroundTransparency = 1
			creditsText.Text = "CAMERA TEST PLACE\n\nCREATED BY: 2020mods\nINSPIRED BY: HELLMET / BODYCAM\n\nALL SYSTEMS & VISUALS IN DEVELOPMENT."
			creditsText.TextColor3 = WHITE
			creditsText.Font = Enum.Font.RobotoMono
			creditsText.TextXAlignment = Enum.TextXAlignment.Left
			creditsText.TextYAlignment = Enum.TextYAlignment.Top
			creditsText.ZIndex = 22
			applyTextConstraint(creditsText, 16, 26)
			creditsText.Parent = creditsBox
		end
	end
	local buttonConfigs: { { text: string, targetY: number, action: () -> () } } = {
		{ text = "CHOOSE MAP", targetY = 0.07, action = function() openSubWindow("Map") end },
		{ text = "SETTINGS", targetY = 0.27, action = function() openSubWindow("Settings") end },
		{ text = "SHOP", targetY = 0.47, action = function() openShopWithTransition() end },
		{ text = "CREDITS", targetY = 0.78, action = function() openSubWindow("Credits") end },
	}
	addDividerLine(menuPanel, 0.72, WHITE)
	local createdButtons: { { btn: TextButton, targetX: number, targetY: number, delayOffset: number, jitterNode: JitterNode } } = {}
	for idx, cfg in buttonConfigs do
		local targetPos = UDim2.fromScale(0.05, cfg.targetY)
		local btn = Instance.new("TextButton")
		btn.Name = cfg.text:gsub(" ", "") .. "Button"
		btn.Position = UDim2.fromScale(-1.05, cfg.targetY)
		btn.Size = UDim2.fromScale(0.90, 0.14)
		btn.BackgroundColor3 = BLACK
		btn.BorderSizePixel = 0
		btn.Text = " " .. cfg.text
		btn.TextColor3 = WHITE
		btn.Font = Enum.Font.RobotoMono
		btn.TextXAlignment = Enum.TextXAlignment.Left
		btn.TextYAlignment = Enum.TextYAlignment.Center
		btn.AutoButtonColor = false
		btn.ZIndex = 3
		applyTextConstraint(btn, 18, 36)
		btn.Parent = menuPanel
		addSharpBorder(btn, WHITE)
		bindSharpButton(btn, cfg.action)
		local jNode = registerJitter(btn, targetPos, false)
		table.insert(createdButtons, {
			btn = btn,
			targetX = 0.05,
			targetY = cfg.targetY,
			delayOffset = (idx - 1) * 0.12,
			jitterNode = jNode,
		})
	end
	-- ========================================================================
	-- 5. ЕДИНЫЙ ЦИКЛ ТАЙМЕРОВ (фон 2.0с, голова 2.5с, выезд 1.0с, дёргание 0.8с)
	-- ========================================================================
	local elapsed = 0
	local bgTimer = 0
	local bgIndex = 1
	local headTimer = 0
	local headIndex = 1
	local buttonsFinished = false
	table.insert(connections, RunService.RenderStepped:Connect(function(dt: number)
		elapsed += dt
		if #BACKGROUND_IMAGES > 1 then
			bgTimer += dt
			if bgTimer >= BG_SWITCH_INTERVAL then
				bgTimer -= BG_SWITCH_INTERVAL
				bgIndex = (bgIndex % #BACKGROUND_IMAGES) + 1
				bgImage.Image = BACKGROUND_IMAGES[bgIndex]
			end
		end
		if #HEAD_SPRITES > 1 then
			headTimer += dt
			if headTimer >= HEAD_SWITCH_INTERVAL then
				headTimer -= HEAD_SWITCH_INTERVAL
				headIndex = (headIndex % #HEAD_SPRITES) + 1
				headSprite.Image = HEAD_SPRITES[headIndex]
			end
		end
		if not buttonsFinished then
			local allDone = true
			for _, item in createdButtons do
				local effectiveDuration = math.max(0.2, BUTTON_SLIDE_DURATION - item.delayOffset)
				local localTime = math.clamp(elapsed - item.delayOffset, 0, effectiveDuration)
				local rawProgress = localTime / effectiveDuration
				local steppedProgress = math.floor(rawProgress * BUTTON_STEP_COUNT) / BUTTON_STEP_COUNT
				if rawProgress >= 1 then
					steppedProgress = 1
					item.jitterNode.active = true
				else
					allDone = false
				end
				if not item.jitterNode.active then
					local startX = -1.05
					local currentX = startX + (item.targetX - startX) * steppedProgress
					item.btn.Position = UDim2.fromScale(currentX, item.targetY)
				end
			end
			if allDone then
				buttonsFinished = true
			end
		end
		for _, node in jitterNodes do
			if not node.active or not node.element.Parent then
				continue
			end
			node.timer += dt
			if node.timer >= JITTER_INTERVAL then
				node.timer -= JITTER_INTERVAL
				local offsetX = rng:NextInteger(-JITTER_MAX_PIXELS, JITTER_MAX_PIXELS)
				local offsetY = rng:NextInteger(-JITTER_MAX_PIXELS, JITTER_MAX_PIXELS)
				node.element.Position = UDim2.new(
					node.basePos.X.Scale,
					node.basePos.X.Offset + offsetX,
					node.basePos.Y.Scale,
					node.basePos.Y.Offset + offsetY
				)
			end
		end
	end))
	missionStartedEvent.Event:Wait()
	missionStartedEvent:Destroy()
end
return MainMenu