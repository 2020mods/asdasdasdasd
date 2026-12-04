--!strict
-- GameplayController: основной цикл камеры, хват оружия, рукопашный бой, дотяг при взаимодействии
-- и двухфазная процедурная кинематика тактических жестов QPC (OPEN, Question, Point, Command) для R6.
-- Адаптировано под HELLMET-риг (анатомические пивоты плеч + компенсация наклона RootJoint).
-- Расположение: ReplicatedStorage > Modules > Client > GameplayController

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ClientModules = script.Parent
local Config = require(ClientModules.Parent:WaitForChild("Shared"):WaitForChild("Config"))
local CameraManager = require(ClientModules:WaitForChild("CameraManager"))
local HUDManager = require(ClientModules:WaitForChild("HUDManager"))

local interactEvent = ReplicatedStorage:WaitForChild("Events"):WaitForChild("InteractEvent") :: RemoteEvent
local _player = Players.LocalPlayer

local RENDER_STEP_NAME = "CameraUpdate"
local _INTERACT_ACTION = "DisableJumpAndInteract"
local BOB_SPEED = 5
local BOB_AMPLITUDE_Y = 0.15
local BOB_AMPLITUDE_X = 0.1
local CUSTOM_ANIM_GRACE = 0.15
local WALK_ANIM_ID = Config.CustomWalkAnimId

-- Доля вертикального угла (Pitch), которую отрабатывают руки поверх наклона корпуса (RootJoint = 0.28)
local ARM_LOCAL_PITCH_SHARE = 0.72
local MIN_ARM_PITCH = math.rad(-54)
local MAX_ARM_PITCH = math.rad(54)

-- Лёгкое сопровождение взгляда шеи (AimYaw) плечами в пределах мёртвой зоны
local ARM_NECK_YAW_FOLLOW = 0.22

-- Микродёргание правой руки при удержании пистолета одной рукой (1-3 пикселя)
local ONE_HAND_TWITCH_INTERVAL = 0.14
local ONE_HAND_TWITCH_ANGLE = math.rad(0.42)

-- Тайминги удара кулаком
local MELEE_PUNCH_OUT_TIME = 0.11
local MELEE_PUNCH_RETURN_TIME = 0.21
local MELEE_PUNCH_TOTAL = MELEE_PUNCH_OUT_TIME + MELEE_PUNCH_RETURN_TIME

-- Тактильные тайминги (плавный вес руки в экипировке)
local REACH_OUT_TIME = 0.20
local REACH_HOLD_TIME = 0.16
local REACH_RETURN_TIME = 0.26
local REACH_TOTAL_TIME = REACH_OUT_TIME + REACH_HOLD_TIME + REACH_RETURN_TIME

-- Длительность кивка вниз-вверх при выборе пункта 1 (Question)
local QUESTION_NOD_DURATION = 0.28

local GameplayController = {}

local activeCharacter: Model? = nil
local activeCamera: any = nil
local connections: { RBXScriptConnection } = {}
local currentTool: Tool? = nil
local animator: Animator? = nil
local animateScript: LocalScript? = nil

local lastCustomAnimTime = 0
local bobTick = 0
local currentPitch = 0

-- Состояние хвата, горизонтальной инерции, микродёргания руки и отдачи
local lastTorsoYaw = 0
local armSwayYaw = 0
local armSwayPitch = 0
local lastKickStamp = 0
local armRecoilPitch = 0
local armRecoilBack = 0
local aimGripAlpha = 0
local inspectAlpha = 0
local reloadAlpha = 0

-- Состояние рукопашного боя (кулаки)
local blockAlpha = 0
local chargeAlpha = 0
local lastMeleeStamp = 0
local meleePunchElapsed = 0
local meleePunchActive = false
local meleePunchIsLeft = false
local meleePunchPower = 0

local handTwitchTimer = 0
local handTwitchYaw = 0
local handTwitchPitch = 0

type ReachAnimState = {
	Active: boolean,
	Elapsed: number,
	UseLeftArm: boolean,
	TargetPitch: number,
	TargetYaw: number,
	SmoothAlpha: number,
	SmoothPress: number,
}

local reachState: ReachAnimState = {
	Active = false,
	Elapsed = 0,
	UseLeftArm = false,
	TargetPitch = 0,
	TargetYaw = 0,
	SmoothAlpha = 0,
	SmoothPress = 0,
}

-- Состояние двухфазной кинематики жестов QPC
type QPCAnimState = {
	PrepBlend: number,
	CurrentPrepKey: string,
	LastPrepStamp: number,
	QuestionNodElapsed: number,
	QuestionNodActive: boolean,
	ActionActive: boolean,
	ActionElapsed: number,
	LastStamp: number,
	Motion: string,
	TargetPos: Vector3?,
	StartedFromPrep: boolean,
	EntryLeftC0: CFrame,
}

local qpcState: QPCAnimState = {
	PrepBlend = 0,
	CurrentPrepKey = "",
	LastPrepStamp = 0,
	QuestionNodElapsed = 0,
	QuestionNodActive = false,
	ActionActive = false,
	ActionElapsed = 0,
	LastStamp = 0,
	Motion = "CmdCopy",
	TargetPos = nil,
	StartedFromPrep = false,
	EntryLeftC0 = CFrame.identity,
}

local function smoothStep(t: number): number
	local x = math.clamp(t, 0, 1)
	return x * x * (3 - 2 * x)
end

local function isFistsTool(tool: Tool?): boolean
	if not tool then
		return false
	end
	return tool:GetAttribute("WeaponId") == "Fists" or tool.Name == "Fists"
end

local function triggerHandReach(torso: BasePart, hitPart: BasePart, hasWeaponInRightHand: boolean)
	local localTarget = torso.CFrame:PointToObjectSpace(hitPart.Position)
	local horizontalDist = math.max(Vector2.new(localTarget.X, localTarget.Z).Magnitude, 0.35)

	local rawPitch = math.atan2(localTarget.Y - 0.35, horizontalDist)
	local clampedPitch = math.clamp(rawPitch, math.rad(-48), math.rad(50))

	local rawYaw = math.atan2(-localTarget.X, -localTarget.Z)
	local clampedYaw = math.clamp(rawYaw, math.rad(-24), math.rad(24))

	reachState.Active = true
	reachState.Elapsed = 0
	reachState.UseLeftArm = hasWeaponInRightHand
	reachState.TargetPitch = clampedPitch
	reachState.TargetYaw = clampedYaw
end

local function computeReachShoulderC0(
	isLeftArm: boolean,
	baseC0: CFrame,
	alpha: number,
	press: number,
	targetPitch: number,
	targetYaw: number
): CFrame
	if alpha <= 0.001 then
		return baseC0
	end

	local sideSign = if isLeftArm then -1 else 1
	local forwardAngle = math.rad(84 + press * 8) + targetPitch * 0.80
	local inwardAngle = math.rad(14 + press * 5) * sideSign + targetYaw * 0.40
	local wristRoll = math.rad(-15 - press * 8) * sideSign

	local reachPosOffset = Vector3.new(
		-0.06 * sideSign * alpha,
		0.02 * alpha,
		(-0.16 - 0.05 * press) * alpha
	)

	local targetC0 = CFrame.new(baseC0.Position + reachPosOffset)
		* CFrame.Angles(0, math.rad(90 * sideSign), 0)
		* CFrame.Angles(inwardAngle, wristRoll, forwardAngle * sideSign)

	return baseC0:Lerp(targetC0, alpha)
end

-- Вычисляет целевой CFrame левой руки для конкретной позы подготовки QPC
local function getQPCPrepPoseC0(originalLeftC0: CFrame, prepKey: string, nodAngle: number): CFrame
	-- 1. OPEN: меню открыто -> рука сразу поднята вверх в стойку внимания
	local raisedUpC0 = CFrame.new(originalLeftC0.Position + Vector3.new(-0.04, 0.14, -0.06))
		* CFrame.Angles(0, math.rad(-90), 0)
		* CFrame.Angles(math.rad(-8), math.rad(6), math.rad(-168))

	if prepKey == "QUESTION" then
		-- 2. QUESTION (1): рука остаётся наверху, но делает лёгкий кивок вниз и возвращается вверх
		return CFrame.new(originalLeftC0.Position + Vector3.new(-0.04, 0.14 - nodAngle * 0.12, -0.06 - nodAngle * 0.06))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(-8), math.rad(6), math.rad(-168) + nodAngle)

	elseif prepKey == "POINT" then
		-- 3. POINT (2): рука уходит влево (от себя в сторону)
		return CFrame.new(originalLeftC0.Position + Vector3.new(-0.18, 0.02, -0.06))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(-68), math.rad(14), math.rad(-86))

	elseif prepKey == "COMMAND" then
		-- 4. COMMAND (3): рука опускается наполовину и прижимается к торсу
		return CFrame.new(originalLeftC0.Position + Vector3.new(0.22, -0.08, -0.18))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(64), math.rad(-26), math.rad(-48))
	end

	return raisedUpC0
end

-- Расчёт CFrame левой руки для жестов QPC (Фаза 1: подготовка при открытии и выборе 1/2/3 -> Фаза 2: жест -> Фаза 3: возврат)
local function computeQPCLeftShoulderC0(
	torso: BasePart,
	originalLeftC0: CFrame,
	currentBaseLeftC0: CFrame,
	actualLeftC0: CFrame,
	cameraPitch: number,
	dt: number
): (CFrame, boolean)
	local char = activeCharacter
	if not char then
		return currentBaseLeftC0, false
	end

	local kin = Config.QPC.Kinematics
	local rawPrep = char:GetAttribute("QPCPrepRoot")
	local prepKey = if typeof(rawPrep) == "string" and rawPrep ~= "" then string.upper(rawPrep) else ""
	local isPrepping = (prepKey ~= "")

	local prepStamp = (char:GetAttribute("QPCPrepStamp") :: number?) or 0
	if prepStamp > qpcState.LastPrepStamp then
		qpcState.LastPrepStamp = prepStamp
		if prepKey == "QUESTION" then
			qpcState.QuestionNodActive = true
			qpcState.QuestionNodElapsed = 0
		else
			qpcState.QuestionNodActive = false
			qpcState.QuestionNodElapsed = 0
		end
	end

	local gestureStamp = (char:GetAttribute("GestureStamp") :: number?) or 0
	if gestureStamp > qpcState.LastStamp then
		qpcState.LastStamp = gestureStamp
		qpcState.ActionActive = true
		qpcState.ActionElapsed = 0
		qpcState.QuestionNodActive = false
		qpcState.Motion = tostring(char:GetAttribute("QPCMotion") or "CmdCopy")
		local rawTarget = char:GetAttribute("GestureTargetPos")
		qpcState.TargetPos = if typeof(rawTarget) == "Vector3" then rawTarget else nil
		qpcState.StartedFromPrep = (qpcState.PrepBlend > 0.25)
		qpcState.EntryLeftC0 = actualLeftC0
	end

	local raisedUpC0 = getQPCPrepPoseC0(originalLeftC0, "OPEN", 0)

	-- Обновляем кивок вниз-вверх для пункта 1 (Question)
	local nodAngle = 0
	if qpcState.QuestionNodActive then
		qpcState.QuestionNodElapsed += dt
		if qpcState.QuestionNodElapsed >= QUESTION_NOD_DURATION then
			qpcState.QuestionNodActive = false
			qpcState.QuestionNodElapsed = 0
		else
			local tNod = qpcState.QuestionNodElapsed / QUESTION_NOD_DURATION
			nodAngle = math.sin(tNod * math.pi) * math.rad(34)
		end
	end

	-- Фаза 1: меню открыто (OPEN / QUESTION / POINT / COMMAND)
	if isPrepping and not qpcState.ActionActive then
		qpcState.CurrentPrepKey = prepKey
		local riseSpeed = 1 / math.max(kin.Phase1Duration, 0.05)
		qpcState.PrepBlend = math.clamp(qpcState.PrepBlend + dt * riseSpeed, 0, 1)

		local targetPrepC0 = getQPCPrepPoseC0(originalLeftC0, prepKey, nodAngle)
		local poseLerpAlpha = math.clamp(dt * 16, 0, 1)
		local blendedFromCurrent = actualLeftC0:Lerp(targetPrepC0, poseLerpAlpha)
		local easedEntry = smoothStep(qpcState.PrepBlend)
		local resultC0 = currentBaseLeftC0:Lerp(blendedFromCurrent, easedEntry)
		return resultC0, (easedEntry > 0.005)
	end

	-- Если меню закрылось без активного финального жеста — плавно возвращаем руку
		if not qpcState.ActionActive then
		if qpcState.PrepBlend > 0.001 then
			local dropSpeed = 1 / math.max(kin.ReturnDuration, 0.05)
			qpcState.PrepBlend = math.clamp(qpcState.PrepBlend - dt * dropSpeed, 0, 1)
			local lastPrepC0 = getQPCPrepPoseC0(originalLeftC0, qpcState.CurrentPrepKey, 0)
			local eased = smoothStep(qpcState.PrepBlend)
			return currentBaseLeftC0:Lerp(lastPrepC0, eased), (eased > 0.005)
		end
		qpcState.CurrentPrepKey = ""
		return currentBaseLeftC0, false
	end
	-- Исполнение Фазы 2 -> Фазы 3 (возврат)
	qpcState.PrepBlend = 0
	qpcState.CurrentPrepKey = ""
	qpcState.ActionElapsed += dt
	local phase1Time = if qpcState.StartedFromPrep then 0 else kin.Phase1Duration
	local phase2Time = kin.Phase2Duration
	local returnTime = kin.ReturnDuration
	local totalTime = phase1Time + phase2Time + returnTime
	if qpcState.ActionElapsed >= totalTime then
		qpcState.ActionActive = false
		qpcState.ActionElapsed = 0
		return currentBaseLeftC0, false
	end
	local pitch = math.clamp(cameraPitch * ARM_LOCAL_PITCH_SHARE, MIN_ARM_PITCH, MAX_ARM_PITCH)
	local yaw = 0
	if qpcState.TargetPos then
		local localPos = torso.CFrame:PointToObjectSpace(qpcState.TargetPos)
		local horiz = math.max(Vector2.new(localPos.X, localPos.Z).Magnitude, 0.4)
		pitch = math.clamp(math.atan2(localPos.Y, horiz), math.rad(-42), math.rad(48))
		yaw = math.clamp(math.atan2(-localPos.X, -localPos.Z), math.rad(-32), math.rad(32))
	end
	local motion = qpcState.Motion
	local phase2C0 = raisedUpC0
	if motion == "PointExact" or motion == "PointEnemy" then
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(0.04, 0.02, -0.18))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(14) + yaw * 0.85, math.rad(8), math.rad(-88) - pitch)
	elseif motion == "PointArea" or motion == "ReportClear" then
		local tInPhase2 = math.clamp((qpcState.ActionElapsed - phase1Time) / math.max(phase2Time, 0.01), 0, 1)
		local sweepWave = math.sin(tInPhase2 * math.pi * 1.5)
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(0.03 + sweepWave * 0.08, 0.02, -0.16))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(sweepWave * 34) + yaw * 0.5, math.rad(-sweepWave * 10), math.rad(-84) - pitch * 0.5)
	elseif motion == "CmdExecute" then
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(0.05, -0.02, -0.20))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(18) + yaw * 0.6, math.rad(10), math.rad(-68) - pitch * 0.6)
	elseif motion == "CmdHold" or motion == "CmdNegative" then
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(0.14, 0.05, -0.18))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(46), math.rad(-18), math.rad(-96))
	elseif motion == "AskStatus" or motion == "AskReady" then
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(-0.06, 0.04, -0.14))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(-26), math.rad(-32), math.rad(-76))
	else
		-- CmdCopy / CmdSupply (подтверждение / отбой)
		phase2C0 = CFrame.new(originalLeftC0.Position + Vector3.new(0.18, 0.04, -0.16))
			* CFrame.Angles(0, math.rad(-90), 0)
			* CFrame.Angles(math.rad(54), math.rad(-22), math.rad(-82))
	end
	local elapsed = qpcState.ActionElapsed
	if phase1Time > 0 and elapsed <= phase1Time then
		local a = smoothStep(elapsed / phase1Time)
		return qpcState.EntryLeftC0:Lerp(raisedUpC0, a), true
	elseif elapsed <= phase1Time + phase2Time then
		local transitionDur = 0.16
		local t2 = elapsed - phase1Time
		local startPose = if qpcState.StartedFromPrep then qpcState.EntryLeftC0 else raisedUpC0
		local a = smoothStep(math.clamp(t2 / transitionDur, 0, 1))
		return startPose:Lerp(phase2C0, a), true
	else
		local tRet = elapsed - (phase1Time + phase2Time)
		local a = smoothStep(tRet / math.max(returnTime, 0.01))
		return phase2C0:Lerp(currentBaseLeftC0, a), true
	end
end
-- Расчёт боевой стойки, блока, замаха и ударов кулаками в R6 (с учётом пивота у ключицы)
local function computeFistsC0(
	originalRightC0: CFrame,
	originalLeftC0: CFrame,
	pitch: number,
	neckYaw: number,
	swayYaw: number,
	swayPitch: number,
	blkAlpha: number,
	chgAlpha: number,
	chargeArmIsLeft: boolean,
	punchAlpha: number,
	punchIsLeft: boolean,
	punchPower: number,
	walkBobOffset: Vector3
): (CFrame, CFrame)
	local clampedPitch = math.clamp(pitch * ARM_LOCAL_PITCH_SHARE, MIN_ARM_PITCH, MAX_ARM_PITCH)
	local baseElev = clampedPitch + swayPitch * 0.65
	local baseYaw = swayYaw * 0.65 + (neckYaw * ARM_NECK_YAW_FOLLOW)
	local rightCharge = if not chargeArmIsLeft then chgAlpha else 0
	local leftCharge = if chargeArmIsLeft then chgAlpha else 0
	local rightPunch = if not punchIsLeft then punchAlpha else 0
	local leftPunch = if punchIsLeft then punchAlpha else 0
	local rElev = math.rad(68)
		+ baseElev
		+ (math.rad(28) * blkAlpha)
	- (math.rad(26) * rightCharge)
		+ (math.rad(24 + 14 * punchPower) * rightPunch)
	local rInward = math.rad(18)
		+ baseYaw
		+ (math.rad(16) * blkAlpha)
	- (math.rad(14) * rightCharge)
		+ (math.rad(12) * rightPunch)
	local rRoll = math.rad(-12)
	- (math.rad(18) * blkAlpha)
		+ (math.rad(22) * rightCharge)
	- (math.rad(16) * rightPunch)
	local rOffset = Vector3.new(
		-0.06 - (0.12 * blkAlpha) + (0.10 * rightCharge) - (0.14 * rightPunch) + (walkBobOffset.X * 0.30),
		-0.14 + (0.18 * blkAlpha) - (0.05 * rightCharge) + (0.06 * rightPunch) + (walkBobOffset.Y * 0.30),
		-0.18 - (0.06 * blkAlpha) + (0.24 * rightCharge) - ((0.46 + 0.22 * punchPower) * rightPunch)
	)
	local rightTargetC0 = CFrame.new(originalRightC0.Position + rOffset)
		* CFrame.Angles(0, math.rad(90), 0)
		* CFrame.Angles(rInward, rRoll, rElev)
	local lElev = math.rad(72)
		+ baseElev
		+ (math.rad(26) * blkAlpha)
	- (math.rad(26) * leftCharge)
		+ (math.rad(24 + 14 * punchPower) * leftPunch)
	local lInward = math.rad(22)
	- baseYaw
		+ (math.rad(16) * blkAlpha)
	- (math.rad(14) * leftCharge)
		+ (math.rad(12) * leftPunch)
	local lRoll = math.rad(12)
		+ (math.rad(18) * blkAlpha)
	- (math.rad(22) * leftCharge)
		+ (math.rad(16) * leftPunch)
	local lOffset = Vector3.new(
		0.06 + (0.12 * blkAlpha) - (0.10 * leftCharge) + (0.14 * leftPunch) + (walkBobOffset.X * 0.30),
		-0.12 + (0.16 * blkAlpha) - (0.05 * leftCharge) + (0.06 * leftPunch) + (walkBobOffset.Y * 0.30),
		-0.24 - (0.05 * blkAlpha) + (0.24 * leftCharge) - ((0.46 + 0.22 * punchPower) * leftPunch)
	)
	local leftTargetC0 = CFrame.new(originalLeftC0.Position + lOffset)
		* CFrame.Angles(0, math.rad(-90), 0)
		* CFrame.Angles(lInward, lRoll, -lElev)
	return rightTargetC0, leftTargetC0
end
-- Расчёт хвата пистолета в R6 (с учётом пивота у ключицы и наклона RootJoint)
local function computePistolGripC0(
	originalRightC0: CFrame,
	originalLeftC0: CFrame,
	pitch: number,
	neckYaw: number,
	swayYaw: number,
	swayPitch: number,
	twitchYaw: number,
	twitchPitch: number,
	recoilPitch: number,
	recoilBack: number,
	aimAlpha: number,
	inspAlpha: number,
	relAlpha: number,
	walkBobOffset: Vector3
): (CFrame, CFrame)
	local clampedPitch = math.clamp(pitch * ARM_LOCAL_PITCH_SHARE, MIN_ARM_PITCH, MAX_ARM_PITCH)
	local swayMult = 1 - (0.50 * aimAlpha)
	local twitchMult = 1 - aimAlpha
	local totalElevation = clampedPitch
		+ (swayPitch * swayMult)
		+ (twitchPitch * twitchMult)
		+ recoilPitch
	- (math.rad(24) * relAlpha)
		+ (math.rad(10) * inspAlpha)
	local followYaw = neckYaw * ARM_NECK_YAW_FOLLOW
	local totalYaw = (swayYaw * swayMult) + (twitchYaw * twitchMult) + followYaw
	local centerShiftX = -0.18 - (0.26 * aimAlpha) + (walkBobOffset.X * 0.20)
	local heightShiftY = -0.10 + (0.05 * aimAlpha) + (walkBobOffset.Y * 0.20)
	local depthShiftZ = -0.14 + recoilBack - (0.05 * aimAlpha)
	local rightElevation = math.rad(78) + totalElevation
	local rightInward = math.rad(14) + (math.rad(14) * aimAlpha) + totalYaw + (math.rad(18) * inspAlpha)
	local rightRoll = math.rad(-6) - (math.rad(18) * aimAlpha) - (math.rad(35) * inspAlpha)
	local rightPos = originalRightC0.Position + Vector3.new(centerShiftX, heightShiftY, depthShiftZ)
	local rightTargetC0 = CFrame.new(rightPos)
		* CFrame.Angles(0, math.rad(90), 0)
		* CFrame.Angles(rightInward, rightRoll, rightElevation)
	local supportBlend = math.clamp(math.max(aimAlpha, relAlpha), 0, 1)
	local leftElevation = math.rad(78) + totalElevation - (math.rad(10) * relAlpha)
	local leftInward = math.rad(46) - totalYaw - (math.rad(8) * relAlpha)
	local leftRoll = math.rad(14) - (math.rad(10) * aimAlpha)
	local leftSupportPos = originalLeftC0.Position + Vector3.new(
		0.42 + (0.07 * aimAlpha) + (walkBobOffset.X * 0.20),
		heightShiftY - 0.02 + (0.05 * relAlpha),
		depthShiftZ - 0.05 + (0.08 * relAlpha)
	)
	local leftSupportC0 = CFrame.new(leftSupportPos)
		* CFrame.Angles(0, math.rad(-90), 0)
		* CFrame.Angles(leftInward, leftRoll, -leftElevation)
	local leftTargetC0 = originalLeftC0:Lerp(leftSupportC0, smoothStep(supportBlend))
	return rightTargetC0, leftTargetC0
end
local OVERRIDER_IDS = {
	["126051856978528"] = true,
	["116549300491052"] = true,
	["77087468825410"] = true,
	["86223547749403"] = true,
}
local function isCustomAnimationPlaying(): boolean
	if animator then
		for _, track in animator:GetPlayingAnimationTracks() do
			local priority = track.Priority
			if priority == Enum.AnimationPriority.Action
				or priority == Enum.AnimationPriority.Action2
				or priority == Enum.AnimationPriority.Action3
				or priority == Enum.AnimationPriority.Action4 then
				local animId = track.Animation and track.Animation.AnimationId or ""
				local numId = string.match(animId, "%d+")
				if not (numId and OVERRIDER_IDS[numId]) and not string.find(animId, WALK_ANIM_ID, 1, true) then
					lastCustomAnimTime = os.clock()
					return true
				end
			end
		end
	end
	return os.clock() - lastCustomAnimTime < CUSTOM_ANIM_GRACE
end
local function setAnimateEnabled(enabled: boolean)
	if animateScript and animateScript.Parent and animateScript.Enabled ~= enabled then
		animateScript.Enabled = enabled
	end
end
local function tryInteract()
	if not activeCamera or not activeCharacter then return end
	if activeCharacter:GetAttribute("PointShooting") == true then return end
	if activeCharacter:GetAttribute("MeleeBlocking") == true then return end
	local localPlayer = Players.LocalPlayer
	if localPlayer and localPlayer:GetAttribute("GestureMenuOpen") == true then return end
	local torso = activeCharacter:FindFirstChild("Torso") :: BasePart?
	if not torso then return end
	local target, hitPart = activeCamera:CheckInteractionTarget()
	if target and hitPart and interactEvent then
		local hasWeaponInRight = currentTool ~= nil and not isFistsTool(currentTool)
		triggerHandReach(torso, hitPart, hasWeaponInRight)
		interactEvent:FireServer(target, hitPart)
	end
end
function GameplayController.PerformInteraction()
	tryInteract()
end
local initializationGeneration = 0

function GameplayController.Init(character: Model, cameraController: any, _hudManagerModule: any)
	GameplayController.Shutdown()
	local generation = initializationGeneration
	activeCharacter = character
	activeCamera = cameraController
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local hrp = character:WaitForChild("HumanoidRootPart") :: BasePart
	local torso = character:WaitForChild("Torso") :: BasePart
	local rightShoulder = torso:WaitForChild("Right Shoulder") :: Motor6D
	local leftShoulder = torso:WaitForChild("Left Shoulder") :: Motor6D
	local neck = torso:WaitForChild("Neck") :: Motor6D
	-- Ждём применения анатомических пивотов плеч от HelmetRigSetup, если он ещё не успел отработать
	if character:GetAttribute("HellmetRigReady") ~= true then
		local deadline = os.clock() + 2
		while character.Parent and character:GetAttribute("HellmetRigReady") ~= true and os.clock() < deadline do
			task.wait(0.05)
		end
	end
	if generation ~= initializationGeneration or activeCharacter ~= character or not character.Parent then return end
	local savedRightC0 = rightShoulder:GetAttribute("HellmetBaseC0")
	local originalRightShoulderC0 = if typeof(savedRightC0) == "CFrame" then savedRightC0 else rightShoulder.C0
	local savedLeftC0 = leftShoulder:GetAttribute("HellmetBaseC0")
	local originalLeftShoulderC0 = if typeof(savedLeftC0) == "CFrame" then savedLeftC0 else leftShoulder.C0
	local savedNeckC0 = neck:GetAttribute("HellmetBaseC0")
	local originalNeckC0 = if typeof(savedNeckC0) == "CFrame" then savedNeckC0 else neck.C0
	animator = humanoid:FindFirstChildOfClass("Animator")
	animateScript = character:FindFirstChild("Animate") :: LocalScript?
	currentTool = character:FindFirstChildOfClass("Tool")
	reachState.Active = false
	reachState.Elapsed = 0
	reachState.SmoothAlpha = 0
	reachState.SmoothPress = 0
	qpcState.PrepBlend = 0
	qpcState.CurrentPrepKey = ""
	qpcState.LastPrepStamp = 0
	qpcState.QuestionNodElapsed = 0
	qpcState.QuestionNodActive = false
	qpcState.ActionActive = false
	qpcState.ActionElapsed = 0
	qpcState.LastStamp = 0
	qpcState.StartedFromPrep = false
	qpcState.EntryLeftC0 = originalLeftShoulderC0
	lastCustomAnimTime = 0
	bobTick = 0
	currentPitch = 0
	local _, initYaw, _ = torso.CFrame:ToOrientation()
	lastTorsoYaw = initYaw
	armSwayYaw = 0
	armSwayPitch = 0
	lastKickStamp = 0
	armRecoilPitch = 0
	armRecoilBack = 0
	aimGripAlpha = 0
	inspectAlpha = 0
	reloadAlpha = 0
	blockAlpha = 0
	chargeAlpha = 0
	lastMeleeStamp = 0
	meleePunchElapsed = 0
	meleePunchActive = false
	meleePunchIsLeft = false
	meleePunchPower = 0
	handTwitchTimer = 0
	handTwitchYaw = 0
	handTwitchPitch = 0
	table.insert(connections, character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			currentTool = child
			if reachState.Active and not reachState.UseLeftArm and not isFistsTool(child) then
				reachState.UseLeftArm = true
			end
		end
	end))
	table.insert(connections, character.ChildRemoved:Connect(function(child)
		if child == currentTool then
			currentTool = character:FindFirstChildOfClass("Tool")
		end
	end))
	table.insert(connections, humanoid.ChildAdded:Connect(function(child)
		if child:IsA("Animator") then
			animator = child
		end
	end))
	local desiredRightC0 = originalRightShoulderC0
	local desiredLeftC0 = originalLeftShoulderC0
	local isQPCLeftArmActive = false
	local function step(dt: number)
		if not activeCharacter or not activeCharacter.Parent then return end
		local velocity = hrp.AssemblyLinearVelocity
		if velocity ~= velocity then velocity = Vector3.zero end
		local isMoving = Vector2.new(velocity.X, velocity.Z).Magnitude > 0.5 and humanoid.MoveDirection.Magnitude > 0
		local bobOffset = Vector3.zero
		if isMoving then
			bobTick += dt * BOB_SPEED
			bobOffset = Vector3.new(math.sin(bobTick * 0.5) * BOB_AMPLITUDE_X, (math.cos(bobTick) ^ 2) * -BOB_AMPLITUDE_Y, 0)
		elseif bobTick > 0 then
			bobTick = math.max(0, math.fmod(bobTick, math.pi * 2) - dt * 3)
		end
		local prevPitch = currentPitch
		local _, camPitch, targetInstance, hitPart = activeCamera:Update(dt, bobOffset)
		local trackerPitch = activeCharacter:GetAttribute("AimPitch")
		local effectivePitch = if typeof(trackerPitch) == "number" then trackerPitch else camPitch
		currentPitch = effectivePitch
		local trackerYaw = activeCharacter:GetAttribute("AimYaw")
		local neckYaw = if typeof(trackerYaw) == "number" then trackerYaw else 0
		local isAiming = activeCharacter:GetAttribute("PointShooting") == true
		local isBlocking = activeCharacter:GetAttribute("MeleeBlocking") == true
		if isAiming or isBlocking then
			HUDManager.UpdateInteractionUI(nil, nil)
		else
			HUDManager.UpdateInteractionUI(targetInstance, hitPart)
		end
		-- Горизонтальная и вертикальная инерция рук при повороте камеры/торса
		local _, currentTorsoYaw, _ = torso.CFrame:ToOrientation()
		local deltaYaw = math.atan2(math.sin(currentTorsoYaw - lastTorsoYaw), math.cos(currentTorsoYaw - lastTorsoYaw))
		lastTorsoYaw = currentTorsoYaw
		local deltaPitch = currentPitch - prevPitch
		armSwayYaw = math.clamp(armSwayYaw - deltaYaw * 0.55, math.rad(-14), math.rad(14))
		armSwayPitch = math.clamp(armSwayPitch - deltaPitch * 0.35, math.rad(-10), math.rad(10))
		local swayDecay = math.clamp(dt * 12, 0, 1)
		armSwayYaw += (0 - armSwayYaw) * swayDecay
		armSwayPitch += (0 - armSwayPitch) * swayDecay
		local hasFists = isFistsTool(currentTool)
		if currentTool and not hasFists and not isAiming then
			handTwitchTimer += dt
			if handTwitchTimer >= ONE_HAND_TWITCH_INTERVAL then
				handTwitchTimer = 0
				handTwitchYaw = (math.random() - 0.5) * 2 * ONE_HAND_TWITCH_ANGLE
				handTwitchPitch = (math.random() - 0.5) * 2 * ONE_HAND_TWITCH_ANGLE
			end
		else
			handTwitchTimer = 0
			handTwitchYaw = 0
			handTwitchPitch = 0
		end
		activeCharacter:SetAttribute("HandTwitchYaw", if (isAiming or hasFists) then 0 else handTwitchYaw)
		activeCharacter:SetAttribute("HandTwitchPitch", if (isAiming or hasFists) then 0 else handTwitchPitch)
		-- Импульс отдачи и позы пистолета
		local kickStamp = (activeCharacter:GetAttribute("WeaponRecoilKick") :: number?) or 0
		if kickStamp > lastKickStamp then
			lastKickStamp = kickStamp
			local recoilMult = if isAiming then 0.65 else 1.15
			armRecoilPitch = math.clamp(armRecoilPitch + math.rad(7.5) * recoilMult, 0, math.rad(20))
			armRecoilBack = math.clamp(armRecoilBack + 0.09 * recoilMult, 0, 0.24)
		end
		local recoilDecay = math.clamp(dt * 16, 0, 1)
		armRecoilPitch += (0 - armRecoilPitch) * recoilDecay
		armRecoilBack += (0 - armRecoilBack) * recoilDecay
		local targetPoint = if isAiming then 1 else 0
		aimGripAlpha += (targetPoint - aimGripAlpha) * math.clamp(dt * 14, 0, 1)
		local targetInspect = if activeCharacter:GetAttribute("WeaponInspecting") == true then 1 else 0
		inspectAlpha += (targetInspect - inspectAlpha) * math.clamp(dt * 12, 0, 1)
		local targetReload = if activeCharacter:GetAttribute("WeaponReloading") == true then 1 else 0
		reloadAlpha += (targetReload - reloadAlpha) * math.clamp(dt * 10, 0, 1)
		-- Состояние блока, замаха и ударов кулаками
		local targetBlock = if hasFists and isBlocking then 1 else 0
		blockAlpha += (targetBlock - blockAlpha) * math.clamp(dt * 16, 0, 1)
		local rawCharge = if hasFists then ((activeCharacter:GetAttribute("MeleeCharge") :: number?) or 0) else 0
		chargeAlpha += (math.clamp(rawCharge, 0, 1) - chargeAlpha) * math.clamp(dt * 14, 0, 1)
		local meleeStamp = (activeCharacter:GetAttribute("MeleeSwingStamp") :: number?) or 0
		if meleeStamp > lastMeleeStamp then
			lastMeleeStamp = meleeStamp
			meleePunchActive = true
			meleePunchElapsed = 0
			meleePunchIsLeft = activeCharacter:GetAttribute("MeleeSwingArm") == "Left"
			meleePunchPower = math.clamp((activeCharacter:GetAttribute("MeleeSwingCharge") :: number?) or 0, 0, 1)
		end
		local punchAlpha = 0
		if meleePunchActive then
			meleePunchElapsed += dt
			if meleePunchElapsed <= MELEE_PUNCH_OUT_TIME then
				punchAlpha = smoothStep(meleePunchElapsed / MELEE_PUNCH_OUT_TIME)
			elseif meleePunchElapsed <= MELEE_PUNCH_TOTAL then
				local p = (meleePunchElapsed - MELEE_PUNCH_OUT_TIME) / MELEE_PUNCH_RETURN_TIME
				punchAlpha = 1 - smoothStep(p)
			else
				meleePunchActive = false
				meleePunchElapsed = 0
				punchAlpha = 0
			end
		end
		local isHelmetCam = activeCharacter:GetAttribute("HelmetCamActive") == true
		-- Вычисляем целевую фазу выноса и нажатия для взаимодействия (Space)
		local goalAlpha = 0
		local goalPress = 0
		if reachState.Active and not isAiming and not isBlocking then
			reachState.Elapsed += dt
			if reachState.Elapsed <= REACH_OUT_TIME then
				goalAlpha = smoothStep(reachState.Elapsed / REACH_OUT_TIME)
			elseif reachState.Elapsed <= REACH_OUT_TIME + REACH_HOLD_TIME then
				local p = (reachState.Elapsed - REACH_OUT_TIME) / REACH_HOLD_TIME
				goalAlpha = 1
				goalPress = math.sin(p * math.pi)
			elseif reachState.Elapsed <= REACH_TOTAL_TIME then
				local p = (reachState.Elapsed - REACH_OUT_TIME - REACH_HOLD_TIME) / REACH_RETURN_TIME
				goalAlpha = 1 - smoothStep(p)
			else
				reachState.Active = false
				reachState.Elapsed = 0
				goalAlpha = 0
			end
		else
			reachState.Active = false
			reachState.Elapsed = 0
		end
		local smoothFactor = 1 - math.exp(-18 * dt)
		reachState.SmoothAlpha += (goalAlpha - reachState.SmoothAlpha) * smoothFactor
		reachState.SmoothPress += (goalPress - reachState.SmoothPress) * smoothFactor
		local reachVisible = reachState.SmoothAlpha > 0.005
		if currentTool then
			setAnimateEnabled(false)
			if not isHelmetCam then
				neck.C0 = neck.C0:Lerp(originalNeckC0, math.clamp(dt * 15, 0, 1))
			end
			local targetRightC0: CFrame
			local targetLeftC0: CFrame
			if hasFists then
				local nextArmIsLeft = activeCharacter:GetAttribute("MeleeNextArm") == "Left"
				targetRightC0, targetLeftC0 = computeFistsC0(
					originalRightShoulderC0,
					originalLeftShoulderC0,
					currentPitch,
					neckYaw,
					armSwayYaw,
					armSwayPitch,
					blockAlpha,
					chargeAlpha,
					nextArmIsLeft,
					punchAlpha,
					meleePunchIsLeft,
					meleePunchPower,
					bobOffset
				)
			else
				targetRightC0, targetLeftC0 = computePistolGripC0(
					originalRightShoulderC0,
					originalLeftShoulderC0,
					currentPitch,
					neckYaw,
					armSwayYaw,
					armSwayPitch,
					handTwitchYaw,
					handTwitchPitch,
					armRecoilPitch,
					armRecoilBack,
					aimGripAlpha,
					inspectAlpha,
					reloadAlpha,
					bobOffset
				)
			end
			if reachVisible and not reachState.UseLeftArm then
				desiredRightC0 = computeReachShoulderC0(
					false,
					targetRightC0,
					reachState.SmoothAlpha,
					reachState.SmoothPress,
					reachState.TargetPitch,
					reachState.TargetYaw
				)
			elseif not isCustomAnimationPlaying() then
				desiredRightC0 = rightShoulder.C0:Lerp(targetRightC0, math.clamp(dt * 26, 0, 1))
			end
			local baseLeftForStep = leftShoulder.C0:Lerp(targetLeftC0, math.clamp(dt * 24, 0, 1))
			if reachVisible and reachState.UseLeftArm then
				baseLeftForStep = computeReachShoulderC0(
					true,
					targetLeftC0,
					reachState.SmoothAlpha,
					reachState.SmoothPress,
					reachState.TargetPitch,
					reachState.TargetYaw
				)
			end
			local qpcLeftC0, qpcActive = computeQPCLeftShoulderC0(
				torso,
				originalLeftShoulderC0,
				baseLeftForStep,
				leftShoulder.C0,
				currentPitch,
				dt
			)
			isQPCLeftArmActive = qpcActive
			if qpcActive or reachVisible or not isCustomAnimationPlaying() then
				desiredLeftC0 = qpcLeftC0
			end
			rightShoulder.C0 = desiredRightC0
			leftShoulder.C0 = desiredLeftC0
		else
			setAnimateEnabled(false)
			if not isHelmetCam then
				local clampedNeckPitch = math.clamp(-currentPitch, math.rad(-45), math.rad(45))
				local targetNeck = originalNeckC0 * CFrame.Angles(0, 0, clampedNeckPitch)
				neck.C0 = neck.C0:Lerp(targetNeck, math.clamp(dt * 18, 0, 1))
			end
			if reachVisible and not reachState.UseLeftArm then
				desiredRightC0 = computeReachShoulderC0(
					false,
					originalRightShoulderC0,
					reachState.SmoothAlpha,
					reachState.SmoothPress,
					reachState.TargetPitch,
					reachState.TargetYaw
				)
			elseif not isCustomAnimationPlaying() then
				desiredRightC0 = rightShoulder.C0:Lerp(originalRightShoulderC0, math.clamp(dt * 14, 0, 1))
			end
			local baseLeftForStep = leftShoulder.C0:Lerp(originalLeftShoulderC0, math.clamp(dt * 14, 0, 1))
			if reachVisible and reachState.UseLeftArm then
				baseLeftForStep = computeReachShoulderC0(
					true,
					originalLeftShoulderC0,
					reachState.SmoothAlpha,
					reachState.SmoothPress,
					reachState.TargetPitch,
					reachState.TargetYaw
				)
			end
			local qpcLeftC0, qpcActive = computeQPCLeftShoulderC0(
				torso,
				originalLeftShoulderC0,
				baseLeftForStep,
				leftShoulder.C0,
				currentPitch,
				dt
			)
			isQPCLeftArmActive = qpcActive
			if qpcActive or reachVisible or not isCustomAnimationPlaying() then
				desiredLeftC0 = qpcLeftC0
			end
			rightShoulder.C0 = desiredRightC0
			leftShoulder.C0 = desiredLeftC0
		end
	end
	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Camera.Value + 1, step)
	table.insert(connections, RunService.PreSimulation:Connect(function()
		if not activeCharacter or not activeCharacter.Parent then return end
		if currentTool or reachState.SmoothAlpha > 0.005 or isQPCLeftArmActive then
			rightShoulder.C0 = desiredRightC0
			leftShoulder.C0 = desiredLeftC0
		end
	end))
end
function GameplayController.Update(_deltaTime: number)
end
function GameplayController.Shutdown()
	initializationGeneration += 1
	RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
	for _, c in connections do c:Disconnect() end
	table.clear(connections)
	reachState.Active = false
	reachState.Elapsed = 0
	reachState.SmoothAlpha = 0
	reachState.SmoothPress = 0
	qpcState.PrepBlend = 0
	qpcState.CurrentPrepKey = ""
	qpcState.QuestionNodActive = false
	qpcState.ActionActive = false
	qpcState.ActionElapsed = 0
	qpcState.LastStamp = 0
	qpcState.StartedFromPrep = false
	activeCharacter = nil
	activeCamera = nil
	currentTool = nil
	animator = nil
	animateScript = nil
end
return GameplayController