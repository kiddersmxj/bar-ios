-- Live test of the phone build grid (widgets/mobile_build.lua), not shipped. A user widget:
-- in a BAR Mobile skirmish at the phone's view, with the commander, it plays a scripted
-- opening through /touchsim (area extractor by double tapping the extractor, a row of wind,
-- a Bot Lab placed with the ghost and confirmed by tapping it), then a block of solars,
-- Queue red (replace) against green (add), and folding the grid. Logs [buildtest] PASS or
-- FAIL lines, takes screenshots and quits. Docs: docs/touch-controls.md, Build grid.

function widget:GetInfo()
	return { name = "Mobile Build Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local com, comX, comZ
local spots = {}
local openingStart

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
		check("grid open for the commander on Economy", s.visible and not s.folded and s.tab == 1 and not s.strip)
		local names = {}
		for i = 1, 12 do
			names[#names + 1] = s.cells and s.cells[i] and UnitDefs[s.cells[i]].name or "-"
		end
		log("economy cells: " .. table.concat(names, " "))
		check("BAR's positions: extractor first in the top row", s.cells and s.cells[1] and UnitDefs[s.cells[1]].name == "armmex")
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
		check("wind armed, grid folded into the strip, Row lit", s.armedName == wind and s.strip and s.mode == "row")
		local x, z = freeSpot(wind, 1, -0.4)
		if not x then
			log("no free spot for the row")
			return
		end
		local fx, fy = fingerFor(x, z)
		log(string.format("row from %.0f %.0f, finger at %.3f %.3f", x, z, fx, fy))
		sim("line", fx, fy) -- hold 0.6 s, then drag 0.15 of the view to the right
	end },
	{ 9.68, function()
		check("held drag shows a row", (st().plan or 0) >= 2, tostring(st().plan))
		shot("row")
	end },
	{ 11, function()
		local n = queueOf(wind)
		check("row of 2 or more " .. wind .. " queued", n >= 2, n .. " queued")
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
		sim("tap", fingerFor(x, z))
	end },
	{ 15, function()
		local s = st()
		check("a tap parks the ghost, valid", s.ghost and s.ghost.valid)
		check("a tap only parks it, nothing queued yet", queueOf("armlab") == 0)
		shot("place")
		local vsx, vsy = Spring.GetViewGeometry()
		local gx, gy = mb().ghostScreen()
		if gx then
			sim("tap", gx / vsx, gy / vsy)
		end
	end },
	{ 16, function()
		local n = queueOf("armlab")
		check("tapping the ghost queues the Bot Lab", n == 1)
		local t = Spring.DiffTimers(Spring.GetTimer(), openingStart)
		local m, w, all = queueOf("armmex"), queueOf(wind), select(2, queueOf())
		check("opening under 30 s of taps", t < 30, string.format("%.1f s, %d extractors, %d %s, %d lab, %d orders", t, m, w, wind, n, all))
		shot("opening")
		-- block of solars
		tapWhere("strip", "armed")
	end },
	{ 17, function() tapWhere("tab", 1) end },
	{ 18, function() tapWhere("cell", "armsolar") end },
	{ 19, function() tapWhere("strip", "grid") end },
	{ 20, function()
		check("Grid lit, Row off", st().mode == "grid")
		check("BAR's Grid menu replaced", not WG.gridmenu)
		local x, z = freeSpot("armsolar", 0.3, 1)
		if x then
			sim("holdbox", fingerFor(x, z)) -- hold 0.4 s, then drag 0.2 x 0.2 of the view
		end
	end },
	{ 20.6, function()
		check("held drag shows a block", (st().plan or 0) >= 4, tostring(st().plan))
		shot("block")
	end },
	{ 22, function()
		local n = queueOf("armsolar")
		check("block of 4 or more solars queued", n >= 4, n .. " queued")
		tapWhere("strip", "row")
	end },
	-- Queue: red replaces the commander's queue, green adds to it
	{ 23, function()
		local q = WG.mobileQueue
		check("Queue is green for a builder", q and q.on and q.on())
		if q then
			q.set(false)
		end
		local x, z = freeSpot("armsolar", -1, 0.4)
		if x then
			sim("tap", fingerFor(x, z))
		end
	end },
	{ 24, function()
		local vsx, vsy = Spring.GetViewGeometry()
		local gx, gy = mb().ghostScreen()
		if gx then
			sim("tap", gx / vsx, gy / vsy)
		end
	end },
	{ 25, function()
		local _, total = queueOf()
		check("Queue red: the placement replaces the queue", total == 1, total .. " orders")
		if WG.mobileQueue then
			WG.mobileQueue.set(true)
		end
		local x, z = freeSpot("armsolar", -1, -0.4)
		if x then
			sim("tap", fingerFor(x, z))
		end
	end },
	{ 26, function()
		local vsx, vsy = Spring.GetViewGeometry()
		local gx, gy = mb().ghostScreen()
		if gx then
			sim("tap", gx / vsx, gy / vsy)
		end
	end },
	{ 27, function()
		local _, total = queueOf()
		check("Queue green: the placement adds to the queue", total == 2, total .. " orders")
		tapWhere("strip", "armed")
	end },
	{ 28, function() tapWhere("tab", 1) end },
	{ 29, function()
		check("tapping the open tab folds the grid", st().folded)
		shot("folded")
		tapWhere("tab", 2)
	end },
	{ 30, function()
		check("any tab opens it again", not st().folded and st().tab == 2)
		Spring.SelectUnitArray({})
	end },
	{ 30.5, function()
		check("no builder selected: no grid", not st().visible)
		log(string.format("result %d pass %d fail", results.pass, results.fail))
	end },
	{ 32, function() Spring.SendCommands("quitforce") end },
}

local i = 1
local timer
function widget:Update()
	if not timer then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	if step and t >= step[1] then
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
		i = i + 1
	end
end
