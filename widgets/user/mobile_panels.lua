-- Mobile Panels: says where BAR's own windows are, so the engine sends a finger there as the
-- mouse.
--
-- On the user widget path the engine turns a finger into a real click only where a LuaUI
-- widget answers IsAbove (touch patch v2, touch to mouse). BAR's panels define no IsAbove,
-- so the BAR windows a phone still shows got no clicks. This widget answers for them:
--   * the settings window (Mobile HUD's Game settings): the whole view while it is open, as
--     BAR's window takes every press then (a release outside it closes it)
--   * the chat while its text input is open: the whole view, as BAR's chat takes the
--     presses then (its input, mode button, emoji picker) and a press elsewhere closes it
--   * after the game ends: the whole view, for BAR's end screen (awards: Leave, graphs)
-- Our own panels keep their fingers through Spring.SetTouchRegions, which the engine checks
-- first. The rest of BAR's interface is replaced on this path (docs/touch-controls.md,
-- Touch as BAR user widgets) or answers IsAbove itself (Mobile Minimap); the pregame needs
-- nothing (the engine's pregame rule).

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Panels",
		desc = "Answers IsAbove for BAR's settings window, chat input and end screen, so a finger there is a click",
		author = "kiddersmxj",
		date = "2026-12-30",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local gameOver = false

-- which BAR window takes a finger at x, y now, or nil
local function windowAt()
	if Spring.IsGUIHidden() then
		return nil
	end
	local options = WG.options
	if options and options.isvisible and options.isvisible() then
		return "settings"
	end
	local chat = WG.chat
	if chat and chat.isInputActive and chat.isInputActive() then
		return "chat"
	end
	if gameOver then
		return "end"
	end
	return nil
end

function widget:IsAbove(x, y)
	return windowAt() ~= nil
end

function widget:GameOver()
	gameOver = true
end

function widget:Initialize()
	WG.mobilePanels = { windowAt = windowAt }
end

function widget:Shutdown()
	WG.mobilePanels = nil
end
