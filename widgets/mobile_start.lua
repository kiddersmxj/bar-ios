-- BAR Mobile's start position help, before the game starts (StartPosType 2).
--
-- BAR places the commander where a click lands (map_startbox, Spring.RequestStartPosition)
-- and its spawn gadget refuses the point, without a word, when it is outside the player's
-- box, where the commander cannot stand or walk (a slope, water, a feature under it), too
-- close to an ally's start, or, in BAR's draft modes (random, captain, skill, fair), before
-- the player's turn or before the whole team has loaded. On a desktop the player clicks
-- again; on a phone a finger is coarse, the turn can come and go in 8 s, and nothing says
-- why the tap did nothing. So this widget:
--
--   * keeps the last map tap BAR's start box widget took (same tests as its MousePress,
--     seen just before it in layer order), moved to the nearest point the spawn gadget
--     takes as far as LuaUI can tell (inside the box, a footprint that fits, clear of
--     allies' starts);
--   * asks for that point with Spring.RequestStartPosition, the call BAR's start box
--     widget makes on a click, when BAR's own request did not take: 0.6 s after the tap, on
--     every change of the draft turn and every RETRY s, until the start position is there,
--     RETRIES requests have gone, the player readied and locked, or the game starts. A tap
--     before the turn is placed when the turn comes;
--   * says whose turn it is and what to do in the banner under the top bar (BAR's own
--     draft list is drawn only with two or more humans on a side, and small on a phone),
--     using BAR's draft strings where it has them. The line goes once the commander stands.
--
-- The draft state comes from the messages BAR's draft gadget sends to every LuaUI
-- (DraftOrderAllyTeamJoined, DraftOrderPlayersOrder, DraftOrderPlayerTurn), read the way
-- BAR's draft widget reads them. Nothing here is synced: only BAR's own start position
-- request goes to the host. Runs as a game widget (Touch overlay) and as a user widget.
--
-- WG.mobileStart.line() -> the banner text (segments joined with "  "), or nil
-- WG.mobileStart.wanted() -> x, z of the tap being placed, or nil

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Start",
		desc = "Places the commander where a tap asked, when the turn allows; says whose turn it is",
		author = "kiddersmxj",
		date = "2027-01-01",
		license = "GNU GPL, v2 or later",
		layer = 999999, -- just before BAR's start box widget (1000000), so it sees the same clicks
		enabled = true,
	}
end

-- the phone panel kit, shared through WG with Mobile HUD, which draws the banner (included
-- directly as Mobile HUD does: through pcall the include runs outside this widget's
-- environment and makes a kit of its own, whose banner nobody draws)
local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local RETRY = 2 -- seconds between requests while the tap waits
local RETRIES = 30
local NEAR_BOX = 512 -- a tap this close outside the box goes to its edge; farther is ignored
local EDGE = 24 -- keep this far inside the box (the gadget refuses within 1 elmo of the edge)
local SNAP_MAX = 512 -- how far to look for a standable point
local TOO_CLOSE = 350 -- BAR's spawn gadget: tooCloseToSpawn
local CONE = 90 -- BAR's start box widget drags an allied AI's cone within 75 elmos
local PLACED = 24 -- the engine rounds start positions

local spGetGameFrame = Spring.GetGameFrame
local spGetTeamStartPosition = Spring.GetTeamStartPosition
local spGetGroundHeight = Spring.GetGroundHeight

local myPlayerID = Spring.GetMyPlayerID()
local myTeamID = Spring.GetMyTeamID()
local myAllyTeamID = Spring.GetMyAllyTeamID()
local draftMode = Spring.GetModOptions().draft_mode
if draftMode == "disabled" then
	draftMode = nil
end

local clock = 0
local want -- { x, z, t, tries, lastTry, snapped }
local draft = { joined = false, order = nil, index = nil, changed = false }
local aiPlacing = false -- BAR's player list put this player into placing an AI's start
local line -- the banner segments now, or nil
local noticeUntil -- a tap too far from the box: say so until then

local function I18N(key, args, fallback)
	local ok, s = pcall(BAR and BAR.I18N or Spring.I18N, key, args)
	if ok and type(s) == "string" and s ~= "" and s ~= key then
		return s
	end
	return fallback
end

local function playerName(pid)
	if WG.playernames and WG.playernames.getPlayername then
		local ok, n = pcall(WG.playernames.getPlayername, pid)
		if ok and n then
			return n
		end
	end
	return Spring.GetPlayerInfo(pid, false) or "?"
end

local function startPos()
	local x, _, z = spGetTeamStartPosition(myTeamID)
	if x and x > 0 and z and z > 0 then
		return x, z
	end
end

local function box()
	local x0, z0, x1, z1 = Spring.GetAllyTeamStartBox(myAllyTeamID)
	if not x0 or x0 >= x1 or z0 >= z1 then
		return 0, 0, Game.mapSizeX, Game.mapSizeZ
	end
	return x0, z0, x1, z1
end

local function startUnit()
	return Spring.GetTeamRulesParam(myTeamID, "startUnit")
end

-- the spawn gadget's test (game_initial_spawn, isFootingUntraversable and
-- validateSpawnPosition), as far as LuaUI can ask it: the gadget tries the start unit's
-- moves from the point, and Spring.TestMoveOrder answers false everywhere in LuaUI, so the
-- footprint test (TestBuildOrder: slope, water, what stands there) and the blocking
-- features under it stand in. A point the gadget still refuses goes on the rejected list
-- (Update), and the next nearest is tried.
local rejected = {}

local function takes(udid, x, z)
	local x0, z0, x1, z1 = box()
	if x < x0 + EDGE or x > x1 - EDGE or z < z0 + EDGE or z > z1 - EDGE then
		return false
	end
	for _, r in ipairs(rejected) do
		if (x - r[1]) ^ 2 + (z - r[2]) ^ 2 < 64 ^ 2 then
			return false
		end
	end
	local ud = udid and UnitDefs[udid]
	if ud and not ud.canFly then
		local y = spGetGroundHeight(x, z)
		if Spring.TestBuildOrder(udid, x, y, z, "s") == 0 then
			return false
		end
		local h = ud.xsize * Game.squareSize / 2
		for _, f in ipairs(Spring.GetFeaturesInRectangle(x - h, z - h, x + h, z + h) or {}) do
			if Spring.GetFeatureBlocking(f) then
				return false
			end
		end
	end
	for _, teamID in ipairs(Spring.GetTeamList(myAllyTeamID) or {}) do
		if teamID ~= myTeamID then
			local sx, _, sz = spGetTeamStartPosition(teamID)
			if sx and sx > 0 and sz > 0 and (x - sx) ^ 2 + (z - sz) ^ 2 <= TOO_CLOSE ^ 2 then
				return false
			end
		end
	end
	return true
end

-- the nearest point to (x, z) that passes, or the point itself (moved into the box) when
-- none near does, for the gadget to judge; nil for a tap far outside the box
local function snap(x, z)
	local x0, z0, x1, z1 = box()
	local cx = math.min(math.max(x, x0 + EDGE), x1 - EDGE)
	local cz = math.min(math.max(z, z0 + EDGE), z1 - EDGE)
	if (cx - x) ^ 2 + (cz - z) ^ 2 > NEAR_BOX ^ 2 then
		return nil
	end
	local udid = startUnit()
	if takes(udid, cx, cz) then
		return cx, cz
	end
	for r = 32, SNAP_MAX, 32 do
		local n = math.max(8, math.floor(r / 16))
		for i = 0, n - 1 do
			local a = i / n * 2 * math.pi
			local px, pz = cx + r * math.cos(a), cz + r * math.sin(a)
			if takes(udid, px, pz) then
				return px, pz
			end
		end
	end
	return cx, cz
end

-- draft: may this player place now? nil when the draft state is not known
local function canPlace()
	if not draftMode then
		return true
	end
	if not draft.joined then
		return false
	end
	if draftMode == "fair" then
		return true
	end
	if not (draft.order and draft.index) then
		return nil
	end
	for i, pid in ipairs(draft.order) do
		if pid == myPlayerID then
			return i <= draft.index
		end
	end
	return true -- not in the order: the gadget lets such a team place at any time
end

local function request(x, z)
	want.tries = want.tries + 1
	want.lastTry = clock
	Spring.RequestStartPosition(x, spGetGroundHeight(x, z), z, false)
end

local function active()
	return spGetGameFrame() == 0 and not Spring.GetSpectatingState()
end

--------------------------------------------------------------------------------
-- BAR's start box widget's click, seen first (it sits at layer 1000000)

local function nearAlliedAI(x, z)
	local getPos = WG.map_startbox and WG.map_startbox.GetEffectiveStartPosition
	for _, teamID in ipairs(Spring.GetTeamList(myAllyTeamID) or {}) do
		local _, _, _, isAI = Spring.GetTeamInfo(teamID, false)
		if isAI then
			local sx, sz
			if getPos then
				local ok, a, _, c = pcall(getPos, teamID)
				if ok then
					sx, sz = a, c
				end
			end
			if not sx then
				local a, _, c = spGetTeamStartPosition(teamID)
				sx, sz = a, c
			end
			if sx and sx > 0 and (x - sx) ^ 2 + (z - sz) ^ 2 <= CONE ^ 2 then
				return true
			end
		end
	end
	return false
end

function widget:MousePress(mx, my, button)
	if button ~= 1 or not active() or aiPlacing then
		return false
	end
	-- BAR's start box widget places nothing while a pregame building is armed
	local sel = WG["pregame-unit-selected"]
	if sel and sel > 0 then
		return false
	end
	local kind, pos = Spring.TraceScreenRay(mx, my, true)
	if kind ~= "ground" or not pos then
		return false
	end
	if nearAlliedAI(pos[1], pos[3]) then
		return false -- BAR drags that AI's start instead
	end
	rejected = {}
	local sx, sz = snap(pos[1], pos[3])
	if not sx then
		want = nil
		noticeUntil = clock + 3
		return false
	end
	noticeUntil = nil
	local snapped = math.abs(sx - pos[1]) > 1 or math.abs(sz - pos[3]) > 1
	want = { x = sx, z = sz, tapX = pos[1], tapZ = pos[3], tries = 0, sure = 0,
		lastTry = snapped and -99 or clock }
	if snapped then
		Spring.Echo(string.format("Mobile Start: tap at %d %d moved to %d %d, inside the box where the commander can stand",
			pos[1], pos[3], sx, sz))
	end
	return false -- BAR's start box widget still gets the click and makes its own request
end

--------------------------------------------------------------------------------
-- BAR's draft gadget's messages (as gui_pregameui_draft reads them)

function widget:RecvLuaMsg(msg, playerID)
	if msg:sub(1, 16) == "aiPlacementMode:" then
		if playerID == myPlayerID then
			aiPlacing = true
		end
		return
	elseif msg:sub(1, 18) == "aiPlacementCancel:" or msg:sub(1, 20) == "aiPlacementComplete:" then
		if playerID == myPlayerID then
			aiPlacing = false
		end
		return
	end
	if msg:sub(1, 10) ~= "DraftOrder" then
		return
	end
	local words = {}
	for w in msg:gmatch("%S+") do
		words[#words + 1] = w
	end
	local about = tonumber(words[2] or "")
	if words[1] == "DraftOrderAllyTeamJoined" and about == myAllyTeamID then
		draft.joined = true
	elseif words[1] == "DraftOrderPlayersOrder" and about == myAllyTeamID then
		draft.order = {}
		for i = 3, #words do
			draft.order[#draft.order + 1] = tonumber(words[i])
		end
	elseif words[1] == "DraftOrderPlayerTurn" and about == myAllyTeamID then
		draft.index = tonumber(words[3] or "")
	else
		return
	end
	draft.changed = true
end

--------------------------------------------------------------------------------
-- the banner line

local function lineNow(placed)
	local gold = ui and ui.color.gold or { 1, 0.85, 0.3, 1 }
	local white = ui and ui.color.white or { 1, 1, 1, 1 }
	if noticeUntil and clock < noticeUntil then
		return { { "Tap inside your start box", ui and ui.color.stop or { 1, 0.3, 0.3, 1 } } }
	end
	if placed then
		return nil
	end
	local place = I18N("ui.draftOrderMod.placeYourCom", nil, "Place your commander")
	if draftMode and not draft.joined then
		local s = { { I18N("ui.draftOrderMod.waitingForTeamToLoad", nil, "Waiting for team to load"), gold } }
		if want then
			s[#s + 1] = { "your spot is kept", white }
		end
		return s
	end
	if draftMode and draftMode ~= "fair" and draft.order and draft.index then
		local mine
		for i, pid in ipairs(draft.order) do
			if pid == myPlayerID then
				mine = i
			end
		end
		if mine and mine > draft.index then
			local current = draft.order[draft.index]
			local s = {}
			if current then
				s[1] = { I18N("ui.draftOrderMod.waitingFor", { name = playerName(current) }, "Waiting for " .. playerName(current)), gold }
			else
				s[1] = { I18N("ui.draftOrderMod.waitingForTurn", nil, "Waiting for turn"), gold }
			end
			s[#s + 1] = { want and "your spot is kept" or string.format("you place %s", mine - draft.index == 1 and "next" or ("in " .. (mine - draft.index) .. " turns")), white }
			return s
		end
		if mine and mine == draft.index and #draft.order > 1 then
			return { { "Your turn", gold }, { place, white } }
		end
	end
	return { { place, gold } }
end

local function setLine(segs)
	line = segs
	if not ui then
		return
	end
	if segs then
		ui.setBanner("start", segs, 20)
	else
		ui.clearBanner("start")
	end
end

--------------------------------------------------------------------------------

local tick = 0
function widget:Update(dt)
	clock = clock + dt
	tick = tick + dt
	if tick < 0.1 then
		return
	end
	tick = 0
	if not active() then
		setLine(nil)
		widgetHandler:RemoveWidget()
		return
	end
	local px, pz = startPos()
	if want then
		local locked = Spring.GetGameRulesParam("player_" .. myPlayerID .. "_lockState") == 1
		if px and (px - want.x) ^ 2 + (pz - want.z) ^ 2 <= PLACED ^ 2 then
			want = nil -- there
		elseif locked or want.tries >= RETRIES then
			want = nil
		else
			local ok = canPlace()
			if ok == true and want.sure >= 2 and #rejected < 8 then
				-- asked twice while the turn allowed it, and the gadget still refused: the
				-- ground there (a slope the footprint test passed); try the next nearest
				rejected[#rejected + 1] = { want.x, want.z }
				local nx, nz = snap(want.tapX, want.tapZ)
				if nx then
					want.x, want.z, want.sure, want.lastTry = nx, nz, 0, -99
				end
			end
			local due = clock - want.lastTry >= (want.tries == 0 and 0.6 or RETRY)
			if ok ~= false and (due or (draft.changed and clock - want.lastTry >= 0.3)) then
				if ok == true then
					want.sure = want.sure + 1
				end
				request(want.x, want.z)
			end
		end
	end
	draft.changed = false
	setLine(lineNow(px ~= nil))
end

function widget:Initialize()
	if Game.startPosType ~= 2 or not active() then
		widgetHandler:RemoveWidget()
		return
	end
	WG.mobileStart = {
		line = function()
			if not line then
				return nil
			end
			local parts = {}
			for _, s in ipairs(line) do
				parts[#parts + 1] = s[1]
			end
			return table.concat(parts, "  ")
		end,
		wanted = function()
			if want then
				return want.x, want.z
			end
		end,
	}
end

function widget:Shutdown()
	if ui then
		ui.clearBanner("start")
	end
	WG.mobileStart = nil
end
