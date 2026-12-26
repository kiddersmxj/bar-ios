-- Off-engine test for the quality governor's stepping and hysteresis.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/quality_governor_test.lua
-- Spring, VFS and widgetHandler are stubs; frames are fed through widget:Update.

local failures = 0
local function check(name, got, want)
	if got == want then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

local config = {
	BarQualityTier = "medium", BarMaxParticles = 6000, BarMaxNanoParticles = 1200,
	UnitIconFadeStart = 2700, UnitIconFadeVanish = 2700, FeatureDrawDistance = 3000,
	FeatureFadeDistance = 2400, BarGroundDetail = 200, Shadows = 1, ShadowMapSize = 1024,
}
local sent, echoes = {}, {}
local gameFrame = 0
local memText = nil
-- the range and coverage widgets: never switched off, at any level (0.27)
local RANGE_WIDGETS = {
	"Sensor Ranges Radar", "Sensor Ranges Sonar", "Sensor Ranges LOS", "Sensor Ranges Radar Preview",
	"Sensor Ranges Jammer Preview", "Defense Range GL4", "Attack Range GL4", "LOS View", "LOS colors",
}
local active = { ["SSAO"] = true, ["Decals GL4"] = true, ["Commander Name Tags"] = true }
for _, n in ipairs(RANGE_WIDGETS) do
	active[n] = true
end
local function rangesOn()
	for _, n in ipairs(RANGE_WIDGETS) do
		if not active[n] then
			return false
		end
	end
	return true
end

local env = setmetatable({
	Spring = {
		GetConfigInt = function(k, d) return tonumber(config[k]) or d end,
		GetConfigString = function(k, d) return config[k] or d end,
		SetConfigInt = function(k, v) config[k] = v end,
		SendCommands = function(c) sent[#sent + 1] = c end,
		GetGameFrame = function() return gameFrame end,
		Echo = function(s) echoes[#echoes + 1] = s end,
	},
	VFS = { RAW = "r", LoadFile = function() return memText end },
	Platform = { isHeadless = false, glVersionNum = 46 },
	WG = {},
	widgetHandler = {
		FindWidget = function(_, n) return active[n] and { name = n } or nil end,
		RemoveWidget = function(_, w) active[w.name] = nil end,
		EnableWidget = function(_, n) active[n] = true end,
		actionHandler = { AddAction = function() end, RemoveAction = function() end },
	},
}, { __index = _G })

local chunk = assert(loadfile("widgets/quality_governor.lua"))
env.widget = env
setfenv(chunk, env)
chunk()
local w = env

local function has(cmd)
	for _, c in ipairs(sent) do
		if c == cmd then return true end
	end
	return false
end

-- run `secs` seconds at `fps`
local function run(secs, fps)
	for _ = 1, math.floor(secs * fps) do
		w.widget:Update(1 / fps)
		gameFrame = gameFrame + 30 / fps
	end
end
local function level() return env.WG.qualityGovernor and env.WG.qualityGovernor.level end

w.widget:Initialize()
check("level 0 applies the tier's particle budget", has("maxparticles 6000"), true)
check("level 0 applies the tier's ground detail", has("grounddetail 200"), true)
check("the legacy model drawer at start", has("unitdrawer 0"), true)

run(15, 20) -- low fps, but inside the 20 s warm-up (game frames)
check("no steps during warm-up", level(), 0)

gameFrame = 30 * 60
run(5.5, 20)
check("steps down after 5 s under 25 fps", level(), 1)
check("level 1 turns shadows off", has("shadows 0"), true)
check("level 1 leaves particles", has("maxparticles 3600"), false)
run(4, 20)
check("cooldown holds the next step", level(), 1)
run(3, 20)
check("steps again after the cooldown", level(), 2)
check("level 2 cuts particles", has("maxparticles 3600"), true)
run(6.5, 20)
check("level 3 switches off costly widgets", level() == 3 and active["SSAO"], nil)
check("level 3 leaves the Lua widgets", active["Commander Name Tags"], true)
run(6.5, 20)
check("level 4 switches off costly Lua widgets", level() == 4 and active["Commander Name Tags"], nil)
check("level 4 leaves every range and coverage widget on", rangesOn(), true)

run(20, 32)
check("between thresholds nothing changes", level(), 4)
run(25, 50)
check("not up before 30 s of good frames", level(), 4)
run(10, 50)
check("up after 30 s over 40 fps", level(), 3)
check("Lua widgets back on", active["Commander Name Tags"], true)
check("effect widgets still off", active["SSAO"], nil)

run(8, 15)
check("a quick drop steps down again", level(), 4)
run(40, 50)
check("bounce doubled the hold: still down at 40 s", level(), 4)
run(30, 50)
check("up after the doubled hold", level(), 3)

memText = "2200 350\n"
run(1.5, 50)
memText = "2000 650\n"
run(3, 50)
check("one second under the memory line is not a step", level(), 3)
memText = "2200 350\n"
run(1.9, 50)
check("memory short for 2 s: no step yet", level(), 3)
run(1.2, 50)
check("memory short for 3 s steps down even at good fps", level(), 4)
check("a memory step sets a sound cap", config.SoundBufferMemoryMB, 64)
run(5, 50)
check("memory steps wait 10 s for the footprint to answer", level(), 4)
run(40, 50)
check("memory short keeps stepping, to the floor", level(), 7)
check("each memory step halves the sound cap, to 16 MB", config.SoundBufferMemoryMB, 16)
check("level 7 leaves every range and coverage widget on", rangesOn(), true)
memText = "2000 650\n"
run(120, 50)
check("no step up while memory is under the safe line", level(), 7)

-- thermal step (0.28t): from serious the radar coverage sheet stops animating, back after
-- 30 s at fair or nominal; never touches the range or coverage widgets
memText = "2000 900 100\n" -- an app without the thermal field
run(2, 50)
check("no thermal field: the sheet animates", config.RadarPreviewAnimations, nil)
memText = "2000 900 160 2\n"
run(1.1, 50)
check("thermal serious: the sheet stops animating", config.RadarPreviewAnimations, 0)
check("thermal serious: WG says still", env.WG.qualityGovernor.sheetStill, true)
check("thermal serious: every range and coverage widget stays on", rangesOn(), true)
memText = "2000 900 220 3\n"
run(5, 50)
check("thermal critical: still", config.RadarPreviewAnimations, 0)
memText = "2000 900 300 1\n"
run(20, 50)
check("cooler for 20 s: still", config.RadarPreviewAnimations, 0)
memText = "2000 900 310 2\n"
run(1.1, 50)
memText = "2000 900 320 1\n"
run(20, 50)
check("hot again restarts the cool wait", config.RadarPreviewAnimations, 0)
run(12, 50)
check("cool for 30 s: animated again", config.RadarPreviewAnimations, 1)
check("cool: WG says animated", env.WG.qualityGovernor.sheetStill, false)
config.RadarPreviewAnimations = 0 -- the player's own choice
memText = "2000 900 400 2\n"
run(2, 50)
memText = "2000 900 410 0\n"
run(40, 50)
check("player's animation off is kept through hot and cool", config.RadarPreviewAnimations, 0)
config.RadarPreviewAnimations = nil
memText = "2000 900 420 2\n"
run(1.1, 50)

w.widget:Shutdown()
check("shutdown animates the sheet again", config.RadarPreviewAnimations, 1)
check("shutdown restores the tier's icon distance in config", config.UnitIconFadeStart, 2700)
check("shutdown restores shadows in config", config.Shadows, 1)

-- the Low tier starts with shadows off, even when the settings file has them on
do
	local lsent = {}
	local lconfig = setmetatable({ BarQualityTier = "low" }, { __index = config })
	lconfig.Shadows = 1
	local lenv = setmetatable({
		Spring = setmetatable({
			SendCommands = function(c) lsent[#lsent + 1] = c end,
			GetConfigInt = function(k, d) return tonumber(lconfig[k]) or d end,
			GetConfigString = function(k, d) return lconfig[k] or d end,
			SetConfigInt = function(k, v) lconfig[k] = v end,
		}, { __index = env.Spring }),
		WG = {},
	}, { __index = env })
	local c = assert(loadfile("widgets/quality_governor.lua"))
	lenv.widget = lenv
	setfenv(c, lenv)
	c()
	lenv.widget:Initialize()
	local off = false
	for _, x in ipairs(lsent) do off = off or x == "shadows 0" end
	check("low: shadows off at start", off, true)

	-- on Low, levels 1 (shadows), 3 (no effect widget on) and 4 (no costly Lua widget on)
	-- change nothing: passed over
	local savedActive = active
	memText = nil -- no memory file, as on the Mac: only FPS counts
	active = {}
	lenv.widgetHandler = setmetatable({
		FindWidget = function(_, n) return active[n] and { name = n } or nil end,
	}, { __index = env.widgetHandler })
	local function lrun(secs, fps)
		for _ = 1, math.floor(secs * fps) do
			lenv.widget:Update(1 / fps)
			gameFrame = gameFrame + 30 / fps
		end
	end
	local function llevel() return lenv.WG.qualityGovernor.level end
	lrun(5.5, 20)
	check("low: the first step down goes to level 2 (particles)", llevel(), 2)
	lrun(6.5, 20)
	check("low: the next step down goes to level 5 (icons)", llevel(), 5)
	lrun(6.5, 20)
	check("low: then level 6", llevel(), 6)
	lrun(35, 50)
	check("low: a step up from 6 goes to 5", llevel(), 5)
	lrun(35, 50)
	check("low: a step up from 5 goes to 2", llevel(), 2)
	lrun(35, 50)
	check("low: a step up from 2 goes to 0", llevel(), 0)
	local logged = false
	for _, e in ipairs(echoes) do
		logged = logged or (e:find("down to level 2", 1, true) and e:find("passing level 1", 1, true)) and true
	end
	check("low: the log names the level passed over", logged, true)
	active = savedActive

	lenv.widget:Shutdown()
	check("low: shadows stay off in config", lconfig.Shadows, 0)
end

-- a headless engine: the governor removes itself and sends nothing
do
	local hsent, removed = {}, false
	local henv = setmetatable({
		Spring = setmetatable({ SendCommands = function(c) hsent[#hsent + 1] = c end, Echo = function() end },
			{ __index = env.Spring }),
		Platform = { isHeadless = true, glVersionNum = 0 },
		WG = {},
		widgetHandler = setmetatable({ RemoveWidget = function() removed = true end }, { __index = env.widgetHandler }),
	}, { __index = env })
	local c = assert(loadfile("widgets/quality_governor.lua"))
	henv.widget = henv
	setfenv(c, henv)
	c()
	henv.widget:Initialize()
	check("headless: removes itself", removed, true)
	check("headless: sends no commands", #hsent, 0)
end

for _, e in ipairs(echoes) do
	if e:find("down to level 1") then
		print("log: " .. e)
		break
	end
end
if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("all passed")
