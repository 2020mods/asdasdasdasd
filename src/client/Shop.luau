--!strict
-- Shop: полноэкранный тактический магазин для главного меню (персонаж за столом + режим осмотра товара + 4 вкладки).
-- Расположение: ReplicatedStorage > Modules > Client > Shop

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local StarterGui = game:GetService("StarterGui")

local Shop = {}

export type ShopCategory = "Guns" | "Items" | "Attachments" | "Cameras"

export type EquipSlot = "Primary" | "Secondary" | "Equipment" | "Attachment" | "Camera"

export type ShopItemConfig = {
	Id: string,
	Category: ShopCategory,
	Slot: EquipSlot,
	Title: string,
	Description: string,
	Price: number, -- 0 = доступно сразу
	IconSprite: string,
	CharacterLayerFrames: { string },
}

-- ============================================================================
-- НАСТРОЙКИ ЗВУКОВ, ФОНА И 3 КАРТИНОК ПЕРСОНАЖА
-- ============================================================================
local CLICK_SOUND_ID = "rbxassetid://14627629619"
local HOVER_SOUND_ID = "rbxassetid://121708871485675"
local SOUND_VOLUME = 0.6

local BACKGROUND_SPRITE = ""
local BACKGROUND_COLOR = Color3.fromRGB(16, 16, 18)
local TABLE_GRAY = Color3.fromRGB(62, 64, 68)
local LINE_DARK = Color3.fromRGB(16, 16, 18)

-- 1) Туловище (стоит на месте за столом)
local TORSO_SPRITE = "rbxassetid://101908035562034"

-- 2) Голова и руки как единая картинка (двигается вниз/вверх раз в 1.4 сек)
local HEAD_ARMS_SPRITE = "rbxassetid://130907468346554"
local BODY_BOB_INTERVAL = 1.4
local BODY_BOB_PIXELS = 4

-- 3) Лицо (500x500, меняющиеся картинки раз в 2.5 сек, двигается вместе с головой и руками)
local FACE_SPRITES: { string } = {
	"rbxassetid://133279865177674",
	"rbxassetid://98508084796128",
}
local FACE_SWITCH_INTERVAL = 2.5

local ITEMS_PER_PAGE = 3

-- ============================================================================
-- КАТАЛОГ ПРЕДМЕТОВ МАГАЗИНА (Порядок 2x2: guns / attachments | items / cameras)
-- ============================================================================
local CATEGORIES: { { Key: ShopCategory, Label: string, Icon: string } } = {
	{ Key = "Guns",        Label = "guns",        Icon = "rbxassetid://0" },
	{ Key = "Attachments", Label = "attachments", Icon = "rbxassetid://0" },
	{ Key = "Items",       Label = "items",       Icon = "rbxassetid://0" },
	{ Key = "Cameras",     Label = "cameras",     Icon = "rbxassetid://0" },
}

local SHOP_ITEMS: { ShopItemConfig } = {
	-- 1. GUNS
	{
		Id = "Pistol",
		Category = "Guns",
		Slot = "Primary",
		Title = "1",
		Description = "1",
		Price = 0,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "Rifle",
		Category = "Guns",
		Slot = "Primary",
		Title = "1",
		Description = "1",
		Price = 250,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "Shotgun",
		Category = "Guns",
		Slot = "Primary",
		Title = "1",
		Description = "1",
		Price = 400,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "Shotgun1",
		Category = "Guns",
		Slot = "Primary",
		Title = "1",
		Description = "1",
		Price = 550,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},

	-- 2. ATTACHMENTS
	{
		Id = "LaserRed",
		Category = "Attachments",
		Slot = "Attachment",
		Title = "1",
		Description = "1",
		Price = 120,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "Suppressor9mm",
		Category = "Attachments",
		Slot = "Attachment",
		Title = "1",
		Description = "1",
		Price = 200,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},

	-- 3. ITEMS
	{
		Id = "DoorWedge",
		Category = "Items",
		Slot = "Equipment",
		Title = "1",
		Description = "1",
		Price = 0,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "MedkitBasic",
		Category = "Items",
		Slot = "Equipment",
		Title = "1",
		Description = "1",
		Price = 150,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},

	-- 4. CAMERAS
	{
		Id = "Cam_Standard",
		Category = "Cameras",
		Slot = "Camera",
		Title = "1",
		Description = "1",
		Price = 0,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
	{
		Id = "Cam_NightMono",
		Category = "Cameras",
		Slot = "Camera",
		Title = "1",
		Description = "1",
		Price = 300,
		IconSprite = "rbxassetid://0",
		CharacterLayerFrames = {},
	},
}

local LAYER_Z_ORDER: { [EquipSlot]: number } = {
	Camera = 1,
	Equipment = 2,
	Secondary = 3,
	Primary = 4,
	Attachment = 5,
}

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

local activeOverlay: Frame? = nil
local connections: { RBXScriptConnection } = {}

local function hideSystemCoreGui()
	task.spawn(function()
		for _ = 1, 20 do
			local ok = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
			end)
			if ok then
				break
			end
			task.wait(0.1)
		end
	end)
end

local function playSound(soundId: string, vol: number)
	if soundId == "" or soundId == "rbxassetid://0" then
		return
	end
	local s = Instance.new("Sound")
	s.SoundId = soundId
	s.Volume = vol
	s.Parent = SoundService
	s:Play()
	s.Ended:Once(function()
		if s.Parent then
			s:Destroy()
		end
	end)
end

local function applyResponsiveText(label: TextLabel | TextButton, maxTextSize: number)
	label.TextScaled = true
	label.ClipsDescendants = true
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = 1
	c.MaxTextSize = maxTextSize
	c.Parent = label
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

local function ensurePlayerShopData(player: Player)
	if player:GetAttribute("ShopBalance") == nil then
		player:SetAttribute("ShopBalance", 500)
	end
	for _, item in SHOP_ITEMS do
		if item.Price == 0 then
			player:SetAttribute("Owned_" .. item.Id, true)
		end
	end
	if player:GetAttribute("Equipped_Primary") == nil then
		player:SetAttribute("Equipped_Primary", "Pistol")
	end
	if player:GetAttribute("Equipped_Equipment") == nil then
		player:SetAttribute("Equipped_Equipment", "DoorWedge")
	end
	if player:GetAttribute("Equipped_Camera") == nil then
		player:SetAttribute("Equipped_Camera", "Cam_Standard")
	end
end

local function isItemOwned(player: Player, item: ShopItemConfig): boolean
	return item.Price <= 0 or player:GetAttribute("Owned_" .. item.Id) == true
end

local function isItemEquipped(player: Player, item: ShopItemConfig): boolean
	return player:GetAttribute("Equipped_" .. item.Slot) == item.Id
end

local function findItemById(id: any): ShopItemConfig?
	if typeof(id) ~= "string" then
		return nil
	end
	for _, item in SHOP_ITEMS do
		if item.Id == id then
			return item
		end
	end
	return nil
end

function Shop.Close()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)

	if activeOverlay then
		activeOverlay:Destroy()
		activeOverlay = nil
	end
end

function Shop.IsOpen(): boolean
	return activeOverlay ~= nil and activeOverlay.Parent ~= nil
end

function Shop.Open(player: Player, parentGui: ScreenGui, onClosed: (() -> ())?)
	Shop.Close()
	hideSystemCoreGui()
	ensurePlayerShopData(player)

	local overlay = Instance.new("Frame")
	overlay.Name = "ShopFullScreenOverlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.Position = UDim2.fromScale(0, 0)
	overlay.BackgroundColor3 = BACKGROUND_COLOR
	overlay.BorderSizePixel = 0
	overlay.ClipsDescendants = true
	overlay.ZIndex = 30
	overlay.Parent = parentGui
	activeOverlay = overlay

	local bg = Instance.new("ImageLabel")
	bg.Name = "ShopRoomBackground"
	bg.Size = UDim2.fromScale(1, 1)
	bg.Position = UDim2.fromScale(0, 0)
	bg.BackgroundColor3 = BACKGROUND_COLOR
	bg.BorderSizePixel = 0
	bg.ScaleType = Enum.ScaleType.Crop
	bg.Image = BACKGROUND_SPRITE
	bg.ZIndex = 31
	bg.Parent = overlay

	local tableTopY = 0.81
	local inspectedItem: ShopItemConfig? = nil
	local animFrameCounter = 1

	-- ========================================================================
	-- 1. ПЕРСОНАЖ ЗА СТОЛОМ (Увеличенный масштаб, ZIndex ниже стола)
	-- ========================================================================
	local charStage = Instance.new("Frame")
	charStage.Name = "SpriteCharacterStage"
	charStage.AnchorPoint = Vector2.new(0.5, 1)
	charStage.Position = UDim2.fromScale(0.275, 1.02)
	charStage.Size = UDim2.fromScale(0.95, 0.94)
	charStage.BackgroundTransparency = 1
	charStage.BorderSizePixel = 0
	charStage.ZIndex = 33
	charStage.Parent = overlay

	local charAspect = Instance.new("UIAspectRatioConstraint")
	charAspect.AspectRatio = 1.45
	charAspect.Parent = charStage

	-- Элемент 1: Туловище (статичная картинка)
	local torsoSprite = Instance.new("ImageLabel")
	torsoSprite.Name = "TorsoSprite"
	torsoSprite.Size = UDim2.fromScale(1, 1)
		torsoSprite.Position = UDim2.fromScale(0, 0)
	torsoSprite.BackgroundTransparency = 1
	torsoSprite.ScaleType = Enum.ScaleType.Fit
	torsoSprite.ResampleMode = Enum.ResamplerMode.Pixelated
	torsoSprite.Image = TORSO_SPRITE
	torsoSprite.ZIndex = 34
	torsoSprite.Parent = charStage
	-- Элемент 2: Голова и руки (двигаются вниз/вверх раз в 1.4 сек)
	local headAndArmsSprite = Instance.new("ImageLabel")
	headAndArmsSprite.Name = "HeadAndArmsSprite"
	headAndArmsSprite.Size = UDim2.fromScale(1, 1)
	headAndArmsSprite.Position = UDim2.fromScale(0, 0)
	headAndArmsSprite.BackgroundTransparency = 1
	headAndArmsSprite.ScaleType = Enum.ScaleType.Fit
	headAndArmsSprite.ResampleMode = Enum.ResamplerMode.Pixelated
	headAndArmsSprite.Image = HEAD_ARMS_SPRITE
	headAndArmsSprite.ZIndex = 35
	headAndArmsSprite.Parent = charStage
	-- Элемент 3: Лицо (500x500 — уменьшено и отцентровано строго внутри контура головы)
	local faceBaseScaleY = 0.1
	local faceSprite = Instance.new("ImageLabel")
	faceSprite.Name = "FaceSprite"
	faceSprite.AnchorPoint = Vector2.new(0.5, 0)
	faceSprite.Size = UDim2.fromScale(0.18, 0.26)
	faceSprite.Position = UDim2.new(0.5, 0, faceBaseScaleY, 0)
	faceSprite.BackgroundTransparency = 1
	faceSprite.ScaleType = Enum.ScaleType.Fit
	faceSprite.ResampleMode = Enum.ResamplerMode.Pixelated
	faceSprite.Image = FACE_SPRITES[1] or ""
	faceSprite.ZIndex = 36
	faceSprite.Parent = charStage
	local faceAspect = Instance.new("UIAspectRatioConstraint")
	faceAspect.AspectRatio = 1.0
	faceAspect.Parent = faceSprite
	local layerImages: { [EquipSlot]: ImageLabel } = {}
	for slotName, zOffset in pairs(LAYER_Z_ORDER) do
		local img = Instance.new("ImageLabel")
		img.Name = "Layer_" .. slotName
		img.Size = UDim2.fromScale(1, 1)
		img.Position = UDim2.fromScale(0, 0)
		img.BackgroundTransparency = 1
		img.ScaleType = Enum.ScaleType.Fit
		img.ResampleMode = Enum.ResamplerMode.Pixelated
		img.Visible = false
		img.ZIndex = 36 + zOffset
		img.Parent = charStage
		layerImages[slotName] = img
	end
	local function syncCharacterLayers(frameIdx: number)
		for slotName, img in pairs(layerImages) do
			local equippedId = player:GetAttribute("Equipped_" .. slotName)
			local itemCfg = findItemById(equippedId)
			if itemCfg and #itemCfg.CharacterLayerFrames > 0 then
				local fCount = #itemCfg.CharacterLayerFrames
				img.Image = itemCfg.CharacterLayerFrames[((frameIdx - 1) % fCount) + 1]
				img.Visible = true
			else
				img.Visible = false
			end
		end
	end
	-- ========================================================================
	-- 2. ПАНЕЛЬ ОСМОТРА ТОВАРА СЛЕВА (Появляется вместо человечка при клике на предмет)
	-- ========================================================================
	local inspectStage = Instance.new("Frame")
	inspectStage.Name = "ItemInspectStage"
	inspectStage.Position = UDim2.fromScale(0.018, 0.06)
	inspectStage.Size = UDim2.fromScale(0.512, 0.72)
	inspectStage.BackgroundTransparency = 1
	inspectStage.BorderSizePixel = 0
	inspectStage.Visible = false
	inspectStage.ZIndex = 44
	inspectStage.Parent = overlay
	local inspectIconBox = Instance.new("Frame")
	inspectIconBox.Name = "InspectIconBox"
	inspectIconBox.Position = UDim2.fromScale(0, 0)
	inspectIconBox.Size = UDim2.fromScale(0.56, 0.78)
	inspectIconBox.BackgroundColor3 = BLACK
	inspectIconBox.BorderSizePixel = 0
	inspectIconBox.ZIndex = 45
	inspectIconBox.Parent = inspectStage
	addSharpBorder(inspectIconBox, WHITE)
	local inspectIconSprite = Instance.new("ImageLabel")
	inspectIconSprite.Name = "InspectIconSprite"
	inspectIconSprite.AnchorPoint = Vector2.new(0.5, 0.5)
	inspectIconSprite.Position = UDim2.fromScale(0.5, 0.5)
	inspectIconSprite.Size = UDim2.fromScale(0.80, 0.80)
	inspectIconSprite.BackgroundTransparency = 1
	inspectIconSprite.ScaleType = Enum.ScaleType.Fit
	inspectIconSprite.ResampleMode = Enum.ResamplerMode.Pixelated
	inspectIconSprite.ZIndex = 46
	inspectIconSprite.Parent = inspectIconBox
	local inspectActionBtn = Instance.new("TextButton")
	inspectActionBtn.Name = "InspectBuyButton"
	inspectActionBtn.Position = UDim2.fromScale(0, 0.82)
	inspectActionBtn.Size = UDim2.fromScale(0.265, 0.16)
	inspectActionBtn.BackgroundColor3 = BLACK
	inspectActionBtn.BorderSizePixel = 0
	inspectActionBtn.Text = "BUY"
	inspectActionBtn.TextColor3 = WHITE
	inspectActionBtn.Font = Enum.Font.RobotoMono
	inspectActionBtn.AutoButtonColor = false
	inspectActionBtn.ZIndex = 45
	applyResponsiveText(inspectActionBtn, 26)
	inspectActionBtn.Parent = inspectStage
	addSharpBorder(inspectActionBtn, WHITE)
	local inspectPriceBox = Instance.new("Frame")
	inspectPriceBox.Name = "InspectPriceBox"
	inspectPriceBox.Position = UDim2.fromScale(0.295, 0.82)
	inspectPriceBox.Size = UDim2.fromScale(0.265, 0.16)
	inspectPriceBox.BackgroundColor3 = BLACK
	inspectPriceBox.BorderSizePixel = 0
	inspectPriceBox.ZIndex = 45
	inspectPriceBox.Parent = inspectStage
	addSharpBorder(inspectPriceBox, WHITE)
	local inspectPriceLabel = Instance.new("TextLabel")
	inspectPriceLabel.Name = "InspectPriceLabel"
	inspectPriceLabel.Position = UDim2.fromScale(0.08, 0.10)
	inspectPriceLabel.Size = UDim2.fromScale(0.84, 0.80)
	inspectPriceLabel.BackgroundTransparency = 1
	inspectPriceLabel.Font = Enum.Font.RobotoMono
	inspectPriceLabel.Text = "$0"
	inspectPriceLabel.TextColor3 = WHITE
	inspectPriceLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyResponsiveText(inspectPriceLabel, 26)
	inspectPriceLabel.ZIndex = 46
	inspectPriceLabel.Parent = inspectPriceBox
	local inspectDescBox = Instance.new("Frame")
	inspectDescBox.Name = "InspectDescBox"
	inspectDescBox.Position = UDim2.fromScale(0.60, 0)
	inspectDescBox.Size = UDim2.fromScale(0.40, 0.98)
	inspectDescBox.BackgroundColor3 = BLACK
	inspectDescBox.BorderSizePixel = 0
	inspectDescBox.ZIndex = 45
	inspectDescBox.Parent = inspectStage
	addSharpBorder(inspectDescBox, WHITE)
	local inspectTitleLabel = Instance.new("TextLabel")
	inspectTitleLabel.Name = "InspectTitleLabel"
	inspectTitleLabel.Position = UDim2.fromScale(0.07, 0.04)
	inspectTitleLabel.Size = UDim2.fromScale(0.86, 0.11)
	inspectTitleLabel.BackgroundTransparency = 1
	inspectTitleLabel.Font = Enum.Font.RobotoMono
	inspectTitleLabel.Text = "ITEM"
	inspectTitleLabel.TextColor3 = WHITE
	inspectTitleLabel.TextXAlignment = Enum.TextXAlignment.Left
	applyResponsiveText(inspectTitleLabel, 24)
	inspectTitleLabel.ZIndex = 46
	inspectTitleLabel.Parent = inspectDescBox
	addDividerLine(inspectDescBox, 0.17, WHITE)
	local inspectDescLabel = Instance.new("TextLabel")
	inspectDescLabel.Name = "InspectDescLabel"
	inspectDescLabel.Position = UDim2.fromScale(0.07, 0.21)
	inspectDescLabel.Size = UDim2.fromScale(0.86, 0.74)
	inspectDescLabel.BackgroundTransparency = 1
	inspectDescLabel.Font = Enum.Font.RobotoMono
	inspectDescLabel.Text = ""
	inspectDescLabel.TextColor3 = Color3.fromRGB(225, 225, 225)
	inspectDescLabel.TextXAlignment = Enum.TextXAlignment.Left
	inspectDescLabel.TextYAlignment = Enum.TextYAlignment.Top
	inspectDescLabel.TextWrapped = true
	applyResponsiveText(inspectDescLabel, 20)
	inspectDescLabel.ZIndex = 46
	inspectDescLabel.Parent = inspectDescBox
	-- ========================================================================
	-- 3. СТОЛ НА ПЕРЕДНЕМ ПЛАНЕ (ZIndex = 42, слева BACK, справа кредиты)
	-- ========================================================================
	local tableSurface = Instance.new("Frame")
	tableSurface.Name = "TableSurface"
	tableSurface.Position = UDim2.fromScale(0, tableTopY)
	tableSurface.Size = UDim2.fromScale(1.0, 1 - tableTopY)
	tableSurface.BackgroundColor3 = TABLE_GRAY
	tableSurface.BorderSizePixel = 0
	tableSurface.ZIndex = 42
	tableSurface.Parent = overlay
	addDividerLine(tableSurface, 0, LINE_DARK)
	local backBtn = Instance.new("TextButton")
	backBtn.Name = "ShopBackButton"
	backBtn.Position = UDim2.fromScale(0.018, 0.24)
	backBtn.Size = UDim2.fromScale(0.175, 0.56)
	backBtn.BackgroundColor3 = BLACK
	backBtn.BorderSizePixel = 0
	backBtn.Text = "BACK"
	backBtn.TextColor3 = WHITE
	backBtn.Font = Enum.Font.RobotoMono
	backBtn.AutoButtonColor = false
	backBtn.ZIndex = 45
	applyResponsiveText(backBtn, 32)
	backBtn.Parent = tableSurface
	addSharpBorder(backBtn, WHITE)
	local balanceBox = Instance.new("Frame")
	balanceBox.Name = "BalanceBox"
	balanceBox.Position = UDim2.fromScale(0.35, 0.24)
	balanceBox.Size = UDim2.fromScale(0.18, 0.56)
	balanceBox.BackgroundColor3 = BLACK
	balanceBox.BorderSizePixel = 0
	balanceBox.ZIndex = 45
	balanceBox.Parent = tableSurface
	addSharpBorder(balanceBox, WHITE)
	local balanceLabel = Instance.new("TextLabel")
	balanceLabel.Name = "BalanceLabel"
	balanceLabel.Position = UDim2.fromScale(0.08, 0.10)
	balanceLabel.Size = UDim2.fromScale(0.84, 0.80)
	balanceLabel.BackgroundTransparency = 1
	balanceLabel.Font = Enum.Font.RobotoMono
	balanceLabel.TextColor3 = WHITE
	balanceLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyResponsiveText(balanceLabel, 28)
	balanceLabel.ZIndex = 46
	balanceLabel.Parent = balanceBox
	local function refreshBalanceLabel()
		local bal = (player:GetAttribute("ShopBalance") :: number?) or 0
		balanceLabel.Text = string.format("$%d", bal)
	end
	refreshBalanceLabel()
	local renderCatalogPage: () -> ()
	local function refreshInspectView()
		if not inspectedItem then
			inspectStage.Visible = false
			charStage.Visible = true
			return
		end
		charStage.Visible = false
		inspectStage.Visible = true
		inspectIconSprite.Image = inspectedItem.IconSprite
		inspectTitleLabel.Text = inspectedItem.Title
		inspectDescLabel.Text = inspectedItem.Description
		local owned = isItemOwned(player, inspectedItem)
		local equipped = isItemEquipped(player, inspectedItem)
		if equipped then
			inspectActionBtn.Text = "EQUIPPED"
			inspectPriceLabel.Text = "OWNED"
		elseif owned then
			inspectActionBtn.Text = "EQUIP"
			inspectPriceLabel.Text = "OWNED"
		else
			inspectActionBtn.Text = "BUY"
			inspectPriceLabel.Text = string.format("$%d", inspectedItem.Price)
		end
	end
	table.insert(connections, inspectActionBtn.MouseEnter:Connect(function()
		playSound(HOVER_SOUND_ID, SOUND_VOLUME * 0.6)
		inspectActionBtn.BackgroundColor3 = WHITE
		inspectActionBtn.TextColor3 = BLACK
	end))
	table.insert(connections, inspectActionBtn.MouseLeave:Connect(function()
		inspectActionBtn.BackgroundColor3 = BLACK
		inspectActionBtn.TextColor3 = WHITE
	end))
	table.insert(connections, inspectActionBtn.Activated:Connect(function()
		if not inspectedItem then
			return
		end
		playSound(CLICK_SOUND_ID, SOUND_VOLUME)
		if isItemOwned(player, inspectedItem) then
			if isItemEquipped(player, inspectedItem) then
				if inspectedItem.Slot ~= "Primary" and inspectedItem.Slot ~= "Camera" then
					player:SetAttribute("Equipped_" .. inspectedItem.Slot, nil)
				end
			else
				player:SetAttribute("Equipped_" .. inspectedItem.Slot, inspectedItem.Id)
			end
		else
			local balance = (player:GetAttribute("ShopBalance") :: number?) or 0
			if balance >= inspectedItem.Price then
				player:SetAttribute("ShopBalance", balance - inspectedItem.Price)
				player:SetAttribute("Owned_" .. inspectedItem.Id, true)
				player:SetAttribute("Equipped_" .. inspectedItem.Slot, inspectedItem.Id)
				refreshBalanceLabel()
			end
		end
		syncCharacterLayers(animFrameCounter)
		refreshInspectView()
		renderCatalogPage()
	end))
	table.insert(connections, backBtn.MouseEnter:Connect(function()
		playSound(HOVER_SOUND_ID, SOUND_VOLUME * 0.6)
		backBtn.BackgroundColor3 = WHITE
		backBtn.TextColor3 = BLACK
	end))
	table.insert(connections, backBtn.MouseLeave:Connect(function()
		backBtn.BackgroundColor3 = BLACK
		backBtn.TextColor3 = WHITE
	end))
	table.insert(connections, backBtn.Activated:Connect(function()
		playSound(CLICK_SOUND_ID, SOUND_VOLUME)
		if inspectedItem then
			inspectedItem = nil
			refreshInspectView()
			renderCatalogPage()
			return
		end
		Shop.Close()
		if onClosed then
			onClosed()
		end
	end))
	-- ========================================================================
	-- 4. ПРАВАЯ ВЕРТИКАЛЬНАЯ ПАНЕЛЬ МАГАЗИНА (С отступом от правого края, без дёргания)
	-- ========================================================================
	local rightColumn = Instance.new("Frame")
	rightColumn.Name = "ShopRightColumn"
	rightColumn.AnchorPoint = Vector2.new(1, 0)
	rightColumn.Position = UDim2.fromScale(0.955, 0.0)
	rightColumn.Size = UDim2.fromScale(0.41, 1.0)
	rightColumn.BackgroundColor3 = BLACK
	rightColumn.BorderSizePixel = 0
	rightColumn.ZIndex = 50
	rightColumn.Parent = overlay
	addSharpBorder(rightColumn, WHITE)
	local selectedCategory: ShopCategory? = nil
	local currentPage = 1
	local tabButtons: {
		[ShopCategory]: {
			btn: TextButton,
			box: Frame,
			icon: ImageLabel,
			lbl: TextLabel,
		}
	} = {}
	local tabPositions: { UDim2 } = {
		UDim2.fromScale(0.05, 0.025), -- guns
		UDim2.fromScale(0.52, 0.025), -- attachments
		UDim2.fromScale(0.05, 0.185), -- items
		UDim2.fromScale(0.52, 0.185), -- cameras
	}
	local function updateTabVisuals()
		for catKey, visual in pairs(tabButtons) do
			local isSelected = (selectedCategory == catKey)
			visual.box.BackgroundColor3 = if isSelected then WHITE else BLACK
			visual.icon.ImageColor3 = if isSelected then BLACK else WHITE
			visual.lbl.TextColor3 = if isSelected then WHITE else Color3.fromRGB(210, 210, 210)
		end
	end
	for idx, catCfg in ipairs(CATEGORIES) do
		local cell = Instance.new("TextButton")
		cell.Name = "CategoryTab_" .. catCfg.Key
		cell.Position = tabPositions[idx]
		cell.Size = UDim2.fromScale(0.43, 0.145)
		cell.BackgroundTransparency = 1
		cell.BorderSizePixel = 0
		cell.Text = ""
		cell.AutoButtonColor = false
		cell.ZIndex = 51
		cell.Parent = rightColumn
		local iconBox = Instance.new("Frame")
		iconBox.Name = "IconFrame"
		iconBox.Position = UDim2.fromScale(0, 0)
		iconBox.Size = UDim2.fromScale(1, 0.72)
		iconBox.BackgroundColor3 = BLACK
		iconBox.BorderSizePixel = 0
		iconBox.ZIndex = 52
		iconBox.Parent = cell
		addSharpBorder(iconBox, WHITE)
		local iconImg = Instance.new("ImageLabel")
		iconImg.Name = "CategorySprite"
		iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
		iconImg.Position = UDim2.fromScale(0.5, 0.5)
		iconImg.Size = UDim2.fromScale(0.76, 0.76)
		iconImg.BackgroundTransparency = 1
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ResampleMode = Enum.ResamplerMode.Pixelated
		iconImg.Image = catCfg.Icon
		iconImg.ZIndex = 53
		iconImg.Parent = iconBox
		local subLabel = Instance.new("TextLabel")
		subLabel.Name = "CategoryTitle"
		subLabel.Position = UDim2.fromScale(0, 0.76)
		subLabel.Size = UDim2.fromScale(1, 0.24)
		subLabel.BackgroundTransparency = 1
		subLabel.Font = Enum.Font.RobotoMono
		subLabel.Text = catCfg.Label
		subLabel.TextColor3 = WHITE
		subLabel.TextXAlignment = Enum.TextXAlignment.Left
		subLabel.TextYAlignment = Enum.TextYAlignment.Center
		subLabel.ZIndex = 52
		applyResponsiveText(subLabel, 20)
		subLabel.Parent = cell
		tabButtons[catCfg.Key] = {
			btn = cell,
			box = iconBox,
			icon = iconImg,
			lbl = subLabel,
		}
		table.insert(connections, cell.MouseEnter:Connect(function()
			playSound(HOVER_SOUND_ID, SOUND_VOLUME * 0.5)
			iconBox.BackgroundColor3 = WHITE
			iconImg.ImageColor3 = BLACK
		end))
		table.insert(connections, cell.MouseLeave:Connect(function()
			updateTabVisuals()
		end))
		table.insert(connections, cell.Activated:Connect(function()
			playSound(CLICK_SOUND_ID, SOUND_VOLUME)
			selectedCategory = catCfg.Key
			currentPage = 1
			updateTabVisuals()
			renderCatalogPage()
		end))
	end
	addDividerLine(rightColumn, 0.345, WHITE)
	-- ========================================================================
	-- 5. НИЖНИЙ БЛОК КАТАЛОГА (Появляется только после выбора категории)
	-- ========================================================================
	local catalogSection = Instance.new("Frame")
	catalogSection.Name = "CatalogSection"
	catalogSection.Position = UDim2.fromScale(0, 0.355)
	catalogSection.Size = UDim2.fromScale(1, 0.645)
	catalogSection.BackgroundTransparency = 1
	catalogSection.BorderSizePixel = 0
	catalogSection.Visible = false
	catalogSection.ZIndex = 51
	catalogSection.Parent = rightColumn
	local navBar = Instance.new("Frame")
	navBar.Name = "PaginationBar"
	navBar.Position = UDim2.fromScale(0.05, 0.01)
	navBar.Size = UDim2.fromScale(0.90, 0.065)
	navBar.BackgroundTransparency = 1
	navBar.ZIndex = 52
	navBar.Parent = catalogSection
	local prevPageBtn = Instance.new("TextButton")
	prevPageBtn.Name = "PrevPageButton"
	prevPageBtn.Position = UDim2.fromScale(0, 0)
	prevPageBtn.Size = UDim2.fromScale(0.24, 1)
	prevPageBtn.BackgroundColor3 = BLACK
	prevPageBtn.BorderSizePixel = 0
	prevPageBtn.Text = "<--"
	prevPageBtn.TextColor3 = WHITE
	prevPageBtn.Font = Enum.Font.RobotoMono
	prevPageBtn.AutoButtonColor = false
	prevPageBtn.ZIndex = 53
	applyResponsiveText(prevPageBtn, 22)
	prevPageBtn.Parent = navBar
	addSharpBorder(prevPageBtn, WHITE)
	local pageLabel = Instance.new("TextLabel")
	pageLabel.Name = "PageNumberLabel"
	pageLabel.AnchorPoint = Vector2.new(0.5, 0)
	pageLabel.Position = UDim2.fromScale(0.5, 0.08)
	pageLabel.Size = UDim2.fromScale(0.46, 0.84)
	pageLabel.BackgroundTransparency = 1
	pageLabel.Font = Enum.Font.RobotoMono
	pageLabel.Text = "PAGE 1"
	pageLabel.TextColor3 = WHITE
	pageLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyResponsiveText(pageLabel, 22)
	pageLabel.ZIndex = 53
	pageLabel.Parent = navBar
	local nextPageBtn = Instance.new("TextButton")
	nextPageBtn.Name = "NextPageButton"
	nextPageBtn.AnchorPoint = Vector2.new(1, 0)
	nextPageBtn.Position = UDim2.fromScale(1, 0)
	nextPageBtn.Size = UDim2.fromScale(0.24, 1)
	nextPageBtn.BackgroundColor3 = BLACK
	nextPageBtn.BorderSizePixel = 0
	nextPageBtn.Text = "-->"
	nextPageBtn.TextColor3 = WHITE
	nextPageBtn.Font = Enum.Font.RobotoMono
	nextPageBtn.AutoButtonColor = false
	nextPageBtn.ZIndex = 53
	applyResponsiveText(nextPageBtn, 22)
	nextPageBtn.Parent = navBar
	addSharpBorder(nextPageBtn, WHITE)
	local function bindNavArrow(btn: TextButton, delta: number)
		table.insert(connections, btn.MouseEnter:Connect(function()
			playSound(HOVER_SOUND_ID, SOUND_VOLUME * 0.5)
			btn.BackgroundColor3 = WHITE
			btn.TextColor3 = BLACK
		end))
		table.insert(connections, btn.MouseLeave:Connect(function()
			btn.BackgroundColor3 = BLACK
			btn.TextColor3 = WHITE
		end))
		table.insert(connections, btn.Activated:Connect(function()
			if not selectedCategory then
				return
			end
			playSound(CLICK_SOUND_ID, SOUND_VOLUME)
			currentPage += delta
			renderCatalogPage()
		end))
	end
	bindNavArrow(prevPageBtn, -1)
	bindNavArrow(nextPageBtn, 1)
	local itemsPageContainer = Instance.new("Frame")
	itemsPageContainer.Name = "ItemsPageContainer"
	itemsPageContainer.Position = UDim2.fromScale(0.05, 0.095)
	itemsPageContainer.Size = UDim2.fromScale(0.90, 0.875)
	itemsPageContainer.BackgroundTransparency = 1
	itemsPageContainer.ZIndex = 52
	itemsPageContainer.Parent = catalogSection
	local function getFilteredItems(cat: ShopCategory): { ShopItemConfig }
		local list: { ShopItemConfig } = {}
		for _, item in ipairs(SHOP_ITEMS) do
			if item.Category == cat then
				table.insert(list, item)
			end
		end
		return list
	end
	renderCatalogPage = function()
		for _, child in ipairs(itemsPageContainer:GetChildren()) do
			child:Destroy()
		end
		if not selectedCategory then
			catalogSection.Visible = false
			return
		end
		catalogSection.Visible = true
		local categoryItems = getFilteredItems(selectedCategory)
		local totalPages = math.max(1, math.ceil(#categoryItems / ITEMS_PER_PAGE))
		currentPage = math.clamp(currentPage, 1, totalPages)
		pageLabel.Text = string.format("PAGE %d", currentPage)
		prevPageBtn.Visible = (currentPage > 1)
		nextPageBtn.Visible = (currentPage < totalPages)
		local startIndex = (currentPage - 1) * ITEMS_PER_PAGE + 1
		local endIndex = math.min(startIndex + ITEMS_PER_PAGE - 1, #categoryItems)
		local slotHeightScale = 0.305
		local slotGapScale = 0.032
		for idx = startIndex, endIndex do
			local item = categoryItems[idx]
			local rowZeroIdx = idx - startIndex
			local rowY = rowZeroIdx * (slotHeightScale + slotGapScale)
			local owned = isItemOwned(player, item)
			local equipped = isItemEquipped(player, item)
			local isInspectingThis = (inspectedItem ~= nil and inspectedItem.Id == item.Id)
			local rowButton = Instance.new("TextButton")
			rowButton.Name = "ItemEntry_" .. item.Id
			rowButton.Position = UDim2.fromScale(0, rowY)
			rowButton.Size = UDim2.fromScale(1, slotHeightScale)
			rowButton.BackgroundTransparency = 1
			rowButton.BorderSizePixel = 0
			rowButton.Text = ""
			rowButton.AutoButtonColor = false
			rowButton.ZIndex = 53
			rowButton.Parent = itemsPageContainer
			local iconBox = Instance.new("Frame")
			iconBox.Name = "IconBox"
			iconBox.Position = UDim2.fromScale(0, 0)
			iconBox.Size = UDim2.fromScale(0.32, 1)
			iconBox.BackgroundColor3 = if isInspectingThis then WHITE else BLACK
			iconBox.BorderSizePixel = 0
			iconBox.ZIndex = 54
			iconBox.Parent = rowButton
			addSharpBorder(iconBox, WHITE)
			local iconSprite = Instance.new("ImageLabel")
			iconSprite.Name = "IconSprite"
			iconSprite.AnchorPoint = Vector2.new(0.5, 0.5)
			iconSprite.Position = UDim2.fromScale(0.5, 0.5)
			iconSprite.Size = UDim2.fromScale(0.76, 0.76)
			iconSprite.BackgroundTransparency = 1
			iconSprite.ScaleType = Enum.ScaleType.Fit
			iconSprite.ResampleMode = Enum.ResamplerMode.Pixelated
			iconSprite.Image = item.IconSprite
			iconSprite.ImageColor3 = if isInspectingThis then BLACK else WHITE
			iconSprite.ZIndex = 55
			iconSprite.Parent = iconBox
			local headerBox = Instance.new("Frame")
			headerBox.Name = "HeaderBox"
			headerBox.Position = UDim2.fromScale(0.35, 0)
			headerBox.Size = UDim2.fromScale(0.65, 0.28)
			headerBox.BackgroundColor3 = if isInspectingThis then WHITE else BLACK
			headerBox.BorderSizePixel = 0
			headerBox.ZIndex = 54
			headerBox.Parent = rowButton
			addSharpBorder(headerBox, WHITE)
			local titleLbl = Instance.new("TextLabel")
			titleLbl.Name = "TitleLabel"
			titleLbl.Position = UDim2.fromScale(0.03, 0.12)
			titleLbl.Size = UDim2.fromScale(0.58, 0.76)
			titleLbl.BackgroundTransparency = 1
			titleLbl.Font = Enum.Font.RobotoMono
			titleLbl.Text = item.Title
			titleLbl.TextColor3 = if isInspectingThis then BLACK else WHITE
			titleLbl.TextXAlignment = Enum.TextXAlignment.Left
			applyResponsiveText(titleLbl, 16)
			titleLbl.ZIndex = 55
			titleLbl.Parent = headerBox
			local priceText = if equipped
				then "[EQUIPPED]"
				elseif owned then "[OWNED]"
				else string.format("$%d", item.Price)
			local priceLbl = Instance.new("TextLabel")
			priceLbl.Name = "PriceLabel"
			priceLbl.AnchorPoint = Vector2.new(1, 0)
			priceLbl.Position = UDim2.fromScale(0.97, 0.12)
			priceLbl.Size = UDim2.fromScale(0.36, 0.76)
			priceLbl.BackgroundTransparency = 1
			priceLbl.Font = Enum.Font.RobotoMono
			priceLbl.Text = priceText
			priceLbl.TextColor3 = if isInspectingThis then BLACK else WHITE
			priceLbl.TextXAlignment = Enum.TextXAlignment.Right
			applyResponsiveText(priceLbl, 16)
			priceLbl.ZIndex = 55
			priceLbl.Parent = headerBox
			local descBox = Instance.new("Frame")
			descBox.Name = "DescriptionBox"
			descBox.Position = UDim2.fromScale(0.35, 0.34)
			descBox.Size = UDim2.fromScale(0.65, 0.66)
			descBox.BackgroundColor3 = if isInspectingThis then WHITE else BLACK
			descBox.BorderSizePixel = 0
			descBox.ZIndex = 54
			descBox.Parent = rowButton
			addSharpBorder(descBox, WHITE)
			local descLbl = Instance.new("TextLabel")
			descLbl.Name = "DescriptionLabel"
			descLbl.Position = UDim2.fromScale(0.03, 0.10)
			descLbl.Size = UDim2.fromScale(0.94, 0.80)
			descLbl.BackgroundTransparency = 1
			descLbl.Font = Enum.Font.RobotoMono
			descLbl.Text = item.Description
			descLbl.TextColor3 = if isInspectingThis then BLACK else Color3.fromRGB(225, 225, 225)
			descLbl.TextXAlignment = Enum.TextXAlignment.Left
			descLbl.TextYAlignment = Enum.TextYAlignment.Top
			descLbl.TextWrapped = true
			applyResponsiveText(descLbl, 14)
			descLbl.ZIndex = 55
			descLbl.Parent = descBox
			local function applyRowColors(invert: boolean)
				local bgCol = if invert then WHITE else BLACK
				local fgCol = if invert then BLACK else WHITE
				iconBox.BackgroundColor3 = bgCol
				iconSprite.ImageColor3 = fgCol
				headerBox.BackgroundColor3 = bgCol
				titleLbl.TextColor3 = fgCol
				priceLbl.TextColor3 = fgCol
				descBox.BackgroundColor3 = bgCol
				descLbl.TextColor3 = if invert then BLACK else Color3.fromRGB(225, 225, 225)
			end
			table.insert(connections, rowButton.MouseEnter:Connect(function()
				playSound(HOVER_SOUND_ID, SOUND_VOLUME * 0.5)
				applyRowColors(true)
			end))
			table.insert(connections, rowButton.MouseLeave:Connect(function()
				local selectedNow = (inspectedItem ~= nil and inspectedItem.Id == item.Id)
				applyRowColors(selectedNow)
			end))
			table.insert(connections, rowButton.Activated:Connect(function()
				playSound(CLICK_SOUND_ID, SOUND_VOLUME)
				if inspectedItem and inspectedItem.Id == item.Id then
					inspectedItem = nil
				else
					inspectedItem = item
				end
				refreshInspectView()
				renderCatalogPage()
			end))
		end
	end
	updateTabVisuals()
	syncCharacterLayers(animFrameCounter)
	refreshInspectView()
	-- ========================================================================
	-- 6. АНИМАЦИЯ КАРТИНОК ПЕРСОНАЖА
	-- ========================================================================
	local bobTimer = 0
	local isBobDown = false
	local faceTimer = 0
	local faceIndex = 1
	table.insert(connections, RunService.RenderStepped:Connect(function(dt: number)
		if not overlay.Parent then
			return
		end
		bobTimer += dt
		if bobTimer >= BODY_BOB_INTERVAL then
			bobTimer -= BODY_BOB_INTERVAL
			isBobDown = not isBobDown
			local yPx = if isBobDown then BODY_BOB_PIXELS else 0
			headAndArmsSprite.Position = UDim2.fromOffset(0, yPx)
			faceSprite.Position = UDim2.new(0.5, 0, faceBaseScaleY, yPx)
			animFrameCounter += 1
			syncCharacterLayers(animFrameCounter)
		end
		if #FACE_SPRITES > 1 then
			faceTimer += dt
			if faceTimer >= FACE_SWITCH_INTERVAL then
				faceTimer -= FACE_SWITCH_INTERVAL
				faceIndex = (faceIndex % #FACE_SPRITES) + 1
				faceSprite.Image = FACE_SPRITES[faceIndex]
			end
		end
	end))
end
return Shop