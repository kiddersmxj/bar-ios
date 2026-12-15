-- The bottom strip for BAR on a phone (mobile UI v2): the selection and control groups.
--
-- docs/mobile-ui-design.md, Bottom strip. Segments, each its own small panel, drawn
-- with the BAR Mobile UI kit and laid from the left of the safe area (x 124 pt on an
-- iPhone 15) to the first phone panel on its right (order column, build or factory
-- grid):
--   * nothing selected: control groups 1 to 6, one cell each with BAR's group number
--     and the count, the group's commonest unit as the picture; then an empty cell
--     with the next free number. Tap selects the group, a second tap centres the
--     camera on it. Hold a group to overwrite it with the selection; hold the empty
--     cell to store there. While the selection is exactly one group the group
--     segment stays, so the second tap lands.
--   * a selection: close (deselect), then one card per unit type with its BAR unit
--     picture and count. Tap a card: keep only that type. Hold: drop that type.
--     Then "+ n", which stores the selection as group n.
--   * one factory, or builders only: close, the cards, then the queue (for several
--     builders, their queues together). Tap a queue cell removes one of that entry,
--     hold removes all of it. A single factory's first cell shows the unit in
--     production with BAR's progress sweep and the time left (0.24; its repeat badge
--     went, the order row's Repeat shows the state).
--   * before the game starts: BAR's pregame build queue instead of the groups, with
--     the same tap and hold (BAR removes the last item on a right click there).
-- BAR's unit info panel is hidden on phones (Mobile HUD); these cards replace it.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Selection",
		desc = "Phone bottom strip: selection cards, the unit's queue and control groups",
		author = "kiddersmxj",
		date = "2026-11-30",
		license = "GNU GPL, v2 or later",
		layer = -1999998,
		enabled = true,
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetSelectedUnitsSorted = Spring.GetSelectedUnitsSorted
local spSelectUnitArray = Spring.SelectUnitArray
local spGetGroupList = Spring.GetGroupList
local spGetGroupUnits = Spring.GetGroupUnits
local spSetUnitGroup = Spring.SetUnitGroup
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitCommands = Spring.GetUnitCommands
local spGetFullBuildQueue = Spring.GetFullBuildQueue
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

local MAX_GROUP = 6
local MY_PANELS = { ["selection.strip"] = true }

local timer0 = spGetTimer()
local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

local isFactory, isBuilder = {}, {}
for udid, ud in pairs(UnitDefs) do
	if ud.isFactory then
		isFactory[udid] = true
	elseif ud.isBuilder and ud.canMove then
		isBuilder[udid] = true
	end
end

--------------------------------------------------------------------------------
-- what the strip shows

local segments = {} -- { kind, cells = { {kind, x0, y0, x1, y1, ...} }, x0, y0, x1, y1 }
local stripRect
local stripSig = ""

local function selectionTypes()
	local sorted = spGetSelectedUnitsSorted() or {}
	local types = {}
	for udid, units in pairs(sorted) do
		if type(udid) == "number" and type(units) == "table" then
			types[#types + 1] = { udid = udid, units = units, count = #units }
		end
	end
	table.sort(types, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.udid < b.udid
	end)
	return types
end

local function groupList()
	local out = {}
	local list = spGetGroupList() or {}
	for gid = 1, MAX_GROUP do
		if (list[gid] or 0) > 0 then
			out[#out + 1] = gid
		end
	end
	return out
end

local function freeGroup()
	local list = spGetGroupList() or {}
	for gid = 1, MAX_GROUP do
		if (list[gid] or 0) == 0 then
			return gid
		end
	end
end

local function commonest(units)
	local counts, best, bestN = {}, nil, 0
	for _, u in ipairs(units) do
		local d = spGetUnitDefID(u)
		if d then
			counts[d] = (counts[d] or 0) + 1
			if counts[d] > bestN then
				best, bestN = d, counts[d]
			end
		end
	end
	return best
end

-- the selection equals group gid
local function selectionIsGroup(gid, selected)
	local units = spGetGroupUnits(gid) or {}
	if #units ~= #selected or #units == 0 then
		return false
	end
	local set = {}
	for _, u in ipairs(units) do
		set[u] = true
	end
	for _, u in ipairs(selected) do
		if not set[u] then
			return false
		end
	end
	return true
end

-- a factory's queue: { udid, count } runs in order
local function factoryQueue(uid)
	local out = {}
	for _, entry in ipairs(spGetFullBuildQueue(uid) or {}) do
		for udid, n in pairs(entry) do
			local last = out[#out]
			if last and last.udid == udid then
				last.count = last.count + n
			else
				out[#out + 1] = { udid = udid, count = n }
			end
		end
	end
	return out
end

-- builders' queues: runs of the same building, each with its { unit, tag } entries.
-- Several builders: their queues one after another, runs merged per building type.
local function builderQueue(uids)
	local out, byDef = {}, {}
	for i = 1, math.min(#uids, 30) do
		local uid = uids[i]
		local last
		for _, c in ipairs(spGetUnitCommands(uid, 60) or {}) do
			if c.id < 0 then
				local udid = -c.id
				local run = (#uids > 1) and byDef[udid] or ((last and last.udid == udid) and last or nil)
				if not run then
					run = { udid = udid, count = 0, entries = {} }
					out[#out + 1] = run
					byDef[udid] = run
				end
				run.count = run.count + 1
				run.entries[#run.entries + 1] = { uid, c.tag }
				last = run
			end
		end
	end
	return out
end

-- BAR's pregame build queue (gui_pregame_build), as runs with their queue indices
local function pregame()
	if Spring.GetGameFrame() > 0 or Spring.GetSpectatingState() then
		return nil
	end
	return WG["pregame-build"]
end

local function pregameQueue(pb)
	local out = {}
	for i, it in ipairs(pb.getBuildQueue() or {}) do
		if it[1] and it[1] > 0 then
			local last = out[#out]
			if last and last.udid == it[1] then
				last.count = last.count + 1
				last.indices[#last.indices + 1] = i
			else
				out[#out + 1] = { udid = it[1], count = 1, indices = { i } }
			end
		end
	end
	return out
end

local function repeatOn(uid)
	local s = Spring.GetUnitStates(uid)
	return type(s) == "table" and s["repeat"] == true
end

-- the right edge: the first phone panel to the right of x that shares the strip's rows
local function rightLimit(x0, y0, y1)
	local vsx = Spring.GetViewGeometry()
	local limit = vsx - ui.safe().right
	for _, p in ipairs(ui.panels()) do
		if not MY_PANELS[p.name] and p.visible ~= false and p.x0 and p.x0 > x0
			and p.y0 < y1 and p.y1 > y0 then
			limit = math.min(limit, p.x0 - ui.gap() * 2)
		end
	end
	return limit
end

local function layout()
	local safe = ui.safe()
	local size, gap, pad = ui.cell(), ui.gap(), ui.pt(3)
	local segGap = ui.pt(8)
	local y0 = safe.bottom + ui.pt(2) + pad
	local y1 = y0 + size
	-- docked to the left edge, clear of the corner (BAR Mobile 0.22; was 124 pt in)
	local x = safe.edge or safe.left
	local limit = rightLimit(x, y0 - pad, y1 + pad)
	segments = {}

	local function segment(kind, cells, extra)
		if #cells == 0 then
			return
		end
		local need = #cells * size + (#cells - 1) * gap + 2 * pad
		if x + need > limit then
			-- drop cells that do not fit, keeping at least one
			local fit = math.floor((limit - x - 2 * pad + gap) / (size + gap))
			if fit < 1 then
				return
			end
			for i = #cells, fit + 1, -1 do
				cells[i] = nil
			end
		end
		local cx = x + pad
		for _, c in ipairs(cells) do
			c.x0, c.y0, c.x1, c.y1 = cx, y0, cx + size, y1
			cx = cx + size + gap
		end
		local s = { kind = kind, cells = cells, x0 = x, y0 = y0 - pad, x1 = cx - gap + pad, y1 = y1 + pad }
		if extra then
			for k, v in pairs(extra) do
				s[k] = v
			end
		end
		segments[#segments + 1] = s
		x = s.x1 + segGap
	end

	local selected = spGetSelectedUnits()
	local groups = groupList()
	local inGroup
	for _, gid in ipairs(groups) do
		if #selected > 0 and selectionIsGroup(gid, selected) then
			inGroup = gid
		end
	end

	local pb = #selected == 0 and pregame()
	if pb then
		-- before the start: no units, no groups; the start unit's queued buildings
		local qcells = {}
		for _, e in ipairs(pregameQueue(pb)) do
			qcells[#qcells + 1] = { kind = "queued", udid = e.udid, count = e.count, indices = e.indices, pregame = true }
		end
		segment("queue", qcells)
	elseif #selected == 0 then
		local cells = {}
		for _, gid in ipairs(groups) do
			local units = spGetGroupUnits(gid) or {}
			cells[#cells + 1] = { kind = "group", gid = gid, udid = commonest(units), count = #units }
		end
		local free = freeGroup()
		if free then
			cells[#cells + 1] = { kind = "store", gid = free }
		end
		segment("groups", cells)
	else
		local types = selectionTypes()
		local cells = { { kind = "close" } }
		for _, t in ipairs(types) do
			cells[#cells + 1] = { kind = "card", udid = t.udid, units = t.units, count = t.count }
		end
		segment("selection", cells)

		local single = #selected == 1 and selected[1]
		local sdef = single and spGetUnitDefID(single)
		local allBuilders = #types > 0
		for _, t in ipairs(types) do
			if not isBuilder[t.udid] or isFactory[t.udid] then
				allBuilders = false
			end
		end
		if (single and isFactory[sdef]) or allBuilders then
			local q = (single and isFactory[sdef]) and factoryQueue(single) or builderQueue(selected)
			local qcells = {}
			for _, e in ipairs(q) do
				qcells[#qcells + 1] = { kind = "queued", udid = e.udid, count = e.count, entries = e.entries, unit = single }
			end
			segment("queue", qcells, { repeating = single and isFactory[sdef] and repeatOn(single), unit = single })
		elseif inGroup then
			local units = spGetGroupUnits(inGroup) or {}
			segment("groups", { { kind = "group", gid = inGroup, udid = commonest(units), count = #units, current = true } })
		else
			local free = freeGroup()
			if free then
				segment("store", { { kind = "store", gid = free, plus = true } })
			end
		end
	end

	if #segments > 0 then
		stripRect = { segments[1].x0, segments[1].y0, segments[#segments].x1, segments[#segments].y1 }
	else
		stripRect = nil
	end
	-- what the strip draws, for its display list (DrawScreen)
	local parts = {}
	for _, sg in ipairs(segments) do
		parts[#parts + 1] = table.concat({ sg.kind, sg.x0, sg.y0, sg.x1, sg.y1, tostring(sg.repeating) }, ",")
		for _, c in ipairs(sg.cells) do
			parts[#parts + 1] = table.concat({ c.kind, c.x0, c.y0, c.udid or "", c.count or "", c.gid or "",
				tostring(c.current), tostring(c.plus) }, ",")
		end
	end
	stripSig = table.concat(parts, ";")
end

local function cellAt(x, y)
	local slop = ui.pt(ui.HIT_SLOP)
	for _, s in ipairs(segments) do
		for _, c in ipairs(s.cells) do
			if x >= c.x0 - slop and x <= c.x1 + slop and y >= c.y0 - slop and y <= c.y1 + slop then
				return c, s
			end
		end
	end
end

--------------------------------------------------------------------------------
-- actions

local function centreOn(units)
	local sx, sy, sz, n = 0, 0, 0, 0
	for _, u in ipairs(units) do
		local x, y, z = spGetUnitPosition(u)
		if x then
			sx, sy, sz, n = sx + x, sy + y, sz + z, n + 1
		end
	end
	if n > 0 then
		Spring.SetCameraTarget(sx / n, sy / n, sz / n, 0.3)
	end
end

local function storeGroup(gid)
	for _, u in ipairs(spGetGroupUnits(gid) or {}) do
		spSetUnitGroup(u, -1)
	end
	for _, u in ipairs(spGetSelectedUnits()) do
		spSetUnitGroup(u, gid)
	end
	ui.sound("add")
	ui.haptic("medium")
end

local lastGroupTap = { gid = nil, t = 0 }

local function removeQueued(c, all)
	local udid = c.udid
	if c.pregame then
		-- the last of the run, or all of it, out of BAR's pregame queue
		local pb = pregame()
		if not pb then
			return
		end
		local drop = {}
		if all then
			for _, i in ipairs(c.indices) do
				drop[i] = true
			end
		else
			drop[c.indices[#c.indices]] = true
		end
		local keep = {}
		for i, it in ipairs(pb.getBuildQueue() or {}) do
			if not drop[i] then
				keep[#keep + 1] = it
			end
		end
		pb.setBuildQueue(keep)
		if pb.forceRefresh then
			pb.forceRefresh()
		end
		ui.sound("rem")
		return
	end
	if c.unit and isFactory[spGetUnitDefID(c.unit) or -1] then
		local orders = WG.mobileOrders
		local n = all and c.count or 1
		if orders and orders.factoryQueue then
			orders.factoryQueue(udid, n, true, { c.unit })
		else
			for _ = 1, n do
				spGiveOrderToUnit(c.unit, -udid, {}, { "right" })
			end
			ui.sound("rem")
		end
	elseif c.entries then
		-- the last queued of that building (the one furthest off), or every one
		local list = all and c.entries or { c.entries[#c.entries] }
		local byUnit = {}
		for _, e in ipairs(list) do
			byUnit[e[1]] = byUnit[e[1]] or {}
			table.insert(byUnit[e[1]], e[2])
		end
		for uid, tags in pairs(byUnit) do
			spGiveOrderToUnit(uid, CMD.REMOVE, tags, 0)
		end
		ui.sound("rem")
	end
end

local function tap(c)
	local k = c.kind
	if k == "close" then
		spSelectUnitArray({})
		ui.sound("click")
	elseif k == "card" then
		spSelectUnitArray(c.units)
		ui.sound("click")
	elseif k == "group" then
		local units = spGetGroupUnits(c.gid) or {}
		local t = now()
		if c.current or (lastGroupTap.gid == c.gid and t - lastGroupTap.t < 0.6) then
			centreOn(units)
		end
		spSelectUnitArray(units)
		lastGroupTap.gid, lastGroupTap.t = c.gid, t
		ui.sound("click")
	elseif k == "store" then
		if c.plus and #spGetSelectedUnits() > 0 then
			storeGroup(c.gid)
		end
	elseif k == "queued" then
		removeQueued(c, false)
	end
	ui.haptic("light")
end

local function hold(c)
	local k = c.kind
	if k == "card" then
		-- drop this type from the selection
		local keep = {}
		local drop = {}
		for _, u in ipairs(c.units) do
			drop[u] = true
		end
		for _, u in ipairs(spGetSelectedUnits()) do
			if not drop[u] then
				keep[#keep + 1] = u
			end
		end
		spSelectUnitArray(keep)
		ui.sound("rem")
		ui.haptic("medium")
	elseif k == "group" or k == "store" then
		if #spGetSelectedUnits() > 0 then
			storeGroup(c.gid)
		end
	elseif k == "queued" then
		removeQueued(c, true)
		ui.haptic("medium")
	else
		tap(c)
	end
end

local pressedCell

local stripPanel = {
	name = "selection.strip",
	rect = function() return stripRect end,
	z = 10,
	press = function(x, y) pressedCell = cellAt(x, y) end,
	tap = function(x, y)
		local c = cellAt(x, y)
		if c then
			tap(c)
		end
	end,
	hold = function(x, y)
		local c = cellAt(x, y)
		if c then
			hold(c)
		end
	end,
	release = function() pressedCell = nil end,
}

--------------------------------------------------------------------------------
-- drawing

-- Deselect, as a text button in BAR's order menu look (BAR draws commands as text). It
-- was BAR's ecostats cross turned 45 degrees until 0.22; it was hard to tell what it did.
-- On the desktop a left click on empty ground deselects; on the phone that tap gives
-- the context order, so the button stays (a two finger tap also deselects).
local function drawDeselect(c)
	ui.button(c.x0, c.y0, c.x1, c.y1, { label = "Deselect", fontSize = 9.5, state = pressedCell == c and "pressed" or nil })
end

local function drawSegment(s)
	ui.panel(s.x0, s.y0, s.x1, s.y1)
	for _, c in ipairs(s.cells) do
		local pressed = pressedCell == c
		if c.kind == "close" then
			drawDeselect(c)
		elseif c.kind == "card" then
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, count = c.count, selected = pressed })
		elseif c.kind == "group" then
			if c.udid then
				ui.unitCell(c.x0, c.y0, c.x1, c.y1, {
					unitDefID = c.udid, group = c.gid, count = c.count, selected = pressed or c.current,
				})
			else
				ui.emptyCell(c.x0, c.y0, c.x1, c.y1, { label = tostring(c.gid) })
			end
		elseif c.kind == "store" then
			if c.plus then
				ui.button(c.x0, c.y0, c.x1, c.y1, { label = "+ " .. c.gid, fontSize = 14, state = pressed and "pressed" or nil })
			else
				ui.emptyCell(c.x0, c.y0, c.x1, c.y1, { label = tostring(c.gid) })
			end
		elseif c.kind == "queued" then
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, queue = c.count, selected = pressed })
		end
	end
	-- 0.24: no repeat badge over the segment; the order row's Repeat carries the state
	-- with its lights, and the badge was a second floating box for the same thing
end

-- the unit a single selected factory is building: BAR's progress sweep and the time
-- left on its queue cell, drawn every frame over the strip's display list
local function drawFactoryProgress()
	for _, s in ipairs(segments) do
		if s.kind == "queue" and s.unit and isFactory[spGetUnitDefID(s.unit) or -1] then
			local buildee = Spring.GetUnitIsBuilding(s.unit)
			local def = buildee and spGetUnitDefID(buildee)
			local c = s.cells[1]
			if def and c and c.udid == def then
				local p, secs = ui.buildProgress(s.unit)
				if p then
					ui.progressCell(c.x0, c.y0, c.x1, c.y1, p, secs)
				end
			end
		end
	end
end

--------------------------------------------------------------------------------

function widget:Initialize()
	layout()
	ui.registerPanel(stripPanel)
	WG.mobileSelection = {
		-- for the live tests: centres as fractions of the view
		cells = function()
			local out = {}
			for _, s in ipairs(segments) do
				for _, c in ipairs(s.cells) do
					out[#out + 1] = { segment = s.kind, kind = c.kind, udid = c.udid, gid = c.gid, count = c.count }
				end
			end
			return out
		end,
		cell = function(kind, key)
			local vsx, vsy = Spring.GetViewGeometry()
			for _, s in ipairs(segments) do
				for _, c in ipairs(s.cells) do
					if c.kind == kind and (key == nil or c.udid == key or c.gid == key) then
						return (c.x0 + c.x1) / 2 / vsx, (c.y0 + c.y1) / 2 / vsy
					end
				end
			end
		end,
		repeating = function()
			for _, s in ipairs(segments) do
				if s.repeating then
					return true
				end
			end
			return false
		end,
	}
end

function widget:Shutdown()
	ui.unregisterPanel("selection.strip")
	ui.uncache("selection.strip")
	WG.mobileSelection = nil
end

local nextLayout = 0
function widget:Update()
	local t = now()
	if t >= nextLayout then
		nextLayout = t + 0.1
		layout()
	end
end

function widget:SelectionChanged()
	nextLayout = 0
end

function widget:MousePress(x, y, button)
	local p = ui.panelAt(x, y)
	if button == 1 and p and MY_PANELS[p.name] and not ui.touching("mouse") then
		ui.pointerDown(x, y, "mouse")
		return true
	end
	return false
end

function widget:MouseRelease(x, y)
	ui.pointerUp(x, y, "mouse")
	return false
end

function widget:DrawScreen()
	if Spring.IsGUIHidden() then
		return
	end
	-- One display list for the strip, redrawn when the layout (every 0.1 s) or a press
	-- changes it. Drawn every frame it cost 6 to 9 ms of Lua a second on the iPhone 12
	-- (FlowUI panels and cells are many small quads; quality.md, Full content).
	local pressed = pressedCell and (pressedCell.x0 or 0) .. "," .. (pressedCell.y0 or 0) or ""
	ui.cached("selection.strip", stripSig .. "#" .. pressed, function()
		for _, s in ipairs(segments) do
			drawSegment(s)
		end
	end)
	drawFactoryProgress()
	gl.Color(1, 1, 1, 1)
end
