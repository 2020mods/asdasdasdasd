--!strict
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local player = Players.LocalPlayer

local MovementSystem = {}
MovementSystem.__index = MovementSystem

-- ============================================================================
-- ТАКТИЧЕСКИЕ НАСТРОЙКИ ПРОЕКТА (Slow Walk / Walk / Sprint)
-- ============================================================================
local SPEED_STEALTH = 5.5 -- Тихий шаг на LeftControl (Toggle Slow Walk, бесшумный)
local SPEED_WALK = 10.5 -- Базовый тактический шаг
local SPEED_RUN = 17.0 -- Спринт на LeftShift (удержание)

local SPEED_BACKWARD_MULT = 0.82 -- Движение спиной чуть медленнее
local SPEED_STRAFE_MULT = 0.90 -- Лёгкое замедление при стрейфе боком
local ACCEL_SMOOTHNESS = 18.0 -- Чёткий отклик для тактических выходов из-за угла

-- Радиус шума шагов в стадах (для будущей системы стелса и слуха ИИ)
local NOISE_STEALTH = 0
local NOISE_WALK = 18
local NOISE_RUN = 42

export type MovementState = "Stealth" | "Walk" | "Run"

export type MovementSystemInstance = {
	Character: Model,
	Humanoid: Humanoid,
	Animator: Animator,
	CurrentState: MovementState,
	SlowWalkToggled: boolean,
	Animations: { [MovementState]: AnimationTrack? },
	_connections: { RBXScriptConnection },
	_renderConn: RBXScriptConnection?,
	_targetSpeed: number,
	_currentSpeed: number,
	_footstepSound: Sound?,
	_savedSoundVolume: number,
	_savedSoundSpeed: number,
	_savedWalkSpeed: number,
	_destroyed: boolean,
	_updateAnimationPlayback: (self: MovementSystemInstance, horizontalSpeed: number) -> (),
	InitAnimations: (self: MovementSystemInstance, animIds: { Stealth: string, Walk: string, Run: string }) -> (),
	SetState: (self: MovementSystemInstance, newState: MovementState) -> (),
	Destroy: (self: MovementSystemInstance) -> (),
}

local function loadAnim(animator: Animator, assetId: string): AnimationTrack?
	if assetId == "" then
		return nil
	end

	local numericId = string.match(assetId, "%d+$")
	if not numericId then
		warn("MovementSystem: Некорректный ID анимации: '" .. tostring(assetId) .. "'")
		return nil
	end

	local anim = Instance.new("Animation")
	anim.AnimationId = "rbxassetid://" .. numericId

	local success, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)

	anim:Destroy()

	if success and track then
		track.Priority = Enum.AnimationPriority.Movement
		track.Looped = true
		return track
	else
		warn("MovementSystem: Не удалось загрузить анимацию: " .. assetId)
		return nil
	end
end

function MovementSystem.new(character: Model): MovementSystemInstance
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	local hrp = character:WaitForChild("HumanoidRootPart") :: BasePart
	local runningSound = hrp:FindFirstChild("Running") :: Sound?

	local self = setmetatable({
		Character = character,
		Humanoid = humanoid,
		Animator = animator,
		CurrentState = "Walk",
		SlowWalkToggled = false,
		Animations = {},
		_connections = {},
		_renderConn = nil,
		_targetSpeed = SPEED_WALK,
		_currentSpeed = SPEED_WALK,
		_footstepSound = runningSound,
		_savedSoundVolume = if runningSound then runningSound.Volume else 0,
		_savedSoundSpeed = if runningSound then runningSound.PlaybackSpeed else 1,
		_savedWalkSpeed = humanoid.WalkSpeed,
		_destroyed = false,
	}, MovementSystem) :: any

	humanoid.WalkSpeed = SPEED_WALK
	character:SetAttribute("MovementState", "Walk")
	character:SetAttribute("IsSprinting", false)
	character:SetAttribute("IsSlowWalking", false)
	character:SetAttribute("NoiseRadius", 0)

	local function movementLocked(): boolean
		return player:GetAttribute("CanMove") == false
			or character:GetAttribute("CanMove") == false
			or (player:GetAttribute("InCutscene") == true
				and player:GetAttribute("ActiveCutsceneCanMove") ~= true)
	end

	local function inputBlocked(): boolean
		return self._destroyed or humanoid.Health <= 0
			or movementLocked()
			or player:GetAttribute("UIOverlayOpen") == true
			or player:GetAttribute("InCutscene") == true
			or UserInputService:GetFocusedTextBox() ~= nil
	end

	local function sprintBlocked(): boolean
		return inputBlocked() or character:GetAttribute("PointShooting") == true
			or character:GetAttribute("MeleeBlocking") == true
	end

	local function cancelSprint()
		if self.CurrentState == "Run" then
			self:SetState(if self.SlowWalkToggled then "Stealth" else "Walk")
		end
	end

	for _, attribute in ipairs({ "UIOverlayOpen", "InCutscene", "CanMove" }) do
		table.insert(self._connections, player:GetAttributeChangedSignal(attribute):Connect(function()
			if inputBlocked() then
				cancelSprint()
			end
		end))
	end
	table.insert(self._connections, UserInputService.WindowFocusReleased:Connect(cancelSprint))
	table.insert(self._connections, humanoid.Died:Connect(function()
		self:Destroy()
	end))
	table.insert(self._connections, character.AncestryChanged:Connect(function(_: Instance, parent: Instance?)
		if not parent then
			self:Destroy()
		end
	end))

	-- Управление проекта:
	-- LeftControl = переключение тихого шага (Toggle Slow Walk)
	-- LeftShift = спринт при удержании (Hold Sprint)
	table.insert(self._connections, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or inputBlocked() then
			return
		end

		if input.KeyCode == Enum.KeyCode.LeftShift then
			if sprintBlocked() then
				return
			end
			-- При начале спринта сбрасываем режим тихого шага
			self.SlowWalkToggled = false
			self:SetState("Run")
		elseif input.KeyCode == Enum.KeyCode.LeftControl then
			if self.CurrentState == "Run" then
				self.SlowWalkToggled = true
				self:SetState("Stealth")
			else
				self.SlowWalkToggled = not self.SlowWalkToggled
				self:SetState(if self.SlowWalkToggled then "Stealth" else "Walk")
			end
		end
	end))

	table.insert(self._connections, UserInputService.InputEnded:Connect(function(input: InputObject, _gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.LeftShift and self.CurrentState == "Run" then
			self:SetState(if self.SlowWalkToggled then "Stealth" else "Walk")
		end
	end))

	-- Покадровый цикл скорости, направленного модификатора, звука шагов и анимации
	self._renderConn = RunService.RenderStepped:Connect(function(dt: number)
		if self._destroyed then
			return
		end
		if not self.Character.Parent or self.Humanoid.Health <= 0 then
			self:Destroy()
			return
		end

		-- Consume one-shot requests even when already walking; otherwise they
		-- would unexpectedly cancel a later sprint.
		local forceStop = self.Character:GetAttribute("ForceStopSprint") == true
		if forceStop then
			self.Character:SetAttribute("ForceStopSprint", nil)
		end
		if forceStop or sprintBlocked() then
			cancelSprint()
		end

		if movementLocked() then
			self._currentSpeed = 0
			self.Humanoid.WalkSpeed = 0
			self.Character:SetAttribute("NoiseRadius", 0)
			self:_updateAnimationPlayback(0)
			return
		end

		local moveDir = self.Humanoid.MoveDirection
		local isMoving = moveDir.Magnitude > 0.05

		-- Если зажат Shift, но персонаж стоит на месте — скорость остаётся базовой
		local effectiveTarget = self._targetSpeed
		if not isMoving and self.CurrentState == "Run" then
			effectiveTarget = SPEED_WALK
		end

		-- Учёт направления движения (вперёд быстрее, чем боком или спиной)
		if isMoving then
			local localMove = hrp.CFrame:VectorToObjectSpace(moveDir)
			if localMove.Z > 0.35 then
				-- Движение назад (спиной): спринт вперёд не работает при отступлении спиной
				effectiveTarget = math.min(effectiveTarget, SPEED_WALK) * SPEED_BACKWARD_MULT
			elseif math.abs(localMove.X) > 0.65 then
				effectiveTarget *= SPEED_STRAFE_MULT
			end
		end

		self._currentSpeed += (effectiveTarget - self._currentSpeed) * (1 - math.exp(-ACCEL_SMOOTHNESS * dt))
		self.Humanoid.WalkSpeed = self._currentSpeed

		local actualVelocity = Vector3.new(hrp.AssemblyLinearVelocity.X, 0, hrp.AssemblyLinearVelocity.Z).Magnitude
		local grounded = self.Humanoid.FloorMaterial ~= Enum.Material.Air
			and not self.Humanoid.Sit
		local actuallyMoving = actualVelocity > 0.6 and isMoving and grounded

		-- Расчёт текущего шума шагов и громкости звука ходьбы
		local currentNoise = 0
		if actuallyMoving then
			if self.CurrentState == "Stealth" then
				currentNoise = NOISE_STEALTH
			elseif self.CurrentState == "Run" then
				currentNoise = NOISE_RUN
			else
				currentNoise = NOISE_WALK
			end
		end
		self.Character:SetAttribute("NoiseRadius", currentNoise)

		-- Roblox's Running sound can appear after this controller is created.
		if not self._footstepSound or not self._footstepSound.Parent then
			local sound = hrp:FindFirstChild("Running")
			if sound and sound:IsA("Sound") then
				self._footstepSound = sound
				self._savedSoundVolume = sound.Volume
				self._savedSoundSpeed = sound.PlaybackSpeed
			end
		end
		if self._footstepSound and self._footstepSound.Parent then
			if self.CurrentState == "Stealth" then
				self._footstepSound.Volume = 0 -- Полная тишина при Slow Walk
			elseif self.CurrentState == "Run" then
				self._footstepSound.Volume = 0.65
				self._footstepSound.PlaybackSpeed = 1.35
			else
				self._footstepSound.Volume = 0.25
				self._footstepSound.PlaybackSpeed = 0.95
			end
		end

		self:_updateAnimationPlayback(if actuallyMoving then actualVelocity else 0)
	end)

	return self
end

function MovementSystem:InitAnimations(animIds: { Stealth: string, Walk: string, Run: string })
	if self._destroyed then
		return
	end
	for _, track in pairs(self.Animations) do
		if track then
			track:Stop(0)
			track:Destroy()
		end
	end
	table.clear(self.Animations)

	self.Animations["Stealth"] = loadAnim(self.Animator, animIds.Stealth)
	self.Animations["Walk"] = loadAnim(self.Animator, animIds.Walk)
	self.Animations["Run"] = loadAnim(self.Animator, animIds.Run)

	for _, playingTrack in self.Animator:GetPlayingAnimationTracks() do
		if playingTrack.Priority == Enum.AnimationPriority.Core or playingTrack.Name == "WalkAnim" or playingTrack.Name == "RunAnim" then
			playingTrack:Stop(0.1)
		end
	end
end

function MovementSystem:SetState(newState: MovementState)
	if self._destroyed or self.CurrentState == newState then
		return
	end

	self.CurrentState = newState
	self.Character:SetAttribute("MovementState", newState)
	self.Character:SetAttribute("IsSprinting", newState == "Run")
	self.Character:SetAttribute("IsSlowWalking", newState == "Stealth")

	if newState == "Stealth" then
		self._targetSpeed = SPEED_STEALTH
	elseif newState == "Run" then
		self._targetSpeed = SPEED_RUN
	else
		self._targetSpeed = SPEED_WALK
	end
end

function MovementSystem:_updateAnimationPlayback(horizontalSpeed: number)
	local activeTrack = self.Animations[self.CurrentState]

	if horizontalSpeed > 0.6 then
		for state, track in pairs(self.Animations) do
			if state ~= self.CurrentState and track and track.IsPlaying then
				track:Stop(0.18)
			end
		end

		if activeTrack then
			if not activeTrack.IsPlaying then
				activeTrack:Play(0.18)
			end
			local referenceSpeed = if self.CurrentState == "Stealth"
				then SPEED_STEALTH
				elseif self.CurrentState == "Run" then SPEED_RUN
				else SPEED_WALK
			activeTrack:AdjustSpeed(math.clamp(horizontalSpeed / referenceSpeed, 0.5, 1.5))
		end
	else
		for _, track in pairs(self.Animations) do
			if track and track.IsPlaying then
				track:Stop(0.18)
			end
		end
	end
end

function MovementSystem:Destroy()
	if self._destroyed then
		return
	end
	self._destroyed = true
	if self._renderConn then
		self._renderConn:Disconnect()
		self._renderConn = nil
	end

	for _, connection in pairs(self._connections) do
		connection:Disconnect()
	end
	table.clear(self._connections)

	for _, track in pairs(self.Animations) do
		if track then
			track:Stop(0)
			track:Destroy()
		end
	end
	table.clear(self.Animations)
	self.Character:SetAttribute("MovementState", nil)
	self.Character:SetAttribute("IsSprinting", nil)
	self.Character:SetAttribute("IsSlowWalking", nil)
	self.Character:SetAttribute("NoiseRadius", nil)
	self.Character:SetAttribute("ForceStopSprint", nil)
	if self._footstepSound and self._footstepSound.Parent then
		self._footstepSound.Volume = self._savedSoundVolume
		self._footstepSound.PlaybackSpeed = self._savedSoundSpeed
	end
	-- Do not undo an active scene/server movement lock during teardown.
	if self.Humanoid.Health > 0 and player:GetAttribute("CanMove") ~= false
		and self.Character:GetAttribute("CanMove") ~= false
		and player:GetAttribute("InCutscene") ~= true then
		self.Humanoid.WalkSpeed = self._savedWalkSpeed
	end
end

return MovementSystem
