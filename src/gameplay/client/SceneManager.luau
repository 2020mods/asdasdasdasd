--!strict
-- Scene lifetime is tied to the captured character and a server-issued token.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local SceneManager = {}
local CAMERA_LOCK_BIND = "SceneManagerCameraLock"
local connections: { RBXScriptConnection } = {}
local isPlaying = false
local activeCleanup: (() -> ())? = nil

local function setHelmetTrackerEnabled(character: Model, enabled: boolean)
	local tracker = character:FindFirstChild("HelmetCamTracker")
	if tracker and tracker:IsA("LocalScript") then tracker.Enabled = enabled end
	if not enabled then
		for _, descendant in ipairs(character:GetDescendants()) do
			if descendant:IsA("BasePart") and descendant.Name ~= "HumanoidRootPart" then
				descendant.LocalTransparencyModifier = 0
			elseif descendant:IsA("Decal") then
				descendant.LocalTransparencyModifier = 0
			end
		end
	end
end

function SceneManager.Play(player: Player, cutsceneId: string, subject: Instance?, seat: BasePart?, canMove: boolean, finishEvent: RemoteEvent?, token: string?)
	if isPlaying then
		-- Reject a second server scene without finishing the currently active token.
		if finishEvent and token then finishEvent:FireServer("CutsceneFinished", token) end
		return
	end
	local character = player.Character
	local cam = Workspace.CurrentCamera
	local scenes = ReplicatedStorage:FindFirstChild("Scenes")
	local template = scenes and scenes:FindFirstChild(cutsceneId)
	if not character or not cam or not template or not template:IsA("LocalScript") then
		warn("[SceneManager] Cannot start scene:", cutsceneId)
		if finishEvent and token then finishEvent:FireServer("CutsceneFinished", token) end
		return
	end
	local oldType = cam.CameraType
	local oldSubject = cam.CameraSubject
	local oldFov = cam.FieldOfView
	local oldOverlay = player:GetAttribute("UIOverlayOpen")
	local oldMouseBehavior = UserInputService.MouseBehavior
	local oldMouseIcon = UserInputService.MouseIconEnabled
	local tracker = character:FindFirstChild("HelmetCamTracker")
	local trackerWasEnabled = tracker ~= nil and tracker:IsA("LocalScript") and tracker.Enabled
	local runningScript: LocalScript? = nil
	local tempFolder: Folder? = nil
	local sceneConnections: { RBXScriptConnection } = {}
	local finalized = false
	local cameraTaken = false
	isPlaying = true

	local function finish()
		if finalized then return end
		finalized = true
		for _, connection in ipairs(sceneConnections) do connection:Disconnect() end
		table.clear(sceneConnections)
		RunService:UnbindFromRenderStep(CAMERA_LOCK_BIND)
		if runningScript then runningScript:Destroy() end
		if tempFolder then tempFolder:Destroy() end
		player:SetAttribute("ActiveCutsceneId", nil)
		player:SetAttribute("ActiveCutsceneCanMove", nil)
		player:SetAttribute("CutsceneCursorUnlocked", nil)
		player:SetAttribute("SceneCameraTaken", nil)
		player:SetAttribute("SceneCameraCFrame", nil)
		player:SetAttribute("SceneCameraFov", nil)
		player:SetAttribute("InCutscene", nil)
		player:SetAttribute("UIOverlayOpen", oldOverlay)
		if player.Character == character and character.Parent then
			if Workspace.CurrentCamera == cam then
				cam.FieldOfView = oldFov
				cam.CameraSubject = oldSubject
				cam.CameraType = oldType
			end
			if cameraTaken then setHelmetTrackerEnabled(character, trackerWasEnabled) end
		end
		UserInputService.MouseBehavior = oldMouseBehavior
		UserInputService.MouseIconEnabled = oldMouseIcon
		isPlaying = false
		activeCleanup = nil
		-- Seat ejection is performed once on the server, not twice on client/server.
		if finishEvent and token then finishEvent:FireServer("CutsceneFinished", token) end
	end
	activeCleanup = finish

	local ok, message = xpcall(function()
		player:SetAttribute("UIOverlayOpen", true)
		player:SetAttribute("InCutscene", true)
		player:SetAttribute("ActiveCutsceneId", cutsceneId)
		player:SetAttribute("ActiveCutsceneCanMove", canMove)
		player:SetAttribute("SceneCameraTaken", nil)
		player:SetAttribute("SceneCameraFov", 68)
		local previous = Workspace:FindFirstChild("SceneTempObjects")
		if previous then previous:Destroy() end
		local folder = Instance.new("Folder")
		folder.Name = "SceneTempObjects"
		folder.Parent = Workspace
		tempFolder = folder
		if seat then
			local ref = Instance.new("ObjectValue")
			ref.Name = "SeatRef"
			ref.Value = seat
			ref.Parent = folder
		end
		if subject then
			local ref = Instance.new("ObjectValue")
			ref.Name = "SubjectRef"
			ref.Value = subject
			ref.Parent = folder
		end
		table.insert(sceneConnections, player:GetAttributeChangedSignal("SceneCameraTaken"):Connect(function()
			if finalized or cameraTaken or player:GetAttribute("SceneCameraTaken") ~= true then return end
			cameraTaken = true
			setHelmetTrackerEnabled(character, false)
			cam.CameraType = Enum.CameraType.Scriptable
			cam.CameraSubject = nil
			RunService:BindToRenderStep(CAMERA_LOCK_BIND, Enum.RenderPriority.Camera.Value + 50, function()
				if finalized then return end
				cam.CameraType = Enum.CameraType.Scriptable
				local cf = player:GetAttribute("SceneCameraCFrame")
				local fov = player:GetAttribute("SceneCameraFov")
				if typeof(cf) == "CFrame" then cam.CFrame = cf end
				if typeof(fov) == "number" and fov == fov and math.abs(fov) < math.huge then
					cam.FieldOfView = math.clamp(fov, 1, 120)
				end
			end)
		end))
		local playerScripts = player:FindFirstChild("PlayerScripts")
		if not playerScripts then error("PlayerScripts missing") end
		local scene = template:Clone()
		scene.Name = "ActiveScene_" .. cutsceneId
		scene.Enabled = true
		runningScript = scene
		scene.Parent = playerScripts
		local deadline = os.clock() + 170
		while not finalized and player.Character == character and character.Parent
			and player:GetAttribute("ActiveCutsceneId") == cutsceneId and os.clock() < deadline do
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if not humanoid or humanoid.Health <= 0 then break end
			task.wait(0.05)
		end
	end, debug.traceback)
	finish()
	if not ok then warn("[SceneManager] " .. tostring(message)) end
end

function SceneManager.IsPlaying(): boolean
	return isPlaying
end

function SceneManager.Init(player: Player)
	SceneManager.Destroy()
	local events = ReplicatedStorage:WaitForChild("Events")
	local remote = events:WaitForChild("PlayCutscene") :: RemoteEvent
	table.insert(connections, remote.OnClientEvent:Connect(function(subject: Instance?, seat: Instance?, id: any, canMove: any, token: any)
		if typeof(id) ~= "string" or typeof(token) ~= "string" then return end
		local seatPart = if seat and seat:IsA("BasePart") then seat else nil
		task.spawn(SceneManager.Play, player, id, subject, seatPart, canMove == true, remote, token)
	end))
end

function SceneManager.Destroy()
	if activeCleanup then activeCleanup() end
	RunService:UnbindFromRenderStep(CAMERA_LOCK_BIND)
	for _, connection in ipairs(connections) do connection:Disconnect() end
	table.clear(connections)
	isPlaying = false
end

return SceneManager
