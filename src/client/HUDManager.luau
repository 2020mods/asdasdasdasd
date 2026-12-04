--!strict
-- Telemetry HUD, sin-themed semi-transparent interaction prompt with proximity fade, and redesigned head bio-monitor (GHOST / FEAR / EGO).

local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local HUDManager = {}

export type CallsignId = "GHOST" | "FEAR" | "EGO"
export type SinTheme = "DESPAIR" | "ENVY" | "GREED"
export type MentalState = "NORMAL" | "STRESSED" | "PANIC"
export type AlertState = "QUIET" | "AWARE" | "ALARM"

export type SinThemeStyle = {
	BgColor: Color3,
	BgTransparency: number,
	BorderColor: Color3,
	TextColor: Color3,
	IconColor: Color3,
	JitterPx: number,
}

export type CharacterProfile = {
	Name: CallsignId,
	SinTheme: SinTheme,
	HeadSprites: { [string]: { string } },
	LookEventSprites: { [string]: string },
}

-- ============================================================================
-- 1. СТИЛИ КОНТЕКСТНОГО ИНТЕРФЕЙСА ПО ГРЕХУ (полупрозрачные плашки)
-- ============================================================================
local SIN_THEMES: { [SinTheme]: SinThemeStyle } = {
	DESPAIR = {
		BgColor = Color3.fromRGB(150, 150, 150),
		BgTransparency = 0.38,
		BorderColor = Color3.fromRGB(220, 220, 220),
		TextColor = Color3.fromRGB(255, 255, 255),
		IconColor = Color3.fromRGB(255, 255, 255),
		JitterPx = 0,
	},
	ENVY = {
		BgColor = Color3.fromRGB(145, 15, 15),
		BgTransparency = 0.36,
		BorderColor = Color3.fromRGB(235, 65, 65),
		TextColor = Color3.fromRGB(255, 255, 255),
		IconColor = Color3.fromRGB(255, 255, 255),
		JitterPx = 1.2,
	},
	GREED = {
		BgColor = Color3.fromRGB(235, 190, 20),
		BgTransparency = 0.38,
		BorderColor = Color3.fromRGB(255, 225, 90),
		TextColor = Color3.fromRGB(255, 255, 255),
		IconColor = Color3.fromRGB(255, 255, 255),
		JitterPx = 0,
	},
}

local NEAR_FADE_START = 4.5
local NEAR_FADE_END = 2.0

-- ============================================================================
-- 2. ПРОФИЛИ ПЕРСОНАЖЕЙ (привязка SIN_THEME + наборы спрайтов головы)
-- ============================================================================
local ORG_ICON = "rbxassetid://93823768417637"

local CAMERA_MODE_LABELS: { [string]: string } = {
	BodyCam = "BODY",
	BODY = "BODY",
	HelmetCam = "HEAD",
	HEAD = "HEAD",
}

local CHARACTER_PROFILES: { [CallsignId]: CharacterProfile } = {
	GHOST = {
		Name = "GHOST",
		SinTheme = "DESPAIR",
		HeadSprites = {
			NORMAL = {
				"rbxassetid://131658489631821",
				"rbxassetid://132777923434408",
			},
			STRESSED = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			PANIC = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			HURT = {
				"rbxassetid://88710939062257",
			},
			DEAD = {
				"rbxassetid://88710939062257",
			},
		},
		LookEventSprites = {
			NORMAL = "rbxassetid://87813368716346",
			STRESSED = "rbxassetid://88710939062257",
			PANIC = "rbxassetid://88710939062257",
			HURT = "",
			DEAD = "",
		},
	},

	FEAR = {
		Name = "FEAR",
		SinTheme = "ENVY",
		HeadSprites = {
			NORMAL = {
				"rbxassetid://131658489631821",
				"rbxassetid://132777923434408",
			},
			STRESSED = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			PANIC = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			HURT = {
				"rbxassetid://88710939062257",
			},
			DEAD = {
				"rbxassetid://88710939062257",
			},
		},
		LookEventSprites = {
			NORMAL = "rbxassetid://87813368716346",
			STRESSED = "rbxassetid://87813368716346",
			PANIC = "rbxassetid://87813368716346",
			HURT = "",
			DEAD = "",
		},
	},

	EGO = {
		Name = "EGO",
		SinTheme = "GREED",
		HeadSprites = {
			NORMAL = {
				"rbxassetid://131658489631821",
				"rbxassetid://132777923434408",
			},
			STRESSED = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			PANIC = {
				"rbxassetid://99691178252839",
				"rbxassetid://99691178252839",
			},
			HURT = {
				"rbxassetid://87813368716346",
			},
			DEAD = {
				"rbxassetid://87813368716346",
			},
		},
		LookEventSprites = {
			NORMAL = "rbxassetid://87813368716346",
			STRESSED = "rbxassetid://87813368716346",
			PANIC = "rbxassetid://87813368716346",
			HURT = "",
			DEAD = "",
		},
	},
}

local DEFAULT_ICON = "rbxassetid://127948746407649"
local ICONS_BY_TYPE: { [string]: string } = {
	Door = "rbxassetid://74444758167970",
	TV = "rbxassetid://111164595085697",
	TVA1 = "rbxassetid://111164595085697",
	Weapon = "rbxassetid://127948746407649",
}

local INTERACT_KEY_LABEL = "[SPACE]"
local FLASH_TWEEN = TweenInfo.new(0.05, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 2, true)

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

local rng = Random.new()
local coreGuiDisabled = false

local activeCallsign: CallsignId = "EGO"
local activeProfile: CharacterProfile = CHARACTER_PROFILES.EGO
local activeSinTheme: SinTheme = "GREED"
local activeSinStyle: SinThemeStyle = SIN_THEMES.GREED

local hudGui: ScreenGui? = nil
local cameraModeLabel: TextLabel? = nil
local contextUI: BillboardGui? = nil
local contextBox: Frame? = nil
local contextBoxStroke: UIStroke? = nil
local actionImage: ImageLabel? = nil
local actionLabel: TextLabel? = nil
local currentAdornee: BasePart? = nil

local connections: { RBXScriptConnection } = {}
local bioConnections: { RBXScriptConnection } = {}

local currentMentalState: MentalState = "NORMAL"
local currentAlertState: AlertState = "QUIET"
local onStateVisualRefresh: (() -> ())? = nil
local onProfileChangedRefresh: (() -> ())? = nil

local function formatVerticalCallsign(callsign: string): string
	local upper = string.upper(callsign)
	local letters: { string } = {}
	for i = 1, #upper do
		table.insert(letters, string.sub(upper, i, i))
	end
	return table.concat(letters, "\n")
end

local function disableDefaultCoreGui()
	if coreGuiDisabled then
		return
	end
	coreGuiDisabled = true
	task.spawn(function()
		local typesToDisable = {
			Enum.CoreGuiType.PlayerList,
			Enum.CoreGuiType.Health,
			Enum.CoreGuiType.Chat,
			Enum.CoreGuiType.Backpack,
		}
		for _, coreType in ipairs(typesToDisable) do
			for _ = 1, 30 do
				local ok = pcall(StarterGui.SetCoreGuiEnabled, StarterGui, coreType, false)
				if ok then
					break
				end
				task.wait(0.1)
			end
		end
	end)
end

local function lerpNumber(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function normalizeCallsign(raw: any): CallsignId
	if raw == "GHOST" or raw == "FEAR" or raw == "EGO" then
		return raw
	end
	return "EGO"
end

local function normalizeSinTheme(raw: any): SinTheme
	if raw == "DESPAIR" or raw == "ENVY" or raw == "GREED" then
		return raw
	end
	return "GREED"
end

local function applyTextConstraint(label: TextLabel, minSize: number, maxSize: number)
	label.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = label
end

local function makeLabel(size: UDim2, position: UDim2, parent: Instance): TextLabel
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.TextColor3 = WHITE
	label.TextSize = 18
	label.Font = Enum.Font.RobotoMono
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.BorderSizePixel = 0
	label.Parent = parent
	return label
end

local function makeScreenGui(name: string, parent: Instance): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.Parent = parent
	return gui
end

local function getOrCreateValue(player: Player, className: string, name: string, default: any): ValueBase
	local existing = player:FindFirstChild(name)
	if existing then
		return existing :: ValueBase
	end
	local value = Instance.new(className) :: any
	value.Name = name
	value.Value = default
	value.Parent = player
	return value
end

local function normalizeMental(raw: any): MentalState
	if raw == "STRESSED" or raw == "PANIC" or raw == "NORMAL" then
		return raw
	end
	return "NORMAL"
end

local function normalizeAlert(raw: any): AlertState
	if raw == "AWARE" or raw == "ALARM" or raw == "QUIET" then
		return raw
	end
	return "QUIET"
end

local function applyContextTheme()
	if contextBox then
		contextBox.BackgroundColor3 = activeSinStyle.BgColor
		contextBox.BackgroundTransparency = activeSinStyle.BgTransparency
	end
	if contextBoxStroke then
		contextBoxStroke.Color = activeSinStyle.BorderColor
		contextBoxStroke.Transparency = 0.15
	end
	if actionLabel then
		actionLabel.TextColor3 = activeSinStyle.TextColor
		actionLabel.TextTransparency = 0
		actionLabel.TextStrokeTransparency = 0.25
	end
	if actionImage then
		actionImage.ImageColor3 = activeSinStyle.IconColor
		actionImage.ImageTransparency = 0
	end
end

local function updateContextProximityFade(hitPart: BasePart)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end

	local dist = (cam.CFrame.Position - hitPart.Position).Magnitude
	local visibilityAlpha = math.clamp((dist - NEAR_FADE_END) / (NEAR_FADE_START - NEAR_FADE_END), 0, 1)

	if contextBox then
		contextBox.BackgroundTransparency = lerpNumber(0.84, activeSinStyle.BgTransparency, visibilityAlpha)
	end
	if contextBoxStroke then
		contextBoxStroke.Transparency = lerpNumber(0.78, 0.15, visibilityAlpha)
	end
	if actionImage then
		actionImage.ImageTransparency = lerpNumber(0.65, 0, visibilityAlpha)
	end
	if actionLabel then
		actionLabel.TextTransparency = lerpNumber(0.62, 0, visibilityAlpha)
		actionLabel.TextStrokeTransparency = lerpNumber(0.84, 0.25, visibilityAlpha)
	end
end

function HUDManager.SetSinTheme(theme: SinTheme)
	activeSinTheme = normalizeSinTheme(theme)
	activeSinStyle = SIN_THEMES[activeSinTheme]
	applyContextTheme()
end

function HUDManager.GetActiveCallsign(): CallsignId
	return activeCallsign
end

	function HUDManager.GetActiveProfile(): CharacterProfile
		return activeProfile
	end
function HUDManager.SetMentalState(state: MentalState)
	currentMentalState = normalizeMental(state)
	if onStateVisualRefresh then
		onStateVisualRefresh()
	end
end
function HUDManager.SetAlertState(state: AlertState)
	currentAlertState = normalizeAlert(state)
	if onStateVisualRefresh then
		onStateVisualRefresh()
	end
end
local function disconnectBio()
	for _, c in bioConnections do
		c:Disconnect()
	end
	table.clear(bioConnections)
	onStateVisualRefresh = nil
	onProfileChangedRefresh = nil
end
local function setupBioMonitor(
	parentGui: ScreenGui,
	player: Player,
	character: Model,
	nameValue: StringValue
)
	disconnectBio()
	if not parentGui.Parent then
		return
	end
	local oldFrame = parentGui:FindFirstChild("BioMonitorFrame")
	if oldFrame then
		oldFrame:Destroy()
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid") or (character:WaitForChild("Humanoid", 5) :: Humanoid?)
	if not humanoid or not parentGui.Parent then
		return
	end
	local container = Instance.new("Frame")
	container.Name = "BioMonitorFrame"
	container.AnchorPoint = Vector2.new(0, 1)
	container.Position = UDim2.new(0, 16, 1, -16)
	container.Size = UDim2.fromOffset(224, 186)
	container.BackgroundColor3 = BLACK
	container.BackgroundTransparency = 0
	container.BorderSizePixel = 0
	container.Parent = parentGui
	-- Верхняя белая плашка на всю ширину
	local topWhiteBar = Instance.new("Frame")
	topWhiteBar.Name = "TopStatusBar"
	topWhiteBar.Position = UDim2.fromOffset(0, 0)
	topWhiteBar.Size = UDim2.new(1, 0, 0, 26)
	topWhiteBar.BackgroundColor3 = WHITE
	topWhiteBar.BackgroundTransparency = 0
	topWhiteBar.BorderSizePixel = 0
	topWhiteBar.Parent = container
	local mentalLabel = makeLabel(UDim2.new(0.46, 0, 1, 0), UDim2.fromOffset(8, 0), topWhiteBar)
	mentalLabel.Name = "MentalLabel"
	mentalLabel.Text = "NORMAL"
	mentalLabel.TextColor3 = BLACK
	mentalLabel.TextXAlignment = Enum.TextXAlignment.Left
	mentalLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(mentalLabel, 11, 16)
	local alertLabel = makeLabel(UDim2.new(0.46, 0, 1, 0), UDim2.new(0.54, -8, 0, 0), topWhiteBar)
	alertLabel.Name = "AlertLabel"
	alertLabel.Text = "QUIET"
	alertLabel.TextColor3 = BLACK
	alertLabel.TextXAlignment = Enum.TextXAlignment.Right
	alertLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(alertLabel, 11, 16)
	-- Нижняя чёрная область с портретом головы, вертикальным позывным справа и HP в правом нижнем углу
	local bodyArea = Instance.new("Frame")
	bodyArea.Name = "BioBodyArea"
	bodyArea.Position = UDim2.fromOffset(0, 26)
	bodyArea.Size = UDim2.new(1, 0, 1, -26)
	bodyArea.BackgroundColor3 = BLACK
	bodyArea.BackgroundTransparency = 0
	bodyArea.BorderSizePixel = 0
	bodyArea.ClipsDescendants = true
	bodyArea.Parent = container
	local headImage = Instance.new("ImageLabel")
	headImage.Name = "HeadPortrait"
	headImage.AnchorPoint = Vector2.new(0, 0.5)
	headImage.Position = UDim2.new(0, 10, 0.5, 0)
	headImage.Size = UDim2.fromOffset(136, 136)
	headImage.BackgroundTransparency = 1
	headImage.ScaleType = Enum.ScaleType.Fit
	headImage.ResampleMode = Enum.ResamplerMode.Pixelated
	headImage.Image = activeProfile.HeadSprites.NORMAL[1]
	headImage.Parent = bodyArea
	-- Вертикальный позывной в правой пустой области над HP (G\nH\nO\nS\nT)
	local callsignColumnLabel = makeLabel(UDim2.fromOffset(64, 116), UDim2.new(1, -10, 0, 10), bodyArea)
	callsignColumnLabel.Name = "VerticalCallsignLabel"
	callsignColumnLabel.AnchorPoint = Vector2.new(1, 0)
	callsignColumnLabel.Text = formatVerticalCallsign(activeCallsign)
	callsignColumnLabel.TextColor3 = WHITE
	callsignColumnLabel.TextXAlignment = Enum.TextXAlignment.Center
	callsignColumnLabel.TextYAlignment = Enum.TextYAlignment.Center
	callsignColumnLabel.LineHeight = 1.05
	applyTextConstraint(callsignColumnLabel, 12, 18)
	-- Плашка "HP X%" в правом нижнем углу
	local hpLabel = makeLabel(UDim2.fromOffset(82, 24), UDim2.new(1, -8, 1, -6), bodyArea)
	hpLabel.Name = "HpPercentLabel"
	hpLabel.AnchorPoint = Vector2.new(1, 1)
	hpLabel.Text = "HP 100%"
	hpLabel.TextColor3 = WHITE
	hpLabel.TextXAlignment = Enum.TextXAlignment.Right
	hpLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	applyTextConstraint(hpLabel, 12, 18)
	local lastHealth = humanoid.Health
	local hurtUntil = 0
	local frameIndex = 1
	local animTimer = 0
	local lastSpriteKey = ""
	local lookCooldown = 0
	local lookTimer = 0
	local isLooking = false
	local lookStartMirrored = false
	local function applyMirror(mirrored: boolean)
		if mirrored then
			headImage.ImageRectOffset = Vector2.new(146, 0)
			headImage.ImageRectSize = Vector2.new(-146, 146)
		else
			headImage.ImageRectOffset = Vector2.zero
			headImage.ImageRectSize = Vector2.zero
		end
	end
	local function getEffectiveMentalState(hpRatio: number): MentalState
		local attr = character:GetAttribute("MentalState") or player:GetAttribute("MentalState")
		if attr ~= nil then
			return normalizeMental(attr)
		end
		if hpRatio <= 0.25 then
			return "PANIC"
		elseif hpRatio <= 0.6 then
			return "STRESSED"
		end
		return currentMentalState
	end
	local function getEffectiveAlertState(): AlertState
		local attr = workspace:GetAttribute("AlertState") or player:GetAttribute("AlertState")
		if attr ~= nil then
			return normalizeAlert(attr)
		end
		return currentAlertState
	end
	local function refreshAllVisuals()
		local maxHp = math.max(humanoid.MaxHealth, 1)
		local ratio = math.clamp(humanoid.Health / maxHp, 0, 1)
		local pct = math.ceil(ratio * 100)
		local mental = getEffectiveMentalState(ratio)
		local alert = getEffectiveAlertState()
		mentalLabel.Text = mental
		alertLabel.Text = alert
		callsignColumnLabel.Text = formatVerticalCallsign(activeCallsign)
		hpLabel.Text = string.format("HP %d%%", pct)
		hpLabel.TextColor3 = if ratio <= 0.25 then Color3.fromRGB(235, 65, 65) else WHITE
	end
	onStateVisualRefresh = refreshAllVisuals
	onProfileChangedRefresh = function()
		lastSpriteKey = ""
		frameIndex = 1
		animTimer = 0
		isLooking = false
		lookTimer = 0
		applyMirror(false)
		headImage.Image = activeProfile.HeadSprites.NORMAL[1]
		refreshAllVisuals()
	end
	table.insert(bioConnections, nameValue.Changed:Connect(refreshAllVisuals))
	table.insert(bioConnections, player:GetAttributeChangedSignal("MentalState"):Connect(refreshAllVisuals))
	table.insert(bioConnections, character:GetAttributeChangedSignal("MentalState"):Connect(refreshAllVisuals))
	table.insert(bioConnections, workspace:GetAttributeChangedSignal("AlertState"):Connect(refreshAllVisuals))
	table.insert(bioConnections, player:GetAttributeChangedSignal("AlertState"):Connect(refreshAllVisuals))
	table.insert(bioConnections, humanoid.HealthChanged:Connect(function(newHealth: number)
		if newHealth < lastHealth and newHealth > 0 then
			hurtUntil = os.clock() + 1.0
		end
		lastHealth = newHealth
		refreshAllVisuals()
	end))
	refreshAllVisuals()
	table.insert(bioConnections, RunService.RenderStepped:Connect(function(dt: number)
		if not container.Parent then
			return
		end
		local maxHp = math.max(humanoid.MaxHealth, 1)
		local ratio = math.clamp(humanoid.Health / maxHp, 0, 1)
		local mental = getEffectiveMentalState(ratio)
		local spriteKey: string = mental
		if humanoid.Health <= 0 then
			spriteKey = "DEAD"
		elseif os.clock() < hurtUntil then
			spriteKey = "HURT"
		end
		local profileSprites = activeProfile.HeadSprites
		local frames = profileSprites[spriteKey] or profileSprites.NORMAL
		local eventSprite = activeProfile.LookEventSprites[spriteKey]
		if spriteKey ~= lastSpriteKey then
			lastSpriteKey = spriteKey
			frameIndex = 1
			animTimer = 0
			isLooking = false
			lookTimer = 0
			applyMirror(false)
			headImage.Image = frames[1]
		end
		if not isLooking then
			if eventSprite and eventSprite ~= "" then
				lookCooldown += dt
				if lookCooldown >= 5.0 then
					lookCooldown = 0
					isLooking = true
					lookTimer = 0
					lookStartMirrored = rng:NextInteger(0, 1) == 1
				end
			else
				lookCooldown = 0
			end
		end
		if isLooking and eventSprite and eventSprite ~= "" then
			lookTimer += dt
			headImage.Image = eventSprite
			if lookTimer < 0.8 then
				applyMirror(lookStartMirrored)
			elseif lookTimer < 1.6 then
				applyMirror(not lookStartMirrored)
			else
				isLooking = false
				lookTimer = 0
				applyMirror(false)
				headImage.Image = frames[frameIndex]
			end
		else
			local frameInterval = if mental == "PANIC" then 0.28 elseif mental == "STRESSED" then 0.45 else 1.3
			if #frames > 1 then
				animTimer += dt
				if animTimer >= frameInterval then
					animTimer = 0
					frameIndex = (frameIndex % #frames) + 1
					headImage.Image = frames[frameIndex]
				end
			end
		end
		-- Эффект подёргивания контекстной плашки для темы ENVY
		if contextUI and contextUI.Enabled and contextBox then
			local jitter = activeSinStyle.JitterPx
			if jitter > 0 then
				contextBox.Position = UDim2.new(
					0.5,
					(math.random() - 0.5) * 2 * jitter,
					0.5,
					(math.random() - 0.5) * 2 * jitter
				)
			else
				contextBox.Position = UDim2.fromScale(0.5, 0.5)
			end
		end
	end))
end
function HUDManager.Init(player: Player)
	HUDManager.DestroyAll()
	disableDefaultCoreGui()
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local unitNumber = getOrCreateValue(player, "IntValue", "SavedUnitNumber", rng:NextInteger(1, 15)) :: IntValue
	local nameValue = getOrCreateValue(player, "StringValue", "SavedPseudonym", "") :: StringValue
	getOrCreateValue(player, "IntValue", "SavedScore", 0)
	local function syncCallsignProfile()
		local chosen = normalizeCallsign(player:GetAttribute("SelectedCallsign"))
		activeCallsign = chosen
		activeProfile = CHARACTER_PROFILES[chosen]
		nameValue.Value = string.format("%s-%d", chosen, unitNumber.Value)
		player:SetAttribute("SinTheme", activeProfile.SinTheme)
		HUDManager.SetSinTheme(activeProfile.SinTheme)
		if onProfileChangedRefresh then
			onProfileChangedRefresh()
		end
	end
	syncCallsignProfile()
	table.insert(connections, player:GetAttributeChangedSignal("SelectedCallsign"):Connect(syncCallsignProfile))
	table.insert(connections, player:GetAttributeChangedSignal("SinTheme"):Connect(function()
		HUDManager.SetSinTheme(normalizeSinTheme(player:GetAttribute("SinTheme")))
	end))
	local gui = makeScreenGui("CameraOverlayHUD", playerGui)
	hudGui = gui
	-- Top-right bar: [Wide OrgIcon] // [CameraModeText]   (gap)   X FPS / X ms
	local topRightBar = Instance.new("Frame")
	topRightBar.Name = "TopRightTelemetry"
	topRightBar.AnchorPoint = Vector2.new(1, 0)
	topRightBar.Position = UDim2.new(1, -16, 0, 12)
	topRightBar.Size = UDim2.fromOffset(405, 44)
	topRightBar.AutomaticSize = Enum.AutomaticSize.X
	topRightBar.BackgroundColor3 = BLACK
	topRightBar.BackgroundTransparency = 0
	topRightBar.BorderSizePixel = 0
	topRightBar.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 10)
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingBottom = UDim.new(0, 4)
	pad.Parent = topRightBar
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = topRightBar
	local orgImg = Instance.new("ImageLabel")
	orgImg.Name = "OrgIcon"
	orgImg.Size = UDim2.fromOffset(112, 36)
	orgImg.BackgroundTransparency = 1
	orgImg.ScaleType = Enum.ScaleType.Stretch
	orgImg.ResampleMode = Enum.ResamplerMode.Pixelated
	orgImg.Image = ORG_ICON
	orgImg.LayoutOrder = 1
	orgImg.Parent = topRightBar
	local slashLabel = makeLabel(UDim2.fromOffset(34, 36), UDim2.new(), topRightBar)
	slashLabel.Text = "//"
	slashLabel.TextXAlignment = Enum.TextXAlignment.Center
	slashLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(slashLabel, 14, 30)
	slashLabel.LayoutOrder = 2
	local camLabel = makeLabel(UDim2.fromOffset(72, 36), UDim2.new(), topRightBar)
	camLabel.Name = "CameraModeLabel"
	camLabel.Text = "BODY"
	camLabel.TextXAlignment = Enum.TextXAlignment.Center
	camLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(camLabel, 14, 28)
	camLabel.LayoutOrder = 3
	cameraModeLabel = camLabel
	local spacer = Instance.new("Frame")
	spacer.Name = "Gap"
	spacer.Size = UDim2.fromOffset(16, 36)
	spacer.BackgroundTransparency = 1
	spacer.LayoutOrder = 4
	spacer.Parent = topRightBar
	local statsLabel = makeLabel(UDim2.fromOffset(145, 36), UDim2.new(), topRightBar)
	statsLabel.Name = "FpsPingLabel"
	statsLabel.TextXAlignment = Enum.TextXAlignment.Right
	statsLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(statsLabel, 11, 20)
	statsLabel.LayoutOrder = 5
	local frameCount = 0
	local elapsed = 0
	local currentFps = 60
	local function getPingMs(): number
		local ok, rawPing = pcall(function()
			return player:GetNetworkPing()
		end)
		if ok and typeof(rawPing) == "number" and rawPing > 0 then
			return math.floor(rawPing * 1000 + 0.5)
		end
		local okStats, item = pcall(function()
			return (Stats.Network.ServerStatsItem :: any)["Data Ping"]:GetValue()
		end)
		if okStats and typeof(item) == "number" then
			return math.floor(item + 0.5)
		end
		return 0
	end
	local function refreshTopStats()
		statsLabel.Text = string.format("%d FPS / %d ms", currentFps, getPingMs())
	end
	refreshTopStats()
	table.insert(connections, RunService.RenderStepped:Connect(function(dt: number)
		frameCount += 1
		elapsed += dt
		if elapsed >= 0.5 then
			currentFps = math.clamp(math.floor(frameCount / elapsed + 0.5), 1, 999)
			frameCount = 0
			elapsed = 0
			refreshTopStats()
		end
	end))
	-- Character Bio-Monitor setup
	if player.Character then
		task.spawn(setupBioMonitor, gui, player, player.Character, nameValue)
	end
	table.insert(connections, player.CharacterAdded:Connect(function(newChar)
		setupBioMonitor(gui, player, newChar, nameValue)
	end))
	-- Полупрозрачный контекстный интерфейс взаимодействия, управляемый через SIN_THEME (DESPAIR / ENVY / GREED)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "ContextInteractionUI"
	billboard.Size = UDim2.fromOffset(220, 44)
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.Enabled = false
	billboard.ResetOnSpawn = false
	billboard.Parent = playerGui
	contextUI = billboard
	local box = Instance.new("Frame")
	box.Name = "SinThemedPromptBox"
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromScale(0.5, 0.5)
	box.Size = UDim2.new(1, -8, 1, -8)
	box.BackgroundColor3 = activeSinStyle.BgColor
	box.BackgroundTransparency = activeSinStyle.BgTransparency
	box.BorderSizePixel = 0
	box.Parent = billboard
	contextBox = box
	local stroke = Instance.new("UIStroke")
	stroke.Color = activeSinStyle.BorderColor
	stroke.Thickness = 2
	stroke.Transparency = 0.15
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
	stroke.Parent = box
	contextBoxStroke = stroke
	local image = Instance.new("ImageLabel")
	image.Name = "Icon"
	image.AnchorPoint = Vector2.new(0, 0.5)
	image.Position = UDim2.new(0, 8, 0.5, 0)
	image.Size = UDim2.fromOffset(22, 22)
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	image.ResampleMode = Enum.ResamplerMode.Pixelated
	image.Image = DEFAULT_ICON
	image.ImageColor3 = activeSinStyle.IconColor
	image.Parent = box
	actionImage = image
	local action = Instance.new("TextLabel")
	action.Name = "ActionText"
	action.AnchorPoint = Vector2.new(0, 0.5)
	action.Position = UDim2.new(0, 36, 0.5, 0)
	action.Size = UDim2.new(1, -44, 1, -4)
	action.BackgroundTransparency = 1
	action.TextColor3 = activeSinStyle.TextColor
	action.TextStrokeTransparency = 0.25
	action.TextStrokeColor3 = BLACK
	action.Font = Enum.Font.RobotoMono
	action.TextXAlignment = Enum.TextXAlignment.Left
	action.TextYAlignment = Enum.TextYAlignment.Center
	applyTextConstraint(action, 12, 18)
	action.Parent = box
	actionLabel = action
end
function HUDManager.UpdateHUD(mode: string)
	local label = cameraModeLabel
	if not label then
		return
	end
	label.Text = CAMERA_MODE_LABELS[mode] or string.upper(mode)
	label.TextTransparency = 0
	TweenService:Create(label, FLASH_TWEEN, { TextTransparency = 0.8 }):Play()
end
HUDManager.updateHUD = HUDManager.UpdateHUD
local function findAncestorOfType(inst: Instance, objectType: string): Instance?
	local current: Instance? = inst
	while current and current ~= workspace do
		if current:IsA("Model") and current:GetAttribute("ObjectType") == objectType then
			return current
		end
		current = current.Parent
	end
	return nil
end
local function getActionText(target: Instance, hitPart: BasePart): string?
	local custom = hitPart:GetAttribute("ActionText") or target:GetAttribute("ActionText")
	if typeof(custom) == "string" then
		return custom
	end
	local objectType = target:GetAttribute("ObjectType") or hitPart:GetAttribute("ObjectType")
	if objectType == "Door" then
		local door = findAncestorOfType(hitPart, "Door") or target
		local isOpen = door:GetAttribute("IsOpen") == true
		if hitPart.Name == "HandleInteractionNode" or hitPart:GetAttribute("SubAction") == "Peek" then
			if isOpen then
				return nil
			end
			return if door:GetAttribute("IsPeeked") == true then "CLOSE" else "PEEK"
		end
		return if isOpen then "CLOSE" else "OPEN"
	elseif objectType == "TV" or objectType == "TVA1" then
		return if target:GetAttribute("IsOn") == true then "TURN OFF" else "TURN ON"
	elseif objectType == "Weapon" then
		return "PICK UP"
	elseif objectType == "NPCSpawner" then
		return "SPAWN NPC"
	end
	return "INTERACT"
end
local function hidePrompt(ui: BillboardGui)
	if currentAdornee or ui.Enabled then
		currentAdornee = nil
		ui.Enabled = false
		ui.Adornee = nil
	end
end
function HUDManager.UpdateInteractionUI(target: Instance?, hitPart: BasePart?)
	local ui, image, label = contextUI, actionImage, actionLabel
	if not ui or not image or not label then
		return
	end
	if not (target and hitPart) then
		hidePrompt(ui)
		return
	end
	local action = getActionText(target, hitPart)
	if not action then
		hidePrompt(ui)
		return
	end
	local text = INTERACT_KEY_LABEL .. " " .. action
	if label.Text ~= text then
		label.Text = text
	end
	updateContextProximityFade(hitPart)
	if hitPart == currentAdornee then
		return
	end
	currentAdornee = hitPart
	local icon = hitPart:GetAttribute("ActionIcon") or target:GetAttribute("ActionIcon")
	if not icon then
		local objectType = target:GetAttribute("ObjectType") or hitPart:GetAttribute("ObjectType")
		icon = objectType and ICONS_BY_TYPE[objectType] or DEFAULT_ICON
	end
	image.Image = icon :: string
	ui.Adornee = hitPart
	ui.Enabled = true
end
function HUDManager.DestroyAll()
	disconnectBio()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	if contextUI then
		contextUI:Destroy()
	end
	if hudGui then
		hudGui:Destroy()
	end
	contextUI, contextBox, contextBoxStroke, hudGui, cameraModeLabel, actionImage, actionLabel, currentAdornee = nil, nil, nil, nil, nil, nil, nil, nil
end
return HUDManager