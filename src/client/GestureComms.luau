--!strict
-- GestureComms (HELLMET-style 2-column QPC tactical hand-signal terminal + dynamic tactical reticle).
-- Расположение: ReplicatedStorage > Modules > Client > GestureComms

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("Config"))

local GestureComms = {}

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local MUTED_WHITE = Color3.fromRGB(185, 185, 185)

local COL_WIDTH = 192
local COL_HEIGHT = 196
local COL_GAP = 10
local ROW_HEIGHT = 38
local MAX_ROWS_PER_COL = 4
local MODAL_ACTION_NAME = "QPCGestureCommsSink"

local NUMBER_KEYS: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
}

local CATEGORY_RETICLE_ANGLES: { [number]: number } = {
	[1] = -45, -- 1. Question -> поворот на бок влево
	[2] = 45,  -- 2. Point    -> поворот на бок вправо
	[3] = 135, -- 3. Command  -> поворот на бок вниз-вправо
}

local SUBOPTION_RETICLE_OFFSETS: { [number]: number } = {
	[1] = -22.5,
	[2] = 22.5,
	[3] = -67.5,
	[4] = 67.5,
}

local gui: ScreenGui? = nil
local menuContainer: Frame? = nil
local col1Frame: Frame? = nil
local col2Frame: Frame? = nil
local targetBadge: TextLabel? = nil
local feedContainer: Frame? = nil

local reticleRoot: Frame? = nil
local reticleRingStroke: UIStroke? = nil
local reticleTickFrames: { Frame } = {}
local reticleTween: Tween? = nil

local col1Rows: { TextButton } = {}
local col2Rows: { TextButton } = {}

local isMenuOpen = false
local selectedCatIdx: number? = nil
local connections: { RBXScriptConnection } = {}
local renderConn: RBXScriptConnection? = nil
local gestureCommEvent: RemoteEvent? = nil
local lastLocalSendTime = 0
local lastHoveredTargetUnit: Model? = nil

local function resolveCallsign(targetPlayer: Player?, fallback: string?): string
	if targetPlayer then
		local attr = targetPlayer:GetAttribute("SelectedCallsign")
		if typeof(attr) == "string" and attr ~= "" then
			return string.upper(attr)
		end
	end
	if typeof(fallback) == "string" and fallback ~= "" then
		return string.upper(fallback)
	end
	return "EGO"
end

local function applyTextConstraint(label: GuiObject, minSize: number, maxSize: number)
	if label:IsA("TextLabel") or label:IsA("TextButton") then
		label.TextScaled = true
		local c = Instance.new("UITextSizeConstraint")
		c.MinTextSize = minSize
		c.MaxTextSize = maxSize
		c.Parent = label
	end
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

local function createTacticalReticle(parent: Instance): Frame
	table.clear(reticleTickFrames)

	local root = Instance.new("Frame")
	root.Name = "QPCTacticalReticle"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(44, 44)
	root.BackgroundTransparency = 1
	root.Rotation = 0
	root.Visible = false
	root.ZIndex = 10
	root.Parent = parent

	local outerRing = Instance.new("Frame")
	outerRing.Name = "OuterRing"
	outerRing.AnchorPoint = Vector2.new(0.5, 0.5)
	outerRing.Position = UDim2.fromScale(0.5, 0.5)
	outerRing.Size = UDim2.fromOffset(28, 28)
	outerRing.BackgroundTransparency = 1
	outerRing.Parent = root

	local outerCorner = Instance.new("UICorner")
	outerCorner.CornerRadius = UDim.new(1, 0)
	outerCorner.Parent = outerRing

	local ringStroke = Instance.new("UIStroke")
	ringStroke.Color = WHITE
	ringStroke.Thickness = 3
	ringStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ringStroke.Parent = outerRing
	reticleRingStroke = ringStroke

	local tickConfigs = {
		{ name = "TopTick", pos = UDim2.new(0.5, 0, 0.5, -14), size = UDim2.fromOffset(4, 11) },
		{ name = "BottomTick", pos = UDim2.new(0.5, 0, 0.5, 14), size = UDim2.fromOffset(4, 11) },
		{ name = "LeftTick", pos = UDim2.new(0.5, -14, 0.5, 0), size = UDim2.fromOffset(11, 4) },
		{ name = "RightTick", pos = UDim2.new(0.5, 14, 0.5, 0), size = UDim2.fromOffset(11, 4) },
	}

	for _, cfg in ipairs(tickConfigs) do
		local tick = Instance.new("Frame")
		tick.Name = cfg.name
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Position = cfg.pos
		tick.Size = cfg.size
		tick.BackgroundColor3 = WHITE
		tick.BorderSizePixel = 0
		tick.ZIndex = 12
		tick.Parent = root

		local tickCorner = Instance.new("UICorner")
		tickCorner.CornerRadius = UDim.new(1, 0)
		tickCorner.Parent = tick

		local tickOutline = Instance.new("UIStroke")
		tickOutline.Color = BLACK
		tickOutline.Thickness = 1.5
		tickOutline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		tickOutline.Parent = tick

		table.insert(reticleTickFrames, tick)
	end

	return root
end

local function setReticleAngle(targetAngle: number, instant: boolean?)
	if not reticleRoot then return end

	if reticleTween then
		reticleTween:Cancel()
		reticleTween = nil
	end

	if instant then
		reticleRoot.Rotation = targetAngle
	else
		local tween = TweenService:Create(
			reticleRoot,
			TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Rotation = targetAngle }
		)
		reticleTween = tween
		tween:Play()
	end
end

local function setReticleTargetLockVisual(hasTarget: boolean)
	if reticleRingStroke then
		reticleRingStroke.Thickness = if hasTarget then 4 else 3
	end
	if reticleRoot then
		reticleRoot.Size = if hasTarget then UDim2.fromOffset(50, 50) else UDim2.fromOffset(44, 44)
	end
end

local function createColumnPanel(parent: Instance, name: string, offsetX: number): (Frame, { TextButton })
	local panel = Instance.new("Frame")
	panel.Name = name
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.new(1, offsetX, 1, -24)
	panel.Size = UDim2.fromOffset(COL_WIDTH, COL_HEIGHT)
	panel.BackgroundColor3 = BLACK
	panel.BackgroundTransparency = 0
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = parent
	addSharpBorder(panel, WHITE)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = panel

	local rows: { TextButton } = table.create(MAX_ROWS_PER_COL)
	for i = 1, MAX_ROWS_PER_COL do
		local row = Instance.new("TextButton")
		row.Name = "Row_" .. i
		row.Size = UDim2.new(1, 0, 0, ROW_HEIGHT)
		row.BackgroundColor3 = BLACK
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Font = Enum.Font.RobotoMono
		row.Text = ""
		row.TextColor3 = WHITE
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.TextYAlignment = Enum.TextYAlignment.Center
		row.LayoutOrder = i
		row.Visible = false
		applyTextConstraint(row, 11, 16)
		row.Parent = panel
		rows[i] = row
	end

	return panel, rows
end

local function setRowVisual(row: TextButton, text: string, isHighlighted: boolean)
	row.Text = " " .. text
	row.BackgroundColor3 = if isHighlighted then WHITE else BLACK
	row.BackgroundTransparency = if isHighlighted then 0 else 1
	row.TextColor3 = if isHighlighted then BLACK else WHITE
	row.Visible = true
end

function GestureComms.ShowTranslationLine(speakerCallsign: string, phrase: string)
	if not feedContainer then return end

	local existingRows: { Frame } = {}
	for _, child in ipairs(feedContainer:GetChildren()) do
		if child:IsA("Frame") then
			table.insert(existingRows, child)
		end
	end

	while #existingRows >= 3 do
		table.sort(existingRows, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
		local oldest = table.remove(existingRows, 1)
		if oldest then
			oldest:Destroy()
		end
	end

	local rowBox = Instance.new("Frame")
	rowBox.Name = "TranslationLine"
	rowBox.Size = UDim2.new(1, 0, 0, 24)
	rowBox.BackgroundColor3 = BLACK
	rowBox.BackgroundTransparency = 0
	rowBox.BorderSizePixel = 0
	rowBox.LayoutOrder = math.floor(os.clock() * 1000)
	rowBox.Parent = feedContainer
	addSharpBorder(rowBox, WHITE)

	local lbl = Instance.new("TextLabel")
	lbl.Position = UDim2.fromOffset(8, 0)
	lbl.Size = UDim2.new(1, -16, 1, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.RobotoMono
	lbl.Text = string.format("%s: %s", string.upper(speakerCallsign), phrase)
	lbl.TextColor3 = WHITE
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(lbl, 10, 13)
	lbl.Parent = rowBox

	task.delay(4.8, function()
		if rowBox.Parent then
			rowBox:Destroy()
		end
	end)
end

local function getAimContext(): (Vector3?, Model?)
	local cam = Workspace.CurrentCamera
	if not cam then return nil, nil end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local localChar = Players.LocalPlayer and Players.LocalPlayer.Character
	if localChar then
		params.FilterDescendantsInstances = { localChar }
	end

	local rayDist = Config.QPC.TargetRayDistance
	local res = Workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * rayDist, params)
	if res then
		local hitInst = res.Instance
		local hitModel = hitInst:FindFirstAncestorOfClass("Model")
		local targetUnit: Model? = nil

		if hitModel and hitModel:FindFirstChildOfClass("Humanoid") then
				local isAllyPlayer = Players:GetPlayerFromCharacter(hitModel) ~= nil
			local isAllyNpc = hitModel:GetAttribute("IsAlly") == true or string.find(hitModel.Name, "SquadMate", 1, true) ~= nil
			if isAllyPlayer or isAllyNpc then
				targetUnit = hitModel
			end
		end
		return res.Position, targetUnit
	end
	return cam.CFrame.Position + cam.CFrame.LookVector * 30, nil
end
local function resolveTargetDisplayName(targetUnit: Model?): string?
	if not targetUnit then return nil end
	local targetPlayer = Players:GetPlayerFromCharacter(targetUnit)
	if targetPlayer then
		return resolveCallsign(targetPlayer, targetUnit.Name)
	end
	local npcCallsign = targetUnit:GetAttribute("Callsign")
	if typeof(npcCallsign) == "string" and npcCallsign ~= "" then
		return string.upper(npcCallsign)
	end
	return string.upper(targetUnit.Name)
end
local function updateLiveTargetState()
	if not isMenuOpen then
		lastHoveredTargetUnit = nil
		if targetBadge then
			targetBadge.Visible = false
		end
		setReticleTargetLockVisual(false)
		return
	end
	local _, targetUnit = getAimContext()
	if targetUnit ~= lastHoveredTargetUnit then
		lastHoveredTargetUnit = targetUnit
		local unitName = resolveTargetDisplayName(targetUnit)
		if targetBadge then
			if unitName then
				targetBadge.Text = " DIRECT TO: " .. unitName
				targetBadge.Visible = true
			else
				targetBadge.Visible = false
			end
		end
		setReticleTargetLockVisual(unitName ~= nil)
	end
end
local function refreshMenuColumns()
	if not (col1Frame and col2Frame) then return end
	local tree = Config.QPC.Tree
	col1Frame.Visible = true
	updateLiveTargetState()
	for i = 1, MAX_ROWS_PER_COL do
		local row = col1Rows[i]
		local cat = tree[i]
		if cat then
			setRowVisual(row, cat.Label, selectedCatIdx == i)
		elseif i == 4 then
			setRowVisual(row, "C. COPY / CANCEL", false)
			row.TextColor3 = MUTED_WHITE
		else
			row.Visible = false
		end
	end
	if selectedCatIdx and tree[selectedCatIdx] then
		local cat = tree[selectedCatIdx]
		col2Frame.Visible = true
		for i = 1, MAX_ROWS_PER_COL do
			local row = col2Rows[i]
			local opt = cat.Options[i]
			if opt then
				setRowVisual(row, opt.Label, false)
			else
				row.Visible = false
			end
		end
	else
		col2Frame.Visible = false
		for i = 1, MAX_ROWS_PER_COL do
			col2Rows[i].Visible = false
		end
	end
end
local setMenuOpen: (player: Player, open: boolean, sendCopyOnClose: boolean?) -> ()
local function setHandPrepState(player: Player, prepState: string?)
	local character = player.Character
	if not character then return end
	if prepState then
		character:SetAttribute("QPCPrepRoot", prepState)
		character:SetAttribute("QPCPrepStamp", os.clock())
	else
		character:SetAttribute("QPCPrepRoot", nil)
	end
end
local function sendQPCGesture(player: Player, gestureId: string)
	local now = os.clock()
	if now - lastLocalSendTime < Config.QPC.Cooldown then
		setMenuOpen(player, false, false)
		return
	end
	local gestureData = Config.GetQPCGesture(gestureId)
	if not gestureData then
		setMenuOpen(player, false, false)
		return
	end
	lastLocalSendTime = now
	local targetPos, targetUnit = getAimContext()
	local effectiveTargetUnit = if gestureData.CanTargetUnit then targetUnit else nil
	local character = player.Character
	if character then
		character:SetAttribute("QPCPrepRoot", nil)
		character:SetAttribute("QPCGestureId", gestureData.Id)
		character:SetAttribute("QPCRootType", gestureData.RootType)
		character:SetAttribute("QPCMotion", gestureData.Motion)
		if targetPos then
			character:SetAttribute("GestureTargetPos", targetPos)
		end
		character:SetAttribute("GestureStamp", now)
	end
	setMenuOpen(player, false, false)
	if gestureCommEvent then
		gestureCommEvent:FireServer(gestureData.Id, targetPos, effectiveTargetUnit)
	else
		local targetLabel = resolveTargetDisplayName(effectiveTargetUnit)
		local prefix = if targetLabel then ("[" .. targetLabel .. "] ") else ""
		GestureComms.ShowTranslationLine(resolveCallsign(player, nil), prefix .. gestureData.Phrase)
	end
end
local function selectFirstColumnCategory(player: Player, catIdx: number)
	local tree = Config.QPC.Tree
	local cat = tree[catIdx]
	if not cat then return end
	selectedCatIdx = catIdx
	setHandPrepState(player, cat.RootType)
	local targetAngle = CATEGORY_RETICLE_ANGLES[catIdx] or 45
	setReticleAngle(targetAngle, false)
	refreshMenuColumns()
end
local function handleNumberChoice(player: Player, num: number)
	if not isMenuOpen then return end
	local tree = Config.QPC.Tree
	if not selectedCatIdx then
		selectFirstColumnCategory(player, num)
		return
	end
	local cat = tree[selectedCatIdx]
	if not cat then return end
	local opt = cat.Options[num]
	if opt then
		local baseAngle = CATEGORY_RETICLE_ANGLES[selectedCatIdx] or 45
		local subOffset = SUBOPTION_RETICLE_OFFSETS[num] or 0
		setReticleAngle(baseAngle + subOffset, true)
		sendQPCGesture(player, opt.Id)
	end
end
local function unbindModalSink()
	pcall(function()
		ContextActionService:UnbindAction(MODAL_ACTION_NAME)
	end)
end
local function bindModalSink(player: Player)
	unbindModalSink()
	ContextActionService:BindActionAtPriority(
		MODAL_ACTION_NAME,
		function(_actionName: string, inputState: Enum.UserInputState, inputObject: InputObject)
			if not isMenuOpen then
				return Enum.ContextActionResult.Pass
			end
			if inputState == Enum.UserInputState.Begin then
				local key = inputObject.KeyCode
				if key == Enum.KeyCode.C then
					setMenuOpen(player, false, true)
				elseif key == Enum.KeyCode.Backspace or key == Enum.KeyCode.Escape then
					if selectedCatIdx then
						selectedCatIdx = nil
						setHandPrepState(player, "OPEN")
						setReticleAngle(0, false)
						refreshMenuColumns()
					else
						setMenuOpen(player, false, true)
					end
				else
					local num = NUMBER_KEYS[key]
					if num then
						handleNumberChoice(player, num)
					end
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		3500,
		Enum.KeyCode.C,
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Four,
		Enum.KeyCode.Five,
		Enum.KeyCode.Tab,
		Enum.KeyCode.Backspace,
		Enum.KeyCode.Escape
	)
end
local function stopLiveTargetLoop()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
end
local function startLiveTargetLoop()
	stopLiveTargetLoop()
	renderConn = RunService.RenderStepped:Connect(function()
		updateLiveTargetState()
	end)
end
setMenuOpen = function(player: Player, open: boolean, sendCopyOnClose: boolean?)
	if isMenuOpen == open then return end
	if open and player:GetAttribute("UIOverlayOpen") then return end
	isMenuOpen = open
	selectedCatIdx = nil
	lastHoveredTargetUnit = nil
	player:SetAttribute("GestureMenuOpen", if open then true else nil)
	if menuContainer then
		menuContainer.Visible = open
	end
	if reticleRoot then
		reticleRoot.Visible = open
	end
	if open then
		setHandPrepState(player, "OPEN")
		setReticleAngle(0, true)
		setReticleTargetLockVisual(false)
		bindModalSink(player)
		refreshMenuColumns()
		startLiveTargetLoop()
	else
		stopLiveTargetLoop()
		if targetBadge then
			targetBadge.Visible = false
		end
		unbindModalSink()
		if sendCopyOnClose then
			sendQPCGesture(player, Config.QPC.QuickCopyId)
		else
			setHandPrepState(player, nil)
		end
	end
end
function GestureComms.IsOpen(): boolean
	return isMenuOpen
end
function GestureComms.Init(player: Player)
	GestureComms.Destroy()
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local eventsFolder = ReplicatedStorage:FindFirstChild("Events")
	gestureCommEvent = eventsFolder and (eventsFolder:FindFirstChild("GestureComm") :: RemoteEvent?)
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "GestureCommsGui"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 45
	screenGui.Parent = playerGui
	gui = screenGui
	reticleRoot = createTacticalReticle(screenGui)
	local mContainer = Instance.new("Frame")
	mContainer.Name = "ColumnsContainer"
	mContainer.Size = UDim2.fromScale(1, 1)
	mContainer.BackgroundTransparency = 1
	mContainer.Visible = false
	mContainer.Parent = screenGui
	menuContainer = mContainer
	col1Frame, col1Rows = createColumnPanel(mContainer, "FirstColumn", -24)
	col2Frame, col2Rows = createColumnPanel(mContainer, "SecondColumn", -24 - (COL_WIDTH + COL_GAP))
	for i = 1, MAX_ROWS_PER_COL do
		local row = col1Rows[i]
		table.insert(connections, row.MouseEnter:Connect(function()
			if not isMenuOpen then return end
			if not selectedCatIdx then
				if i <= #Config.QPC.Tree then
					setReticleAngle(CATEGORY_RETICLE_ANGLES[i] or 45, false)
				elseif i == 4 then
					setReticleAngle(0, false)
				end
			end
		end))
		table.insert(connections, row.Activated:Connect(function()
			if not isMenuOpen then return end
			if i <= #Config.QPC.Tree then
				selectFirstColumnCategory(player, i)
			elseif i == 4 then
				setMenuOpen(player, false, true)
			end
		end))
	end
	for i = 1, MAX_ROWS_PER_COL do
		local row = col2Rows[i]
		table.insert(connections, row.MouseEnter:Connect(function()
			if not isMenuOpen or not selectedCatIdx then return end
			local cat = Config.QPC.Tree[selectedCatIdx]
			if cat and cat.Options[i] then
				local baseAngle = CATEGORY_RETICLE_ANGLES[selectedCatIdx] or 45
				local subOffset = SUBOPTION_RETICLE_OFFSETS[i] or 0
				setReticleAngle(baseAngle + subOffset, false)
			end
		end))
		table.insert(connections, row.Activated:Connect(function()
			if not isMenuOpen or not selectedCatIdx then return end
			handleNumberChoice(player, i)
		end))
	end
	local badge = Instance.new("TextLabel")
	badge.Name = "DirectTargetBadge"
	badge.AnchorPoint = Vector2.new(1, 1)
	badge.Position = UDim2.new(1, -24, 1, -24 - COL_HEIGHT - 8)
	badge.Size = UDim2.fromOffset(COL_WIDTH, 24)
	badge.BackgroundColor3 = WHITE
	badge.BackgroundTransparency = 0
	badge.BorderSizePixel = 0
	badge.Font = Enum.Font.RobotoMono
	badge.Text = ""
	badge.TextColor3 = BLACK
	badge.TextXAlignment = Enum.TextXAlignment.Left
	badge.TextYAlignment = Enum.TextYAlignment.Center
	badge.Visible = false
	badge.Parent = mContainer
	addSharpBorder(badge, BLACK)
	applyTextConstraint(badge, 10, 13)
	targetBadge = badge
	local feed = Instance.new("Frame")
	feed.Name = "GestureTranslationFeed"
	feed.AnchorPoint = Vector2.new(0.5, 1)
	feed.Position = UDim2.new(0.5, 0, 1, -18)
	feed.Size = UDim2.fromOffset(360, 0)
	feed.AutomaticSize = Enum.AutomaticSize.Y
	feed.BackgroundTransparency = 1
	feed.Parent = screenGui
	feedContainer = feed
	local feedLayout = Instance.new("UIListLayout")
	feedLayout.FillDirection = Enum.FillDirection.Vertical
	feedLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
	feedLayout.Padding = UDim.new(0, 4)
	feedLayout.Parent = feed
	table.insert(connections, player:GetAttributeChangedSignal("UIOverlayOpen"):Connect(function()
		if player:GetAttribute("UIOverlayOpen") and isMenuOpen then
			setMenuOpen(player, false, false)
		end
	end))
	table.insert(connections, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if player:GetAttribute("UIOverlayOpen") then
			if isMenuOpen then
				setMenuOpen(player, false, false)
			end
			return
		end
		if gameProcessed then return end
		if input.KeyCode == Enum.KeyCode.C then
			setMenuOpen(player, not isMenuOpen, isMenuOpen)
		end
	end))
	if gestureCommEvent then
		table.insert(connections, gestureCommEvent.OnClientEvent:Connect(function(
			senderPlayer: Player?,
			callsign: string,
			gestureId: string,
			targetPos: Vector3?,
			targetUnitName: string?
		)
			local gestureData = Config.GetQPCGesture(gestureId)
			if not gestureData then return end
			local displayCallsign = resolveCallsign(senderPlayer, callsign)
			local addresseeTag = if typeof(targetUnitName) == "string" and targetUnitName ~= ""
				then ("[" .. string.upper(targetUnitName) .. "] ")
				else ""
			GestureComms.ShowTranslationLine(displayCallsign, addresseeTag .. gestureData.Phrase)
			if senderPlayer and senderPlayer ~= player and senderPlayer.Character then
				local char = senderPlayer.Character
				char:SetAttribute("QPCPrepRoot", nil)
				char:SetAttribute("QPCGestureId", gestureData.Id)
				char:SetAttribute("QPCRootType", gestureData.RootType)
				char:SetAttribute("QPCMotion", gestureData.Motion)
				if targetPos then
					char:SetAttribute("GestureTargetPos", targetPos)
				end
				char:SetAttribute("GestureStamp", os.clock())
			end
		end))
	end
end
function GestureComms.Destroy()
	isMenuOpen = false
	selectedCatIdx = nil
	lastHoveredTargetUnit = nil
	stopLiveTargetLoop()
	unbindModalSink()
	if reticleTween then
		reticleTween:Cancel()
		reticleTween = nil
	end
	local lp = Players.LocalPlayer
	if lp then
		lp:SetAttribute("GestureMenuOpen", nil)
		setHandPrepState(lp, nil)
	end
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	table.clear(col1Rows)
	table.clear(col2Rows)
	table.clear(reticleTickFrames)
	if gui then
		gui:Destroy()
		gui = nil
	end
	menuContainer, col1Frame, col2Frame, targetBadge, feedContainer = nil, nil, nil, nil, nil
	reticleRoot, reticleRingStroke = nil, nil
end
return GestureComms