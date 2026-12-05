--!strict
-- Install as the existing HandgunScript LocalScript inside PistolA1 (Tool).
-- Client prediction only; ServerInteractionEngine owns damage and server ammo.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("Config"))
local interactEvent = ReplicatedStorage:WaitForChild("Events"):WaitForChild("InteractEvent") :: RemoteEvent
local player = Players.LocalPlayer
local toolInstance = script.Parent
assert(toolInstance:IsA("Tool"), "HandgunScript must be inside PistolA1")
local Tool = toolInstance :: Tool
local Handle = Tool:WaitForChild("Handle") :: BasePart
local Flare = Tool:WaitForChild("Flare") :: BasePart

local WEAPON_STATS = Config.Weapons.PistolA1
local FireRate = math.max(WEAPON_STATS.FireCooldown, 1 / 6.5)
local Range = WEAPON_STATS.Range
local ClipSize = WEAPON_STATS.MaxAmmo
local TotalMagazines = WEAPON_STATS.TotalMagazines
local HipSpread = 0.028
local AimSpread = 0.0022
local MaxSpread = 0.085
local AimInaccuracyStepAmount = 0.015
local LookDownThreshold = -0.55
local HoldRThreshold = 0.22
local TwitchInterval = 0.8
local TwitchMinPx = 2
local TwitchMaxPx = 3
local MagazineIconId = "rbxassetid://71014301548949"

-- Preserve the supplied weapon UI; no palette/layout redesign in this fix.
local FriendlyReticleColor = Color3.fromRGB(85, 255, 127)
local EnemyReticleColor = Color3.fromRGB(255, 0, 0)
local BrightRedReticleColor = Color3.fromRGB(255, 0, 0)
local NeutralReticleColor = Color3.fromRGB(255, 255, 255)
local LowAmmoColor = Color3.fromRGB(255, 170, 0)
local WeaponDisplayName = tostring(Tool:GetAttribute("WeaponId") or Tool.Name)

local AmmoInClip = ClipSize
local SpareMagazines = TotalMagazines - 1
local Spread = HipSpread
local LeftButtonDown = false
local RightButtonDown = false
local Reloading = false
local IsInspectingMag = false
local RKeyDown = false
local RKeyStartedAt = 0
local DecreasedAimLastShot = false
local LastSpreadUpdate = os.clock()
local nextShotAt = 0
local flashUntil = 0
local hitFeedbackUntil = 0
local serverReady = false
local pendingReload = false
local lastRevision = 0
local nextSequence = 0
local pendingShots: { [number]: boolean } = {}
local isEquipped = false
local destroyed = false
local windowFocused = true
local MyCharacter: Model? = nil
local MyHumanoid: Humanoid? = nil
local Camera: Camera? = Workspace.CurrentCamera

local recoilPitchKick = 0
local recoilBackKick = 0
local pointShootAlpha = 0
local inspectTiltAlpha = 0
local reloadTiltAlpha = 0
local gripMotor: Motor6D? = nil
local baseMotorC0: CFrame? = nil

local ReticleWorldPart: Part? = nil
local ReticleBillboard: BillboardGui? = nil
local OuterReticleRing: Frame? = nil
local OuterReticleStroke: UIStroke? = nil
local InnerReticleDot: Frame? = nil
local HitCrossSpokes: { Frame } = {}
local BeltGui: BillboardGui? = nil
local CountLabel: TextLabel? = nil
local MagCapLabel: TextLabel? = nil
local InspectGui: BillboardGui? = nil
local InspectAmmoLabel: TextLabel? = nil

type TwitchState = { Object: GuiObject, BasePosition: UDim2, NextAt: number }
local twitches: { TwitchState } = {}
local equipConnections: { RBXScriptConnection } = {}
local lifetimeConnections: { RBXScriptConnection } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function disconnectAll(connections: { RBXScriptConnection })
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	table.clear(connections)
end

local function findSound(parent: Instance, name: string): Sound?
	local sound = parent:FindFirstChild(name)
	return if sound and sound:IsA("Sound") then sound else nil
end

local function playSound(name: string)
	local sound = findSound(Handle, name)
	if sound then
		sound:Play()
	end
end

local function setFlash(enabled: boolean)
	local light = Handle:FindFirstChild("Flash")
	if light and light:IsA("Light") then
		light.Enabled = enabled
	end
	local billboard = Flare:FindFirstChild("MuzzleFlash")
	if billboard and billboard:IsA("BillboardGui") then
		billboard.Enabled = enabled
	end
end

local function inputBlocked(): boolean
	local character = MyCharacter
	local humanoid = MyHumanoid
	return destroyed or not isEquipped or not windowFocused
		or character == nil or humanoid == nil
		or (humanoid ~= nil and humanoid.Health <= 0)
		or Tool.Parent ~= character or player.Character ~= character
		or player:GetAttribute("UIOverlayOpen") == true
		or player:GetAttribute("GestureMenuOpen") == true
		or player:GetAttribute("InCutscene") == true
		or player:GetAttribute("SceneCameraTaken") == true
		or player:GetAttribute("CanMove") == false
		or (character ~= nil and character:GetAttribute("CanMove") == false)
		or UserInputService:GetFocusedTextBox() ~= nil
end

local function CreateBlackTag(parent: Instance, name: string, pos: UDim2, size: UDim2, text: string, textSize: number): (Frame, TextLabel)
	local box = Instance.new("Frame")
	box.Name = name
	box.Position = pos
	box.Size = size
	box.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	box.BackgroundTransparency = 0.08
	box.BorderSizePixel = 0
	box.Parent = parent
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -6, 1, 0)
	label.Position = UDim2.new(0, 3, 0, 0)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.RobotoMono
	label.Text = text
	label.TextSize = textSize
	label.TextColor3 = NeutralReticleColor
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = box
	return box, label
end

local function StartIndependentTwitch(guiObject: GuiObject, basePos: UDim2)
	table.insert(twitches, {
		Object = guiObject,
		BasePosition = basePos,
		NextAt = os.clock() + math.random() * 0.4,
	})
end

local function spawnTracer(startPos: Vector3, endPos: Vector3)
	local dist = (endPos - startPos).Magnitude
	if dist < 1.5 then
		return
	end
	local tracer = Instance.new("Part")
	tracer.Name = "BulletTracer"
	tracer.Anchored = true
	tracer.CanCollide = false
	tracer.CanQuery = false
	tracer.CanTouch = false
	tracer.CastShadow = false
	tracer.Material = Enum.Material.Neon
	tracer.Color = Color3.fromRGB(255, 232, 175)
	tracer.Transparency = 0.25
	tracer.Size = Vector3.new(0.035, 0.035, math.min(dist, 28))
	tracer.CFrame = CFrame.lookAt(startPos, endPos) * CFrame.new(0, 0, -tracer.Size.Z * 0.5)
	tracer.Parent = Workspace
	-- Bound lifetime even if the tween is interrupted or this script is destroyed.
	Debris:AddItem(tracer, 0.3)
	local travelTime = math.clamp(dist / 520, 0.03, 0.11)
	local goalCF = CFrame.lookAt(endPos, endPos + (endPos - startPos).Unit) * CFrame.new(0, 0, tracer.Size.Z * 0.5)
	TweenService:Create(tracer, TweenInfo.new(travelTime, Enum.EasingStyle.Linear), {
		CFrame = goalCF,
		Transparency = 1,
	}):Play()
end

local function DestroyInterfaces()
	table.clear(twitches)
	if BeltGui then BeltGui:Destroy() end
	if InspectGui then InspectGui:Destroy() end
	if ReticleBillboard then ReticleBillboard:Destroy() end
	if ReticleWorldPart then ReticleWorldPart:Destroy() end
	BeltGui = nil
	InspectGui = nil
	ReticleBillboard = nil
	ReticleWorldPart = nil
	CountLabel = nil
	MagCapLabel = nil
	InspectAmmoLabel = nil
	OuterReticleRing = nil
	OuterReticleStroke = nil
	InnerReticleDot = nil
	table.clear(HitCrossSpokes)
end

local function CreateInterfaces(playerGui: PlayerGui, character: Model, camera: Camera)
	local beltAdornee = (character:FindFirstChild("LowerTorso")
		or character:FindFirstChild("Torso") or character:FindFirstChild("HumanoidRootPart")) :: BasePart?
	local belt = Instance.new("BillboardGui")
	belt.Name = "ContextualBeltMagGui"
	belt.Size = UDim2.new(0, 220, 0, 75)
	belt.StudsOffsetWorldSpace = Vector3.new(0, -1.05, 0)
	belt.AlwaysOnTop = true
	belt.Enabled = false
	belt.Adornee = beltAdornee
	belt.Parent = playerGui
	BeltGui = belt
	local rootCanvas = Instance.new("Frame")
	rootCanvas.Size = UDim2.new(1, 0, 1, 0)
	rootCanvas.BackgroundTransparency = 1
	rootCanvas.Parent = belt
	local countBasePos = UDim2.new(0, 12, 0, 14)
	local cBox, cLbl = CreateBlackTag(rootCanvas, "CountBox", countBasePos, UDim2.new(0, 28, 0, 20), "x" .. tostring(SpareMagazines), 14)
	cLbl.TextXAlignment = Enum.TextXAlignment.Center
	CountLabel = cLbl
	local iconBasePos = UDim2.new(0, 42, 0, 14)
	local iBox = Instance.new("Frame")
	iBox.Name = "IconBox"
	iBox.Position = iconBasePos
	iBox.Size = UDim2.new(0, 44, 0, 44)
	iBox.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	iBox.BackgroundTransparency = 0.08
	iBox.BorderSizePixel = 0
	iBox.Parent = rootCanvas
	local iconImg = Instance.new("ImageLabel")
	iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
	iconImg.Position = UDim2.new(0.5, 0, 0.5, 0)
	iconImg.Size = UDim2.new(0, 34, 0, 34)
	iconImg.BackgroundTransparency = 1
	iconImg.Image = MagazineIconId
	iconImg.ScaleType = Enum.ScaleType.Fit
	iconImg.Parent = iBox
	local capBasePos = UDim2.new(0, 90, 0, 18)
	local mBox, mLbl = CreateBlackTag(rootCanvas, "MagCapBox", capBasePos, UDim2.new(0, 86, 0, 18), string.format("MAG %d/%d", ClipSize, ClipSize), 13)
	MagCapLabel = mLbl
	local nameBasePos = UDim2.new(0, 93, 0, 38)
	local wBox = CreateBlackTag(rootCanvas, "WeaponNameBox", nameBasePos, UDim2.new(0, 108, 0, 18), WeaponDisplayName .. " MAG", 13)
	StartIndependentTwitch(cBox, countBasePos)
	StartIndependentTwitch(iBox, iconBasePos)
	StartIndependentTwitch(mBox, capBasePos)
	StartIndependentTwitch(wBox, nameBasePos)
	local insp = Instance.new("BillboardGui")
	insp.Name = "MagInspectGui"
	insp.Size = UDim2.new(0, 72, 0, 26)
	insp.StudsOffset = Vector3.new(0.25, 0.3, 0)
	insp.AlwaysOnTop = true
	insp.Enabled = false
	insp.Adornee = Handle
	insp.Parent = playerGui
	InspectGui = insp
	local _, ammoLbl = CreateBlackTag(insp, "InspectAmmoBox", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 1, 0), string.format("%d/%d", AmmoInClip, ClipSize), 15)
	ammoLbl.TextXAlignment = Enum.TextXAlignment.Center
	InspectAmmoLabel = ammoLbl
	local retPart = Instance.new("Part")
	retPart.Name = "MuzzleReticleAnchor"
	retPart.Size = Vector3.new(0.05, 0.05, 0.05)
	retPart.Transparency = 1
	retPart.Anchored = true
	retPart.CanCollide = false
	retPart.CanQuery = false
	retPart.CanTouch = false
	retPart.Parent = camera
	ReticleWorldPart = retPart
	local retBill = Instance.new("BillboardGui")
	retBill.Name = "MuzzleDynamicReticle"
	retBill.Size = UDim2.new(0, 160, 0, 160)
	retBill.AlwaysOnTop = true
	retBill.Adornee = retPart
	retBill.Parent = playerGui
	ReticleBillboard = retBill
	local ring = Instance.new("Frame")
	ring.Name = "OuterCircle"
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.new(0.5, 0, 0.5, 0)
	ring.Size = UDim2.new(0, 34, 0, 34)
	ring.BackgroundTransparency = 1
	ring.Parent = retBill
	OuterReticleRing = ring
	local outerCorner = Instance.new("UICorner")
	outerCorner.CornerRadius = UDim.new(1, 0)
	outerCorner.Parent = ring
	local stroke = Instance.new("UIStroke")
	stroke.Color = NeutralReticleColor
	stroke.Thickness = 2
	stroke.Parent = ring
	OuterReticleStroke = stroke
	local dot = Instance.new("Frame")
	dot.Name = "InnerCircle"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.new(0.5, 0, 0.5, 0)
	dot.Size = UDim2.new(0, 5, 0, 5)
	dot.BackgroundColor3 = NeutralReticleColor
	dot.BorderSizePixel = 0
	dot.Parent = retBill
	InnerReticleDot = dot
	local innerCorner = Instance.new("UICorner")
	innerCorner.CornerRadius = UDim.new(1, 0)
	innerCorner.Parent = dot
	for i, angle in ipairs({ -45, 45, 135, -135 }) do
		local spoke = Instance.new("Frame")
		spoke.Name = "HitSpoke_" .. i
		spoke.AnchorPoint = Vector2.new(0.5, 0.5)
		spoke.Position = UDim2.new(0.5, 0, 0.5, 0)
		spoke.Size = UDim2.new(0, 14, 0, 2)
		spoke.Rotation = angle
		spoke.BackgroundColor3 = BrightRedReticleColor
		spoke.BorderSizePixel = 0
		spoke.Visible = false
		spoke.Parent = retBill
		table.insert(HitCrossSpokes, spoke)
	end
end

local function UpdateMagTexts()
	if CountLabel then
		CountLabel.Text = "x" .. tostring(SpareMagazines)
		CountLabel.TextColor3 = if SpareMagazines == 0 then EnemyReticleColor else NeutralReticleColor
	end
	if MagCapLabel then
		MagCapLabel.Text = string.format("MAG %d/%d", ClipSize, ClipSize)
	end
	if InspectAmmoLabel then
		InspectAmmoLabel.Text = string.format("%d/%d", AmmoInClip, ClipSize)
		InspectAmmoLabel.TextColor3 = if AmmoInClip == 0 then EnemyReticleColor
			elseif AmmoInClip <= 4 then LowAmmoColor else NeutralReticleColor
	end
end

local function SetInspectVisible(state: boolean)
	IsInspectingMag = state
	if MyCharacter then
		MyCharacter:SetAttribute("WeaponInspecting", if state then true else nil)
	end
	if InspectGui then
		UpdateMagTexts()
		InspectGui.Enabled = state
	end
end

local function cancelInput()
	LeftButtonDown = false
	RightButtonDown = false
	RKeyDown = false
	SetInspectVisible(false)
	flashUntil = 0
	setFlash(false)
	if MyCharacter then
		MyCharacter:SetAttribute("PointShooting", nil)
	end
end

local function SetReticleColor(color: Color3)
	if OuterReticleStroke then OuterReticleStroke.Color = color end
	if InnerReticleDot then InnerReticleDot.BackgroundColor3 = color end
end

local function RayCast(startPos: Vector3, direction: Vector3, length: number): (BasePart?, Vector3)
	local filter: { Instance } = { Tool }
	if MyCharacter then table.insert(filter, MyCharacter) end
	if Camera then table.insert(filter, Camera) end
	local folder = Workspace:FindFirstChild("BulletsFolder")
	if folder then table.insert(filter, folder) end
	rayParams.FilterDescendantsInstances = filter
	local result = Workspace:Raycast(startPos, direction * length, rayParams)
	if result then
		return result.Instance, result.Position
	end
	return nil, startPos + direction * length
end

local function GetMuzzleRayData(camera: Camera): (Vector3, Vector3)
	local origin = Flare.Position
	local camDir = camera.CFrame.LookVector
	if MyCharacter then
		local yaw = MyCharacter:GetAttribute("HandTwitchYaw")
		local pitch = MyCharacter:GetAttribute("HandTwitchPitch")
		local twitchYaw = if typeof(yaw) == "number" and yaw == yaw and math.abs(yaw) < math.huge then yaw else 0
		local twitchPitch = if typeof(pitch) == "number" and pitch == pitch and math.abs(pitch) < math.huge then pitch else 0
		camDir = (camera.CFrame.Rotation * CFrame.fromEulerAnglesYXZ(twitchPitch, twitchYaw, 0)).LookVector
	end
	local _, target = RayCast(camera.CFrame.Position, camDir, Range)
	local delta = target - origin
	return origin, if delta.Magnitude > 0.001 then delta.Unit else camDir
end

local function getTargetHumanoid(part: BasePart): Humanoid?
	local current: Instance? = part.Parent
	while current and current ~= Workspace do
		if current:IsA("Model") then
			local humanoid = current:FindFirstChildOfClass("Humanoid")
			if humanoid then return humanoid end
		end
		current = current.Parent
	end
	return nil
end

local function isFriendly(humanoid: Humanoid): boolean
	local model = humanoid.Parent
	local targetPlayer = if model and model:IsA("Model") then Players:GetPlayerFromCharacter(model) else nil
	return targetPlayer ~= nil and not player.Neutral and not targetPlayer.Neutral and targetPlayer.Team == player.Team
end

local function confirmHitFeedback()
	if not isEquipped then return end
	hitFeedbackUntil = os.clock() + 0.25
	local sound = findSound(Handle, "Hit")
	if not sound then
		local hud = Tool:FindFirstChild("WeaponHud")
		local crosshair = hud and hud:FindFirstChild("Crosshair")
		if crosshair then sound = findSound(crosshair, "Hit") end
	end
	if sound then sound:Play() end
end

local function applyServerState(data: any)
	if typeof(data) ~= "table" or typeof(data.Revision) ~= "number" or data.Revision <= lastRevision
		or typeof(data.Ammo) ~= "number" or typeof(data.SpareMagazines) ~= "number"
		or typeof(data.Ack) ~= "number" or typeof(data.Reloading) ~= "boolean" then return end
	lastRevision = data.Revision
	nextSequence = math.max(nextSequence, data.Ack)
	local pending = 0
	for sequence in pairs(pendingShots) do
		if sequence <= data.Ack then pendingShots[sequence] = nil else pending += 1 end
	end
	AmmoInClip = math.max(0, data.Ammo - pending)
	SpareMagazines = data.SpareMagazines
	if data.ReloadAck then pendingReload = false end
	Reloading = data.Reloading or pendingReload
	serverReady = true
	if MyCharacter then MyCharacter:SetAttribute("WeaponReloading", if Reloading then true else nil) end
	UpdateMagTexts()
end

local function Reload()
	if inputBlocked() or not serverReady or Reloading then return end
	if AmmoInClip == ClipSize or SpareMagazines <= 0 then
		if AmmoInClip == 0 and SpareMagazines <= 0 then playSound("Tick") end
		return
	end
	LeftButtonDown = false
	RightButtonDown = false
	RKeyDown = false
	SetInspectVisible(false)
	Reloading = true
	pendingReload = true
	if MyCharacter then
		MyCharacter:SetAttribute("PointShooting", nil)
		MyCharacter:SetAttribute("WeaponReloading", true)
		MyCharacter:SetAttribute("ForceStopSprint", true)
	end
	interactEvent:FireServer("WeaponReload", Tool)
	playSound("Reload")
end

local function fireOne(now: number)
	if inputBlocked() or not LeftButtonDown or Reloading or not serverReady or IsInspectingMag or now < nextShotAt then return end
	local camera = Camera
	if not camera then return end
	nextShotAt = now + FireRate
	if AmmoInClip <= 0 then
		LeftButtonDown = false
		playSound("Tick")
		if SpareMagazines > 0 then Reload() end
		return
	end
	local minimum = if RightButtonDown then AimSpread else HipSpread
	local step = if RightButtonDown then AimInaccuracyStepAmount * 0.45 else AimInaccuracyStepAmount
	if not DecreasedAimLastShot then Spread = math.min(MaxSpread, math.max(Spread, minimum) + step) end
	DecreasedAimLastShot = not DecreasedAimLastShot
	LastSpreadUpdate = now
	if MyCharacter then
		MyCharacter:SetAttribute("ForceStopSprint", true)
		MyCharacter:SetAttribute("WeaponRecoilKick", now)
	end
	local kickMult = if RightButtonDown then 0.65 else 1.25
	recoilPitchKick = math.clamp(recoilPitchKick + math.rad(13) * kickMult, 0, math.rad(30))
	recoilBackKick = math.clamp(recoilBackKick + 0.14 * kickMult, 0, 0.30)
	local fireSound = findSound(Handle, "FireSound")
	if fireSound then
		fireSound.PlaybackSpeed = 0.88 + math.random() * 0.24
		fireSound:Play()
	end
	flashUntil = now + math.min(0.045, FireRate * 0.5)
	setFlash(true)
	local origin, direction = GetMuzzleRayData(camera)
	local spreadAngles = CFrame.Angles((0.5 - math.random()) * 2 * Spread,
		(0.5 - math.random()) * 2 * Spread, (0.5 - math.random()) * 2 * Spread)
	direction = (spreadAngles * direction).Unit
	AmmoInClip -= 1
	nextSequence += 1
	pendingShots[nextSequence] = true
	interactEvent:FireServer("WeaponShoot", origin, direction, nextSequence, Tool)
	local _, endPos = RayCast(origin, direction, Range)
	spawnTracer(origin, endPos)
	UpdateMagTexts()
	if AmmoInClip == 0 then
		LeftButtonDown = false
		if SpareMagazines > 0 then Reload() end
	end
end

local function updateGrip(dt: number)
	local character = MyCharacter
	if not character then return end
	local arm = character:FindFirstChild("Right Arm")
	local found = arm and arm:FindFirstChild("WeaponGripMotor")
	if not found or not found:IsA("Motor6D") or found.Part1 ~= Handle then return end
	if found ~= gripMotor then
		gripMotor = found
		baseMotorC0 = found.C0
	end
	local base = baseMotorC0
	if not base then return end
	local decay = 1 - math.exp(-18 * dt)
	recoilPitchKick *= 1 - decay
	recoilBackKick *= 1 - decay
	local targetPoint = if RightButtonDown and not Reloading and not IsInspectingMag then 1 else 0
	pointShootAlpha += (targetPoint - pointShootAlpha) * (1 - math.exp(-14 * dt))
	inspectTiltAlpha += ((if IsInspectingMag then 1 else 0) - inspectTiltAlpha) * (1 - math.exp(-12 * dt))
	reloadTiltAlpha += ((if Reloading then 1 else 0) - reloadTiltAlpha) * (1 - math.exp(-10 * dt))
	local pointOffset = CFrame.new(-0.18 * pointShootAlpha, 0.08 * pointShootAlpha, -0.06 * pointShootAlpha)
		* CFrame.Angles(0, math.rad(16) * pointShootAlpha, math.rad(-28) * pointShootAlpha)
	local inspectOffset = CFrame.new(-0.22 * inspectTiltAlpha, 0.16 * inspectTiltAlpha, -0.10 * inspectTiltAlpha)
		* CFrame.Angles(math.rad(-20) * inspectTiltAlpha, math.rad(25) * inspectTiltAlpha, math.rad(-58) * inspectTiltAlpha)
	local reloadOffset = CFrame.new(0, 0.12 * reloadTiltAlpha, 0.08 * reloadTiltAlpha)
		* CFrame.Angles(math.rad(-35) * reloadTiltAlpha, math.rad(15) * reloadTiltAlpha, math.rad(-25) * reloadTiltAlpha)
	local recoilOffset = CFrame.new(0, recoilBackKick, 0) * CFrame.Angles(recoilPitchKick, 0, 0)
	found.C0 = base * pointOffset * inspectOffset * reloadOffset * recoilOffset
end

local function updateVisuals(dt: number, now: number)
	local camera = Camera
	if not camera then return end
	updateGrip(dt)
	local blocked = inputBlocked()
	if BeltGui then BeltGui.Enabled = not blocked and camera.CFrame.LookVector.Y < LookDownThreshold end
	if ReticleBillboard then ReticleBillboard.Enabled = not blocked end
	if InspectGui then InspectGui.Enabled = not blocked and IsInspectingMag end
	for _, twitch in ipairs(twitches) do
		if not BeltGui or not BeltGui.Enabled then
			twitch.Object.Position = twitch.BasePosition
		elseif now >= twitch.NextAt then
			twitch.NextAt = now + TwitchInterval
			local dir = ({ Vector2.new(-1, 0), Vector2.new(1, 0), Vector2.new(0, -1), Vector2.new(0, 0) })[math.random(1, 4)]
			local dist = math.random(TwitchMinPx, TwitchMaxPx)
			local base = twitch.BasePosition
			twitch.Object.Position = UDim2.new(base.X.Scale, base.X.Offset + dir.X * dist, base.Y.Scale, base.Y.Offset + dir.Y * dist)
		end
	end
	if ReticleWorldPart and OuterReticleRing and not blocked then
		local origin, direction = GetMuzzleRayData(camera)
		local hitPart, hitPos = RayCast(origin, direction, Range)
		ReticleWorldPart.Position = hitPos
		local diameter = math.clamp((if RightButtonDown then 13 else 32) + Spread * 540, 13, 88)
		OuterReticleRing.Size = UDim2.new(0, diameter, 0, diameter)
		local diag = math.floor((diameter * 0.5 + 3 + 7) * 0.70710678 + 0.5)
		local offsets = { Vector2.new(-diag, -diag), Vector2.new(diag, -diag), Vector2.new(diag, diag), Vector2.new(-diag, diag) }
		for i, spoke in ipairs(HitCrossSpokes) do
			local offset = offsets[i]
			spoke.Position = UDim2.new(0.5, offset.X, 0.5, offset.Y)
			spoke.Visible = now < hitFeedbackUntil
		end
		if RightButtonDown or now < hitFeedbackUntil then
			SetReticleColor(BrightRedReticleColor)
		else
			local humanoid = if hitPart then getTargetHumanoid(hitPart) else nil
			SetReticleColor(if humanoid then (if isFriendly(humanoid) then FriendlyReticleColor else EnemyReticleColor) else NeutralReticleColor)
		end
	end
end

local function OnUnequipped()
	isEquipped = false
	cancelInput()
	disconnectAll(equipConnections)
	if MyCharacter then
		MyCharacter:SetAttribute("WeaponReloading", nil)
	end
	if gripMotor and gripMotor.Parent and baseMotorC0 and gripMotor.Part1 == Handle then
		gripMotor.C0 = baseMotorC0
	end
	gripMotor = nil
	baseMotorC0 = nil
	DestroyInterfaces()
	MyCharacter = nil
	MyHumanoid = nil
	hitFeedbackUntil = 0
	for _, name in ipairs({ "EquipSound", "EquipSound2", "Reload", "FireSound" }) do
		local sound = findSound(Handle, name)
		if sound then sound:Stop() end
	end
	-- A sent WeaponReload cannot be cancelled with the current server protocol.
	-- Completion now comes only from CombatState, including while unequipped.
end

local function OnEquipped()
	OnUnequipped()
	if destroyed then return end
	local character = Tool.Parent
	local camera = Workspace.CurrentCamera
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not character or not character:IsA("Model") or character ~= player.Character or not camera or not playerGui then return end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then return end
	MyCharacter = character
	MyHumanoid = humanoid
	Camera = camera
	isEquipped = true
	serverReady = false
	pendingReload = false
	Spread = HipSpread
	DecreasedAimLastShot = false
	recoilPitchKick = 0
	recoilBackKick = 0
	pointShootAlpha = 0
	inspectTiltAlpha = 0
	reloadTiltAlpha = 0
	LastSpreadUpdate = os.clock()
	character:SetAttribute("WeaponReloading", if Reloading then true else nil)
	local unequipSound = findSound(Handle, "UnequipSound")
	if unequipSound then unequipSound:Stop() end
	playSound("EquipSound")
	playSound("EquipSound2")
	CreateInterfaces(playerGui, character, camera)
	UpdateMagTexts()
	interactEvent:FireServer("WeaponSync")
	table.insert(equipConnections, humanoid.Died:Connect(OnUnequipped))
	table.insert(equipConnections, UserInputService.TextBoxFocused:Connect(cancelInput))
	for _, attribute in ipairs({ "UIOverlayOpen", "GestureMenuOpen", "InCutscene", "SceneCameraTaken", "CanMove" }) do
		table.insert(equipConnections, player:GetAttributeChangedSignal(attribute):Connect(function()
			if inputBlocked() then cancelInput() end
		end))
	end
	table.insert(equipConnections, character:GetAttributeChangedSignal("CanMove"):Connect(function()
		if inputBlocked() then cancelInput() end
	end))
	table.insert(equipConnections, UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or inputBlocked() then return end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if Reloading or IsInspectingMag then return end
			LeftButtonDown = true
			fireOne(os.clock())
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			if Reloading or IsInspectingMag then return end
			RightButtonDown = true
			Spread = math.min(Spread, AimSpread * 2.5)
			character:SetAttribute("PointShooting", true)
			character:SetAttribute("ForceStopSprint", true)
		elseif input.KeyCode == Enum.KeyCode.R then
			if Reloading or RKeyDown then return end
			RKeyDown = true
			RKeyStartedAt = os.clock()
		end
	end))
	table.insert(equipConnections, UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			LeftButtonDown = false
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			RightButtonDown = false
			Spread = math.max(Spread, HipSpread)
			character:SetAttribute("PointShooting", nil)
		elseif input.KeyCode == Enum.KeyCode.R then
			-- Ignore releases whose press was consumed by UI or another tool.
			if not RKeyDown then return end
			local wasHeld = os.clock() - RKeyStartedAt >= HoldRThreshold
			RKeyDown = false
			SetInspectVisible(false)
			if not wasHeld and not inputBlocked() then Reload() end
		end
	end))
	table.insert(equipConnections, RunService.RenderStepped:Connect(function(dt: number)
		local now = os.clock()
		if inputBlocked() then
			cancelInput()
		else
			if RKeyDown and now - RKeyStartedAt >= HoldRThreshold and not Reloading then
				LeftButtonDown = false
				RightButtonDown = false
				character:SetAttribute("PointShooting", nil)
				SetInspectVisible(true)
			end
			fireOne(now)
		end
		setFlash(not inputBlocked() and now < flashUntil)
		if not LeftButtonDown and now - LastSpreadUpdate > FireRate * 1.4 then
			local steps = math.floor((now - LastSpreadUpdate) / (FireRate * 1.4))
			LastSpreadUpdate += steps * FireRate * 1.4
			Spread = math.max(if RightButtonDown then AimSpread else HipSpread, Spread - AimInaccuracyStepAmount * steps)
		end
		updateVisuals(dt, now)
	end))
end

local function cleanup()
	if destroyed then return end
	destroyed = true
	OnUnequipped()
	Reloading = false
	disconnectAll(lifetimeConnections)
end

table.insert(lifetimeConnections, interactEvent.OnClientEvent:Connect(function(action: any, weapon: any, data: any)
	if weapon ~= Tool then return end
	if action == "CombatState" then applyServerState(data)
	elseif action == "CombatHit" then confirmHitFeedback() end
end))
table.insert(lifetimeConnections, Tool.Equipped:Connect(OnEquipped))
table.insert(lifetimeConnections, Tool.Unequipped:Connect(function()
	local wasEquipped = isEquipped
	OnUnequipped()
	if wasEquipped then playSound("UnequipSound") end
end))
table.insert(lifetimeConnections, Tool.AncestryChanged:Connect(function()
	if isEquipped and Tool.Parent ~= MyCharacter then OnUnequipped() end
end))
table.insert(lifetimeConnections, UserInputService.WindowFocusReleased:Connect(function()
	windowFocused = false
	cancelInput()
end))
table.insert(lifetimeConnections, UserInputService.WindowFocused:Connect(function()
	windowFocused = true
end))
table.insert(lifetimeConnections, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	Camera = Workspace.CurrentCamera
	if ReticleWorldPart and Camera then ReticleWorldPart.Parent = Camera end
	cancelInput()
end))
table.insert(lifetimeConnections, Tool.Destroying:Connect(cleanup))
table.insert(lifetimeConnections, script.Destroying:Connect(cleanup))
if Tool.Parent == player.Character then OnEquipped() end
