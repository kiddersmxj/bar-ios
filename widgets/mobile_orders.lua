-- Orders, Queue and the factory panel for BAR on a phone (mobile UI v2).
--
-- docs/mobile-ui-design.md is the design. This widget draws, with the BAR Mobile UI
-- kit (Include/bar_mobile_ui.lua):
--   * the command column on the right edge for any selection, bottom aligned so Stop
--     and More never move, Queue always on top:
--       builders   Queue (green), Reclaim, Repair, Stop, More
--       army       Queue (red), Fight, Move, Attack, Stop, More
--       factory    Queue (red), Repeat, Fight, Stop, More
--       mixed      Queue (red), Fight, Move, Reclaim, Stop, More
--     An order arms on tap (the button turns white, as BAR's order menu draws the
--     active command) and fires once; tap the white button to disarm. Holding an
--     order button locks it for several orders (gold rim) until it is tapped again.
--   * the banner text: what the next touch does (drawn by the HUD).
--   * the More sheet: every other command of the selection, state commands (fire
--     state, move state, on/off ...) with BAR's state lights, and First (the next
--     order goes to the front of the queue, desktop space+click).
--   * the factory panel: BAR's lab grid (gridmenu_layouts), tap +1, hold +5, hold
--     longer +20 (desktop click, shift+click, ctrl+click). The queue itself and its
--     removal are in the bottom strip (Mobile Selection). A tap on the ground gives
--     the rally point (the context order). New factories start on repeat.
--
-- Orders are armed through the gesture layer (WG.touchGestures.arm, touch_input.lua):
-- Fight, Move and Patrol take a tap or a formation line, area orders a tap or a
-- circle, and this widget gives the orders itself. Without it the order is armed in
-- the engine (Spring.SetActiveCommand) and the old touch input draws it.
--
-- Queue is the desktop shift key, shared with the build widget as WG.mobileQueue.
-- Green adds to the queue, red replaces it. It starts green for builders and red for
-- anything else, and goes back to that whenever the selection changes. Tap latches
-- it; holding flips it only while held. Orders this widget gives carry shift when it
-- is green; an order the engine gives from a tap on the ground (the context order)
-- is reissued with shift; with an order armed in the engine shift is held.
--
-- As a BAR user widget, or with TouchDirect 1, shift is never emulated (the sandbox has
-- no debug.emulateKeyPress): every order this widget gives carries shift in its options,
-- and one the engine gives for an order armed there is reissued with shift, as the
-- context order is (docs/touch-controls.md, Touch as BAR user widgets).

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Orders",
		desc = "Phone command column, Queue, More sheet and factory panel",
		author = "kiddersmxj",
		date = "2026-11-30",
		license = "GNU GPL, v2 or later",
		layer = -1999998,
		enabled = true,
		control = true, -- gives orders: BAR skips it where unit control widgets are off
		replaces = { "Touch Commands", "Order menu" },
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetSelectedUnitsCounts = Spring.GetSelectedUnitsCounts
local spGetActiveCommand = Spring.GetActiveCommand
local spSetActiveCommand = Spring.SetActiveCommand
local spGetActiveCmdDescs = Spring.GetActiveCmdDescs
local spGetActiveCmdDesc = Spring.GetActiveCmdDesc
local spGetCmdDescIndex = Spring.GetCmdDescIndex
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitDefID = Spring.GetUnitDefID
local spGetMyTeamID = Spring.GetMyTeamID
local spTraceScreenRay = Spring.TraceScreenRay
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

-- rawget: BAR's user widget debug answers any name the real one has with a stub that only
-- warns, so a plain lookup is never nil there
local emulateKeyPress = rawget(debug, "emulateKeyPress")
local emulateKeyRelease = rawget(debug, "emulateKeyRelease")
local KEY_LSHIFT = 304 -- SDL 1.2 keysym; KEYSYMS is not a global for BAR widgets
-- the direct path: a BAR user widget (no input emulation), or forced for tests
local direct = Spring.GetConfigInt("TouchDirect", 0) == 1 or not (emulateKeyPress and emulateKeyRelease)

local HOLD_LONG = 1.1 -- s on a factory cell for +20

local timer0 = spGetTimer()
local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

local function gestures()
	return WG.touchGestures
end

--------------------------------------------------------------------------------
-- unit classes

local isFactory, isBuilder, isArmy = {}, {}, {}
for udid, ud in pairs(UnitDefs) do
	local mobile = ud.canMove and not ud.isFactory
	if ud.isFactory then
		isFactory[udid] = true
	elseif ud.isBuilder and mobile then
		isBuilder[udid] = true
	elseif mobile and ud.weapons and #ud.weapons > 0 then
		isArmy[udid] = true
	end
end

local labGrid
do
	local ok, grid = pcall(require, "luaui/configs/gridmenu_config")
	if ok and type(grid) == "table" and grid.getSortedGridForLab then
		labGrid = grid
	end
end

--------------------------------------------------------------------------------
-- commands: names, cursor icons, kit colours, what the next touch does

local INFO = {
	[CMD.FIGHT] = { "Fight", "fight", "fight", "line" },
	[CMD.MOVE] = { "Move", "move", "move", "line" },
	[CMD.PATROL] = { "Patrol", "patrol", "patrol", "line" },
	[CMD.ATTACK] = { "Attack", "attack", "attack", "circle" },
	[CMD.RECLAIM] = { "Reclaim", "reclamate", "reclaim", "circle" },
	[CMD.REPAIR] = { "Repair", "repair", "repair", "circle" },
	[CMD.RESURRECT] = { "Resurrect", "revive", "resurrect", "circle" },
	[CMD.CAPTURE] = { "Capture", "capture", "capture", "circle" },
	[CMD.GUARD] = { "Guard", "defend", "guard", "point" },
	[CMD.MANUALFIRE] = { "D-Gun", "dgun", "manualfire", "point" },
	[CMD.LOAD_UNITS] = { "Load", nil, "loadunits", "circle" },
	[CMD.UNLOAD_UNITS] = { "Unload", nil, "unloadunits", "circle" },
	[CMD.RESTORE] = { "Restore", "restore", "restore", "circle" },
}

-- orders that take a unit when one is tapped (the rest take the ground point)
local TAKES_UNIT = {
	[CMD.ATTACK] = true, [CMD.GUARD] = true, [CMD.REPAIR] = true, [CMD.RECLAIM] = true,
	[CMD.CAPTURE] = true, [CMD.MANUALFIRE] = true, [CMD.LOAD_UNITS] = true,
}
local TAKES_FEATURE = { [CMD.RECLAIM] = true, [CMD.RESURRECT] = true }

-- BAR's own text for a command or a state: its order menu shows
-- BAR.I18N("commands." .. action) on a command cell and "commands." .. state name on a
-- state cell ("factoryqueuemode_normal" reads Queue Mode, "Low Prio" Low Priority).
-- Until 0.24 the More sheet printed the raw names.
local i18nCache = {}
local function barText(key)
	local v = i18nCache[key]
	if v == nil then
		local ok, t = pcall(BAR.I18N, "commands." .. key)
		v = (ok and type(t) == "string" and t ~= "" and not t:find("^commands%.")) and t or false
		i18nCache[key] = v
	end
	return v or nil
end

local function cmdName(id, desc)
	local i = INFO[id]
	if i then
		return i[1]
	end
	if desc then
		return (desc.action and barText(desc.action)) or desc.name or "Order"
	end
	return "Order"
end

local function stateName(raw)
	return raw and (barText(raw) or raw) or nil
end

-- BAR's fire state cell (luaui/Include/ordermenu_firestate.lua): three states, Hold
-- fire, Defend or Return fire, Fire at will, set through BAR's user fire state. Without
-- it the engine's four states cycle as before.
local fireStateOf -- defined with the state commands below
local moreLabel -- defined with the drawing below
local okFirestate, OrderMenuFirestate = pcall(require, "luaui/Include/ordermenu_firestate")
if not okFirestate or type(OrderMenuFirestate) ~= "table" or not OrderMenuFirestate.resolveVirtualIndex then
	OrderMenuFirestate = nil
end

local function cmdColor(id)
	local i = INFO[id]
	return i and ui.color.cmd[i[3]] or ui.color.text
end

local STATE_RED = { 0.9, 0.25, 0.2, 1 }
local STATE_GREEN = { 0.35, 0.9, 0.3, 1 }

--------------------------------------------------------------------------------
-- the selection, refreshed when it or the armed order changes

local sel = { n = 0, kind = "none", has = {}, factoryDef = nil, factories = {} }

local function refreshSelection()
	local counts = spGetSelectedUnitsCounts() or {}
	local b, a, f, other, n = 0, 0, 0, 0, 0
	local factoryDef, best = nil, 0
	for udid, c in pairs(counts) do
		if udid ~= "n" then
			n = n + c
			if isFactory[udid] then
				f = f + c
				if c > best then
					factoryDef, best = udid, c
				end
			elseif isBuilder[udid] then
				b = b + c
			elseif isArmy[udid] then
				a = a + c
			else
				other = other + c
			end
		end
	end
	local kind
	if n == 0 then
		kind = "none"
	elseif f > 0 and b + a + other == 0 then
		kind = "factory"
	elseif b > 0 and a == 0 then
		kind = "builder"
	elseif b > 0 then
		kind = "mixed"
	else
		kind = "army"
	end
	local has = {}
	for _, d in ipairs(spGetActiveCmdDescs() or {}) do
		if not d.disabled then
			has[d.id] = d
		end
	end
	sel.kind, sel.n, sel.has, sel.factoryDef = kind, n, has, factoryDef
	sel.factories = {}
	if kind == "factory" then
		sel.factories = spGetSelectedUnits()
	end
end

local function stateOf(id)
	local d = sel.has[id]
	return d and d.params and tonumber(d.params[1])
end

--------------------------------------------------------------------------------
-- Queue (shared with the build widget)

local queue = { latched = nil, held = false, defaultOn = false, shift = false }

local function queueOn()
	local base = queue.latched
	if base == nil then
		base = queue.defaultOn
	end
	if queue.held then
		return not base
	end
	return base
end

local function engineArmed()
	local _, id = spGetActiveCommand()
	return id
end

local function setShift(on)
	if direct or on == queue.shift then
		return
	end
	if on then
		emulateKeyPress(KEY_LSHIFT)
	else
		emulateKeyRelease(KEY_LSHIFT)
	end
	queue.shift = on
end

-- shift only while something is armed in the engine (no gesture layer, or a building
-- armed the old way): then the engine and BAR's formations queue as with shift held.
-- Not for a build Mobile Build arms only for BAR's previews under its ghost: it orders
-- the building itself.
local function applyShift()
	local mb = WG.mobileBuild
	local preview = mb and mb.previewing and mb.previewing()
	setShift(queueOn() and engineArmed() ~= nil and not preview and sel.n > 0)
end

local function queueReset()
	queue.latched, queue.held = nil, false
	-- builders add by default (desktop players hold shift for nearly all building); so
	-- does the start unit before the game starts, when nothing can be selected
	queue.defaultOn = sel.kind == "builder" or (sel.kind == "none" and Spring.GetGameFrame() == 0)
	applyShift()
end

local function orderOpts(extra)
	local o = {}
	if queueOn() then
		o[#o + 1] = "shift"
	end
	for _, v in ipairs(extra or {}) do
		o[#o + 1] = v
	end
	return o
end

--------------------------------------------------------------------------------
-- giving orders from the gesture layer

local arm = { id = nil, locked = false, handle = nil, first = false, engine = false }
local disarm -- forward

local function selectedFor(id)
	local out = {}
	for _, u in ipairs(spGetSelectedUnits()) do
		out[#out + 1] = u
	end
	return out
end

-- First (insert at the front) applies to the next order only
local function give(units, id, params)
	if #units == 0 then
		return
	end
	if arm.first then
		arm.first = false
		local p = { 0, id, queueOn() and CMD.OPT_SHIFT or 0 }
		for _, v in ipairs(params) do
			p[#p + 1] = v
		end
		spGiveOrderToUnitArray(units, CMD.INSERT, p, { "alt" })
		return
	end
	spGiveOrderToUnitArray(units, id, params, orderOpts())
end

local function afterOrder()
	ui.sound("order")
	ui.haptic("light")
	if not arm.locked then
		disarm()
	end
end

local function onPoint(x, y, z, unitID, sx, sy)
	local id = arm.id
	if not id then
		return
	end
	local units = selectedFor(id)
	if unitID and TAKES_UNIT[id] then
		give(units, id, { unitID })
	elseif TAKES_FEATURE[id] and sx then
		local kind, fid = spTraceScreenRay(sx, sy)
		if kind == "feature" then
			give(units, id, { fid + Game.maxUnits })
		elseif kind == "unit" and id == CMD.RECLAIM then
			give(units, id, { fid })
		else
			give(units, id, { x, y, z, 1 })
		end
	elseif x then
		give(units, id, { x, y, z })
	end
	afterOrder()
end

local function onCircle(x, y, z, radius)
	local id = arm.id
	if not id then
		return
	end
	if radius < 16 then
		return onPoint(x, y, z, nil, nil, nil)
	end
	give(selectedFor(id), id, { x, y, z, radius })
	afterOrder()
end

local function wp(p)
	return p.x or p[1], p.y or p[2], p.z or p[3]
end

-- n points spaced evenly along a drawn path (world points)
local function formationTargets(points, n)
	if n == 1 or #points == 1 then
		local x, y, z = wp(points[#points])
		return { { x, y, z } }
	end
	local cum = { 0 }
	for i = 2, #points do
		local ax, _, az = wp(points[i - 1])
		local bx, _, bz = wp(points[i])
		cum[i] = cum[i - 1] + math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
	end
	local total = cum[#points]
	local targets = {}
	local seg = 2
	for k = 0, n - 1 do
		local d = total * k / (n - 1)
		while seg < #points and cum[seg] < d do
			seg = seg + 1
		end
		local ax, ay, az = wp(points[seg - 1])
		local bx, by, bz = wp(points[seg])
		local len = cum[seg] - cum[seg - 1]
		local f = len > 0 and (d - cum[seg - 1]) / len or 0
		targets[#targets + 1] = { ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f }
	end
	return targets
end

-- A formation line, as BAR's customformations2 lays one: the units spread evenly
-- along the drawn path, each to the point nearest its place along the line's
-- direction, so they do not cross over.
local function onLine(points)
	local id = arm.id
	if not id or not points or #points == 0 then
		return
	end
	local units = selectedFor(id)
	local n = #units
	if n == 0 then
		return
	end
	if #points == 1 or n == 1 then
		local x, y, z = wp(points[#points])
		give(units, id, { x, y, z })
		afterOrder()
		return
	end
	local targets = formationTargets(points, n)
	-- units ordered along the line's direction, matched in order
	local sx, _, sz = wp(points[1])
	local ex, _, ez = wp(points[#points])
	local dx, dz = ex - sx, ez - sz
	local ranked = {}
	for _, u in ipairs(units) do
		local ux, _, uz = spGetUnitPosition(u)
		ranked[#ranked + 1] = { u = u, p = ux and ((ux - sx) * dx + (uz - sz) * dz) or 0 }
	end
	table.sort(ranked, function(a, b) return a.p < b.p end)
	local opts = orderOpts()
	local first = arm.first
	arm.first = false
	for i, r in ipairs(ranked) do
		local t = targets[i]
		if first then
			spGiveOrderToUnit(r.u, CMD.INSERT, { 0, id, queueOn() and CMD.OPT_SHIFT or 0, t[1], t[2], t[3] }, { "alt" })
		else
			spGiveOrderToUnit(r.u, id, t, opts)
		end
	end
	afterOrder()
end

local function shapeFor(id)
	local i = INFO[id]
	if i then
		return i[4]
	end
	local d = sel.has[id]
	if d and (d.type == CMDTYPE.ICON_UNIT_OR_AREA or d.type == CMDTYPE.ICON_AREA) then
		return "circle"
	end
	return "point"
end

local function armOrder(id, locked)
	local g = gestures()
	arm.id, arm.locked, arm.engine = id, locked and true or false, false
	if g and g.arm then
		local spec = { owner = "mobile_orders", shape = shapeFor(id), onPoint = onPoint }
		spec.onLine = function(points, held)
			if spec.shape == "line" then
				onLine(points)
			end
		end
		spec.onCircle = function(x, y, z, r, held)
			onCircle(x, y, z, r)
		end
		spec.onCancel = function()
			arm.id, arm.locked, arm.handle = nil, false, nil
		end
		spec.onTwoTap = function()
			disarm()
		end
		if engineArmed() then
			spSetActiveCommand(nil)
		end
		arm.handle = g.arm(spec)
	else
		local idx = spGetCmdDescIndex(id)
		if idx then
			spSetActiveCommand(idx)
			arm.engine = true
		end
	end
	ui.sound("order")
	applyShift()
end

disarm = function()
	local g = gestures()
	if arm.handle and g and g.disarm then
		local h = arm.handle
		arm.handle = nil
		g.disarm(h)
	end
	if arm.engine and engineArmed() == arm.id then
		spSetActiveCommand(nil)
	end
	arm.id, arm.locked, arm.engine = nil, false, false
	applyShift()
end

local function armedID()
	return arm.id or engineArmed()
end

local function tapOrder(id)
	if arm.id == id then
		disarm()
	else
		armOrder(id, false)
	end
	ui.haptic("light")
end

local function holdOrder(id)
	armOrder(id, true)
	ui.haptic("medium")
end

local function stopOrder()
	local units = spGetSelectedUnits()
	if #units > 0 then
		spGiveOrderToUnitArray(units, CMD.STOP, {}, 0)
	end
	disarm()
	ui.sound("order")
	ui.haptic("light")
end

-- BAR's fire state for the selection: { vi, label, on } or nil (no BAR helper, or the
-- first unit has no user fire state)
local fireCache, fireCacheT = nil, -1
local function fireStateNow()
	if not OrderMenuFirestate then
		return nil
	end
	local u = spGetSelectedUnits()[1]
	if not u then
		return nil
	end
	local ok, vi = pcall(OrderMenuFirestate.resolveVirtualIndex, u)
	if not ok or not vi then
		return nil
	end
	local ok2, desc = pcall(OrderMenuFirestate.buildCmdDesc, sel.has[CMD.FIRE_STATE] or { params = {} }, vi)
	local label = ok2 and desc and OrderMenuFirestate.stateLabel(desc) or nil
	local _, fill = OrderMenuFirestate.pipFill(vi)
	return { vi = vi, label = label, on = fill or 1 }
end

-- read at most four times a second: the More sheet asks every frame it is open, and BAR's
-- helper reads the mod options and copies the command each time
fireStateOf = function(fresh)
	local t = now()
	if fresh or t - fireCacheT > 0.25 then
		fireCache, fireCacheT = fireStateNow(), t
	end
	return fireCache
end

-- a state command cycles, as a click on BAR's order menu cell does
local function cycleState(id)
	if id == CMD.FIRE_STATE then
		local fire = fireStateOf(true)
		if fire and OrderMenuFirestate.giveVirtualIndex and OrderMenuFirestate.nextCycledVirtualIndex then
			local ok = pcall(OrderMenuFirestate.giveVirtualIndex, OrderMenuFirestate.nextCycledVirtualIndex(fire.vi), 0)
			fireCacheT = -1
			if ok then
				ui.sound("click")
				refreshSelection()
				return
			end
		end
	end
	local idx = spGetCmdDescIndex(id)
	if idx then
		spSetActiveCommand(idx, 1, true, false, false, false, false, false)
	end
	ui.sound("click")
	refreshSelection()
end

--------------------------------------------------------------------------------
-- factory production

-- n units of udid on every selected factory (remove: take them off), with the
-- engine's own multipliers (ctrl 20, shift 5), as BAR's grid menu does
local function factoryQueue(udid, n, remove, factories)
	for _, fac in ipairs(factories or sel.factories) do
		local left = n
		while left >= 20 do
			spGiveOrderToUnit(fac, -udid, {}, remove and { "right", "ctrl" } or { "ctrl" })
			left = left - 20
		end
		while left >= 5 do
			spGiveOrderToUnit(fac, -udid, {}, remove and { "right", "shift" } or { "shift" })
			left = left - 5
		end
		for _ = 1, left do
			spGiveOrderToUnit(fac, -udid, {}, remove and { "right" } or {})
		end
	end
	ui.sound(remove and "rem" or "add")
end

local function setRepeat(units, on)
	if #units > 0 then
		spGiveOrderToUnitArray(units, CMD.REPEAT, { on and 1 or 0 }, 0)
	end
end

--------------------------------------------------------------------------------
-- layout

local COLUMNS = {
	builder = { "queue", CMD.RECLAIM, CMD.REPAIR, "stop", "more" },
	army = { "queue", CMD.FIGHT, CMD.MOVE, CMD.ATTACK, "stop", "more" },
	factory = { "queue", "repeat", CMD.FIGHT, "stop", "more" },
	mixed = { "queue", CMD.FIGHT, CMD.MOVE, CMD.RECLAIM, "stop", "more" },
}

-- commands BAR's order menu hides, or that the column, gestures or build grid give
local MORE_SKIP = {
	[CMD.STOP] = true, [CMD.REPEAT] = true, [CMD.LOAD_ONTO] = true, [CMD.GATHERWAIT] = true, [CMD.SELFD] = true,
	[CMD.SQUADWAIT] = true, [CMD.DEATHWAIT] = true, [CMD.TIMEWAIT] = true,
	[CMD.AUTOREPAIRLEVEL] = true, [CMD.INSERT] = true, [CMD.REMOVE] = true,
}

local column, more, factoryCells = {}, {}, {}
local columnRect, moreRect, factoryRect
local moreOpen = false

local function columnKeys()
	local out = {}
	for _, k in ipairs(COLUMNS[sel.kind] or {}) do
		if k == "queue" or k == "more" then
			out[#out + 1] = k
		elseif k == "stop" then
			if sel.has[CMD.STOP] then
				out[#out + 1] = k
			end
		elseif k == "repeat" then
			if sel.has[CMD.REPEAT] then
				out[#out + 1] = k
			end
		elseif sel.has[k] then
			out[#out + 1] = k
		end
	end
	return out
end

-- BAR's order menu also hides these by action: raw move, set unit target, and the
-- blueprint commands (keyboard driven; ShowBlueprintUI 0 on the phone)
local MORE_SKIP_ACTION = { blueprint_place = true, blueprint_create = true, rawmove = true }

local function moreEntries(onColumn)
	local out = {}
	for _, d in ipairs(spGetActiveCmdDescs() or {}) do
		if d.id > 0 and not d.disabled and not MORE_SKIP[d.id] and not onColumn[d.id] and d.name and d.name ~= ""
			and not (d.action and MORE_SKIP_ACTION[d.action]) and d.id ~= 39812 and d.id ~= 34922
			and d.type ~= CMDTYPE.CUSTOM and d.type ~= CMDTYPE.PREV and d.type ~= CMDTYPE.NEXT then
			out[#out + 1] = d
		end
	end
	out[#out + 1] = { id = "first", name = "First" }
	return out
end

local function bounds(list)
	if #list == 0 then
		return nil
	end
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	for _, r in ipairs(list) do
		x0, y0, x1, y1 = math.min(x0, r.x0), math.min(y0, r.y0), math.max(x1, r.x1), math.max(y1, r.y1)
	end
	local pad = ui.pt(3)
	return { x0 - pad, y0 - pad, x1 + pad, y1 + pad }
end

-- the height the two row block reaches from the bottom of the view
local layoutKey
local function layout()
	local vsx, vsy = Spring.GetViewGeometry()
	local safe = ui.safe()
	local size, gap, pad = ui.cell(), ui.gap(), ui.pt(3)
	-- BAR Mobile 0.25: the groups and shortcuts keep the right side a moment after a tap
	-- there, while the group panel is open and during a card drag (mobile_groups.lua)
	local groups = WG.mobileGroups
	if groups and groups.rightBusy and groups.rightBusy() then
		column, factoryCells, more = {}, {}, {}
		columnRect, factoryRect, moreRect = nil, nil, nil
		layoutKey = nil
		return
	end
	local keys = columnKeys()
	local key = table.concat({ vsx, vsy, size, sel.kind, #keys, tostring(moreOpen), tostring(sel.factoryDef),
		tostring(armedID()) }, ",")
	-- Docked (BAR Mobile 0.22): one row along the bottom edge, ending `edge` (16 pt) from
	-- the right side, clear of the rounded corner; Queue first, More in the corner. The
	-- build grid, the factory grid and the More sheet stack above it. Until 0.21 this was a
	-- column five or six cells tall at the full 59 pt inset, which pushed the grid toward
	-- the middle; a tall panel by the side edge meets the Dynamic Island's band.
	local right = vsx - safe.edge
	local bottom = safe.bottom + ui.pt(2)

	column = {}
	local onColumn = {}
	local y0 = bottom + pad
	for i = #keys, 1, -1 do
		local x1 = right - pad - (#keys - i) * (size + gap)
		column[#column + 1] = { key = keys[i], x0 = x1 - size, y0 = y0, x1 = x1, y1 = y0 + size }
		onColumn[keys[i]] = true
	end
	columnRect = bounds(column)
	-- what stacks above the row: right edge at the side inset (it reaches the island's band)
	local above = columnRect and (columnRect[4] + gap) or bottom
	local stackRight = vsx - safe.right

	factoryCells = {}
	-- the More sheet stands where the factory grid does: one at a time (0.24)
	if sel.kind == "factory" and sel.factoryDef and labGrid and not moreOpen then
		local opts = labGrid.getSortedGridForLab(sel.factoryDef, spGetActiveCmdDescs() or {})
		local gx0 = stackRight - pad - 4 * size - 3 * gap
		for i = 1, 12 do
			local r = math.floor((i - 1) / 4)
			local c = (i - 1) % 4
			local cx0 = gx0 + c * (size + gap)
			-- BAR's lab grid: indices 1 to 4 are the bottom row (gui_gridmenu setupCells)
			local cy0 = above + pad + r * (size + gap)
			local o = opts and opts[i]
			factoryCells[i] = {
				udid = o and o.id and -o.id or nil,
				count = o and o.params and tonumber(o.params[1]) or nil,
				x0 = cx0, y0 = cy0, x1 = cx0 + size, y1 = cy0 + size,
			}
		end
	end
	factoryRect = bounds(factoryCells)

	more = {}
	if moreOpen and sel.n > 0 then
		local entries = moreEntries(onColumn)
		-- as many rows as fit between the order row and the banner under the top bar,
		-- then more columns (0.24: a commander's sheet ran off the top of the screen)
		local top = vsy - ui.pt(27 + 3 + 20 + 3)
		local maxRows = math.max(1, math.floor((top - above - 2 * pad + gap) / (size + gap)))
		local cols = math.max(2, math.ceil(#entries / maxRows))
		local rows = math.ceil(#entries / cols)
		local w = cols > 2 and ui.pt(84) or ui.pt(96)
		local sx1 = stackRight - pad
		local sy0 = above + pad
		for i, d in ipairs(entries) do
			local r = math.floor((i - 1) / cols)
			local c = (i - 1) % cols -- 0 = right column, nearest the thumb
			local cx1 = sx1 - c * (w + gap)
			local cy0 = sy0 + (rows - 1 - r) * (size + gap)
			more[#more + 1] = { d = d, x0 = cx1 - w, y0 = cy0, x1 = cx1, y1 = cy0 + size }
		end
	end
	moreRect = bounds(more)
	layoutKey = key
end

local function inRect(r, x, y)
	return x >= r.x0 and x <= r.x1 and y >= r.y0 and y <= r.y1
end

-- the cell under a point, with the kit's hit slop so the edges of a cell count
local function cellAt(list, x, y)
	local slop = ui.pt(ui.HIT_SLOP)
	local best, bestD
	for _, c in ipairs(list) do
		if x >= c.x0 - slop and x <= c.x1 + slop and y >= c.y0 - slop and y <= c.y1 + slop then
			local d = math.abs(x - (c.x0 + c.x1) / 2) + math.abs(y - (c.y0 + c.y1) / 2)
			if not bestD or d < bestD then
				best, bestD = c, d
			end
		end
	end
	return best
end

--------------------------------------------------------------------------------
-- panels

local pressed = {} -- panel name -> cell under the finger

local function tapColumn(b)
	local key = b.key
	if key == "queue" then
		local cur = queueOn()
		queue.held = false
		queue.latched = not cur
		applyShift()
		ui.sound("click")
		ui.haptic("light")
	elseif key == "stop" then
		stopOrder()
	elseif key == "more" then
		moreOpen = not moreOpen
		ui.sound("click")
		ui.haptic("light")
	elseif key == "repeat" then
		setRepeat(spGetSelectedUnits(), (stateOf(CMD.REPEAT) or 0) ~= 1)
		ui.sound("click")
		ui.haptic("light")
	elseif type(key) == "number" then
		tapOrder(key)
	end
	refreshSelection()
end

local columnPanel = {
	name = "orders.column",
	rect = function() return columnRect end,
	z = 10,
	press = function(x, y) pressed.column = cellAt(column, x, y) end,
	tap = function(x, y)
		local b = cellAt(column, x, y)
		if b then
			tapColumn(b)
		end
	end,
	hold = function(x, y)
		local b = cellAt(column, x, y)
		if not b then
			return
		end
		if b.key == "queue" then
			queue.held = true
			pressed.queueHeld = true
			applyShift()
			ui.haptic("medium")
		elseif type(b.key) == "number" then
			holdOrder(b.key)
		else
			tapColumn(b)
		end
	end,
	release = function()
		if pressed.queueHeld then
			pressed.queueHeld = nil
			queue.held = false
			applyShift()
		end
		pressed.column = nil
	end,
}

local function tapMore(c)
	local d = c.d
	if d.id == "first" then
		arm.first = not arm.first
		ui.sound("click")
	elseif d.type == CMDTYPE.ICON_MODE then
		cycleState(d.id)
	elseif d.type == CMDTYPE.ICON then
		-- no target (wait, self-destruct): given at once, as BAR's order menu does
		local idx = spGetCmdDescIndex(d.id)
		if idx then
			spSetActiveCommand(idx, 1, true, false, false, false, false, false)
		end
		ui.sound("order")
		moreOpen = false
	else
		tapOrder(d.id)
		moreOpen = false
	end
	ui.haptic("light")
	refreshSelection()
end

local morePanel = {
	name = "orders.more",
	rect = function() return moreRect end,
	z = 12,
	press = function(x, y) pressed.more = cellAt(more, x, y) end,
	tap = function(x, y)
		local c = cellAt(more, x, y)
		if c then
			tapMore(c)
		end
	end,
	hold = function(x, y)
		local c = cellAt(more, x, y)
		if not c then
			return
		end
		local t = c.d.type
		if c.d.id ~= "first" and t ~= CMDTYPE.ICON_MODE and t ~= CMDTYPE.ICON then
			holdOrder(c.d.id)
			moreOpen = false
		else
			tapMore(c)
		end
	end,
	release = function() pressed.more = nil end,
}

local factoryHold -- {cell, t, long}
local factoryPanel = {
	name = "orders.factory",
	rect = function() return factoryRect end,
	z = 10,
	press = function(x, y) pressed.factory = cellAt(factoryCells, x, y) end,
	tap = function(x, y)
		local c = cellAt(factoryCells, x, y)
		if c and c.udid then
			factoryQueue(c.udid, 1)
			ui.haptic("light")
		end
	end,
	hold = function(x, y)
		local c = cellAt(factoryCells, x, y)
		if c and c.udid then
			factoryQueue(c.udid, 5)
			ui.haptic("medium")
			factoryHold = { cell = c, t = now() }
		end
	end,
	release = function()
		factoryHold = nil
		pressed.factory = nil
	end,
}

-- hold longer: +15 more (20 in all) while the finger stays down
local function factoryHoldUpdate()
	if factoryHold and not factoryHold.long and now() - factoryHold.t >= HOLD_LONG - ui.HOLD_TIME then
		if ui.isPressed("orders.factory") then
			factoryHold.long = true
			factoryQueue(factoryHold.cell.udid, 15)
			ui.haptic("heavy")
		else
			factoryHold = nil
		end
	end
end

--------------------------------------------------------------------------------
-- drawing

local function drawColumn()
	if not columnRect then
		return
	end
	ui.panel(columnRect[1], columnRect[2], columnRect[3], columnRect[4])
	local armed = armedID()
	for _, b in ipairs(column) do
		local key = b.key
		local opts = { fontSize = 10 }
		local isPressed = pressed.column == b
		if key == "queue" then
			-- BAR's state command look: the label names the state (Queue adds, as
			-- shift+click; Direct replaces, as a plain click), red or green light
			opts.label = queueOn() and "Queue" or "Direct"
			opts.fontSize = 12
			local on = queueOn()
			opts.lights = { count = 2, on = on and 2 or 1, colors = { STATE_RED, STATE_GREEN } }
		elseif key == "stop" then
			opts.label = "Stop"
			opts.fontSize = 13
			opts.labelColor = ui.color.stop
		elseif key == "more" then
			opts.label = "More"
			opts.fontSize = 13
			if moreOpen then
				opts.state = "lit"
			end
		elseif key == "repeat" then
			-- text only (0.24): BAR's order menu draws Repeat as text with its state lights
			local on = (stateOf(CMD.REPEAT) or 0) == 1
			opts.label = "Repeat"
			opts.fontSize = 12
			opts.lights = { count = 2, on = on and 2 or 1, colors = { STATE_RED, STATE_GREEN } }
		else
			-- text only, in the command's colour, as BAR's order menu draws commands; the
			-- cursor icon over the label (until 0.24) crowded the 44 pt cell
			opts.label = cmdName(key, sel.has[key])
			opts.labelColor = cmdColor(key)
			opts.fontSize = 13
			if armed == key then
				opts.state = "armed"
			end
		end
		if isPressed and opts.state == nil then
			opts.state = "pressed"
		end
		ui.button(b.x0, b.y0, b.x1, b.y1, opts)
		if armed == key and arm.locked then
			ui.glow(b.x0, b.y0, b.x1, b.y1, ui.color.gold, 4)
		end
	end
end

-- a More cell's text and state lights, in BAR's words
moreLabel = function(d)
	local label = d.id == "first" and "First" or cmdName(d.id, d)
	local fire = d.id == CMD.FIRE_STATE and fireStateOf()
	if fire then
		return stateName(fire.label) or label, { count = 3, on = fire.on, colors = { STATE_RED, ui.color.gold, STATE_GREEN } }
	elseif d.type == CMDTYPE.ICON_MODE and d.params and #d.params > 1 then
		local n = #d.params - 1
		local cur = (tonumber(d.params[1]) or 0) + 1
		local colors = {}
		for k = 1, n do
			colors[k] = k == 1 and STATE_RED or (k == n and STATE_GREEN or ui.color.gold)
		end
		return stateName(d.params[cur + 1]) or label, { count = n, on = cur, colors = colors }
	end
	return label, nil
end

local function drawMore()
	if not moreRect then
		return
	end
	ui.panel(moreRect[1], moreRect[2], moreRect[3], moreRect[4])
	local armed = armedID()
	for _, c in ipairs(more) do
		local d = c.d
		local label, lights = moreLabel(d)
		local opts = { label = label, fontSize = 12, labelColor = cmdColor(d.id), lights = lights }
		if (d.id == "first" and arm.first) or armed == d.id then
			opts.state = "armed"
		elseif pressed.more == c then
			opts.state = "pressed"
		end
		ui.button(c.x0, c.y0, c.x1, c.y1, opts)
	end
end

local function drawFactory()
	if not factoryRect then
		return
	end
	ui.panel(factoryRect[1], factoryRect[2], factoryRect[3], factoryRect[4])
	-- what the first selected factory is building: BAR's progress sweep on its cell, and
	-- the time left (0.24)
	local fac = sel.factories[1]
	local buildee = fac and Spring.GetUnitIsBuilding(fac)
	local buildDef = buildee and spGetUnitDefID(buildee)
	for _, c in ipairs(factoryCells) do
		if c.udid then
			local ud = UnitDefs[c.udid]
			ui.unitCell(c.x0, c.y0, c.x1, c.y1, {
				unitDefID = c.udid,
				queue = (c.count or 0) > 0 and c.count or nil,
				metal = ud and math.floor(ud.metalCost),
				energy = ud and math.floor(ud.energyCost),
				selected = pressed.factory == c,
			})
			if buildDef and c.udid == buildDef then
				local p, secs = ui.buildProgress(fac)
				if p then
					ui.progressCell(c.x0, c.y0, c.x1, c.y1, p, secs)
				end
			end
		else
			ui.emptyCell(c.x0, c.y0, c.x1, c.y1)
		end
	end
end

--------------------------------------------------------------------------------
-- banner

-- The banner names the armed order (and "locked" when held); no help text (BAR Mobile
-- 0.22: the hints were obvious and in the way)
local lastBanner
local function updateBanner()
	local id = armedID()
	local gold = ui.color.gold
	local b, key
	if id and id > 0 then
		local name = cmdName(id, sel.has[id])
		b = { { name, gold } }
		if arm.locked then
			b[#b + 1] = { "locked", ui.color.white }
		end
		key = name .. tostring(arm.locked)
	elseif arm.first then
		b = { { "First", gold } }
		key = "first"
	end
	if key ~= lastBanner then
		lastBanner = key
		if b then
			ui.setBanner("orders", b, 5)
		else
			ui.clearBanner("orders")
		end
	end
end

--------------------------------------------------------------------------------
-- call-ins

local reissuing = false

-- an order the engine gives from a touch (the context order, or one armed in the
-- engine): Queue green adds shift, First puts it at the front
function widget:CommandNotify(id, params, opts)
	if reissuing or sel.n == 0 then
		return false
	end
	local idx = spGetCmdDescIndex(id)
	local d = idx and spGetActiveCmdDesc(idx)
	if d and (d.type == CMDTYPE.ICON_MODE or d.type == CMDTYPE.ICON) then
		return false
	end
	if id == CMD.STOP or id == CMD.INSERT or id == CMD.REMOVE or (sel.kind == "factory" and id < 0) then
		return false
	end
	local units = spGetSelectedUnits()
	if arm.first then
		arm.first = false
		reissuing = true
		local p = { 0, id, opts.coded or 0 }
		for _, v in ipairs(params) do
			p[#p + 1] = v
		end
		spGiveOrderToUnitArray(units, CMD.INSERT, p, { "alt" })
		reissuing = false
		return true
	end
	if queueOn() and not opts.shift then
		reissuing = true
		local o = { "shift" }
		for _, k in ipairs({ "alt", "ctrl", "right", "meta" }) do
			if opts[k] then
				o[#o + 1] = k
			end
		end
		spGiveOrderToUnitArray(units, id, params, o)
		reissuing = false
		return true
	end
	return false
end

-- an order armed in the engine reached a unit: one shot disarms, a lock stays
local engineGiven = false
function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID)
	if arm.engine and arm.id and cmdID == arm.id and unitTeam == spGetMyTeamID() then
		engineGiven = true
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if isFactory[unitDefID] and unitTeam == spGetMyTeamID() then
		spGiveOrderToUnit(unitID, CMD.REPEAT, { 1 }, 0)
	end
end

function widget:SelectionChanged()
	fireCacheT = -1
	refreshSelection()
	queueReset()
	moreOpen = false
	arm.first = false
	if arm.id then
		disarm()
	end
end

local nextRefresh = 0
local lastEngine
function widget:Update()
	local t = now()
	ui.update()
	-- the engine path: one shot disarms after the order, a lock re-arms if dropped
	if arm.engine and arm.id then
		local a = engineArmed()
		if engineGiven and not arm.locked then
			disarm()
		elseif arm.locked and a == nil and sel.n > 0 then
			local idx = spGetCmdDescIndex(arm.id)
			if idx then
				spSetActiveCommand(idx)
			end
		elseif a ~= arm.id and not arm.locked then
			arm.id, arm.engine = nil, false
		end
		engineGiven = false
	end
	local e = engineArmed()
	if e ~= lastEngine or t > nextRefresh then
		lastEngine = e
		nextRefresh = t + 0.25
		refreshSelection()
	end
	applyShift()
	factoryHoldUpdate()
	layout()
	updateBanner()
end

-- What the finger is drawing for an armed order, in the order's colour: a line with
-- BAR's formation dots where each unit will go, or the area circle.
local DOT = "LuaUI/Images/formationdot.dds"
function widget:DrawWorld()
	local g = gestures()
	if not (arm.id and arm.handle and g and g.drawing) then
		return
	end
	local d = g.drawing()
	if not d then
		return
	end
	local c = cmdColor(arm.id)
	gl.DepthTest(false)
	if d.shape == "line" and d.points and #d.points > 0 then
		gl.LineWidth(3)
		gl.Color(c[1], c[2], c[3], 0.8)
		gl.BeginEnd(GL.LINE_STRIP, function()
			for _, p in ipairs(d.points) do
				local x, y, z = wp(p)
				gl.Vertex(x, y + 4, z)
			end
		end)
		gl.LineWidth(1)
		local n = math.max(1, sel.n)
		gl.Texture(DOT)
		gl.Color(c[1], c[2], c[3], 1)
		local r = 14
		for _, t in ipairs(formationTargets(d.points, n)) do
			local x, y, z = t[1], t[2] + 5, t[3]
			gl.BeginEnd(GL.QUADS, function()
				gl.TexCoord(0, 0) gl.Vertex(x - r, y, z - r)
				gl.TexCoord(1, 0) gl.Vertex(x + r, y, z - r)
				gl.TexCoord(1, 1) gl.Vertex(x + r, y, z + r)
				gl.TexCoord(0, 1) gl.Vertex(x - r, y, z + r)
			end)
		end
		gl.Texture(false)
	elseif d.shape == "circle" and d.x and d.radius then
		gl.LineWidth(3)
		gl.Color(c[1], c[2], c[3], 0.85)
		gl.DrawGroundCircle(d.x, d.y, d.z, d.radius, 48)
		gl.Color(c[1], c[2], c[3], 0.12)
		gl.LineWidth(1)
	end
	gl.DepthTest(true)
	gl.Color(1, 1, 1, 1)
end

-- desktop tests: a mouse press on one of these panels goes through the kit
function widget:MousePress(x, y, button)
	local p = ui.panelAt(x, y)
	if button == 1 and p and p.name:sub(1, 7) == "orders." and not ui.touching("mouse") then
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
	drawFactory()
	drawMore()
	drawColumn()
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- WG: the queue for the build widget, and a surface for the live tests

local function centreOf(r)
	local vsx, vsy = Spring.GetViewGeometry()
	return (r.x0 + r.x1) * 0.5 / vsx, (r.y0 + r.y1) * 0.5 / vsy
end

function widget:Initialize()
	refreshSelection()
	queueReset()
	layout()
	ui.registerPanel(columnPanel)
	ui.registerPanel(morePanel)
	ui.registerPanel(factoryPanel)

	WG.mobileQueue = {
		on = queueOn,
		-- options for an order or placement another widget gives
		opts = function() return queueOn() and { "shift" } or {} end,
		set = function(on)
			queue.latched = on and true or false
			applyShift()
		end,
		hold = function(on)
			queue.held = on and true or false
			applyShift()
		end,
		reset = queueReset,
		-- true on the direct path: shift goes in each order's options, never as a key
		direct = function() return direct end,
		-- "First" from More: the next order or placement goes to the front of the queue
		first = function() return arm.first end,
		clearFirst = function() arm.first = false end,
	}

	WG.mobileOrders = {
		factoryQueue = factoryQueue, -- (udid, n, remove, factories) for the queue strip
		setRepeat = setRepeat,
		kind = function() return sel.kind end,
		armed = armedID,
		locked = function() return arm.locked end,
		disarm = disarm,
		moreOpen = function() return moreOpen end,
		-- names on the column, top to bottom
		shown = function()
			local out = {}
			for i = #column, 1, -1 do
				local k = column[i].key
				out[#out + 1] = type(k) == "number" and cmdName(k, sel.has[k]) or k
			end
			return out
		end,
		-- centres as fractions of the view, for /touchsim
		button = function(name)
			for _, b in ipairs(column) do
				local k = b.key
				if k == name or (type(k) == "number" and cmdName(k, sel.has[k]) == name) then
					return centreOf(b)
				end
			end
		end,
		factoryCell = function(udid)
			for _, c in ipairs(factoryCells) do
				if c.udid == udid then
					return centreOf(c)
				end
			end
		end,
		-- the More sheet's cells: label, the size it is drawn at (fitted from 12 pt), its
		-- lines (one, or two past 9 pt, BAR Mobile 0.29), rect
		moreInfo = function()
			local out = {}
			for _, c in ipairs(more) do
				local label = moreLabel(c.d)
				local size, lines = ui.fitLabel(label, c.x1 - c.x0, 12)
				out[#out + 1] = { label = label, size = size, lines = #lines, x0 = c.x0, y0 = c.y0, x1 = c.x1, y1 = c.y1 }
			end
			return out
		end,
		-- the order row's labels as drawn: label, size in points, lines (BAR Mobile 0.29)
		columnInfo = function()
			local out = {}
			for i = #column, 1, -1 do
				local b = column[i]
				local k = b.key
				local label = type(k) == "number" and cmdName(k, sel.has[k])
					or ({ queue = "Direct", ["repeat"] = "Repeat", stop = "Stop", more = "More" })[k] or k
				local size, lines = ui.fitLabel(label, b.x1 - b.x0, (k == "queue" or k == "repeat") and 12 or 13)
				out[#out + 1] = { label = label, size = size, lines = #lines, x0 = b.x0, y0 = b.y0, x1 = b.x1, y1 = b.y1 }
			end
			return out
		end,
		-- what the first selected factory builds: progress, seconds left
		factoryProgress = function()
			return ui.buildProgress(sel.factories[1])
		end,
		moreCell = function(idOrName)
			for _, c in ipairs(more) do
				if c.d.id == idOrName or c.d.name == idOrName then
					return centreOf(c)
				end
			end
		end,
		-- direct calls, for tests without the gesture layer
		line = onLine,
		circle = onCircle,
		point = onPoint,
	}
end

function widget:Shutdown()
	setShift(false)
	if arm.id then
		disarm()
	end
	ui.unregisterPanel("orders.column")
	ui.unregisterPanel("orders.more")
	ui.unregisterPanel("orders.factory")
	ui.clearBanner("orders")
	WG.mobileQueue = nil
	WG.mobileOrders = nil
end
