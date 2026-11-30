-- Live test of the start position ghosts (not shipped). A user widget for a BAR Mobile
-- skirmish with StartPosType 2 (choose in game) and one human. In the pregame it picks a
-- start position in the player's box, zooms in on it and screenshots the commander ghost,
-- then queues a building of a type nothing has drawn yet and screenshots its ghost. It
-- then readies, and in the game queues two more new types on the commander and arms a
-- fourth under the cursor, with a screenshot of each. Logs [pgtest] lines, then quits.
-- With ModelsToGPUOnFirstDraw these models are not on the GPU until first drawn
-- (Recoil mem-0016, mem-0017). Docs: docs/graphics.md, Pregame ghosts.

function widget:GetInfo()
	return { name = "Pregame Ghost Test", desc = "", author = "test", layer = 0, enabled = true }
end

local t = 0
local step = 0
local sx, sy, sz
local startDefID, commanderID
local picks = {}
local tries = 0
local CANDIDATES = { { 0.5, 0.5 }, { 0.35, 0.35 }, { 0.65, 0.65 }, { 0.35, 0.65 }, { 0.65, 0.35 }, { 0.5, 0.25 }, { 0.25, 0.5 }, { 0.75, 0.5 }, { 0.5, 0.75 } }

local function log(s)
	Spring.Echo("[pgtest] " .. s)
end

local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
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

-- Buildings the start unit can make, in its build list order, skipping ones without a model
local function newBuildings()
	local out = {}
	for _, id in ipairs(UnitDefs[startDefID].buildOptions or {}) do
		local ud = UnitDefs[id]
		if ud and ud.isBuilding and not ud.name:find("mex") then
			out[#out + 1] = id
		end
	end
	return out
end

local function buildPos(defID, x, z)
	local y = Spring.GetGroundHeight(x, z)
	local bx, by, bz = Spring.Pos2BuildPos(defID, x, y, z, 0)
	return bx, by, bz
end

function widget:Update(dt)
	t = t + dt
	local frame = Spring.GetGameFrame()
	local myTeam = Spring.GetMyTeamID()

	if step == 0 and t > 6 then
		-- try points across the box until the game accepts one (cliffs and the map's own
		-- start box polygon refuse some)
		local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
		tries = tries + 1
		local f = CANDIDATES[tries]
		if not f then
			log("FAIL no start position accepted")
			step = 4
			return
		end
		sx, sz = x0 + (x1 - x0) * f[1], z0 + (z1 - z0) * f[2]
		sy = Spring.GetGroundHeight(sx, sz)
		startDefID = Spring.GetTeamRulesParam(myTeam, "startUnit")
		log(string.format("try %d: box %d %d %d %d point %d %d startUnit %s", tries, x0, z0, x1, z1, sx, sz,
			tostring(startDefID and UnitDefs[startDefID].name)))
		Spring.RequestStartPosition(sx, sy, sz, false)
		step = 1
		t = 5
	elseif step == 1 and t > 7 then
		local x, y, z = Spring.GetTeamStartPosition(myTeam)
		if not x or (x == 0 and z == 0) then
			step = 0
			return
		end
		log(string.format("start position %.0f %.0f %.0f", x, y, z))
		sx, sy, sz = x, y, z
		lookAt(sx + 80, sy, sz + 40, 700)
		step = 10
		t = 0
	elseif step == 10 and t > 5 then
		shot("pregame-commander")
		step = 2
		t = 12
	elseif step == 2 and t > 13 then
		picks = newBuildings()
		local d = picks[1]
		if d and WG["pregame-build"] then
			local bx, by, bz = buildPos(d, sx + 160, sz)
			local d2 = picks[2] or d
			local cx, cy, cz = buildPos(d2, sx + 160, sz + 160)
			WG["pregame-build"].setBuildQueue({ { d, bx, by, bz, 0 }, { d2, cx, cy, cz, 0 } })
			log("pregame queue " .. UnitDefs[d].name .. ", " .. UnitDefs[d2].name)
		else
			log("FAIL no pregame build api")
		end
		step = 3
	elseif step == 3 and t > 18 then
		shot("pregame-queue")
		step = 4
	elseif step == 4 and t > 19 then
		Spring.RequestStartPosition(sx, sy, sz, true)
		Spring.SendLuaRulesMsg("ready_to_start_game")
		log("ready")
		step = 5
	elseif step == 5 and frame > 30 then
		commanderID = Spring.GetTeamUnits(myTeam)[1]
		log("game started, commander " .. tostring(commanderID))
		if commanderID then
			Spring.SelectUnitArray({ commanderID })
			local d3 = picks[3]
			if d3 then
				local bx, by, bz = buildPos(d3, sx - 160, sz + 160)
				Spring.GiveOrderToUnit(commanderID, -d3, { bx, by, bz, 0 }, { "shift" })
				log("in game queue " .. UnitDefs[d3].name)
			end
		end
		step = 6
		t = 0
	elseif step == 6 and t > 3 then
		shot("ingame-queue")
		local d4 = picks[4]
		if d4 then
			local cmdIndex = Spring.GetCmdDescIndex(-d4)
			if cmdIndex then
				Spring.SetActiveCommand(cmdIndex)
			end
			local px, py = Spring.WorldToScreenCoords(sx - 160, sy, sz - 120)
			Spring.WarpMouse(px, py)
			log("armed " .. UnitDefs[d4].name .. " at screen " .. math.floor(px) .. " " .. math.floor(py))
		end
		step = 7
		t = 0
	elseif step == 7 and t > 3 then
		shot("ingame-placement")
		step = 8
		t = 0
	elseif step == 8 and t > 2 then
		log("done")
		Spring.SendCommands("quitforce")
		step = 9
	end
end
