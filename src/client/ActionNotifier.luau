--!strict
-- Tactical Terminal Notifier:
-- 1. Bottom-right frame-by-frame action banner (Push)
-- 2. Top-left mission objectives tracker (SetObjective / CompleteObjective / RemoveObjective)
-- 3. Left 4 Dead style 3D world Instructor Hints (AddInstructorHint / RemoveInstructorHint)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ActionNotifier = {}

-- ============================================================================
-- НАСТРОЙКИ ВИЗУАЛА И ТАЙМЕРОВ (1-битный монохром #000000 / #FFFFFF)
-- ============================================================================
local HOLD_DURATION = 3.4
local STEP_COUNT = 6
local STEP_DELAY = 0.035
local BOX_WIDTH = 340
local BOX_HEIGHT = 38

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

local DEFAULT_HINT_ICON = "rbxassetid://127948746407649"
local HINT_ICONS: { [string]: string } = {
	Alert = "rbxassetid://127948746407649",
	Door = "rbxassetid://74444758167970",
	Item = "rbxassetid://111164595085697",
	Objective = "rbxassetid://93823768417637",
}

export type ObjectiveData = {
	Id: string,
	Text: string,
	Current: number?,
	Target: number?,
	Completed: boolean?,
}

export type InstructorHintOptions = {
	Id: string,
	Adornee: BasePart | Model,
	Text: string,
	SubText: string?,
	IconType: string?, -- "Alert" | "Door" | "Item" | "Objective" или rbxassetid://...
	MaxDistance: number?, -- Максимальная дистанция видимости (по умолчанию 120)
	HideWithinDistance: number?, -- Скрыть, когда игрок подошёл ближе (в стиле L4D)
	Duration: number?, -- Автоудаление через N секунд (если nil — висит до RemoveInstructorHint)
	ShowDistance: boolean?, -- Показывать ли дистанцию в метрах [12m]
}

type ObjectiveEntry = {
	Data: ObjectiveData,
	RowFrame: Frame,
	StatusLabel: TextLabel,
	TextLabel: TextLabel,
}

type ActiveHint = {
	Id: string,
	Options: InstructorHintOptions,
	TargetPart: BasePart,
	Billboard: BillboardGui,
	Container: Frame,
	TitleLabel: TextLabel,
	SubLabel: TextLabel,
	ExpiresAt: number?,
}

local gui: ScreenGui? = nil
local bannerBox: Frame? = nil
local bannerLabel: TextLabel? = nil
local objectivesPanel: Frame? = nil
local objectivesHeader: TextLabel? = nil

local activeThread: thread? = nil
local connections: { RBXScriptConnection } = {}
local toolConnections: { [Tool]: RBXScriptConnection } = {}
local objectives: { [string]: ObjectiveEntry } = {}
local objectiveOrder: { string } = {}
local activeHints: { [string]: ActiveHint } = {}

local function applyTextConstraint(label: TextLabel, minSize: number, maxSize: number)
	label.TextScaled = true
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize
	c.MaxTextSize = maxSize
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

-- ============================================================================
-- 1. НИЖНИЙ ПРАВЫЙ БАННЕР ДЕЙСТВИЙ (Push)
-- ============================================================================
function ActionNotifier.Push(actionText: string)
	if not (bannerBox and bannerLabel) then
		return
	end

	if activeThread then
		task.cancel(activeThread)
		activeThread = nil
	end

	bannerLabel.Text = string.upper(actionText)
	bannerBox.Visible = true

	activeThread = task.spawn(function()
		for step = 1, STEP_COUNT do
			if not bannerBox then return end
			local progress = step / STEP_COUNT
			local offsetX = math.floor((1 - progress) * BOX_WIDTH + 0.5)
			bannerBox.Position = UDim2.new(1, offsetX, 1, -24)
			task.wait(STEP_DELAY)
		end

		task.wait(HOLD_DURATION)

		for step = 1, STEP_COUNT do
			if not bannerBox then return end
			local progress = step / STEP_COUNT
			local offsetX = math.floor(progress * BOX_WIDTH + 0.5)
			bannerBox.Position = UDim2.new(1, offsetX, 1, -24)
			task.wait(STEP_DELAY)
		end

		if bannerBox then
			bannerBox.Visible = false
		end
		activeThread = nil
	end)
end

-- ============================================================================
-- 2. ТРЕКЕР ЦЕЛЕЙ ЗАДАНИЯ (Лямбда-терминал в левом верхнем углу)
-- ============================================================================
local function refreshObjectivesLayout()
	if not objectivesPanel then
		return
	end

	local visibleCount = 0
	for index, id in objectiveOrder do
		local entry = objectives[id]
		if entry and entry.RowFrame.Parent then
			entry.RowFrame.LayoutOrder = index
			visibleCount += 1
		end
	end

	objectivesPanel.Visible = (visibleCount > 0)
end

local function formatObjectiveText(data: ObjectiveData): string
	local base = string.upper(data.Text)
	if data.Current ~= nil and data.Target ~= nil and data.Target > 0 then
		return string.format("%s [%d/%d]", base, math.clamp(data.Current, 0, data.Target), data.Target)
	end
	return base
end

function ActionNotifier.SetObjective(data: ObjectiveData)
	if not objectivesPanel then
		return
	end

	local existing = objectives[data.Id]
	local isCompleted = data.Completed == true
		or (data.Current ~= nil and data.Target ~= nil and data.Target > 0 and data.Current >= data.Target)

	if existing then
		existing.Data = data
		existing.Data.Completed = isCompleted
		existing.StatusLabel.Text = if isCompleted then "[?]" else "[ ]"
		existing.TextLabel.Text = formatObjectiveText(data)
		existing.RowFrame.BackgroundColor3 = if isCompleted then WHITE else BLACK
		existing.StatusLabel.TextColor3 = if isCompleted then BLACK else WHITE
		existing.TextLabel.TextColor3 = if isCompleted then BLACK else WHITE
		refreshObjectivesLayout()
		return
	end

	local row = Instance.new("Frame")
	row.Name = "Objective_" .. data.Id
	row.Size = UDim2.new(1, 0, 0, 28)
	row.BackgroundColor3 = if isCompleted then WHITE else BLACK
	row.BorderSizePixel = 0
	row.Parent = objectivesPanel
	addSharpBorder(row, WHITE)

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Name = "Status"
	statusLbl.Position = UDim2.fromOffset(6, 2)
	statusLbl.Size = UDim2.fromOffset(32, 24)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Font = Enum.Font.RobotoMono
	statusLbl.Text = if isCompleted then "[?]" else "[ ]"
	statusLbl.TextColor3 = if isCompleted then BLACK else WHITE
	statusLbl.TextXAlignment = Enum.TextXAlignment.Center
	applyTextConstraint(statusLbl, 11, 16)
	statusLbl.Parent = row

	local textLbl = Instance.new("TextLabel")
	textLbl.Name = "GoalText"
	textLbl.Position = UDim2.fromOffset(40, 2)
	textLbl.Size = UDim2.new(1, -46, 1, -4)
	textLbl.BackgroundTransparency = 1
	textLbl.Font = Enum.Font.RobotoMono
	textLbl.Text = formatObjectiveText(data)
	textLbl.TextColor3 = if isCompleted then BLACK else WHITE
	textLbl.TextXAlignment = Enum.TextXAlignment.Left
	applyTextConstraint(textLbl, 11, 16)
	textLbl.Parent = row

	data.Completed = isCompleted
	objectives[data.Id] = {
		Data = data,
		RowFrame = row,
		StatusLabel = statusLbl,
		TextLabel = textLbl,
	}
	table.insert(objectiveOrder, data.Id)
	refreshObjectivesLayout()
end

function ActionNotifier.UpdateObjectiveProgress(id: string, current: number, target: number?)
	local entry = objectives[id]
	if not entry then
		return
	end
	entry.Data.Current = current
	if target ~= nil then
		entry.Data.Target = target
	end
	ActionNotifier.SetObjective(entry.Data)
end

function ActionNotifier.CompleteObjective(id: string, autoRemoveDelay: number?)
	local entry = objectives[id]
	if not entry then
		return
	end
	entry.Data.Completed = true
	ActionNotifier.SetObjective(entry.Data)
	ActionNotifier.Push("OBJECTIVE COMPLETE // " .. entry.Data.Text)

	if autoRemoveDelay and autoRemoveDelay > 0 then
		task.delay(autoRemoveDelay, function()
			ActionNotifier.RemoveObjective(id)
		end)
	end
end

function ActionNotifier.RemoveObjective(id: string)
	local entry = objectives[id]
	if not entry then
		return
	end
	if entry.RowFrame.Parent then
		entry.RowFrame:Destroy()
	end
	objectives[id] = nil
	local idx = table.find(objectiveOrder, id)
	if idx then
		table.remove(objectiveOrder, idx)
	end
	refreshObjectivesLayout()
end

function ActionNotifier.ClearObjectives()
	for id in pairs(objectives) do
		ActionNotifier.RemoveObjective(id)
	end
end

-- ============================================================================
-- 3. L4D INSTRUCTOR HINTS (3D-маркеры предметов и подсказок в мире)
-- ============================================================================
local function resolveAdorneePart(inst: Instance): BasePart?
	if inst:IsA("BasePart") then
		return inst
	elseif inst:IsA("Model") then
		return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function resolveHintIcon(iconType: string?): string
	if not iconType or iconType == "" then
		return DEFAULT_HINT_ICON
	end
	if HINT_ICONS[iconType] then
		return HINT_ICONS[iconType]
	end
	return iconType
end

function ActionNotifier.RemoveInstructorHint(id: string)
	local hint = activeHints[id]
	if not hint then
		return
	end
	if hint.Billboard and hint.Billboard.Parent then
		hint.Billboard:Destroy()
	end
	activeHints[id] = nil
end

function ActionNotifier.AddInstructorHint(options: InstructorHintOptions)
	local player = Players.LocalPlayer
	local playerGui = player and player:FindFirstChild("PlayerGui")
	if not playerGui then
		return
	end

	ActionNotifier.RemoveInstructorHint(options.Id)

	local targetPart = resolveAdorneePart(options.Adornee)
	if not targetPart then
		warn("[ActionNotifier] AddInstructorHint: не найден BasePart для " .. tostring(options.Id))
		return
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "InstructorHint_" .. options.Id
	billboard.Adornee = targetPart
	billboard.Size = UDim2.fromOffset(220, 48)
		billboard.StudsOffsetWorldSpace = Vector3.new(0, 1.4, 0)
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = options.MaxDistance or 120
	billboard.ResetOnSpawn = false
	billboard.Parent = playerGui
	local container = Instance.new("Frame")
	container.Name = "HintBox"
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundColor3 = BLACK
	container.BackgroundTransparency = 0
	container.BorderSizePixel = 0
	container.Parent = billboard
	addSharpBorder(container, WHITE)
	local icon = Instance.new("ImageLabel")
	icon.Name = "HintIcon"
	icon.Position = UDim2.fromOffset(6, 6)
	icon.Size = UDim2.fromOffset(36, 36)
	icon.BackgroundTransparency = 1
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ResampleMode = Enum.ResamplerMode.Pixelated
	icon.Image = resolveHintIcon(options.IconType)
	icon.Parent = container
	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "Title"
	titleLbl.Position = UDim2.fromOffset(48, 4)
	titleLbl.Size = UDim2.new(1, -54, 0, 22)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Font = Enum.Font.RobotoMono
	titleLbl.Text = string.upper(options.Text)
	titleLbl.TextColor3 = WHITE
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	applyTextConstraint(titleLbl, 11, 16)
	titleLbl.Parent = container
	local subLbl = Instance.new("TextLabel")
	subLbl.Name = "SubText"
	subLbl.Position = UDim2.fromOffset(48, 25)
	subLbl.Size = UDim2.new(1, -54, 0, 18)
	subLbl.BackgroundTransparency = 1
	subLbl.Font = Enum.Font.RobotoMono
	subLbl.Text = string.upper(options.SubText or "LOCATE TARGET")
	subLbl.TextColor3 = WHITE
	subLbl.TextXAlignment = Enum.TextXAlignment.Left
	applyTextConstraint(subLbl, 9, 13)
	subLbl.Parent = container
	local expiresAt = if options.Duration and options.Duration > 0 then (os.clock() + options.Duration) else nil
	activeHints[options.Id] = {
		Id = options.Id,
		Options = options,
		TargetPart = targetPart,
		Billboard = billboard,
		Container = container,
		TitleLabel = titleLbl,
		SubLabel = subLbl,
		ExpiresAt = expiresAt,
	}
end
function ActionNotifier.ClearInstructorHints()
	for id in pairs(activeHints) do
		ActionNotifier.RemoveInstructorHint(id)
	end
end
-- ============================================================================
-- АВТО-ОТСЛЕЖИВАНИЕ ПРЕДМЕТОВ ИГРОКА И ИНИЦИАЛИЗАЦИЯ
-- ============================================================================
local function isFistsTool(tool: Tool): boolean
	return tool:GetAttribute("WeaponId") == "Fists" or tool.Name == "Fists"
end
local function getToolDisplayName(tool: Tool): string
	local custom = tool:GetAttribute("DisplayName") or tool:GetAttribute("WeaponId")
	return tostring(custom or tool.Name)
end
local function isFirearmOrMelee(tool: Tool): boolean
	return tool:GetAttribute("WeaponId") ~= nil or tool:GetAttribute("ItemCategory") == "Weapon"
end
local function trackToolActivation(tool: Tool)
	if toolConnections[tool] or isFirearmOrMelee(tool) then
		return
	end
	toolConnections[tool] = tool.Activated:Connect(function()
		local customAction = tool:GetAttribute("ActionNotifyText")
		if typeof(customAction) == "string" and customAction ~= "" then
			ActionNotifier.Push(customAction)
		else
			ActionNotifier.Push("USED // " .. getToolDisplayName(tool))
		end
	end)
end
local function bindCharacter(character: Model)
	for _, item in character:GetChildren() do
		if item:IsA("Tool") then
			trackToolActivation(item)
		end
	end
	table.insert(connections, character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			trackToolActivation(child)
			if isFistsTool(child) then
				ActionNotifier.Push("STANCE // FISTS")
			else
				ActionNotifier.Push("EQUIPPED // " .. getToolDisplayName(child))
			end
		end
	end))
	table.insert(connections, character.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			task.defer(function()
				if child.Parent ~= nil and not isFistsTool(child) then
					ActionNotifier.Push("HOLSTERED // " .. getToolDisplayName(child))
				end
			end)
		end
	end))
end
local function bindBackpack(backpack: Backpack)
	for _, item in backpack:GetChildren() do
		if item:IsA("Tool") then
			if isFistsTool(item) then
				item:SetAttribute("_AlreadyOwned", true)
			end
			trackToolActivation(item)
		end
	end
	table.insert(connections, backpack.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			trackToolActivation(child)
			if isFistsTool(child) then
				child:SetAttribute("_AlreadyOwned", true)
				return
			end
			local char = Players.LocalPlayer and Players.LocalPlayer.Character
			if not (char and child:GetAttribute("_AlreadyOwned")) then
				child:SetAttribute("_AlreadyOwned", true)
				ActionNotifier.Push("ACQUIRED // " .. getToolDisplayName(child))
			end
		end
	end))
end
function ActionNotifier.Init(player: Player)
	ActionNotifier.Destroy()
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "ActionNotifierGui"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 25
	screenGui.Parent = playerGui
	gui = screenGui
	-- 1. Нижний правый баннер
	local box = Instance.new("Frame")
	box.Name = "ActionBanner"
	box.AnchorPoint = Vector2.new(1, 1)
	box.Position = UDim2.new(1, BOX_WIDTH, 1, -24)
	box.Size = UDim2.fromOffset(BOX_WIDTH, BOX_HEIGHT)
	box.BackgroundColor3 = BLACK
	box.BackgroundTransparency = 0
	box.BorderSizePixel = 0
	box.Visible = false
	box.Parent = screenGui
	addSharpBorder(box, WHITE)
	bannerBox = box
	local label = Instance.new("TextLabel")
	label.Name = "ActionText"
	label.Position = UDim2.fromOffset(14, 4)
	label.Size = UDim2.new(1, -24, 1, -8)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.RobotoMono
	label.Text = ""
	label.TextColor3 = WHITE
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(label, 12, 18)
	label.Parent = box
	bannerLabel = label
	-- 2. Левый верхний трекер целей миссии
	local objPanel = Instance.new("Frame")
	objPanel.Name = "ObjectivesPanel"
	objPanel.Position = UDim2.fromOffset(16, 68)
	objPanel.Size = UDim2.fromOffset(310, 0)
	objPanel.AutomaticSize = Enum.AutomaticSize.Y
	objPanel.BackgroundTransparency = 1
	objPanel.BorderSizePixel = 0
	objPanel.Visible = false
	objPanel.Parent = screenGui
	objectivesPanel = objPanel
	local objLayout = Instance.new("UIListLayout")
	objLayout.FillDirection = Enum.FillDirection.Vertical
	objLayout.SortOrder = Enum.SortOrder.LayoutOrder
	objLayout.Padding = UDim.new(0, 6)
	objLayout.Parent = objPanel
	local objHeader = Instance.new("TextLabel")
	objHeader.Name = "ObjectivesHeader"
	objHeader.Size = UDim2.new(1, 0, 0, 22)
	objHeader.BackgroundColor3 = BLACK
	objHeader.BorderSizePixel = 0
	objHeader.Font = Enum.Font.RobotoMono
	objHeader.Text = " // MISSION OBJECTIVES"
	objHeader.TextColor3 = WHITE
	objHeader.TextXAlignment = Enum.TextXAlignment.Left
	objHeader.LayoutOrder = 0
	applyTextConstraint(objHeader, 11, 15)
	objHeader.Parent = objPanel
	addSharpBorder(objHeader, WHITE)
	objectivesHeader = objHeader
	-- Покадровый цикл обновления дистанций и времени жизни для L4D Instructor Hints
	table.insert(connections, RunService.RenderStepped:Connect(function()
		local cam = Workspace.CurrentCamera
		local camPos = if cam then cam.CFrame.Position else Vector3.zero
		local now = os.clock()
		for id, hint in pairs(activeHints) do
			if not hint.TargetPart or not hint.TargetPart.Parent then
				ActionNotifier.RemoveInstructorHint(id)
				continue
			end
			if hint.ExpiresAt and now >= hint.ExpiresAt then
				ActionNotifier.RemoveInstructorHint(id)
				continue
			end
			local distStuds = (hint.TargetPart.Position - camPos).Magnitude
			local hideDist = hint.Options.HideWithinDistance or 0
			hint.Billboard.Enabled = (distStuds > hideDist)
			if hint.Options.ShowDistance ~= false then
				local meters = math.floor(distStuds / 3.57 + 0.5)
				local baseSub = string.upper(hint.Options.SubText or "TARGET")
				hint.SubLabel.Text = string.format("%s [%dm]", baseSub, meters)
			end
		end
	end))
	local backpack = player:WaitForChild("Backpack") :: Backpack
	for _, item in backpack:GetChildren() do
		if item:IsA("Tool") then
			item:SetAttribute("_AlreadyOwned", true)
		end
	end
	bindBackpack(backpack)
	if player.Character then
		bindCharacter(player.Character)
	end
	table.insert(connections, player.CharacterAdded:Connect(function(newChar)
		local newBp = player:WaitForChild("Backpack") :: Backpack
		for _, item in newBp:GetChildren() do
			if item:IsA("Tool") then
				item:SetAttribute("_AlreadyOwned", true)
			end
		end
		bindBackpack(newBp)
		bindCharacter(newChar)
	end))
	-- Единый канал событий с сервера (ActionNotify RemoteEvent)
	local eventsFolder = ReplicatedStorage:FindFirstChild("Events")
	if eventsFolder then
		local notifyEvent = eventsFolder:FindFirstChild("ActionNotify")
		if notifyEvent and notifyEvent:IsA("RemoteEvent") then
			table.insert(connections, notifyEvent.OnClientEvent:Connect(function(payload: unknown, _extra: unknown)
				if typeof(payload) == "string" then
					ActionNotifier.Push(payload)
				elseif typeof(payload) == "table" then
					local cmd = (payload :: any).Command
					if cmd == "SetObjective" then
						ActionNotifier.SetObjective(payload :: ObjectiveData)
					elseif cmd == "UpdateObjective" then
						ActionNotifier.UpdateObjectiveProgress((payload :: any).Id, (payload :: any).Current, (payload :: any).Target)
					elseif cmd == "CompleteObjective" then
						ActionNotifier.CompleteObjective((payload :: any).Id, (payload :: any).AutoRemoveDelay)
					elseif cmd == "RemoveObjective" then
						ActionNotifier.RemoveObjective((payload :: any).Id)
					elseif cmd == "AddHint" then
						ActionNotifier.AddInstructorHint(payload :: InstructorHintOptions)
					elseif cmd == "RemoveHint" then
						ActionNotifier.RemoveInstructorHint((payload :: any).Id)
					end
				end
			end))
		end
	end
end
function ActionNotifier.Destroy()
	if activeThread then
		task.cancel(activeThread)
		activeThread = nil
	end
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	for _, tc in toolConnections do
		tc:Disconnect()
	end
	table.clear(toolConnections)
	ActionNotifier.ClearObjectives()
	ActionNotifier.ClearInstructorHints()
	if gui then
		gui:Destroy()
		gui = nil
	end
	bannerBox, bannerLabel, objectivesPanel, objectivesHeader = nil, nil, nil, nil
end
return ActionNotifier