-- Performance bench: plays a fixed camera path through set points of a game and logs
-- render figures once a second, for the go/no-go runs (docs/ios-app.md, Performance runs).
--
-- Not part of BAR Mobile. ios/App/scripts/perf-run.sh copies it into the write dir's
-- LuaUI/Widgets/ and a plan file to LuaUI/Config/bar-perf-plan.txt, and turns it off
-- afterwards by writing "enabled=0" there. Without an enabled plan it does nothing.
-- It runs as a user widget, which BAR lets read only under LuaUI/ and write only under
-- LuaUI/Config/ and LuaUI/Widgets/: so the plan, the log and the app's memory file
-- (LuaUI/Config/bar-memory.txt, the copy the app writes for it) all live there.
--
-- Plan file, one key=value per line:
--   enabled=1
--   run=NAME
--   mode=demo|live      demo: skip forward to each segment's frame; live: wait for it
--   settle=8            seconds after reaching a segment before measuring
--   seg=NAME,FRAME,SECONDS,CAMERA   CAMERA is overview, base or fight; in frame order
--   quit=1              end the engine when the last segment is done
--   speed=2             live mode only: play at this speed (a demo at 2x for a long run)
--   profile=300,60      every 300 s of wall time, turn the engine's full profiler on for
--                       60 s (/debug 1 0: timers on, nothing drawn) and log a "prof" line
--                       with every timer's ms per second over that window. Off between
--                       windows, since the timers cost a little themselves
--
-- Output: LuaUI/Config/bar-perf.log in the write dir (one line a second, key=value), and the
-- same lines in infolog.txt with the prefix "[perf]" when the file cannot be written.

function widget:GetInfo()
	return {
		name = "Perf Bench",
		desc = "Fixed camera path and per-second render figures for performance runs",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GPL v2 or later",
		layer = -100000,
		enabled = true,
	}
end

local spGetTimer, spDiffTimers = Spring.GetTimerMicros or Spring.GetTimer, Spring.DiffTimers
local micros = Spring.GetTimerMicros ~= nil

local plan
local logFile
local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ

local segIndex = 0       -- current segment, 0 before the first
local phase = "wait"     -- wait, goto, settle, measure, done
local phaseStart         -- timer at the start of the phase
local skipSent = false
local wallStart
local lastTick, lastFrame, lastPresents
local drawTimes = {}     -- frame intervals (ms) drawn this second
local lastDraw
local profLast = {}
local hot = { x = mapX / 2, z = mapZ / 2, t = -1 }
local prof = { period = 0, len = 0, on = false, start = nil, totals = nil, frame = 0 }

local function since(t)
	return spDiffTimers(spGetTimer(), t, false, micros)
end

local function out(line)
	if logFile then
		logFile:write(line, "\n")
		logFile:flush()
	else
		Spring.Echo("[perf] " .. line)
	end
end

local function readPlan()
	local text = VFS.LoadFile("LuaUI/Config/bar-perf-plan.txt", VFS.RAW)
	if not text then return nil end
	local p = { segs = {}, settle = 8, mode = "demo", run = "perf", quit = false }
	for line in text:gmatch("[^\r\n]+") do
		local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
		if k == "seg" then
			local name, frame, secs, cam = v:match("^([^,]+),(%d+),(%d+),(%a+)$")
			if name then
				p.segs[#p.segs + 1] = { name = name, frame = tonumber(frame), secs = tonumber(secs), cam = cam }
			end
		elseif k == "enabled" then p.enabled = (v == "1")
		elseif k == "settle" then p.settle = tonumber(v) or 8
		elseif k == "quit" then p.quit = (v == "1")
		elseif k == "profile" then
			local per, len = v:match("^(%d+),(%d+)$")
			p.profPeriod, p.profLen = tonumber(per), tonumber(len)
		elseif k then p[k] = v
		end
	end
	if not p.enabled or #p.segs == 0 then return nil end
	return p
end

local function readMemory()
	local text = VFS.LoadFile("LuaUI/Config/bar-memory.txt", VFS.RAW) or ""
	local fp, av, pr = text:match("^(%-?%d+)%s+(%-?%d+)%s*(%d*)")
	return tonumber(fp) or -1, tonumber(av) or -1, tonumber(pr)
end

local function profTotal(name)
	if not Spring.GetProfilerTimeRecord then return nil end
	local ok, total = pcall(Spring.GetProfilerTimeRecord, name)
	if ok then return total end
end

-- ms spent in a profiler zone since the last call, per second of wall time
local function profRate(name, secs)
	local t = profTotal(name)
	if not t then return -1 end
	local prev = profLast[name]
	profLast[name] = t
	if not prev or secs <= 0 then return -1 end
	return (t - prev) / secs
end

local function percentile(sorted, p)
	local n = #sorted
	if n == 0 then return -1 end
	local i = math.max(1, math.min(n, math.ceil(p * n)))
	return sorted[i]
end

-- Full profiler windows: all timers' totals at the start, rates at the end.
local function profSnapshot()
	local names = Spring.GetProfilerRecordNames and Spring.GetProfilerRecordNames() or {}
	local t = {}
	for _, n in ipairs(names) do t[n] = profTotal(n) end
	return t
end

local function profWindow()
	if prof.period <= 0 then return end
	local el = since(wallStart)
	if not prof.on then
		if el >= prof.nextAt then
			Spring.SendCommands("debug 1 0")
			prof.on, prof.start, prof.frame = true, spGetTimer(), Spring.GetGameFrame()
			prof.totals = nil   -- the names appear once the timers run: snapshot 1 s later
		end
	elseif not prof.totals then
		if since(prof.start) >= 1 then prof.totals, prof.start = profSnapshot(), spGetTimer() end
	elseif since(prof.start) >= prof.len then
		local secs = since(prof.start)
		local now = profSnapshot()
		local rows = {}
		for n, t in pairs(now) do
			local p0 = prof.totals[n]
			if t and p0 then rows[#rows + 1] = { n, (t - p0) / secs } end
		end
		table.sort(rows, function(a, b) return a[2] > b[2] end)
		local parts = {}
		for _, r in ipairs(rows) do
			if r[2] >= 0.5 then parts[#parts + 1] = string.format("%s=%.1f", r[1], r[2]) end
		end
		out(string.format("prof t=%.1f f0=%d f=%d secs=%.1f units=%d %s", el, prof.frame,
			Spring.GetGameFrame(), secs, #Spring.GetAllUnits(), table.concat(parts, " ")))
		Spring.SendCommands("debug 0")
		prof.on, prof.totals = false, nil
		prof.nextAt = prof.nextAt + prof.period
	end
end

-- Camera -----------------------------------------------------------------------

local function setCam(x, z, dist, yaw, secs)
	local s = Spring.GetCameraState()
	local y = Spring.GetGroundHeight(x, z) or 0
	s.px, s.py, s.pz = x, y, z
	if s.name == "spring" then
		s.dist = dist
		if yaw then s.ry = yaw end
		s.rx = 2.45   -- looking down at about 50 degrees
	elseif s.name == "ta" then
		s.height = dist
	elseif s.name == "rot" or s.name == "free" or s.name == "fps" then
		Spring.SetCameraTarget(x, y, z, secs or 0.5)
		return
	else
		s.height, s.dist = dist, dist
	end
	Spring.SetCameraState(s, secs or 0.5)
end

-- The busiest 512-elmo cell with units of more than one allyteam: the fight.
local function findHotspot()
	local cells = {}
	local best, bestScore = nil, -1
	for _, u in ipairs(Spring.GetAllUnits()) do
		local x, _, z = Spring.GetUnitPosition(u)
		if x then
			local key = math.floor(x / 512) * 1000 + math.floor(z / 512)
			local c = cells[key]
			if not c then c = { n = 0, sx = 0, sz = 0, ally = {} }; cells[key] = c end
			c.n, c.sx, c.sz = c.n + 1, c.sx + x, c.sz + z
			local a = Spring.GetUnitAllyTeam(u) or -1
			c.ally[a] = (c.ally[a] or 0) + 1
		end
	end
	for _, c in pairs(cells) do
		local counts = {}
		for _, n in pairs(c.ally) do counts[#counts + 1] = n end
		table.sort(counts)
		local contested = #counts >= 2 and counts[#counts - 1] or 0
		local score = contested * 10 + c.n
		if score > bestScore then best, bestScore = c, score end
	end
	if best then return best.sx / best.n, best.sz / best.n, bestScore end
	return mapX / 2, mapZ / 2, 0
end

local function baseCentre()
	local x, _, z = Spring.GetTeamStartPosition(0)
	if x and x > 0 then return x, z end
	return mapX * 0.15, mapZ / 2
end

-- u: seconds into the segment (settle and measure together)
local function moveCamera(seg, u)
	if seg.cam == "overview" then
		local r = math.min(mapX, mapZ) * 0.12
		local a = u * 0.05
		setCam(mapX / 2 + r * math.cos(a), mapZ / 2 + r * math.sin(a), math.max(mapX, mapZ) * 0.9, a * 0.3, 1)
	elseif seg.cam == "base" then
		local bx, bz = baseCentre()
		local a = u * 0.12
		setCam(bx + 250 * math.cos(a), bz + 250 * math.sin(a), 900, a, 1)
	else -- fight: re-aim at the hotspot every 5 s
		if hot.t < 0 or u - hot.t >= 5 then
			hot.x, hot.z, hot.score = findHotspot()
			hot.t = u
		end
		setCam(hot.x, hot.z, 1300, nil, 1)
	end
end

-- Phases -------------------------------------------------------------------------

local function setSpeed(s)
	Spring.SendCommands("setminspeed " .. s, "setmaxspeed " .. s)
end

local function startPhase(p)
	phase, phaseStart = p, spGetTimer()
	local seg = plan.segs[segIndex]
	out(string.format("event phase=%s seg=%s f=%d", p, seg and seg.name or "-", Spring.GetGameFrame()))
end

local function nextSegment()
	segIndex = segIndex + 1
	skipSent = false
	hot.t = -1
	if segIndex > #plan.segs then
		startPhase("done")
		out("event done")
		if plan.quit then Spring.SendCommands("quitforce") end
		return
	end
	startPhase("goto")
end

local function advance()
	local seg = plan.segs[segIndex]
	local f = Spring.GetGameFrame()
	if phase == "goto" then
		if f >= seg.frame - 30 then
			if plan.mode == "demo" then setSpeed(1) end
			startPhase("settle")
		elseif plan.mode == "demo" and not skipSent and f > 0 then
			Spring.SendCommands("skip f" .. seg.frame)
			skipSent = true
			out(string.format("event skip from=%d to=%d", f, seg.frame))
		end
	elseif phase == "settle" then
		if since(phaseStart) >= plan.settle then startPhase("measure") end
	elseif phase == "measure" then
		if since(phaseStart) >= seg.secs then nextSegment() end
	end
end

-- Call-ins -------------------------------------------------------------------------

function widget:Initialize()
	plan = readPlan()
	if not plan then
		Spring.Echo("[perf] no enabled plan in LuaUI/Config/bar-perf-plan.txt, bench off")
		widgetHandler:RemoveWidget(self)
		return
	end
	logFile = io and io.open and io.open("LuaUI/Config/bar-perf.log", "a") or nil
	wallStart = spGetTimer()
	lastTick = wallStart
	lastFrame = Spring.GetGameFrame()
	local _, _, pr = readMemory()
	lastPresents = pr
	local gl = Platform and Platform.glRenderer or "?"
	local vsx, vsy = Spring.GetViewGeometry()
	out(string.format("start run=%s mode=%s epoch=%d map=%s game=%s tier=%s vsx=%d vsy=%d gl=%s",
		plan.run, plan.mode, os and os.time and os.time() or -1, Game.mapName:gsub(" ", "_"),
		(Game.gameName .. "_" .. Game.gameVersion):gsub(" ", "_"),
		Spring.GetConfigString("BarQualityTier", "?"), vsx, vsy, (gl:gsub(" ", "_"))))
	for i, s in ipairs(plan.segs) do
		out(string.format("plan seg=%s frame=%d secs=%d cam=%s", s.name, s.frame, s.secs, s.cam))
	end
	if plan.mode == "demo" then setSpeed(1) elseif tonumber(plan.speed) then setSpeed(tonumber(plan.speed)) end
	if plan.profPeriod and plan.profLen and plan.profLen < plan.profPeriod then
		prof.period, prof.len, prof.nextAt = plan.profPeriod, plan.profLen, plan.profPeriod
		out(string.format("plan profile period=%d len=%d", prof.period, prof.len))
	end
end

function widget:DrawScreen()
	if not plan then return end
	local now = spGetTimer()
	if lastDraw then drawTimes[#drawTimes + 1] = spDiffTimers(now, lastDraw, true, micros) end
	lastDraw = now
end

function widget:Update()
	if not plan or phase == "done" then return end
	profWindow()
	if phase == "wait" then
		if Spring.GetGameFrame() > 0 then nextSegment() end
	else
		advance()
		local seg = plan.segs[segIndex]
		if seg and (phase == "settle" or phase == "measure") then
			local u = since(phaseStart) + (phase == "measure" and plan.settle or 0)
			moveCamera(seg, u)
		end
	end

	local secs = since(lastTick)
	if secs < 1 then return end
	local now = spGetTimer()
	local f = Spring.GetGameFrame()
	local fp, av, pr = readMemory()
	table.sort(drawTimes)
	local draws = #drawTimes
	local presents = (pr and lastPresents) and (pr - lastPresents) / secs or -1
	local userSpeed, actualSpeed = Spring.GetGameSpeed()
	local gov = WG.qualityGovernor and WG.qualityGovernor.level or -1
	local seg = plan.segs[segIndex]
	out(string.format(
		"t=%.1f seg=%s phase=%s f=%d fps=%.1f present=%.1f ft50=%.1f ft90=%.1f ft99=%.1f ftmax=%.1f "
			.. "sim=%.2f speed=%.2f want=%.2f efps=%d mem=%d avail=%d gov=%d units=%d "
			.. "draw_ms=%.0f sim_ms=%.0f luau_ms=%.0f luas_ms=%.0f gc_ms=%.0f prof=%d",
		since(wallStart), seg and seg.name or "-", phase, f, draws / secs, presents,
		percentile(drawTimes, 0.5), percentile(drawTimes, 0.9), percentile(drawTimes, 0.99),
		percentile(drawTimes, 1.0),
		(f - lastFrame) / secs / 30, actualSpeed or -1, userSpeed or -1, Spring.GetFPS(),
		fp, av, gov, #Spring.GetAllUnits(),
		profRate("Draw", secs), profRate("Sim", secs),
		profRate("Lua::Callins::Unsynced", secs), profRate("Lua::Callins::Synced", secs),
		profRate("Lua::CollectGarbage::Unsynced", secs) + profRate("Lua::CollectGarbage::Synced", secs),
		prof.on and 1 or 0))
	drawTimes = {}
	lastTick, lastFrame, lastPresents = now, f, pr
end

function widget:Shutdown()
	if prof.on then Spring.SendCommands("debug 0") end
	if logFile then
		out("event shutdown")
		logFile:close()
		logFile = nil
	end
end
