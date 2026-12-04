--!strict
--==============================================================================
-- environment (Script)
-- Location: ServerScriptService
--
-- Server-side lighting and atmosphere for the level, plus the global
-- "no jumping" rule for player characters (Space is remapped to interact).
--
-- Lighting set here replicates to every client. Keep Lighting free of an
-- Atmosphere instance: an Atmosphere disables the classic Fog values below.
--==============================================================================

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")

--==============================================================================
-- CONFIG — darkness balance. Tune these while playtesting dark corridors
-- with the helmet flashlight (T) both on and off.
--==============================================================================
local LIGHTING_CONFIG = {
	ClockTime = 0,                               -- midnight
	Brightness = 0.1,                            -- faint moonlight outdoors (0 = none)
	Ambient = Color3.fromRGB(12, 12, 14),        -- indoor fill: outlines readable, corners dark
	OutdoorAmbient = Color3.fromRGB(20, 20, 24), -- outdoor fill under the night sky
	EnvironmentDiffuseScale = 0,                 -- no sky light bounce
	EnvironmentSpecularScale = 0,                -- no sky reflections
	GlobalShadows = true,

	FogColor = Color3.fromRGB(0, 0, 0),          -- long sightlines fade to pure black
	FogStart = 40,                               -- studs: fog begins
	FogEnd = 160,                                -- studs: fully black
}

local JUMP_POWER = 0

--==============================================================================
-- LIGHTING
--==============================================================================
local function applyLighting()
	Lighting.ClockTime = LIGHTING_CONFIG.ClockTime
	Lighting.Brightness = LIGHTING_CONFIG.Brightness
	Lighting.Ambient = LIGHTING_CONFIG.Ambient
	Lighting.OutdoorAmbient = LIGHTING_CONFIG.OutdoorAmbient
	Lighting.EnvironmentDiffuseScale = LIGHTING_CONFIG.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = LIGHTING_CONFIG.EnvironmentSpecularScale
	Lighting.GlobalShadows = LIGHTING_CONFIG.GlobalShadows

	Lighting.FogColor = LIGHTING_CONFIG.FogColor
	Lighting.FogStart = LIGHTING_CONFIG.FogStart
	Lighting.FogEnd = LIGHTING_CONFIG.FogEnd
end

--==============================================================================
-- CHARACTER RULES — jumping is disabled for every player character
--==============================================================================
local function onCharacterAdded(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.UseJumpPower = true
	humanoid.JumpPower = JUMP_POWER
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(onCharacterAdded)
	local existingCharacter = player.Character
	if existingCharacter then
		task.spawn(onCharacterAdded, existingCharacter)
	end
end

--==============================================================================
-- BOOT
--==============================================================================
applyLighting()

Players.PlayerAdded:Connect(onPlayerAdded)
-- Players who joined before this script ran (common in Studio playtests).
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
