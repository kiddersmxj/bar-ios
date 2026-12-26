-- Quality governor for BAR on iPhone: steps graphics down when the frame rate or
-- the memory left drops, and back up when there is room again (docs/quality.md).
--
-- Unsynced only. Every lever here is a per-player graphics setting that BAR players
-- already set to different values in the same game: particle budgets, icon and
-- feature distances, ground mesh detail, shadows and BAR's own effect widgets.
-- Nothing goes through synced code, so the simulation and sync are unchanged.
--
-- Level 0 is the launch tier the app wrote (config/phone/tiers.cfg). Each level adds
-- one cut, listed in STEPS; a step passes over a level whose cut would change nothing
-- (shadows or effect widgets already off, as on Low). The memory figures come from bar-memory.txt, which the
-- app writes in the write dir each second; without it (the Mac) only FPS counts.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Quality Governor",
		desc = "Lowers and restores graphics settings to keep the frame rate and memory in bounds",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -1000000,
		enabled = true,
		handler = true, -- the real widgetHandler, to switch BAR's effect widgets
	}
end

local spGetConfigInt = Spring.GetConfigInt
local spGetConfigString = Spring.GetConfigString
local spSetConfigInt = Spring.SetConfigInt
local spSendCommands = Spring.SendCommands
local spGetGameFrame = Spring.GetGameFrame
local spEcho = Spring.Echo
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

local tier = spGetConfigString("BarQualityTier", "medium")

-- Thresholds. BarGov* config keys override them, for tests on a fast Mac.
local FPS_LOW = spGetConfigInt("BarGovFpsLow", 25)        -- step down below this (5 s mean)
local FPS_HIGH = spGetConfigInt("BarGovFpsHigh", 40)      -- step up above this, held UP_HOLD s
local MEM_LOW = spGetConfigInt("BarGovMemLowMB", 400)     -- available MB: step down when it holds MEM_HOLD s
local MEM_CRITICAL = spGetConfigInt("BarGovMemCriticalMB", 200) -- available MB: step down at once
local MEM_HOLD = 3        -- seconds under MEM_LOW before a memory step. On the iPhone 12 the two
                          -- memory steps of a 44 min 2v2 each came from one 1 s spike of about
                          -- 150 MB; the next sample was back above 450 MB, and the cut freed nothing
local MEM_SAFE = spGetConfigInt("BarGovMemSafeMB", 700)   -- available MB needed to step up
local WINDOW = 5          -- seconds of FPS samples averaged
local DOWN_COOLDOWN = 6   -- seconds after any step before another step down
local MEM_COOLDOWN = 10   -- seconds between memory steps, so the footprint shows what the last one freed
local MEM_FLOOR_EVERY = 30 -- at the last level, how often memory is released again
local SOUND_START_MB = 64 -- first sound cap when the tier had none (Recoil mem-snd-0001)
local SOUND_FLOOR_MB = 16 -- the cap is halved on each memory step, down to this
local UP_HOLD_BASE = 30   -- seconds of good frame rate before a step up
local UP_HOLD_MAX = 240
local BOUNCE = 60         -- a step down this soon after a step up doubles UP_HOLD
local WARMUP_FRAMES = 30 * 20 -- sim frames ignored at the start (loading hitches, the commander drop)

-- Costly BAR widgets, switched off at level 2 when they are on. Names from BAR's
-- options (luaui/Include/options/rows/gfx.lua in test-32096-66fbac2).
local COSTLY_WIDGETS = {
	"Deferred rendering GL4", "Bloom Shader Deferred", "SSAO", "Distortion GL4",
	"Decals GL4", "Map Edge Extension", "Map Grass GL4", "Snow",
	"Volumetric Clouds", "Depth of Field",
}

-- BAR widgets whose cost is Lua every frame, switched off at level 4 when they are on.
-- Measured on the iPhone 12 replay of a late 2v2 (quality.md, Full content on the
-- iPhone 12): a few ms of Lua a second each. Off for this game only. Show Builder Queue
-- is not here: its Lua time is the CPU waiting on the GPU, and with no ghosts drawn the
-- frame rate was the same.
-- Never here, at any level (2026-12-18, BAR Mobile 0.27): the range and coverage
-- widgets (Sensor Ranges Radar, Sonar and LOS, the radar and jammer previews, Defense
-- Range GL4, Attack Range GL4) and BAR's LOS view. Rings and radar coverage are game
-- information, drawn as on a PC whatever the frame rate.
local LUA_WIDGETS = {
	"Commander Name Tags", "BuildETA", "Converter Usage",
}

-- The cuts, in order. Level n has every cut up to STEPS[n]. Shadows come first: on the
-- Mac profile of a late fight they were the only cut that moved GPU time (27% of it,
-- 21 render passes a frame); particles, icons, features and ground moved none
-- (graphics.md, GPU time on phones). Late in a game half the phone's frame is Lua, so the
-- costliest Lua widgets go before icons and ground.
local STEPS = {
	"shadows off",
	"particles to 60%",
	"BAR effect widgets off",
	"costly Lua widgets off",
	"units turn to icons at 70% of the distance",
	"features and ground mesh to 60%",
	"particles to 30%, icons at 50%",
}
local MAX_LEVEL = #STEPS

-- the tier's values: level 0
local base = {}

local function readBase()
	base.particles = spGetConfigInt("BarMaxParticles", 6000)
	base.nano = spGetConfigInt("BarMaxNanoParticles", spGetConfigInt("MaxNanoParticles", 1200))
	-- BAR's luaintro sets 3000 on a first start, so the tier's own key comes first
	base.icon = spGetConfigInt("BarUnitIconDistance", spGetConfigInt("UnitIconFadeStart", 2700))
	base.iconVanish = base.icon
	base.featureDraw = spGetConfigInt("FeatureDrawDistance", 3000)
	base.featureFade = spGetConfigInt("FeatureFadeDistance", 2400)
	base.ground = spGetConfigInt("BarGroundDetail", 200)
	base.shadows = spGetConfigInt("Shadows", 0) ~= 0
	base.shadowSize = spGetConfigInt("ShadowMapSize", 1024)
end

-- what a level means, as settings
local function target(level)
	local p = level >= 7 and 0.3 or level >= 2 and 0.6 or 1
	local i = level >= 7 and 0.5 or level >= 5 and 0.7 or 1
	local f = level >= 6 and 0.6 or 1
	return {
		particles = math.floor(base.particles * p),
		nano = math.floor(base.nano * p),
		icon = math.floor(base.icon * i),
		iconVanish = math.floor(base.iconVanish * i),
		featureDraw = math.floor(base.featureDraw * f),
		featureFade = math.floor(base.featureFade * f),
		ground = math.max(60, math.floor(base.ground * f)),
		widgetsOff = level >= 3,
		luaOff = level >= 4,
		shadows = base.shadows and level < 1,
	}
end

local applied = {}      -- the settings last sent
local removed = {}      -- effect widgets this widget switched off, to switch back on
local removedLua = {}   -- the same for LUA_WIDGETS
local level = 0

-- switches the widgets of `list` that are on off (for this game; BAR's saved choice is
-- untouched), or the ones in `done` back on; returns the names for the log
local function setWidgets(off, list, done)
	if off then
		for _, name in ipairs(list) do
			local w = widgetHandler:FindWidget(name)
			if w then
				widgetHandler:RemoveWidget(w)
				done[#done + 1] = name
			end
		end
		return #done > 0 and table.concat(done, ", ") or "none on"
	end
	local names = table.concat(done, ", ")
	for _, name in ipairs(done) do
		widgetHandler:EnableWidget(name)
	end
	for i = #done, 1, -1 do
		done[i] = nil
	end
	return names ~= "" and names or "none"
end

-- Sends what differs from the settings last sent; returns a summary for the log.
local function apply(t)
	local out = {}
	local function cmd(key, fmt, ...)
		if applied[key] ~= t[key] then
			spSendCommands(string.format(fmt, ...))
			out[#out + 1] = key .. " " .. tostring(t[key])
		end
	end
	cmd("particles", "maxparticles %d", t.particles)
	cmd("nano", "maxnanoparticles %d", t.nano)
	cmd("icon", "iconfadestart %d", t.icon)
	cmd("iconVanish", "iconfadevanish %d", t.iconVanish)
	cmd("featureDraw", "featuredrawdistance %d", t.featureDraw)
	cmd("featureFade", "featurefadedistance %d", t.featureFade)
	cmd("ground", "grounddetail %d", t.ground)
	if applied.shadows ~= nil and applied.shadows ~= t.shadows then
		spSendCommands(t.shadows and string.format("shadows 1 %d", base.shadowSize) or "shadows 0")
		out[#out + 1] = "shadows " .. (t.shadows and "on" or "off")
	end
	if (applied.widgetsOff or false) ~= t.widgetsOff then
		local names = setWidgets(t.widgetsOff, COSTLY_WIDGETS, removed)
		if names ~= "none on" and names ~= "none" then
			out[#out + 1] = "widgets " .. (t.widgetsOff and "off: " or "back on: ") .. names
		end
	end
	if (applied.luaOff or false) ~= t.luaOff then
		local names = setWidgets(t.luaOff, LUA_WIDGETS, removedLua)
		if names ~= "none on" and names ~= "none" then
			out[#out + 1] = "Lua widgets " .. (t.luaOff and "off: " or "back on: ") .. names
		end
	end
	applied = t
	return table.concat(out, ", ")
end

-- measurements
local samples = {}      -- FPS, one per second
local frames, elapsed = 0, 0
local mem = { footprint = -1, available = -1 }
local lastStepAt = -math.huge
local lastMemAt = -math.huge
local lastUpAt = -math.huge
local goodSince = nil
local upHold = UP_HOLD_BASE
local clock = 0         -- seconds since Initialize

local function meanFPS()
	if #samples < WINDOW then
		return nil
	end
	local s = 0
	for i = #samples - WINDOW + 1, #samples do
		s = s + samples[i]
	end
	return s / WINDOW
end

local function readMemory()
	local text = VFS.LoadFile("bar-memory.txt", VFS.RAW)
	local fp, av, _, th = (text or ""):match("^(%-?%d+)%s+(%-?%d+)%s*(%d*)%s*(%-?%d*)")
	mem.footprint, mem.available = tonumber(fp) or -1, tonumber(av) or -1
	-- fourth field from app build 11: iOS's thermal state, 0 nominal, 1 fair, 2 serious,
	-- 3 critical; -1 when the app does not write it (older builds, the Mac)
	mem.thermal = tonumber(th) or -1
end

local function log(fmt, ...)
	spEcho("Quality governor: " .. string.format(fmt, ...))
end

-- What a memory step frees: none of the drawing cuts give memory back by themselves, so
-- each one also runs a full LuaUI collection and halves the decoded sound the engine may
-- keep (SoundBufferMemoryMB, Recoil mem-snd-0001; the least recently played sounds are
-- dropped and decoded again when played). The cap is set as an overlay, not saved.
local soundCap = nil

local function releaseMemory()
	local before = collectgarbage("count")
	collectgarbage("collect")
	local out = { string.format("LuaUI collected %.1f MB", (before - collectgarbage("count")) / 1024) }
	local cap = soundCap or spGetConfigInt("SoundBufferMemoryMB", 0)
	local new = cap > 0 and math.max(SOUND_FLOOR_MB, math.floor(cap / 2)) or SOUND_START_MB
	if new ~= cap then
		spSetConfigInt("SoundBufferMemoryMB", new, true)
		soundCap = new
		out[#out + 1] = string.format("sound cap %d MB", new)
	end
	return table.concat(out, ", ")
end

-- A level whose cut changes nothing here: shadows already off (always on Low), or none
-- of the level's widgets on (Low has no effect widget on). On the iPhone 12's Low tier
-- levels 1 and 3 logged "Sent: nothing" and cost 6 s each before a cut that did something.
local function noneOn(list, done)
	if #done > 0 then
		return false
	end
	for _, name in ipairs(list) do
		if widgetHandler:FindWidget(name) then
			return false
		end
	end
	return true
end

local function emptyLevel(l)
	if l == 1 then
		return not base.shadows
	elseif l == 3 then
		return noneOn(COSTLY_WIDGETS, removed)
	elseif l == 4 then
		return noneOn(LUA_WIDGETS, removedLua)
	end
	return false
end

-- one step from `from` in direction `dir` (+1 down, -1 up), passing over empty levels
local function nextLevel(from, dir)
	local l = from + dir
	while l >= 1 and l <= MAX_LEVEL and emptyLevel(l) and l + dir >= 0 and l + dir <= MAX_LEVEL do
		l = l + dir
	end
	return l
end

local function setLevel(new, why)
	new = math.max(0, math.min(MAX_LEVEL, new))
	if new == level then
		return false
	end
	local fps = meanFPS()
	local dir = new > level and "down" or "up"
	local step = new > level and STEPS[new] or STEPS[level]
	local skipped = {}
	for l = math.min(level, new) + 1, math.max(level, new) - 1 do
		if emptyLevel(l) then
			skipped[#skipped + 1] = tostring(l)
		end
	end
	level = new
	local changes = apply(target(level))
	-- judge the next step on frames drawn at the new level only
	samples = {}
	log("%s to level %d (%s%s; %s): fps %s, footprint %d MB, available %d MB, frame %d. Sent: %s",
		dir, level, step, #skipped > 0 and ", passing level " .. table.concat(skipped, ", ") .. " (nothing to cut)" or "",
		why, fps and string.format("%.1f", fps) or "-", mem.footprint, mem.available,
		spGetGameFrame(), changes ~= "" and changes or "nothing")
	if WG.qualityGovernor then
		WG.qualityGovernor.level = level
	end
	return true
end

local function stepDown(why)
	if not setLevel(nextLevel(level, 1), why) then
		return false
	end
	if clock - lastUpAt < BOUNCE then
		upHold = math.min(UP_HOLD_MAX, upHold * 2)
		log("stepped down %d s after a step up; next step up needs %d s of good frames", clock - lastUpAt, upHold)
	end
	lastStepAt = clock
	goodSince = nil
	return true
end

local function stepUp(why)
	if setLevel(nextLevel(level, -1), why) then
		lastStepAt = clock
		lastUpAt = clock
		goodSince = nil
	end
end

local manual = false    -- /qgov <level> holds a level until /qgov auto
local lowFor = 0        -- seconds in a row with less than MEM_LOW available

local function evaluate()
	if manual or spGetGameFrame() < WARMUP_FRAMES then
		return
	end
	local fps = meanFPS()
	local memKnown = mem.available >= 0
	if memKnown and mem.available < MEM_LOW then
		lowFor = lowFor + 1
	else
		lowFor = 0
	end
	if memKnown and (mem.available < MEM_CRITICAL or (mem.available < MEM_LOW and lowFor >= MEM_HOLD)) then
		-- never up on memory; down one level and release what can be released
		local atFloor = level >= MAX_LEVEL
		if clock - lastMemAt >= (atFloor and MEM_FLOOR_EVERY or MEM_COOLDOWN) then
			lastMemAt = clock
			local freed = releaseMemory()
			local why = string.format("memory, %d MB left; %s", mem.available, freed)
			if not stepDown(why) then
				log("at the last level (%s): footprint %d MB, frame %d", why, mem.footprint, spGetGameFrame())
			end
		end
		goodSince = nil
		return
	end
	if not fps then
		return
	end
	if fps < FPS_LOW then
		goodSince = nil
		if clock - lastStepAt >= DOWN_COOLDOWN then
			stepDown(string.format("fps under %d", FPS_LOW))
		end
		return
	end
	if level > 0 and fps > FPS_HIGH and (not memKnown or mem.available > MEM_SAFE) then
		goodSince = goodSince or clock
		if clock - goodSince >= upHold and clock - lastStepAt >= upHold then
			stepUp(string.format("fps over %d for %d s", FPS_HIGH, upHold))
		end
	else
		goodSince = nil
	end
end

-- Thermal step (2026-12-26, BAR Mobile 0.28t). On a hot phone the clocks come down
-- and a GPU bound frame falls from 60 to 30 FPS or lower with the same work (quality.md,
-- The 2.5 min drop). From serious on, the radar coverage sheet stops animating (its rings
-- and sweep, BAR's RadarPreviewAnimations); the coverage itself stays drawn, as every
-- range ring and coverage always does. It animates again once the phone has been fair or
-- nominal for COOL_HOLD s. Set as an overlay, not saved: the player's own choice is kept.
local HOT = 2
local COOL_HOLD = 30
local thermal = { forced = nil, still = false, saved = nil, coolSince = nil }

local function thermalNow()
	if thermal.forced then
		return thermal.forced
	end
	return mem.thermal or -1
end

local function setSheetStill(still, why)
	if still == thermal.still then
		return
	end
	if still then
		thermal.saved = spGetConfigInt("RadarPreviewAnimations", 1)
		if thermal.saved == 0 then
			return -- the player already has the animation off
		end
		spSetConfigInt("RadarPreviewAnimations", 0, true)
	else
		spSetConfigInt("RadarPreviewAnimations", thermal.saved or 1, true)
	end
	thermal.still = still
	log("radar coverage sheet %s (%s), frame %d", still and "still" or "animated again", why, spGetGameFrame())
	if WG.qualityGovernor then
		WG.qualityGovernor.sheetStill = still
	end
end

local function evaluateThermal()
	local th = thermalNow()
	if th >= HOT then
		thermal.coolSince = nil
		setSheetStill(true, "thermal " .. th)
	elseif thermal.still then
		thermal.coolSince = thermal.coolSince or clock
		if clock - thermal.coolSince >= COOL_HOLD or th < 0 then
			setSheetStill(false, string.format("thermal %d for %d s", th, clock - thermal.coolSince))
		end
	end
end

local function qgovCmd(_, _, args)
	local a = args and args[1]
	if a == "thermal" then
		-- "/qgov thermal 2": act as if the app reported that state (tests); "/qgov thermal"
		-- goes back to the app's figure
		local n = tonumber(args[2])
		thermal.forced = n and math.floor(n) or nil
		log("thermal %s", thermal.forced and ("held at " .. thermal.forced) or "from the app again")
		evaluateThermal()
		return true
	end
	if a == "auto" then
		manual = false
		log("automatic again at level %d", level)
	elseif a == "down" then
		manual = true
		setLevel(nextLevel(level, 1), "command")
	elseif a == "up" then
		manual = true
		setLevel(nextLevel(level, -1), "command")
	elseif tonumber(a) then
		manual = true
		setLevel(math.floor(tonumber(a)), "command")
	else
		log("tier %s, level %d of %d%s, fps %s, footprint %d MB, available %d MB, step up after %d s",
			tier, level, MAX_LEVEL, manual and " (held)" or "", tostring(meanFPS()), mem.footprint,
			mem.available, upHold)
	end
	return true
end

-- Recoil's GL4 model drawer writes each draw's instance data with glBufferSubData; on
-- Zink every write is a buffer copy that ends the render pass, about half of all render
-- passes in a late fight. The legacy GLSL drawer has none: on the Mac profile GPU time
-- per frame fell from 9.7 to 5.4 ms and the frame rate rose from 50 to 88. The models'
-- deferred pass fills G-buffers that no widget in BAR Mobile's set reads (the deferred
-- lights, bloom and SSAO widgets are replaced), so it is skipped too; the map's
-- deferred pass stays, the sensor range previews read its depth (graphics.md, GPU time
-- on phones). Both are per player drawing choices, not synced. BarModelDrawer = 1 and
-- BarDeferredModels = 1 give BAR's own choices back.
local headless = false

local function setDrawers()
	local out = {}
	-- the legacy path needs GLSL and the engine's standard shaders; GL 3.0 is what
	-- Recoil asks for, so anything less keeps BAR's drawer
	if (Platform.glVersionNum or 0) < 30 then
		log("drawing: BAR's own (GL version %s)", tostring(Platform.glVersionNum))
		return
	end
	if spGetConfigInt("BarModelDrawer", 0) == 0 then
		spSendCommands("unitdrawer 0", "featuredrawer 0")
		out[#out + 1] = "legacy unit and feature drawer"
	end
	if spGetConfigInt("BarDeferredModels", 0) == 0 and Spring.SetDrawModelsDeferred then
		Spring.SetDrawModelsDeferred(false, true)
		out[#out + 1] = "no deferred model pass"
	end
	log("drawing: %s", #out > 0 and table.concat(out, ", ") or "BAR's own")
end

function widget:Initialize()
	-- A headless engine (the host's AI client, the sync reference client) draws nothing:
	-- every lever here is drawing, and the drawer switch crashed it (0.14, Recoil's
	-- "Couldn't force-switch to GLSL" then SIGSEGV). So the governor does not run there.
	if Platform.isHeadless or (Platform.glVersionNum or 0) == 0 then
		spEcho("Quality governor: headless engine, not running")
		headless = true
		widgetHandler:RemoveWidget(widget)
		return
	end
	readBase()
	readMemory()
	-- Low starts without shadows whatever the settings file says: an app build from
	-- before the tier table had Shadows = 0 on Low, or a player's own choice, would
	-- otherwise spend a fifth of a weak GPU's frame on them.
	if tier == "low" and base.shadows then
		spSendCommands("shadows 0")
		base.shadows = false
		log("low tier: shadows off from the start")
	end
	-- BAR raises MaxParticles to 15000 and GroundDetail to 200 at start, so the tier's
	-- own values are applied here, as level 0.
	local changes = apply(target(0))
	log("tier %s, level 0. Sent: %s. Down under %d fps, or %d MB left for %d s (%d MB at once), up over %d fps.",
		tier, changes, FPS_LOW, MEM_LOW, MEM_HOLD, MEM_CRITICAL, FPS_HIGH)
	setDrawers()
	WG.qualityGovernor = { level = 0, tier = tier, steps = STEPS, sheetStill = false }
	widgetHandler.actionHandler:AddAction(widget, "qgov", qgovCmd, nil, "t")
end

function widget:Update(dt)
	if dt > 1 then
		return -- a hitch or the app was in the background: not a frame rate
	end
	frames = frames + 1
	elapsed = elapsed + dt
	if elapsed < 1 then
		return
	end
	clock = clock + elapsed
	-- samples from the warm-up would make the first window look worse than it is
	if spGetGameFrame() >= WARMUP_FRAMES then
		samples[#samples + 1] = frames / elapsed
	end
	if #samples > 60 then
		table.remove(samples, 1)
	end
	frames, elapsed = 0, 0
	readMemory()
	evaluateThermal()
	evaluate()
end

function widget:Shutdown()
	if headless then
		return
	end
	widgetHandler.actionHandler:RemoveAction(widget, "qgov")
	if thermal.still then
		spSetConfigInt("RadarPreviewAnimations", thermal.saved or 1, true)
	end
	if #removed > 0 then
		setWidgets(false, COSTLY_WIDGETS, removed)
	end
	if #removedLua > 0 then
		setWidgets(false, LUA_WIDGETS, removedLua)
	end
	-- The commands above saved some values to springsettings.cfg; put the tier's back.
	-- The app writes them at every join anyway.
	if base.icon then
		spSetConfigInt("UnitIconFadeStart", base.icon)
		spSetConfigInt("UnitIconFadeVanish", base.iconVanish)
		spSetConfigInt("FeatureDrawDistance", base.featureDraw)
		spSetConfigInt("FeatureFadeDistance", base.featureFade)
		spSetConfigInt("Shadows", base.shadows and 1 or 0)
	end
	WG.qualityGovernor = nil
end
