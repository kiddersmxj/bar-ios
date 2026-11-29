-- gpu_bisect.lua: a user widget for the Mac GPU profile (docs/graphics.md, GPU time on
-- phones). Replays a demo to a frame, aims the camera at the fight, pauses, then turns
-- one part of the drawing off at a time and logs when, so the GPU times from
-- mtlprof.dylib can be put against each step. Plan: LuaUI/Config/bar-gpu-plan.txt,
-- "frame=", "win=" (seconds measured per step), "steps=" (comma list, names below; a
-- "+" joins several into one step; "luaoff" must be last: it turns LuaUI off, this
-- widget too, and the run script measures what is left). A user widget gets no
-- widget handler, so BAR's own widgets can only go all at once.
-- Log: LuaUI/Config/bar-gpu.log.

function widget:GetInfo()
	return { name = "GPU bisect", desc = "Turns drawing off step by step for GPU profiling",
		author = "kiddersmxj", layer = 100000, enabled = true }
end

local spGetTimer, spDiffTimers = Spring.GetTimer, Spring.DiffTimers
local log, plan
local wall0
local phase = "wait"
local t0
local skipSent = false
local stepIdx, stepOn, measureFrom = 0, false, nil
local frames, ftSum = 0, 0
local lastDraw
local saved = {}

-- seconds since start: Lua numbers here are single floats, too coarse for an epoch
local function now() return spDiffTimers(spGetTimer(), wall0) end
local function out(s) if log then log:write(s, "\n"); log:flush() end end

local function readPlan()
	local text = VFS.LoadFile("LuaUI/Config/bar-gpu-plan.txt", VFS.RAW)
	if not text then return nil end
	local p = { frame = 60000, win = 10, settle = 2, steps = {} }
	for line in text:gmatch("[^\r\n]+") do
		local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
		if k == "steps" then
			for s in v:gmatch("[^,%s]+") do p.steps[#p.steps + 1] = s end
		elseif k then p[k] = tonumber(v) or v end
	end
	return p
end

local function masks(getAll, get, set, name, on)
	if not on then
		saved[name] = {}
		for _, id in ipairs(getAll()) do saved[name][id] = get(id) or 255; set(id, 0) end
	else
		for id, m in pairs(saved[name] or {}) do pcall(set, id, m) end
		saved[name] = nil
	end
end

local cmd = Spring.SendCommands
local steps = {
	base = { function() end, function() end },
	ground = { function() Spring.SetDrawGround(false) end, function() Spring.SetDrawGround(true) end },
	water = { function() Spring.SetDrawWater(false) end, function() Spring.SetDrawWater(true) end },
	sky = { function() Spring.SetDrawSky(false) end, function() Spring.SetDrawSky(true) end },
	units = { function() masks(Spring.GetAllUnits, Spring.GetUnitEngineDrawMask, Spring.SetUnitEngineDrawMask, "units", false) end,
		function() masks(nil, nil, Spring.SetUnitEngineDrawMask, "units", true) end },
	features = { function() masks(Spring.GetAllFeatures, Spring.GetFeatureEngineDrawMask, Spring.SetFeatureEngineDrawMask, "features", false) end,
		function() masks(nil, nil, Spring.SetFeatureEngineDrawMask, "features", true) end },
	shadows = { function() saved.shadows = Spring.GetConfigInt("Shadows", 0); cmd("shadows 0") end,
		function() cmd("shadows " .. (saved.shadows or 1)) end },
	minimap = { function() cmd("minimap minimize 1") end, function() cmd("minimap minimize 0") end },
	hideui = { function() cmd("hideinterface 1") end, function() cmd("hideinterface 0") end },
	meshbasic = { function() saved.roam = Spring.GetConfigInt("ROAM", 1); cmd("mapmeshdrawer 1") end,
		function() cmd("mapmeshdrawer " .. ((saved.roam or 1) ~= 0 and 2 or 1)) end },
	meshroam = { function() saved.roam2 = Spring.GetConfigInt("ROAM", 1); cmd("mapmeshdrawer 2") end,
		function() cmd("mapmeshdrawer " .. ((saved.roam2 or 1) ~= 0 and 2 or 1)) end },
	gdetail60 = { function() saved.gd = Spring.GetConfigInt("GroundDetail", 200); cmd("grounddetail " .. math.floor(saved.gd * 0.6)) end,
		function() cmd("grounddetail " .. (saved.gd or 200)) end },
	gdetail30 = { function() saved.gd3 = Spring.GetConfigInt("GroundDetail", 200); cmd("grounddetail " .. math.floor(saved.gd3 * 0.3)) end,
		function() cmd("grounddetail " .. (saved.gd3 or 200)) end },
	softpart = { function() cmd("softparticles 0") end, function() cmd("softparticles 1") end },
	icons = { function() saved.ic = Spring.GetConfigInt("UnitIconFadeVanish", 2700); cmd("iconfadevanish 1000", "iconfadestart 1000") end,
		function() cmd("iconfadevanish " .. saved.ic, "iconfadestart " .. saved.ic) end },
	nodeferred = { function() Spring.SetDrawModelsDeferred(false, true); Spring.SetDrawGroundDeferred(false, true) end,
		function() Spring.SetDrawModelsDeferred(true, true); Spring.SetDrawGroundDeferred(true, true) end },
	legacydrawer = { function() cmd("unitdrawer 0", "featuredrawer 0") end, function() cmd("unitdrawer 1", "featuredrawer 1") end },
	shadow512 = { function() saved.sms = Spring.GetConfigInt("ShadowMapSize", 1024); cmd("shadows 1 512") end,
		function() cmd("shadows 1 " .. saved.sms) end },
	unpause = { function() cmd("pause 0") end, function() cmd("pause 1") end },
	shot = { function() cmd("screenshot png") end, function() end },
}

local function stepParts(name)
	local r = {}
	for p in name:gmatch("[^+]+") do r[#r + 1] = p end
	return r
end
local function applyStep(name, on)
	local parts = stepParts(name)
	if on then
		for _, p in ipairs(parts) do if steps[p] then steps[p][1]() end end
	else
		for i = #parts, 1, -1 do local p = parts[i]; if steps[p] then steps[p][2]() end end
	end
end

local function findHotspot()
	local cells, best, bestScore = {}, nil, -1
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
		local score = (#counts >= 2 and counts[#counts - 1] or 0) * 10 + c.n
		if score > bestScore then best, bestScore = c, score end
	end
	if best then return best.sx / best.n, best.sz / best.n end
	return Game.mapSizeX / 2, Game.mapSizeZ / 2
end

local function aim()
	local x, z = findHotspot()
	local s = Spring.GetCameraState()
	local y = Spring.GetGroundHeight(x, z) or 0
	s.px, s.py, s.pz = x, y, z
	if s.name == "spring" then s.dist = plan.dist or 1300; s.rx = 2.45
	elseif s.name == "ta" then s.height = plan.dist or 1300
	else s.height, s.dist = plan.dist or 1300, plan.dist or 1300 end
	Spring.SetCameraState(s, 0)
	out(string.format("event aim x=%.0f z=%.0f cam=%s", x, z, s.name or "?"))
end

function widget:Initialize()
	plan = readPlan()
	if not plan then widgetHandler:RemoveWidget(self); return end
	log = io.open("LuaUI/Config/bar-gpu.log", "w")
	wall0 = spGetTimer()
	local vsx, vsy = Spring.GetViewGeometry()
	out(string.format("start wall=%s vsx=%d vsy=%d frame=%d win=%d steps=%s", os.date("%Y%m%d%H%M%S"), vsx, vsy, plan.frame, plan.win, table.concat(plan.steps, ",")))
end

function widget:DrawScreen()
	local t = spGetTimer()
	if lastDraw and measureFrom then frames = frames + 1; ftSum = ftSum + spDiffTimers(t, lastDraw) end
	lastDraw = t
end

local function since(t) return spDiffTimers(spGetTimer(), t) end

function widget:Update()
	if not plan then return end
	local f = Spring.GetGameFrame()
	if phase == "wait" then
		if f > 0 and not skipSent then cmd("skip f" .. plan.frame); skipSent = true; out("event skip f=" .. f) end
		if f >= plan.frame - 30 then cmd("setminspeed 1", "setmaxspeed 1"); phase = "settle"; t0 = spGetTimer(); out("event arrived f=" .. f) end
	elseif phase == "settle" then
		if since(t0) >= 6 and not saved.aimed then aim(); saved.aimed = true end
		if since(t0) >= 10 then
			cmd("pause 1"); phase = "steps"; t0 = spGetTimer()
			out(string.format("event paused f=%d units=%d features=%d", f, #Spring.GetAllUnits(), #Spring.GetAllFeatures()))
		end
	elseif phase == "steps" then
		local name = plan.steps[stepIdx]
		if not stepOn then
			stepIdx = stepIdx + 1
			name = plan.steps[stepIdx]
			if not name then phase = "done"; out("event done"); cmd("quitforce"); return end
			if name == "luaoff" then
				-- the last step: LuaUI goes, this widget with it; the run script measures on
				out(string.format("event luaoff from=%.2f", now() + plan.settle)); phase = "done"
				cmd("luaui disable"); return
			end
			applyStep(name, true); stepOn = true; t0 = spGetTimer(); measureFrom = nil
		elseif not measureFrom and since(t0) >= plan.settle then
			measureFrom = now(); frames, ftSum = 0, 0
		elseif measureFrom and since(t0) >= plan.settle + plan.win then
			out(string.format("step %d %s from=%.2f to=%.2f frames=%d ft_ms=%.2f", stepIdx, name, measureFrom, now(), frames,
				frames > 0 and ftSum * 1000 / frames or -1))
			applyStep(name, false); stepOn = false; measureFrom = nil
		end
	end
end

function widget:Shutdown()
	if log then log:close() end
end
