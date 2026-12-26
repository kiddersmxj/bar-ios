-- Test only, not in BAR Mobile: hunts a frame rate drop that stays for a while after the
-- player's input (docs/quality.md, The 2.5 min drop). A user widget: copy it to the write
-- dir's LuaUI/Widgets/. It logs "[fpsdrop]" lines to infolog.txt:
--   sec   once a second: drawn FPS, sim speed, the engine's Draw and Sim ms per second,
--         Lua callins and garbage collection, LuaUI memory, governor level, units, and
--         the touch state (gesture phase, a drag, a banner, an armed command)
--   top   every 5 s: the 12 costliest engine timers (ms per second) and the 12 costliest
--         widgets (BAR's Widget Profiler, which it turns on)
--   state when the touch state changes
-- Plan in LuaUI/Config/fpsdrop.txt, key=value lines, all optional:
--   touches=1    from game second touchFrom to touchTo, every 2 s a fast tap then a drag on
--                a panel or the map, cycling through every shown panel and through
--                selections (none, Pawns, constructor, lab, commander); gives those units
--   touchFrom=40 touchTo=200
--   debug=1      engine timers on (/debug 1 0) for the top lines (default 1)
--   wprof=1      BAR's Widget Profiler on (default 1)
--   quit=300     quit at this game second
--   thermalAt=240 thermalEvery=90   from game second thermalAt, every thermalEvery s send
--                "/qgov thermal 2" and "/qgov thermal 0" in turn, so the governor's thermal
--                step stops and restarts the radar coverage sheet's animation (only with the
--                governor of 29b1551; the step was removed again)

function widget:GetInfo()
	return { name = "FPS Drop Probe", desc = "test only", author = "kiddersmxj", layer = 100001, enabled = true }
end

local getTimer, diff = Spring.GetTimer, Spring.DiffTimers
local plan = { touches = 0, touchFrom = 40, touchTo = 200, debug = 1, wprof = 1, quit = 0, thermalAt = 0,
	thermalEvery = 90 }
local nextThermal, thermalHot = nil, false
local lastTick, lastFrame, draws = nil, 0, 0
local profLast, topLast, topStart = {}, {}, nil
local wcost, wcovered, wgen = {}, 0, -1
local lastState = ""
local units = {}
local queue = {} -- { at = seconds, cmd = string or function }
local combo, target = 0, 0
local clock0 = getTimer()

local function now() return diff(getTimer(), clock0) end
local function log(fmt, ...) Spring.Echo("[fpsdrop] " .. string.format(fmt, ...)) end

local function readPlan()
	local text = VFS.LoadFile("LuaUI/Config/fpsdrop.txt", VFS.RAW) or ""
	for k, v in text:gmatch("([%w_]+)%s*=%s*([%w%.]+)") do plan[k] = tonumber(v) or v end
end

local function rec(name)
	if not Spring.GetProfilerTimeRecord then return nil end
	local ok, t = pcall(Spring.GetProfilerTimeRecord, name)
	return ok and t or nil
end

local function rate(name, secs)
	local t = rec(name)
	if not t then return -1 end
	local prev = profLast[name]
	profLast[name] = t
	if not prev or secs <= 0 then return -1 end
	return (t - prev) / secs
end

local function touchState()
	local parts = {}
	local g = WG.touchGestures
	if g and g.phase then
		local ok, ph = pcall(g.phase)
		parts[#parts + 1] = "gest=" .. tostring(ok and ph or "?")
	end
	local G = WG.mobileGroups
	if G then
		if G.dragging and G.dragging() then parts[#parts + 1] = "gdrag" end
		if G.banner and G.banner() then parts[#parts + 1] = "banner" end
		if G.editor and G.editor() then parts[#parts + 1] = "editor" end
	end
	local B = WG.mobileBuild
	if B then
		if B.previewing and B.previewing() then parts[#parts + 1] = "preview" end
		if B.armed then
			local ok, a = pcall(B.armed)
			if ok and a then parts[#parts + 1] = "barmed=" .. tostring(a) end
		end
	end
	local O = WG.mobileOrders
	if O and O.armed then
		local ok, a = pcall(O.armed)
		if ok and a then parts[#parts + 1] = "oarmed=" .. tostring(a) end
	end
	local _, cmd = Spring.GetActiveCommand()
	if cmd then parts[#parts + 1] = "cmd=" .. tostring(cmd) end
	return table.concat(parts, " ")
end

local function topTimers(secs)
	if not Spring.GetProfilerRecordNames then return "" end
	local rows = {}
	for _, n in ipairs(Spring.GetProfilerRecordNames() or {}) do
		local t = rec(n)
		if t then
			local prev = topLast[n]
			topLast[n] = t
			if prev then rows[#rows + 1] = { n, (t - prev) / secs } end
		end
	end
	table.sort(rows, function(a, b) return a[2] > b[2] end)
	local out = {}
	for i = 1, math.min(12, #rows) do out[#out + 1] = string.format("%s=%.0f", rows[i][1]:gsub(" ", "_"), rows[i][2]) end
	return table.concat(out, " ")
end

local function topWidgets()
	local rows = {}
	for n, s in pairs(wcost) do rows[#rows + 1] = { n, wcovered > 0 and 1000 * s / wcovered or 0 } end
	table.sort(rows, function(a, b) return a[2] > b[2] end)
	local out = {}
	for i = 1, math.min(12, #rows) do out[#out + 1] = string.format("%s=%.1f", rows[i][1]:gsub(" ", "_"), rows[i][2]) end
	wcost, wcovered = {}, 0
	return table.concat(out, " ")
end

-- touches -------------------------------------------------------------------------------

local function sim(fmt, ...)
	return string.format("touchsim " .. fmt, ...)
end

local function giveUnits()
	local com
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		local ud = UnitDefs[Spring.GetUnitDefID(u)]
		if ud and ud.customParams and ud.customParams.iscommander then com = u end
	end
	if not com then return end
	units.com = com
	local x, y, z = Spring.GetUnitPosition(com)
	Spring.SendCommands("cheat 1")
	Spring.SendCommands(string.format("give 6 armpw @%d,%d,%d", x + 250, y, z - 80))
	Spring.SendCommands(string.format("give 1 armck @%d,%d,%d", x - 200, y, z + 250))
	Spring.SendCommands(string.format("give 1 armlab @%d,%d,%d", x + 380, y, z + 360))
	Spring.SendCommands("cheat 0")
end

local function sortUnits()
	units.pawns, units.ck, units.lab = {}, nil, nil
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		local ud = UnitDefs[Spring.GetUnitDefID(u)]
		if ud.name == "armpw" then units.pawns[#units.pawns + 1] = u
		elseif ud.name == "armck" then units.ck = u
		elseif ud.name == "armlab" then units.lab = u end
	end
end

local SELECTIONS = { "none", "pawns", "ck", "lab", "com" }

local function select(kind)
	sortUnits()
	if kind == "none" then Spring.SelectUnitArray({})
	elseif kind == "pawns" then Spring.SelectUnitArray(units.pawns)
	elseif units[kind] then Spring.SelectUnitArray({ units[kind] }) end
end

local function targets()
	local vsx, vsy = Spring.GetViewGeometry()
	local out = {}
	local kit = WG.barMobileUI
	if kit and kit.panels then
		for _, p in ipairs(kit.panels()) do
			if p.visible and p.x0 and p.name ~= "menu" then
				out[#out + 1] = { p.name, (p.x0 + p.x1) / 2 / vsx, (p.y0 + p.y1) / 2 / vsy }
				-- a point near each end of a long panel too: cells, not just the middle
				if (p.x1 - p.x0) > 3 * (p.y1 - p.y0) then
					out[#out + 1] = { p.name .. "L", (p.x0 + (p.x1 - p.x0) * 0.15) / vsx, (p.y0 + p.y1) / 2 / vsy }
					out[#out + 1] = { p.name .. "R", (p.x0 + (p.x1 - p.x0) * 0.85) / vsx, (p.y0 + p.y1) / 2 / vsy }
				elseif (p.y1 - p.y0) > 3 * (p.x1 - p.x0) then
					out[#out + 1] = { p.name .. "B", (p.x0 + p.x1) / 2 / vsx, (p.y0 + (p.y1 - p.y0) * 0.15) / vsy }
					out[#out + 1] = { p.name .. "T", (p.x0 + p.x1) / 2 / vsx, (p.y0 + (p.y1 - p.y0) * 0.85) / vsy }
				end
			end
		end
	end
	out[#out + 1] = { "map", 0.5, 0.55 }
	out[#out + 1] = { "map2", 0.35, 0.45 }
	return out
end

local function at(dt, cmd) queue[#queue + 1] = { at = now() + dt, cmd = cmd } end

local function nextCombo()
	combo = combo + 1
	local sel = SELECTIONS[(math.floor((combo - 1) / 4) % #SELECTIONS) + 1]
	select(sel)
	local list = targets()
	target = target % #list + 1
	local name, fx, fy = list[target][1], list[target][2], list[target][3]
	local kind = combo % 4
	local mx, my = 0.5, 0.55
	local desc
	-- the selection settles for a frame before the panel point is used
	if kind == 0 then
		desc = "tap,drag-to-map"
		at(0.1, sim("tap %.4f %.4f", fx, fy))
		at(0.25, sim("dragto %.4f %.4f %.4f %.4f", fx, fy, mx, my))
	elseif kind == 1 then
		desc = "tap,tap,drag-to-map"
		at(0.1, sim("tap %.4f %.4f", fx, fy))
		at(0.22, sim("tap %.4f %.4f", fx, fy))
		at(0.34, sim("dragto %.4f %.4f %.4f %.4f", fx, fy, mx, my))
	elseif kind == 2 then
		desc = "tap,short-drag"
		at(0.1, sim("tap %.4f %.4f", fx, fy))
		at(0.25, sim("dragto %.4f %.4f %.4f %.4f", fx, fy, fx + (mx - fx) * 0.3, fy + (my - fy) * 0.3))
	else
		desc = "map-tap,drag-onto-panel"
		at(0.1, sim("tap %.4f %.4f", mx, my))
		at(0.25, sim("dragto %.4f %.4f %.4f %.4f", mx, my, fx, fy))
	end
	log("combo %d sel=%s target=%s %.3f,%.3f %s", combo, sel, name, fx, fy, desc)
end

-- callins --------------------------------------------------------------------------------

function widget:Initialize()
	readPlan()
	log("plan touches=%s from=%s to=%s debug=%s wprof=%s quit=%s", plan.touches, plan.touchFrom, plan.touchTo,
		plan.debug, plan.wprof, plan.quit)
	if plan.debug == 1 then Spring.SendCommands("debug 1 0") end
	if plan.wprof == 1 then Spring.SendCommands("luaui enablewidget Widget Profiler") end
end

function widget:DrawScreen()
	draws = draws + 1
end

local gaveAt
local nextComboAt = 0

function widget:Update()
	local M = WG.widgetProfiling
	if M and M.gen and M.gen ~= wgen and M.deltaTime then
		wgen = M.gen
		wcovered = wcovered + M.deltaTime
		for name, e in pairs(M.stats or {}) do wcost[name] = (wcost[name] or 0) + (e.share or 0) * M.deltaTime end
	end

	local t = now()
	for i = #queue, 1, -1 do
		local q = queue[i]
		if t >= q.at then
			table.remove(queue, i)
			Spring.SendCommands(q.cmd)
		end
	end

	local f = Spring.GetGameFrame()
	local gs = f / 30
	if plan.touches == 1 and f > 0 then
		if not gaveAt and gs > 5 then
			giveUnits()
			gaveAt = gs
		end
		if gs >= plan.touchFrom and gs < plan.touchTo and t >= nextComboAt and #queue == 0 then
			nextCombo()
			nextComboAt = t + 2
		end
	end
	if plan.thermalAt > 0 and gs >= plan.thermalAt then
		nextThermal = nextThermal or gs
		if gs >= nextThermal then
			thermalHot = not thermalHot
			log("thermal f=%d send %d", f, thermalHot and 2 or 0)
			Spring.SendCommands("qgov thermal " .. (thermalHot and 2 or 0))
			nextThermal = gs + plan.thermalEvery
		end
	end
	if plan.quit > 0 and gs >= plan.quit then
		log("quit at game second %.0f", gs)
		Spring.SendCommands("quitforce")
		plan.quit = 0
	end

	local st = touchState()
	if st ~= lastState then
		log("state f=%d %s", f, st)
		lastState = st
	end

	if not lastTick then
		lastTick, lastFrame, topStart = getTimer(), f, getTimer()
		return
	end
	local secs = diff(getTimer(), lastTick)
	if secs < 1 then return end
	local gov = WG.qualityGovernor and WG.qualityGovernor.level or -1
	log("sec f=%d gs=%.0f fps=%.1f sim=%.2f draw_ms=%.0f sim_ms=%.0f luau_ms=%.0f luas_ms=%.0f gc_ms=%.0f luamem=%.0f gov=%d units=%d sel=%d anim=%d still=%s",
		f, gs, draws / secs, (f - lastFrame) / secs / 30, rate("Draw", secs), rate("Sim", secs),
		rate("Lua::Callins::Unsynced", secs), rate("Lua::Callins::Synced", secs),
		rate("Lua::CollectGarbage::Unsynced", secs) + rate("Lua::CollectGarbage::Synced", secs),
		collectgarbage("count") / 1024, gov, #Spring.GetAllUnits(), Spring.GetSelectedUnitsCount(),
		Spring.GetConfigInt("RadarPreviewAnimations", 1),
		tostring(WG.qualityGovernor and WG.qualityGovernor.sheetStill))
	draws, lastTick, lastFrame = 0, getTimer(), f
	local ts = diff(getTimer(), topStart)
	if ts >= 5 then
		log("top f=%d timers %s", f, topTimers(ts))
		log("top f=%d widgets %s", f, topWidgets())
		topStart = getTimer()
	end
end

function widget:Shutdown()
	if plan.debug == 1 then Spring.SendCommands("debug 0") end
end
