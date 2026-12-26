-- BAR Mobile UI kit: BAR's own panel look at phone size, and a shared panel registry.
--
-- Every phone panel (top bar, rail, menu, build grid, order column, selection strip)
-- draws with this kit and registers its rectangle here, so panels avoid each other and
-- the gesture layer knows which touches belong to a panel. Design: docs/mobile-ui-design.md.
--
--   local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")
--
-- The include returns WG.barMobileUI, creating it on first use, so every widget that
-- includes it shares one registry. Mobile HUD calls ui.update() every frame (hold timers).
--
-- UNITS. All rects are view pixels { x0, y0, x1, y1 }, y up, as GL draws. Sizes in the
-- design are points: ui.pt(n) turns points into pixels (same scale as touch_input.lua).
--   ui.safe()            -> { left, right, top, bottom, ppp } insets in pixels (mobile_safe.lua)
--   ui.safeRect()        -> { x0, y0, x1, y1 } the area inside the insets
--   ui.pt(n)             -> n points in pixels
--   ui.CELL, ui.GAP      -> 44, 3 (points); ui.cell() and ui.gap() give pixels.
--                           TouchCellSize 52 makes cells 52 pt (the Settings choice).
--   ui.HIT_SLOP          -> 4 pt: hit tests grow every rect by this, so a 44 pt cell
--                           takes touches over 52 pt.
--
-- REGISTRY
--   ui.registerPanel{ name, rect, z, visible, hidden, modal, press, tap, hold, drag,
--                     release, touch }
--     name     unique string; registering the same name again replaces it
--     rect     { x0, y0, x1, y1 } or function() return rect end (nil = hidden)
--     z        higher wins a touch where panels overlap (default 0; the menu uses 100)
--     visible  optional function() -> bool (kept as record.isVisible); hidden = true hides
--     modal    true: while shown, the panel takes every touch on screen (menu sheet)
--     press(x, y)            finger down on the panel (draw a pressed state)
--     tap(x, y)              lifted without moving 10 pt and before a hold fired
--     hold(x, y)             still for 0.4 s (fires once, while the finger is down)
--     drag(phase, x, y, x0, y0)  phase "start" | "move" | "end" | "cancel", after 10 pt
--                            of movement (dragPoints = n on the panel sets its own
--                            distance). "cancel": the system took the touch (iOS touch
--                            cancel, ui.pointerCancel); drop the drag, act on nothing
--     cancel(x, y)           optional: the system took the touch; put back whatever
--                            press or a drag changed (a slider). No tap follows
--     release(x, y)          finger up, always, after tap/hold/drag/cancel
--     touch(phase, id, x, y) optional: the panel takes raw per-finger phases itself
--                            ("down" | "move" | "up" | "hold" | "cancel") and the kit's
--                            tap/hold/drag timing is skipped for it
--     Returns the panel record. ui.setRect(name, rect), ui.unregisterPanel(name).
--   Every record carries, kept current by ui.panelAt/ui.panels/ui.hit: x0, y0, x1, y1
--   (nil when hidden), visible (bool), name, z, modal, and touch(phase, id, x, y),
--   which for panels without their own is the kit's adapter onto tap/hold/drag.
--   ui.panelAt(x, y) -> topmost record under the point (hit slop included), or nil
--   ui.panels()      -> list of all records
--   ui.getPanel(name) -> record or nil;  ui.getRect(name) -> rect or nil (nil when hidden)
--   ui.hit(x, y)      -> name, record (same as panelAt)
--   ui.isAbove(x, y)  -> true when a panel (or a modal one) takes this point
--   ui.overlaps(rect, except) -> names of shown panels the rect overlaps
--   ui.anchor(name, rect) / ui.anchor(name) -> publish or read a layout anchor
--     (Mobile HUD publishes "topbar", "minimap", "rail", "banner"; read them to lay out).
--
-- TOUCH ROUTING (touch_input.lua). A finger that comes down on a panel belongs to it
-- until it lifts: call record.touch("down", id, x, y), then "move" and "up" for that
-- finger, and do not emulate a mouse click for it. Other fingers stay free for the map,
-- so a held Queue works while the other hand taps the map. The kit times holds itself
-- in ui.update(); sending "hold" as well is harmless (it fires once).
--   ui.touching([id]) -> a finger (or that finger) is on a panel
--   ui.isPressed(name) -> true, x, y while a finger is on that panel
--   ui.downCount        -> how many fingers have come down on panels so far
--   ui.holdProgress(name) -> { {x0, y0, x, y, p}, ... } fingers on it not yet held or
--     dragging, p the fraction of the hold time gone (the gold hold ring)
--   ui.pointerDown(x, y[, id]) / pointerMove / pointerUp / pointerCancel([id]):
--     single-pointer shorthand; Mobile HUD forwards real mouse presses (desktop tests,
--     and SDL's touch mouse) with id "mouse".
--
-- DRAWING (call inside DrawScreen). opts tables are all optional.
--   ui.panel(x0, y0, x1, y1, { hang, corners = {tl,tr,br,bl}, skew, opacity })
--     FlowUI Element: cut corners, dark body, top gloss, thin inner outline, map blur
--     when BAR's GUI shader runs. hang = true drops the top corners (hangs from the edge).
--     skew = { tlx, blx, trx, brx } pixel shifts of each corner (top bar's 20 degree look).
--   ui.slant(h) -> the x shift of a 20 degree slant over height h (BAR's top bar)
--   ui.button(x0, y0, x1, y1, { label, labelColor, icon, iconAlpha, state, lights,
--             fontSize, danger, count, corners })
--     the label shrinks to fit the button's width (BAR Mobile 0.24; BAR's order menu fits
--     its cell text the same way), down to 9 pt; past that it breaks onto two lines at a
--     space (0.29). ui.fitLabel(label, widthPx, sizePt) -> sizePt, { line, ... }
--     state: nil | "pressed" | "armed" (white, dark text) | "lit" (gold tint and glow)
--            | "dim" (no target, faded) ; danger = stop red tint (Resign, Leave)
--     icon: texture path, drawn over the top 60% when label is set, centred otherwise
--     lights: { count = 2, on = 2, colors = { {r,g,b}, ... } } state lights at the bottom
--   ui.stateLights(x0, y0, x1, y1, count, on, colors)  ordermenu's lights on their own
--   ui.unitCell(x0, y0, x1, y1, { unitDefID, texture, count, group, queue, metal,
--             energy, selected, dim, groupIcon, radarIcon, zzz })
--     FlowUI Unit picture with cut corners; count bottom right; group number top left
--     (pale green); queue count in a dark tab top left; prices bottom right (metal white
--     over energy yellow); selected = gold tint and glow; zzz = idle builder marks.
--   ui.emptyCell(x0, y0, x1, y1, { label })  an empty slot (store a group)
--   ui.text(s, x, y, sizePt, { font = 1|2, color, align = "l"|"c"|"r", vcenter })
--   ui.textWidth(s, sizePt, font) -> pixels
--   ui.glow(x0, y0, x1, y1, color, sizePt)  soft outer glow (idle alert, selected)
--   ui.buildProgress(builderID) -> progress 0..1, seconds left (or nil), for what a
--     factory or builder is building now; nil when it builds nothing. The rate is the
--     observed one, smoothed, as BAR's BuildETA estimates; before it is known, the unit's
--     build time over the builder's speed
--   ui.progressCell(x0, y0, x1, y1, progress, secs)  BAR's grid menu progress sweep over
--     a cell (gui_gridmenu drawBuildProgress) and the time left in BAR's ETA green
--   ui.cached(key, sig, fn) draw fn through a display list kept per key, rebuilt when
--     the sig string changes (panel backgrounds); ui.uncache(key)
--
-- LOOKS AND SOUNDS
--   ui.color.gold, .white, .stop, .income, .expense, .storage, .metal, .energy,
--     .groupNumber, .cmd[name] (move, fight, attack, stop, reclaim, repair, patrol, guard ...)
--   ui.sound(kind)  "add" (queued), "rem" (removed), "order" (order button), "click"
--                   (top bar, rail, menu); BAR's own wav files, "ui" channel
--   ui.haptic(kind) Spring.TouchHaptic when the engine has it, else nothing
--   ui.unitPic(unitDefID) -> "#<id>", the engine's unit picture texture
--   ui.groupIcon(unitDefID) -> LuaUI/Images/groupicons/<group>.png or nil
--   ui.radarIcon(unitDefID) -> the radar icon file or nil
--   ui.cmdIcon(name) -> anims/icexuick_200/cursor<name>_0.png if the game has it
--
-- BANNER (one line under the top bar, drawn by Mobile HUD)
--   ui.setBanner(owner, { {text, color}, {text, color}, ... }, priority)
--   ui.clearBanner(owner).  Highest priority wins; ties go to the newest.

local existing = WG and WG.barMobileUI
if existing and existing.KIT_VERSION == 2 then
	return existing
end

local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")

local M = {}
M.KIT_VERSION = 2
M.CELL = 44
M.GAP = 3
M.HIT_SLOP = 4
M.TAP_TIME = 0.3
M.HOLD_TIME = 0.4
M.DRAG_POINTS = 10

local floor, max, min = math.floor, math.max, math.min
-- wall clock seconds (os.clock is CPU time, which runs fast on a busy multi-threaded engine)
local timerStart = Spring.GetTimer()
local function osClock()
	return Spring.DiffTimers(Spring.GetTimer(), timerStart)
end
M.now = osClock

--------------------------------------------------------------------------------
-- units

local safeCache, safeAt = nil, -1
function M.safe()
	local t = osClock()
	if not safeCache or t - safeAt > 0.5 then
		safeCache, safeAt = mobileSafe.get(), t
	end
	return safeCache
end

function M.ppp()
	return M.safe().ppp
end

function M.pt(n)
	return floor(n * M.safe().ppp + 0.5)
end

function M.cellPoints()
	local c = Spring.GetConfigInt("TouchCellSize", M.CELL)
	return (c == 52) and 52 or 44
end

function M.cell()
	return M.pt(M.cellPoints())
end

function M.gap()
	return M.pt(M.GAP)
end

function M.safeRect()
	local vsx, vsy = Spring.GetViewGeometry()
	local s = M.safe()
	return { s.left, s.bottom, vsx - s.right, vsy - s.top }
end

--------------------------------------------------------------------------------
-- colours: BAR's own (design doc, Art direction)

M.color = {
	white = { 1, 1, 1, 1 },
	text = { 0.92, 0.92, 0.92, 1 },
	gold = { 1, 215 / 255, 100 / 255, 1 },
	selected = { 1, 0.85, 0.2, 0.25 },
	stop = { 1, 0.3, 0.3, 1 },
	income = { 100 / 255, 210 / 255, 100 / 255, 1 },
	expense = { 210 / 255, 100 / 255, 100 / 255, 1 },
	storage = { 150 / 255, 150 / 255, 150 / 255, 1 },
	metal = { 1, 1, 1, 1 },
	energy = { 1, 1, 0, 1 },
	groupNumber = { 0.75, 1, 0.75, 1 },
	dimText = { 0.6, 0.6, 0.6, 1 },
	cmd = {
		move = { 0.64, 1, 0.64, 1 },
		stop = { 1, 0.3, 0.3, 1 },
		attack = { 1, 0.5, 0.35, 1 },
		areaattack = { 1, 0.35, 0.15, 1 },
		manualfire = { 1, 0.7, 0.7, 1 },
		patrol = { 0.73, 0.73, 1, 1 },
		fight = { 0.9, 0.5, 1, 1 },
		resurrect = { 1, 0.75, 1, 1 },
		guard = { 0.33, 0.92, 1, 1 },
		wait = { 0.7, 0.66, 0.6, 1 },
		repair = { 1, 0.95, 0.7, 1 },
		reclaim = { 0.86, 1, 0.86, 1 },
		restore = { 0.77, 1, 0.77, 1 },
		capture = { 1, 0.85, 0.22, 1 },
		settarget = { 1, 0.66, 0.35, 1 },
		areamex = { 0.93, 0.93, 0.93, 1 },
	},
}

--------------------------------------------------------------------------------
-- sounds and haptics

local SOUNDS = {
	add = "LuaUI/Sounds/buildbar_add.wav",
	rem = "LuaUI/Sounds/buildbar_rem.wav",
	order = "LuaUI/Sounds/buildbar_waypoint.wav",
	click = "LuaUI/Sounds/buildbar_click.wav",
}
local VOLUME = { add = 0.75, rem = 0.75, order = 0.6, click = 0.5 }

function M.sound(kind)
	local f = SOUNDS[kind]
	if f then
		Spring.PlaySoundFile(f, VOLUME[kind] or 0.6, "ui")
	end
end

function M.haptic(kind)
	if Spring.TouchHaptic and Spring.GetConfigInt("TouchHaptics", 1) == 1 then
		Spring.TouchHaptic(kind or "light")
	end
end

--------------------------------------------------------------------------------
-- game assets

function M.unitPic(unitDefID)
	return "#" .. unitDefID
end

local groupIconCache = {}
function M.groupIcon(unitDefID)
	local c = groupIconCache[unitDefID]
	if c == nil then
		local ud = UnitDefs[unitDefID]
		local g = ud and ud.customParams and ud.customParams.unitgroup
		local f = g and ("LuaUI/Images/groupicons/" .. g .. ".png")
		c = (f and VFS.FileExists(f)) and f or false
		groupIconCache[unitDefID] = c
	end
	return c or nil
end

local iconTypes
local radarCache = {}
function M.radarIcon(unitDefID)
	local c = radarCache[unitDefID]
	if c == nil then
		if iconTypes == nil then
			iconTypes = VFS.FileExists("gamedata/icontypes.lua") and VFS.Include("gamedata/icontypes.lua") or false
		end
		local ud = UnitDefs[unitDefID]
		local it = iconTypes and ud and iconTypes[ud.iconType]
		c = (it and it.bitmap) or false
		radarCache[unitDefID] = c
	end
	return c or nil
end

local cmdIconCache = {}
function M.cmdIcon(name)
	local c = cmdIconCache[name]
	if c == nil then
		local f = "anims/icexuick_200/cursor" .. string.lower(name) .. "_0.png"
		c = VFS.FileExists(f) and f or false
		cmdIconCache[name] = c
	end
	return c or nil
end

--------------------------------------------------------------------------------
-- fonts: BAR's font 1 (Poppins) for numbers and body, font 2 (Exo 2) for labels

local function getFont(which)
	if WG.fonts and WG.fonts.getFont then
		return (WG.fonts.getFont(which or 2, 1.6, 0.2, 1.3))
	end
end

function M.textWidth(s, sizePt, which)
	local font = getFont(which)
	local px = sizePt * M.ppp()
	if font then
		return font:GetTextWidth(s) * px
	end
	return #s * px * 0.55
end

local captured -- while M.cached builds a display list: the texts, drawn after the list

local function printOpts(opts)
	local align = opts and opts.align or "l"
	return (align == "c" and "c" or align == "r" and "r" or "") .. ((opts and opts.vcenter == false) and "o" or "vo")
end

function M.text(s, x, y, sizePt, opts)
	if captured then
		captured[#captured + 1] = { s, x, y, sizePt * M.ppp(), opts and opts.font or 2,
			opts and opts.color or M.color.text, printOpts(opts) }
		return
	end
	local font = getFont(opts and opts.font or 2)
	if not font then
		return
	end
	local c = opts and opts.color or M.color.text
	font:Begin()
	font:SetTextColor(c[1], c[2], c[3], c[4] or 1)
	font:Print(s, x, y, sizePt * M.ppp(), printOpts(opts))
	font:End()
end

-- Texts captured by M.cached, one font batch per font (a batch is a buffer upload and a
-- draw: on Zink each upload can end the render pass).
local function drawTexts(list)
	for which = 1, 2 do
		local font
		for i = 1, #list do
			local t = list[i]
			if t[5] == which then
				if not font then
					font = getFont(which)
					if not font then
						break
					end
					font:Begin()
				end
				local c = t[6]
				font:SetTextColor(c[1], c[2], c[3], c[4] or 1)
				font:Print(t[1], t[2], t[3], t[4], t[7])
			end
		end
		if font then
			font:End()
		end
	end
end

--------------------------------------------------------------------------------
-- drawing

local SKEW_TAN = math.tan(math.rad(20))
function M.slant(h)
	return h * SKEW_TAN
end

local function flow()
	local f = WG.FlowUI
	return f and f.initialized and f.Draw and f or nil
end

-- plain fallback when FlowUI has not started (never on a normal BAR start)
local function plainRect(x0, y0, x1, y1, c)
	gl.Color(c[1], c[2], c[3], c[4])
	gl.Rect(x0, y0, x1, y1)
end

function M.panel(x0, y0, x1, y1, opts)
	opts = opts or {}
	local f = flow()
	local c = opts.corners
	local tl, tr, br, bl = 1, 1, 1, 1
	if c then
		tl, tr, br, bl = c[1], c[2], c[3], c[4]
	elseif opts.hang then
		tl, tr = 0, 0
	end
	if f then
		f.Draw.Element(x0, y0, x1, y1, tl, tr, br, bl, nil, nil, nil, nil, opts.opacity, nil, nil, nil, nil, opts.skew)
	else
		plainRect(x0, y0, x1, y1, { 0.04, 0.04, 0.04, 0.7 })
	end
	-- map blur behind, when BAR's GUI shader runs (the phone widget set keeps it off to save
	-- memory, so on the phone this is the plain dark body)
	if WG["guishader"] and WG["guishader"].InsertRect and opts.blurName then
		WG["guishader"].InsertRect(x0, y0, x1, y1, opts.blurName)
	end
end

-- Draw through a display list kept per key, rebuilt when sig changes. For backgrounds that
-- only move on a layout change (FlowUI elements are many small quads):
--   ui.cached("rail.bg", x0 .. ":" .. y0, function() ui.panel(...) end)
-- Text does not draw from a display list on the phone's engine (font prints in a list came
-- out blank on Zink), so M.text calls made while the list is built are kept and printed
-- after it each time, batched per font.
local lists = {}
function M.cached(key, sig, fn)
	local l = lists[key]
	if not l or l.sig ~= sig then
		if l then
			gl.DeleteList(l.list)
		end
		local texts = {}
		captured = texts
		local ok, list = pcall(gl.CreateList, fn)
		captured = nil
		if not ok then
			error(list)
		end
		l = { sig = sig, list = list, texts = texts }
		lists[key] = l
	end
	gl.CallList(l.list)
	if #l.texts > 0 then
		drawTexts(l.texts)
	end
end

function M.uncache(key)
	local l = lists[key]
	if l then
		gl.DeleteList(l.list)
		lists[key] = nil
	end
end

-- soft outer glow: a few widening chamfered rings, fading out
function M.glow(x0, y0, x1, y1, color, sizePt)
	local s = M.pt(sizePt or 6)
	local c = color or M.color.gold
	local f = flow()
	local steps = 4
	for i = steps, 1, -1 do
		local d = s * i / steps
		local a = (c[4] or 1) * 0.16 * (1 - (i - 1) / steps)
		if f then
			f.Draw.RectRound(x0 - d, y0 - d, x1 + d, y1 + d, d + M.pt(3), 1, 1, 1, 1, { c[1], c[2], c[3], a }, { c[1], c[2], c[3], a })
		else
			plainRect(x0 - d, y0 - d, x1 + d, y1 + d, { c[1], c[2], c[3], a })
		end
	end
end

-- ordermenu's state lights (gui_ordermenu.lua drawStateLights): bars along the bottom,
-- 0.14 of the cell tall, exactly one lit: red for the first of two (off), green for the
-- second (on); red, yellow, green for three. The lit bar gets BAR's bar glow. `on` out of
-- range lights none (avoid it: a pair with neither lit reads as broken).
local GLOW_CENTER = ":l:LuaUI/Images/barglow-center.png"
local GLOW_EDGE = ":l:LuaUI/Images/barglow-edge.png"
function M.stateLights(x0, y0, x1, y1, count, on, colors)
	count = count or 2
	local w = x1 - x0
	local pad = max(1, M.pt(4))
	local h = max(3, floor((y1 - y0) * 0.14))
	local each = (w - pad * 2) / count
	local gap = max(1, floor(each * 0.12))
	local f = flow()
	for i = 1, count do
		local r, g, b, a
		local lit = i == on
		if lit then
			local cc = colors and colors[i]
			if cc then
				r, g, b, a = cc[1], cc[2], cc[3], 0.9
			elseif i == 1 then
				r, g, b, a = 1, 0.1, 0.1, 0.9
			elseif i == 2 and count ~= 2 then
				r, g, b, a = 1, 1, 0.1, 0.9
			else
				r, g, b, a = 0.1, 1, 0.1, 0.9
			end
		else
			r, g, b, a = 0, 0, 0, 0.45
		end
		local lx0 = floor(x0 + pad + each * (i - 1) + (i == 1 and 0 or gap / 2))
		local lx1 = floor(x0 + pad + each * i - (i == count and 0 or gap / 2))
		local ly0 = y0 + pad
		if f then
			f.Draw.RectRound(lx0, ly0, lx1, ly0 + h, h * 0.33, 1, 1, 1, 1, { r, g, b, a }, { r, g, b, a })
		else
			plainRect(lx0, ly0, lx1, ly0 + h, { r, g, b, a })
		end
		if lit then
			-- BAR's glow round a lit state light
			local gs = h * 2.5
			gl.Blending(GL.SRC_ALPHA, GL.ONE)
			gl.Color(r, g, b, 0.16)
			gl.Texture(GLOW_CENTER)
			gl.TexRect(lx0, ly0 - gs, lx1, ly0 + h + gs)
			gl.Texture(GLOW_EDGE)
			gl.TexRect(lx0 - gs * 2, ly0 - gs, lx0, ly0 + h + gs)
			gl.TexRect(lx1 + gs * 2, ly0 - gs, lx1, ly0 + h + gs)
			gl.Texture(false)
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		end
	end
end

-- A button label's size and lines (BAR Mobile 0.29): shrunk to fit the width as BAR's
-- order menu fits its cell text, but never under 9 pt, which stays readable on the phone
-- (docs/mobile-ui-design.md, Small fixes). A label still too wide at 9 pt breaks onto
-- two lines at the space nearest its middle; one word stays on one line at 9 pt and may
-- use the button's padding.
M.MIN_LABEL_PT = 9
function M.fitLabel(label, widthPx, sizePt)
	local room = widthPx - 2 * M.pt(3)
	local w = M.textWidth(label, sizePt, 2)
	if w <= room or w <= 0 then
		return sizePt, { label }
	end
	local fitted = sizePt * room / w
	if fitted >= M.MIN_LABEL_PT then
		return fitted, { label }
	end
	local best
	local mid = #label / 2
	for i in label:gmatch("() ") do
		if not best or math.abs(i - mid) < math.abs(best - mid) then
			best = i
		end
	end
	if best then
		local a, b = label:sub(1, best - 1), label:sub(best + 1)
		local wl = max(M.textWidth(a, sizePt, 2), M.textWidth(b, sizePt, 2))
		return max(M.MIN_LABEL_PT, min(sizePt, sizePt * room / wl)), { a, b }
	end
	return M.MIN_LABEL_PT, { label }
end

-- a button as gui_ordermenu.lua draws an order cell: thin light rim, dark body, gloss
function M.button(x0, y0, x1, y1, opts)
	opts = opts or {}
	local state = opts.state
	local f = flow()
	local pad = max(1, M.pt(1.5))
	local c = opts.corners or { 1, 1, 1, 1 }
	if state == "lit" then
		M.glow(x0, y0, x1, y1, M.color.gold, 5)
	end
	if f then
		local c1, c2
		if state == "armed" or state == "pressed" then
			local a = state == "armed" and 0.95 or 0.6
			c1, c2 = { 0.66, 0.66, 0.66, a }, { 1, 1, 1, a }
		else
			-- rim, then darken inside (ordermenu without the GUI shader)
			f.Draw.RectRound(x0, y0, x1, y1, (x1 - x0) * 0.04, c[1], c[2], c[3], c[4], { 0.33, 0.33, 0.33, 0.3 }, { 1, 1, 1, 0.3 })
			if opts.danger then
				c1, c2 = { 0.16, 0.05, 0.06, 0.9 }, { 0.3, 0.12, 0.13, 0.9 }
			elseif state == "lit" then
				c1, c2 = { 0.35, 0.28, 0.05, 0.9 }, { 0.55, 0.45, 0.12, 0.9 }
			else
				c1, c2 = { 0, 0, 0, 0.85 }, { 0, 0, 0, 0.85 }
			end
		end
		f.Draw.Button(x0 + pad, y0 + pad, x1 - pad, y1 - pad, c[1], c[2], c[3], c[4], 1, 1, 1, 1, nil, c1, c2, pad, 1)
	else
		plainRect(x0, y0, x1, y1, state == "armed" and { 0.9, 0.9, 0.9, 0.95 } or { 0.05, 0.05, 0.05, 0.85 })
	end

	local dim = state == "dim"
	local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
	local h = y1 - y0
	if opts.icon then
		local s = opts.label and h * 0.27 or h * 0.32
		local iy = opts.label and (y1 - h * 0.36) or cy
		gl.Color(1, 1, 1, (opts.iconAlpha or 0.9) * (dim and 0.4 or 1))
		gl.Texture(opts.icon)
		gl.TexRect(cx - s, iy - s, cx + s, iy + s)
		gl.Texture(false)
	end
	if opts.label then
		local col = opts.labelColor or (opts.danger and M.color.stop) or M.color.text
		if state == "armed" then
			col = { 0.08, 0.08, 0.08, 1 }
		elseif dim then
			col = { col[1] * 0.5, col[2] * 0.5, col[3] * 0.5, 1 }
		end
		local size, lines = M.fitLabel(opts.label, x1 - x0, opts.fontSize or 13)
		local ly = opts.icon and (y0 + h * (opts.lights and 0.3 or 0.2)) or (opts.lights and cy + h * 0.1 or cy)
		if #lines == 1 then
			M.text(lines[1], cx, ly, size, { font = 2, color = col, align = "c" })
		else
			local half = M.pt(size * 0.55)
			M.text(lines[1], cx, ly + half, size, { font = 2, color = col, align = "c" })
			M.text(lines[2], cx, ly - half, size, { font = 2, color = col, align = "c" })
		end
	end
	if opts.count then
		M.text(tostring(opts.count), x1 - M.pt(4), y0 + M.pt(9), 13, { font = 1, align = "r" })
	end
	if opts.lights then
		M.stateLights(x0, y0, x1, y1, opts.lights.count, opts.lights.on, opts.lights.colors)
	end
	gl.Color(1, 1, 1, 1)
end

-- a unit cell as gui_gridmenu.lua draws one: FlowUI Unit plus count, group, prices
function M.unitCell(x0, y0, x1, y1, opts)
	opts = opts or {}
	local f = flow()
	local tex = opts.texture or (opts.unitDefID and M.unitPic(opts.unitDefID))
	if opts.selected then
		M.glow(x0, y0, x1, y1, M.color.gold, 5)
	end
	local cs = max(1, floor((x1 - x0) * 0.06))
	if opts.dim then
		gl.Color(0.45, 0.45, 0.45, 0.9)
	else
		gl.Color(1, 1, 1, 1)
	end
	if f then
		local group = opts.groupIcon
		if group == nil and opts.unitDefID then
			group = M.groupIcon(opts.unitDefID)
		end
		local radar = opts.radarIcon -- off unless asked: at 44 pt it crowds the picture
		f.Draw.Unit(x0, y0, x1, y1, cs, 1, 1, 1, 1, 0.08, nil, nil, tex, radar or nil, group or nil, nil, nil)
	elseif tex then
		gl.Texture(tex)
		gl.TexRect(x0, y0, x1, y1)
		gl.Texture(false)
	end
	if opts.dim then
		gl.Color(0.05, 0.05, 0.05, 0.55)
		gl.Rect(x0, y0, x1, y1)
	end
	if opts.selected then
		local s = M.color.selected
		gl.Color(s[1], s[2], s[3], s[4])
		gl.Rect(x0, y0, x1, y1)
		gl.Color(1, 1, 1, 1)
	end
	if opts.zzz then
		local zc = { 0.85, 0.85, 0.85, opts.dim and 0.5 or 1 }
		M.text("z", x1 - M.pt(9), y1 - M.pt(9), 10, { font = 2, color = zc, align = "c" })
		M.text("z", x1 - M.pt(15), y1 - M.pt(15), 9, { font = 2, color = zc, align = "c" })
		M.text("z", x1 - M.pt(20), y1 - M.pt(21), 8, { font = 2, color = zc, align = "c" })
	end
	if opts.group then
		M.text(tostring(opts.group), x0 + M.pt(3), y1 - M.pt(8), 12, { font = 1, color = M.color.groupNumber })
	end
	if opts.queue and opts.queue ~= 0 then
		local s = tostring(opts.queue)
		local w = M.textWidth(s, 12, 1) + M.pt(6)
		gl.Color(0, 0, 0, 0.75)
		gl.Rect(x0, y1 - M.pt(16), x0 + w, y1)
		M.text(s, x0 + M.pt(3), y1 - M.pt(8), 12, { font = 1, color = M.color.groupNumber })
	end
	if opts.metal or opts.energy then
		if opts.energy then
			M.text(tostring(opts.energy), x1 - M.pt(3), y0 + M.pt(6), 9, { font = 1, color = M.color.energy, align = "r" })
		end
		if opts.metal then
			M.text(tostring(opts.metal), x1 - M.pt(3), y0 + M.pt(16), 9, { font = 1, color = M.color.metal, align = "r" })
		end
	end
	if opts.count then
		M.text(tostring(opts.count), x1 - M.pt(3), y0 + M.pt(9), 15, { font = 2, align = "r" })
	end
	gl.Color(1, 1, 1, 1)
end

function M.emptyCell(x0, y0, x1, y1, opts)
	local f = flow()
	if f then
		f.Draw.RectRound(x0, y0, x1, y1, max(1, floor((x1 - x0) * 0.06)), 1, 1, 1, 1, { 0.12, 0.1, 0.09, 0.8 }, { 0.16, 0.14, 0.13, 0.8 })
	else
		plainRect(x0, y0, x1, y1, { 0.12, 0.1, 0.09, 0.8 })
	end
	if opts and opts.label then
		M.text(opts.label, (x0 + x1) / 2, (y0 + y1) / 2, 15, { font = 1, color = M.color.dimText, align = "c" })
	end
end

--------------------------------------------------------------------------------
-- registry

local panels = {} -- name -> panel
local adapterFor -- defined with the touch routing below
local anchors = {}

function M.registerPanel(p)
	assert(type(p) == "table" and p.name, "registerPanel needs a name")
	p.z = p.z or 0
	if type(p.visible) == "function" then
		p.isVisible = p.visible
	end
	if p.touch == nil then
		p.touch = adapterFor(p)
	end
	panels[p.name] = p
	return p
end

function M.unregisterPanel(name)
	panels[name] = nil
end

function M.setRect(name, rect)
	local p = panels[name]
	if p then
		p.rect = rect
	end
end

function M.getPanel(name)
	return panels[name]
end

-- resolves a panel's rect now and mirrors it on the record (x0..y1, visible), the
-- shape the gesture layer reads
local function rectOf(p)
	local r
	if not (p.isVisible and not p.isVisible()) and not p.hidden then
		r = p.rect
		if type(r) == "function" then
			r = r()
		end
	end
	if r then
		p.x0, p.y0, p.x1, p.y1, p.visible = r[1], r[2], r[3], r[4], true
	else
		p.x0, p.y0, p.x1, p.y1, p.visible = nil, nil, nil, nil, false
	end
	return r
end

function M.getRect(name)
	local p = panels[name]
	return p and rectOf(p) or nil
end

-- every registered panel as a list of records, each with x0, y0, x1, y1 (its current
-- rect, or all nil when hidden), visible (bool), name, z, modal and touch
function M.panels()
	local out = {}
	for _, p in pairs(panels) do
		local r = rectOf(p)
		out[#out + 1] = p
	end
	return out
end

function M.anchor(name, rect)
	if rect ~= nil then
		anchors[name] = rect or nil
	end
	return anchors[name]
end

function M.hit(x, y)
	local slop = M.HIT_SLOP * M.ppp()
	local best, bestName
	for name, p in pairs(panels) do
		local r = rectOf(p)
		if r then
			local inside = p.modal
				or (x >= r[1] - slop and x <= r[3] + slop and y >= r[2] - slop and y <= r[4] + slop)
			if inside and (not best or p.z > best.z) then
				best, bestName = p, name
			end
		end
	end
	return bestName, best
end

function M.isAbove(x, y)
	return M.hit(x, y) ~= nil
end

function M.overlaps(rect, except)
	local out = {}
	for name, p in pairs(panels) do
		if name ~= except then
			local r = rectOf(p)
			if r and r[1] < rect[3] and r[3] > rect[1] and r[2] < rect[4] and r[4] > rect[2] then
				out[#out + 1] = name
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- touch routing: per finger, tap, hold, drag per panel

local touches = {} -- finger id -> { panel, x0, y0, x, y, t0, held, dragging }

local function call(fn, ...)
	if fn then
		local ok, err = pcall(fn, ...)
		if not ok then
			Spring.Echo("BAR Mobile UI: panel handler failed: " .. tostring(err))
		end
	end
end

local function fireHold(t)
	if not t.held and not t.dragging and t.panel.hold then
		t.held = true
		M.haptic("light")
		call(t.panel.hold, t.x, t.y)
	end
end

local function down(p, id, x, y)
	touches[id] = { panel = p, x0 = x, y0 = y, x = x, y = y, t0 = osClock() }
	M.downCount = (M.downCount or 0) + 1
	call(p.press, x, y)
end

local function move(id, x, y)
	local t = touches[id]
	if not t then
		return
	end
	t.x, t.y = x, y
	if not t.dragging and not t.held then
		local d = (t.panel.dragPoints or M.DRAG_POINTS) * M.ppp()
		if math.abs(x - t.x0) > d or math.abs(y - t.y0) > d then
			t.dragging = true
			call(t.panel.drag, "start", x, y, t.x0, t.y0)
		end
	elseif t.dragging then
		call(t.panel.drag, "move", x, y, t.x0, t.y0)
	end
end

local function up(id, x, y)
	local t = touches[id]
	if not t then
		return
	end
	touches[id] = nil
	x, y = x or t.x, y or t.y
	if t.dragging then
		call(t.panel.drag, "end", x, y, t.x0, t.y0)
	elseif not t.held then
		call(t.panel.tap, x, y)
	end
	call(t.panel.release, x, y)
end

-- The per-finger entry every panel record carries. A panel that brings its own
-- touch(phase, id, x, y) gets the phases directly; the others get tap/hold/drag from it.
adapterFor = function(p)
	return function(phase, id, x, y)
		id = id or 0
		if phase == "down" then
			down(p, id, x, y)
		elseif phase == "move" then
			move(id, x, y)
		elseif phase == "up" then
			up(id, x, y)
		elseif phase == "hold" then
			local t = touches[id]
			if t then
				fireHold(t)
			end
		elseif phase == "cancel" then
			-- a cancelled touch acts on nothing: no tap, a drag gets "cancel" instead
			-- of its drop, and the panel puts back what press or a drag changed
			local t = touches[id]
			if t then
				touches[id] = nil
				x, y = x or t.x, y or t.y
				if t.dragging then
					call(p.drag, "cancel", x, y, t.x0, t.y0)
				end
				call(p.cancel, x, y)
				call(p.release, x, y)
			end
		end
	end
end

-- panelAt(x, y) -> the panel record under the point (topmost), or nil. The record has
-- x0, y0, x1, y1 (its current rect), name, z, modal, and touch(phase, id, x, y) with
-- phase "down" | "move" | "up" | "hold" | "cancel". The kit times holds itself too
-- (ui.update), so sending "hold" is optional; a hold fires once either way.
function M.panelAt(x, y)
	local _, p = M.hit(x, y)
	return p
end

-- Simple single-finger forms (Mobile HUD's mouse path uses these): id 0
function M.pointerDown(x, y, id)
	local _, p = M.hit(x, y)
	if not p then
		return false
	end
	p.touch("down", id or "mouse", x, y)
	return true
end

function M.pointerMove(x, y, id)
	local t = touches[id or "mouse"]
	if t then
		t.panel.touch("move", id or "mouse", x, y)
	end
end

function M.pointerUp(x, y, id)
	local t = touches[id or "mouse"]
	if t then
		t.panel.touch("up", id or "mouse", x, y)
	end
end

function M.pointerCancel(id)
	for fid, t in pairs(touches) do
		if id == nil or fid == id then
			t.panel.touch("cancel", fid, t.x, t.y)
		end
	end
end

-- true while any finger (or the mouse) is on a panel; with id, that finger only
function M.touching(id)
	if id ~= nil then
		return touches[id] ~= nil
	end
	return next(touches) ~= nil
end

-- the fingers on a panel that have not yet held or dragged, for a hold ring:
-- { { x0, y0, x, y, progress 0..1 of the hold time }, ... }
function M.holdProgress(name)
	local out, now = {}, osClock()
	for _, t in pairs(touches) do
		if t.panel.name == name and not t.held and not t.dragging then
			out[#out + 1] = { t.x0, t.y0, t.x, t.y, min(1, (now - t.t0) / M.HOLD_TIME) }
		end
	end
	return out
end

-- is this panel under a finger now (for a pressed look)
function M.isPressed(name)
	for _, t in pairs(touches) do
		if t.panel.name == name then
			return true, t.x, t.y
		end
	end
	return false
end

function M.update()
	local now = osClock()
	for _, t in pairs(touches) do
		if not t.held and not t.dragging and now - t.t0 >= M.HOLD_TIME then
			fireHold(t)
		end
	end
end

--------------------------------------------------------------------------------
-- build progress and time left (factories, BAR Mobile 0.24)

local etaOf = {} -- buildee unitID -> { t, p, rate, used }
local etaSweep = 0

function M.buildProgress(builderID)
	local buildee = builderID and Spring.GetUnitIsBuilding(builderID)
	if not buildee then
		return nil
	end
	local being, p = Spring.GetUnitIsBeingBuilt(buildee)
	if not being or not p then
		return nil
	end
	local gs = Spring.GetGameSeconds()
	local e = etaOf[buildee]
	if not e then
		e = { t = gs, p = p }
		etaOf[buildee] = e
		-- first guess: the build time over the builder's speed (no stall)
		local ud = UnitDefs[Spring.GetUnitDefID(buildee) or -1]
		local bd = UnitDefs[Spring.GetUnitDefID(builderID) or -1]
		if ud and bd and (bd.buildSpeed or 0) > 0 and (ud.buildTime or 0) > 0 then
			e.rate = bd.buildSpeed / ud.buildTime
		end
	elseif gs - e.t >= 0.5 then
		local r = (p - e.p) / (gs - e.t)
		if r > 0 then
			e.rate = e.rate and (0.5 * e.rate + 0.5 * r) or r
		end
		e.t, e.p = gs, p
	end
	e.used = gs
	-- forget buildees not asked about for 10 s
	if gs - etaSweep > 10 then
		etaSweep = gs
		for id, v in pairs(etaOf) do
			if gs - (v.used or 0) > 10 then
				etaOf[id] = nil
			end
		end
	end
	local secs = e.rate and e.rate > 0 and (1 - p) / e.rate or nil
	return p, secs
end

local ETA_GREEN = { 0.1, 1, 0.1, 1 }
function M.formatEta(secs)
	secs = math.max(0, math.floor(secs + 0.5))
	return string.format("%02d:%02d", math.floor(secs / 60), secs % 60)
end

function M.progressCell(x0, y0, x1, y1, progress, secs)
	local f = flow()
	if f and f.Draw.RectRoundProgress and progress then
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		local pad = max(1, floor((x1 - x0) * 0.06))
		f.Draw.RectRoundProgress(x0 + pad, y0 + pad, x1 - pad, y1 - pad, (x1 - x0) * 0.03, 1 - progress, { 0.08, 0.08, 0.08, 0.6 })
	end
	if secs then
		local s = M.formatEta(secs)
		local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
		local w = M.textWidth(s, 11, 1) + M.pt(6)
		gl.Color(0, 0, 0, 0.7)
		gl.Rect(cx - w / 2, cy - M.pt(8), cx + w / 2, cy + M.pt(8))
		M.text(s, cx, cy, 11, { font = 1, color = ETA_GREEN, align = "c" })
	end
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- banner

local banners = {}
local bannerSeq = 0

function M.setBanner(owner, segments, priority)
	bannerSeq = bannerSeq + 1
	banners[owner] = { segments = segments, priority = priority or 0, seq = bannerSeq }
end

function M.clearBanner(owner)
	banners[owner] = nil
end

function M.currentBanner()
	local best
	for _, b in pairs(banners) do
		if not best or b.priority > best.priority or (b.priority == best.priority and b.seq > best.seq) then
			best = b
		end
	end
	return best and best.segments or nil
end

if WG then
	WG.barMobileUI = M
end
return M
