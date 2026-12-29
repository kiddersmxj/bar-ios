-- Off-engine test for the two user widgets that retire overrides: Mobile Minimap and
-- Mobile Cache Icons (widgets/user/). Run from the repo root with LuaJIT:
--   luajit widgets/tests/user_minimap_cache_test.lua
-- Spring, gl, VFS and the handler proxy are stubs, as a user widget sees them in BAR's
-- sandbox: no debug.emulate*, no widget switching, `require` reading from the archive.

local failures = 0
local function check(name, got, want)
	if got == want then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

local VSX, VSY = 2556, 1179 -- iPhone 15 pixels, 3 px per point
local sent, echoes, textures = {}, {}, {}
local removed = false
local cameraTarget
local activeCmd = 0
local gameFrame = 0
local config = {}

local function newEnv()
	local env = setmetatable({}, { __index = _G })
	env.Spring = {
		GetViewGeometry = function() return VSX, VSY, 0, 0 end,
		GetConfigFloat = function(k, d) return config[k] or d end,
		GetConfigInt = function(k, d) return config[k] or d end,
		SetConfigFloat = function(k, v) config[k] = v end,
		SetConfigInt = function(k, v) config[k] = v end,
		SendCommands = function(c) sent[#sent + 1] = c end,
		Echo = function(s) echoes[#echoes + 1] = s end,
		GetMiniMapGeometry = function() return "0 0 300 300", 0, 300, 300, false, false end,
		GetMiniMapRotation = function() return 0 end,
		GetAllUnits = function() return {} end,
		IsGUIHidden = function() return false end,
		GetActiveCommand = function() return activeCmd end,
		SetCameraTarget = function(x, y, z) cameraTarget = { x, y, z } end,
		GetGroundHeight = function() return 10 end,
		GetGameFrame = function() return gameFrame end,
		GetLocalTeamID = function() return 0 end,
		GetTeamRulesParam = function() return "1|2" end,
		GetGameRulesParam = function() return nil end,
	}
	env.Game = { mapX = 16, mapY = 16, mapSizeX = 8192, mapSizeZ = 8192 }
	env.UnitDefs = {
		[1] = { id = 1, iconType = "armcom", buildOptions = { 3, 4 } },
		[2] = { id = 2, iconType = "corcom", buildOptions = { 5 } },
		[3] = { id = 3, iconType = "solar", buildOptions = {} },
		[4] = { id = 4, iconType = "solar", buildOptions = {} },
		[5] = { id = 5, iconType = "wind", buildOptions = {} },
		[6] = { id = 6, iconType = "tank", buildOptions = {} },
	}
	env.gl = {
		SlaveMiniMap = function() end,
		DrawMiniMap = function() end,
		CreateList = function(f) f() return 1 end,
		CallList = function() end,
		DeleteList = function() end,
		Texture = function(t) if t then textures[#textures + 1] = t end end,
		Translate = function() end,
		Color = function() end,
	}
	env.math = setmetatable({
		isInRect = function(x, y, l, b, r, t) return x >= l and x <= r and y >= b and y <= t end,
	}, { __index = math })
	env.WG = {
		FlowUI = {
			elementPadding = 6, elementMargin = 6, elementCorner = 9,
			Draw = { Element = function() end, RectRound = function() end },
			guishaderCheckDlist = function(d) return d or 2 end,
			guishaderDeleteDlist = function() end,
		},
	}
	env.LUAUI_DIRNAME = "LuaUI/"
	env.VFS = {
		Include = function(path)
			local chunk = assert(loadfile((path:gsub("^LuaUI/", "widgets/"))))
			setfenv(chunk, env)
			return chunk()
		end,
	}
	env.require = function(path)
		if path == "luaui/Include/minimap_utils" then
			return {
				ROTATION = { DEG_0 = 0, DEG_90 = 1, DEG_180 = 2, DEG_270 = 3 },
				getCurrentMiniMapRotationOption = function() return 0 end,
				minimapToWorld = function(x, y) return x * 10, 10, y * 10 end,
			}
		elseif path == "gamedata/icontypes" then
			return { armcom = { bitmap = "icons/armcom.png" }, solar = { bitmap = "icons/solar.png" } }
		end
		error("unexpected require " .. tostring(path))
	end
	-- the proxy a user widget gets: no EnableWidget, DisableWidget or FindWidget
	env.widgetHandler = { RemoveWidget = function() removed = true end }
	env.widget = env
	return env
end

local function load(path)
	local env = newEnv()
	local chunk = assert(loadfile(path))
	setfenv(chunk, env)
	chunk()
	return env
end

-- nothing a user widget is refused (docs/cross-play.md, 3(a))
local REFUSED = {
	"debug%.emulate", "clearEmulatedInput", "EnableWidget", "DisableWidget", "FindWidget",
	"knownWidgets", "RegisterGlobal", "loadstring", "setfenv", "getfenv", "dofile",
	"enablewidget", "disablewidget", "togglewidget", "handler = true", "io%.open", "os%.execute",
}
for _, path in ipairs({ "widgets/user/mobile_minimap.lua", "widgets/user/mobile_cache_icons.lua" }) do
	local text = assert(io.open(path)):read("*a")
	local hit
	for _, pat in ipairs(REFUSED) do
		if text:find(pat) then
			hit = pat
		end
	end
	check(path .. " uses nothing the sandbox refuses", hit, nil)
end

-- Mobile Minimap ------------------------------------------------------------------------

local mm = load("widgets/user/mobile_minimap.lua")
local info = mm:GetInfo()
check("minimap replaces BAR's Minimap", info.replaces, "Minimap")
check("minimap has its own name", info.name, "Mobile Minimap")
mm:Initialize()

local function lastGeometry()
	for i = #sent, 1, -1 do
		local x, y, w, h = sent[i]:match("^minimap geometry (%-?%d+) (%-?%d+) (%d+) (%d+)$")
		if x then
			return tonumber(x), tonumber(y), tonumber(w), tonumber(h)
		end
	end
end

-- 59 pt left inset at 3 px per point, the frame's padding inside it
local x, y, w, h = lastGeometry()
check("map starts right of the safe inset", x, 59 * 3 + 6)
check("map touches the top (no top inset)", y, 0)
check("map is square on a square map", w, h)
check("map height is BAR's 0.32 of the view", h, math.floor(0.32 * VSY))
check("getHeight is the frame's reach", mm.WG.minimap.getHeight(), h + 6)

check("IsAbove on the map", mm:IsAbove(x + 10, VSY - 10), true)
check("not IsAbove inside the island inset", mm:IsAbove(50, VSY - 10), false)
check("not IsAbove below the map", mm:IsAbove(x + 10, VSY - h - 40), false)

cameraTarget = nil
check("tap on the map is taken", mm:MousePress(x + 20, VSY - 30, 1), true)
check("camera moves to the tapped point", cameraTarget and cameraTarget[1], (x + 20) * 10)
mm:MouseMove(x + 40, VSY - 30)
check("drag keeps moving the camera", cameraTarget and cameraTarget[1], (x + 40) * 10)
mm:MouseRelease(x + 40, VSY - 30, 1)
cameraTarget = nil
mm:MouseMove(x + 60, VSY - 30)
check("no move after release", cameraTarget, nil)

activeCmd = 16
check("armed order passes through to the engine minimap", mm:MousePress(x + 20, VSY - 30, 1), false)
activeCmd = 0

-- Mobile HUD's frame
mm.WG.minimap.setExternalFrame(300, 700, 600, 1000, 500)
x, y, w, h = lastGeometry()
check("external frame: left", x, 300)
check("external frame: top", y, VSY - 1000)
check("external frame: size", w .. "x" .. h, "300x300")
check("external frame: getHeight", mm.WG.minimap.getHeight(), 500)
mm.WG.minimap.setExternalFrame()
x = lastGeometry()
check("frame released: back in the safe area", x, 59 * 3 + 6)

config.TouchSafeArea = 0
mm:ViewResize()
x = lastGeometry()
check("TouchSafeArea 0: BAR's place at the edge", x, 0)
config.TouchSafeArea = nil

mm.WG.minimap.setMaxHeight(0.2)
x, y, w, h = lastGeometry()
check("setMaxHeight resizes", h, math.floor(0.2 * VSY))
config.MinimapMaxHeight = nil

mm:Shutdown()
check("Shutdown clears WG.minimap", mm.WG.minimap, nil)

-- Mobile Cache Icons --------------------------------------------------------------------

textures, removed, echoes = {}, false, {}
local ci = load("widgets/user/mobile_cache_icons.lua")
check("cache icons replaces BAR's Cache Icons", ci:GetInfo().replaces, "Cache Icons")
ci:Initialize()
check("stays at frame 0", removed, false)
ci:DrawScreen()
local got = {}
for _, t in ipairs(textures) do
	got[t] = true
end
check("start unit 1 picture", got["#1"], true)
check("start unit 2 picture", got["#2"], true)
check("build option 3 picture", got["#3"], true)
check("build option 5 picture", got["#5"], true)
check("not a unit outside the start options", got["#6"], nil)
check("icon bitmap loaded", got[":l:icons/solar.png"], true)
local solar = 0
for _, t in ipairs(textures) do
	if t == ":l:icons/solar.png" then
		solar = solar + 1
	end
end
check("shared bitmap loaded once", solar, 1)
check("removes itself after one pass", removed, true)

removed = false
gameFrame = 300
local late = load("widgets/user/mobile_cache_icons.lua")
late:Initialize()
check("late join: removes itself at once", removed, true)

print(failures == 0 and "all passed" or (failures .. " failed"))
os.exit(failures == 0 and 0 or 1)
