-- Live test of range rings while placing, and radar coverage (not shipped). A user widget
-- for a skirmish at the phone's view with the commander. With cheats it gives the player a
-- radar tower and the foe a few units out of sight but in that radar's range, then places a
-- defence turret (Armada's light laser) and a radar, and selects the radar, with a
-- screenshot of each. In BAR Mobile it places through the touch flow (/touchsim taps on the
-- build grid and the map); in plain BAR it arms the build in the engine and puts the cursor
-- on the spot, as a desktop player does. So the two runs give "ours" and "normal BAR" shots
-- of the same scene. Then, in BAR Mobile only, with the turret's ghost parked again, a tap
-- on the minimap and one on the top bar: neither may order the building, and the engine
-- has the build armed at the ghost again after each. Logs [rangetest] lines and quits. Docs: docs/touch-controls.md,
-- Ranges while placing.

function widget:GetInfo()
	return { name = "Build Ranges Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local mobile -- BAR Mobile (WG.mobileBuild) or plain BAR
local com, comX, comZ, dirX
local radarID
local spotLLT, spotRad
local holdX, holdZ -- plain BAR: where the cursor stays

local function log(s)
	Spring.Echo("[rangetest] " .. s)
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

-- whether one of BAR's widgets is running, by its file
local function running(file)
	for _, f in ipairs(widgetHandler:GetActiveWidgetFiles() or {}) do
		if f:find(file, 1, true) then
			return true
		end
	end
	return false
end

local function frac(x, z)
	local vsx, vsy = Spring.GetViewGeometry()
	local sx, sy = Spring.WorldToScreenCoords(x, Spring.GetGroundHeight(x, z), z)
	return sx / vsx, sy / vsy
end

local function sim(script, fx, fy)
	Spring.SendCommands(string.format("touchsim %s %.4f %.4f", script, fx, fy))
end

-- a free build spot for the unit near world x, z
local function spotNear(name, x, z)
	local udid = UnitDefNames[name].id
	for d = 0, 400, 32 do
		for a = 0, 7 do
			local px, pz = x + d * math.cos(a * math.pi / 4), z + d * math.sin(a * math.pi / 4)
			local bx, by, bz = Spring.Pos2BuildPos(udid, px, Spring.GetGroundHeight(px, pz), pz, 0)
			if Spring.TestBuildOrder(udid, bx, by, bz, 0) ~= 0 and #Spring.GetUnitsInCylinder(bx, bz, 60) == 0 then
				return { bx, bz }
			end
		end
	end
	return { x, z }
end

-- BAR Mobile: the grid tab that holds the unit, tried one by one
local tabTry = 0
local function openTabWith(name)
	if mb().where("cell", name) then
		return true
	end
	tabTry = tabTry % 4 + 1
	sim("tap", mb().where("tab", tabTry))
	return false
end

local function armMobile(name)
	local fx, fy = mb().where("cell", name)
	if fx then
		sim("tap", fx, fy)
	else
		log("no cell for " .. name)
	end
end

local function armDesktop(name, spot)
	local idx = Spring.GetCmdDescIndex(-UnitDefNames[name].id)
	Spring.SetActiveCommand(idx)
	holdX, holdZ = spot[1], spot[2]
end

local function park(spot)
	sim("tap", frac(spot[1], spot[2]))
end

local function stopPlacing()
	if mobile then
		local s = mb().state()
		if s.armed then
			sim("tap", mb().where("strip", "armed"))
		end
	else
		Spring.SetActiveCommand(nil)
		holdX = nil
	end
end

-- the engine's armed build and where its cursor is against the spot
local function engineSees(name, spot)
	local _, cmdID = Spring.GetActiveCommand()
	local mx, my = Spring.GetMouseState()
	local _, pos = Spring.TraceScreenRay(mx, my, true)
	local d = pos and math.sqrt((pos[1] - spot[1]) ^ 2 + (pos[3] - spot[2]) ^ 2) or -1
	return cmdID == -UnitDefNames[name].id and d >= 0 and d < 24,
		string.format("active %s, cursor %.0f elmos from the spot", tostring(cmdID), d)
end

local function armThenPark(name, spot)
	return {
		{ 0.0, function()
			if mobile then
				openTabWith(name)
			end
		end },
		{ 0.6, function()
			if mobile then
				openTabWith(name)
			end
		end },
		{ 1.2, function()
			if mobile then
				openTabWith(name)
			end
		end },
		{ 1.8, function()
			if mobile then
				armMobile(name)
			else
				armDesktop(name, spot())
			end
		end },
		{ 2.4, function()
			if mobile then
				park(spot())
			end
		end },
	}
end

local steps = {}
local function add(at, list)
	for _, s in ipairs(list) do
		steps[#steps + 1] = { at + s[1], s[2] }
	end
end

add(3, { { 0, function()
	mobile = mb() ~= nil
	log("mode " .. (mobile and "BAR Mobile" or "plain BAR"))
	local units = Spring.GetTeamUnits(Spring.GetMyTeamID())
	com = units[1]
	comX, _, comZ = Spring.GetUnitPosition(com)
	dirX = comX < Game.mapSizeX / 2 and 1 or -1
	Spring.SetCameraTarget(comX + dirX * 250, Spring.GetGroundHeight(comX, comZ), comZ, 0)
	local cs = Spring.GetCameraState()
	if cs.dist then
		cs.dist = 800
	end
	if cs.height then
		cs.height = 800
	end
	Spring.SetCameraState(cs, 0)
	Spring.SelectUnitArray({ com })
	spotLLT = spotNear("armllt", comX + dirX * 200, comZ - 150)
	spotRad = spotNear("armrad", comX + dirX * 200, comZ + 150)
	Spring.SendCommands("cheat 1")
	log(string.format("commander at %.0f %.0f", comX, comZ))
end }, { 0.5, function()
	-- a radar of ours behind the commander, foes out of sight in its range
	local rx, rz = comX - dirX * 200, comZ - 100
	Spring.SendCommands(string.format("give 1 armrad %d @%d,%d,%d", Spring.GetMyTeamID(), rx,
		Spring.GetGroundHeight(rx, rz), rz))
	local foe
	for _, t in ipairs(Spring.GetTeamList()) do
		if not Spring.AreTeamsAllied(t, Spring.GetMyTeamID()) and t ~= Spring.GetGaiaTeamID() then
			foe = t
		end
	end
	for i = 0, 2 do
		local ex, ez = comX + dirX * 750, comZ - 200 + i * 150
		Spring.SendCommands(string.format("give 1 armwar %d @%d,%d,%d", foe, ex, Spring.GetGroundHeight(ex, ez), ez))
	end
	log("foe team " .. tostring(foe))
end } })
add(4, { { 0, function()
	Spring.SendCommands("cheat 0")
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
		if UnitDefs[Spring.GetUnitDefID(u)].name == "armrad" then
			radarID = u
		end
	end
	check("the radar was given", radarID ~= nil)
	Spring.SelectUnitArray({ com })
end } })

-- a defence turret
add(5, armThenPark("armllt", function() return spotLLT end))
add(8.5, { { 0, function()
	local ok, why = engineSees("armllt", spotLLT)
	check("turret parked: the engine has the build armed at the ghost", ok, why)
	check("Defense Range GL4 is on", running("gui_defenserange_gl4"))
	shot("turret")
end } })
add(9.5, { { 0, stopPlacing } })

-- a radar
add(10.5, armThenPark("armrad", function() return spotRad end))
add(14, { { 0, function()
	local ok, why = engineSees("armrad", spotRad)
	check("radar parked: the engine has the build armed at the ghost", ok, why)
	shot("radar-place")
end } })
add(15, { { 0, stopPlacing } })

-- the radar selected: its coverage, the foes as radar blips
add(21.5, { { 0, function()
	if radarID then
		Spring.SelectUnitArray({ radarID })
		local x, _, z = Spring.GetUnitPosition(radarID)
		Spring.SetCameraTarget(x + dirX * 500, Spring.GetGroundHeight(x, z), z, 0)
	end
end } })
add(23.5, { { 0, function()
	check("Sensor Ranges Radar is on", running("gui_sensor_ranges_radar.lua"))
	local blips = 0
	for _, u in ipairs(Spring.GetAllUnits()) do
		if not Spring.IsUnitAllied(u) then
			local los = Spring.GetUnitLosState(u, Spring.GetMyAllyTeamID(), true)
			if los and los % 2 == 0 and math.floor(los / 2) % 2 == 1 then
				blips = blips + 1
			end
		end
	end
	check("foes in radar range out of sight show as radar blips", blips >= 3, blips .. " blips")
	shot("radar-selected")
end } })
-- BAR Mobile: with the ghost parked and its build armed in the engine for the rings, a
-- tap on the minimap or on a phone panel orders nothing, and the rings come back after
local function buildOrders()
	local n = 0
	for _, c in ipairs(Spring.GetUnitCommands(com, -1) or {}) do
		if c.id < 0 then
			n = n + 1
		end
	end
	return n
end
local function frames()
	local n = 0
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
		local _, _, _, _, b = Spring.GetUnitHealth(u)
		if b and b < 1 then
			n = n + 1
		end
	end
	return n
end
local orders0, frames0
local function comCamera()
	Spring.SetCameraTarget(comX + dirX * 250, Spring.GetGroundHeight(comX, comZ), comZ, 0)
end
local function minimapPoint()
	local vsx, vsy = Spring.GetViewGeometry()
	local px, py, sx, sy = Spring.GetMiniMapGeometry()
	if not px or sx < 4 then
		return nil
	end
	local cx = px + sx * 0.5
	for _, cy in ipairs({ py + sy * 0.5, vsy - py - sy * 0.5 }) do
		if Spring.IsAboveMiniMap(cx, cy) then
			return cx / vsx, cy / vsy
		end
	end
end
local function afterTap(what)
	return {
		{ 0.0, function()
			comCamera()
		end },
		{ 1.0, function()
			if not mobile then
				return
			end
			check(what .. ": no building ordered", buildOrders() == orders0 and frames() == frames0,
				string.format("build orders %d (was %d), nanoframes %d (was %d)", buildOrders(), orders0, frames(), frames0))
			check(what .. ": the ghost is still there", mb().state().ghost ~= nil)
			local ok, why = engineSees("armllt", spotLLT)
			check(what .. ": rings back, the engine has the build armed at the ghost", ok, why)
		end },
	}
end

add(25, { { 0, function()
	if radarID then
		Spring.SelectUnitArray({ com })
	end
	comCamera()
end } })
add(25.5, armThenPark("armllt", function() return spotLLT end))
add(29, { { 0, function()
	if not mobile then
		return
	end
	orders0, frames0 = buildOrders(), frames()
	local ok, why = engineSees("armllt", spotLLT)
	check("parked again: the engine has the build armed", ok, why)
	local fx, fy = minimapPoint()
	check("minimap on screen", fx ~= nil)
	if fx then
		sim("tap", fx, fy)
	end
end } })
add(30, afterTap("minimap tap"))
add(32, { { 0, function()
	if not mobile then
		return
	end
	local kit = WG.barMobileUI
	local x0, y0, x1, y1
	if kit and kit.getRect then
		local r = kit.getRect("hud.topbar")
		if r then
			x0, y0, x1, y1 = r[1] or r.x0, r[2] or r.y0, r[3] or r.x1, r[4] or r.y1
		end
	end
	check("top bar on screen", x0 ~= nil)
	if x0 then
		local vsx, vsy = Spring.GetViewGeometry()
		local x, y = x0 + (x1 - x0) * 0.25, (y0 + y1) * 0.5
		log(string.format("top bar tap at %.0f %.0f, panel %s", x, y, tostring(kit.hit and kit.hit(x, y))))
		sim("tap", x / vsx, y / vsy)
	end
end } })
add(33, afterTap("panel tap"))
add(35, { { 0, function()
	if mobile then
		shot("rings-after-taps")
		stopPlacing()
	end
end } })
add(36, { { 0, function()
	log(string.format("result %d pass %d fail", results.pass, results.fail))
end } })
add(37, { { 0, function() Spring.SendCommands("quitforce") end } })

local i = 1
local timer
local lag = 0
function widget:Update()
	if holdX then
		-- plain BAR: the cursor stays on the spot, as a desktop player holds the mouse
		local sx, sy = Spring.WorldToScreenCoords(holdX, Spring.GetGroundHeight(holdX, holdZ), holdZ)
		Spring.WarpMouse(math.floor(sx + 0.5), math.floor(sy + 0.5))
	end
	if not timer then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	if step and t >= step[1] + lag then
		lag = math.max(lag, t - step[1])
		local ok, err = pcall(step[2])
		if not ok then
			check("step " .. i .. " ran", false, tostring(err))
		end
		i = i + 1
	end
end
