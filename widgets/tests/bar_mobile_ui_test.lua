-- Unit test of the BAR Mobile UI kit's panel registry and touch routing.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/bar_mobile_ui_test.lua

local clock = 0
LUAUI_DIRNAME = "widgets/"
WG = {}
VFS = {
	Include = function(path)
		return dofile(path)
	end,
	FileExists = function()
		return false
	end,
}
Spring = {
	GetViewGeometry = function()
		return 2556, 1179
	end,
	GetConfigFloat = function(_, d)
		return d
	end,
	GetConfigInt = function(_, d)
		return d
	end,
	Echo = print,
	GetTimer = function()
		return clock
	end,
	DiffTimers = function(a, b)
		return a - b
	end,
	PlaySoundFile = function() end,
}

local ui = dofile("widgets/Include/bar_mobile_ui.lua")
local fails = 0
local function check(name, ok)
	if not ok then
		fails = fails + 1
	end
	print((ok and "PASS " or "FAIL ") .. name)
end

check("WG.barMobileUI set", WG.barMobileUI == ui)
check("include again returns the same table", dofile("widgets/Include/bar_mobile_ui.lua") == ui)
check("44 pt cell at 3 px per pt", ui.cell() == 132)

local log = {}
ui.registerPanel({
	name = "a",
	rect = { 100, 100, 300, 300 },
	tap = function()
		log[#log + 1] = "tap"
	end,
	hold = function()
		log[#log + 1] = "hold"
	end,
	drag = function(phase)
		log[#log + 1] = "drag " .. phase
	end,
})
ui.registerPanel({ name = "b", rect = { 200, 200, 400, 400 }, z = 5 })
local hidden = true
ui.registerPanel({
	name = "c",
	rect = { 0, 0, 50, 50 },
	visible = function()
		return not hidden
	end,
})

check("panelAt finds a", ui.panelAt(150, 150) and ui.panelAt(150, 150).name == "a")
check("overlap goes to higher z", ui.panelAt(250, 250).name == "b")
check("hit slop takes 4 pt outside", ui.panelAt(100 - 10, 150) ~= nil)
check("outside is nil", ui.panelAt(1000, 1000) == nil)
check("hidden panel not hit", ui.panelAt(10, 10) == nil)
hidden = false
check("shown panel hit", ui.panelAt(10, 10) and ui.panelAt(10, 10).name == "c")
check("record mirrors rect", ui.getPanel("c").x1 == 50 and ui.getPanel("c").visible == true)
check("panels() lists three", #ui.panels() == 3)

local p = ui.panelAt(150, 150)
p.touch("down", 1, 150, 150)
clock = 0.1
p.touch("up", 1, 150, 150)
check("quick lift is a tap", log[1] == "tap")

log = {}
p.touch("down", 2, 150, 150)
clock = 1.0
ui.update()
p.touch("hold", 2, 150, 150)
p.touch("up", 2, 150, 150)
check("hold fires once and no tap", #log == 1 and log[1] == "hold")

log = {}
p.touch("down", 3, 150, 150)
p.touch("move", 3, 190, 150)
p.touch("move", 3, 200, 150)
p.touch("up", 3, 200, 150)
check("drag start, move, end", table.concat(log, ",") == "drag start,drag move,drag end")

-- 0.26: a cancelled touch acts on nothing: a drag gets "cancel", not "end"; no tap
-- or hold; the panel's cancel runs before its release
log = {}
p.touch("down", 7, 150, 150)
p.touch("move", 7, 200, 150)
p.touch("cancel", 7, 200, 150)
check("cancel mid drag drops it", table.concat(log, ",") == "drag start,drag cancel")
check("cancelled finger is gone", not ui.touching(7))
log = {}
p.touch("down", 8, 150, 150)
p.touch("cancel", 8, 150, 150)
clock = clock + 1
ui.update()
check("cancel before the hold: no tap, no hold", #log == 0)
local order = {}
local r = ui.registerPanel({
	name = "r", rect = { 1000, 100, 1200, 300 },
	cancel = function() order[#order + 1] = "cancel" end,
	release = function() order[#order + 1] = "release" end,
	tap = function() order[#order + 1] = "tap" end,
})
r.touch("down", 9, 1100, 150)
r.touch("cancel", 9, 1100, 150)
check("panel cancel then release", table.concat(order, ",") == "cancel,release")
ui.unregisterPanel("r")

-- two fingers: one held on a, a second tapping elsewhere does not disturb it
log = {}
clock = 2
p.touch("down", 4, 150, 150)
check("touching(4)", ui.touching(4))
check("not touching(5)", not ui.touching(5))
clock = 2.5
ui.update()
check("held while second finger is free", log[1] == "hold")
p.touch("up", 4, 150, 150)
check("no fingers left", not ui.touching())

-- 0.25: a panel's own drag distance, the hold ring's progress, the touch count
log = {}
local q = ui.registerPanel({
	name = "b", rect = { 1000, 100, 1200, 300 }, dragPoints = 4,
	drag = function(phase) log[#log + 1] = "drag " .. phase end,
})
clock = 3
local before = ui.downCount or 0
q.touch("down", 6, 1100, 150)
check("downCount counts a finger", ui.downCount == before + 1)
clock = 3.2
local hp = ui.holdProgress("b")
check("holdProgress half way", #hp == 1 and math.abs(hp[1][5] - 0.5) < 0.01)
q.touch("move", 6, 1115, 150) -- 15 px: over 4 pt at 3 px per pt, under the default 10
check("dragPoints 4 starts a drag at 15 px", log[1] == "drag start")
check("no hold ring once dragging", #ui.holdProgress("b") == 0)
q.touch("up", 6, 1115, 150)
ui.unregisterPanel("b")

ui.registerPanel({ name = "menu", rect = { 500, 500, 600, 600 }, modal = true, z = 100 })
check("modal takes any point", ui.panelAt(5, 5).name == "menu")
ui.unregisterPanel("menu")

ui.setBanner("x", { { "Fight", ui.color.cmd.fight } }, 1)
ui.setBanner("y", { { "Idle" } }, 0)
check("banner by priority", ui.currentBanner()[1][1] == "Fight")
ui.clearBanner("x")
check("banner falls back", ui.currentBanner()[1][1] == "Idle")

-- button labels never under 9 pt (BAR Mobile 0.29); widths here are the kit's estimate
-- without a font, 0.55 of the size a letter, at 3 px per pt
local cellPx = ui.cell()
local sz, lines = ui.fitLabel("Stop", cellPx, 13)
check("short label keeps its size", sz == 13 and #lines == 1)
sz, lines = ui.fitLabel("Attack", cellPx, 13)
check("label shrinks to fit, above 9 pt", sz < 13 and sz >= 9 and #lines == 1)
sz, lines = ui.fitLabel("Clear Target", cellPx, 13)
check("long label breaks onto two lines at 9 pt or more", #lines == 2 and lines[1] == "Clear"
	and lines[2] == "Target" and sz >= 9)
sz, lines = ui.fitLabel("Resurrection", cellPx, 13)
check("one long word stays on one line at 9 pt", sz == 9 and #lines == 1)
sz, lines = ui.fitLabel("Factory Guard Off", cellPx, 12)
check("three words: split nearest the middle, 9 pt or more", #lines == 2 and sz >= 9)

print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
