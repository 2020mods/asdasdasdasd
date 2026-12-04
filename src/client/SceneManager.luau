--!strict
-- SceneManager: ядро-обработчик катсцен. Запускает выключенные LocalScript-сцены из ReplicatedStorage.Scenes,
-- полностью отбирает и фиксирует камеру у HelmetCamTracker, а после сцены высаживает игрока с сиденья.
-- Расположение: ReplicatedStorage > Modules > Client > SceneManager

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local SceneManager = {}

local CAMERA_LOCK_BIND = "SceneManagerCameraLock"

local connections: { RBXScriptConnection } = {}
local isPlaying = false

local function ejectFromSeatLocal(player: Player, seat: BasePart?)
	local character = player.Character
	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?

	local targetSeat: BasePart? = seat
	if not targetSeat and humanoid and humanoid.SeatPart then
		targetSeat = humanoid.SeatPart
	end

	if targetSeat then
		local weld = targetSeat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end

	if humanoid then
		humanoid.Sit = false
	end

	if targetSeat and hrp then
		local standPos = targetSeat.Position + targetSeat.CFrame.LookVector * 2.4 + Vector3.new(0, 1.8, 0)
		hrp.CFrame = CFrame.lookAt(standPos, standPos + targetSeat.CFrame.LookVector)
	end
end

local function setHelmetTrackerEnabled(player: Player, enabled: boolean)
	local character = player.Character
	if not character then
		return
	end
	local tracker = character:FindFirstChild("HelmetCamTracker")
	if tracker and tracker:IsA("LocalScript") then
		tracker.Enabled = enabled
	end
	if not enabled then
		for _, desc in ipairs(character:GetDescendants()) do
			if desc:IsA("BasePart") and desc.Name ~= "HumanoidRootPart" then
				desc.LocalTransparencyModifier = 0
			elseif desc:IsA("Decal") then
				desc.LocalTransparencyModifier = 0
			end
		end
	end
end

function SceneManager.Play(
	player: Player,
	cutsceneId: string,
	subject: Instance?,
	seat: BasePart?,
	canMove: boolean,
	finishEvent: RemoteEvent?
)
	if isPlaying then
		return
	end

	local scenesFolder = ReplicatedStorage:FindFirstChild("Scenes")
	local sceneTemplate = scenesFolder and scenesFolder:FindFirstChild(cutsceneId)
	if not (sceneTemplate and sceneTemplate:IsA("LocalScript")) then
		warn("[SceneManager] LocalScript сцены не найден в ReplicatedStorage.Scenes:", cutsceneId)
		if finishEvent then
			finishEvent:FireServer("CutsceneFinished")
		end
		return
	end

	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	isPlaying = true
	player:SetAttribute("UIOverlayOpen", true)
	player:SetAttribute("InCutscene", true)
	player:SetAttribute("ActiveCutsceneId", cutsceneId)
	player:SetAttribute("ActiveCutsceneCanMove", canMove)
	player:SetAttribute("SceneCameraTaken", nil)
	player:SetAttribute("SceneCameraFov", 68)

	-- Папка для временных объектов сцены (автоматически очищается после завершения)
	local tempFolder = Workspace:FindFirstChild("SceneTempObjects") :: Folder?
	if tempFolder then
		tempFolder:Destroy()
	end
	local newTempFolder = Instance.new("Folder")
	newTempFolder.Name = "SceneTempObjects"
	newTempFolder.Parent = Workspace

	-- Передаём ссылки на Seat и Subject через ObjectValue внутри папки сцены
	if seat then
		local seatRef = Instance.new("ObjectValue")
		seatRef.Name = "SeatRef"
		seatRef.Value = seat
		seatRef.Parent = newTempFolder
	end
	if subject then
		local subjRef = Instance.new("ObjectValue")
		subjRef.Name = "SubjectRef"
		subjRef.Value = subject
		subjRef.Parent = newTempFolder
	end

	local oldCamType = cam.CameraType
	local oldCamSubject = cam.CameraSubject
	local oldFov = cam.FieldOfView

	-- Отслеживаем момент, когда LocalScript сцены запрашивает отбор камеры (атрибут SceneCameraTaken = true)
	local cameraTaken = false
	local takeConn = player:GetAttributeChangedSignal("SceneCameraTaken"):Connect(function()
		if player:GetAttribute("SceneCameraTaken") == true and not cameraTaken then
			cameraTaken = true
			setHelmetTrackerEnabled(player, false)
			cam.CameraType = Enum.CameraType.Scriptable
			cam.CameraSubject = nil

			RunService:BindToRenderStep(CAMERA_LOCK_BIND, Enum.RenderPriority.Camera.Value + 50, function()
				if cam.CameraType ~= Enum.CameraType.Scriptable then
					cam.CameraType = Enum.CameraType.Scriptable
				end
				local targetCF = player:GetAttribute("SceneCameraCFrame")
				if typeof(targetCF) == "CFrame" then
					cam.CFrame = targetCF
				end
				local targetFov = player:GetAttribute("SceneCameraFov")
				if typeof(targetFov) == "number" then
					cam.FieldOfView = targetFov
				end
			end)
		end
	end)

	-- Клонируем LocalScript сцены в PlayerScripts и включаем его
	local playerScripts = player:WaitForChild("PlayerScripts")
	local runningScript = sceneTemplate:Clone()
	runningScript.Name = "ActiveScene_" .. cutsceneId
	runningScript.Enabled = true
	runningScript.Parent = playerScripts

	-- Ждём сигнала завершения от LocalScript сцены (атрибут ActiveCutsceneId сбрасывается в nil)
	while player:GetAttribute("ActiveCutsceneId") == cutsceneId do
		task.wait(0.05)
	end

	takeConn:Disconnect()

	if runningScript.Parent then
		runningScript.Enabled = false
		runningScript:Destroy()
	end

	if cameraTaken then
		pcall(function()
			RunService:UnbindFromRenderStep(CAMERA_LOCK_BIND)
		end)
	end

	if newTempFolder.Parent then
		newTempFolder:Destroy()
	end

	-- Высаживаем персонажа с сиденья
	ejectFromSeatLocal(player, seat)

	-- Возвращаем камеру игроку и включаем обратно HelmetCamTracker
	cam.FieldOfView = oldFov
	cam.CameraSubject = oldCamSubject
	cam.CameraType = oldCamType
	setHelmetTrackerEnabled(player, true)

	player:SetAttribute("SceneCameraTaken", nil)
	player:SetAttribute("SceneCameraCFrame", nil)
	player:SetAttribute("SceneCameraFov", nil)
	player:SetAttribute("InCutscene", nil)
	player:SetAttribute("UIOverlayOpen", nil)
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	UserInputService.MouseIconEnabled = false

	isPlaying = false

	if finishEvent then
		finishEvent:FireServer("CutsceneFinished")
	end
end

function SceneManager.IsPlaying(): boolean
	return isPlaying
end

function SceneManager.Init(player: Player)
	SceneManager.Destroy()

	local eventsFolder = ReplicatedStorage:FindFirstChild("Events")
	local playCutsceneEvent = eventsFolder and (eventsFolder:FindFirstChild("PlayCutscene") :: RemoteEvent?)
	if not playCutsceneEvent then
		warn("[SceneManager] RemoteEvent PlayCutscene не найден в ReplicatedStorage.Events!")
		return
	end

	table.insert(connections, playCutsceneEvent.OnClientEvent:Connect(function(
		subject: Instance?,
		seat: Instance?,
		cutsceneId: any,
		canMove: any
	)
		local id = if typeof(cutsceneId) == "string" then cutsceneId else "Default"
		local seatPart = if seat and seat:IsA("BasePart") then seat else nil
		local allowMove = if typeof(canMove) == "boolean" then canMove else false

		task.spawn(function()
			SceneManager.Play(player, id, subject, seatPart, allowMove, playCutsceneEvent)
		end)
	end))
end

function SceneManager.Destroy()
	pcall(function()
		RunService:UnbindFromRenderStep(CAMERA_LOCK_BIND)
	end)
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	isPlaying = false
end

return SceneManager
