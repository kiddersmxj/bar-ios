-- The phone's safe area in view pixels, for BAR Mobile's HUD.
--
-- iPhone 15 in landscape: the Dynamic Island sits in one side edge and the screen
-- corners are rounded, so UIKit reports a 59 pt inset left and right (both, as the
-- phone can be turned either way), 21 pt at the bottom for the home indicator and
-- none at the top. The iOS app writes the real values into springsettings.cfg as
-- TouchSafeInsetLeft/Right/Top/Bottom (points) before the engine starts; these are
-- the iPhone 15's values when it has not. TouchSafeArea 0 turns every inset off,
-- which gives BAR's own layout back on a desktop.
--
-- Points become view pixels as in touch_input.lua: by the view height, so the
-- figures hold at any RenderScale. Docs: docs/touch-controls.md, Phone layout.
--
--   local safe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")
--   local s = safe.get()   -- { left, right, top, bottom, ppp } in view pixels

local M = {}

local DEFAULTS = { left = 59, right = 59, top = 0, bottom = 21 }

function M.pixelsPerPoint(vsy)
	local set = Spring.GetConfigFloat("TouchPixelsPerPoint", 0)
	if set > 0 then
		return set
	end
	return vsy / Spring.GetConfigFloat("TouchScreenHeightPoints", 393)
end

function M.enabled()
	return Spring.GetConfigInt("TouchSafeArea", 1) == 1
end

function M.get()
	local _, vsy = Spring.GetViewGeometry()
	local ppp = M.pixelsPerPoint(vsy)
	if not M.enabled() then
		return { left = 0, right = 0, top = 0, bottom = 0, ppp = ppp }
	end
	local function inset(side, key)
		return math.floor(Spring.GetConfigFloat(key, DEFAULTS[side]) * ppp + 0.5)
	end
	return {
		left = inset("left", "TouchSafeInsetLeft"),
		right = inset("right", "TouchSafeInsetRight"),
		top = inset("top", "TouchSafeInsetTop"),
		bottom = inset("bottom", "TouchSafeInsetBottom"),
		ppp = ppp,
	}
end

return M
