-- Live test of range and radar display against BAR on a PC (not shipped). A user widget
-- for a skirmish with the commander, run in BAR Mobile and in plain BAR. With cheats it
-- gives the player a radar and a light laser turret, and the foe a light laser turret in
-- the commander's sight and a few units out of sight in the radar's range. Then it checks
-- and shoots: the whole scene (LOS view with radar shading, coverage lines, the foe's
-- defence ring), the player's turret selected, the radar selected. It measures the frame
-- time with the radar selected, with nothing selected, and with every range widget and
-- the LOS view off. In BAR Mobile
-- it selects by tapping (/touchsim) and also checks the quality governor's last level
-- leaves all of it on. Logs [paritytest] lines and quits. Docs: docs/touch-controls.md,
-- Ranges as on a PC.

function widget:GetInfo()
	return { name = "Ranges Parity Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local mobile
local com, comX, comZ, dirX
local radarID, turretID, foeTurretID
local holdX, holdZ -- plain BAR: where the cursor stays, as a mouse resting on a unit

-- BAR's range and coverage widgets, and the file each lives in
local RANGE_WIDGETS = {
	{ "Sensor Ranges Radar", "gui_sensor_ranges_radar.lua" },
	{ "Sensor Ranges Sonar", "gui_sensor_ranges_sonar.lua" },
	{ "Sensor Ranges LOS", "gui_sensor_ranges_los.lua" },
	{ "Sensor Ranges Radar Preview", "gui_sensor_ranges_radar_preview.lua" },
	{ "Sensor Ranges Jammer Preview", "gui_sensor_ranges_jammer_preview.lua" },
	{ "Defense Range GL4", "gui_defenserange_gl4.lua" },
	{ "Attack Range GL4", "gui_attackrange_gl4.lua" },
	{ "LOS View", "gfx_los_view.lua" },
	{ "LOS colors", "gfx_los_colors.lua" },
}

local function log(s)
	Spring.Echo("[paritytest] " .. s)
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

local function running(file)
	for _, f in ipairs(widgetHandler:GetActiveWidgetFiles() or {}) do
		if f:find(file, 1, true) then
			return true
		end
	end
	return false
end

local function allRunning()
	local missing = {}
	-- BAR's sonar widget leaves on a map with no water (lowest ground over 50), on a PC too
	local dry = Spring.GetGroundExtremes() > 50
	for _, w in ipairs(RANGE_WIDGETS) do
		if not running(w[2]) and not (dry and w[1] == "Sensor Ranges Sonar") then
			missing[#missing + 1] = w[1]
		end
	end
	return #missing == 0, #missing > 0 and ("off: " .. table.concat(missing, ", ")) or "all on"
end

local function frac(x, z)
	local vsx, vsy = Spring.GetViewGeometry()
	local sx, sy = Spring.WorldToScreenCoords(x, Spring.GetGroundHeight(x, z), z)
	return sx / vsx, sy / vsy
end

-- select one unit the way each game does it: a tap in BAR Mobile, a click (selection
-- plus the cursor resting on it) in plain BAR
local function selectUnit(u)
	local x, _, z = Spring.GetUnitPosition(u)
	if mobile then
		Spring.SendCommands(string.format("touchsim tap %.4f %.4f", frac(x, z)))
	else
		Spring.SelectUnitArray({ u })
		holdX, holdZ = x, z
	end
end

local function look(x, z, height)
	Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0)
	local cs = Spring.GetCameraState()
	if cs.dist then
		cs.dist = height
	end
	if cs.height then
		cs.height = height
	end
	Spring.SetCameraState(cs, 0)
end

local function give(name, team, x, z)
	Spring.SendCommands(string.format("give 1 %s %d @%d,%d,%d", name, team, x, Spring.GetGroundHeight(x, z), z))
end

local function findUnit(team, name)
	for _, u in ipairs(Spring.GetTeamUnits(team)) do
		if UnitDefs[Spring.GetUnitDefID(u)].name == name then
			return u
		end
	end
end

-- frame time over a window: frames counted in Update against the wall clock, and the
-- engine's profiler records (ms of each a frame), which show the cost when the frame
-- rate is held at the display's
local meter
local function records()
	local t = {}
	for _, name in ipairs(Spring.GetProfilerRecordNames() or {}) do
		t[name] = Spring.GetProfilerTimeRecord(name)
	end
	return t
end
local function startMeter()
	meter = { t0 = Spring.GetTimer(), frames = 0, rec = records() }
end
local function readMeter(label)
	local secs = Spring.DiffTimers(Spring.GetTimer(), meter.t0)
	local n = meter.frames
	local now = records()
	local parts = {}
	for name, total in pairs(now) do
		local d = (total - (meter.rec[name] or 0)) / math.max(n, 1)
		if d >= 0.05 and (name:find("Draw", 1, true) or name:find("Lua", 1, true) or name:find("Swap", 1, true)) then
			parts[#parts + 1] = { name, d }
		end
	end
	table.sort(parts, function(a, b) return a[2] > b[2] end)
	local list = {}
	for k = 1, math.min(#parts, 12) do
		list[k] = string.format("%s %.2f", parts[k][1], parts[k][2])
	end
	log(string.format("frame %s: %.2f ms (%d frames); %s", label, n > 0 and secs * 1000 / n or -1, n,
		table.concat(list, ", ")))
	meter = nil
end

local function setRanges(on)
	for _, w in ipairs(RANGE_WIDGETS) do
		if w[1] ~= "LOS colors" then
			Spring.SendCommands("luaui " .. (on and "enablewidget " or "disablewidget ") .. w[1])
		end
	end
	if (Spring.GetMapDrawMode() == "los") ~= on then
		Spring.SendCommands("togglelos")
	end
end

local foe
local steps = {}
local function at(t, f)
	steps[#steps + 1] = { t, f }
end

at(2.5, function()
	Spring.SendCommands("cheat 1")
end)
at(3, function()
	mobile = WG.mobileBuild ~= nil
	log("mode " .. (mobile and "BAR Mobile" or "plain BAR"))
	local me = Spring.GetMyTeamID()
	com = Spring.GetTeamUnits(me)[1]
	comX, _, comZ = Spring.GetUnitPosition(com)
	dirX = comX < Game.mapSizeX / 2 and 1 or -1
	for _, t in ipairs(Spring.GetTeamList()) do
		if not Spring.AreTeamsAllied(t, me) and t ~= Spring.GetGaiaTeamID() then
			foe = t
		end
	end
	give("armrad", me, comX - dirX * 150, comZ - 200)
	give("armllt", me, comX + dirX * 150, comZ + 150)
	-- the foe's turret inside the commander's sight, its units out of sight in radar range
	give("armllt", foe, comX + dirX * 420, comZ - 60)
	for i = 0, 2 do
		give("armwar", foe, comX + dirX * 900, comZ - 250 + i * 150)
	end
	look(comX + dirX * 300, comZ, 1500)
	log(string.format("commander at %.0f %.0f, foe team %s", comX, comZ, tostring(foe)))
end)

at(4.5, function()
	Spring.SendCommands("cheat 0")
	local me = Spring.GetMyTeamID()
	radarID, turretID = findUnit(me, "armrad"), findUnit(me, "armllt")
	foeTurretID = findUnit(foe, "armllt")
	check("the units were given", radarID and turretID and foeTurretID and true or false)
	-- stop the foe's turret and ours shooting each other: hold fire
	Spring.GiveOrderToUnit(turretID, CMD.FIRE_STATE, { 0 }, 0)
	Spring.SelectUnitArray({})
end)

at(8, function()
	check("the map shows the LOS view (BAR's LOS View widget)", Spring.GetMapDrawMode() == "los",
		"mode " .. tostring(Spring.GetMapDrawMode()))
	local ok, why = allRunning()
	check("every range and coverage widget is on", ok, why)
	local los = Spring.GetUnitLosState(foeTurretID, Spring.GetMyAllyTeamID(), true)
	check("the foe's turret is in sight", los and los % 2 == 1, tostring(los))
	shot("scene")
end)

-- the player's own turret selected: its weapon range (Attack Range GL4)
at(9, function()
	selectUnit(turretID)
end)
at(11, function()
	local sel = Spring.GetSelectedUnits()
	check("a tap on the turret selects it", #sel == 1 and sel[1] == turretID, #sel .. " selected")
	shot("turret-selected")
end)

-- the radar selected: BAR's terrain coverage sheet (Sensor Ranges Radar Preview)
at(12, function()
	selectUnit(radarID)
end)
at(14.5, function()
	local sel = Spring.GetSelectedUnits()
	check("a tap on the radar selects it", #sel == 1 and sel[1] == radarID, #sel .. " selected")
	log("AdvMapShading " .. Spring.GetConfigInt("AdvMapShading", -1)
		.. ", map deferred " .. Spring.GetConfigInt("AllowDeferredMapRendering", -1))
	local blips = 0
	for _, u in ipairs(Spring.GetTeamUnits(foe)) do
		local los = Spring.GetUnitLosState(u, Spring.GetMyAllyTeamID(), true)
		if los and math.floor(los / 2) % 2 == 1 then
			blips = blips + 1
		end
	end
	check("the foes are in radar coverage", blips >= 3, blips .. " in radar")
	shot("radar-selected")
end)

-- frame cost, the same view: radar selected (its coverage sheet), nothing selected, and
-- every range widget and the LOS view off
at(14.8, function()
	local x, _, z = Spring.GetUnitPosition(radarID)
	look(x, z, 4200)
end)
at(15.8, function()
	shot("radar-wide")
end)
at(16.3, function()
	look(comX + dirX * 300, comZ, 1500)
	-- no frame cap for the measure (BAR's first start sets adaptive vsync)
	Spring.SetConfigInt("VSync", 0)
end)
at(17, startMeter)
at(27, function()
	readMeter("on, radar selected")
	Spring.SelectUnitArray({})
	holdX = nil
end)
at(29, startMeter)
at(39, function()
	readMeter("on, nothing selected")
	setRanges(false)
end)
at(41, startMeter)
at(51, function()
	readMeter("off")
	setRanges(true)
end)
at(52.5, function()
	local ok, why = allRunning()
	check("range widgets back on after the measure", ok, why)
	if mobile then
		Spring.SendCommands("qgov 7")
	end
end)

-- BAR Mobile: the governor's last level keeps all of it
at(55, function()
	if mobile then
		local level = WG.qualityGovernor and WG.qualityGovernor.level
		check("governor held at level 7", level == 7, tostring(level))
		local ok, why = allRunning()
		check("level 7 leaves every range and coverage widget on", ok, why)
		check("level 7 leaves the LOS view on", Spring.GetMapDrawMode() == "los", tostring(Spring.GetMapDrawMode()))
		shot("governor-7")
		Spring.SendCommands("qgov auto")
	end
end)
-- BAR Mobile 0.28t: on a hot phone the governor stops the radar coverage sheet's
-- animation and keeps every range and coverage widget on; it animates again 30 s after
-- the phone cools. "/qgov thermal N" stands in for the app's thermal figure.
at(56, function()
	if mobile then
		Spring.SendCommands("qgov thermal 2")
		-- the foes may have killed the radar by now; the step does not need it selected
		if radarID and Spring.GetUnitPosition(radarID) then
			selectUnit(radarID)
		end
	end
end)
at(58, function()
	if mobile then
		check("thermal serious: the sheet stops animating", Spring.GetConfigInt("RadarPreviewAnimations", 1) == 0,
			"RadarPreviewAnimations " .. Spring.GetConfigInt("RadarPreviewAnimations", 1))
		check("thermal serious: governor reports it", WG.qualityGovernor and WG.qualityGovernor.sheetStill == true)
		local ok, why = allRunning()
		check("thermal serious: every range and coverage widget stays on", ok, why)
		shot("thermal-still")
		Spring.SendCommands("qgov thermal 1")
	end
end)
at(78, function()
	if mobile then
		check("cool for 20 s: still", Spring.GetConfigInt("RadarPreviewAnimations", 1) == 0)
	end
end)
at(91, function()
	if mobile then
		check("cool for 30 s: the sheet animates again", Spring.GetConfigInt("RadarPreviewAnimations", 1) == 1,
			"RadarPreviewAnimations " .. Spring.GetConfigInt("RadarPreviewAnimations", 1))
		Spring.SendCommands("qgov thermal")
	end
end)
at(92, function()
	log(string.format("result %d pass %d fail", results.pass, results.fail))
end)
at(93, function()
	Spring.SendCommands("quitforce")
end)

local i = 1
local timer
local lag = 0
function widget:Update()
	if meter then
		meter.frames = meter.frames + 1
	end
	if holdX then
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
