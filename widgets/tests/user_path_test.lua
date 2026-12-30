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

-- The engine's finger injection (touch patch v2, needs BAR_TOUCH_INJECT=1): "<cmd> tap fx fy",
-- fx and fy fractions of the view from the bottom left, as /touchsim.
local INJECT = "touchinject"

local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")
local results = { pass = 0, fail = 0 }
local STARTS = { { 0.5, 0.5 }, { 0.35, 0.35 }, { 0.65, 0.65 }, { 0.35, 0.65 }, { 0.65, 0.35 } }
local tries = 0
local SPOTS = { { 160, -120 }, { -160, 160 }, { 200, 200 }, { -220, -160 }, { 260, 0 }, { 0, 260 } }
local spot = 0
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
	Spring.SendCommands(string.format("%s tap %.4f %.4f", INJECT, x / vsx, y / vsy))
end

-- the same at view fractions from the bottom left (WG.mobileBuild.where gives these)
local function tapFrac(fx, fy)
	Spring.SendCommands(string.format("%s tap %.4f %.4f", INJECT, fx, fy))
end

local function buildOrders(unitID)
	local n = 0
	for _, c in ipairs(Spring.GetUnitCommands(unitID, 50) or {}) do
		if c.id < 0 then
			n = n + 1
		end
	end
	return n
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
		check("no game widget emulates input (no Touch overlay)", rawget(debug, "emulateMousePress") == nil)
		check("Mobile Orders on the direct path", WG.mobileQueue and WG.mobileQueue.direct and WG.mobileQueue.direct() == true)
		check("Mobile Build on the direct path", WG.mobileBuild and WG.mobileBuild.direct and WG.mobileBuild.direct() == true)
		step, t = 100, 99
	elseif step == 100 and t > 4 then
		-- a start position, retried until the host takes one, as mobile_pregame_test does
		tries = tries + 1
		local f = STARTS[tries]
		if not f then
			check("start position accepted", false)
			step, t = 1, 99
			return
		end
		local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
		sx, sz = x0 + (x1 - x0) * f[1], z0 + (z1 - z0) * f[2]
		sy = Spring.GetGroundHeight(sx, sz)
		Spring.RequestStartPosition(sx, sy, sz, false)
		step, t = 101, 0
	elseif step == 101 and t > 3 then
		local x, _, z = Spring.GetTeamStartPosition(myTeam)
		if not x or (x == 0 and z == 0) or x < 0 then
			step, t = 100, 99
			return
		end
		check("start position accepted", true, string.format("%.0f, %.0f after %d tries", x, z, tries))
		step, t = 1, 99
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
		-- a tap on the minimap's far corner moves the camera there, and is no map order
		com = Spring.GetTeamUnits(myTeam)[1]
		Spring.SelectUnitArray({ com })
		camBefore = { Spring.GetCameraPosition() }
		-- GetMiniMapGeometry's y is from the bottom of the view, as Lua's mouse y
		tap(px + mw * 0.85, py + mh * 0.15) -- near the map's bottom right corner
		step, t = 4, 0
	elseif step == 4 and t > 2 then
		local cam = { Spring.GetCameraPosition() }
		local moved = math.abs(cam[1] - camBefore[1]) + math.abs(cam[3] - camBefore[3])
		check("a finger on the minimap moves the camera", moved > 500, string.format("%.0f elmos", moved))
		local q = Spring.GetUnitCommands(com, 5) or {}
		check("a finger on the minimap gives the selection no order", #q == 0, #q .. " orders")
		shot("minimap-tap")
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
		-- arm a solar from the build grid with a finger
		local name = (UnitDefs[Spring.GetUnitDefID(com)].name:find("^cor") and "cor" or "arm") .. "solar"
		local fx, fy
		if WG.mobileBuild then
			fx, fy = WG.mobileBuild.where("cell", name)
		end
		check("solar cell on the build grid", fx ~= nil, name)
		if fx then
			tapFrac(fx, fy)
		end
		step, t = 8, 0
	elseif step == 8 and t > 1.5 then
		local st = WG.mobileBuild.state()
		check("a finger on the grid cell arms it", st.armed ~= nil, tostring(st.armedName))
		-- a finger on the minimap with a building armed must not place it there
		local before = buildOrders(com)
		local px, py, mw, mh = Spring.GetMiniMapGeometry()
		tap(px + mw * 0.5, py + mh * 0.5)
		step, t, camBefore = 9, 0, before
	elseif step == 9 and t > 1.5 then
		check("a finger on the minimap with a building armed places nothing", buildOrders(com) == camBefore,
			buildOrders(com) .. " build orders, " .. camBefore .. " before")
		shot("armed-minimap")
		local x, y, z = Spring.GetUnitPosition(com)
		Spring.SetCameraTarget(x, y, z, 0)
		step, t = 10, 0
	elseif step == 10 and t > 1.5 then
		-- a tap parks the ghost (on open ground: the next spot if this one is blocked),
		-- a tap on it places it
		spot = spot + 1
		local o = SPOTS[spot]
		if not o then
			check("open ground for the solar", false)
			step, t = 12, 0
			return
		end
		local x, _, z = Spring.GetUnitPosition(com)
		local px, py = WG.mobileBuild.fingerFor(x + o[1], z + o[2])
		tap(px, py)
		step, t = 11, 0
	elseif step == 11 and t > 1 then
		local g = WG.mobileBuild.state().ghost
		if not (g and g.valid) then
			step, t = 10, 99
			return
		end
		local o = SPOTS[spot]
		local x, _, z = Spring.GetUnitPosition(com)
		local px, py = WG.mobileBuild.fingerFor(x + o[1], z + o[2])
		shot("ghost")
		tap(px, py)
		Spring.SendCommands("cheat 1") -- for the enemy below; the host takes a moment
		step, t = 12, 0
	elseif step == 12 and t > 1.5 then
		check("two finger taps place the solar (a -defID order)", buildOrders(com) > camBefore,
			buildOrders(com) .. " build orders")
		shot("placed")
		-- two fingers tapped together: the armed building goes (Queue keeps it armed)
		Spring.SendCommands(INJECT .. " down 1 0.5 0.5")
		Spring.SendCommands(INJECT .. " down 2 0.6 0.5")
		step, t = 120, 0
	elseif step == 120 and t > 0.1 then
		Spring.SendCommands(INJECT .. " up 1 0.5 0.5")
		Spring.SendCommands(INJECT .. " up 2 0.6 0.5")
		step, t = 121, 0
	elseif step == 121 and t > 1 then
		check("a two finger tap disarms the building", WG.mobileBuild.state().armed == nil,
			tostring(WG.mobileBuild.state().armedName))
		-- an enemy next to the commander: a tap on it attacks
		local x, y, z = Spring.GetUnitPosition(com)
		local enemyTeam = 1
		Spring.SendCommands(string.format("give 1 corak %d @%d,%d,%d", enemyTeam, x - 200, y, z + 100))
		Spring.SelectUnitArray({ com })
		Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
		step, t = 13, 0
	elseif step == 13 and t > 2 then
		local x, y, z = Spring.GetUnitPosition(com)
		local foe
		for _, u in ipairs(Spring.GetUnitsInCylinder(x - 200, z + 100, 120) or {}) do
			if not Spring.AreTeamsAllied(Spring.GetUnitTeam(u), myTeam) then
				foe = u
			end
		end
		Spring.SendCommands("cheat 0")
		check("an enemy to tap", foe ~= nil)
		if foe then
			local ux, uy, uz = Spring.GetUnitPosition(foe)
			local px, py = Spring.WorldToScreenCoords(ux, uy, uz)
			tap(px, py)
		end
		step, t = 14, 0
	elseif step == 14 and t > 1.5 then
		local q = Spring.GetUnitCommands(com, 5) or {}
		check("a finger tap on an enemy attacks it", q[1] and q[1].id == CMD.ATTACK,
			q[1] and ("first order " .. q[1].id) or "no orders")
		shot("attack")
		-- Quality Governor without widget switching: three steps down, logged by it
		Spring.SendCommands("qgov down")
		step, t = 15, 0
	elseif step == 15 and t > 1 then
		Spring.SendCommands("qgov down")
		step, t = 16, 0
	elseif step == 16 and t > 1 then
		Spring.SendCommands("qgov down")
		step, t = 17, 0
	elseif step == 17 and t > 1 then
		-- BAR's settings window: Mobile Panels claims the view, so a finger outside the
		-- window reaches BAR as a click and closes it
		if WG.options and WG.options.toggle then
			WG.options.toggle(true)
		end
		step, t = 18, 0
	elseif step == 18 and t > 1.5 then
		local open = WG.options and WG.options.isvisible and WG.options.isvisible()
		check("BAR's settings window opens", open == true)
		check("Mobile Panels claims it", WG.mobilePanels and WG.mobilePanels.windowAt() == "settings",
			WG.mobilePanels and tostring(WG.mobilePanels.windowAt()) or "no WG.mobilePanels")
		shot("settings")
		tap(vsx * 0.22, vsy * 0.5) -- left of the window, right of the HUD rail
		step, t = 19, 0
	elseif step == 19 and t > 1.5 then
		local open = WG.options and WG.options.isvisible and WG.options.isvisible()
		check("a finger outside BAR's settings window closes it (engine click)", open == false)
		step, t = 20, 0
	elseif step == 20 and t > 1 then
		log("result %d pass %d fail", results.pass, results.fail)
		Spring.SendCommands("quitforce")
		step = 99
	end
end
