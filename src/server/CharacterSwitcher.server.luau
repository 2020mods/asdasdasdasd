--!strict
-- CharacterSwitcher: серверный переключатель моделей персонажей (GHOST / FEAR / EGO)
-- из ReplicatedStorage.Characters. Срабатывает строго по выбору игрока в Setup (SelectCharacter)
-- и при респавнах после завершения Setup, не ломая первичный спавн в MainMenu.
-- Расположение: ServerScriptService > CharacterSwitcher

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local EVENTS_FOLDER_NAME = "Events"
local SELECT_EVENT_NAME = "SelectCharacter"
local CHARACTERS_FOLDER_NAME = "Characters"
local DEFAULT_CALLSIGN = "EGO"

local VALID_CALLSIGNS: { [string]: boolean } = {
	GHOST = true,
	FEAR = true,
	EGO = true,
}

local eventsFolder = ReplicatedStorage:FindFirstChild(EVENTS_FOLDER_NAME)
if not eventsFolder then
	local createdFolder = Instance.new("Folder")
	createdFolder.Name = EVENTS_FOLDER_NAME
	createdFolder.Parent = ReplicatedStorage
	eventsFolder = createdFolder
end

local selectCharacterEvent = eventsFolder:FindFirstChild(SELECT_EVENT_NAME) :: RemoteEvent?
if not selectCharacterEvent then
	local createdEvent = Instance.new("RemoteEvent")
	createdEvent.Name = SELECT_EVENT_NAME
	createdEvent.Parent = eventsFolder
	selectCharacterEvent = createdEvent
end

local isSwitching: { [Player]: boolean } = {}

local function normalizeCallsign(raw: any): string?
	if typeof(raw) == "string" then
		local upper = string.upper(raw)
		if VALID_CALLSIGNS[upper] then
			return upper
		end
	end
	return nil
end

local function getCharacterTemplate(callsign: string): Model?
	local charsFolder = ReplicatedStorage:FindFirstChild(CHARACTERS_FOLDER_NAME)
	if not (charsFolder and charsFolder:IsA("Folder")) then
		warn("[CharacterSwitcher] Папка ReplicatedStorage.Characters не найдена!")
		return nil
	end

	local model = charsFolder:FindFirstChild(callsign) or charsFolder:FindFirstChild(DEFAULT_CALLSIGN)
	if model and model:IsA("Model") then
		return model
	end
	return nil
end

local function copyStarterCharacterScripts(targetChar: Model)
	local starterScripts = StarterPlayer:FindFirstChild("StarterCharacterScripts")
	if not starterScripts then
		return
	end

	for _, item in ipairs(starterScripts:GetChildren()) do
		if not targetChar:FindFirstChild(item.Name) then
			local clone = item:Clone()
			clone.Parent = targetChar
		end
	end
end

local function equipCharacterModel(player: Player, callsign: string)
	if isSwitching[player] then
		return
	end

	local template = getCharacterTemplate(callsign)
	if not template then
		return
	end

	local oldChar = player.Character
	if oldChar and oldChar:GetAttribute("AppliedCallsignRig") == callsign then
		return
	end

	isSwitching[player] = true

	-- Сохраняем позицию спавна и предметы из Backpack / рук
	local spawnCFrame: CFrame? = nil
	local heldTools: { Tool } = {}
	if oldChar then
		local oldHrp = oldChar:FindFirstChild("HumanoidRootPart")
		if oldHrp and oldHrp:IsA("BasePart") then
			spawnCFrame = oldHrp.CFrame
		end

		for _, child in ipairs(oldChar:GetChildren()) do
			if child:IsA("Tool") then
				table.insert(heldTools, child)
			end
		end
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, tool in ipairs(heldTools) do
			tool.Parent = backpack
		end
	end

	local newChar = template:Clone()
	newChar.Name = player.Name
	newChar:SetAttribute("AppliedCallsignRig", callsign)
	newChar:SetAttribute("Callsign", callsign)

	-- Удаляем встроенный скрипт Animate из модели персонажа
	local defaultAnimate = newChar:FindFirstChild("Animate")
	if defaultAnimate then
		defaultAnimate:Destroy()
	end

	local humanoid = newChar:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.UseJumpPower = true
		humanoid.JumpPower = 0
		humanoid.AutoRotate = false
		humanoid.DisplayName = callsign
	end

	for _, desc in ipairs(newChar:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
		end
	end

	if spawnCFrame then
		newChar:PivotTo(spawnCFrame)
	end

	player.Character = newChar
	newChar.Parent = workspace
	copyStarterCharacterScripts(newChar)

	if oldChar and oldChar.Parent then
		oldChar:Destroy()
	end

	task.defer(function()
		isSwitching[player] = nil
	end)
end

if selectCharacterEvent then
	selectCharacterEvent.OnServerEvent:Connect(function(player: Player, rawCallsign: any)
		local validCallsign = normalizeCallsign(rawCallsign)
		if not validCallsign then
			return
		end

		player:SetAttribute("SelectedCallsign", validCallsign)
		equipCharacterModel(player, validCallsign)
	end)
end

local function onPlayerAdded(player: Player)
	-- При респавне (после того как игрок уже выбрал персонажа в Setup) сразу выдаём его модель
	player.CharacterAdded:Connect(function(character: Model)
		if isSwitching[player] then
			return
		end
		local chosen = normalizeCallsign(player:GetAttribute("SelectedCallsign"))
		if chosen and character:GetAttribute("AppliedCallsignRig") ~= chosen then
			task.defer(function()
				equipCharacterModel(player, chosen)
			end)
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	isSwitching[player] = nil
end)