--!strict
--==============================================================================
-- CinematicCameraEffects (LocalScript)
-- Location: StarterPlayer > StarterCharacterScripts
--
-- Adds two runtime-created post-processing layers to the local player:
--   1. Dynamic film grain (fullscreen tiled noise, animated at a cinematic FPS)
--   2. Simulated camera auto-exposure (iris reaction to sun / bright surfaces)
--
-- Film grain strength follows the Player attribute "CustomGrainTransparency"
-- (written by Setup.BuildSettingsContent). 1.0 = grain OFF.
--
-- Everything (ScreenGui, ImageLabel, ColorCorrectionEffect, BloomEffect) is
-- created and cleaned up automatically. No manual Explorer setup required.
--==============================================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local player: Player = Players.LocalPlayer
local character = script.Parent :: Model

--==============================================================================
-- CONFIG — every tunable value lives here. Tweak these to change the mood.
--==============================================================================
local CONFIG = {
	----------------------------------------------------------------------
	-- FILM GRAIN
	----------------------------------------------------------------------
	GrainEnabled = true,

	-- Seamless noise/grain textures. TO REPLACE THEM: open the Toolbox
	-- (View > Toolbox), search "film grain", "noise texture", or
	-- "static overlay", right-click an image and choose Copy Asset Id,
	-- then paste it below as "rbxassetid://<id>".
	GrainTextures = {
		"rbxassetid://139851052601156", -- "Static 2"
		"rbxassetid://139851052601156", -- "woa"
	} :: { string },

	-- Fallback when the player has not picked a preset yet.
	-- Matches the DEFAULT preset in Setup.BuildSettingsContent (0.93).
	GrainTransparency = 0.93,     -- 0.89 = heavy grain, 0.96 = barely visible, 1.0 = off
	GrainTileSize = 256,          -- pixels per noise tile (keep <= GrainTextureSize)
	GrainTextureSize = 256,       -- source resolution of the textures above
	GrainFPS = 30,                -- grain refresh rate (24 = cinematic, 30 = smoother)
	GrainTransparencyFlicker = 0.03, -- subtle per-frame transparency variance

	----------------------------------------------------------------------
	-- AUTO-EXPOSURE / CAMERA IRIS
	----------------------------------------------------------------------
	ExposureEnabled = true,

	ExposureAdaptSpeed = 1.5,     -- how fast the iris adapts. 1.0-1.5 = slow,
	                               -- cinematic ~2s recovery; 2.5-3.5 = snappy.

	OverexposurePeak = 0.2,       -- max brightness flash when hitting bright light
	OverexposureContrastLoss = 0.25, -- how washed-out the flash looks
	OverexposureDesaturation = 0.5,  -- color drain during the flash

	UnderexposureDip = 0.35,      -- max darkness dip when entering shadow/darkness
	UnderexposureContrast = 0.10, -- slight extra contrast in the dark dip

	MaxBloomIntensity = 0.5,      -- bloom strength while overexposed
	BloomThresholdBase = 1.2,     -- bloom threshold at rest
	BloomThresholdOver = 0.55,    -- bloom threshold at peak overexposure
	BloomSize = 24,               -- bloom spread, in pixels

	SunSensitivity = 1.0,         -- overall strength of the sun reaction
	SunDotThreshold = 0.86,       -- how directly you must face the sun
	                               -- (0.7 = wide/lenient, 0.95 = tight)
	SunRayLength = 4096,          -- sun occlusion raycast distance (studs)

	NeonSensitivity = 0.8,        -- strength of reaction to Neon surfaces
	LightSensitivity = 0.6,       -- strength of reaction to bright light sources
	BrightSurfaceRange = 60,      -- forward detection distance (studs)
	MinLightBrightness = 1.0,     -- lights below this brightness are ignored

	AmbientBaseline = 0.30,       -- assumed scene brightness with no sources (0-1)
	MaxSceneBrightness = 1.0,     -- clamp for the scene brightness estimate
}

--==============================================================================
-- INSTANCE / ATTRIBUTE NAMES
--==============================================================================
local GUI_NAME = "CinematicGrainGui"
local GRAIN_LABEL_NAME = "GrainLabel"
local COLOR_CORRECTION_NAME = "CinematicColorCorrection"
local BLOOM_NAME = "CinematicBloom"
local GRAIN_ATTRIBUTE = "CustomGrainTransparency"

--==============================================================================
-- STATE
--==============================================================================
local screenGui: ScreenGui? = nil
local grainLabel: ImageLabel? = nil
local colorCorrection: ColorCorrectionEffect? = nil
local bloom: BloomEffect? = nil

local connections: { RBXScriptConnection } = {}
local grainBaseTransparency: number = CONFIG.GrainTransparency
local grainIndex = 0
local grainAccumulator = 0
local adaptedBrightness: number = CONFIG.AmbientBaseline -- the "iris" state
local cleanedUp = false

--==============================================================================
-- SETUP — create every instance the effect needs
--==============================================================================

-- Destroys any leftover instances from a previous character spawn so the
-- effect never stacks duplicates.
local function destroyStaleInstances(playerGui: PlayerGui)
	local staleGui = playerGui:FindFirstChild(GUI_NAME)
	if staleGui then
		staleGui:Destroy()
	end
	local staleCC = Lighting:FindFirstChild(COLOR_CORRECTION_NAME)
	if staleCC then
		staleCC:Destroy()
	end
	local staleBloom = Lighting:FindFirstChild(BLOOM_NAME)
	if staleBloom then
		staleBloom:Destroy()
	end
end

local function createInstances(): boolean
	local playerGui = player:WaitForChild("PlayerGui", 6) :: PlayerGui?
	if not playerGui then
		return false
	end

	destroyStaleInstances(playerGui)

	-- Fullscreen grain overlay -------------------------------------------------
	local gui = Instance.new("ScreenGui")
	gui.Name = GUI_NAME
	gui.IgnoreGuiInset = true -- cover the full viewport, including top bar
	gui.DisplayOrder = 10 -- sit above default UI, below adjusted core UI
	gui.ResetOnSpawn = false
	gui.Parent = playerGui
	screenGui = gui

	-- The label is one tile larger than the screen so it can be shifted by a
	-- random pixel offset every grain frame without exposing an empty edge.
	-- This animates the noise even when only one tile-sized texture is used.
	local tile = CONFIG.GrainTileSize
	local label = Instance.new("ImageLabel")
	label.Name = GRAIN_LABEL_NAME
	label.Size = UDim2.new(1, tile, 1, tile)
	label.Position = UDim2.fromOffset(0, 0)
	label.BackgroundTransparency = 1
	label.ImageTransparency = grainBaseTransparency
	label.Image = CONFIG.GrainTextures[1]
	label.ScaleType = Enum.ScaleType.Tile -- keeps noise sharp at any resolution
	label.TileSize = UDim2.fromOffset(tile, tile)
	label.ImageRectSize = Vector2.new(tile, tile)
	label.Active = false
	label.ZIndex = 0
	label.Parent = gui
	grainLabel = label

	-- Auto-exposure post-processing --------------------------------------------
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = COLOR_CORRECTION_NAME
	cc.Brightness = 0
	cc.Contrast = 0
	cc.Saturation = 0
	cc.Parent = Lighting
	colorCorrection = cc

	local bl = Instance.new("BloomEffect")
	bl.Name = BLOOM_NAME
	bl.Intensity = 0
	bl.Size = CONFIG.BloomSize
	bl.Threshold = CONFIG.BloomThresholdBase
	bl.Parent = Lighting
	bloom = bl

	return true
end

--==============================================================================
-- FILM GRAIN SETTING — follows SYSTEM SETTINGS > FILM GRAIN live
--==============================================================================
local function readGrainSetting(): number
	local value = player:GetAttribute(GRAIN_ATTRIBUTE)
	if typeof(value) == "number" then
		return math.clamp(value, 0, 1)
	end
	return CONFIG.GrainTransparency
end

local function applyGrainSetting()
	grainBaseTransparency = readGrainSetting()
	local label = grainLabel
	if not label then
		return
	end
	-- 1.0 is the OFF preset: hide the layer entirely so the flicker
	-- cannot push faint grain back onto the screen.
	label.Visible = CONFIG.GrainEnabled and grainBaseTransparency < 1
	label.ImageTransparency = grainBaseTransparency
	grainAccumulator = 0
end

--==============================================================================
-- FILM GRAIN — animate the noise so it never looks static
--==============================================================================
local function updateGrain(label: ImageLabel)
	-- Cycle through the texture list so the grain pattern keeps changing.
	local textureCount = #CONFIG.GrainTextures
	if textureCount > 0 then
		grainIndex = (grainIndex % textureCount) + 1
		label.Image = CONFIG.GrainTextures[grainIndex]
	end

	-- Jump the whole tiled layer to a random pixel offset inside one tile.
	local tile = CONFIG.GrainTileSize
	label.Position = UDim2.fromOffset(-math.random(0, tile - 1), -math.random(0, tile - 1))

	-- Randomize the sampled sub-rect when the source texture is larger than
	-- a tile (no-op for tile-sized textures).
	local maxOffset = math.max(CONFIG.GrainTextureSize - tile, 0)
	if maxOffset > 0 then
		label.ImageRectOffset = Vector2.new(math.random(0, maxOffset), math.random(0, maxOffset))
	end

	-- Subtle transparency flicker makes the grain feel organic.
	local flicker = (math.random() - 0.5) * CONFIG.GrainTransparencyFlicker
	label.ImageTransparency = math.clamp(grainBaseTransparency + flicker, 0, 1)
end

--==============================================================================
-- AUTO-EXPOSURE — estimate scene brightness, then let the "iris" lag behind
--==============================================================================

-- Reusable raycast parameters (created once to avoid per-frame garbage).
local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Exclude
raycastParams.FilterDescendantsInstances = { character }

-- Returns range and brightness for supported light sources, nil otherwise.
local function getLightInfo(inst: Instance): (number?, number)
	if inst:IsA("PointLight") then
		return inst.Range, inst.Brightness
	elseif inst:IsA("SpotLight") then
		return inst.Range, inst.Brightness
	elseif inst:IsA("SurfaceLight") then
		return inst.Range, inst.Brightness
	end
	return nil, 0
end

-- Estimates how bright the scene the camera is currently looking at is,
-- on a 0..1 scale: sun visibility + neon surfaces + nearby light sources.
local function computeSceneBrightness(): number
	local cam = Workspace.CurrentCamera
	if not cam then
		return CONFIG.AmbientBaseline
	end

	local look = cam.CFrame.LookVector
	local origin = cam.CFrame.Position
	local brightness: number = CONFIG.AmbientBaseline

	-- 1) Looking toward the sun? ------------------------------------------------
	local sunDir = Lighting:GetSunDirection()
	local dot = look:Dot(sunDir)
	if dot > CONFIG.SunDotThreshold then
		-- Only count the sun if nothing (walls, roofs, terrain) blocks it.
		local sunHit = Workspace:Raycast(origin, sunDir * CONFIG.SunRayLength, raycastParams)
		if not sunHit then
			local facing = (dot - CONFIG.SunDotThreshold) / (1 - CONFIG.SunDotThreshold)
			brightness += facing * CONFIG.SunSensitivity
		end
	end

	-- 2) Bright surfaces straight ahead? ----------------------------------------
	local fwdHit = Workspace:Raycast(origin, look * CONFIG.BrightSurfaceRange, raycastParams)
	if fwdHit then
		local part = fwdHit.Instance
		local falloff = 1 - (fwdHit.Distance / CONFIG.BrightSurfaceRange)

		-- Neon material glows: react proportionally to closeness.
		if part:IsA("BasePart") and part.Material == Enum.Material.Neon then
			brightness += falloff * CONFIG.NeonSensitivity
		end

		-- Bright light sources attached to the hit part or its ancestors.
		local node: Instance? = part
		while node and node ~= Workspace do
			for _, child in node:GetChildren() do
				local range, lightBrightness = getLightInfo(child)
				if range and lightBrightness >= CONFIG.MinLightBrightness and fwdHit.Distance <= range then
					brightness += falloff * CONFIG.LightSensitivity
				end
			end
			node = node.Parent
		end
	end

	return math.clamp(brightness, 0, CONFIG.MaxSceneBrightness)
end

--==============================================================================
-- MAIN LOOP
--==============================================================================
local function onRenderStepped(dt: number)
	-- Grain: throttled to GrainFPS for a filmic stepped look.
	local label = grainLabel
	if label and label.Visible then
		local grainInterval = 1 / math.max(CONFIG.GrainFPS, 1)
		grainAccumulator += dt
		if grainAccumulator >= grainInterval then
			-- One visual update per render frame is enough; drop backlog.
			grainAccumulator %= grainInterval
			updateGrain(label)
		end
	end

	-- Auto-exposure: the iris lags behind the real scene brightness. The gap
	-- between them IS the effect: a positive gap = overexposure flash, a
	-- negative gap = underexposure dip. Both fade as the iris adapts.
	local cc = colorCorrection
	local bl = bloom
	if CONFIG.ExposureEnabled and cc and bl then
		local sceneBrightness = computeSceneBrightness()

		-- Frame-rate independent exponential smoothing.
		local alpha = 1 - math.exp(-CONFIG.ExposureAdaptSpeed * dt)
		adaptedBrightness += (sceneBrightness - adaptedBrightness) * alpha

		local exposureError = sceneBrightness - adaptedBrightness
		local over = math.max(exposureError, 0)
		local under = math.max(-exposureError, 0)

		cc.Brightness = over * CONFIG.OverexposurePeak - under * CONFIG.UnderexposureDip
		cc.Contrast = -over * CONFIG.OverexposureContrastLoss + under * CONFIG.UnderexposureContrast
		cc.Saturation = -over * CONFIG.OverexposureDesaturation

		bl.Intensity = over * CONFIG.MaxBloomIntensity
		bl.Threshold = CONFIG.BloomThresholdBase - over * (CONFIG.BloomThresholdBase - CONFIG.BloomThresholdOver)
	end
end

--==============================================================================
-- CLEANUP — zero leaks: disconnect everything, destroy everything we made
--==============================================================================
local function cleanup()
	if cleanedUp then
		return
	end
	cleanedUp = true

	for _, conn in connections do
		conn:Disconnect()
	end
	table.clear(connections)

	if screenGui then
		screenGui:Destroy()
		screenGui = nil
	end
	if colorCorrection then
		colorCorrection:Destroy()
		colorCorrection = nil
	end
	if bloom then
		bloom:Destroy()
		bloom = nil
	end
	grainLabel = nil
end

--==============================================================================
-- BOOT
--==============================================================================
if not createInstances() then
	warn("[CinematicCameraEffects] PlayerGui not found; effect disabled.")
	return
end

applyGrainSetting()

table.insert(connections, player:GetAttributeChangedSignal(GRAIN_ATTRIBUTE):Connect(applyGrainSetting))
table.insert(connections, RunService.RenderStepped:Connect(onRenderStepped))

-- The LocalScript is destroyed with the character, but connections and
-- Lighting effects would otherwise outlive it — clean them up explicitly.
table.insert(connections, script.Destroying:Connect(cleanup))
table.insert(connections, character.AncestryChanged:Connect(function(_: Instance, parent: Instance?)
	if not parent then
		cleanup()
	end
end))
