-- Offline skirmish pregame test (docs/offline.md, Pregame). Not part of BAR Mobile.
-- ios/App/scripts/offline-run.sh copies it into the write dir with PROBE=<this file>.
-- In the pregame it points the camera at the middle of the player's start box, so a
-- tap at the middle of the screen lands there, and waits for a start position from a
-- real touch (the app's -BarTestTaps). With none after WAIT s it taps through
-- /touchsim instead, which takes the same route through Touch Input. Then it finds
-- BAR's Ready button through its IsAbove, logs where it is, and waits for a touch on
-- it the same way. Plain BAR has no BAR Mobile pregame UI to search, so there it sends
-- BAR's own ready (ready_to_start_game) instead. Once the game runs it checks both commanders stand in their own
-- boxes (BARb's seen through /globallos), logs [offpre] lines and quits.

function widget:GetInfo()
	return { name = "Offline Pregame Test", desc = "", author = "kiddersmxj", layer = 0, enabled = true }
end

local WAIT = 25
local results = { pass = 0, fail = 0 }
local function log(s)
	Spring.Echo("[offpre] " .. s)
end
local function check(name, ok, extra)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log((ok and "PASS " or "FAIL ") .. name .. (extra and ("  (" .. extra .. ")") or ""))
end

local step, t = 0, 0
local box, readyAt
local placedBy, readiedBy = "nothing", "nothing"

local function myBox()
	local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
	return { x0, z0, x1, z1 }
end

local function inBox(b, x, z)
	return x and z and x >= b[1] and x <= b[3] and z >= b[2] and z <= b[4]
end

local function placed()
	local x, _, z = Spring.GetTeamStartPosition(Spring.GetMyTeamID())
	return x and x > 0 and z > 0 and inBox(box, x, z), x, z
end

local function readyState()
	return Spring.GetGameRulesParam("player_" .. Spring.GetMyPlayerID() .. "_readyState")
end

local function lookAtBox()
	local cx, cz = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
	Spring.SetCameraTarget(cx, Spring.GetGroundHeight(cx, cz), cz, 0)
end

local function findReady()
	local vsx, vsy = Spring.GetViewGeometry()
	local bx, by, n = 0, 0, 0
	for _, isAbove in pairs(WG.barMobilePregameUI or {}) do
		for gx = 0, vsx, 8 do
			for gy = 0, vsy, 8 do
				if isAbove(gx, gy) then
					bx, by, n = bx + gx, by + gy, n + 1
				end
			end
		end
	end
	if n == 0 then return nil end
	return { bx / n / vsx, by / n / vsy }
end

function widget:Update(dt)
	t = t + dt
	local frame = Spring.GetGameFrame()
	if step == 0 and t > 2 then
		box = myBox()
		log(string.format("startPosType %d, my box x %d..%d z %d..%d, map %d x %d", Game.startPosType,
			box[1], box[3], box[2], box[4], Game.mapSizeX, Game.mapSizeZ))
		check("start positions chosen in game", Game.startPosType == 2)
		check("my box is part of the map", box[3] - box[1] < Game.mapSizeX or box[4] - box[2] < Game.mapSizeZ)
		lookAtBox()
		log("camera on my box: a tap at the middle of the screen places the commander")
		step, t = 1, 0
	elseif step == 1 then
		local ok, x, z = placed()
		if ok then
			placedBy = placedBy == "touchsim" and "touchsim" or "a real touch"
			check("start position placed in my box by " .. placedBy, true, string.format("%d %d", x, z))
			step, t = 2, 0
		elseif t > WAIT and placedBy == "nothing" then
			log("no start position from a real touch: tapping through /touchsim")
			lookAtBox()
			placedBy = "touchsim"
			Spring.SendCommands("touchsim tap 0.5 0.5")
		elseif t > WAIT + 15 then
			check("start position placed in my box", false)
			step = 9
		elseif placedBy == "nothing" then
			lookAtBox()
		end
	elseif step == 2 and t > 2 and not WG.barMobilePregameUI then
		-- Plain BAR: no BAR Mobile pregame UI to find a button in. Send BAR's own ready,
		-- as its Ready button does.
		log("no BAR Mobile pregame UI (plain BAR): sending ready_to_start_game")
		Spring.SendLuaRulesMsg("ready_to_start_game")
		readiedBy = "ready_to_start_game"
		step, t = 3, 0
	elseif step == 2 and t > 2 then
		readyAt = findReady()
		check("Ready button shown", readyAt ~= nil)
		if not readyAt then
			step = 9
			return
		end
		local vsx, vsy = Spring.GetViewGeometry()
		log(string.format("Ready at %.4f %.4f of the view (from the top: %.4f), view %d x %d",
			readyAt[1], readyAt[2], 1 - readyAt[2], vsx, vsy))
		step, t = 3, 0
	elseif step == 3 then
		local r = readyState()
		if frame > 0 or r == 1 or r == 2 then
			if readiedBy == "nothing" then readiedBy = "a real touch" end
			check("readied by " .. readiedBy, true, "ready state " .. tostring(r) .. ", frame " .. frame)
			step, t = 4, 0
		elseif t > WAIT and readiedBy == "nothing" then
			log("no Ready from a real touch: tapping through /touchsim")
			readiedBy = "touchsim"
			Spring.SendCommands(string.format("touchsim tap %.4f %.4f", readyAt[1], readyAt[2]))
		elseif t > WAIT + 15 then
			check("readied", false, "ready state " .. tostring(r))
			step = 9
		end
	elseif step == 4 then
		if frame > 60 then
			check("the game started after Ready", true, string.format("frame %d, %.1f s after Ready", frame, t))
			-- to see BARb's commander (cheats are allowed with one player; the test quits after)
			Spring.SendCommands("cheat 1", "globallos")
			step, t = 5, 0
		elseif t > 20 then
			check("the game started after Ready", false, "frame " .. frame)
			step = 9
		end
	elseif step == 5 and t > 3 then
		for _, teamID in ipairs(Spring.GetTeamList()) do
			if teamID ~= Spring.GetGaiaTeamID() then
				local _, _, _, isAI, _, ally = Spring.GetTeamInfo(teamID, false)
				local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(ally)
				local b = { x0, z0, x1, z1 }
				-- BARb's commander is seen through /globallos (step 4)
				local x, z
				for _, u in ipairs(Spring.GetAllUnits()) do
					if Spring.GetUnitTeam(u) == teamID then
						x, _, z = Spring.GetUnitPosition(u)
						break
					end
				end
				local what = "commander"
				check(string.format("team %d%s %s in its box", teamID, isAI and " (BARb)" or "", what),
					inBox(b, x, z) and x > 0,
					x and string.format("%d %d, box x %d..%d z %d..%d", x, z, x0, x1, z0, z1) or "none")
			end
		end
		step = 9
	elseif step == 9 then
		log(string.format("result %d pass %d fail", results.pass, results.fail))
		Spring.SendCommands("quitforce")
		step = 10
	end
end
