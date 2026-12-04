--!strict
-- ServerInteractionEngine: единый серверный обработчик взаимодействий, оружия, сидений/катсцен и протокола QPC.
-- Расположение: ServerScriptService > ServerInteractionEngine

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("Config"))
local eventsFolder = ReplicatedStorage:WaitForChild("Events")
local interactEvent = eventsFolder:WaitForChild("InteractEvent") :: RemoteEvent

local serverEventsFolder = ServerStorage:WaitForChild("Events")
local interactionTriggered = serverEventsFolder:WaitForChild("InteractionTriggered") :: BindableEvent
local weaponsFolder = ServerStorage:WaitForChild("Weapons")

-- RemoteEvent для ретрансляции жестов QPC всем клиентам
local gestureCommEvent = eventsFolder:FindFirstChild("GestureComm") :: RemoteEvent?
if not gestureCommEvent then
	local created = Instance.new("RemoteEvent")
	created.Name = "GestureComm"
	created.Parent = eventsFolder
	gestureCommEvent = created
end

-- RemoteEvent для запуска универсальных катсцен на клиенте
local playCutsceneEvent = eventsFolder:FindFirstChild("PlayCutscene") :: RemoteEvent?
if not playCutsceneEvent then
	local createdCutscene = Instance.new("RemoteEvent")
	createdCutscene.Name = "PlayCutscene"
	createdCutscene.Parent = eventsFolder
	playCutsceneEvent = createdCutscene
end

-- BindableEvent для передачи проверенных сигналов QPC серверным ИИ-напарникам (UNIT-02 и др.)
local qpcServerRelay = serverEventsFolder:FindFirstChild("QPCCommandRelay") :: BindableEvent?
if not qpcServerRelay then
	local createdRelay = Instance.new("BindableEvent")
	createdRelay.Name = "QPCCommandRelay"
	createdRelay.Parent = serverEventsFolder
	qpcServerRelay = createdRelay
end

local MAX_DIST_SQ = Config.Interaction.ServerMaxDistance ^ 2
local INTERACT_COOLDOWN = Config.Interaction.ServerCooldown
local SHOT_ORIGIN_TOLERANCE_SQ = Config.ShotOriginTolerance ^ 2
local RELOAD_LATENCY_GRACE = 0.15

local MELEE_STATS = Config.Melee.Fists

type WeaponState = { Ammo: number, LastShot: number, ReloadDoneAt: number? }

local lastInteract: { [Player]: number } = {}
local lastMeleeAttack: { [Player]: number } = {}
local lastGesture: { [Player]: number } = {}
local activeSeats: { [Player]: Seat } = {}
local lockedInCutscene: { [Player]: boolean } = {}
local weaponStates: { [Tool]: WeaponState } = setmetatable({}, { __mode = "k" }) :: any

local shotParams = RaycastParams.new()
shotParams.FilterType = Enum.RaycastFilterType.Exclude

---------------------------------------------------------------- helpers

local function isA(value: any, className: string): boolean
	return typeof(value) == "Instance" and value:IsA(className)
end

local function isFiniteVector(v: any): boolean
	return typeof(v) == "Vector3" and v == v and v.Magnitude < math.huge
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function withinRange(root: BasePart, position: Vector3, maxDistSq: number): boolean
	local d = root.Position - position
	return d:Dot(d) <= maxDistSq
end

local function findInteractableModel(inst: Instance): Model?
	local current = inst.Parent
	while current and current ~= Workspace do
		if current:IsA("Model") and current:GetAttribute("Interactable") == true then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function isFistsTool(tool: Tool): boolean
	return tool:GetAttribute("WeaponId") == "Fists" or tool.Name == "Fists"
end

local function getSubjectAttribute(subject: Instance, hitPart: BasePart?, attrName: string): any
	local val = subject:GetAttribute(attrName)
	if val ~= nil then
		return val
	end
	if hitPart then
		return hitPart:GetAttribute(attrName)
	end
	return nil
end

-- Гарантированная высадка персонажа с сиденья с удалением SeatWeld
local function ejectPlayerFromSeat(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?

	local seat = activeSeats[player]
	activeSeats[player] = nil

	if not seat and humanoid and humanoid.SeatPart and humanoid.SeatPart:IsA("Seat") then
		seat = humanoid.SeatPart
	end

	if seat then
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end

	if humanoid then
		humanoid.Sit = false
		humanoid.WalkSpeed = 10
		humanoid.JumpPower = 0
	end

	if seat and hrp then
		local standPos = seat.Position + seat.CFrame.LookVector * 2.4 + Vector3.new(0, 1.8, 0)
		hrp.CFrame = CFrame.lookAt(standPos, standPos + seat.CFrame.LookVector)
	end
end

---------------------------------------------------------------- weapon rigging

local function resolveWeaponHandle(tool: Tool): BasePart?
	local handle = tool:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		return handle
	end
	local weaponMesh = tool:FindFirstChild("WeaponMesh")
	if weaponMesh and weaponMesh:IsA("BasePart") then
		return weaponMesh
	end
	return tool:FindFirstChildWhichIsA("BasePart")
end

local function attachWeaponToHand(character: Model, tool: Tool)
	if isFistsTool(tool) then
		return
	end

	local rightArm = character:FindFirstChild("Right Arm")
	local handle = resolveWeaponHandle(tool)
	if not (rightArm and rightArm:IsA("BasePart") and handle) then
		return
	end

	local defaultGrip = rightArm:FindFirstChild("RightGrip")
	if defaultGrip then
		defaultGrip:Destroy()
	end

	local oldMotor = rightArm:FindFirstChild("WeaponGripMotor")
	if oldMotor then
		oldMotor:Destroy()
	end

	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
			desc.CanCollide = false
			desc.Massless = true
		end
	end

	local motor = Instance.new("Motor6D")
	motor.Name = "WeaponGripMotor"
	motor.Part0 = rightArm
	motor.Part1 = handle
	motor.C0 = CFrame.fromMatrix(
		Vector3.new(0, -1.02, -0.15),
		Vector3.new(-1, 0, 0),
		Vector3.new(0, 0, -1),
		Vector3.new(0, -1, 0)
	)
	motor.C1 = CFrame.new(0, -0.18, -0.52)
	motor.Parent = rightArm
end

local function detachWeaponFromHand(character: Model)
	character:SetAttribute("IsBlocking", nil)
	local rightArm = character:FindFirstChild("Right Arm")
	if rightArm then
		local motor = rightArm:FindFirstChild("WeaponGripMotor")
		if motor then
			motor:Destroy()
		end
	end
end

local function bindCharacterWeapons(character: Model)
	character.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Tool") then
			attachWeaponToHand(character, child)
		end
	end)

	character.ChildRemoved:Connect(function(child: Instance)
		if child:IsA("Tool") and not character:FindFirstChildOfClass("Tool") then
			detachWeaponFromHand(character)
		end
	end)

	local existingTool = character:FindFirstChildOfClass("Tool")
	if existingTool then
		attachWeaponToHand(character, existingTool)
	end
end

---------------------------------------------------------------- interactions

local handlers: { [string]: (Player, Instance, BasePart?) -> () } = {}

handlers.Weapon = function(player, subject)
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then return end
	local weaponId = subject:GetAttribute("WeaponId")
	local template = typeof(weaponId) == "string" and weaponsFolder:FindFirstChild(weaponId)
	if not template then
		warn(string.format("ServerInteractionEngine: no weapon '%s' in ServerStorage.Weapons (from %s)", tostring(weaponId), subject:GetFullName()))
		return
	end
	subject:Destroy()
	local clone = template:Clone()
	for _, desc in ipairs(clone:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
			desc.CanCollide = false
			desc.Massless = true
		end
	end
	clone.Parent = backpack
end

handlers.TV = function(_, subject)
	subject:SetAttribute("IsOn", not subject:GetAttribute("IsOn"))
end

-- Универсальный обработчик сидений (читает Interactable, IsCutscene, CanMove, CutsceneId)
handlers.Seat = function(player, subject, hitPart)
	if lockedInCutscene[player] then
		return
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not hrp or humanoid.Health <= 0 then
		return
	end

	local seat: Seat? = nil
	if subject:IsA("Seat") then
		seat = subject
	elseif hitPart and hitPart:IsA("Seat") then
		seat = hitPart
	else
		seat = subject:FindFirstChildWhichIsA("Seat", true)
	end

	if not seat or seat.Occupant ~= nil then
		return
	end

	local isCutscene = getSubjectAttribute(subject, hitPart, "IsCutscene") == true
	local canMoveAttr = getSubjectAttribute(subject, hitPart, "CanMove")
	local canMove = if canMoveAttr == nil then true else (canMoveAttr == true)
	local cutsceneId = tostring(getSubjectAttribute(subject, hitPart, "CutsceneId") or "Default")

	-- Телепортируем игрока прямо на сиденье и сажаем
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.CFrame = seat.CFrame * CFrame.new(0, 1.35, 0)

	local wasDisabled = seat.Disabled
	seat.Disabled = false
	seat:Sit(humanoid)
	seat.Disabled = wasDisabled

	activeSeats[player] = seat

	if not canMove then
		lockedInCutscene[player] = true
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		player:SetAttribute("CanMove", false)
	end

	if isCutscene and playCutsceneEvent then
		playCutsceneEvent:FireClient(player, subject, seat, cutsceneId, canMove)
	end
end

handlers.DebugState = function(player, subject)
	local action = subject:GetAttribute("DebugAction")
	if typeof(action) ~= "string" then return end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

		if action == "NORMAL" or action == "STRESSED" or action == "PANIC" then
		player:SetAttribute("MentalState", action)
		if character then
			character:SetAttribute("MentalState", action)
		end
		if action == "NORMAL" and humanoid and humanoid.Health < humanoid.MaxHealth then
			humanoid.Health = humanoid.MaxHealth
		end
	elseif action == "HURT" then
		if humanoid and humanoid.Health > 0 then
			humanoid:TakeDamage(15)
		end
	elseif action == "DEAD" then
		if humanoid and humanoid.Health > 0 then
			humanoid.Health = 0
		end
	elseif action == "QUIET" or action == "AWARE" or action == "ALARM" then
		Workspace:SetAttribute("AlertState", action)
	end
end
local function onInteract(player: Player, target: any, hitPart: any)
	if not isA(target, "PVInstance") or not target:IsDescendantOf(Workspace) then return end
	local now = os.clock()
	if now - (lastInteract[player] or 0) < INTERACT_COOLDOWN then return end
	local subject: Instance = target
	if target:IsA("BasePart") then
		local owner = findInteractableModel(target)
		if owner then
			hitPart = target
			subject = owner
		end
	end
	if subject:GetAttribute("Interactable") ~= true then return end
	if not (isA(hitPart, "BasePart") and (hitPart == subject or hitPart:IsDescendantOf(subject))) then
		hitPart = nil
	end
	local root = getRoot(player)
	if not root then return end
	local position = if hitPart then (hitPart :: BasePart).Position else (subject :: PVInstance):GetPivot().Position
	if not withinRange(root, position, MAX_DIST_SQ) then return end
	lastInteract[player] = now
	local objectType = subject:GetAttribute("ObjectType")
	local handler = typeof(objectType) == "string" and handlers[objectType]
	if handler then
		handler(player, subject, hitPart)
	else
		interactionTriggered:Fire(subject, player, hitPart)
	end
end
---------------------------------------------------------------- firearms
local function getEquippedWeapon(player: Player): (Tool?, Config.WeaponStats?)
	local character = player.Character
	local tool = character and character:FindFirstChildOfClass("Tool")
	if not tool then return nil, nil end
	local stats = Config.Weapons[tool:GetAttribute("WeaponId") or tool.Name]
	return tool, stats
end
local function getWeaponState(tool: Tool, stats: Config.WeaponStats, now: number): WeaponState
	local state = weaponStates[tool]
	if not state then
		state = { Ammo = stats.MaxAmmo, LastShot = 0, ReloadDoneAt = nil }
		weaponStates[tool] = state
	end
	if state.ReloadDoneAt and now >= state.ReloadDoneAt then
		state.Ammo = stats.MaxAmmo
		state.ReloadDoneAt = nil
	end
	return state
end
local function onShoot(player: Player, origin: any, direction: any)
	if lockedInCutscene[player] then return end
	if not (isFiniteVector(origin) and isFiniteVector(direction)) or direction.Magnitude < 1e-3 then return end
	local tool, stats = getEquippedWeapon(player)
	if not tool or not stats then return end
	local root = getRoot(player)
	if not root or not withinRange(root, origin, SHOT_ORIGIN_TOLERANCE_SQ) then return end
	local now = os.clock()
	local state = getWeaponState(tool, stats, now)
	if state.ReloadDoneAt or state.Ammo <= 0 then return end
	if now - state.LastShot < stats.FireCooldown then return end
	state.LastShot = now
	state.Ammo -= 1
	shotParams.FilterDescendantsInstances = { player.Character :: Model }
	local result = Workspace:Raycast(origin, direction.Unit * stats.Range, shotParams)
	if not result then return end
	local model = result.Instance.Parent
	local humanoid = model and (model:FindFirstChildOfClass("Humanoid")
		or (model.Parent and model.Parent:FindFirstChildOfClass("Humanoid")))
	if humanoid and humanoid.Health > 0 then
		if model and model:GetAttribute("IsBlocking") == true then
			humanoid:TakeDamage(stats.Damage * MELEE_STATS.BlockDamageMultiplier)
		else
			humanoid:TakeDamage(stats.Damage)
		end
	end
end
local function onReload(player: Player)
	local tool, stats = getEquippedWeapon(player)
	if not tool or not stats then return end
	local now = os.clock()
	local state = getWeaponState(tool, stats, now)
	if state.ReloadDoneAt or state.Ammo >= stats.MaxAmmo then return end
	state.ReloadDoneAt = now + math.max(0, stats.ReloadTime - RELOAD_LATENCY_GRACE)
end
---------------------------------------------------------------- melee (fists)
local function onMeleeBlock(player: Player, isBlocking: any)
	if lockedInCutscene[player] then return end
	local character = player.Character
	local tool = character and character:FindFirstChildOfClass("Tool")
	if not character or not tool or not isFistsTool(tool) then
		return
	end
	character:SetAttribute("IsBlocking", if isBlocking == true then true else nil)
end
local function onMeleeAttack(player: Player, origin: any, direction: any, rawCharge: any)
	if lockedInCutscene[player] then return end
	if not (isFiniteVector(origin) and isFiniteVector(direction)) or direction.Magnitude < 1e-3 then
		return
	end
	local character = player.Character
	local tool = character and character:FindFirstChildOfClass("Tool")
	if not character or not tool or not isFistsTool(tool) then
		return
	end
	local root = getRoot(player)
	if not root or not withinRange(root, origin, SHOT_ORIGIN_TOLERANCE_SQ) then
		return
	end
	local now = os.clock()
	if now - (lastMeleeAttack[player] or 0) < MELEE_STATS.Cooldown then
		return
	end
	lastMeleeAttack[player] = now
	character:SetAttribute("IsBlocking", nil)
	local charge = if typeof(rawCharge) == "number" then math.clamp(rawCharge, 0, 1) else 0
	local unitDir = direction.Unit
	shotParams.FilterDescendantsInstances = { character }
	local result = Workspace:Spherecast(origin, 0.48, unitDir * MELEE_STATS.Range, shotParams)
	if not result then
		return
	end
	local hitInst = result.Instance
	local targetModel = hitInst.Parent
	local humanoid = targetModel and (targetModel:FindFirstChildOfClass("Humanoid")
		or (targetModel.Parent and targetModel.Parent:FindFirstChildOfClass("Humanoid")))
	if humanoid and humanoid.Health > 0 then
		local charModel = humanoid.Parent
		local isTargetBlocking = charModel and charModel:GetAttribute("IsBlocking") == true
		local baseDamage = MELEE_STATS.LightDamage + (MELEE_STATS.HeavyDamage - MELEE_STATS.LightDamage) * charge
		local finalDamage = if isTargetBlocking then baseDamage * MELEE_STATS.BlockDamageMultiplier else baseDamage
		humanoid:TakeDamage(finalDamage)
		local targetRoot = charModel and charModel:FindFirstChild("HumanoidRootPart") :: BasePart?
		if targetRoot and not targetRoot.Anchored then
			local pushForce = MELEE_STATS.LightKnockback + (MELEE_STATS.HeavyKnockback - MELEE_STATS.LightKnockback) * charge
			if isTargetBlocking then
				pushForce *= 0.45
			end
			local flatDir = Vector3.new(unitDir.X, 0.22, unitDir.Z).Unit
			targetRoot.AssemblyLinearVelocity = flatDir * pushForce
		end
	end
end
---------------------------------------------------------------- cutscene finish handler
if playCutsceneEvent then
	playCutsceneEvent.OnServerEvent:Connect(function(player: Player, action: any)
		if action == "CutsceneFinished" then
			lockedInCutscene[player] = nil
			player:SetAttribute("CanMove", true)
			ejectPlayerFromSeat(player)
		end
	end)
end
---------------------------------------------------------------- QPC gesture comms relay
if gestureCommEvent then
	gestureCommEvent.OnServerEvent:Connect(function(player: Player, gestureId: any, targetPos: any, targetUnit: any)
		if typeof(gestureId) ~= "string" then
			return
		end
		local gestureData = Config.GetQPCGesture(gestureId)
		if not gestureData then
			return
		end
		local now = os.clock()
		if now - (lastGesture[player] or 0) < Config.QPC.Cooldown then
			return
		end
		lastGesture[player] = now
		local validPos: Vector3? = if isFiniteVector(targetPos) then targetPos else nil
		local validTargetUnit: Model? = nil
		local targetUnitName: string? = nil
		if gestureData.CanTargetUnit and isA(targetUnit, "Model") and (targetUnit :: Instance):IsDescendantOf(Workspace) then
			local model = targetUnit :: Model
			if model:FindFirstChildOfClass("Humanoid") then
				validTargetUnit = model
				local hum = model:FindFirstChildOfClass("Humanoid")
				targetUnitName = if hum and hum.DisplayName ~= "" then hum.DisplayName else model.Name
			end
		end
		local callsign = tostring(player:GetAttribute("SelectedCallsign") or player.Name)
		gestureCommEvent:FireAllClients(player, callsign, gestureData.Id, validPos, targetUnitName)
		if qpcServerRelay then
			qpcServerRelay:Fire(player, gestureData.Id, validPos, validTargetUnit)
		end
	end)
end
---------------------------------------------------------------- wiring
interactEvent.OnServerEvent:Connect(function(player: Player, action: any, ...: any)
	if action == "WeaponShoot" then
		onShoot(player, ...)
	elseif action == "WeaponReload" then
		onReload(player)
	elseif action == "MeleeAttack" then
		onMeleeAttack(player, ...)
	elseif action == "MeleeBlock" then
		onMeleeBlock(player, ...)
	else
		onInteract(player, action, ...)
	end
end)
Players.PlayerAdded:Connect(function(player: Player)
	player.CharacterAdded:Connect(bindCharacterWeapons)
	if player.Character then
		bindCharacterWeapons(player.Character)
	end
end)
for _, player in ipairs(Players:GetPlayers()) do
	player.CharacterAdded:Connect(bindCharacterWeapons)
	if player.Character then
		bindCharacterWeapons(player.Character)
	end
end
Players.PlayerRemoving:Connect(function(player: Player)
	lastInteract[player] = nil
	lastMeleeAttack[player] = nil
	lastGesture[player] = nil
	activeSeats[player] = nil
	lockedInCutscene[player] = nil
end)