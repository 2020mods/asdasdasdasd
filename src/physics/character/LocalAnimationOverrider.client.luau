--!strict
-- Per-character idle/fallback controller. MovementSystem owns locomotion
-- whenever its MovementState attribute is present on this character.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local character = script.Parent :: Model
local humanoid = character:WaitForChild("Humanoid") :: Humanoid
local animator = humanoid:WaitForChild("Animator") :: Animator

local ANIM_IDS: { [string]: string } = {
	Idle = "rbxassetid://126051856978528",
	Stealth = "rbxassetid://116549300491052",
	Walk = "rbxassetid://77087468825410",
	Run = "rbxassetid://86223547749403",
}

local loadedTracks: { [string]: AnimationTrack } = {}
local connections: { RBXScriptConnection } = {}
local activeTrack: AnimationTrack? = nil
local currentTrackName = "None"
local destroyed = false

local function stopActiveTrack(fadeTime: number)
	if activeTrack then
		activeTrack:Stop(fadeTime)
	end
	activeTrack = nil
	currentTrackName = "None"
end

local function cleanup()
	if destroyed then
		return
	end
	destroyed = true
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)
	stopActiveTrack(0)
	for _, track in pairs(loadedTracks) do
		track:Destroy()
	end
	table.clear(loadedTracks)
end

local function playTrack(name: string, fadeTime: number)
	local targetTrack = loadedTracks[name]
	if not targetTrack then
		stopActiveTrack(fadeTime)
		return
	end
	if currentTrackName == name and targetTrack.IsPlaying then
		return
	end
	stopActiveTrack(fadeTime)
	targetTrack:Play(fadeTime)
	activeTrack = targetTrack
	currentTrackName = name
end

local function updateAnimationState()
	if destroyed then
		return
	end
	if not character.Parent or humanoid.Health <= 0 then
		cleanup()
		return
	end
	if not script.Enabled or player:GetAttribute("InCutscene") == true
		or player:GetAttribute("SceneCameraTaken") == true then
		stopActiveTrack(0.15)
		return
	end

	local state = humanoid:GetState()
	if state ~= Enum.HumanoidStateType.Running and state ~= Enum.HumanoidStateType.None then
		stopActiveTrack(0.2)
		return
	end

	local rootPart = humanoid.RootPart
	local speed = 0
	if rootPart then
		local velocity = rootPart.AssemblyLinearVelocity
		speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	end

	if speed <= 0.5 then
		playTrack("Idle", 0.25)
		return
	end

	local movementState = character:GetAttribute("MovementState")
	if movementState == "Stealth" or movementState == "Walk" or movementState == "Run" then
		-- Do not blend a second locomotion track over MovementSystem's tracks.
		stopActiveTrack(0.15)
		return
	end

	-- Fallback for a character that has no MovementSystem controller.
	if humanoid.WalkSpeed <= 7 then
		playTrack("Stealth", 0.25)
	elseif humanoid.WalkSpeed <= 12 then
		playTrack("Walk", 0.25)
	else
		playTrack("Run", 0.25)
	end
	if activeTrack then
		activeTrack:AdjustSpeed(math.clamp(speed / 10, 0.5, 1.5))
	end
end

table.insert(connections, humanoid.Died:Connect(cleanup))
table.insert(connections, script.Destroying:Connect(cleanup))
table.insert(connections, character.AncestryChanged:Connect(function(_: Instance, parent: Instance?)
	if not parent then
		cleanup()
	end
end))
table.insert(connections, script:GetPropertyChangedSignal("Enabled"):Connect(function()
	if not script.Enabled then
		stopActiveTrack(0)
	end
end))

for name, id in pairs(ANIM_IDS) do
	if destroyed then
		break
	end
	local animation = Instance.new("Animation")
	animation.AnimationId = id
	local success, result = pcall(function(): AnimationTrack
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if success then
		local track = result :: AnimationTrack
		if destroyed then
			track:Destroy()
		else
			track.Priority = if name == "Idle" then Enum.AnimationPriority.Idle else Enum.AnimationPriority.Movement
			track.Looped = true
			loadedTracks[name] = track
		end
	else
		warn("LocalAnimationOverrider: can't load " .. name .. ": " .. tostring(result))
	end
end

if not destroyed then
	table.insert(connections, RunService.RenderStepped:Connect(updateAnimationState))
end
