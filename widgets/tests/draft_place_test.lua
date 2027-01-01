-- Live test: placing the commander by touch before the game starts, in every start mode
-- (not shipped). A user widget for a skirmish with StartPosType 2, on either touch path:
-- the Touch overlay (game widgets, fingers through Touch Input's /touchsim) or user widgets
-- on plain BAR (fingers through the engine's /touchinject, BAR_TOUCH_INJECT=1). The start
-- script picks the mode: draft_mode random, skill, captain or fair, or disabled for plain
-- boxes (macos/scripts/ui-test/draft.txt, DRAFT=).
--
-- One tap at once, before BAR's draft has given the player a turn, on a point of the box
-- where the commander can stand; then it waits: Mobile Start has to place it when the turn
-- comes, with no second tap. Then a tap just outside the box, which has to land on the
-- nearest point inside. It logs BAR's draft messages and Mobile Start's banner line
-- (WG.mobileStart), readies and checks the game starts. Lines start "[drafttest]" with
-- PASS or FAIL; then it quits.

function widget:GetInfo()
	return { name = "Draft Place Test", desc = "", author = "kiddersmxj", layer = 0, enabled = true }
end

-- run-user.sh turns the engine's touch to mouse on (the user widget path); run-one.sh
-- runs the Touch overlay, whose Touch Input takes /touchsim
local userPath = Spring.GetConfigInt("TouchToMouse", 0) == 1
local FINGER = userPath and "touchinject" or "touchsim"
local draftMode = Spring.GetModOptions().draft_mode or "random"

local results = { pass = 0, fail = 0 }
local function log(fmt, ...)
	Spring.Echo("[drafttest] " .. string.format(fmt, ...))
end
local function check(name, ok, detail)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log("%s %s%s", ok and "PASS" or "FAIL", name, detail and ("  (" .. tostring(detail) .. ")") or "")
end

local t, total, step, taps = 0, 0, 0, 0
local spot, edge
local lines = {}
local turnSeen = false

local function myBox()
	local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(Spring.GetMyAllyTeamID())
	return x0, z0, x1, z1
end

-- a point BAR's spawn gadget should take: the start unit's footprint test passes and no
-- blocking feature lies under it (LuaUI's TestMoveOrder answers false everywhere, so the
-- gadget's move test cannot be asked here)
local function standable(udid, x, z)
	local y = Spring.GetGroundHeight(x, z)
	if Spring.TestBuildOrder(udid, x, y, z, "s") == 0 then
		return false
	end
	local h = UnitDefs[udid].xsize * Game.squareSize / 2 + 16
	for _, f in ipairs(Spring.GetFeaturesInRectangle(x - h, z - h, x + h, z + h) or {}) do
		if Spring.GetFeatureBlocking(f) then
			return false
		end
	end
	return true
end

local function startUnit()
	return Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "startUnit") or UnitDefNames.armcom.id
end

local function findSpot(fx, fz)
	local udid = startUnit()
	local x0, z0, x1, z1 = myBox()
	local cx, cz = x0 + (x1 - x0) * fx, z0 + (z1 - z0) * fz
	for ring = 0, 10 do
		for _, f in ipairs({ { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 } }) do
			local x = cx + f[1] * ring * 48
			local z = cz + f[2] * ring * 48
			if x > x0 + 96 and x < x1 - 96 and z > z0 + 96 and z < z1 - 96 and standable(udid, x, z) then
				return x, z
			end
		end
	end
	return cx, cz
end

-- a finger on the ground point (x, z): the camera over it now, the tap 0.4 s later
-- (once the camera has moved), where the point is on screen then
local pending
local function tapAt(x, z)
	Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0)
	pending = { x, z, total + 0.4 }
	taps = taps + 1
end

local function sendPending()
	if not pending or total < pending[3] then
		return
	end
	local x, z = pending[1], pending[2]
	pending = nil
	local sx, sy = Spring.WorldToScreenCoords(x, Spring.GetGroundHeight(x, z), z)
	local vsx, vsy = Spring.GetViewGeometry()
	Spring.SendCommands(string.format("%s tap %.4f %.4f", FINGER, sx / vsx, sy / vsy))
	local _, pos = Spring.TraceScreenRay(sx, sy, true)
	log("tap %d at %.1f s on %d %d (screen %d %d, ray %s)", taps, total, x, z, sx, sy,
		pos and string.format("%d %d", pos[1], pos[3]) or "none")
end

local function startPos()
	local x, _, z = Spring.GetTeamStartPosition(Spring.GetMyTeamID())
	if x and x > 0 and z and z > 0 then
		return x, z
	end
end

function widget:RecvLuaMsg(msg)
	if msg:sub(1, 10) == "DraftOrder" then
		log("draft message at %.1f s: %s", total, msg)
		if msg:find("^DraftOrderPlayerTurn") then
			turnSeen = true
		end
	end
end

local kitBanner -- the first segment of the kit's banner while Mobile Start had a line
local function noteLine()
	local ms = WG.mobileStart
	local s = ms and ms.line() or nil
	local kit = WG.barMobileUI
	local segs = s and kit and kit.currentBanner and kit.currentBanner()
	if segs and segs[1] and s:sub(1, #segs[1][1]) == segs[1][1] then
		kitBanner = segs[1][1]
	end
	if s and lines[#lines] ~= s then
		lines[#lines + 1] = s
		log("banner at %.1f s: %s", total, s)
		if #lines <= 3 then
			log("shot banner-%d", #lines)
			Spring.SendCommands("screenshot png")
		end
	end
end

function widget:Update(dt)
	t, total = t + dt, total + dt
	noteLine()
	sendPending()
	if step == 0 and t > 1 then
		log("path %s, draft_mode %s, startPosType %d", userPath and "user widgets" or "Touch overlay",
			tostring(draftMode), Game.startPosType)
		check("start positions chosen in game", Game.startPosType == 2)
		check("Mobile Start running", WG.mobileStart ~= nil)
		local x0, z0, x1, z1 = myBox()
		spot = { findSpot(0.5, 0.5) }
		log("box x %d..%d z %d..%d, spot %d %d, draft turn given yet: %s", x0, x1, z0, z1, spot[1], spot[2], tostring(turnSeen))
		tapAt(spot[1], spot[2])
		step, t = 1, 0
	elseif step == 1 then
		local x, z = startPos()
		if x then
			check("commander placed from one early tap", taps == 1, string.format("%d %d after %d taps, %.1f s", x, z, taps, total))
			check("placed where the finger was", math.abs(x - spot[1]) < 64 and math.abs(z - spot[2]) < 64,
				string.format("%d %d for %d %d", x, z, spot[1], spot[2]))
			check("banner said what to do before", #lines > 0, table.concat(lines, " / "))
			check("the HUD's banner carries it", kitBanner ~= nil, tostring(kitBanner))
			step, t = 2, 0
		elseif t > 25 and taps < 3 then
			tapAt(spot[1], spot[2])
			t = 0
		elseif t > 25 then
			check("commander placed by a tap", false, string.format("%d taps, %.1f s", taps, total))
			local y = Spring.GetGroundHeight(spot[1], spot[2])
			Spring.RequestStartPosition(spot[1], y, spot[2], false)
			step, t = 2, 0
		end
	elseif step == 2 and t > 1.5 then
		check("banner gone once placed", WG.mobileStart and WG.mobileStart.line() == nil,
			WG.mobileStart and tostring(WG.mobileStart.line()))
		-- a finger just outside the box, past the side that faces the map's middle
		local x0, z0, x1, z1 = myBox()
		local ex = (x0 + x1) / 2 < Game.mapSizeX / 2 and (x1 + 120) or (x0 - 120)
		local ez = select(2, findSpot(0.5, 0.3))
		edge = { ex, ez }
		tapAt(ex, ez)
		step, t = 3, 0
	elseif step == 3 and t > 4 then
		local x0, z0, x1, z1 = myBox()
		local x, z = startPos()
		local inside = x and x > x0 and x < x1 and z > z0 and z < z1
		check("a tap just outside the box lands inside, near it", inside and math.abs(x - edge[1]) < 700
			and math.abs(z - edge[2]) < 700, x and string.format("%d %d for %d %d", x, z, edge[1], edge[2]) or "none")
		step, t = 4, 0
	elseif step == 4 and t > 1 then
		Spring.SendLuaRulesMsg("ready_to_start_game")
		step, t = 5, 0
	elseif step == 5 and (Spring.GetGameFrame() > 30 or t > 20) then
		check("the game started", Spring.GetGameFrame() > 0, "frame " .. Spring.GetGameFrame())
		step = 9
	elseif step == 9 then
		log("result %d pass %d fail", results.pass, results.fail)
		Spring.SendCommands("quitforce")
		step = 10
	end
end
