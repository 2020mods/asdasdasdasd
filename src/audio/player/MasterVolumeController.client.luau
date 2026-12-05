--!strict
-- StarterPlayerScripts: one master bus, preserving each sound/group's own volume.
-- Covers legacy Sound objects, including sounds created after settings change.
local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local player = Players.LocalPlayer

local master = Instance.new("SoundGroup")
master.Name = "GameMasterVolume"
master.Parent = SoundService
local connections: { RBXScriptConnection } = {}
local soundConnections: { [Sound]: RBXScriptConnection } = {}
local groupConnections: { [SoundGroup]: RBXScriptConnection } = {}
local routedSounds: { [Sound]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local routedGroups: { [SoundGroup]: Instance } = setmetatable({}, { __mode = "k" }) :: any
local cleaned = false

local function applySetting()
	local volume = player:GetAttribute("MasterVolume")
	master.Volume = if typeof(volume) == "number" and volume == volume and math.abs(volume) < math.huge
		then math.clamp(volume, 0, 1) else 1
end

local function route(instance: Instance)
	if cleaned then return end
	if instance:IsA("Sound") then
		if soundConnections[instance] then return end
		local function applyRoute()
			if instance.SoundGroup == nil then
				routedSounds[instance] = true
				instance.SoundGroup = master
			end
		end
		soundConnections[instance] = instance:GetPropertyChangedSignal("SoundGroup"):Connect(applyRoute)
		applyRoute()
	elseif instance:IsA("SoundGroup") and instance ~= master then
		if groupConnections[instance] then return end
		local function applyRoute()
			-- Nest only top-level groups: nested groups must not multiply master twice.
			if instance.Parent == SoundService then
				routedGroups[instance] = SoundService
				instance.Parent = master
			end
		end
		groupConnections[instance] = instance.AncestryChanged:Connect(applyRoute)
		applyRoute()
	end
end

local function untrack(instance: Instance)
	if instance:IsA("Sound") then
		local connection = soundConnections[instance]
		if connection then connection:Disconnect() end
		soundConnections[instance] = nil
	elseif instance:IsA("SoundGroup") then
		local connection = groupConnections[instance]
		if connection then connection:Disconnect() end
		groupConnections[instance] = nil
	end
end

local function cleanup()
	if cleaned then return end
	cleaned = true
	for _, connection in ipairs(connections) do connection:Disconnect() end
	for _, connection in pairs(soundConnections) do connection:Disconnect() end
	for _, connection in pairs(groupConnections) do connection:Disconnect() end
	table.clear(soundConnections)
	table.clear(groupConnections)
	for sound in pairs(routedSounds) do
		if sound.Parent and sound.SoundGroup == master then sound.SoundGroup = nil end
	end
	for group, originalParent in pairs(routedGroups) do
		if group.Parent == master then group.Parent = originalParent end
	end
	master:Destroy()
end

applySetting()
table.insert(connections, player:GetAttributeChangedSignal("MasterVolume"):Connect(applySetting))
table.insert(connections, game.DescendantAdded:Connect(route))
table.insert(connections, game.DescendantRemoving:Connect(untrack))
table.insert(connections, script.Destroying:Connect(cleanup))
for _, instance in ipairs(game:GetDescendants()) do route(instance) end
