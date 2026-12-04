--!strict
-- ServerInteractionEngine: единый серверный обработчик взаимодействий, оружия, сидений/катсцен и протокола QPC.
-- Расположение: ServerScriptService > ServerInteractionEngine

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")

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
local MELEE_TAP_TIME = 0.16
local MELEE_FULL_CHARGE_TIME = 0.65

local MELEE_STATS = Config.Melee.Fists

type WeaponState = {
	Ammo: number, SpareMagazines: number, LastShot: number,
	ReloadDoneAt: number?, ReloadCharacter: Model?, Owner: Player, Revision: number, LastSequence: number,
}
type SceneState = { Token: string, Character: Model, WalkSpeed: number, StartedAt: number }
local activeScenes: { [Player]: SceneState } = {}
local meleeCharges: { [Player]: { StartedAt: number, Tool: Tool } } = {}
local remoteBudgets: { [Player]: { StartedAt: number, Count: number } } = {}

local lastInteract: { [Player]: number } = {}
local lastMeleeAttack: { [Player]: number } = {}
local lastGesture: { [Player]: number } = {}
local activeSeats: { [Player]: Seat } = {}
local lockedInCutscene: { [Player]: boolean } = {}
local weaponStates: { [Tool]: WeaponState } = setmetatable({}, { __mode = "k" }) :: any

---------------------------------------------------------------- helpers

local function isA(value: any, className: string): boolean
	return typeof(value) == "Instance" and value:IsA(className)
end

local function isFiniteVector(v: any): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < math.huge and math.abs(v.Y) < math.huge and math.abs(v.Z) < math.huge
		and v.Magnitude < math.huge
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function withinRange(root: BasePart, position: Vector3, maxDistSq: number): boolean
	local d = root.Position - position
	return d:Dot(d) <= maxDistSq
end

local function aliveAndUnlocked(player: Player): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0 and not lockedInCutscene[player] and activeScenes[player] == nil
		and player:GetAttribute("CanMove") ~= false
		and character ~= nil and character:GetAttribute("CanMove") ~= false
end

local function targetHumanoid(hit: Instance): Humanoid?
	local current: Instance? = hit
	while current and current ~= Workspace do
		if current:IsA("Model") then
			local humanoid = current:FindFirstChildOfClass("Humanoid")
			if humanoid then return humanoid end
		end
		current = current.Parent
	end
	return nil
end

local function combatParams(character: Model): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	local filter: { Instance } = { character }
	local effects = Workspace:FindFirstChild("BulletsFolder")
	if effects then table.insert(filter, effects) end
	params.FilterDescendantsInstances = filter
	return params
end

-- A nearby client origin is not enough: it must also be reachable from the
-- character without passing through cover. Never trust network-owned muzzle position alone.
local function validCombatOrigin(player: Player, origin: Vector3): boolean
	local character = player.Character
	local root = getRoot(player)
	if not character or not root or not withinRange(root, origin, SHOT_ORIGIN_TOLERANCE_SQ) then return false end
	local head = character:FindFirstChild("Head")
	local anchor = if head and head:IsA("BasePart") then head.Position else root.Position
	local delta = origin - anchor
	if delta.Magnitude < 0.001 then return true end
	return Workspace:Raycast(anchor, delta, combatParams(character)) == nil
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
local function ejectPlayerFromSeat(player: Player, savedSpeed: number?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?

	local seat = activeSeats[player]
	activeSeats[player] = nil

	-- A stale scene must never delete another occupant's SeatWeld or teleport
	-- a character that has already left this seat.
	if not seat or not humanoid or seat.Occupant ~= humanoid then return end

	if seat then
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end

	if humanoid then
		humanoid.Sit = false
		humanoid.WalkSpeed = savedSpeed or 10.5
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

local boundCharacters: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local function bindCharacterWeapons(character: Model)
	if boundCharacters[character] then return end
	boundCharacters[character] = true
	local owner = Players:GetPlayerFromCharacter(character)
	if owner then
		meleeCharges[owner] = nil
		lockedInCutscene[owner] = nil
		owner:SetAttribute("CanMove", true)
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Died:Connect(function()
			character:SetAttribute("IsBlocking", nil)
			if owner then meleeCharges[owner] = nil end
		end)
	end
	character.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Tool") then
			character:SetAttribute("IsBlocking", nil)
			attachWeaponToHand(character, child)
		end
	end)

	character.ChildRemoved:Connect(function(child: Instance)
		if child:IsA("Tool") then
			character:SetAttribute("IsBlocking", nil)
			local owner = Players:GetPlayerFromCharacter(character)
			if owner then meleeCharges[owner] = nil end
			if not character:FindFirstChildOfClass("Tool") then detachWeaponFromHand(character) end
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
	if not template or not template:IsA("Tool") then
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
	if activeScenes[player] or lockedInCutscene[player] then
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
	if isCutscene then
		activeScenes[player] = {
			Token = HttpService:GenerateGUID(false), Character = character :: Model,
			WalkSpeed = humanoid.WalkSpeed, StartedAt = os.clock(),
		}
	end

	if not canMove then
		lockedInCutscene[player] = true
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		player:SetAttribute("CanMove", false)
	end

	if isCutscene and playCutsceneEvent then
		playCutsceneEvent:FireClient(player, subject, seat, cutsceneId, canMove, activeScenes[player].Token)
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
	if not aliveAndUnlocked(player) then return end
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
	local character = player.Character :: Model
	local sight = Workspace:Raycast(root.Position, position - root.Position, combatParams(character))
	if sight and sight.Instance ~= subject and not sight.Instance:IsDescendantOf(subject) then return end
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
local function sendWeaponState(player: Player, tool: Tool, state: WeaponState, reloadAck: boolean?)
	state.Revision += 1
	interactEvent:FireClient(player, "CombatState", tool, {
		Ammo = state.Ammo, SpareMagazines = state.SpareMagazines,
		Reloading = state.ReloadDoneAt ~= nil, Revision = state.Revision, Ack = state.LastSequence, ReloadAck = reloadAck == true,
	})
end

local function getWeaponState(player: Player, tool: Tool, stats: Config.WeaponStats): WeaponState
	local state = weaponStates[tool]
	if not state then
		state = { Ammo = stats.MaxAmmo, SpareMagazines = stats.TotalMagazines - 1,
			LastShot = -math.huge, ReloadDoneAt = nil, Owner = player, Revision = 0, LastSequence = 0 }
		weaponStates[tool] = state
	elseif state.Owner ~= player then
		-- Preserve ammunition on transfer but reset the per-client request sequence.
		state.Owner = player
		state.LastSequence = 0
		state.ReloadDoneAt = nil
	end
	return state
end

local function onShoot(player: Player, origin: any, direction: any, sequence: any, expectedTool: any)
	local tool, stats = getEquippedWeapon(player)
	if not tool or not stats then return end
	if expectedTool ~= tool then return end
	local state = getWeaponState(player, tool, stats)
	if typeof(sequence) ~= "number" or sequence ~= sequence or sequence % 1 ~= 0
		or sequence <= state.LastSequence or sequence > 2147483647 then return end
	state.LastSequence = sequence
	if not aliveAndUnlocked(player) or not (isFiniteVector(origin) and isFiniteVector(direction))
		or direction.Magnitude < 0.001 or not validCombatOrigin(player, origin) then
		sendWeaponState(player, tool, state)
		return
	end
	local now = os.clock()
	if state.ReloadDoneAt or state.Ammo <= 0 or now - state.LastShot < stats.FireCooldown * 0.95 then
		sendWeaponState(player, tool, state)
		return
	end
	state.LastShot = now
	state.Ammo -= 1
	local character = player.Character :: Model
	local result = Workspace:Raycast(origin, direction.Unit * stats.Range, combatParams(character))
	local damaged = false
	if result then
		local humanoid = targetHumanoid(result.Instance)
		if humanoid and humanoid.Parent ~= character and humanoid.Health > 0 then
			-- Fists do not reduce bullet damage. Keep existing friendly-fire behavior.
			local healthBefore = humanoid.Health
			humanoid:TakeDamage(stats.Damage)
			damaged = humanoid.Health < healthBefore
		end
	end
	sendWeaponState(player, tool, state)
	if damaged then interactEvent:FireClient(player, "CombatHit", tool) end
	local effects = tool:FindFirstChild("ServerShotAccepted")
	if effects and effects:IsA("BindableEvent") then
		effects:Fire(if result then result.Position else nil)
	end
end

local function onReload(player: Player, expectedTool: any)
	local tool, stats = getEquippedWeapon(player)
	if not tool or not stats or expectedTool ~= tool then return end
	local state = getWeaponState(player, tool, stats)
	if aliveAndUnlocked(player) and not state.ReloadDoneAt and state.Ammo < stats.MaxAmmo
		and state.SpareMagazines > 0 then
		state.ReloadDoneAt = os.clock() + stats.ReloadTime
		state.ReloadCharacter = player.Character
	end
	sendWeaponState(player, tool, state, true)
end

local function onMeleeBlock(player: Player, blocking: any)
	local character = player.Character
	if not character then return end
	if blocking ~= true then
		character:SetAttribute("IsBlocking", nil)
		return
	end
	local tool = character:FindFirstChildOfClass("Tool")
	if not aliveAndUnlocked(player) or not tool or not isFistsTool(tool) then return end
	meleeCharges[player] = nil
	character:SetAttribute("IsBlocking", true)
end

local function onMeleeCharge(player: Player, begin: boolean)
	if not begin then meleeCharges[player] = nil; return end
	local character = player.Character
	local tool = character and character:FindFirstChildOfClass("Tool")
	if not aliveAndUnlocked(player) or not tool or not isFistsTool(tool) or meleeCharges[player] then return end
	character:SetAttribute("IsBlocking", nil)
	meleeCharges[player] = { StartedAt = os.clock(), Tool = tool }
end

local function onMeleeAttack(player: Player, origin: any, direction: any, rawCharge: any)
	local started = meleeCharges[player]
	meleeCharges[player] = nil
	if not aliveAndUnlocked(player) or not (isFiniteVector(origin) and isFiniteVector(direction))
		or direction.Magnitude < 0.001 or typeof(rawCharge) ~= "number"
		or rawCharge ~= rawCharge or math.abs(rawCharge) == math.huge then return end
	local character = player.Character :: Model
	local tool = character:FindFirstChildOfClass("Tool")
	if not tool or not isFistsTool(tool) then return end
	local head = character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") or (head.Position - origin).Magnitude > 1.5
		or not validCombatOrigin(player, origin) then return end
	local now = os.clock()
	local allowedCharge = 0
	if started and started.Tool == tool then
		allowedCharge = math.clamp((now - started.StartedAt - MELEE_TAP_TIME + 0.03)
			/ (MELEE_FULL_CHARGE_TIME - MELEE_TAP_TIME), 0, 1)
	end
	local charge = math.clamp(rawCharge, 0, allowedCharge)
	local cooldown = math.max(MELEE_STATS.Cooldown, if charge >= 0.35 then 0.52 else 0.36)
	if now < (lastMeleeAttack[player] or -math.huge) then return end
	lastMeleeAttack[player] = now + cooldown
	character:SetAttribute("IsBlocking", nil)
	local unitDir = direction.Unit
	local result = Workspace:Spherecast(head.Position, 0.48, unitDir * MELEE_STATS.Range, combatParams(character))
	if not result then return end
	local humanoid = targetHumanoid(result.Instance)
	if not humanoid or humanoid.Parent == character or humanoid.Health <= 0 then return end
	local target = humanoid.Parent
	local blocking = target and target:GetAttribute("IsBlocking") == true
	local baseDamage = MELEE_STATS.LightDamage + (MELEE_STATS.HeavyDamage - MELEE_STATS.LightDamage) * charge
	humanoid:TakeDamage(if blocking then baseDamage * MELEE_STATS.BlockDamageMultiplier else baseDamage)
	local targetRoot = target and target:FindFirstChild("HumanoidRootPart")
	if targetRoot and targetRoot:IsA("BasePart") and not targetRoot.Anchored then
		local push = MELEE_STATS.LightKnockback + (MELEE_STATS.HeavyKnockback - MELEE_STATS.LightKnockback) * charge
		if blocking then push *= 0.45 end
		-- Add a bounded impulse rather than erase the target's existing velocity.
		targetRoot:ApplyImpulse(Vector3.new(unitDir.X, 0.22, unitDir.Z).Unit * push * targetRoot.AssemblyMass)
	end
end

-- Reload completion is server-timed, including while a tool is in Backpack.
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	for tool, state in pairs(weaponStates) do
		if state.ReloadDoneAt and now >= state.ReloadDoneAt then
			state.ReloadDoneAt = nil
			local owner = state.Owner
			local character = owner.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local backpack = owner:FindFirstChildOfClass("Backpack")
			if humanoid and humanoid.Health > 0 and state.ReloadCharacter == character and (tool.Parent == character or (backpack and tool:IsDescendantOf(backpack))) then
				local stats = Config.Weapons[tool:GetAttribute("WeaponId") or tool.Name]
				if stats and state.SpareMagazines > 0 then
					state.SpareMagazines -= 1
					state.Ammo = stats.MaxAmmo
				end
			end
			state.ReloadCharacter = nil
			if owner.Parent == Players then sendWeaponState(owner, tool, state) end
		end
	end
end)
---------------------------------------------------------------- cutscene finish handler
local function finishScene(player: Player)
	local scene = activeScenes[player]
	if not scene then return end
	activeScenes[player] = nil
	lockedInCutscene[player] = nil
	player:SetAttribute("CanMove", true)
	if player.Character == scene.Character then
		ejectPlayerFromSeat(player, scene.WalkSpeed)
	else
		activeSeats[player] = nil
	end
end
if playCutsceneEvent then
	playCutsceneEvent.OnServerEvent:Connect(function(player: Player, action: any, token: any)
		local scene = activeScenes[player]
		if action == "CutsceneFinished" and scene and token == scene.Token then finishScene(player) end
	end)
end
RunService.Heartbeat:Connect(function()
	for player, scene in pairs(activeScenes) do
		local humanoid = scene.Character:FindFirstChildOfClass("Humanoid")
		if player.Character ~= scene.Character or not humanoid or humanoid.Health <= 0
			or os.clock() - scene.StartedAt > 180 then finishScene(player) end
	end
end)
---------------------------------------------------------------- QPC gesture comms relay
if gestureCommEvent then
	gestureCommEvent.OnServerEvent:Connect(function(player: Player, gestureId: any, targetPos: any, targetUnit: any)
		if not aliveAndUnlocked(player) or typeof(gestureId) ~= "string" then
			return
		end
		local gestureData = Config.GetQPCGesture(gestureId)
		if not gestureData then
			return
		end
		local now = os.clock()
		if now - (lastGesture[player] or -math.huge) < Config.QPC.Cooldown then
			return
		end
		lastGesture[player] = now
		local validPos: Vector3? = if isFiniteVector(targetPos) then targetPos else nil
		local root = getRoot(player)
		if not root then return end
		if validPos and not withinRange(root, validPos, (Config.QPC.TargetRayDistance + Config.ShotOriginTolerance) ^ 2) then return end
		if gestureData.RequiresTargetPos and not validPos then return end
		local validTargetUnit: Model? = nil
		local targetUnitName: string? = nil
		if gestureData.CanTargetUnit and isA(targetUnit, "Model") and (targetUnit :: Instance):IsDescendantOf(Workspace) then
			local model = targetUnit :: Model
			local targetRoot = model:FindFirstChild("HumanoidRootPart")
			if model:FindFirstChildOfClass("Humanoid") and targetRoot and targetRoot:IsA("BasePart")
				and withinRange(root, targetRoot.Position, Config.QPC.MaxBroadcastDistance ^ 2) then
				validTargetUnit = model
				local hum = model:FindFirstChildOfClass("Humanoid")
				targetUnitName = if hum and hum.DisplayName ~= "" then hum.DisplayName else model.Name
			end
		end
		local callsign = tostring(player:GetAttribute("SelectedCallsign") or player.Name)
		local prefix = if targetUnitName then ("[" .. targetUnitName .. "] ") else ""
		local senderCharacter = player.Character
		local filteredOk, filtered = pcall(function(): string
			local result = TextService:FilterStringAsync(prefix .. gestureData.Phrase, player.UserId)
			return result:GetNonChatStringForBroadcastAsync()
		end)
		-- Fail closed: never substitute the unfiltered string after a service error.
		if not filteredOk or typeof(filtered) ~= "string" or player.Character ~= senderCharacter
			or not aliveAndUnlocked(player) then return end
		for _, recipient in ipairs(Players:GetPlayers()) do
			local recipientRoot = getRoot(recipient)
			if recipientRoot and withinRange(root, recipientRoot.Position, Config.QPC.MaxBroadcastDistance ^ 2) then
				gestureCommEvent:FireClient(recipient, player, callsign, gestureData.Id, validPos, nil, filtered)
			end
		end
		if qpcServerRelay then
			qpcServerRelay:Fire(player, gestureData.Id, validPos, validTargetUnit)
		end
	end)
end
---------------------------------------------------------------- wiring
interactEvent.OnServerEvent:Connect(function(player: Player, action: any, ...: any)
	local now = os.clock()
	local budget = remoteBudgets[player]
	if not budget or now - budget.StartedAt >= 1 then
		budget = { StartedAt = now, Count = 0 }
		remoteBudgets[player] = budget
	end
	budget.Count += 1
	if budget.Count > 90 then return end
	if action == "WeaponSync" then
		local tool, stats = getEquippedWeapon(player)
		if tool and stats then sendWeaponState(player, tool, getWeaponState(player, tool, stats)) end
	elseif action == "MeleeChargeStart" then
		onMeleeCharge(player, true)
	elseif action == "MeleeChargeCancel" then
		onMeleeCharge(player, false)
	elseif action == "WeaponShoot" then
		onShoot(player, ...)
	elseif action == "WeaponReload" then
		onReload(player, ...)
	elseif action == "MeleeAttack" then
		onMeleeAttack(player, ...)
	elseif action == "MeleeBlock" then
		onMeleeBlock(player, ...)
	else
		onInteract(player, action, ...)
	end
end)
local boundPlayers: { [Player]: boolean } = {}
local function onPlayerAdded(player: Player)
	if boundPlayers[player] then return end
	boundPlayers[player] = true
	player.CharacterAdded:Connect(bindCharacterWeapons)
	if player.Character then bindCharacterWeapons(player.Character) end
end
Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do onPlayerAdded(player) end
Players.PlayerRemoving:Connect(function(player: Player)
	boundPlayers[player] = nil
	remoteBudgets[player] = nil
	meleeCharges[player] = nil
	activeScenes[player] = nil
	lastInteract[player] = nil
	lastMeleeAttack[player] = nil
	lastGesture[player] = nil
	activeSeats[player] = nil
	lockedInCutscene[player] = nil
end)
