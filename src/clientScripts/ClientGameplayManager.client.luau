--!strict
-- ClientGameplayManager: единый клиентский оркестратор сессии (MainMenu -> Setup -> Игровой цикл).
-- Расположение: StarterPlayer > StarterPlayerScripts > ClientGameplayManager

local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local player = Players.LocalPlayer :: Player

local Modules = ReplicatedStorage:WaitForChild("Modules")
local ClientModules = Modules:WaitForChild("Client")

local MainMenu = require(ClientModules:WaitForChild("MainMenu"))
local Setup = require(ClientModules:WaitForChild("Setup"))
local CameraManager = require(ClientModules:WaitForChild("CameraManager"))
local HUDManager = require(ClientModules:WaitForChild("HUDManager"))
local InventoryManager = require(ClientModules:WaitForChild("InventoryManager"))
local GameplayController = require(ClientModules:WaitForChild("GameplayController"))
local MovementSystem = require(ClientModules:WaitForChild("MovementSystem"))
local ActionNotifier = require(ClientModules:WaitForChild("ActionNotifier"))
local GestureComms = require(ClientModules:WaitForChild("GestureComms"))
local SceneManager = require(ClientModules:WaitForChild("SceneManager"))

local LOBBY_PLACE_ID = 0

local activeCameraController: any = nil
local activeMovementController: any = nil
local boundCharacter: Model? = nil
local sessionActive = false
local bindingGeneration = 0

local function detachCharacterControllers()
	bindingGeneration += 1
	if activeMovementController then
		activeMovementController:Destroy()
		activeMovementController = nil
	end
	if GameplayController and typeof(GameplayController.Shutdown) == "function" then
		GameplayController.Shutdown()
	end
	if activeCameraController then
		activeCameraController:Destroy()
		activeCameraController = nil
	end
	boundCharacter = nil
end

local function bindToCharacter(character: Model)
	if not sessionActive then
		return
	end
	if boundCharacter == character then
		return
	end

	detachCharacterControllers()
	local generation = bindingGeneration

	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	local torso = character:WaitForChild("Torso", 10) :: BasePart?
	if not (humanoid and torso and character.Parent and sessionActive)
		or generation ~= bindingGeneration or player.Character ~= character then
		return
	end

	boundCharacter = character
	humanoid.JumpPower = 0
	humanoid.UseJumpPower = true

	local camCtrl = CameraManager.new(character)
	local moveCtrl = MovementSystem.new(character)

	moveCtrl:InitAnimations({
		Stealth = "rbxassetid://116549300491052",
		Walk = "rbxassetid://77087468825410",
		Run = "rbxassetid://86223547749403",
	})

	if generation ~= bindingGeneration or not sessionActive or player.Character ~= character then
		moveCtrl:Destroy()
		camCtrl:Destroy()
		return
	end
	activeCameraController = camCtrl
	activeMovementController = moveCtrl

	task.spawn(function()
		if generation ~= bindingGeneration or player.Character ~= character or not sessionActive then return end
		if GameplayController and typeof(GameplayController.Init) == "function" then
			GameplayController.Init(character, camCtrl, HUDManager)
		end
	end)
end

player.CharacterAdded:Connect(function(newCharacter: Model)
	bindToCharacter(newCharacter)
end)

player.CharacterRemoving:Connect(function(removingChar: Model)
	if boundCharacter == removingChar then
		detachCharacterControllers()
	end
end)

local function tryInteract()
	if not sessionActive then
		return
	end
	if player:GetAttribute("UIOverlayOpen") or player:GetAttribute("GestureMenuOpen")
		or player:GetAttribute("InCutscene") or player:GetAttribute("CanMove") == false then
		return
	end
	if GameplayController and typeof(GameplayController.PerformInteraction) == "function" then
		GameplayController.PerformInteraction()
	end
end

ContextActionService:BindActionAtPriority(
	"DisableJumpAndInteract",
	function(_actionName, inputState, _inputObject)
		if inputState == Enum.UserInputState.Begin then
			tryInteract()
		end
		return Enum.ContextActionResult.Sink
	end,
	false,
	2000,
	Enum.KeyCode.Space
)

local startSession: () -> ()

local function exitLevelToMainMenu()
	sessionActive = false
	Setup.CloseSettings(player)
	detachCharacterControllers()
	HUDManager.DestroyAll()
	InventoryManager.Destroy()
	ActionNotifier.Destroy()
	GestureComms.Destroy()
	SceneManager.Destroy()

	player:SetAttribute("MainMenuCompleted", nil)
	player:SetAttribute("SetupCompleted", nil)
	player:SetAttribute("SelectedCallsign", nil)

	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true

	task.spawn(startSession)
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() or player:GetAttribute("InCutscene") == true or not sessionActive then
		return
	end
	if input.KeyCode == Enum.KeyCode.Backquote then
		Setup.ToggleSettings(player, exitLevelToMainMenu)
	end
end)

startSession = function()
	if LOBBY_PLACE_ID > 0 and game.PlaceId == LOBBY_PLACE_ID then
		MainMenu.Run(player)
		return
	end

	while true do
		MainMenu.Run(player)

		if player:GetAttribute("SetupCompleted") == true then
			break
		end

		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		local menuGui = playerGui:FindFirstChild("MainMenuGui")
		while menuGui and menuGui.Parent do
			task.wait(0.05)
		end

		local setupChoice = Setup.Run(player)
		if setupChoice ~= "BackToMenu" then
			break
		else
			player:SetAttribute("MainMenuCompleted", nil)
		end
	end

	sessionActive = true
	UserInputService.MouseIconEnabled = false

	HUDManager.Init(player)
	HUDManager.UpdateHUD("HelmetCam")
	InventoryManager.Init(player)
	ActionNotifier.Init(player)
	GestureComms.Init(player)
	SceneManager.Init(player)

	if player.Character then
		task.spawn(bindToCharacter, player.Character)
	end
end

task.spawn(startSession)
