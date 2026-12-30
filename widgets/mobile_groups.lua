-- The right side for BAR on a phone (shortcuts v2, BAR Mobile 0.25): control groups,
-- the shortcuts, the group panel, card drags and the first time hints.
--
-- docs/mobile-ui-design.md, Shortcuts, idle builders and control groups. Drawn with the
-- BAR Mobile UI kit, bottom right, where the order row is with a selection:
--   * nothing selected: the control groups (BAR's unit groups panel, gui_unitgroups.lua:
--     the commonest types stacked, the group number in pale green, the size), then the
--     shortcuts: the commander's picture, All units, Damaged (BAR's ctrl+E, alt+Q).
--   * after a tap on a group or a shortcut they stay 0.9 s before the order row
--     (Mobile Orders) takes the place, so "tap again" lands on the same cell.
--   * a group: tap selects it, tap again moves the camera to it; hold opens the group
--     panel; drag onto the map ungroups it.
--   * the group panel stands on the groups: one card per unit type with its count. Tap a
--     type: select those; tap again: camera. Hold a type: a how-many slider with Select N
--     and Take out N. Drag a type off: it leaves the group (onto another group: it moves
--     there; onto +: a new group). A tap on the map or on the open group closes it.
--   * while a card, Deselect, a group or a type is dragged the groups and a + with the
--     next free number show here, the banner says what letting go does, and the drop
--     is taken here (WG.mobileGroups.beginDrag / moveDrag / endDrag).
-- Groups are the engine's own control groups (Spring.SetUnitGroup, GetGroupList,
-- GetGroupUnits): the ones ctrl+number makes on the desktop, BAR's unit groups panel
-- shows and BAR's autogroup widget fills. Nothing is kept in a list of our own.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Groups",
		desc = "Phone control groups, shortcuts, group panel and card drags",
		author = "kiddersmxj",
		date = "2026-12-18",
		license = "GNU GPL, v2 or later",
		layer = -1999999, -- drawn over the strip (the dragged card), input before it
		enabled = true,
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local spGetSelectedUnits = Spring.GetSelectedUnits
local spSelectUnitArray = Spring.SelectUnitArray
local spGetGroupList = Spring.GetGroupList
local spGetGroupUnits = Spring.GetGroupUnits
local spSetUnitGroup = Spring.SetUnitGroup
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition

local LINGER = 0.9 -- s the groups stay after a tap that selects
local LINGER_CAMERA = 0.35 -- after a tap that only moves the camera
local LINGER_DROP = 1.6 -- after a drop onto a group or +, the group flashing
local GROUP_W = 1.3 -- a group cell is this many cells wide, so three types fan out
local KEY_W = 62 -- pt, All units and Damaged
local GROUP_ORDER = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 0 }

local now = ui.now

local isCommander, isMobile = {}, {}
for udid, ud in pairs(UnitDefs) do
	if ud.customParams and ud.customParams.iscommander then
		isCommander[udid] = true
	end
	if ud.canMove and not ud.isBuilding and not ud.isFactory then
		isMobile[udid] = true
	end
end

--------------------------------------------------------------------------------
-- helpers

local function active()
	return Spring.GetGameFrame() > 0 and not Spring.GetSpectatingState()
end

local function groupUnits(gid)
	return spGetGroupUnits(gid) or {}
end

local function groupIds()
	local list = spGetGroupList() or {}
	local out = {}
	for _, gid in ipairs(GROUP_ORDER) do
		if (list[gid] or 0) > 0 then
			out[#out + 1] = gid
		end
	end
	return out
end

local function freeGroup()
	local list = spGetGroupList() or {}
	for _, gid in ipairs(GROUP_ORDER) do
		if (list[gid] or 0) == 0 then
			return gid
		end
	end
end

-- the types in a set of units, commonest first: { {udid, count, units}, ... }
local function typesOf(units)
	local by, out = {}, {}
	for _, u in ipairs(units) do
		local d = spGetUnitDefID(u)
		if d then
			local t = by[d]
			if not t then
				t = { udid = d, count = 0, units = {} }
				by[d] = t
				out[#out + 1] = t
			end
			t.count = t.count + 1
			t.units[#t.units + 1] = u
		end
	end
	table.sort(out, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.udid < b.udid
	end)
	return out
end

local function sameSet(a, b)
	if #a ~= #b or #a == 0 then
		return false
	end
	local s = {}
	for _, u in ipairs(a) do
		s[u] = true
	end
	for _, u in ipairs(b) do
		if not s[u] then
			return false
		end
	end
	return true
end

local function viewCentre()
	local vsx, vsy = Spring.GetViewGeometry()
	local _, pos = Spring.TraceScreenRay(math.floor(vsx / 2), math.floor(vsy / 2), true)
	if pos then
		return pos[1], pos[3]
	end
	local cx, _, cz = Spring.GetCameraPosition()
	return cx, cz
end

local function nearestFirst(units)
	local ox, oz = viewCentre()
	local d, out = {}, {}
	for i, u in ipairs(units) do
		local x, _, z = spGetUnitPosition(u)
		d[u] = x and ((x - ox) ^ 2 + (z - oz) ^ 2) or math.huge
		out[i] = u
	end
	table.sort(out, function(a, b) return d[a] < d[b] end)
	return out
end

local function centreOn(units)
	local sx, sz, n = 0, 0, 0
	for _, u in ipairs(units) do
		local x, _, z = spGetUnitPosition(u)
		if x then
			sx, sz, n = sx + x, sz + z, n + 1
		end
	end
	if n > 0 then
		local x, z = sx / n, sz / n
		Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0.3)
	end
end

local function unitName(udid, n)
	local ud = UnitDefs[udid]
	local name = ud and (ud.translatedHumanName or ud.humanName) or "unit"
	if n ~= 1 and not name:find("s$") then
		name = name .. "s"
	end
	return name
end

local function ownUnits(filter)
	local out = {}
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		if not Spring.GetUnitIsBeingBuilt(u) and filter(u, spGetUnitDefID(u)) then
			out[#out + 1] = u
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- state

local lingerUntil = 0
local editor -- { gid, type = udid or nil, n }
local drag -- { pl = { what, units, udid, gid }, x, y, target, text, red }
local flash = {} -- gid -> time the flash ends
local hint -- { key, rect, lines, shownAt }

local function linger(s)
	lingerUntil = math.max(lingerUntil, now() + s)
end

-- what the right side shows: "drop" while something is dragged, "groups" with nothing
-- selected, the group panel open or just after a tap here, nil for the order row
local function mode()
	if not active() then
		return nil
	end
	if drag then
		return "drop"
	end
	if editor or #spGetSelectedUnits() == 0 or now() < lingerUntil then
		return "groups"
	end
	return nil
end

-- tap: select; tap again (the selection is that already): camera
local function selectOrCentre(units)
	if #units == 0 then
		return
	end
	if sameSet(spGetSelectedUnits(), units) then
		centreOn(units)
		linger(LINGER_CAMERA)
	else
		spSelectUnitArray(units)
		linger(LINGER)
	end
	ui.sound("click")
	ui.haptic("light")
end

--------------------------------------------------------------------------------
-- layout

local cells = {} -- the right side: { kind = "group" | "plus" | "com" | "all" | "damaged", ... }
local rightRect
local ecells = {} -- the group panel: { kind = "etype" | "slider" | "select" | "out", ... }
local editorRect, editorHead, slider
local rightSig, editorSig = "", ""

local function layout()
	cells, ecells, rightRect, editorRect, slider = {}, {}, nil, nil, nil
	local m = mode()
	if not m then
		editor = nil
		rightSig, editorSig = "", ""
		return
	end
	local vsx = Spring.GetViewGeometry()
	local safe = ui.safe()
	local size, gap, pad = ui.cell(), ui.gap(), ui.pt(3)
	local segGap = ui.pt(8)
	local y0 = safe.bottom + ui.pt(2) + pad
	local y1 = y0 + size
	local right = vsx - (safe.edge or safe.right) - pad
	local leftLimit = (safe.edge or safe.left) + 3 * size
	local gw = math.floor(size * GROUP_W)
	local x = right

	local function place(c, w)
		c.x1, c.x0, c.y0, c.y1 = x, x - w, y0, y1
		x = x - w - gap
		cells[#cells + 1] = c
	end

	local ids = groupIds()
	local segs = {}
	if m == "groups" then
		place({ kind = "damaged" }, ui.pt(KEY_W))
		place({ kind = "all" }, ui.pt(KEY_W))
		local coms = ownUnits(function(_, d) return isCommander[d] end)
		if #coms > 0 then
			place({ kind = "com", udid = spGetUnitDefID(coms[1]), units = coms }, size)
		end
		segs[#segs + 1] = { x0 = x + gap - pad, x1 = right + pad }
		x = x + gap - segGap - 2 * pad
	end
	local gx1 = x
	-- groups right to left, so the lowest number ends up leftmost
	local list = {}
	if m == "drop" then
		local free = freeGroup()
		if free then
			list[#list + 1] = { kind = "plus", gid = free }
		end
	end
	for i = #ids, 1, -1 do
		local units = groupUnits(ids[i])
		list[#list + 1] = { kind = "group", gid = ids[i], count = #units, types = typesOf(units) }
	end
	local placed = 0
	for _, c in ipairs(list) do
		local w = c.kind == "plus" and size or gw
		if x - w < leftLimit then
			break
		end
		place(c, w)
		placed = placed + 1
	end
	if placed > 0 then
		segs[#segs + 1] = { x0 = x + gap - pad, x1 = gx1 + pad }
	end
	if #segs > 0 then
		local x0 = segs[#segs].x0
		rightRect = { x0, y0 - pad, right + pad, y1 + pad }
	end
	local parts = { m }
	for _, s in ipairs(segs) do
		parts[#parts + 1] = s.x0 .. ":" .. s.x1
	end
	local t = now()
	for _, c in ipairs(cells) do
		local tp = {}
		for i = 1, math.min(3, c.types and #c.types or 0) do
			tp[#tp + 1] = c.types[i].udid
		end
		parts[#parts + 1] = table.concat({ c.kind, c.x0, c.gid or "", c.count or "", c.udid or "",
			table.concat(tp, "/"), tostring((flash[c.gid or -1] or 0) > t) }, ",")
	end
	rightSig = table.concat(parts, ";")
	cells.segs = segs

	-- the group panel, standing on the groups
	if editor then
		local units = groupUnits(editor.gid)
		local types = typesOf(units)
		if #types == 0 then
			editor = nil
		else
			editor.total = #units
			if editor.type then
				local found
				for _, tt in ipairs(types) do
					if tt.udid == editor.type then
						found = tt
					end
				end
				if not found then
					editor.type = nil
				else
					editor.max = found.count
					editor.n = math.max(1, math.min(editor.n or found.count, found.count))
				end
			end
			local pe, head = ui.pt(8), ui.pt(18)
			local w = math.max(ui.pt(300), 2 * pe + #types * (size + gap) - gap)
			w = math.min(w, vsx * 0.6)
			local open = editor.type ~= nil
			local h = pe + head + size + pe + (open and (ui.pt(6) + size + ui.pt(6) + size + pe) or 0)
			local base = (rightRect and rightRect[4] or y1) + ui.pt(8)
			local ex1 = right + pad
			editorRect = { ex1 - w, base, ex1, base + h }
			local top = base + h
			editorHead = { x0 = ex1 - w + pe, x1 = ex1 - pe, y = top - pe - head / 2 }
			local cy1 = top - pe - head
			for i, tt in ipairs(types) do
				local cx0 = ex1 - w + pe + (i - 1) * (size + gap)
				if cx0 + size <= ex1 - pe then
					ecells[#ecells + 1] = { kind = "etype", udid = tt.udid, count = tt.count, units = tt.units,
						x0 = cx0, y0 = cy1 - size, x1 = cx0 + size, y1 = cy1 }
				end
			end
			if open then
				local sy1 = cy1 - size - ui.pt(6)
				slider = { x0 = ex1 - w + pe + ui.pt(14), x1 = ex1 - pe - ui.pt(84), y0 = sy1 - size, y1 = sy1 }
				ecells[#ecells + 1] = { kind = "slider", x0 = ex1 - w + pe, x1 = ex1 - pe, y0 = sy1 - size, y1 = sy1 }
				local by1 = sy1 - size - ui.pt(6)
				local bw = (w - 2 * pe - gap) / 2
				ecells[#ecells + 1] = { kind = "select", x0 = ex1 - w + pe, x1 = ex1 - w + pe + bw, y0 = by1 - size, y1 = by1 }
				ecells[#ecells + 1] = { kind = "out", x0 = ex1 - pe - bw, x1 = ex1 - pe, y0 = by1 - size, y1 = by1 }
			end
			local ep = { editor.gid, editor.total, tostring(editor.type), editor.n or "", editorRect[1], editorRect[2], editorRect[4] }
			for _, c in ipairs(ecells) do
				ep[#ep + 1] = (c.kind .. (c.udid or "") .. ":" .. (c.count or ""))
			end
			editorSig = table.concat(ep, ",")
		end
	end
	if not editor then
		editorSig = ""
	end
end

local function cellIn(list, x, y)
	local slop = ui.pt(ui.HIT_SLOP)
	for _, c in ipairs(list) do
		if x >= c.x0 - slop and x <= c.x1 + slop and y >= c.y0 - slop and y <= c.y1 + slop then
			return c
		end
	end
end

--------------------------------------------------------------------------------
-- drag and drop

local function describe(d)
	local pl, t = d.pl, d.target
	local n = #pl.units
	local what
	if pl.what == "desel" then
		what = n .. (n == 1 and " unit" or " units")
	elseif pl.what == "group" then
		what = "group " .. pl.gid
	else
		what = n .. " " .. unitName(pl.udid, n)
	end
	if not t then
		return nil
	end
	if t.kind == "group" then
		if pl.what == "group" or (pl.what == "etype" and pl.gid == t.gid) then
			return nil
		end
		return (pl.what == "etype" and "Move " or "Add ") .. what .. " to group " .. t.gid, false
	elseif t.kind == "plus" then
		if pl.what == "group" then
			return nil
		end
		return "New group " .. t.gid .. ": " .. what, false
	elseif t.kind == "map" then
		if pl.what == "card" then
			return "Drop " .. unitName(pl.udid, 2) .. " from the selection", true
		elseif pl.what == "desel" then
			return "Deselect all", true
		elseif pl.what == "group" then
			return "Ungroup " .. pl.gid, true
		elseif pl.what == "etype" then
			return "Take " .. what .. " out of group " .. pl.gid, true
		end
	end
end

local function targetAt(x, y)
	if mode() == "drop" then
		local c = cellIn(cells, x, y)
		if c and (c.kind == "group" or c.kind == "plus") then
			return c
		end
	end
	if ui.panelAt(x, y) then
		return nil
	end
	return { kind = "map" }
end

local function updateDrag(x, y)
	drag.x, drag.y = x, y
	drag.target = targetAt(x, y)
	local text, red = describe(drag)
	drag.text, drag.red = text, red
	if text then
		ui.setBanner("groups.drag", { { text, red and ui.color.stop or ui.color.gold } }, 50)
	else
		ui.clearBanner("groups.drag")
	end
end

local function beginDrag(pl, x, y)
	if not active() or not pl or not pl.units or #pl.units == 0 then
		return false
	end
	drag = { pl = pl }
	layout()
	updateDrag(x, y)
	ui.haptic("light")
	return true
end

local function moveDrag(x, y)
	if drag then
		updateDrag(x, y)
	end
end

local function cancelDrag()
	drag = nil
	ui.clearBanner("groups.drag")
end

local function intoGroup(units, gid)
	for _, u in ipairs(units) do
		spSetUnitGroup(u, gid)
	end
	flash[gid] = now() + LINGER_DROP
	linger(LINGER_DROP)
	ui.sound("add")
	ui.haptic("medium")
end

local function ungroup(units)
	for _, u in ipairs(units) do
		spSetUnitGroup(u, -1)
	end
	ui.sound("rem")
	ui.haptic("medium")
end

local function endDrag(x, y)
	if not drag then
		return
	end
	updateDrag(x, y)
	local d = drag
	cancelDrag()
	if not d.text then
		return
	end
	local pl, t = d.pl, d.target
	if t.kind == "group" or t.kind == "plus" then
		intoGroup(pl.units, t.gid)
	elseif t.kind == "map" then
		if pl.what == "card" or pl.what == "desel" then
			local drop, keep = {}, {}
			for _, u in ipairs(pl.units) do
				drop[u] = true
			end
			for _, u in ipairs(spGetSelectedUnits()) do
				if not drop[u] then
					keep[#keep + 1] = u
				end
			end
			spSelectUnitArray(keep)
			ui.sound("rem")
		else
			ungroup(pl.units)
		end
	end
	if editor then
		editor.type = nil
	end
	layout()
end

--------------------------------------------------------------------------------
-- touches

local pressed -- the cell under the finger, on either panel
local sliding = false
local slideFrom -- the slider's N when the finger came down, put back on a cancel

local function tapRight(c)
	local k = c.kind
	if k == "group" then
		if editor then
			-- the panel is open: the same group closes it, another switches to it
			if editor.gid == c.gid then
				editor = nil
			else
				editor = { gid = c.gid }
			end
			ui.sound("click")
			return
		end
		selectOrCentre(groupUnits(c.gid))
	elseif k == "com" then
		selectOrCentre({ c.units[1] })
	elseif k == "all" then
		-- BAR's ctrl+E selects every unit on the map; the phone keeps to those that move
		selectOrCentre(ownUnits(function(_, d) return isMobile[d] end))
	elseif k == "damaged" then
		-- BAR's alt+Q: not buildings, below 60% health
		selectOrCentre(ownUnits(function(u, d)
			local hp, maxHp = Spring.GetUnitHealth(u)
			return isMobile[d] and hp and maxHp and maxHp > 0 and hp / maxHp < 0.6
		end))
	end
end

local function holdRight(c)
	if c.kind == "group" then
		editor = { gid = c.gid }
		ui.sound("click")
		ui.haptic("medium")
		layout()
	end
end

local rightPanel = {
	name = "groups.right",
	z = 12,
	dragPoints = 8,
	rect = function() return rightRect end,
	press = function(x, y) pressed = cellIn(cells, x, y) end,
	tap = function(x, y)
		local c = cellIn(cells, x, y)
		if c then
			tapRight(c)
		end
	end,
	hold = function(x, y)
		local c = cellIn(cells, x, y)
		if c then
			holdRight(c)
		end
	end,
	drag = function(phase, x, y, x0, y0)
		if phase == "start" then
			local c = cellIn(cells, x0, y0)
			if c and c.kind == "group" then
				beginDrag({ what = "group", gid = c.gid, units = groupUnits(c.gid) }, x, y)
			end
		elseif phase == "move" then
			moveDrag(x, y)
		elseif phase == "end" then
			endDrag(x, y)
		else
			cancelDrag() -- the system took the touch: no drop
		end
	end,
	release = function()
		pressed = nil
	end,
}

local function sliderSet(x)
	if not (slider and editor and editor.max) then
		return
	end
	local f = (x - slider.x0) / math.max(1, slider.x1 - slider.x0)
	f = math.max(0, math.min(1, f))
	editor.n = math.max(1, math.min(editor.max, math.floor(1 + f * (editor.max - 1) + 0.5)))
end

local function tapEditor(c)
	local k = c.kind
	if k == "etype" then
		if editor.type and editor.type ~= c.udid then
			editor.type = nil
		end
		local sel = spGetSelectedUnits()
		if sameSet(sel, c.units) then
			centreOn(c.units)
		else
			spSelectUnitArray(c.units)
		end
		ui.sound("click")
		ui.haptic("light")
	elseif k == "select" or k == "out" then
		local of = {}
		for _, e in ipairs(ecells) do
			if e.kind == "etype" and e.udid == editor.type then
				of = e.units
			end
		end
		local pick = {}
		for i, u in ipairs(nearestFirst(of)) do
			if i <= (editor.n or 0) then
				pick[#pick + 1] = u
			end
		end
		if k == "select" then
			spSelectUnitArray(pick)
			ui.sound("click")
		else
			ungroup(pick)
			flash[editor.gid] = now() + LINGER_DROP
		end
		editor.type = nil
		layout()
	end
end

local editorPanel = {
	name = "groups.editor",
	z = 13,
	dragPoints = 6,
	rect = function() return editorRect end,
	press = function(x, y)
		pressed = cellIn(ecells, x, y)
		sliding = pressed ~= nil and pressed.kind == "slider"
		if sliding then
			slideFrom = editor and editor.n
			sliderSet(x)
		end
	end,
	-- the system took the touch: the slider goes back to where it was
	cancel = function()
		if sliding and editor and slideFrom then
			editor.n = slideFrom
		end
	end,
	tap = function(x, y)
		local c = cellIn(ecells, x, y)
		if c and editor then
			tapEditor(c)
		end
	end,
	hold = function(x, y)
		local c = cellIn(ecells, x, y)
		if c and c.kind == "etype" and editor then
			-- open that type for part of it: the slider starts at all
			editor.type, editor.n = c.udid, c.count
			ui.sound("click")
			ui.haptic("medium")
			layout()
		end
	end,
	drag = function(phase, x, y, x0, y0)
		if sliding then
			sliderSet(x)
			return
		end
		if phase == "start" then
			local c = cellIn(ecells, x0, y0)
			if c and c.kind == "etype" and editor then
				local units = c.units
				if editor.type == c.udid then
					-- an open type: its card carries N, so dragging it takes out N
					local pick = {}
					for i, u in ipairs(nearestFirst(units)) do
						if i <= (editor.n or #units) then
							pick[#pick + 1] = u
						end
					end
					units = pick
				end
				beginDrag({ what = "etype", gid = editor.gid, udid = c.udid, units = units }, x, y)
			end
		elseif phase == "move" then
			moveDrag(x, y)
		elseif phase == "end" then
			endDrag(x, y)
		else
			cancelDrag()
		end
	end,
	release = function()
		pressed, sliding, slideFrom = nil, false, nil
	end,
}

--------------------------------------------------------------------------------
-- hints: once each, the first time its panel shows (Menu, Gestures resets them)

local HINTS = {
	{ key = "TouchHintIdle", lines = { { "Tap", "an idle builder, again: camera" }, { "Hold", "all idle of that type" } } },
	{ key = "TouchHintGroups", lines = { { "Tap", "select, again: camera" }, { "Hold", "open the group" } } },
	{ key = "TouchHintCards", lines = { { "Tap", "keep only that type" }, { "Drag", "onto a group, or off to drop" } } },
}

local function hintRect(key)
	local sel = WG.mobileSelection
	if key == "TouchHintIdle" then
		return sel and sel.segmentRect and sel.segmentRect("idle")
	elseif key == "TouchHintCards" then
		return sel and sel.segmentRect and sel.segmentRect("selection")
	elseif key == "TouchHintGroups" then
		if #spGetSelectedUnits() == 0 and cells.segs and #cells.segs > 1 then
			local s = cells.segs[2]
			return { s.x0, rightRect[2], s.x1, rightRect[4] }
		end
	end
end

-- every finger so far, on the map (touch_input) and on panels (the kit)
local function touchCount()
	local g = WG.touchGestures
	return (g and g.fingerDownCount and g.fingerDownCount() or 0) + (ui.downCount or 0)
end

local function dismissHint()
	if hint then
		Spring.SetConfigInt(hint.key, 1)
		hint = nil
	end
end

local nextLayout = 0 -- when Update lays the panels out again

-- a press or finger on the map: the hint goes and the group panel closes
local function mapPress()
	if hint then
		dismissHint()
	end
	if editor then
		editor = nil
		nextLayout = 0
	end
end

local function updateHint()
	if Spring.GetConfigInt("TouchHints", 1) ~= 1 or not active() then
		hint = nil
		return
	end
	if hint then
		hint.rect = hintRect(hint.key)
		if now() - hint.shownAt < 0.4 then
			hint.count = touchCount() -- a touch already under way when it showed
		elseif touchCount() > hint.count then
			dismissHint()
		elseif not hint.rect then
			hint = nil -- its panel went; it shows again next time
		end
		return
	end
	for _, h in ipairs(HINTS) do
		if Spring.GetConfigInt(h.key, 0) == 0 then
			local r = hintRect(h.key)
			if r then
				hint = { key = h.key, lines = h.lines, rect = r, shownAt = now(), count = touchCount() }
				return
			end
		end
	end
end

local function resetHints()
	for _, h in ipairs(HINTS) do
		Spring.SetConfigInt(h.key, 0)
	end
	hint = nil
end

--------------------------------------------------------------------------------
-- drawing

local function darken(x0, y0, x1, y1, a)
	if a > 0 then
		gl.Color(0, 0, 0, a)
		gl.Rect(x0, y0, x1, y1)
		gl.Color(1, 1, 1, 1)
	end
end

-- A group as BAR's unit groups panel draws one (gui_unitgroups.lua): the commonest types
-- stacked, each further one up and to the right and darker, the group number in pale
-- green at the bottom, the size top left. Wider than a cell so three types show, and
-- the size larger than BAR's (2026-12-18: readable on the phone).
local SHADE = { 0, 0.3, 0.45 }
local MULT = { 0.94, 0.88, 0.86 }
local function drawGroupCell(c, lit, flashing)
	local x0, y0, x1, y1 = c.x0, c.y0, c.x1, c.y1
	local h = y1 - y0
	ui.emptyCell(x0, y0, x1, y1)
	if flashing then
		ui.glow(x0, y0, x1, y1, ui.color.gold, 9)
	elseif lit then
		ui.glow(x0, y0, x1, y1, ui.color.gold, 5)
	end
	local types = c.types or {}
	local n = math.min(3, #types)
	if n > 0 then
		local sz = math.floor(h * 0.98 * MULT[n])
		local offx = n > 1 and ((x1 - x0) - sz) / (n - 1) or 0
		local offy = n > 1 and (h - sz) / (n - 1) or 0
		for i = n, 1, -1 do
			local px = x0 + offx * (i - 1)
			local py = y0 + offy * (i - 1)
			ui.unitCell(px, py, px + sz, py + sz, { unitDefID = types[i].udid, groupIcon = false })
			darken(px, py, px + sz, py + sz, SHADE[i])
		end
	end
	if lit or flashing then
		-- lighter than a card's selected tint, so the pictures still read
		local s = ui.color.selected
		gl.Color(s[1], s[2], s[3], flashing and 0.3 or 0.12)
		gl.Rect(x0, y0, x1, y1)
		gl.Color(1, 1, 1, 1)
	end
	-- the size top left, on a dark tab so it reads over any picture
	local cnt = tostring(c.count or 0)
	local tw = ui.textWidth(cnt, 15, 2) + ui.pt(6)
	gl.Color(0, 0, 0, 0.7)
	gl.Rect(x0, y1 - ui.pt(18), x0 + tw, y1)
	ui.text(cnt, x0 + ui.pt(3), y1 - ui.pt(9), 15, { font = 2, color = ui.color.white })
	-- the number, BAR's pale green, bottom centre on a dark tab
	local num = tostring(c.gid)
	local nw = ui.textWidth(num, 16, 2) + ui.pt(8)
	local cx = (x0 + x1) / 2
	gl.Color(0, 0, 0, 0.7)
	gl.Rect(cx - nw / 2, y0, cx + nw / 2, y0 + ui.pt(18))
	ui.text(num, cx, y0 + ui.pt(9), 16, { font = 2, align = "c", color = ui.color.groupNumber })
	gl.Color(1, 1, 1, 1)
end

local function drawPlus(c, lit)
	ui.emptyCell(c.x0, c.y0, c.x1, c.y1)
	if lit then
		ui.glow(c.x0, c.y0, c.x1, c.y1, ui.color.gold, 5)
	end
	local cx = (c.x0 + c.x1) / 2
	ui.text("+", cx, c.y0 + (c.y1 - c.y0) * 0.62, 20, { font = 1, align = "c", color = ui.color.groupNumber })
	ui.text(tostring(c.gid), cx, c.y0 + ui.pt(9), 13, { font = 1, align = "c", color = { 0.59, 0.75, 0.59, 1 } })
end

local function drawRight(selectedSig)
	local segs = cells.segs or {}
	for _, s in ipairs(segs) do
		ui.panel(s.x0, rightRect[2], s.x1, rightRect[4])
	end
	local sel = spGetSelectedUnits()
	local t = now()
	for _, c in ipairs(cells) do
		local isPressed = pressed ~= nil and pressed.x0 == c.x0
		if c.kind == "group" then
			local lit = (editor and editor.gid == c.gid) or (not editor and sameSet(sel, groupUnits(c.gid)))
				or (drag and drag.target and drag.target.kind == "group" and drag.target.gid == c.gid)
			drawGroupCell(c, lit or isPressed, (flash[c.gid] or 0) > t)
		elseif c.kind == "plus" then
			drawPlus(c, drag and drag.target and drag.target.kind == "plus")
		elseif c.kind == "com" then
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, groupIcon = false,
				selected = isPressed or (#sel == 1 and sel[1] == c.units[1]) })
		elseif c.kind == "all" then
			ui.button(c.x0, c.y0, c.x1, c.y1, { label = "All units", fontSize = 11, state = isPressed and "pressed" or nil })
		elseif c.kind == "damaged" then
			ui.button(c.x0, c.y0, c.x1, c.y1, { label = "Damaged", fontSize = 11, state = isPressed and "pressed" or nil })
		end
	end
end

local function drawEditor()
	local r = editorRect
	ui.panel(r[1], r[2], r[3], r[4])
	local title = "Group " .. editor.gid
	if editor.type then
		title = title .. ": " .. unitName(editor.type, 2)
	end
	ui.text(title, editorHead.x0, editorHead.y, 13, { font = 2, color = ui.color.gold })
	ui.text(editor.total .. (editor.total == 1 and " unit" or " units"), editorHead.x1, editorHead.y, 13,
		{ font = 2, align = "r", color = ui.color.text })
	local sel = spGetSelectedUnits()
	for _, c in ipairs(ecells) do
		local isPressed = pressed ~= nil and pressed.x0 == c.x0 and pressed.y0 == c.y0
		if c.kind == "etype" then
			local isOpen = editor.type == c.udid
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, {
				unitDefID = c.udid, count = isOpen and editor.n or c.count,
				selected = isPressed or isOpen or (not editor.type and sameSet(sel, c.units)),
				dim = editor.type ~= nil and not isOpen,
			})
		elseif c.kind == "slider" then
			local s = slider
			local cy = (s.y0 + s.y1) / 2
			local max = editor.max or 1
			local f = max > 1 and ((editor.n or max) - 1) / (max - 1) or 1
			local fx = s.x0 + f * (s.x1 - s.x0)
			gl.Color(0, 0, 0, 0.6)
			gl.Rect(s.x0, cy - ui.pt(2), s.x1, cy + ui.pt(2))
			if max > 1 and max <= 24 then
				gl.Color(0.6, 0.6, 0.6, 0.8)
				for i = 1, max do
					local tx = s.x0 + (i - 1) / (max - 1) * (s.x1 - s.x0)
					gl.Rect(tx - 1, cy - ui.pt(5), tx + 1, cy + ui.pt(5))
				end
			end
			local g = ui.color.gold
			gl.Color(g[1], g[2], g[3], 1)
			gl.Rect(s.x0, cy - ui.pt(2), fx, cy + ui.pt(2))
			gl.Rect(fx - ui.pt(7), cy - ui.pt(11), fx + ui.pt(7), cy + ui.pt(11))
			gl.Color(1, 1, 1, 1)
			ui.text((editor.n or max) .. " of " .. max, c.x1 - ui.pt(4), cy, 13, { font = 2, align = "r" })
		elseif c.kind == "select" then
			ui.button(c.x0, c.y0, c.x1, c.y1, { label = "Select " .. (editor.n or ""), fontSize = 13,
				state = isPressed and "pressed" or nil })
		elseif c.kind == "out" then
			ui.button(c.x0, c.y0, c.x1, c.y1, { label = "Take out " .. (editor.n or ""), fontSize = 13,
				labelColor = ui.color.stop, state = isPressed and "pressed" or nil })
		end
	end
end

-- the dragged thing rides above the finger, so the finger does not hide it
local function drawGhost()
	local d = drag
	if not (d and d.x) then
		return
	end
	local size = ui.cell()
	local x0 = d.x - size / 2
	local y0 = d.y + ui.pt(26)
	if d.pl.what == "desel" then
		ui.button(x0, y0, x0 + size, y0 + size, { label = "Deselect", fontSize = 9.5 })
		ui.text(tostring(#d.pl.units), x0 + size - ui.pt(3), y0 + ui.pt(9), 15, { font = 2, align = "r" })
	elseif d.pl.what == "group" then
		local units = d.pl.units
		local w = math.floor(size * GROUP_W)
		drawGroupCell({ x0 = d.x - w / 2, y0 = y0, x1 = d.x + w / 2, y1 = y0 + size, gid = d.pl.gid,
			count = #units, types = typesOf(units) }, false, false)
	else
		ui.unitCell(x0, y0, x0 + size, y0 + size, { unitDefID = d.pl.udid, count = #d.pl.units, groupIcon = false })
	end
	if d.red and d.text then
		local s = ui.color.stop
		gl.Color(s[1], s[2], s[3], 0.25)
		gl.Rect(x0, y0, x0 + size, y0 + size)
	end
	gl.Color(1, 1, 1, 1)
end

-- a gold ring fills round the finger while a hold runs (the hold is 0.4 s)
local RING_PANELS = { "selection.strip", "groups.right", "groups.editor" }
local function holdable(name, x, y)
	if name == "selection.strip" then
		local s = WG.mobileSelection
		return s and s.holdable and s.holdable(x, y)
	elseif name == "groups.right" then
		local c = cellIn(cells, x, y)
		return c and c.kind == "group"
	else
		local c = cellIn(ecells, x, y)
		return c and c.kind == "etype"
	end
end

local function drawRings()
	for _, name in ipairs(RING_PANELS) do
		for _, f in ipairs(ui.holdProgress(name)) do
			local p = f[5]
			if p > 0.2 and holdable(name, f[1], f[2]) then
				local cx, cy, r = f[1], f[2], ui.pt(29)
				local k = (p - 0.2) / 0.8
				gl.LineWidth(5 * ui.ppp() / 2)
				gl.Color(0, 0, 0, 0.45)
				gl.BeginEnd(GL.LINE_LOOP, function()
					for i = 0, 47 do
						local a = i / 48 * 2 * math.pi
						gl.Vertex(cx + r * math.cos(a), cy + r * math.sin(a))
					end
				end)
				local g = ui.color.gold
				gl.Color(g[1], g[2], g[3], 1)
				gl.LineWidth(3.5 * ui.ppp() / 2)
				gl.BeginEnd(GL.LINE_STRIP, function()
					local steps = math.max(2, math.floor(48 * k))
					for i = 0, steps do
						local a = math.pi / 2 - i / 48 * 2 * math.pi
						gl.Vertex(cx + r * math.cos(a), cy + r * math.sin(a))
					end
				end)
				gl.LineWidth(1)
				gl.Color(1, 1, 1, 1)
			end
		end
	end
end

local function drawHint()
	if not (hint and hint.rect) then
		return
	end
	local vsx = Spring.GetViewGeometry()
	local size = 14
	local gapW = ui.pt(8)
	local wordW, textW = 0, 0
	for _, l in ipairs(hint.lines) do
		wordW = math.max(wordW, ui.textWidth(l[1], size, 2))
		textW = math.max(textW, ui.textWidth(l[2], size, 2))
	end
	local pad = ui.pt(8)
	local lh = ui.pt(20)
	local w = pad * 2 + wordW + gapW + textW
	local h = pad * 2 + lh * #hint.lines
	local r = hint.rect
	local x0 = math.max(ui.safe().left, math.min(r[1], vsx - ui.safe().right - w))
	local y0 = r[4] + ui.pt(6)
	ui.panel(x0, y0, x0 + w, y0 + h)
	for i, l in ipairs(hint.lines) do
		local y = y0 + h - pad - (i - 0.5) * lh
		ui.text(l[1], x0 + pad, y, size, { font = 2, color = ui.color.gold })
		ui.text(l[2], x0 + pad + wordW + gapW, y, size, { font = 2, color = ui.color.text })
	end
end

--------------------------------------------------------------------------------

function widget:Initialize()
	layout()
	ui.registerPanel(rightPanel)
	ui.registerPanel(editorPanel)
	local function centre(c)
		local vsx, vsy = Spring.GetViewGeometry()
		return (c.x0 + c.x1) / 2 / vsx, (c.y0 + c.y1) / 2 / vsy
	end
	WG.mobileGroups = {
		-- a finger on the map that reaches no mouse press (Touch Input's direct path)
		mapPress = mapPress,
		beginDrag = beginDrag,
		moveDrag = moveDrag,
		endDrag = endDrag,
		cancelDrag = cancelDrag,
		-- true while the right side shows groups over a selection: the order row and the
		-- build grid give way (Mobile Orders, Mobile Build)
		rightBusy = function()
			local m = mode()
			return m == "drop" or (m == "groups" and #spGetSelectedUnits() > 0)
		end,
		mode = mode,
		dragging = function() return drag ~= nil end,
		banner = function() return drag and drag.text end,
		editor = function() return editor end,
		closeEditor = function() editor = nil end,
		resetHints = resetHints,
		hint = function() return hint and hint.key end,
		-- for the live tests: what shows, and centres as fractions of the view
		cells = function()
			local out = {}
			for i = #cells, 1, -1 do
				local c = cells[i]
				out[#out + 1] = { kind = c.kind, gid = c.gid, count = c.count }
			end
			return out
		end,
		cell = function(kind, key)
			for _, c in ipairs(cells) do
				if c.kind == kind and (key == nil or c.gid == key) then
					return centre(c)
				end
			end
		end,
		editorCells = function()
			local out = {}
			for _, c in ipairs(ecells) do
				out[#out + 1] = { kind = c.kind, udid = c.udid, count = c.count }
			end
			return out
		end,
		editorCell = function(kind, udid)
			for _, c in ipairs(ecells) do
				if c.kind == kind and (udid == nil or c.udid == udid) then
					return centre(c)
				end
			end
		end,
		-- a point on the slider for n units, as a fraction of the view
		sliderAt = function(n)
			if not (slider and editor and editor.max) then
				return nil
			end
			local vsx, vsy = Spring.GetViewGeometry()
			local f = editor.max > 1 and (n - 1) / (editor.max - 1) or 1
			return (slider.x0 + f * (slider.x1 - slider.x0)) / vsx, (slider.y0 + slider.y1) / 2 / vsy
		end,
	}
end

function widget:Shutdown()
	cancelDrag()
	ui.unregisterPanel("groups.right")
	ui.unregisterPanel("groups.editor")
	ui.uncache("groups.right")
	ui.uncache("groups.editor")
	WG.mobileGroups = nil
end

local lastMode
function widget:Update()
	local t = now()
	local m = mode()
	if t >= nextLayout or m ~= lastMode then
		lastMode = m
		nextLayout = t + 0.1
		layout()
		updateHint()
	end
end

function widget:SelectionChanged()
	nextLayout = 0
end

function widget:MousePress(x, y, button)
	local p = ui.panelAt(x, y)
	if hint then
		dismissHint()
	end
	if button == 1 and p and p.name:sub(1, 7) == "groups." and not ui.touching("mouse") then
		ui.pointerDown(x, y, "mouse")
		return true
	end
	-- a tap on the map closes the group panel
	if not p then
		mapPress()
	end
	return false
end

function widget:MouseMove(x, y)
	ui.pointerMove(x, y, "mouse")
end

function widget:MouseRelease(x, y)
	ui.pointerUp(x, y, "mouse")
	return false
end

function widget:DrawScreen()
	if Spring.IsGUIHidden() then
		return
	end
	if rightRect then
		local sel = spGetSelectedUnits()
		local p = pressed and (pressed.x0 .. "," .. pressed.y0) or ""
		local tgt = drag and drag.target and (drag.target.kind .. (drag.target.gid or "")) or ""
		local selSig = #sel .. ":" .. (sel[1] or "") .. ":" .. (sel[#sel] or "")
		ui.cached("groups.right", rightSig .. "#" .. p .. "#" .. tgt .. "#" .. selSig .. "#" .. tostring(editor and editor.gid), function()
			drawRight()
		end)
	end
	if editor and editorRect then
		local p = pressed and (pressed.x0 .. "," .. pressed.y0) or ""
		local sel = spGetSelectedUnits()
		ui.cached("groups.editor", editorSig .. "#" .. p .. "#" .. #sel .. ":" .. (sel[1] or ""), drawEditor)
	end
	drawHint()
	drawRings()
	drawGhost()
	gl.Color(1, 1, 1, 1)
end
