--!strict
-- Custom split inventory (HELLMET-style layout):
-- 1, 2, 3 = Primary / Secondary / Melee weapons (no UI)
-- Hold TAB = Radial-like item menu with smooth circle, diamond cursor, full-width title bar, and count inside bottom-left square.

local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local InventoryManager = {}

-- ============================================================================
-- CONFIGURATION (Вставь свои rbxassetid://... для каждого направления взгляда)
-- ============================================================================
local HEAD_LOOK_SPRITES: { [string]: string } = {
	CENTER  = "rbxassetid://88710939062257", -- Курсор в центре
	Gadget1 = "rbxassetid://99691178252839", -- Курсор на GADGET I (сверху-слева)
	Gadget2 = "rbxassetid://99691178252839", -- Курсор на GADGET II (сверху-справа)
	Wedge   = "rbxassetid://99691178252839", -- Курсор на WEDGE (справа)
	Med1    = "rbxassetid://99691178252839", -- Курсор на MED I (снизу-слева)
	Med2    = "rbxassetid://99691178252839", -- Курсор на MED II (снизу-справа)
}

local DEFAULT_ITEM_ICON = "rbxassetid://127948746407649"

local SLOT_WIDTH = 116
local SLOT_HEIGHT = 116

local MAX_CURSOR_RADIUS = 275
local SNAP_IN_DISTANCE = 58
local SNAP_OUT_DISTANCE = 76

type ItemSlotConfig = {
	Key: string,
	Label: string,
	Category: string,
	Offset: Vector2,
}

local ITEM_SLOTS: { ItemSlotConfig } = {
	{ Key = "Gadget1", Label = "GADGET I",  Category = "Gadget",  Offset = Vector2.new(-SLOT_WIDTH * 0.5, -138) },
	{ Key = "Gadget2", Label = "GADGET II", Category = "Gadget",  Offset = Vector2.new(SLOT_WIDTH * 0.5, -138) },
	{ Key = "Wedge",   Label = "WEDGE",     Category = "Wedge",   Offset = Vector2.new(176, 0) },
	{ Key = "Med1",    Label = "MED I",     Category = "Medical", Offset = Vector2.new(-SLOT_WIDTH * 0.5, 138) },
	{ Key = "Med2",    Label = "MED II",    Category = "Medical", Offset = Vector2.new(SLOT_WIDTH * 0.5, 138) },
}

local WEAPON_KEYS: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
}

type SlotVisual = {
	Config: ItemSlotConfig,
	Frame: Frame,
	Icon: ImageLabel,
	TopTagBox: Frame,
	TopTagStroke: UIStroke,
	TopTagLabel: TextLabel,
	CountSquareBox: Frame,
	CountSquareStroke: UIStroke,
	CountTextLabel: TextLabel,
	AssignedTool: Tool?,
	ItemCount: number,
}

local gui: ScreenGui? = nil
local backdrop: Frame? = nil
local centerHub: Frame? = nil
local headImage: ImageLabel? = nil
local cursorDiamond: Frame? = nil
local cursorDiamondStroke: UIStroke? = nil

local slotVisuals: { SlotVisual } = {}
local weaponSlots: { [number]: Tool? } = {}

local isTabOpen = false
local virtualCursorOffset = Vector2.zero
local hoveredSlotIndex: number? = nil
local lastHeadDirection = "CENTER"
local connections: { RBXScriptConnection } = {}

local function disableDefaultBackpack()
	task.spawn(function()
		for _ = 1, 40 do
			local ok = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
			end)
			if ok then
				return
			end
			task.wait(0.1)
		end
	end)
end

local function applyTextConstraint(label: TextLabel, minSize: number, maxSize: number)
	label.TextScaled = true
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize
	c.MaxTextSize = maxSize
	c.Parent = label
end

local function isWeaponTool(tool: Tool): boolean
	local cat = tool:GetAttribute("ItemCategory")
	if cat == "Weapon" then
		return true
	end
	if cat == "Gadget" or cat == "Wedge" or cat == "Medical" then
		return false
	end
	return tool:GetAttribute("WeaponId") ~= nil or tool:GetAttribute("WeaponSlot") ~= nil
end

local function getPreferredWeaponSlot(tool: Tool): number?
	local slotAttr = tool:GetAttribute("WeaponSlot")
	if slotAttr == 1 or slotAttr == "Primary" then
		return 1
	elseif slotAttr == 2 or slotAttr == "Secondary" then
		return 2
	elseif slotAttr == 3 or slotAttr == "Melee" then
		return 3
	end
	return nil
end

local function getItemCategory(tool: Tool): string
	local cat = tool:GetAttribute("ItemCategory")
	if typeof(cat) == "string" then
		return cat
	end
	local lowerName = string.lower(tool.Name)
	if string.find(lowerName, "wedge") or string.find(lowerName, "клин") then
		return "Wedge"
	elseif string.find(lowerName, "med") or string.find(lowerName, "heal") or string.find(lowerName, "stim") or string.find(lowerName, "аптеч") then
		return "Medical"
	end
	return "Gadget"
end

local function getToolQuantity(tool: Tool): number
	local countAttr = tool:GetAttribute("Count") or tool:GetAttribute("Amount") or tool:GetAttribute("Quantity")
	if typeof(countAttr) == "number" then
		return math.max(0, math.floor(countAttr))
	end
	return 1
end

local function rebuildInventories(player: Player)
	table.clear(weaponSlots)
	for _, visual in slotVisuals do
		visual.AssignedTool = nil
		visual.ItemCount = 0
	end

	local allTools: { Tool } = {}
	local character = player.Character
	local equipped = if character then character:FindFirstChildOfClass("Tool") else nil
	if equipped then
		table.insert(allTools, equipped)
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, item in backpack:GetChildren() do
			if item:IsA("Tool") then
				table.insert(allTools, item)
			end
		end
	end

	local unassignedWeapons: { Tool } = {}

	for _, tool in allTools do
		if isWeaponTool(tool) then
			local pref = getPreferredWeaponSlot(tool)
			if pref and not weaponSlots[pref] then
				weaponSlots[pref] = tool
			else
				table.insert(unassignedWeapons, tool)
			end
		else
			local category = getItemCategory(tool)
			local displayName = tostring(tool:GetAttribute("DisplayName") or tool.Name)
			local qty = getToolQuantity(tool)

			local stacked = false
			for _, visual in slotVisuals do
				if visual.AssignedTool and tostring(visual.AssignedTool:GetAttribute("DisplayName") or visual.AssignedTool.Name) == displayName then
					visual.ItemCount += qty
					stacked = true
					break
				end
			end

			if not stacked then
				for _, visual in slotVisuals do
					if visual.Config.Category == category and not visual.AssignedTool then
						visual.AssignedTool = tool
						visual.ItemCount = qty
						break
					end
				end
			end
		end
	end

	for _, wTool in unassignedWeapons do
		for slotIdx = 1, 3 do
			if not weaponSlots[slotIdx] then
				weaponSlots[slotIdx] = wTool
				break
			end
		end
	end

	for i, visual in slotVisuals do
		local tool = visual.AssignedTool
		local isHovered = (hoveredSlotIndex == i)

		visual.Frame.ZIndex = if isHovered then 6 else 2

		if tool then
			local displayTitle = string.upper(tostring(tool:GetAttribute("DisplayName") or tool.Name))
			visual.TopTagLabel.Text = displayTitle
			visual.Icon.Image = if tool.TextureId ~= "" then tool.TextureId else DEFAULT_ITEM_ICON
			visual.Icon.Visible = true
			visual.CountTextLabel.Text = tostring(visual.ItemCount)
		else
			visual.TopTagLabel.Text = visual.Config.Label
			visual.Icon.Visible = false
			visual.CountTextLabel.Text = "0"
		end

		if isHovered then
			visual.Frame.BackgroundColor3 = Color3.new(1, 1, 1)
			visual.Icon.ImageColor3 = Color3.new(0, 0, 0)

			visual.TopTagBox.BackgroundColor3 = Color3.new(1, 1, 1)
			visual.TopTagStroke.Color = Color3.new(0, 0, 0)
			visual.TopTagLabel.TextColor3 = Color3.new(0, 0, 0)

			visual.CountSquareBox.BackgroundColor3 = Color3.new(1, 1, 1)
			visual.CountSquareStroke.Color = Color3.new(0, 0, 0)
			visual.CountTextLabel.TextColor3 = Color3.new(0, 0, 0)
		else
			visual.Frame.BackgroundColor3 = Color3.new(0, 0, 0)
			visual.Icon.ImageColor3 = Color3.new(1, 1, 1)

			visual.TopTagBox.BackgroundColor3 = Color3.new(0, 0, 0)
			visual.TopTagStroke.Color = Color3.new(1, 1, 1)
			visual.TopTagLabel.TextColor3 = if tool then Color3.new(1, 1, 1) else Color3.fromRGB(210, 210, 210)

			visual.CountSquareBox.BackgroundColor3 = Color3.new(0, 0, 0)
			visual.CountSquareStroke.Color = Color3.new(1, 1, 1)
			visual.CountTextLabel.TextColor3 = if tool then Color3.new(1, 1, 1) else Color3.fromRGB(165, 165, 165)
		end
	end

	-- Чистый ромб без текстовой плашки: инвертируется при захвате слота
	if cursorDiamond and cursorDiamondStroke then
		if hoveredSlotIndex then
			cursorDiamond.BackgroundColor3 = Color3.new(0, 0, 0)
			cursorDiamondStroke.Color = Color3.new(1, 1, 1)
		else
			cursorDiamond.BackgroundColor3 = Color3.new(1, 1, 1)
			cursorDiamondStroke.Color = Color3.new(0, 0, 0)
		end
	end
end

local function toggleEquipTool(player: Player, targetTool: Tool?)
	if not targetTool then
		return
	end
	if player:GetAttribute("GestureMenuOpen") or player:GetAttribute("UIOverlayOpen") then
		return
	end
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	local current = character:FindFirstChildOfClass("Tool")
	if current == targetTool then
		humanoid:UnequipTools()
	else
		humanoid:EquipTool(targetTool)
	end
end

local function setTabMenuOpen(player: Player, open: boolean)
	if isTabOpen == open then
		return
	end
	if open and (player:GetAttribute("UIOverlayOpen") or player:GetAttribute("GestureMenuOpen")) then
		return
	end

	isTabOpen = open

	if backdrop then
		backdrop.Visible = open
	end

	if open then
		virtualCursorOffset = Vector2.zero
		hoveredSlotIndex = nil
		lastHeadDirection = "CENTER"
		if headImage then
			headImage.Image = HEAD_LOOK_SPRITES.CENTER
		end
		if cursorDiamond then
			cursorDiamond.Position = UDim2.fromOffset(0, 0)
		end
		rebuildInventories(player)
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
		UserInputService.MouseIconEnabled = false
	else
		if hoveredSlotIndex and not player:GetAttribute("GestureMenuOpen") then
			local chosenVisual = slotVisuals[hoveredSlotIndex]
			if chosenVisual and chosenVisual.AssignedTool then
					toggleEquipTool(player, chosenVisual.AssignedTool)
			end
		end
		hoveredSlotIndex = nil
		if not player:GetAttribute("UIOverlayOpen") then
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
			UserInputService.MouseIconEnabled = false
		end
	end
end
local function getHeadDirectionKey(cursorPos: Vector2, activeSlotIdx: number?): string
	if activeSlotIdx and slotVisuals[activeSlotIdx] then
		return slotVisuals[activeSlotIdx].Config.Key
	end
	if cursorPos.Magnitude < 32 then
		return "CENTER"
	end
	local bestKey = "CENTER"
	local bestDot = 0.45
	local dir = cursorPos.Unit
	for _, visual in slotVisuals do
		local slotDir = visual.Config.Offset.Unit
		local dot = dir:Dot(slotDir)
		if dot > bestDot then
			bestDot = dot
			bestKey = visual.Config.Key
		end
	end
	return bestKey
end
function InventoryManager.Init(player: Player)
	InventoryManager.Destroy()
	disableDefaultBackpack()
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "CustomSplitInventoryGui"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 60
	screenGui.Parent = playerGui
	gui = screenGui
	local bg = Instance.new("Frame")
	bg.Name = "DarkBackdrop"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.new(0, 0, 0)
	bg.BackgroundTransparency = 0.45
	bg.BorderSizePixel = 0
	bg.Visible = false
	bg.Parent = screenGui
	backdrop = bg
	local hub = Instance.new("Frame")
	hub.Name = "CenterHub"
	hub.AnchorPoint = Vector2.new(0.5, 0.5)
	hub.Position = UDim2.fromScale(0.5, 0.5)
	hub.Size = UDim2.fromOffset(0, 0)
	hub.BackgroundTransparency = 1
	hub.Parent = bg
	centerHub = hub
	-- Центральный круг с ровным чётким контуром
	local headCircle = Instance.new("Frame")
	headCircle.Name = "HeadCircle"
	headCircle.AnchorPoint = Vector2.new(0.5, 0.5)
	headCircle.Position = UDim2.fromOffset(0, 0)
	headCircle.Size = UDim2.fromOffset(118, 118)
	headCircle.BackgroundColor3 = Color3.new(0, 0, 0)
	headCircle.BorderSizePixel = 0
	headCircle.ClipsDescendants = true
	headCircle.ZIndex = 4
	headCircle.Parent = hub
	local circleCorner = Instance.new("UICorner")
	circleCorner.CornerRadius = UDim.new(1, 0)
	circleCorner.Parent = headCircle
	local circleStroke = Instance.new("UIStroke")
	circleStroke.Color = Color3.new(1, 1, 1)
	circleStroke.Thickness = 2
	circleStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	circleStroke.Parent = headCircle
	local headImg = Instance.new("ImageLabel")
	headImg.Name = "StaticDirectionHead"
	headImg.AnchorPoint = Vector2.new(0.5, 0.5)
	headImg.Position = UDim2.fromScale(0.5, 0.5)
	headImg.Size = UDim2.fromOffset(94, 94)
	headImg.BackgroundTransparency = 1
	headImg.ScaleType = Enum.ScaleType.Fit
	headImg.ResampleMode = Enum.ResamplerMode.Pixelated
	headImg.Image = HEAD_LOOK_SPRITES.CENTER
	headImg.ZIndex = 5
	headImg.Parent = headCircle
	headImage = headImg
	-- 5 ячеек строго по схеме: сверху пара вплотную, справа одиночная, снизу пара вплотную
	for i, cfg in ITEM_SLOTS do
		local box = Instance.new("Frame")
		box.Name = cfg.Key .. "_Box"
		box.AnchorPoint = Vector2.new(0.5, 0.5)
		box.Position = UDim2.fromOffset(cfg.Offset.X, cfg.Offset.Y)
		box.Size = UDim2.fromOffset(SLOT_WIDTH, SLOT_HEIGHT)
		box.BackgroundColor3 = Color3.new(0, 0, 0)
		box.BackgroundTransparency = 0
		box.BorderSizePixel = 0
		box.ZIndex = 2
		box.Parent = hub
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.new(1, 1, 1)
		stroke.Thickness = 2
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.LineJoinMode = Enum.LineJoinMode.Miter
		stroke.Parent = box
		-- Верхний прямоугольник (название предмета растянуто по всему прямоугольнику)
		local topTagBox = Instance.new("Frame")
		topTagBox.Name = "TopTagBox"
		topTagBox.Position = UDim2.fromOffset(4, 4)
		topTagBox.Size = UDim2.new(1, -8, 0, 26)
		topTagBox.BackgroundColor3 = Color3.new(0, 0, 0)
		topTagBox.BorderSizePixel = 0
		topTagBox.ZIndex = 3
		topTagBox.Parent = box
		local topTagStroke = Instance.new("UIStroke")
		topTagStroke.Color = Color3.new(1, 1, 1)
		topTagStroke.Thickness = 1
		topTagStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		topTagStroke.LineJoinMode = Enum.LineJoinMode.Miter
		topTagStroke.Parent = topTagBox
		local topTagLbl = Instance.new("TextLabel")
		topTagLbl.Name = "TopTagLabel"
		topTagLbl.Position = UDim2.fromOffset(4, 0)
		topTagLbl.Size = UDim2.new(1, -8, 1, 0)
		topTagLbl.BackgroundTransparency = 1
		topTagLbl.Font = Enum.Font.RobotoMono
		topTagLbl.Text = cfg.Label
		topTagLbl.TextColor3 = Color3.new(1, 1, 1)
		topTagLbl.TextXAlignment = Enum.TextXAlignment.Center
		applyTextConstraint(topTagLbl, 11, 18)
		topTagLbl.ZIndex = 4
		topTagLbl.Parent = topTagBox
		-- Иконка предмета по центру
		local icon = Instance.new("ImageLabel")
		icon.Name = "ItemIcon"
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.new(0.5, 0, 0.5, 4)
		icon.Size = UDim2.fromOffset(46, 46)
		icon.BackgroundTransparency = 1
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ResampleMode = Enum.ResamplerMode.Pixelated
		icon.Visible = false
		icon.ZIndex = 2
		icon.Parent = box
		-- Маленький квадрат в левом нижнем углу с количеством ВНУТРИ него
		local countSquareBox = Instance.new("Frame")
		countSquareBox.Name = "CountSquareBox"
		countSquareBox.AnchorPoint = Vector2.new(0, 1)
		countSquareBox.Position = UDim2.new(0, 6, 1, -6)
		countSquareBox.Size = UDim2.fromOffset(22, 22)
		countSquareBox.BackgroundColor3 = Color3.new(0, 0, 0)
		countSquareBox.BorderSizePixel = 0
		countSquareBox.ZIndex = 3
		countSquareBox.Parent = box
		local countSquareStroke = Instance.new("UIStroke")
		countSquareStroke.Color = Color3.new(1, 1, 1)
		countSquareStroke.Thickness = 1
		countSquareStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		countSquareStroke.LineJoinMode = Enum.LineJoinMode.Miter
		countSquareStroke.Parent = countSquareBox
		local countTextLbl = Instance.new("TextLabel")
		countTextLbl.Name = "CountTextLabel"
		countTextLbl.Size = UDim2.fromScale(1, 1)
		countTextLbl.BackgroundTransparency = 1
		countTextLbl.Font = Enum.Font.RobotoMono
		countTextLbl.Text = "0"
		countTextLbl.TextColor3 = Color3.fromRGB(165, 165, 165)
		countTextLbl.TextXAlignment = Enum.TextXAlignment.Center
		applyTextConstraint(countTextLbl, 10, 15)
		countTextLbl.ZIndex = 4
		countTextLbl.Parent = countSquareBox
		slotVisuals[i] = {
			Config = cfg,
			Frame = box,
			Icon = icon,
			TopTagBox = topTagBox,
			TopTagStroke = topTagStroke,
			TopTagLabel = topTagLbl,
			CountSquareBox = countSquareBox,
			CountSquareStroke = countSquareStroke,
			CountTextLabel = countTextLbl,
			AssignedTool = nil,
			ItemCount = 0,
		}
	end
	-- Чистый кастомный курсор-ромб ◇
	local diamond = Instance.new("Frame")
	diamond.Name = "DiamondPointer"
	diamond.AnchorPoint = Vector2.new(0.5, 0.5)
	diamond.Position = UDim2.fromOffset(0, 0)
	diamond.Size = UDim2.fromOffset(12, 12)
	diamond.Rotation = 45
	diamond.BackgroundColor3 = Color3.new(1, 1, 1)
	diamond.BorderSizePixel = 0
	diamond.ZIndex = 14
	diamond.Parent = hub
	cursorDiamond = diamond
	local diamondStroke = Instance.new("UIStroke")
	diamondStroke.Color = Color3.new(0, 0, 0)
	diamondStroke.Thickness = 2
	diamondStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	diamondStroke.LineJoinMode = Enum.LineJoinMode.Miter
	diamondStroke.Parent = diamond
	cursorDiamondStroke = diamondStroke
	local function bindContainer(target: Instance?)
		if not target then
			return
		end
		table.insert(connections, target.ChildAdded:Connect(function(child)
			if child:IsA("Tool") then
				rebuildInventories(player)
			end
		end))
		table.insert(connections, target.ChildRemoved:Connect(function(child)
			if child:IsA("Tool") then
				rebuildInventories(player)
			end
		end))
	end
	bindContainer(player:WaitForChild("Backpack"))
	if player.Character then
		bindContainer(player.Character)
	end
	table.insert(connections, player.CharacterAdded:Connect(function(newChar)
		bindContainer(newChar)
		bindContainer(player:WaitForChild("Backpack"))
		task.defer(rebuildInventories, player)
	end))
	table.insert(connections, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if player:GetAttribute("UIOverlayOpen") or player:GetAttribute("GestureMenuOpen") then
			return
		end
		if input.KeyCode == Enum.KeyCode.Tab then
			setTabMenuOpen(player, true)
			return
		end
		if gameProcessed or isTabOpen then
			return
		end
		local weaponIdx = WEAPON_KEYS[input.KeyCode]
		if weaponIdx then
			rebuildInventories(player)
			toggleEquipTool(player, weaponSlots[weaponIdx])
		end
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Tab then
			setTabMenuOpen(player, false)
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input: InputObject)
		if not isTabOpen then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			local nextPos = virtualCursorOffset + Vector2.new(input.Delta.X, input.Delta.Y)
			if nextPos.Magnitude > MAX_CURSOR_RADIUS then
				nextPos = nextPos.Unit * MAX_CURSOR_RADIUS
			end
			virtualCursorOffset = nextPos
		end
	end))
	table.insert(connections, RunService.RenderStepped:Connect(function(_dt: number)
		if not isTabOpen then
			return
		end
		if player:GetAttribute("UIOverlayOpen") or player:GetAttribute("GestureMenuOpen") then
			hoveredSlotIndex = nil
			setTabMenuOpen(player, false)
			return
		end
		local nextHovered: number? = nil
		if hoveredSlotIndex then
			local currentDist = (virtualCursorOffset - slotVisuals[hoveredSlotIndex].Config.Offset).Magnitude
			if currentDist <= SNAP_OUT_DISTANCE then
				nextHovered = hoveredSlotIndex
			end
		end
		if not nextHovered then
			local bestDist = SNAP_IN_DISTANCE
			for i, visual in slotVisuals do
				local dist = (virtualCursorOffset - visual.Config.Offset).Magnitude
				if dist < bestDist then
					bestDist = dist
					nextHovered = i
				end
			end
		end
		if nextHovered ~= hoveredSlotIndex then
			hoveredSlotIndex = nextHovered
			if hoveredSlotIndex then
				virtualCursorOffset = slotVisuals[hoveredSlotIndex].Config.Offset
			end
			rebuildInventories(player)
		end
		local displayCursorPos = if hoveredSlotIndex
			then slotVisuals[hoveredSlotIndex].Config.Offset
			else virtualCursorOffset
		if cursorDiamond then
			cursorDiamond.Position = UDim2.fromOffset(displayCursorPos.X, displayCursorPos.Y)
		end
		local dirKey = getHeadDirectionKey(displayCursorPos, hoveredSlotIndex)
		if dirKey ~= lastHeadDirection then
			lastHeadDirection = dirKey
			if headImage then
				headImage.Image = HEAD_LOOK_SPRITES[dirKey] or HEAD_LOOK_SPRITES.CENTER
			end
		end
	end))
	rebuildInventories(player)
end
function InventoryManager.Destroy()
	isTabOpen = false
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	table.clear(slotVisuals)
	table.clear(weaponSlots)
	if gui then
		gui:Destroy()
		gui = nil
	end
	backdrop, centerHub, headImage = nil, nil, nil
	cursorDiamond, cursorDiamondStroke = nil, nil
end
return InventoryManager