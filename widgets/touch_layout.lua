-- BAR's interface set up for a phone.
--
-- BAR Mobile's default widget config, done with BAR's own mechanisms so no BAR
-- widget is forked for it:
--   * GetInfo `replaces` switches off the widgets below while this one runs.
--     BAR remembers what was replaced and turns them back on if this widget is
--     switched off in the widget selector.
--   * Once per write dir, the order menu hides the commands a touch gesture or
--     button already gives (BAR's own per-command switch, kept in its config),
--     and blueprints leave the order menu (BAR's ShowBlueprintUI setting).
--
-- Sizes and the reasons are in docs/touch-controls.md.

local widget = widget ---@type Widget

-- Keyboard or mouse only, or they cover the map for no gain on a phone.
local REPLACED = {
	"Keybind/Mouse Info", -- key list window, and its Keys button in the top bar
	"Changelog Info", -- the Changes button in the top bar
	"Tooltip", -- hover tooltips: the cursor stays where the last finger lifted, so they linger
	"Mouse Buildspacing", -- mouse buttons 4 and 5
	"Camera Anchors", -- key bindings only
	"CameraFlip", -- ctrl+shift+o
	"Overview Camera TAB hold & release", -- the tab key
	"Show Orders", -- hold shift+meta
	"CommandInsert", -- space+shift
	"Build Split", -- shift+space
	"Unit Groups", -- ctrl+number groups, and their panel at the bottom
	-- stacked on the player list, which Mobile HUD folds into a button; the clock
	-- line (Game Info) and the music bar come back with the list
	"AdvPlayersList Mascot",
	"AdvPlayersList Unit Totals",
	"Ecostats", -- allies' income bars on the right edge, under the menu button
}

-- Order menu commands with a touch path of their own: a long press gives the
-- context order (move, guard, repair), and the touch buttons give Fight and Stop.
local HIDDEN_ORDERS = { "Move", "Stop", "Fight", "Guard", "Repair" }

-- Bump when the once-per-write-dir defaults change, so they apply again.
local DEFAULTS_VERSION = 1

function widget:GetInfo()
	return {
		name = "Touch Layout",
		desc = "Sets BAR's interface up for a phone: switches off keyboard helpers, trims the order menu",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		replaces = REPLACED,
	}
end

local appliedVersion = 0

local function applyDefaults()
	if not (WG.ordermenu and WG.ordermenu.setDisabledCmd) then
		return false
	end
	for _, name in ipairs(HIDDEN_ORDERS) do
		WG.ordermenu.setDisabledCmd({ name, true })
	end
	Spring.SetConfigInt("ShowBlueprintUI", 0)
	appliedVersion = DEFAULTS_VERSION
	Spring.Echo("Touch Layout: order menu defaults applied")
	return true
end

function widget:Update()
	-- after the order menu has started, so its API is there
	if appliedVersion >= DEFAULTS_VERSION or applyDefaults() then
		widgetHandler:RemoveCallIn("Update")
	end
end

function widget:GetConfigData()
	return { appliedVersion = appliedVersion }
end

function widget:SetConfigData(data)
	appliedVersion = tonumber(data.appliedVersion) or 0
end
