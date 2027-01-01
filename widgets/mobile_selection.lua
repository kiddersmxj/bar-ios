-- The bottom strip for BAR on a phone (mobile UI v2, shortcuts v2 from BAR Mobile 0.25):
-- the idle tray, the selection and its queue.
--
-- docs/mobile-ui-design.md, Shortcuts, idle builders and control groups. Segments, each
-- its own small panel, drawn with the BAR Mobile UI kit and laid from the left edge to
-- the first phone panel on its right (the groups and shortcuts, the order row, a grid):
--   * the idle tray, always first while a builder is idle: BAR's Idle Builders panel
--     with BAR's rule (gui_idle_builders.lua: constructors, commanders, construction
--     turrets and factories with an empty queue, never fighters), BAR's grey z label,
--     one cell per idle type with the number idle. Tap: the idle one of that type
--     nearest the view; tap again: camera to it; each tap after: the next one. Hold:
--     every idle one of that type. A type that has just gone idle glows gold.
--   * a selection: Deselect, then one card per unit type with its BAR unit picture and
--     count. Tap a card: keep only that type; tap again: camera to them. Hold: every
--     one of that type on the map (ctrl+W). Drag a card onto the map: drop that type;
--     onto a group: add it; onto +: a new group (Mobile Groups takes the drop).
--     Deselect drags as the whole selection.
--   * one factory, or builders only: the queue after the cards (for several builders,
--     their queues together). Tap a queue cell removes one of that entry, hold removes
--     all of it. A single factory's first cell shows the unit in production with BAR's
--     progress sweep and the time left.
--   * before the game starts: BAR's pregame build queue, with the same tap and hold.
-- Control groups moved to the right side in 0.25 (mobile_groups.lua). BAR's unit info
-- panel is hidden on phones (Mobile HUD); these cards replace it.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Selection",
		desc = "Phone bottom strip: idle builders, selection cards and the unit's queue",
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
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitCommands = Spring.GetUnitCommands
local spGetFullBuildQueue = Spring.GetFullBuildQueue
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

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

-- BAR's Idle Builders rule (gui_idle_builders.lua refreshUnitDefs): a unit that builds,
-- assists or resurrects, not a spy, infestor or air base. The value says whether it is
-- a factory (idle when its build queue is empty) or not (idle with no orders).
local idleConf = {}
for udid, ud in pairs(UnitDefs) do
	local cp = ud.customParams or {}
	if cp.virtualunit ~= "1" and (ud.buildSpeed or 0) > 0
		and not string.find(ud.name, "spy") and not string.find(ud.name, "infestor")
		and (ud.canAssist or (ud.buildOptions and ud.buildOptions[1]) or ud.canResurrect)
		and not cp.isairbase then
		idleConf[udid] = ud.isFactory and true or false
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

local function sameSet(a, b)
	if #a ~= #b or #a == 0 then
		return false
	end
	local set = {}
	for _, u in ipairs(a) do
		set[u] = true
	end
	for _, u in ipairs(b) do
		if not set[u] then
			return false
		end
	end
	return true
end

--------------------------------------------------------------------------------
-- the idle tray: BAR's Idle Builders list (gui_idle_builders.lua updateList)

local idleByDef = {} -- udid -> { unitID, ... }
local idleTypes = {} -- udids in BAR's order (by unitDefID)
local idleSince = {} -- unitID -> time it was first seen idle
local idleGlow = {} -- udid -> time its gold glow ends
local IDLE_AFTER = 1.5 -- s with no orders before a unit counts (0.21's early alerts)
local GLOW_FOR = 4

local function refreshIdle()
	local team = Spring.GetMyTeamID()
	local t = now()
	local early = Spring.GetGameFrame() < 150
	local inTask = WG.InIdleWorkerTask or {}
	local byDef, seen = {}, {}
	if not early and not Spring.GetSpectatingState() then
		for _, uid in ipairs(Spring.GetTeamUnits(team) or {}) do
			local udid = spGetUnitDefID(uid)
			local fac = udid and idleConf[udid]
			if fac ~= nil and not Spring.GetUnitIsBeingBuilt(uid) and not Spring.GetUnitIsDead(uid) then
				local n = fac and Spring.GetFactoryCommandCount(uid) or Spring.GetUnitCommandCount(uid)
				if inTask[uid] or n == 0 then
					seen[uid] = true
					idleSince[uid] = idleSince[uid] or t
					if t - idleSince[uid] >= IDLE_AFTER then
						byDef[udid] = byDef[udid] or {}
						table.insert(byDef[udid], uid)
					end
				end
			end
		end
	end
	for uid in pairs(idleSince) do
		if not seen[uid] then
			idleSince[uid] = nil
		end
	end
	local types = {}
	for udid, list in pairs(byDef) do
		types[#types + 1] = udid
		-- more idle of this type than before: it glows (replaces the idle banner line)
		if #list > #(idleByDef[udid] or {}) then
			idleGlow[udid] = t + GLOW_FOR
			ui.haptic("light")
		end
	end
	table.sort(types)
	idleByDef, idleTypes = byDef, types
end

-- the view's centre on the ground, as BAR's idle panel measures "nearest"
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
	local d = {}
	for _, u in ipairs(units) do
		local x, _, z = spGetUnitPosition(u)
		d[u] = x and ((x - ox) ^ 2 + (z - oz) ^ 2) or math.huge
	end
	local out = {}
	for i, u in ipairs(units) do
		out[i] = u
	end
	table.sort(out, function(a, b) return d[a] < d[b] end)
	return out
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
		-- cells are square unless they carry their own width (the idle tray's z label)
		local cx = x + pad
		local kept = {}
		for _, c in ipairs(cells) do
			local w = c.w or size
			if cx + w + pad > limit then
				break -- drop cells that do not fit
			end
			c.x0, c.y0, c.x1, c.y1 = cx, y0, cx + w, y1
			cx = cx + w + gap
			kept[#kept + 1] = c
		end
		cells = kept
		if #cells == 0 or (#cells == 1 and cells[1].kind == "zzz") then
			return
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

	-- the idle tray first, always where it was (BAR's Idle Builders: grey z label, then
	-- one cell per idle type, the number idle top left)
	if #idleTypes > 0 then
		local cells = { { kind = "zzz", w = ui.pt(22) } }
		local t = now()
		for _, udid in ipairs(idleTypes) do
			cells[#cells + 1] = { kind = "idle", udid = udid, count = #idleByDef[udid], glow = (idleGlow[udid] or 0) > t }
		end
		segment("idle", cells)
	end

	local pb = #selected == 0 and pregame()
	if pb then
		-- before the start: no units; the start unit's queued buildings
		local qcells = {}
		for _, e in ipairs(pregameQueue(pb)) do
			qcells[#qcells + 1] = { kind = "queued", udid = e.udid, count = e.count, indices = e.indices, pregame = true }
		end
		segment("queue", qcells)
	elseif #selected > 0 then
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
			parts[#parts + 1] = table.concat({ c.kind, c.x0, c.y0, c.x1, c.udid or "", c.count or "",
				tostring(c.glow), tostring(c.dragged) }, ",")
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

-- the idle tray's cycle (gui_idle_builders getNextIdleUnit): the unit picked, the order
-- nearest the view first, and whether the camera has gone to it yet
local idleCur

local function idleTap(c)
	local list = idleByDef[c.udid]
	if not list or #list == 0 then
		return
	end
	local sel = spGetSelectedUnits()
	local cur = idleCur and idleCur.udid == c.udid and #sel == 1 and sel[1] == idleCur.uid
	if not cur then
		-- tap: the idle one of that type nearest the view
		local order = nearestFirst(list)
		idleCur = { udid = c.udid, uid = order[1], order = order, cammed = false }
		spSelectUnitArray({ order[1] })
	elseif not idleCur.cammed then
		-- tap again: camera to it
		idleCur.cammed = true
		centreOn({ idleCur.uid })
	else
		-- each tap after: the next one, camera with it
		local i = 1
		for k, u in ipairs(idleCur.order) do
			if u == idleCur.uid then
				i = k
			end
		end
		local nextU
		for step = 1, #idleCur.order do
			local u = idleCur.order[(i - 1 + step) % #idleCur.order + 1]
			for _, v in ipairs(list) do
				if v == u then
					nextU = u
				end
			end
			if nextU then
				break
			end
		end
		if not nextU then
			idleCur.order = nearestFirst(list)
			nextU = idleCur.order[1]
		end
		idleCur.uid = nextU
		spSelectUnitArray({ nextU })
		centreOn({ nextU })
	end
	ui.sound("add")
end

local function selectionMinus(units)
	local drop = {}
	for _, u in ipairs(units) do
		drop[u] = true
	end
	local keep = {}
	for _, u in ipairs(spGetSelectedUnits()) do
		if not drop[u] then
			keep[#keep + 1] = u
		end
	end
	return keep
end

-- every finished unit of ours of this type on the map (BAR's ctrl+W for one type)
local function allOfType(udid)
	local out = {}
	for _, u in ipairs(Spring.GetTeamUnitsByDefs(Spring.GetMyTeamID(), udid) or {}) do
		if not Spring.GetUnitIsBeingBuilt(u) then
			out[#out + 1] = u
		end
	end
	return out
end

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
		local sel = spGetSelectedUnits()
		if sameSet(sel, c.units) then
			-- tap again: the selection is that type already, camera to them
			centreOn(c.units)
		else
			spSelectUnitArray(c.units)
		end
		ui.sound("click")
	elseif k == "idle" then
		idleTap(c)
	elseif k == "queued" then
		removeQueued(c, false)
	end
	ui.haptic("light")
end

local function hold(c)
	local k = c.kind
	if k == "card" then
		-- every one of that type on the map (0.24 dropped the type here; 0.25 drags it off)
		spSelectUnitArray(allOfType(c.udid))
		ui.sound("click")
		ui.haptic("medium")
	elseif k == "idle" then
		-- every idle one of that type (BAR: shift click on the idle panel)
		spSelectUnitArray(idleByDef[c.udid] or {})
		idleCur = nil
		ui.sound("add")
		ui.haptic("medium")
	elseif k == "queued" then
		removeQueued(c, true)
		ui.haptic("medium")
	end
end

-- a card or Deselect dragged: Mobile Groups shows the groups and takes the drop
local dragCell

local function groupsApi()
	return WG.mobileGroups
end

local function dragPhase(phase, x, y, x0, y0)
	local g = groupsApi()
	if phase == "start" then
		local c = cellAt(x0, y0)
		dragCell = nil
		if not (g and c) then
			return
		end
		if c.kind == "card" then
			dragCell = c
			g.beginDrag({ what = "card", udid = c.udid, units = c.units }, x, y)
		elseif c.kind == "close" then
			dragCell = c
			g.beginDrag({ what = "desel", units = spGetSelectedUnits() }, x, y)
		end
	elseif dragCell and g then
		if phase == "move" then
			g.moveDrag(x, y)
		elseif phase == "end" then
			dragCell = nil
			g.endDrag(x, y)
		else
			dragCell = nil
			g.cancelDrag() -- the system took the touch: no drop
		end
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
	drag = dragPhase,
	dragPoints = 8,
	release = function()
		pressedCell = nil
		if dragCell and groupsApi() then
			groupsApi().cancelDrag()
		end
		dragCell = nil
	end,
}

--------------------------------------------------------------------------------
-- drawing

-- Deselect, as a text button in BAR's order menu look (BAR draws commands as text). It
-- was BAR's ecostats cross turned 45 degrees until 0.22, and players could not tell what it did.
-- On the desktop a left click on empty ground deselects; on the phone that tap gives
-- the context order, so the button stays (a two finger tap also deselects).
local function drawDeselect(c, pressed)
	ui.button(c.x0, c.y0, c.x1, c.y1, { label = "Deselect", fontSize = 9.5, state = pressed and "pressed" or nil })
end

-- BAR's idle builders label: three grey z's rising to the right (gui_idle_builders)
local function drawZzz(c)
	local cx, cy = (c.x0 + c.x1) / 2, (c.y0 + c.y1) / 2
	local zc = { 0.78, 0.78, 0.78, 1 }
	ui.text("z", cx - ui.pt(5.5), cy - ui.pt(4), 9, { font = 2, color = zc, align = "c" })
	ui.text("z", cx, cy, 11, { font = 2, color = zc, align = "c" })
	ui.text("z", cx + ui.pt(5.5), cy + ui.pt(5), 13, { font = 2, color = zc, align = "c" })
end

local function drawSegment(s)
	ui.panel(s.x0, s.y0, s.x1, s.y1)
	for _, c in ipairs(s.cells) do
		-- the layout is remade every 0.1 s, so the pressed cell is matched by place
		local pressed = pressedCell ~= nil and pressedCell.x0 == c.x0 and pressedCell.y0 == c.y0
		if c.kind == "close" then
			drawDeselect(c, pressed)
		elseif c.kind == "zzz" then
			drawZzz(c)
		elseif c.kind == "idle" then
			if c.glow then
				ui.glow(c.x0, c.y0, c.x1, c.y1, ui.color.gold, 7)
			end
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, queue = c.count > 1 and c.count or nil,
				selected = pressed or c.glow, groupIcon = false })
		elseif c.kind == "card" then
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, count = c.count, selected = pressed,
				dim = dragCell ~= nil and dragCell.udid == c.udid and dragCell.kind == "card" })
		elseif c.kind == "queued" then
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, { unitDefID = c.udid, queue = c.count, selected = pressed })
		end
	end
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
					out[#out + 1] = { segment = s.kind, kind = c.kind, udid = c.udid, count = c.count, glow = c.glow }
				end
			end
			return out
		end,
		cell = function(kind, key)
			local vsx, vsy = Spring.GetViewGeometry()
			for _, s in ipairs(segments) do
				for _, c in ipairs(s.cells) do
					if c.kind == kind and (key == nil or c.udid == key) then
						return (c.x0 + c.x1) / 2 / vsx, (c.y0 + c.y1) / 2 / vsy
					end
				end
			end
		end,
		-- a segment's rect in pixels ("idle", "selection", "queue"), for the hints
		segmentRect = function(kind)
			for _, s in ipairs(segments) do
				if s.kind == kind then
					return { s.x0, s.y0, s.x1, s.y1 }
				end
			end
		end,
		idle = function()
			return idleByDef
		end,
		-- a cell under the point with a hold action (the gold hold ring)
		holdable = function(x, y)
			local c = cellAt(x, y)
			return c ~= nil and (c.kind == "card" or c.kind == "idle" or c.kind == "queued")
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
local nextIdle = 0
function widget:Update()
	local t = now()
	if t >= nextIdle then
		nextIdle = t + 0.5
		refreshIdle()
	end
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
	-- One display list for the strip, redrawn when the layout (every 0.1 s) or a press
	-- changes it. Drawn every frame it cost 6 to 9 ms of Lua a second on the iPhone 12
	-- (FlowUI panels and cells are many small quads; quality.md, Full content).
	local pressed = pressedCell and (pressedCell.x0 or 0) .. "," .. (pressedCell.y0 or 0) or ""
	local dragged = dragCell and (dragCell.kind .. (dragCell.udid or "")) or ""
	ui.cached("selection.strip", stripSig .. "#" .. pressed .. "#" .. dragged, function()
		for _, s in ipairs(segments) do
			drawSegment(s)
		end
	end)
	drawFactoryProgress()
	gl.Color(1, 1, 1, 1)
end
