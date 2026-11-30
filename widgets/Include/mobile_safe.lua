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
--   local s = safe.get()   -- { left, right, top, bottom, ppp, edge, band } in view pixels
--
-- edge and band (BAR Mobile 0.22): panels docked to the side edges. The island sits in
-- the middle of one side (about 131 to 262 pt from the top on an iPhone 15, 15 to 50 pt
-- in from the edge, measured on docs/img/iphone15-real-screen-1.jpg) and the corners are
-- rounded (55 pt). A panel that stays below `band` px from the bottom can sit `edge` px
-- from the side (TouchEdgeInset, 16 pt: clear of the corner at the home indicator's
-- height); anything taller has to keep the full side inset. Never more than the safe
-- inset, so a desktop with TouchSafeArea 0 keeps panels at the edge.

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
		return { left = 0, right = 0, top = 0, bottom = 0, ppp = ppp, edge = 0, band = 100000 }
	end
	local function inset(side, key)
		return math.floor(Spring.GetConfigFloat(key, DEFAULTS[side]) * ppp + 0.5)
	end
	local out = {
		left = inset("left", "TouchSafeInsetLeft"),
		right = inset("right", "TouchSafeInsetRight"),
		top = inset("top", "TouchSafeInsetTop"),
		bottom = inset("bottom", "TouchSafeInsetBottom"),
		ppp = ppp,
	}
	local e = math.floor(Spring.GetConfigFloat("TouchEdgeInset", 16) * ppp + 0.5)
	out.edge = math.min(e, out.left, out.right)
	out.band = math.floor(Spring.GetConfigFloat("TouchIslandBandBottom", 126) * ppp + 0.5)
	return out
end

return M
