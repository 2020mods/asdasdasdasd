--!strict
-- Test-object handlers for instructor hints and mission objectives.
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local eventsFolder = ServerStorage:WaitForChild("Events")
local interactionTriggered = eventsFolder:WaitForChild("InteractionTriggered") :: BindableEvent
local actionNotifyEvent = ReplicatedStorage:WaitForChild("Events"):WaitForChild("ActionNotify") :: RemoteEvent

local hintActive = false
local TEST_OBJECTIVE_ID = "test_terminal_task"

interactionTriggered.Event:Connect(function(subject: Instance, player: Player, _hitPart: BasePart?)
	local objType = tostring(subject:GetAttribute("ObjectType") or subject.Name)

	if objType == "TestHint" or objType == "TestHintPart" then
		hintActive = not hintActive
		if hintActive then
			actionNotifyEvent:FireClient(player, {
				Command = "AddHint",
				Id = "demo_instructor_hint",
				Adornee = subject,
				Text = "TERMINAL NODE",
				SubText = "INSTRUCTOR HINT ACTIVE",
				IconType = "Alert",
				MaxDistance = 120,
				HideWithinDistance = 0,
				ShowDistance = true,
			})
			actionNotifyEvent:FireClient(player, "HINT ENABLED")
		else
			actionNotifyEvent:FireClient(player, {
				Command = "RemoveHint",
				Id = "demo_instructor_hint",
			})
			actionNotifyEvent:FireClient(player, "HINT DISABLED")
		end

	elseif objType == "TestObjectiveStart" or objType == "TestObjectiveStartPart" then
		actionNotifyEvent:FireClient(player, {
			Command = "SetObjective",
			Id = TEST_OBJECTIVE_ID,
			Text = "ACTIVATE NODE #3",
			Current = 0,
			Target = 1,
		})
		actionNotifyEvent:FireClient(player, "NEW OBJECTIVE ASSIGNED")

	elseif objType == "TestObjectiveComplete" or objType == "TestObjectiveCompletePart" then
		actionNotifyEvent:FireClient(player, {
			Command = "UpdateObjective",
			Id = TEST_OBJECTIVE_ID,
			Current = 1,
			Target = 1,
		})
		actionNotifyEvent:FireClient(player, {
			Command = "CompleteObjective",
			Id = TEST_OBJECTIVE_ID,
			AutoRemoveDelay = 5.0,
		})
	end
end)
