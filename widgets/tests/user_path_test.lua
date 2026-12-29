-- Integration test of the user widget path: plain BAR, no Touch overlay, our widgets as
-- user widgets, the touch engine (docs/touch-controls.md, Touch as BAR user widgets).
--
-- A user widget like the rest: run it with macos/scripts/ui-test/run-user.sh on
-- pregame.txt (StartPosType 2, so there is a pregame). It checks what the other live tests
-- do not: which touch widgets loaded in BAR's sandbox, that ours took the place of BAR's
-- Minimap and Cache Icons, the engine minimap inside the safe area, and the engine's touch
-- to mouse on BAR's own interface (pregame Ready, a tap on the minimap), with fingers from
-- the engine's injection command, so the whole path runs: engine finger, touch to mouse or
-- Spring.GetTouches, widget. Then a tap select and a context order the same way. Lines
-- start "[pathtest]" with PASS or FAIL; screenshots at each step; then it quits.

function widget:GetInfo()
	return {
		name = "User Path Test",
		desc = "Checks the touch widgets as user widgets on plain BAR",
		author = "kiddersmxj",
		date = "2026-12-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

-- The engine's finger injection (touch patch v2): "<cmd> tap fx fy", fx and fy the device
-- 0..1 position from the top left, as Spring.GetTouches reports it.
local INJECT = "touchinject"

local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")
local results = { pass = 0, fail = 0 }
local t, step = 0, 0
local sx, sy, sz
local com
local camBefore

local function log(fmt, ...)
	Spring.Echo("[pathtest] " .. string.format(fmt, ...))
end

local function check(name, ok, detail)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log("%s %s%s", ok and "PASS" or "FAIL", name, detail and (": " .. tostring(detail)) or "")
end

local function shot(name)
	log("shot %s", name)
	Spring.SendCommands("screenshot png")
end

-- a finger tap through the engine at view pixel x, y (y from the bottom, as Lua has it)
local function tap(x, y)
	local vsx, vsy = Spring.GetViewGeometry()
	Spring.SendCommands(string.format("%s tap %.4f %.4f", INJECT, x / vsx, 1 - y / vsy))
end

local WIDGETS = {
	{ "Touch Input", "touchInput" },
	{ "Touch Camera", "touchCamera" },
	{ "Mobile HUD", "mobileHud" },
	{ "Mobile Build", "mobileBuild" },
	{ "Mobile Orders", "mobileOrders" },
	{ "Mobile Selection", "mobileSelection" },
	{ "Mobile Groups", "mobileGroups" },
	{ "Mobile Queue", "mobileQueue" },
}

function widget:Update(dt)
	t = t + dt
	local myTeam = Spring.GetMyTeamID()
	local vsx, vsy = Spring.GetViewGeometry()
	if step == 0 and t > 6 then
		check("engine has Spring.GetTouches", Spring.GetTouches ~= nil)
		check("engine has Spring.SetTouchRegions", Spring.SetTouchRegions ~= nil)
		for _, w in ipairs(WIDGETS) do
			check(w[1] .. " running as a user widget", WG[w[2]] ~= nil)
		end
		check("Mobile Minimap took BAR's Minimap's place", WG.minimap and WG.minimap.owner == "Mobile Minimap",
			WG.minimap and tostring(WG.minimap.owner) or "no WG.minimap")
		check("no game widget emulates input (no Touch overlay)", not (debug and debug.emulateMouseClick))
		local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
		sx, sz = (x0 + x1) / 2, (z0 + z1) / 2
		sy = Spring.GetGroundHeight(sx, sz)
		Spring.RequestStartPosition(sx, sy, sz, false)
		step, t = 1, 0
	elseif step == 1 and t > 3 then
		shot("pregame")
		-- BAR's Ready button: gui_pregameui.lua centres it at 0.8, 0.76 of the view
		tap(vsx * 0.8, vsy * 0.76)
		step, t = 2, 0
	elseif step == 2 and (Spring.GetGameFrame() > 0 or t > 12) then
		check("a finger on Ready starts the game (engine touch to mouse, pregame rule)",
			Spring.GetGameFrame() > 0, "frame " .. Spring.GetGameFrame())
		if Spring.GetGameFrame() == 0 then
			Spring.RequestStartPosition(sx, sy, sz, true)
			Spring.SendLuaRulesMsg("ready_to_start_game")
		end
		step, t = 3, 0
	elseif step == 3 and Spring.GetGameFrame() > 150 then
		local safe = mobileSafe.get()
		local px, py, mw, mh = Spring.GetMiniMapGeometry()
		check("minimap clear of the left safe inset", px and px >= safe.left - 1,
			string.format("x %s, inset %d", tostring(px), safe.left))
		check("minimap on the screen", px and px + mw <= vsx and mw > 50 and mh > 50,
			string.format("%s %s %s %s", tostring(px), tostring(py), tostring(mw), tostring(mh)))
		shot("hud")
		-- a tap on the minimap's far corner moves the camera there
		camBefore = { Spring.GetCameraPosition() }
		local cx = px + mw * 0.85
		local cy = (vsy - py - mh) + mh * 0.15 -- the bottom of the map, near the bottom right
		tap(cx, cy)
		step, t = 4, 0
	elseif step == 4 and t > 2 then
		local cam = { Spring.GetCameraPosition() }
		local moved = math.abs(cam[1] - camBefore[1]) + math.abs(cam[3] - camBefore[3])
		check("a finger on the minimap moves the camera", moved > 500, string.format("%.0f elmos", moved))
		shot("minimap-tap")
		com = Spring.GetTeamUnits(myTeam)[1]
		if com then
			local x, y, z = Spring.GetUnitPosition(com)
			Spring.SetCameraTarget(x, y, z, 0)
		end
		step, t = 5, 0
	elseif step == 5 and t > 1.5 then
		Spring.SelectUnitArray({})
		local x, y, z = Spring.GetUnitPosition(com)
		local px, py = Spring.WorldToScreenCoords(x, y, z)
		tap(px, py)
		step, t = 6, 0
	elseif step == 6 and t > 1.5 then
		local sel = Spring.GetSelectedUnits()
		check("a finger tap selects the commander", #sel == 1 and sel[1] == com, #sel .. " selected")
		shot("selected")
		local x, y, z = Spring.GetUnitPosition(com)
		local px, py = Spring.WorldToScreenCoords(x + 250, y, z + 150)
		tap(px, py)
		step, t = 7, 0
	elseif step == 7 and t > 1.5 then
		local q = Spring.GetUnitCommands(com, 5) or {}
		check("a finger tap on the ground orders the selection there", #q >= 1,
			#q .. " orders" .. (q[1] and (", first " .. tostring(q[1].id)) or ""))
		shot("ordered")
		step, t = 8, 0
	elseif step == 8 and t > 1 then
		log("result %d pass %d fail", results.pass, results.fail)
		Spring.SendCommands("quitforce")
		step = 9
	end
end
