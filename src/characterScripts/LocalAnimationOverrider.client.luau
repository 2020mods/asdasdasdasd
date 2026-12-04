--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local humanoid = character:WaitForChild("Humanoid") :: Humanoid

local ANIM_IDS = {
	Idle = "rbxassetid://126051856978528",
	Stealth = "rbxassetid://116549300491052",
	Walk = "rbxassetid://77087468825410",
	Run = "rbxassetid://86223547749403"
}

local loadedTracks: { [string]: AnimationTrack } = {}
local activeTrack: AnimationTrack? = nil
local currentTrackName: string = "None"

local function getHorizontalSpeed(): number
	local rootPart = humanoid.RootPart
	if rootPart then
		local velocity = rootPart.AssemblyLinearVelocity
		return Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	end
	return 0
end

local function loadCustomAnimations()
	local animator = humanoid:WaitForChild("Animator") :: Animator

	for name, id in pairs(ANIM_IDS) do
		local anim = Instance.new("Animation")
		anim.AnimationId = id

		local success, track = pcall(function()
			return animator:LoadAnimation(anim)
		end)

		if success and track then
			track.Priority = Enum.AnimationPriority.Action
			track.Looped = true
			loadedTracks[name] = track
		else
			warn("LocalAnimationOverrider: can't load " .. name)
		end
	end
end

local function stopActiveTrack(fadeTime: number)
	if activeTrack then
		activeTrack:Stop(fadeTime)
		activeTrack = nil
		currentTrackName = "None"
	end
end

local function playTrack(name: string, fadeTime: number)
	if currentTrackName == name then return end

	stopActiveTrack(fadeTime)

	local targetTrack = loadedTracks[name]
	if targetTrack then
		targetTrack:Play(fadeTime)
		activeTrack = targetTrack
		currentTrackName = name
	end
end

local function updateAnimationState()
	local state = humanoid:GetState()

	if state ~= Enum.HumanoidStateType.Running and state ~= Enum.HumanoidStateType.None then
		stopActiveTrack(0.2)
		return
	end

	local speed = getHorizontalSpeed()

	if speed <= 0.5 then
		playTrack("Idle", 0.25)
	else
		local currentSpeedThreshold = humanoid.WalkSpeed

		if currentSpeedThreshold <= 7 then
			playTrack("Stealth", 0.25)
		elseif currentSpeedThreshold > 7 and currentSpeedThreshold <= 12 then
			playTrack("Walk", 0.25)
		else
			playTrack("Run", 0.25)
		end

		if activeTrack and currentTrackName ~= "Idle" then
			activeTrack:AdjustSpeed(speed / 10)
		end
	end
end

player.CharacterAdded:Connect(function(newCharacter)
	character = newCharacter
	humanoid = character:WaitForChild("Humanoid") :: Humanoid
	table.clear(loadedTracks)
	activeTrack = nil
	currentTrackName = "None"
	loadCustomAnimations()
end)

loadCustomAnimations()

local updateConnection = RunService.RenderStepped:Connect(function()
	if character and humanoid and humanoid.Health > 0 then
		updateAnimationState()
	end
end)
