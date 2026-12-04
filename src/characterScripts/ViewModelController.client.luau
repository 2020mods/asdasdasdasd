--!strict
-- ViewModelController: клиентский R6 ViewModel, привязанный напрямую к Torso персонажа.
-- Не зависит от позиции и оффсета камеры — при любой настройке камеры голова и руки
-- остаются строго на плечах тела.
-- Расположение: StarterPlayer > StarterCharacterScripts > ViewModelController

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local character = script.Parent :: Model
local humanoid = character:WaitForChild("Humanoid") :: Humanoid
local hrp = character:WaitForChild("HumanoidRootPart") :: BasePart
local charHead = character:WaitForChild("Head") :: BasePart
local charTorso = character:WaitForChild("Torso") :: BasePart
local charRightArm = character:WaitForChild("Right Arm") :: BasePart
local charLeftArm = character:WaitForChild("Left Arm") :: BasePart
local charRightShoulder = charTorso:WaitForChild("Right Shoulder") :: Motor6D
local charLeftShoulder = charTorso:WaitForChild("Left Shoulder") :: Motor6D
local charNeck = charTorso:WaitForChild("Neck") :: Motor6D

local camera = Workspace.CurrentCamera :: Camera

-- ============================================================================
-- НАСТРОЙКИ VIEWMODEL (Независимо от камеры, строго по телу)
-- ============================================================================
local VIEWMODEL_TEMPLATE_NAME = "ViewModel"
local RENDER_BIND_NAME = "HellmetViewModelSync"

local VM_HEAD_TRANSPARENCY = 0.55

local HIDDEN_WORLD_PARTS: { [string]: boolean } = {
	["Head"] = true,
	["Right Arm"] = true,
	["Left Arm"] = true,
}

local viewModel: Model? = nil
local vmRoot: BasePart? = nil
local vmTorso: BasePart? = nil
local vmHead: BasePart? = nil
local vmRightArm: BasePart? = nil
local vmLeftArm: BasePart? = nil
local vmRootJoint: Motor6D? = nil
local vmRightShoulder: Motor6D? = nil
local vmLeftShoulder: Motor6D? = nil
local vmNeck: Motor6D? = nil

local vmWeaponModel: Model? = nil
local currentWorldTool: Tool? = nil
local connections: { RBXScriptConnection } = {}

local function isHeadAccessory(inst: Instance): boolean
	local acc = inst:FindFirstAncestorOfClass("Accessory")
	if not acc then
		return false
	end
	if acc.AccessoryType == Enum.AccessoryType.Hat
		or acc.AccessoryType == Enum.AccessoryType.Hair
		or acc.AccessoryType == Enum.AccessoryType.Face then
		return true
	end
	local handle = acc:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		for _, child in ipairs(handle:GetChildren()) do
			if (child:IsA("Weld") or child:IsA("Motor6D")) and (child.Part0 == charHead or child.Part1 == charHead) then
				return true
			end
		end
	end
	return false
end

local function isFistsTool(tool: Tool): boolean
	return tool:GetAttribute("WeaponId") == "Fists" or tool.Name == "Fists"
end

local function hideLocalWorldUpperBody()
	for _, desc in ipairs(character:GetDescendants()) do
		if desc:IsA("BasePart") then
			if desc.Name == "HumanoidRootPart" then
				continue
			end
			if HIDDEN_WORLD_PARTS[desc.Name] or isHeadAccessory(desc) or desc:FindFirstAncestorOfClass("Tool") ~= nil then
				desc.LocalTransparencyModifier = 1
			else
				desc.LocalTransparencyModifier = 0
			end
		elseif desc:IsA("Decal") or desc:IsA("Texture") then
			if desc.Parent == charHead or isHeadAccessory(desc) or desc:FindFirstAncestorOfClass("Tool") ~= nil then
				desc.LocalTransparencyModifier = 1
			else
				desc.LocalTransparencyModifier = 0
			end
		end
	end
end

local function applySleeveTextureToArm(armPart: BasePart, templateId: string)
	local existingMesh = armPart:FindFirstChild("SleeveMesh")
	if templateId == "" then
		if existingMesh then
			existingMesh:Destroy()
		end
		return
	end

	local mesh = if existingMesh and existingMesh:IsA("SpecialMesh") then existingMesh else Instance.new("SpecialMesh")
	mesh.Name = "SleeveMesh"
	mesh.MeshType = Enum.MeshType.Brick
	mesh.Scale = Vector3.one
	mesh.TextureId = templateId
	mesh.Parent = armPart
end

local function syncAppearanceFromCharacter()
	local vm = viewModel
	if not vm then
		return
	end

	local oldColors = vm:FindFirstChildOfClass("BodyColors")
	if oldColors then
		oldColors:Destroy()
	end
	local srcColors = character:FindFirstChildOfClass("BodyColors")
	if srcColors then
		srcColors:Clone().Parent = vm
	end

	if vmHead then
		vmHead.Color = charHead.Color
		vmHead.Material = charHead.Material
	end
	if vmTorso then
		vmTorso.Color = charTorso.Color
		vmTorso.Material = charTorso.Material
	end
	if vmRightArm then
		vmRightArm.Color = charRightArm.Color
		vmRightArm.Material = charRightArm.Material
	end
	if vmLeftArm then
		vmLeftArm.Color = charLeftArm.Color
		vmLeftArm.Material = charLeftArm.Material
	end

	local srcShirt = character:FindFirstChildOfClass("Shirt")
	local sleeveTex = if srcShirt then srcShirt.ShirtTemplate else ""
	if vmRightArm then
		applySleeveTextureToArm(vmRightArm, sleeveTex)
	end
	if vmLeftArm then
		applySleeveTextureToArm(vmLeftArm, sleeveTex)
	end
end

local function clearViewModelWeapon()
	if vmWeaponModel then
		vmWeaponModel:Destroy()
		vmWeaponModel = nil
	end
end

local function attachWeaponToViewModel(tool: Tool?)
	clearViewModelWeapon()
	if not tool or not viewModel or not vmRightArm then
		return
	end
	if isFistsTool(tool) then
		return
	end

	local weaponClone = Instance.new("Model")
	weaponClone.Name = "VMWeapon_" .. tool.Name

	local clonedParts: { [BasePart]: BasePart } = {}
	local sourceHandle: BasePart? = nil

	local rawHandle = tool:FindFirstChild("Handle") or tool:FindFirstChild("WeaponMesh") or tool:FindFirstChildWhichIsA("BasePart")
	if rawHandle and rawHandle:IsA("BasePart") then
		sourceHandle = rawHandle
	end
	if not sourceHandle then
		weaponClone:Destroy()
		return
	end

	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			local pClone = desc:Clone()
			pClone:ClearAllChildren()
			pClone.Anchored = false
			pClone.CanCollide = false
			pClone.CanTouch = false
			pClone.CanQuery = false
			pClone.Massless = true
			pClone.LocalTransparencyModifier = 0
			pClone.CastShadow = false
			pClone.Parent = weaponClone
			clonedParts[desc] = pClone
		end
	end

	local handleClone = clonedParts[sourceHandle]
	if not handleClone then
		weaponClone:Destroy()
		return
	end

	for origPart, clonePart in pairs(clonedParts) do
		if origPart ~= sourceHandle then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = handleClone
			weld.Part1 = clonePart
			weld.Parent = handleClone
			clonePart.CFrame = handleClone.CFrame * (sourceHandle.CFrame:ToObjectSpace(origPart.CFrame))
		end
	end

	weaponClone.PrimaryPart = handleClone
	weaponClone.Parent = viewModel

	local motor = Instance.new("Motor6D")
	motor.Name = "WeaponGripMotor"
	motor.Part0 = vmRightArm
	motor.Part1 = handleClone
	motor.C0 = CFrame.fromMatrix(
		Vector3.new(0, -1.02, -0.15),
		Vector3.new(-1, 0, 0),
		Vector3.new(0, 0, -1),
		Vector3.new(0, -1, 0)
	)
	motor.C1 = CFrame.new(0, -0.18, -0.52)
	motor.Parent = vmRightArm

	vmWeaponModel = weaponClone
end

local function cleanup()
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
	clearViewModelWeapon()

	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)

	if viewModel then
		viewModel:Destroy()
		viewModel = nil
	end

	vmRoot, vmTorso, vmHead, vmRightArm, vmLeftArm = nil, nil, nil, nil, nil
	vmRootJoint, vmRightShoulder, vmLeftShoulder, vmNeck = nil, nil, nil, nil
end

local function init()
	cleanup()

	local strayWorldVM = Workspace:FindFirstChild(VIEWMODEL_TEMPLATE_NAME)
	if strayWorldVM and strayWorldVM:IsA("Model") then
		strayWorldVM:Destroy()
	end

	local template = ReplicatedStorage:FindFirstChild(VIEWMODEL_TEMPLATE_NAME)
	if not (template and template:IsA("Model")) then
		warn("[ViewModelController] Модель 'ViewModel' не найдена в ReplicatedStorage!")
		return
	end

	local vm = template:Clone()
	vm.Name = "LocalHellmetViewModel"

	for _, oldHum in ipairs(vm:GetChildren()) do
		if oldHum:IsA("Humanoid") then
			oldHum:Destroy()
		end
	end

	local root = vm:FindFirstChild("HumanoidRootPart") or vm:FindFirstChild("Torso") or vm.PrimaryPart
	local torso = vm:FindFirstChild("Torso")
	local head = vm:FindFirstChild("Head")
	local rArm = vm:FindFirstChild("Right Arm")
	local lArm = vm:FindFirstChild("Left Arm")

	if not (root and root:IsA("BasePart")
		and torso and torso:IsA("BasePart")
		and rArm and rArm:IsA("BasePart")
		and lArm and lArm:IsA("BasePart")) then
		warn("[ViewModelController] В ViewModel отсутствуют базовые парты R6 (HumanoidRootPart/Torso/Arms)!")
		vm:Destroy()
		return
	end

	for _, desc in ipairs(vm:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.CanCollide = false
			desc.CanTouch = false
			desc.CanQuery = false
			desc.Massless = true
			desc.CastShadow = false
			desc.Anchored = (desc == root)
		end
	end

	root.Transparency = 1
	torso.Transparency = 1
	rArm.Transparency = 0
	lArm.Transparency = 0
	if head and head:IsA("BasePart") then
		head.Transparency = VM_HEAD_TRANSPARENCY
	end

	vm.PrimaryPart = root
	vm.Parent = camera

	viewModel = vm
	vmRoot = root
	vmTorso = torso
	vmHead = if head and head:IsA("BasePart") then head else nil
	vmRightArm = rArm
	vmLeftArm = lArm
	vmRootJoint = root:FindFirstChild("RootJoint") :: Motor6D?
	vmRightShoulder = torso:FindFirstChild("Right Shoulder") :: Motor6D?
	vmLeftShoulder = torso:FindFirstChild("Left Shoulder") :: Motor6D?
	vmNeck = torso:FindFirstChild("Neck") :: Motor6D?

	syncAppearanceFromCharacter()

	table.insert(connections, character.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Tool") then
			currentWorldTool = child
			attachWeaponToViewModel(child)
		elseif child:IsA("Shirt") or child:IsA("BodyColors") then
			syncAppearanceFromCharacter()
		end
	end))

	table.insert(connections, character.ChildRemoved:Connect(function(child: Instance)
		if child == currentWorldTool then
				currentWorldTool = character:FindFirstChildOfClass("Tool")
			attachWeaponToViewModel(currentWorldTool)
		elseif child:IsA("Shirt") or child:IsA("BodyColors") then
			syncAppearanceFromCharacter()
		end
	end))
	currentWorldTool = character:FindFirstChildOfClass("Tool")
	if currentWorldTool then
		attachWeaponToViewModel(currentWorldTool)
	end
	local charRootJoint = hrp:FindFirstChild("RootJoint") :: Motor6D?
	-- ViewModel привязан напрямую к телу персонажа (Last + 1, сразу после обновления суставов)
	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Last.Value + 1, function()
		if not viewModel or not vmRoot or not character.Parent then
			return
		end
		local inCutscene = player:GetAttribute("InCutscene") == true
		if inCutscene then
			for _, desc in ipairs(viewModel:GetDescendants()) do
				if desc:IsA("BasePart") then
					desc.LocalTransparencyModifier = 1
				end
			end
			return
		else
			for _, desc in ipairs(viewModel:GetDescendants()) do
				if desc:IsA("BasePart") then
					desc.LocalTransparencyModifier = 0
				end
			end
		end
		hideLocalWorldUpperBody()
		-- Привязываем корень ViewModel строго к мировому телу (hrp + RootJoint),
		-- чтобы положение камеры никак не влияло на позицию рук и головы
		vmRoot.CFrame = hrp.CFrame
		if vmRootJoint and charRootJoint then
			vmRootJoint.C0 = charRootJoint.C0
			vmRootJoint.Transform = charRootJoint.Transform
		end
		if vmRightShoulder then
			vmRightShoulder.C0 = charRightShoulder.C0
			vmRightShoulder.Transform = charRightShoulder.Transform
		end
		if vmLeftShoulder then
			vmLeftShoulder.C0 = charLeftShoulder.C0
			vmLeftShoulder.Transform = charLeftShoulder.Transform
		end
		if vmNeck then
			vmNeck.C0 = charNeck.C0
			vmNeck.Transform = charNeck.Transform
		end
	end)
end
humanoid.Died:Connect(cleanup)
script.Destroying:Connect(cleanup)
init()