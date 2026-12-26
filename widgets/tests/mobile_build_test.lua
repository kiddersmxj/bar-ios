-- Live test of the phone build grid (widgets/mobile_build.lua), not shipped. A user widget:
-- in a BAR Mobile skirmish at the phone's view, with the commander, it plays a scripted
-- opening through /touchsim (area extractor by double tapping the extractor, a bent row of
-- wind from a held drag, a Bot Lab parked by a tap and placed by a tap on its ghost), then
-- the 0.24 placement: cancel over a queued building, a double tap, a block of solars from
-- a two finger tap, Snap on BAR's building grid, Queue red (replace) against green (add),
-- a drag parking the ghost, the overhead camera while placing, and folding the grid. Logs
-- [buildtest] PASS or FAIL lines, takes screenshots and quits. Docs:
-- docs/touch-controls.md, Build grid.

function widget:GetInfo()
	return { name = "Mobile Build Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local com, comX, comZ
local spots = {}
local openingStart
local labX, labZ, dragX, dragZ
local solarsBefore = 0

local function log(s)
	Spring.Echo("[buildtest] " .. s)
end

local function check(name, ok, extra)
	if ok then
		results.pass = results.pass + 1
	else
		results.fail = results.fail + 1
	end
	log((ok and "PASS " or "FAIL ") .. name .. (extra and ("  (" .. extra .. ")") or ""))
end

local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
end

local function mb()
	return WG.mobileBuild
end

local function st()
	return mb() and mb().state() or {}
end

local function sim(script, fx, fy)
	if fx then
		Spring.SendCommands(string.format("touchsim %s %.4f %.4f", script, fx, fy))
	else
		log("no target for " .. script)
	end
end

local function tapWhere(kind, key)
	local fx, fy = mb().where(kind, key)
	if not fx then
		log("not shown: " .. kind .. " " .. tostring(key))
	end
	sim("tap", fx, fy)
end

-- the view fraction where a finger goes so the ghost sits over world x, z
local function fingerFor(x, z)
	local vsx, vsy = Spring.GetViewGeometry()
	local sx, sy = mb().fingerFor(x, z)
	return sx / vsx, sy / vsy
end

-- the first building of the parked block (WG.mobileBuild.blockPoints)
function blockFirst()
	local pts = mb().blockPoints and mb().blockPoints()
	return pts and pts[1]
end

local function screenFrac(x, z)
	local vsx, vsy = Spring.GetViewGeometry()
	local sx, sy = Spring.WorldToScreenCoords(x, Spring.GetGroundHeight(x, z), z)
	return sx / vsx, sy / vsy
end

local function queueOf(name)
	local n, total = 0, 0
	for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
		total = total + 1
		if name and c.id == -UnitDefNames[name].id then
			n = n + 1
		end
	end
	return n, total
end

-- a free place for a building near the commander, in the direction dx, dz. With
-- `open`, also clear of trees and rocks within 160 elmos (a canopy is drawn over the
-- ghost model: it hid the Bot Lab's on Fallendell, touch-controls.md, Build grid v2)
-- and in the middle of the view, so the ghost and the tap on it stay on screen
local function freeSpot(name, dx, dz, open)
	local udid = UnitDefNames[name].id
	for d = 160, 600, 32 do
		local x, z = comX + dx * d, comZ + dz * d
		local bx, by, bz = Spring.Pos2BuildPos(udid, x, Spring.GetGroundHeight(x, z), z, 0)
		local sx, sy = Spring.WorldToScreenCoords(bx, by, bz)
		local vsx, vsy = Spring.GetViewGeometry()
		local inView = sx > vsx * 0.2 and sx < vsx * 0.7 and sy > vsy * 0.3 and sy < vsy * 0.7
		if Spring.TestBuildOrder(udid, bx, by, bz, 0) ~= 0
			and not (open and (#Spring.GetFeaturesInCylinder(bx, bz, 160) > 0 or not inView)) then
			local clear = true
			for _, s in ipairs(spots) do
				if (s.x - bx) ^ 2 + (s.z - bz) ^ 2 < 120 ^ 2 then
					clear = false
				end
			end
			for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
				if c.id < 0 and c.params[3] and (c.params[1] - bx) ^ 2 + (c.params[3] - bz) ^ 2 < 110 ^ 2 then
					clear = false
				end
			end
			if clear then
				return bx, bz
			end
		end
	end
end

local wind = "armwin"
local steps = {
	{ 4, function()
		local units = Spring.GetTeamUnits(Spring.GetMyTeamID())
		com = units[1]
		comX, _, comZ = Spring.GetUnitPosition(com)
		Spring.SetCameraTarget(comX, Spring.GetGroundHeight(comX, comZ), comZ, 0)
		local cs = Spring.GetCameraState()
		if cs.dist then
			cs.dist = 1100
		end
		if cs.height then
			cs.height = 1100
		end
		Spring.SetCameraState(cs, 0)
		Spring.SelectUnitArray({ com })
		local list = WG.resource_spot_finder and WG.resource_spot_finder.metalSpotsList or {}
		local sorted = {}
		for _, s in ipairs(list) do
			sorted[#sorted + 1] = s
		end
		table.sort(sorted, function(a, b)
			return (a.x - comX) ^ 2 + (a.z - comZ) ^ 2 < (b.x - comX) ^ 2 + (b.z - comZ) ^ 2
		end)
		spots = { sorted[1], sorted[2] }
		log(string.format("commander %d at %.0f %.0f, %d metal spots, nearest %.0f and %.0f elmos",
			com or -1, comX or -1, comZ or -1, #list,
			sorted[1] and math.sqrt((sorted[1].x - comX) ^ 2 + (sorted[1].z - comZ) ^ 2) or -1,
			sorted[2] and math.sqrt((sorted[2].x - comX) ^ 2 + (sorted[2].z - comZ) ^ 2) or -1))
	end },
	{ 5.5, function()
		local s = st()
		check("grid opens on BAR's home page (quick builds) for the commander", s.visible and not s.folded and s.tab == 0 and not s.strip, "tab " .. tostring(s.tab))
		local names = {}
		for i = 1, 12 do
			names[#names + 1] = s.cells and s.cells[i] and UnitDefs[s.cells[i]].name or "-"
		end
		log("economy cells: " .. table.concat(names, " "))
		check("home page holds the extractor", (function()
			for i = 1, 12 do
				if s.cells and s.cells[i] and UnitDefs[s.cells[i]].name == "armmex" then
					return true
				end
			end
		end)() or false)
		if Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "unitdef_blocked_" .. UnitDefNames[wind].id) then
			-- BAR blocks wind on a windless map (Red Comet): the cell must be dimmed
			-- (a tap on a dim cell arms nothing), else a row previews green and queues nothing
			check("wind blocked by BAR: its cell is dimmed", not (s.enabled or {})[UnitDefNames[wind].id])
			log("no wind on this map, using solar")
			wind = "armsolar"
		elseif not (mb().where("cell", wind)) then
			log("no wind cell, using solar")
			wind = "armsolar"
		end
		shot("grid")
		-- the opening: area extractor, double tap
		openingStart = Spring.GetTimer()
		local fx, fy = mb().where("cell", "armmex")
		sim("doubletap", fx, fy)
	end },
	{ 6.5, function()
		local s = st()
		check("double tap on the extractor arms area extractor", s.areaMex and s.armedName == "armmex")
		check("placing strip shows the area extractor alone", s.strip)
		-- circle: the draw script moves 0.18 x 0.06 of the view from its start
		local a, b = spots[1], spots[2]
		if a and b then
			local mx, mz = (a.x + b.x) / 2, (a.z + b.z) / 2
			local fx, fy = screenFrac(mx, mz)
			local vsx, vsy = Spring.GetViewGeometry()
			local _, p0 = Spring.TraceScreenRay(fx * vsx, fy * vsy, true)
			local _, p1 = Spring.TraceScreenRay((fx + 0.18) * vsx, (fy + 0.06) * vsy, true)
			if p0 and p1 then
				log(string.format("circle radius %.0f, spots %.0f apart", math.sqrt((p1[1] - p0[1]) ^ 2 + (p1[3] - p0[3]) ^ 2),
					math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)))
			end
			sim("draw", fx, fy)
		end
	end },
	{ 6.72, function() shot("areamex") end },
	{ 8, function()
		local n = queueOf("armmex")
		check("area extractor queued 2 or more extractors", n >= 2, n .. " queued")
		check("area extractor disarms back to the grid", not st().armed and st().visible and not st().folded)
		tapWhere("cell", wind)
	end },
	{ 9, function()
		local s = st()
		check("wind armed, grid folded into the strip, Snap off", s.armedName == wind and s.strip and not s.snap,
			tostring(s.armedName) .. " strip " .. tostring(s.strip) .. " snap " .. tostring(s.snap))
		local cs = Spring.GetCameraState()
		check("placing turns the camera overhead (0.24)", cs.rx and cs.rx >= math.pi * 0.93, string.format("pitch %.2f", cs.rx or -1))
		local x, z = freeSpot(wind, 1, -0.4)
		if not x then
			log("no free spot for the row")
			return
		end
		local fx, fy = fingerFor(x, z)
		log(string.format("bent row from %.0f %.0f, finger at %.3f %.3f", x, z, fx, fy))
		sim("bentline", fx, fy) -- hold 0.45 s, then right 0.12 and up 0.15 of the view
	end },
	{ 9.6, function()
		check("held drag shows a row", (st().plan or 0) >= 2, tostring(st().plan))
		shot("row")
	end },
	{ 11, function()
		local n = queueOf(wind)
		check("bent row of 3 or more " .. wind .. " queued", n >= 3, n .. " queued")
		-- the row follows the path: some step right, some step along z
		local xs, zs = {}, {}
		for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
			if c.id == -UnitDefNames[wind].id then
				xs[#xs + 1], zs[#zs + 1] = c.params[1], c.params[3]
			end
		end
		local spanX = (#xs > 0) and (math.max(unpack(xs)) - math.min(unpack(xs))) or 0
		local spanZ = (#zs > 0) and (math.max(unpack(zs)) - math.min(unpack(zs))) or 0
		check("the row bends with the finger", spanX >= 40 and spanZ >= 40, string.format("spans %.0f x %.0f elmos", spanX, spanZ))
		check("still armed for the next one", st().armedName == wind)
		tapWhere("strip", "armed")
	end },
	{ 12, function()
		check("tapping the armed cell stops placing", not st().armed and st().visible)
		tapWhere("tab", 4)
	end },
	{ 13, function()
		check("Production tab", st().tab == 4)
		tapWhere("cell", "armlab")
	end },
	{ 14, function()
		check("Bot Lab armed", st().armedName == "armlab")
		local x, z = freeSpot("armlab", -0.6, -1, true)
		for _, d in ipairs({ { -1, 0 }, { 0.6, -1 }, { -1, 0.6 } }) do
			if not x then
				x, z = freeSpot("armlab", d[1], d[2], true)
			end
		end
		if not x then
			log("no open spot for the lab, one near trees")
			x, z = freeSpot("armlab", -0.6, -1)
		end
		if not x then
			log("no free spot for the lab")
			return
		end
		labX, labZ = x, z
		sim("tap", fingerFor(x, z))
	end },
	{ 14.7, function()
		-- 0.24: the first tap only parks the ghost there; nothing is queued
		local s = st()
		check("a tap parks the Bot Lab, queues nothing", queueOf("armlab") == 0 and s.parked,
			queueOf("armlab") .. " queued, parked " .. tostring(s.parked))
		shot("parked")
		sim("tap", fingerFor(labX, labZ))
	end },
	{ 15.5, function()
		local n = queueOf("armlab")
		local d = -1
		for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
			if c.id == -UnitDefNames.armlab.id then
				d = math.sqrt((c.params[1] - labX) ^ 2 + (c.params[3] - labZ) ^ 2)
			end
		end
		check("a tap on the parked ghost queues the Bot Lab there", n == 1 and d >= 0 and d < 24, string.format("%d queued, %.0f elmos off", n, d))
		local t = Spring.DiffTimers(Spring.GetTimer(), openingStart)
		local m, w, all = queueOf("armmex"), queueOf(wind), select(2, queueOf())
		check("opening under 30 s of taps", t < 30, string.format("%.1f s, %d extractors, %d %s, %d lab, %d orders", t, m, w, wind, n, all))
		shot("opening")
		-- over the queued lab: a tap parks the ghost there, showing the cancel
		sim("tap", fingerFor(labX, labZ))
	end },
	{ 16.2, function()
		local s = st()
		check("over a queued building the parked ghost shows a cancel", s.ghost and s.ghost.cancel and s.ghost.cancel >= 1,
			tostring(s.ghost and s.ghost.cancel))
		check("parking over it cancels nothing yet", queueOf("armlab") == 1)
		shot("cancel")
		sim("tap", fingerFor(labX, labZ))
	end },
	{ 17, function()
		check("a tap on it cancels the queued Bot Lab", queueOf("armlab") == 0, queueOf("armlab") .. " queued")
		check("still armed after a cancel", st().armedName == "armlab")
		-- a double tap on a spot places there at once
		sim("doubletap", fingerFor(labX, labZ))
	end },
	{ 18, function()
		check("a double tap queues it again", queueOf("armlab") == 1, queueOf("armlab") .. " queued")
		tapWhere("strip", "armed")
	end },
	{ 18.5, function() tapWhere("tab", 1) end },
	{ 19.1, function() tapWhere("cell", "armsolar") end },
	{ 19.8, function()
		check("BAR's Grid menu replaced", not WG.gridmenu)
		shot("strip")
		local x, z = freeSpot("armsolar", 0.3, 1)
		solarsBefore = queueOf("armsolar")
		if x then
			-- two fingers tapped apart: the block between them, parked (BAR's shift+alt drag)
			sim("blocktap", fingerFor(x, z))
		end
	end },
	{ 20.4, function()
		local s = st()
		check("a two finger tap parks a block, queues nothing", (s.block or 0) >= 4 and queueOf("armsolar") == solarsBefore,
			tostring(s.block) .. " in the block, " .. (queueOf("armsolar") - solarsBefore) .. " queued")
		shot("block")
		-- a tap inside the block (its first building) places all of it
		local p = blockFirst()
		if p then
			sim("tap", fingerFor(p.x, p.z))
		end
	end },
	{ 21.4, function()
		local n = queueOf("armsolar") - solarsBefore
		check("a tap inside the block queues it", n >= 4, n .. " queued")
		-- nothing queued overlaps anything else queued (rows, blocks, taps, BAR's
		-- extractors): footprints from the commander's queue
		local rects, overlaps = {}, 0
		for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
			local ud = c.id < 0 and UnitDefs[-c.id]
			if ud and c.params[3] then
				local hx, hz = ud.xsize * 4, ud.zsize * 4
				if (c.params[4] or 0) % 2 == 1 then
					hx, hz = hz, hx
				end
				for _, r in ipairs(rects) do
					if math.abs(r[1] - c.params[1]) < r[3] + hx - 0.5 and math.abs(r[2] - c.params[3]) < r[4] + hz - 0.5 then
						overlaps = overlaps + 1
					end
				end
				rects[#rects + 1] = { c.params[1], c.params[3], hx, hz }
			end
		end
		check("no queued building overlaps another", overlaps == 0, overlaps .. " overlaps in " .. #rects)
		tapWhere("strip", "snap")
	end },
	{ 22, function()
		check("Snap on", st().snap)
		local x, z = freeSpot("armsolar", -0.5, 1)
		if x then
			sim("tap", fingerFor(x + 13, z - 7))
		end
	end },
	{ 22.6, function()
		local s = st()
		local g = s.ghost
		local fx = UnitDefs[UnitDefNames.armsolar.id].xsize * 4
		local fz = UnitDefs[UnitDefNames.armsolar.id].zsize * 4
		local onGrid = g and math.abs(((g.x - fx) / 48) - math.floor((g.x - fx) / 48 + 0.5)) < 0.01
			and math.abs(((g.z - fz) / 48) - math.floor((g.z - fz) / 48 + 0.5)) < 0.01
		check("Snap puts the parked ghost's corner on BAR's 48 elmo building grid", onGrid and true or false,
			g and string.format("ghost %.0f %.0f", g.x, g.z) or "no ghost")
		shot("snap")
		tapWhere("strip", "snap")
	end },
	-- Queue (adds, stays armed) against Direct (replaces the queue, then stops placing),
	-- flipped with the strip's toggle
	{ 23.2, function()
		check("Snap off again", not st().snap)
		local q = WG.mobileQueue
		check("Queue on for a builder", q and q.on and q.on() and mb().queueOn())
		tapWhere("strip", "queue")
	end },
	{ 23.8, function()
		check("the strip's toggle turns it to Direct", not WG.mobileQueue.on() and not mb().queueOn())
		shot("direct")
		local x, z = freeSpot("armsolar", -1, 0.4)
		if x then
			sim("doubletap", fingerFor(x, z))
		end
	end },
	{ 24.8, function()
		local _, total = queueOf()
		check("Direct: the placement replaces the queue", total == 1, total .. " orders")
		check("Direct: placing stops after one, as a plain click in BAR", not st().armed and st().visible)
		local cs = Spring.GetCameraState()
		check("the pitch goes back after placing", cs.rx and cs.rx < math.pi * 0.93, string.format("pitch %.2f", cs.rx or -1))
		tapWhere("cell", "armsolar")
	end },
	{ 25.4, function()
		tapWhere("strip", "queue")
	end },
	{ 26, function()
		check("the toggle turns it back to Queue", WG.mobileQueue.on())
		local x, z = freeSpot("armsolar", -1, -0.4)
		if x then
			sim("doubletap", fingerFor(x, z))
		end
	end },
	{ 27, function()
		local _, total = queueOf()
		check("Queue: the placement adds to the queue", total == 2, total .. " orders")
		check("Queue: still armed for the next one", st().armedName == "armsolar")
		-- a plain drag: the ghost rides above the finger, the lift parks it there
		local x, z = freeSpot("armsolar", 1, 1, true)
		if not x then
			x, z = freeSpot("armsolar", -1, 1, true)
		end
		if x then
			local vsx, vsy = Spring.GetViewGeometry()
			local fx, fy = mb().fingerFor(x, z, true)
			-- the drag script ends 0.20, 0.10 of the view from its start
			sim("drag", fx / vsx - 0.20, fy / vsy - 0.10)
			dragX, dragZ = x, z
		end
	end },
	{ 27.15, function() shot("drag-lifted") end },
	{ 28, function()
		local s = st()
		local _, total = queueOf()
		check("a drag parks the ghost where it was lifted, queues nothing", s.parked and total == 2 and s.ghost
			and math.sqrt((s.ghost.x - dragX) ^ 2 + (s.ghost.z - dragZ) ^ 2) < 40,
			string.format("%d orders, parked %s", total, tostring(s.parked)))
		if s.ghost then
			sim("tap", screenFrac(s.ghost.x, s.ghost.z))
		end
	end },
	{ 28.8, function()
		local d = -1
		for _, c in ipairs(Spring.GetUnitCommands(com, 200) or {}) do
			if c.id == -UnitDefNames.armsolar.id and dragX then
				local e = math.sqrt((c.params[1] - dragX) ^ 2 + (c.params[3] - dragZ) ^ 2)
				if d < 0 or e < d then
					d = e
				end
			end
		end
		check("a tap on the parked ghost places it where the drag left it", d >= 0 and d < 40, string.format("%.0f elmos off", d))
		tapWhere("strip", "armed")
	end },
	{ 29.3, function() tapWhere("tab", 1) end },
	{ 30.3, function()
		check("tapping the open tab folds the grid", st().folded)
		shot("folded")
		tapWhere("tab", 2)
	end },
	{ 31.3, function()
		check("any tab opens it again", not st().folded and st().tab == 2)
		Spring.SelectUnitArray({})
	end },
	{ 31.8, function()
		check("no builder selected: no grid", not st().visible)
		log(string.format("result %d pass %d fail", results.pass, results.fail))
	end },
	{ 33.3, function() Spring.SendCommands("quitforce") end },
}

local i = 1
local timer
local lag = 0
function widget:Update()
	if not timer then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	-- a step that ran late (a stalled frame, a screenshot) pushes the rest back with it,
	-- so a tap and the check after it keep their spacing
	if step and t >= step[1] + lag then
		lag = math.max(lag, t - step[1])
		if not mb() then
			log("FAIL no WG.mobileBuild")
			Spring.SendCommands("quitforce")
			i = #steps + 1
			return
		end
		local ok, err = pcall(step[2])
		if not ok then
			check("step " .. i .. " ran", false, tostring(err))
		end
		-- and so does a step that stalled while it ran: a screenshot waits for the one
		-- before it to be written, which at 2556 x 1179 on Fallendell is up to a second,
		-- so a tap sent after it would otherwise meet its check in the same frame (the
		-- two cancel checks failed so on both engines, 2026-12-26)
		lag = math.max(lag, Spring.DiffTimers(Spring.GetTimer(), timer) - step[1])
		i = i + 1
	end
end
