-- Live test of the phone build grid before the game starts (not shipped). A user widget for
-- a BAR Mobile skirmish with StartPosType 2 (choose in game) and one human. In the pregame
-- it picks a start position, checks the grid shows the start unit's options, taps wind on
-- the grid, double taps the ground (park, then place on the parked ghost) with /touchsim, checks
-- BAR's pregame queue took it, screenshots the commander ghost and the queued ghost, readies,
-- and checks the commander got the queue. Logs [pretest] lines, then quits.

function widget:GetInfo()
	return { name = "Mobile Pregame Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local function log(s)
	Spring.Echo("[pretest] " .. s)
end
local function check(name, ok, extra)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log((ok and "PASS " or "FAIL ") .. name .. (extra and ("  (" .. extra .. ")") or ""))
end
local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
end

local CANDIDATES = { { 0.5, 0.5 }, { 0.35, 0.35 }, { 0.65, 0.65 }, { 0.35, 0.65 }, { 0.65, 0.35 } }
local t, step, tries = 0, 0, 0
local sx, sy, sz
local windName
local readyAt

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

local function touch(kind, px, py)
	local vsx, vsy = Spring.GetViewGeometry()
	Spring.SendCommands(string.format("touchsim %s %.4f %.4f", kind, px / vsx, py / vsy))
end

local function queueLen()
	local q = WG["pregame-build"] and WG["pregame-build"].getBuildQueue() or {}
	local n = 0
	for _, it in ipairs(q) do
		if it[1] and it[1] > 0 then
			n = n + 1
		end
	end
	return n
end

function widget:Update(dt)
	t = t + dt
	local myTeam = Spring.GetMyTeamID()
	if step == 0 and t > 6 then
		local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
		tries = tries + 1
		local f = CANDIDATES[tries]
		if not f then
			check("start position accepted", false)
			step = 9
			return
		end
		sx, sz = x0 + (x1 - x0) * f[1], z0 + (z1 - z0) * f[2]
		sy = Spring.GetGroundHeight(sx, sz)
		Spring.RequestStartPosition(sx, sy, sz, false)
		step, t = 1, 5
	elseif step == 1 and t > 7 then
		local x, y, z = Spring.GetTeamStartPosition(myTeam)
		if not x or (x == 0 and z == 0) then
			step = 0
			return
		end
		sx, sy, sz = x, y, z
		lookAt(sx + 120, sy, sz, 900)
		step, t = 2, 0
	elseif step == 2 and t > 2 then
		local mb = WG.mobileBuild
		local st = mb and mb.state()
		check("grid shows in the pregame", st and st.visible, st and tostring(st.visible))
		local start = UnitDefs[Spring.GetTeamRulesParam(myTeam, "startUnit") or -1]
		windName = start and (start.name:find("^cor") and "corwin" or "armwin")
		if windName and Spring.GetTeamRulesParam(myTeam, "unitdef_blocked_" .. UnitDefNames[windName].id) then
			-- BAR blocks wind on a windless map (Red Comet) and the grid dims it: use solar
			check("blocked wind dimmed in the pregame grid", not (st and st.enabled or {})[UnitDefNames[windName].id])
			windName = windName:gsub("win$", "solar")
		end
		local fx, fy
		if mb then
			fx, fy = mb.where("cell", windName)
		end
		if not fx then
			-- wind is on the Economy tab; the grid opens on it for a new builder type
			check("wind cell on the grid", false, windName)
			step = 9
			return
		end
		check("wind cell on the grid", true)
		Spring.SendCommands(string.format("touchsim tap %.4f %.4f", fx, fy))
		step, t = 3, 0
	elseif step == 3 and t > 1.5 then
		local st = WG.mobileBuild.state()
		check("wind armed from the grid", st.armedName == windName, tostring(st.armedName))
		-- 0.24: a tap parks the ghost, a tap on it places it, so a double tap places
		local px, py = WG.mobileBuild.fingerFor(sx + 200, sz)
		touch("doubletap", px, py)
		step, t = 4, 0
	elseif step == 4 and t > 1.5 then
		check("a double tap queues it in BAR's pregame queue", queueLen() == 1, tostring(queueLen()))
		shot("pregame-queue")
		-- the bottom strip shows the pregame queue instead of control groups
		local cells = WG.mobileSelection and WG.mobileSelection.cells() or {}
		local q, groups = 0, 0
		for _, c in ipairs(cells) do
			if c.kind == "queued" then q = q + 1 end
			if c.kind == "group" or c.kind == "store" then groups = groups + 1 end
		end
		check("strip shows the pregame queue, no groups", q == 1 and groups == 0, q .. " queue cells, " .. groups .. " group cells")
		check("rail hidden before the start", not WG.mobileHud or not WG.mobileHud.button("com"))
		-- the same place again: cancels it (BAR's pregame queue does this on a click)
		local px, py = WG.mobileBuild.fingerFor(sx + 200, sz)
		touch("doubletap", px, py)
		step, t = 41, 0
	elseif step == 41 and t > 1.5 then
		check("a double tap on the queued one cancels it", queueLen() == 0, tostring(queueLen()))
		local px, py = WG.mobileBuild.fingerFor(sx + 200, sz)
		touch("doubletap", px, py)
		step, t = 42, 0
	elseif step == 42 and t > 1.5 then
		check("and a double tap queues it again", queueLen() == 1, tostring(queueLen()))
		check("still armed (Queue)", WG.mobileBuild.state().armedName == windName)
		-- Ready, tapped through the touch layer with the building still armed: before 0.22
		-- the armed building took the tap and Ready never got it
		local reg = WG.barMobilePregameUI or {}
		local vsx, vsy = Spring.GetViewGeometry()
		local bx, by, n = 0, 0, 0
		for _, isAbove in pairs(reg) do
			for gx = 0, vsx, 16 do
				for gy = 0, vsy, 16 do
					if isAbove(gx, gy) then
						bx, by, n = bx + gx, by + gy, n + 1
					end
				end
			end
		end
		check("Ready button found through its IsAbove", n > 0, n .. " points")
		if n > 0 then
			readyAt = { bx / n, by / n }
			touch("tap", readyAt[1], readyAt[2])
		end
		step, t = 43, 0
	elseif step == 43 and t > 2 then
		local r = Spring.GetGameRulesParam("player_" .. Spring.GetMyPlayerID() .. "_readyState")
		check("a touch on Ready with a building armed readies", r ~= nil and r ~= 0 and r ~= 4 or Spring.GetGameFrame() > 0,
			"ready state " .. tostring(r) .. ", frame " .. Spring.GetGameFrame())
		check("the building stayed queued", queueLen() == 1 or Spring.GetGameFrame() > 0)
		shot("pregame-ready")
		step, t = 5, 0
	elseif step == 5 and (Spring.GetGameFrame() > 0 or t > 10) then
		check("the Ready tap alone starts the game", Spring.GetGameFrame() > 0, string.format("frame %d after %.1f s", Spring.GetGameFrame(), t))
		if Spring.GetGameFrame() == 0 then
			log("not started by the Ready tap: readying directly")
			Spring.RequestStartPosition(sx, sy, sz, true)
			Spring.SendLuaRulesMsg("ready_to_start_game")
		end
		step = 6
	elseif step == 6 and Spring.GetGameFrame() > 90 then
		local com = Spring.GetTeamUnits(myTeam)[1]
		local n = com and #(Spring.GetUnitCommands(com, 20) or {}) or 0
		check("commander got the pregame queue", n >= 1, tostring(n))
		local st = WG.mobileBuild.state()
		check("grid closes with nothing selected", not st.visible or #Spring.GetSelectedUnits() > 0)
		shot("game-start")
		step, t = 7, 0
	elseif (step == 7 and t > 2) or step == 9 then
		log(string.format("result %d pass %d fail", results.pass, results.fail))
		Spring.SendCommands("quitforce")
		step = 10
	end
end
