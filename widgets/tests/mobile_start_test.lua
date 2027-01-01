-- Off-engine test of Mobile Start (widgets/mobile_start.lua): BAR's draft messages for a
-- side of three humans, where this player places third, drive the banner line, and a tap
-- made before the turn is asked for only once the turn comes; a tap just outside the box
-- goes to its edge; a tap far outside is refused with a note; with the draft off a tap
-- that BAR's own request already placed sends nothing more.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/mobile_start_test.lua

local failures, passes = 0, 0
-- check(name, got) wants true; check(name, got, want) wants `want`, nil included
local function check(name, got, ...)
	local want = true
	if select("#", ...) > 0 then
		want = ...
	end
	if got == want then
		passes = passes + 1
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

-- box x 0..1000, z 0..4000 on a 4000 x 4000 map; players 0 (me), 1, 2 on ally team 0
local function load(draftMode)
	local S = {
		requests = {},
		startPos = { 0, 0, 0 },
		frame = 0,
		ray = { 500, 0, 2000 },
		banner = nil,
	}
	-- the kit's banner, as Mobile HUD would draw it
	S.kit = {
		color = { gold = "gold", white = "white", stop = "red" },
		setBanner = function(owner, segs)
			if owner == "start" then
				S.banner = segs
			end
		end,
		clearBanner = function(owner)
			if owner == "start" then
				S.banner = nil
			end
		end,
	}
	local Spring = {
		GetGameFrame = function() return S.frame end,
		GetSpectatingState = function() return false end,
		GetMyPlayerID = function() return 0 end,
		GetMyTeamID = function() return 0 end,
		GetMyAllyTeamID = function() return 0 end,
		GetModOptions = function() return { draft_mode = draftMode } end,
		GetTeamStartPosition = function(team)
			if team == 0 then
				return S.startPos[1], S.startPos[2], S.startPos[3]
			end
			return -1, -1, -1
		end,
		GetGroundHeight = function() return 0 end,
		GetAllyTeamStartBox = function() return 0, 0, 1000, 4000 end,
		GetTeamRulesParam = function() return 1 end,
		GetGameRulesParam = function() return nil end,
		TestBuildOrder = function() return 2 end,
		GetFeaturesInRectangle = function() return {} end,
		GetTeamList = function() return { 0, 1, 2 } end,
		GetTeamInfo = function(t) return t, 0, false, false, "arm", 0 end,
		GetPlayerInfo = function(pid) return ({ [0] = "me", [1] = "Ada", [2] = "Bo" })[pid] end,
		TraceScreenRay = function() return "ground", S.ray end,
		RequestStartPosition = function(x, y, z)
			S.requests[#S.requests + 1] = { x, z }
		end,
		Echo = function() end,
	}
	local env = setmetatable({
		widget = {},
		widgetHandler = { RemoveWidget = function() S.removed = true end },
		WG = {},
		Spring = Spring,
		Game = { startPosType = 2, mapSizeX = 4000, mapSizeZ = 4000, squareSize = 8 },
		UnitDefs = { [1] = { xsize = 4, canFly = false, moveDef = { id = 1 } } },
		VFS = { Include = function() return S.kit end },
		LUAUI_DIRNAME = "LuaUI/",
	}, { __index = _G })
	local chunk = assert(loadfile("widgets/mobile_start.lua"))
	setfenv(chunk, env)
	chunk()
	env.widget:Initialize()
	S.w, S.WG = env.widget, env.WG
	S.step = function(secs)
		for _ = 1, math.floor(secs / 0.1 + 0.5) do
			S.w:Update(0.1)
		end
	end
	S.line = function() return S.WG.mobileStart and S.WG.mobileStart.line() end
	return S
end

-- random draft, three humans, I place third
do
	local S = load("random")
	S.step(0.2)
	check("before the team loads: waiting line", S.line(), "Waiting for team to load")
	S.w:MousePress(100, 100, 1)
	S.step(1)
	check("a tap while the team loads asks for nothing", #S.requests, 0)
	check("and says the spot is kept", S.line(), "Waiting for team to load  your spot is kept")
	S.w:RecvLuaMsg("DraftOrderAllyTeamJoined 0", 0)
	S.w:RecvLuaMsg("DraftOrderPlayersOrder 0 1 2 0", 0)
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 1", 0)
	S.step(0.5)
	check("first player's turn: whose turn it is", S.line(), "Waiting for Ada  your spot is kept")
	check("in the banner, gold", S.banner and S.banner[1][2], "gold")
	check("still nothing asked", #S.requests, 0)
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 2", 0)
	S.step(0.5)
	check("second player's turn", S.line(), "Waiting for Bo  your spot is kept")
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 3", 0)
	S.step(0.5)
	check("my turn: the kept tap is asked for at once", #S.requests, 1)
	check("at the tapped point", S.requests[1] and S.requests[1][1] == 500 and S.requests[1][2] == 2000)
	S.startPos = { 500, 0, 2000 }
	S.step(0.3)
	check("placed: the line goes", S.line(), nil)
	check("and the banner with it", S.banner, nil)
	S.step(5)
	check("and nothing more is asked", #S.requests, 1)
end

-- a side still waiting, no tap yet
do
	local S = load("skill")
	S.w:RecvLuaMsg("DraftOrderAllyTeamJoined 0", 0)
	S.w:RecvLuaMsg("DraftOrderPlayersOrder 0 1 0 2", 0)
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 1", 0)
	S.step(0.3)
	check("skill draft, placing next", S.line(), "Waiting for Ada  you place next")
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 2", 0)
	S.step(0.3)
	check("my turn with others on the side", S.line(), "Your turn  Place your commander")
	S.w:RecvLuaMsg("DraftOrderPlayerTurn 0 5", 1)
	S.step(0.3)
	check("turn passed, not placed: place line", S.line(), "Place your commander")
end

-- no draft: BAR's own request placed it; a tap outside the box
do
	local S = load("disabled")
	S.step(0.2)
	check("no draft: place line", S.line(), "Place your commander")
	S.w:MousePress(100, 100, 1)
	S.startPos = { 500, 0, 2000 } -- BAR's start box widget's own request took
	S.step(2)
	check("BAR's request took: nothing more asked", #S.requests, 0)
	S.ray = { 1200, 0, 1000 }
	S.w:MousePress(100, 100, 1)
	S.step(0.3)
	check("a tap 200 elmos past the box edge goes to the edge", S.requests[1] and S.requests[1][1] == 976 and S.requests[1][2] == 1000)
	S.ray = { 3000, 0, 1000 }
	S.w:MousePress(100, 100, 1)
	S.step(0.3)
	check("a tap far outside asks for nothing", #S.requests, 1)
	check("and says so", S.line(), "Tap inside your start box")
	S.frame = 1
	S.step(0.2)
	check("gone once the game starts", S.removed, true)
end

print(string.format("%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
