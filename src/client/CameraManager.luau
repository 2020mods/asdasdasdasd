--!strict
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")

local Config = require(script.Parent.Parent:WaitForChild("Shared"):WaitForChild("Config"))

local TRACKER_SCRIPT_NAME = "HelmetCamTracker"
local INTERACT_DISTANCE = Config.Interaction.ClientRayDistance
local NODE_NAMES = { InteractionNode = true, HandleInteractionNode = true }

local CameraManager = {}
CameraManager.__index = CameraManager

type Fields = {
	Character: Model,
	Hrp: BasePart,
	Humanoid: Humanoid,
	Camera: Camera,
	Mode: string,
	Pitch: number,
	RayParams: RaycastParams,
	TrackerScript: LocalScript?,
}
export type CameraManager = typeof(setmetatable({} :: Fields, CameraManager))

function CameraManager.new(character: Model): CameraManager
	local self = setmetatable({} :: Fields, CameraManager)
	self.Character = character
	self.Hrp = character:WaitForChild("HumanoidRootPart") :: BasePart
	self.Humanoid = character:WaitForChild("Humanoid") :: Humanoid
	self.Camera = Workspace.CurrentCamera
	self.Mode = "HelmetCam"
	self.Pitch = 0

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { character }
	self.RayParams = rayParams

	local tracker = character:WaitForChild(TRACKER_SCRIPT_NAME, 5)
	if tracker and tracker:IsA("LocalScript") then
		tracker.Enabled = true
		self.TrackerScript = tracker
	else
		warn("[CameraManager] Локальный скрипт не найден в персонаже:", TRACKER_SCRIPT_NAME)
		self.TrackerScript = nil
	end

	return self
end

function CameraManager.GetMode(self: CameraManager): string
	return self.Mode
end

function CameraManager.GetPitch(self: CameraManager): number
	return self.Pitch
end

function CameraManager.CheckInteractionTarget(self: CameraManager): (Instance?, BasePart?)
	local camCF = self.Camera.CFrame
	local result = Workspace:Raycast(camCF.Position, camCF.LookVector * INTERACT_DISTANCE, self.RayParams)
	if not result then return nil, nil end

	local hitPart = result.Instance :: BasePart
	if NODE_NAMES[hitPart.Name] then
		local parent = hitPart.Parent
		if parent and parent:IsA("Model") and parent:GetAttribute("Interactable") == true then
			return parent, hitPart
		elseif hitPart:GetAttribute("Interactable") == true then
			return hitPart, hitPart
		end
	end

	local current = hitPart.Parent
	while current and current ~= Workspace do
		if current:IsA("Model") then
			if current:GetAttribute("Interactable") == true then
				if current:GetAttribute("ObjectType") == "Door" then return nil, nil end
				return current, hitPart
			end

			-- Поддержка моделей (например, стул ChairA1), у которых атрибуты Interactable лежат на внутреннем Seat
			local seat = current:FindFirstChildWhichIsA("Seat", true)
			if seat and seat:GetAttribute("Interactable") == true then
				return seat, seat
			end
		end
		current = current.Parent
	end

	-- Поддержка одиночных интерактивных партов (Part / Seat с Interactable = true)
	if hitPart:GetAttribute("Interactable") == true then
		return hitPart, hitPart
	end

	return nil, nil
end

function CameraManager.Update(self: CameraManager, _dt: number): (string, number, Instance?, BasePart?)
	local localPlayer = Players.LocalPlayer
	local inCutscene = localPlayer and localPlayer:GetAttribute("InCutscene") == true

	-- Если камера отобрана SceneManager (идёт катсцена) — не включаем HelmetCamTracker и не перебиваем курсор
	if inCutscene then
		return self.Mode, self.Pitch, nil, nil
	end

	if self.TrackerScript and not self.TrackerScript.Enabled then
		self.TrackerScript.Enabled = true
	end

	local targetInstance, hitPart = self:CheckInteractionTarget()

	local pitchAngle, _, _ = self.Camera.CFrame:ToOrientation()
	self.Pitch = pitchAngle

	local isOverlayOpen = localPlayer and localPlayer:GetAttribute("UIOverlayOpen") == true
	if isOverlayOpen then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = false
	end

	return self.Mode, self.Pitch, targetInstance, hitPart
end

function CameraManager.Destroy(self: CameraManager)
	if self.TrackerScript then
		self.TrackerScript.Enabled = false
		self.TrackerScript = nil
	end
	self.Humanoid.AutoRotate = true
	self.Camera.CameraType = Enum.CameraType.Custom
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
end

return CameraManager