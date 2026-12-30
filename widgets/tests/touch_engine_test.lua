-- Live test of the engine touch layer (Recoil touch-v2-0001), not shipped. A user widget
-- for plain BAR (no Touch overlay) with StartPosType 2 and one human, on an engine
-- started with BAR_TOUCH_INJECT=1 and TouchToMouse, TouchHideCursor and TouchConfigCaps
-- on. Fingers come from the engine's /touchinject, so they take the whole engine path:
-- the call-ins, Spring.GetTouches, and touch to mouse. Checks, in order: the functions
-- reach a sandboxed user widget, the config caps held against BAR's LuaIntro, event
-- fields, a cancel, a finger given back when a second comes down, a pregame tap placing
-- the start position, a tap on BAR's Ready starting the game, an owned region blocking
-- a tap on the Settings button, the same tap opening BAR's options, a map tap making no
-- click, a minimap tap moving the camera (when the engine minimap is on screen), a
-- building armed in the engine never placed by a touch LuaUI does not take, and touch
-- notes kept out of chat. Logs [enginetouch] lines, takes screenshots, then quits.

function widget:GetInfo()
	return { name = "Touch Engine Test", desc = "", author = "test", layer = -10, enabled = true }
end

local results = { pass = 0, fail = 0 }
local function log(s)
	Spring.Echo("[enginetouch] " .. s)
end
local function check(name, ok, extra)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log((ok and "PASS " or "FAIL ") .. name .. (extra and ("  (" .. extra .. ")") or ""))
end
local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
end
local function inject(s)
	Spring.SendCommands("touchinject " .. s)
end

local vsx, vsy = Spring.GetViewGeometry()
local t, step = 0, 0
local events = {}
local chatLines = {}
-- screen rect this widget answers IsAbove for (BAR 66fbac2's own panels answer none)
local aboveRect
local aboveAll = false
local settingsAt
local sx, sy, sz

local function near(a, b, tol)
	return a and b and math.abs(a - b) <= tol
end

local function take()
	for _, e in ipairs(Spring.GetTouches()) do
		events[#events + 1] = e
	end
end

local function describe(list)
	local out = {}
	for _, e in ipairs(list) do
		out[#out + 1] = string.format("%s %d %.0f,%.0f%s", e.type, e.id, e.x, e.y, e.mouse and " mouse" or "")
	end
	return table.concat(out, "; ")
end

local function lookAt(x, y, z, dist)
	Spring.SetCameraTarget(x, y, z, 0)
	local cs = Spring.GetCameraState()
	if cs.dist then
		cs.dist = dist
	elseif cs.height then
		cs.height = dist
	end
	Spring.SetCameraState(cs, 0)
end

local function findSettings()
	local tb = WG.topbar
	if not (tb and tb.buttonAt) then
		return nil
	end
	local bx, by, n = 0, 0, 0
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	for gx = 0, vsx, 8 do
		for gy = math.floor(vsy * 0.7), vsy, 4 do
			if tb.buttonAt(gx, gy) == "options" then
				bx, by, n = bx + gx, by + gy, n + 1
				x0, y0, x1, y1 = math.min(x0, gx), math.min(y0, gy), math.max(x1, gx), math.max(y1, gy)
			end
		end
	end
	if n == 0 then
		return nil
	end
	return { bx / n, by / n, x0, y0, x1, y1 }
end

local function minimapPoint()
	for gx = 0, vsx, 16 do
		for gy = 0, vsy, 16 do
			if Spring.IsAboveMiniMap(gx, gy) then
				-- a point well inside: step in from the first corner found
				local cx, cy = gx, gy
				while Spring.IsAboveMiniMap(cx + 16, cy) do cx = cx + 16 end
				local midx = (gx + cx) / 2
				local ty = gy
				while Spring.IsAboveMiniMap(midx, ty + 16) do ty = ty + 16 end
				return midx, (gy + ty) / 2
			end
		end
	end
end

local function camPos()
	local x, y, z = Spring.GetCameraPosition()
	return x, z
end

function widget:IsAbove(x, y)
	if aboveAll then
		return true
	end
	if aboveRect then
		return x >= aboveRect[1] and x <= aboveRect[3] and y >= aboveRect[2] and y <= aboveRect[4]
	end
	return false
end

function widget:AddConsoleLine(line)
	chatLines[#chatLines + 1] = line
end

function widget:Update(dt)
	t = t + dt
	local frame = Spring.GetGameFrame()

	if step == 0 and frame == 0 and t > 12 then
		check("Spring.GetTouches reaches a user widget", type(Spring.GetTouches) == "function", type(Spring.GetTouches))
		check("Spring.SetTouchRegions reaches a user widget", type(Spring.SetTouchRegions) == "function", type(Spring.SetTouchRegions))
		if type(Spring.GetTouches) ~= "function" then
			step = 99
			return
		end
		Spring.GetTouches() -- turns the queue on
		local ax, ay = Spring.GetConfigInt("MaxTextureAtlasSizeX", 0), Spring.GetConfigInt("MaxTextureAtlasSizeY", 0)
		local cube, bump = Spring.GetConfigInt("CubeTexSizeReflection", 0), Spring.GetConfigInt("BumpWaterTexSizeReflection", 0)
		check("projectile atlas capped at 4096", ax == 4096 and ay == 4096, ax .. " x " .. ay)
		check("reflection sizes kept at the profile's", cube == 64 and bump == 128, "cube " .. cube .. ", bumpwater " .. bump)
		-- the same view with and without the cursor, which sits at the centre
		Spring.WarpMouse(vsx / 2, vsy / 2)
		Spring.SetConfigInt("TouchHideCursor", 0, true)
		step, t = 1, 0
	elseif step == 1 and t > 1 then
		shot("pregame-cursor-shown")
		step, t = 51, 0
	elseif step == 51 and t > 1.5 then
		Spring.SetConfigInt("TouchHideCursor", 1, true)
		step, t = 52, 0
	elseif step == 52 and t > 1 then
		shot("pregame-no-cursor")
		step, t = 2, 0
	elseif step == 2 and t > 1.5 then
		take()
		events = {}
		inject("down 5 0.30 0.40")
		step, t = 3, 0
	elseif step == 3 and t > 0.2 then
		inject("move 5 0.32 0.40")
		step, t = 4, 0
	elseif step == 4 and t > 0.2 then
		inject("up 5 0.32 0.40")
		step, t = 5, 0
	elseif step == 5 and t > 0.3 then
		take()
		local d, m, u = events[1], events[2], events[3]
		check("three events for down, move, up", #events == 3 and d.type == "down" and m.type == "move" and u.type == "up", describe(events))
		if d and m and u then
			check("down fields", d.id == 5 and near(d.x, 0.30 * vsx, 2) and near(d.y, 0.40 * vsy, 2) and d.pressure == 1
				and near(d.nx, 0.30, 0.002) and near(d.ny, 0.40, 0.002) and d.t > 0,
				string.format("id %s x %.1f y %.1f p %s nx %.3f ny %.3f t %.2f", d.id, d.x, d.y, d.pressure, d.nx, d.ny, d.t))
			check("move fields", m.id == 5 and near(m.dx, 0.02 * vsx, 2) and near(m.dy, 0, 1) and m.t >= d.t,
				string.format("dx %.1f dy %.1f", m.dx or -1, m.dy or -1))
			check("up fields", u.id == 5 and near(u.x, 0.32 * vsx, 2), string.format("x %.1f", u.x))
			check("a pregame finger is the engine's mouse", d.mouse == true and m.mouse == true, tostring(d.mouse))
		end
		events = {}
		inject("down 6 0.30 0.40")
		inject("cancel 6")
		step, t = 6, 0
	elseif step == 6 and t > 0.3 then
		take()
		check("a cancel gives down then cancel, no up", #events == 2 and events[1].type == "down" and events[2].type == "cancel", describe(events))
		events = {}
		inject("down 7 0.30 0.40")
		inject("down 8 0.40 0.40")
		step, t = 7, 0
	elseif step == 7 and t > 0.2 then
		inject("up 8 0.40 0.40")
		inject("up 7 0.30 0.40")
		step, t = 8, 0
	elseif step == 8 and t > 0.3 then
		take()
		local e = events
		check("a second finger gives the first back: cancel, then a new down", #e == 6
			and e[1].type == "down" and e[1].id == 7 and e[1].mouse
			and e[2].type == "cancel" and e[2].id == 7 and e[2].mouse
			and e[3].type == "down" and e[3].id == 7 and not e[3].mouse
			and e[4].type == "down" and e[4].id == 8 and not e[4].mouse,
			describe(e))
		events = {}
		-- the start position by a tap in the start box
		local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
		sx, sz = x0 + (x1 - x0) * 0.5, z0 + (z1 - z0) * 0.5
		sy = Spring.GetGroundHeight(sx, sz)
		lookAt(sx, sy, sz, 1400)
		step, t = 9, 0
	elseif step == 9 and t > 1.5 then
		local px, py = Spring.WorldToScreenCoords(sx, sy, sz)
		inject(string.format("tap %.4f %.4f", px / vsx, py / vsy))
		step, t = 10, 0
	elseif step == 10 and t > 2 then
		local x, _, z = Spring.GetTeamStartPosition(Spring.GetMyTeamID())
		check("a pregame tap places the start position there", x and near(x, sx, 120) and near(z, sz, 120),
			string.format("at %s, %s for %.0f, %.0f", tostring(x and math.floor(x)), tostring(z and math.floor(z)), sx, sz))
		shot("pregame-start-placed")
		-- BAR's Ready button: gui_pregameui draws it centred at 0.8, 0.76 of the view
		inject("tap 0.8 0.76")
		step, t = 11, 0
	elseif step == 11 and (frame > 0 or t > 12) then
		check("a tap on Ready starts the game", frame > 0, string.format("frame %d after %.1f s", frame, t))
		if frame == 0 then
			Spring.RequestStartPosition(sx, sy, sz, true)
			Spring.SendLuaRulesMsg("ready_to_start_game")
		end
		step, t = 12, 0
	elseif step == 12 and frame > 90 and t > 3 then
		settingsAt = findSettings()
		check("BAR's Settings button found", settingsAt ~= nil)
		if not settingsAt then
			step = 30
			return
		end
		-- the touch widgets answer IsAbove for BAR's panels; here this widget does
		local pos = WG.topbar.GetPosition and WG.topbar.GetPosition()
		aboveRect = pos and { pos[1], pos[2], pos[3], pos[4] } or { settingsAt[3], settingsAt[4], settingsAt[5], settingsAt[6] }
		Spring.SetTouchRegions({ { settingsAt[3] - 4, settingsAt[4] - 4, settingsAt[5] + 4, settingsAt[6] + 4 } })
		take()
		events = {}
		inject(string.format("tap %.4f %.4f", settingsAt[1] / vsx, settingsAt[2] / vsy))
		step, t = 13, 0
	elseif step == 13 and t > 1.5 then
		take()
		local open = WG.options and WG.options.isvisible and WG.options.isvisible()
		check("an owned region keeps the tap from the mouse", not open and events[1] and not events[1].mouse, describe(events))
		Spring.SetTouchRegions({})
		events = {}
		inject(string.format("tap %.4f %.4f", settingsAt[1] / vsx, settingsAt[2] / vsy))
		step, t = 14, 0
	elseif step == 14 and t > 1.5 then
		take()
		local open = WG.options and WG.options.isvisible and WG.options.isvisible()
		check("a tap on BAR's Settings button opens the options window", open == true and events[1] and events[1].mouse, describe(events))
		shot("game-options-open")
		if open then
			WG.options.toggle(false)
		end
		step, t = 15, 0
	elseif step == 15 and t > 1 then
		-- a map tap is not a click: the selection stays
		local com = Spring.GetTeamUnits(Spring.GetMyTeamID())[1]
		Spring.SelectUnitArray({ com })
		lookAt(sx, sy, sz, 1400)
		events = {}
		step, t = 16, 0
	elseif step == 16 and t > 1 then
		local px, py = Spring.WorldToScreenCoords(sx + 300, sy, sz + 300)
		inject(string.format("tap %.4f %.4f", px / vsx, py / vsy))
		step, t = 17, 0
	elseif step == 17 and t > 1.5 then
		take()
		check("a map tap makes no click", Spring.GetSelectedUnitsCount() == 1 and events[1] and not events[1].mouse,
			Spring.GetSelectedUnitsCount() .. " selected; " .. describe(events))
		-- BAR draws its own picture in picture minimap; put the engine's on screen, as
		-- the phone's Minimap user widget does
		Spring.SendCommands("minimap min 0")
		Spring.SendCommands("minimap geometry 40 40 480 360")
		step, t = 171, 0
	elseif step == 171 and t > 1 then
		local mx, my = minimapPoint()
		settingsAt.cam = { camPos() }
		if mx then
			settingsAt.mm = { mx, my }
			inject(string.format("tap %.4f %.4f", mx / vsx, my / vsy))
			step, t = 18, 0
		else
			-- BAR 66fbac2 keeps its picture in picture minimap, a LuaUI widget
			log("no engine minimap on screen, minimap checks skipped")
			step, t = 185, 0
		end
	elseif step == 18 and t > 1.5 then
		local cx, cz = camPos()
		local d = math.sqrt((cx - settingsAt.cam[1]) ^ 2 + (cz - settingsAt.cam[2]) ^ 2)
		check("a minimap tap moves the camera", d > 200, string.format("%.0f elmos", d))
		shot("game-minimap-tap")
		step, t = 185, 0
	elseif step == 185 and t > 0.5 then
		-- a building armed in the engine, as Mobile Build does for BAR's previews
		local com = Spring.GetTeamUnits(Spring.GetMyTeamID())[1]
		Spring.SelectUnitArray({ com })
		lookAt(sx, sy, sz, 1400)
		local solar = UnitDefNames.armsolar or UnitDefNames.corsolar
		local idx = Spring.GetCmdDescIndex(-solar.id)
		check("solar armed in the engine", idx and Spring.SetActiveCommand(idx, 1, true, false, false, false, false, false) ~= false,
			tostring(idx))
		settingsAt.com = com
		-- this widget now says IsAbove everywhere, so a map tap is a candidate click
		aboveAll = true
		step, t = 19, 0
	elseif step == 19 and t > 1 then
		events = {}
		take()
		events = {}
		local px, py = Spring.WorldToScreenCoords(sx + 250, sy, sz + 150)
		inject(string.format("tap %.4f %.4f", px / vsx, py / vsy))
		if settingsAt.mm then
			inject(string.format("tap %.4f %.4f", (settingsAt.mm[1] + 20) / vsx, (settingsAt.mm[2] + 20) / vsy))
		end
		step, t = 20, 0
	elseif step == 20 and t > 2 then
		take()
		local q = Spring.GetUnitCommands(settingsAt.com, 10) or {}
		local _, active = Spring.GetActiveCommand()
		check("with a building armed, a tap over IsAbove that LuaUI does not take places nothing", #q == 0 and events[1] and events[1].mouse,
			#q .. " orders; " .. describe(events))
		check("and the building stays armed", active and active < 0, tostring(active))
		shot("game-armed-map-tap")
		aboveAll = false
		inject(string.format("tap %.4f %.4f", settingsAt[1] / vsx, settingsAt[2] / vsy))
		step, t = 21, 0
	elseif step == 21 and t > 1.5 then
		local q = Spring.GetUnitCommands(settingsAt.com, 10) or {}
		local open = WG.options and WG.options.isvisible and WG.options.isvisible()
		check("a tap on Settings with a building armed reaches BAR and places nothing", open == true and #q == 0, tostring(open) .. ", " .. #q .. " orders")
		shot("game-armed-options")
		if open then
			WG.options.toggle(false)
		end
		Spring.SetActiveCommand(0)
		step, t = 30, 0
	elseif step == 30 and t > 1 then
		chatLines = {}
		inject("bogus")
		-- a line that does reach the console, so the check knows the call-in runs
		log("console marker")
		step, t = 31, 0
	elseif step == 31 and t > 1 then
		local seen = false
		for _, l in ipairs(chatLines) do
			if l:find("touchinject") or l:find("LuaMemPool") then
				seen = true
			end
		end
		local marker = false
		for _, l in ipairs(chatLines) do
			if l:find("console marker") then
				marker = true
			end
		end
		check("touch notes stay out of chat", marker and not seen, #chatLines .. " console lines, marker " .. tostring(marker))
		step = 99
	elseif step == 99 then
		log(string.format("done: %d pass, %d fail", results.pass, results.fail))
		step = 100
		t = 0
	elseif step == 100 and t > 1 then
		Spring.SendCommands("quitforce")
		step = 101
	end
end
