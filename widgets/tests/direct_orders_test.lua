-- Off-engine test of Mobile Orders, Mobile Build and Mobile Groups on the direct path
-- (docs/touch-controls.md, Touch as BAR user widgets): loaded as BAR loads a user widget,
-- with the sandbox's debug table (traceback and getinfo only, no input emulation), they
-- must give every order themselves. Also checks the game widget path (the own server's Touch
-- overlay) still emulates shift and the cursor as before.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/direct_orders_test.lua
-- Spring, gl, the gesture layer and the unit defs are stubs; the UI kit is the real one.

local failures = 0
local function check(name, got, want)
	if got == want then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

-- a table whose every missing field is a function that does nothing (gl, unknown Spring)
local function noop()
	local t
	t = setmetatable({}, {
		__index = function(_, k)
			local f = function() end
			rawset(t, k, f)
			return f
		end,
	})
	return t
end

local CMD = {
	STOP = 0, INSERT = 1, REMOVE = 2, WAIT = 5, FIGHT = 16, MOVE = 10, PATROL = 15, ATTACK = 20,
	RECLAIM = 90, REPAIR = 40, RESURRECT = 125, CAPTURE = 130, GUARD = 25, MANUALFIRE = 105,
	LOAD_UNITS = 75, UNLOAD_UNITS = 80, RESTORE = 110, REPEAT = 115, FIRE_STATE = 45,
	MOVE_STATE = 50, OPT_SHIFT = 32, OPT_ALT = 128, LOAD_ONTO = 76, GATHERWAIT = 8, SELFD = 65,
	SQUADWAIT = 7, DEATHWAIT = 6, TIMEWAIT = 9, AUTOREPAIRLEVEL = 135,
}
local CMDTYPE = { ICON = 0, ICON_MODE = 5, ICON_MAP = 10, ICON_AREA = 11, ICON_UNIT = 12,
	ICON_UNIT_OR_MAP = 13, ICON_FRONT = 14, ICON_UNIT_OR_AREA = 16, ICON_BUILDING = 20, CUSTOM = 200,
	NEXT = 201, PREV = 202 }

-- 1 Pawn (army), 2 constructor (builds 3), 3 solar (4 x 4), 4 Bot Lab (builds 1)
local function unitDefs()
	return {
		[1] = { id = 1, name = "armpw", translatedHumanName = "Pawn", canMove = true, weapons = { {} },
			xsize = 2, zsize = 2, buildOptions = {}, customParams = {} },
		[2] = { id = 2, name = "armck", translatedHumanName = "Constructor", canMove = true, isBuilder = true,
			weapons = {}, xsize = 2, zsize = 2, buildOptions = { 3 }, customParams = {}, buildDistance = 128 },
		[3] = { id = 3, name = "armsolar", translatedHumanName = "Solar", isBuilding = true, weapons = {},
			xsize = 4, zsize = 4, buildOptions = {}, customParams = {}, metalCost = 155, energyCost = 0 },
		[4] = { id = 4, name = "armlab", translatedHumanName = "Bot Lab", isFactory = true, isBuilder = true,
			weapons = {}, xsize = 6, zsize = 6, buildOptions = { 1 }, customParams = {} },
	}
end

-- one fake engine per widget load
local function newWorld(opts)
	opts = opts or {}
	local w = {
		orders = {}, -- { units, id, params, opts } from GiveOrderToUnitArray and GiveOrderToUnit
		active = nil, -- engine armed command id
		warps = {}, emus = {}, keys = {}, commands = {},
		selected = {}, defOf = { [101] = 1, [102] = 1, [103] = 1, [201] = 2, [401] = 4 },
		descs = {}, mouse = { 0, 0, false }, clock = 0, config = opts.config or {},
	}
	local function optsList(o)
		if type(o) ~= "table" then
			return tostring(o)
		end
		local t = {}
		for _, v in ipairs(o) do
			t[#t + 1] = v
		end
		table.sort(t)
		return table.concat(t, ",")
	end
	local function record(units, id, params, o)
		w.orders[#w.orders + 1] = { units = units, id = id, params = params, opts = optsList(o) }
	end
	local S = {
		GetConfigInt = function(k, d) return w.config[k] or d end,
		GetConfigFloat = function(_, d) return d end,
		GetConfigString = function(_, d) return d end,
		SetConfigInt = function(k, v) w.config[k] = v end,
		GetViewGeometry = function() return 2556, 1179 end,
		GetTimer = function() return w.clock end,
		DiffTimers = function(a, b) return a - b end,
		Echo = function() end,
		GetGameFrame = function() return 100 end,
		GetSpectatingState = function() return false end,
		GetMyTeamID = function() return 0 end,
		GetMyPlayerID = function() return 0 end,
		IsGUIHidden = function() return false end,
		GetSelectedUnits = function() return w.selected end,
		GetSelectedUnitsCounts = function()
			local c = {}
			for _, u in ipairs(w.selected) do
				local d = w.defOf[u]
				c[d] = (c[d] or 0) + 1
			end
			return c
		end,
		GetUnitDefID = function(u) return w.defOf[u] end,
		GetUnitTeam = function() return 0 end,
		GetUnitPosition = function(u) return u * 10, 0, u * 10 end,
		GetUnitCommands = function() return {} end,
		GetUnitGroup = function() return nil end,
		GetGroupList = function() return {} end,
		GetTeamUnits = function() return {} end,
		GetActiveCmdDescs = function() return w.descs end,
		GetActiveCmdDesc = function(i) return w.descs[i] end,
		GetCmdDescIndex = function(id)
			for i, d in ipairs(w.descs) do
				if d.id == id then
					return i
				end
			end
		end,
		GetActiveCommand = function()
			if w.active then
				local i
				for k, d in ipairs(w.descs) do
					if d.id == w.active then
						i = k
					end
				end
				return i, w.active
			end
			return nil, nil
		end,
		SetActiveCommand = function(i)
			w.active = i and w.descs[i] and w.descs[i].id or nil
			return true
		end,
		GiveOrderToUnitArray = function(units, id, params, o) record(units, id, params, o) end,
		GiveOrderToUnit = function(u, id, params, o) record({ u }, id, params, o) end,
		Pos2BuildPos = function(_, x, y, z)
			return math.floor(x / 16 + 0.5) * 16, y, math.floor(z / 16 + 0.5) * 16
		end,
		TestBuildOrder = function() return 2 end,
		GetGroundHeight = function() return 0 end,
		GetGroundExtremes = function() return 0, 100 end,
		GetBuildFacing = function() return 0 end,
		WorldToScreenCoords = function(x, y, z) return x / 2, z / 2, 0 end,
		TraceScreenRay = function(x, y) return "ground", { x * 2, 0, y * 2 } end,
		GetMouseState = function() return w.mouse[1], w.mouse[2], w.mouse[3], false, false end,
		WarpMouse = function(x, y) w.warps[#w.warps + 1] = x .. "," .. y; w.mouse[1], w.mouse[2] = x, y end,
		SendCommands = function(c) w.commands[#w.commands + 1] = c end,
		GetTeamRulesParam = function() return nil end,
		GetModOptions = function() return {} end,
		PlaySoundFile = function() end,
		GetCameraState = function() return {} end,
		GetFeatureDefID = function() return nil end,
		GetUnitIsBeingBuilt = function() return false end,
	}
	w.Spring = setmetatable(S, { __index = function(_, k)
		local f = function() end
		rawset(S, k, f)
		return f
	end })
	-- the sandbox's debug (BAR barwidgets.lua: traceback and a safe getinfo), or a game
	-- widget's full one with the emulate functions recording into the world
	local dbg = { traceback = debug.traceback, getinfo = function() return {} end }
	if opts.gameWidget then
		dbg.emulateMouseMove = function(x, y) w.emus[#w.emus + 1] = x .. "," .. y; w.mouse[1], w.mouse[2] = x, y end
		dbg.emulateKeyPress = function(k) w.keys[#w.keys + 1] = "press " .. k end
		dbg.emulateKeyRelease = function(k) w.keys[#w.keys + 1] = "release " .. k end
		dbg.emulateMousePress = function() end
		dbg.emulateMouseRelease = function() end
	else
		-- as BAR's user widget debug: any name the real debug has answers a stub that warns
		local stubbed = { emulateMouseMove = true, emulateMousePress = true, emulateMouseRelease = true,
			emulateKeyPress = true, emulateKeyRelease = true, clearEmulatedInput = true, getlocal = true }
		setmetatable(dbg, { __index = function(_, k) return stubbed[k] and function() end or nil end })
	end
	w.debug = dbg
	return w
end

-- a stub gesture layer: arm hands back a handle and keeps the spec
local function gestureLayer()
	local g = { spec = nil, n = 0 }
	g.arm = function(spec)
		g.n = g.n + 1
		g.spec = spec
		return g.n
	end
	g.disarm = function(h)
		if h == g.n then
			g.spec = nil
		end
	end
	g.drawing = function() return nil end
	g.uiHeld = function() return false end
	return g
end

local function load(path, w, WG)
	local env = setmetatable({
		Spring = w.Spring, debug = w.debug, WG = WG, CMD = CMD, CMDTYPE = CMDTYPE,
		UnitDefs = w.unitDefs, UnitDefNames = {}, FeatureDefs = {}, Game = { maxUnits = 32000, extractorRadius = 90,
			squareSize = 8, mapSizeX = 8192, mapSizeZ = 8192 },
		gl = noop(), GL = noop(), LUAUI_DIRNAME = "widgets/", Platform = {}, BAR = { I18N = function(k) return k end },
		VFS = {
			Include = function(p)
				if p == "widgets/Include/bar_mobile_ui.lua" then
					return w.ui
				end
				return {}
			end,
			FileExists = function() return false end,
			LoadFile = function() return nil end,
		},
		-- BAR gives a user widget its own require (archive reads); its grid menu config
		-- here holds only the solar
		require = function(p)
			if p == "luaui/configs/gridmenu_config" then
				return { getSortedGridForBuilder = function() return { [1] = { id = -3 } } end }
			end
			error("no " .. p)
		end,
		widgetHandler = { actionHandler = { AddAction = function() end, RemoveAction = function() end } },
	}, { __index = _G })
	env.widget = env
	local chunk = assert(loadfile(path))
	setfenv(chunk, env)
	chunk()
	return env
end

-- the real UI kit, against this world's Spring
local function loadKit(w, WG)
	local env
	local function include(path)
		local chunk = assert(loadfile(path))
		setfenv(chunk, env)
		return chunk()
	end
	env = setmetatable({ Spring = w.Spring, WG = WG, gl = noop(), GL = noop(), LUAUI_DIRNAME = "widgets/",
		VFS = { Include = include, FileExists = function() return false end },
		Platform = {}, BAR = { I18N = function(k) return k end } }, { __index = _G })
	w.ui = include("widgets/Include/bar_mobile_ui.lua")
end

local function setup(opts)
	local w = newWorld(opts)
	w.unitDefs = unitDefs()
	local WG = {}
	if not (opts and opts.noGestures) then
		WG.touchGestures = gestureLayer()
	end
	loadKit(w, WG)
	return w, WG
end

local function has(list, v)
	for _, x in ipairs(list) do
		if x == v then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Mobile Orders as a user widget

local ARMY_DESCS = {
	{ id = CMD.STOP, type = CMDTYPE.ICON, name = "Stop", action = "stop" },
	{ id = CMD.MOVE, type = CMDTYPE.ICON_MAP, name = "Move", action = "move" },
	{ id = CMD.FIGHT, type = CMDTYPE.ICON_MAP, name = "Fight", action = "fight" },
	{ id = CMD.ATTACK, type = CMDTYPE.ICON_UNIT_OR_AREA, name = "Attack", action = "attack" },
	{ id = CMD.PATROL, type = CMDTYPE.ICON_MAP, name = "Patrol", action = "patrol" },
}

local function tapButton(w, mo, wid, name)
	local fx, fy = mo.button(name)
	if not fx then
		return false
	end
	local x, y = fx * 2556, fy * 1179
	wid:MousePress(x, y, 1)
	w.clock = w.clock + 0.05
	wid:MouseRelease(x, y)
	w.clock = w.clock + 0.4
	return true
end

do
	local w, WG = setup()
	local o = load("widgets/mobile_orders.lua", w, WG)
	local info = o.widget:GetInfo()
	check("orders: control = true in GetInfo", info.control, true)
	o.widget:Initialize()
	check("orders: direct path without emulation", WG.mobileQueue.direct(), true)

	w.selected = { 101, 102, 103 }
	w.descs = ARMY_DESCS
	o.widget:SelectionChanged()
	o.widget:Update()
	check("orders: army queue starts red", WG.mobileQueue.on(), false)

	check("orders: Move button tapped", tapButton(w, WG.mobileOrders, o.widget, "Move"), true)
	local g = WG.touchGestures
	check("orders: Move armed in the gesture layer", g.spec and g.spec.shape, "line")
	check("orders: nothing armed in the engine", w.active, nil)
	g.spec.onPoint(500, 0, 600)
	local last = w.orders[#w.orders]
	check("orders: tap gives Move directly", last and last.id, CMD.MOVE)
	check("orders: red queue, no shift", last and last.opts, "")
	check("orders: Move target", last and table.concat(last.params, ","), "500,0,600")

	WG.mobileQueue.set(true)
	tapButton(w, WG.mobileOrders, o.widget, "Fight")
	local n0 = #w.orders
	g.spec.onLine({ { 0, 0, 0 }, { 300, 0, 0 } })
	check("orders: a line gives one order per unit", #w.orders - n0, 3)
	check("orders: green queue puts shift in the options", w.orders[#w.orders].opts, "shift")
	check("orders: formation order is Fight", w.orders[#w.orders].id, CMD.FIGHT)

	tapButton(w, WG.mobileOrders, o.widget, "Attack")
	g.spec.onCircle(100, 0, 100, 200)
	last = w.orders[#w.orders]
	check("orders: area attack gives x, y, z, radius", last and table.concat(last.params, ","), "100,0,100,200")
	check("orders: area attack with shift", last and last.opts, "shift")

	-- First: the next order goes to the front of the queue
	o.widget:Update()
	check("orders: no key was ever emulated", #w.keys, 0)
end

do -- the engine path (no gesture layer): shift goes on the engine's order, not as a key
	local w, WG = setup({ noGestures = true })
	local o = load("widgets/mobile_orders.lua", w, WG)
	o.widget:Initialize()
	w.selected = { 101, 102 }
	w.descs = ARMY_DESCS
	o.widget:SelectionChanged()
	o.widget:Update()
	WG.mobileQueue.set(true)
	tapButton(w, WG.mobileOrders, o.widget, "Fight")
	check("orders engine: Fight armed in the engine", w.active, CMD.FIGHT)
	o.widget:Update()
	check("orders engine: shift never pressed as a key", #w.keys, 0)
	local n0 = #w.orders
	local eaten = o.widget:CommandNotify(CMD.FIGHT, { 1, 0, 2 }, { coded = 0 })
	check("orders engine: the engine's order is taken", eaten, true)
	check("orders engine: reissued once", #w.orders - n0, 1)
	check("orders engine: reissued with shift", w.orders[#w.orders].opts, "shift")
	WG.mobileQueue.set(false)
	check("orders engine: red queue leaves the engine's order", o.widget:CommandNotify(CMD.FIGHT, { 1, 0, 2 }, { coded = 0 }), false)
end

do -- the own server game widget path: unchanged, shift held as a key while armed in the engine
	local w, WG = setup({ noGestures = true, gameWidget = true })
	local o = load("widgets/mobile_orders.lua", w, WG)
	o.widget:Initialize()
	check("orders game widget: not direct", WG.mobileQueue.direct(), false)
	w.selected = { 101, 102 }
	w.descs = ARMY_DESCS
	o.widget:SelectionChanged()
	o.widget:Update()
	WG.mobileQueue.set(true)
	tapButton(w, WG.mobileOrders, o.widget, "Fight")
	o.widget:Update()
	check("orders game widget: shift pressed while armed", w.keys[#w.keys], "press 304")
	o.widget:Shutdown()
	check("orders game widget: shift released at shutdown", w.keys[#w.keys], "release 304")
end

do -- TouchDirect 1 forces the direct path in a game widget
	local w, WG = setup({ noGestures = true, gameWidget = true, config = { TouchDirect = 1 } })
	local o = load("widgets/mobile_orders.lua", w, WG)
	o.widget:Initialize()
	check("orders TouchDirect 1: direct", WG.mobileQueue.direct(), true)
	w.selected = { 101 }
	w.descs = ARMY_DESCS
	o.widget:SelectionChanged()
	o.widget:Update()
	WG.mobileQueue.set(true)
	tapButton(w, WG.mobileOrders, o.widget, "Fight")
	o.widget:Update()
	check("orders TouchDirect 1: no key emulated", #w.keys, 0)
end

--------------------------------------------------------------------------------
-- Mobile Build as a user widget

local BUILDER_DESCS = {
	{ id = CMD.STOP, type = CMDTYPE.ICON, name = "Stop", action = "stop" },
	{ id = CMD.MOVE, type = CMDTYPE.ICON_MAP, name = "Move", action = "move" },
	{ id = CMD.REPAIR, type = CMDTYPE.ICON_UNIT_OR_AREA, name = "Repair", action = "repair" },
	{ id = -3, type = CMDTYPE.ICON_BUILDING, name = "armsolar", action = "buildunit_armsolar" },
}

local function buildSetup(opts)
	local w, WG = setup(opts)
	local b = load("widgets/mobile_build.lua", w, WG)
	w.selected = { 201 }
	w.descs = BUILDER_DESCS
	b.widget:Initialize()
	b.widget:SelectionChanged()
	w.clock = w.clock + 1
	b.widget:Update()
	return w, WG, b
end

local function armSolar(w, WG, b)
	local fx, fy = WG.mobileBuild.where("cell", "armsolar")
	if not fx then
		return false
	end
	WG.mobileBuild.tap(fx * 2556, fy * 1179)
	w.clock = w.clock + 1
	b.widget:Update()
	return WG.mobileBuild.state().armed == 3
end

local function buildOrders(w, from)
	local out = {}
	for i = from + 1, #w.orders do
		if w.orders[i].id == -3 then
			out[#out + 1] = w.orders[i]
		end
	end
	return out
end

do
	local w, WG, b = buildSetup()
	check("build: control = true in GetInfo", b.widget:GetInfo().control, true)
	check("build: direct path without emulation", WG.mobileBuild.direct(), true)
	check("build: the grid shows the solar", (WG.mobileBuild.where("cell", "armsolar")) ~= nil, true)
	check("build: solar armed from the grid", armSolar(w, WG, b), true)
	local g = WG.touchGestures
	check("build: ghost armed in the gesture layer", g.spec and g.spec.shape, "ghost")

	-- the ghost under the finger: BAR's previews follow through WarpMouse
	g.spec.onGhost(1000, 0, 800, 500, 400, false)
	b.widget:Update()
	check("build: the solar armed in the engine for BAR's previews", w.active, -3)
	check("build: previewing", WG.mobileBuild.previewing(), 3)
	check("build: WarpMouse puts the cursor on the snapped ghost", w.warps[#w.warps], "504,400")
	check("build: nothing emulated", #w.emus, 0)

	-- a press from the engine's touch to mouse (BAR's minimap) drops the preview first
	w.mouse[3] = true
	b.widget:MousePress(10, 10, 1)
	check("build: a mouse press drops the previewed build", w.active, nil)
	b.widget:Update()
	check("build: preview stays off while the button is down", w.active, nil)
	w.mouse[3] = false
	b.widget:Update()
	check("build: preview back after the release", w.active, -3)

	-- tap parks, a tap on the parked ghost places it: our own order at a Pos2BuildPos point
	WG.mobileQueue = { on = function() return true end, opts = function() return { "shift" } end }
	local n0 = #w.orders
	g.spec.onPoint(1000, 0, 800, nil, 500, 400, "tap")
	check("build: first tap only parks", #buildOrders(w, n0), 0)
	g.spec.onPoint(1000, 0, 800, nil, 500, 400, "tap")
	local placed = buildOrders(w, n0)
	check("build: tap on the parked ghost places one", #placed, 1)
	check("build: placed with -defID at the build position", placed[1] and table.concat(placed[1].params, ","), "1008,0,800,0")
	check("build: Queue puts shift in the options", placed[1] and placed[1].opts, "shift")
	check("build: still armed (Queue)", WG.mobileBuild.state().armed, 3)

	-- a row along a held drag
	n0 = #w.orders
	g.spec.onLine({ { 0, 0, 0 }, { 200, 0, 0 } }, true)
	local row = buildOrders(w, n0)
	check("build: a row places several", #row >= 3, true)
	local shiftRest = true
	for i = 2, #row do
		shiftRest = shiftRest and row[i].opts == "shift"
	end
	check("build: the rest of the row with shift", shiftRest, true)

	-- a block between two fingers, placed by a tap inside it
	n0 = #w.orders
	g.spec.onTwoTap({ 3000, 0, 3000 }, { 3200, 0, 3200 })
	check("build: block parked", WG.mobileBuild.state().block > 1, true)
	local pts = WG.mobileBuild.blockPoints()
	g.spec.onPoint(pts[1].x, 0, pts[1].z, nil, nil, nil, "tap")
	check("build: a tap inside places the block", #buildOrders(w, n0), #pts)

	-- Snap and Rotate in the strip
	local sx, sy = WG.mobileBuild.where("strip", "snap")
	WG.mobileBuild.tap(sx * 2556, sy * 1179)
	check("build: Snap on", WG.mobileBuild.state().snap, true)
	g.spec.onGhost(1010, 0, 810, 505, 405, true)
	local gh = WG.mobileBuild.state().ghost
	-- the footprint's corner (32 elmos wide) on the grid
	check("build: snapped ghost on the 48 elmo grid", gh and (gh.x - 16) % 48 == 0 and (gh.z - 16) % 48 == 0, true)
	local rx, ry = WG.mobileBuild.where("strip", "rotate")
	WG.mobileBuild.tap(rx * 2556, ry * 1179)
	check("build: Rotate sends buildfacing inc", w.commands[#w.commands], "buildfacing inc")
	WG.mobileBuild.tap(sx * 2556, sy * 1179) -- Snap back off for the next runs

	-- disarm from the strip: the engine's preview goes too
	local ax, ay = WG.mobileBuild.where("strip", "armed")
	WG.mobileBuild.tap(ax * 2556, ay * 1179)
	b.widget:Update()
	check("build: disarmed", WG.mobileBuild.state().armed, nil)
	check("build: preview dropped with it", w.active, nil)

	-- a building armed in the engine by anything else: the ghost takes it over
	w.active = -3
	b.widget:Update()
	check("build: engine armed building taken over", WG.mobileBuild.state().armed, 3)
	check("build: no ghost yet, so nothing armed in the engine", w.active, nil)
	n0 = #w.orders
	g.spec.onPoint(640, 0, 640, nil, 320, 320, "tap")
	g.spec.onPoint(640, 0, 640, nil, 320, 320, "tap")
	placed = buildOrders(w, n0)
	check("build: engine armed building placed by our order", #placed, 1)
	check("build: at its build position", placed[1] and table.concat(placed[1].params, ","), "640,0,640,0")
	check("build: no cursor emulation anywhere", #w.emus, 0)
	b.widget:Shutdown()
end

do -- the own server game widget path: unchanged, emulateMouseMove and no takeover
	local w, WG, b = buildSetup({ gameWidget = true })
	check("build game widget: not direct", WG.mobileBuild.direct(), false)
	armSolar(w, WG, b)
	WG.touchGestures.spec.onGhost(1000, 0, 800, 500, 400, false)
	b.widget:Update()
	check("build game widget: emulateMouseMove for the previews", w.emus[#w.emus], "504,400")
	check("build game widget: no WarpMouse", #w.warps, 0)
	local ax, ay = WG.mobileBuild.where("strip", "armed")
	WG.mobileBuild.tap(ax * 2556, ay * 1179)
	b.widget:Update()
	w.active = -3
	b.widget:Update()
	check("build game widget: an engine armed building left to Touch Input", WG.mobileBuild.state().armed, nil)
	b.widget:Shutdown()
end

--------------------------------------------------------------------------------
-- Mobile Groups as a user widget: no orders, so no control flag (it loads where unit
-- control widgets are off), and nothing it calls is outside the sandbox

do
	local w, WG = setup()
	local grp = load("widgets/mobile_groups.lua", w, WG)
	check("groups: no control flag (selection only)", grp.widget:GetInfo().control, nil)
	local ok, err = pcall(function()
		grp.widget:Initialize()
		w.selected = { 101, 201 }
		grp.widget:SelectionChanged()
		w.clock = w.clock + 1
		grp.widget:Update()
		grp.widget:DrawScreen()
		grp.widget:Shutdown()
	end)
	check("groups: runs with the sandbox's debug", ok, true)
	if not ok then
		print("     " .. tostring(err))
	end
	check("groups: no orders given", #w.orders, 0)
end

print(failures == 0 and "all passed" or (failures .. " failed"))
os.exit(failures == 0 and 0 or 1)
