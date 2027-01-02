-- BAR Mobile's HUD frame for a phone held in landscape (design v2, docs/touch.md).
--
-- Draws with the BAR Mobile UI kit (Include/bar_mobile_ui.lua) and owns:
--   * The top bar: BAR's slanted resource bar look, hanging from the top edge. Metal and
--     energy (stored over a bar, storage, income green, spend red), wind, game speed
--     (games against AI only), Chat (BAR's chat line and the keyboard, with the unread
--     count) and Menu.
--   * The minimap, top left in the safe area (BAR's Minimap widget, given a frame).
--   * The rail under the minimap: Commander, Idle builders (count, gold alert), Army,
--     Factories. Tap and hold as in the design's rail table.
--   * The banner: one line under the top bar; any widget sets it through the kit.
--   * The game menu: speed row (against AI), Resume, Players, Chat, Settings, Resign,
--     Leave. Resign and Leave ask once more. No explanation lines (decided 2026-11-30).
--   * Chat and the player list folded; the menu's Chat and Players open them.
--   * Typing: the top bar's Chat opens BAR's own chat line as the Return key does on a PC
--     (Spring.TouchKey, or an emulated key on the game widget path). While the line is
--     open the iOS keyboard shows (Spring.TouchKeyboard) and the block reads Cancel,
--     which closes the line as Escape does. Return on the keyboard sends.
--   * The cursor hidden, the engine's clock, speed and fps readouts off.
--   * TouchNotchMask 1 (island left) or 2 (right) draws the iPhone 15's island, rounded
--     corners and home indicator over everything, for desktop tests.
--
-- BAR's Top Bar, Top Bar Buttons, Idle Builders and unit Info panel are replaced (BAR's
-- `replaces`): this frame and the selection strip do their jobs. TouchHUD 0 turns all of
-- it off.
--
-- As a BAR user widget (official rooms; docs/touch.md)
-- there is no real handler and no widget switching: BAR's AdvPlayersList and its clock
-- line are replaced at load by Mobile Players (mobile_players.lua), which folds and opens
-- itself from playersOpen here, and BAR's Minimap is left to whatever runs it. As a game
-- widget (the Touch overlay, the own server game) the player list folds by switching BAR's
-- widgets, as before. TouchDirect 1 takes the user widget way from a game widget too.

local widget = widget ---@type Widget

-- BAR's sandbox gives a user widget a `debug` with only traceback and getinfo
-- (luaui/barwidgets.lua at 2e6272b); a game widget has the whole library.
local USER_PATH = rawget(debug, "getlocal") == nil or Spring.GetConfigInt("TouchDirect", 0) == 1

function widget:GetInfo()
	return {
		name = "Mobile HUD",
		desc = "Phone frame: BAR style top bar, minimap, rail of commander, idle builders, army, factories, game menu",
		author = "kiddersmxj",
		date = "2026-11-30",
		license = "GNU GPL, v2 or later",
		layer = -1999997, -- input before BAR's panels
		enabled = true,
		-- the real widget handler: folding the player list switches widgets (game widget only)
		handler = not USER_PATH,
		replaces = { "Top Bar", "Top Bar Buttons", "Idle Builders", "Info" },
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")
local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")

local spGetConfigInt = Spring.GetConfigInt
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetTeamResources = Spring.GetTeamResources
local spGetMyTeamID = Spring.GetMyTeamID
local floor, max, min = math.floor, math.max, math.min

local PLAYER_WIDGETS = { "AdvPlayersList", "AdvPlayersList Game Info" }

local CURSORS = {
	"cursornormal", "uiresizev", "uiresizeh", "uiresized1", "uiresized2", "uimove",
	"cursorareaattack", "cursorattack", "cursorbuildbad", "cursorbuildgood",
	"cursorcapture", "cursorcentroid", "cursorwait", "cursortime", "cursorunload",
	"cursordwatch", "cursordgun", "cursorfight", "cursorgather", "cursordefend",
	"cursorpickup", "cursorrepair", "cursorrevive", "cursorrestore", "cursormove",
	"cursorpatrol", "cursorreclamate", "cursorselfd", "cursornumber",
	"cursorsettarget", "cursorupgmex", "cursorareamex",
}
local BLANK_CURSOR = "mobileblank" -- anims/mobileblank_0.png in the archive

local IMG = {
	metal = "LuaUI/Images/metal.png",
	energy = "LuaUI/Images/energy.png",
	wind = "LuaUI/Images/wind-blades.png",
	pause = "LuaUI/Images/music/pause.png",
	play = "LuaUI/Images/music/play.png",
	chat = "LuaUI/Images/advplayerslist/chat.dds",
}

local DEFAULTS_VERSION = 2

local enabled = spGetConfigInt("TouchHUD", 1) == 1
local hideCursor = spGetConfigInt("TouchHideCursor", 1) == 1

local vsx, vsy = Spring.GetViewGeometry()
local appliedVersion = 0

local playersOpen = false
local closePlayers = false -- a map tap asked to fold the player list (closed in Update)
local chatOpen = false
local unread = 0
local buildOpen = false
local started = false
local cursorCheckAt = 0
local cursorSince = 0 -- when the twice a second checks began
local readoutsOffAt

local function now()
	return ui.now()
end

--------------------------------------------------------------------------------
-- the game: who we play against

local vsAI = false
local aiName
local function readGame()
	local humans = 0
	for _, pid in ipairs(Spring.GetPlayerList() or {}) do
		local _, _, spec = Spring.GetPlayerInfo(pid, false)
		if not spec then
			humans = humans + 1
		end
	end
	aiName = nil
	for _, tid in ipairs(Spring.GetTeamList() or {}) do
		local _, _, _, isAI = Spring.GetTeamInfo(tid, false)
		if isAI then
			local _, name, _, shortName = Spring.GetAIInfo(tid)
			aiName = aiName or shortName or name
		end
	end
	-- pause and speed only against AI with one person playing (design: Top bar)
	vsAI = aiName ~= nil and humans <= 1
end

--------------------------------------------------------------------------------
-- player list and chat (folded; the menu opens them)

local function setPlayers(open)
	playersOpen = open
	readoutsOffAt = now() + 0.2
	-- user widget: Mobile Players reads playersOpen each frame
	if not USER_PATH then
		for _, name in ipairs(PLAYER_WIDGETS) do
			if open then
				widgetHandler:EnableWidget(name)
			else
				widgetHandler:DisableWidget(name)
			end
		end
	end
	if WG.music and WG.music.SetShowGui then
		WG.music.SetShowGui(open)
	end
end

-- BAR Mobile 0.29: the open player list (and the clock line and music bar standing on
-- it) is where a tap keeps it open; a tap anywhere else on the map closes it, as a map
-- tap closes the group panel (docs/touch.md)
local function onPlayerList(x, y)
	local api = WG.advplayerlist_api
	local p = api and api.GetPosition and api.GetPosition()
	if not p or not p[1] or p[1] <= p[3] then
		return false
	end
	local top, left, bottom, right = p[1], p[2], p[3], p[4]
	return x >= left and x <= right and y >= bottom and y <= top + ui.pt(48)
end

local function setChat(open)
	chatOpen = open
	if open then
		unread = 0
	end
	if WG.chat and WG.chat.setHide then
		WG.chat.setHide(not open)
	end
end

-- Typing in chat (docs/touch.md, Chat). BAR's chat line opens on the Return key and
-- closes on Escape. Spring.TouchKey (Recoil touch-v2-0002) presses them on either path;
-- a game widget without it emulates them. No way to press them: no Chat block.
-- Spring.TouchKeyboard shows the phone's keyboard while BAR's line is open.
local spTouchKey = Spring.TouchKey
local spTouchKeyboard = Spring.TouchKeyboard
local keyboardShown = false
local emulateKeyPress = rawget(debug, "emulateKeyPress")
local emulateKeyRelease = rawget(debug, "emulateKeyRelease")
local SDL12_KEYS = { ["return"] = 13, escape = 27 }

local function canType()
	return (spTouchKey or (emulateKeyPress and emulateKeyRelease)) and WG.chat and WG.chat.isInputActive
		and true or false
end

local function pressKey(name)
	if spTouchKey then
		return spTouchKey(name) and true or false
	elseif emulateKeyPress and emulateKeyRelease then
		emulateKeyPress(SDL12_KEYS[name])
		emulateKeyRelease(SDL12_KEYS[name])
		return true
	end
	return false
end

local function chatInputActive()
	return WG.chat ~= nil and WG.chat.isInputActive ~= nil and WG.chat.isInputActive() and true or false
end

-- Opens BAR's chat line (and the log with it), or closes the open line unsent.
local function toggleChatInput()
	if not canType() then
		return false
	end
	if chatInputActive() then
		return pressKey("escape")
	end
	setChat(true)
	return pressKey("return")
end

-- The keyboard follows BAR's chat line, however it was opened or closed.
local function syncKeyboard(shutdown)
	local want = not shutdown and chatInputActive()
	if want ~= keyboardShown and spTouchKeyboard then
		spTouchKeyboard(want)
	end
	keyboardShown = want
end

local COUNTED = { [1] = true, [2] = true, [3] = true }
local function chatProcessor(_, lineType, _, _, text)
	if not chatOpen and COUNTED[lineType] then
		unread = unread + 1
	end
	return text
end

--------------------------------------------------------------------------------
-- unit kinds for the rail

local isCommander, isBuilder, isFactory, isArmy = {}, {}, {}, {}
for udid, ud in pairs(UnitDefs) do
	local cp = ud.customParams or {}
	if cp.iscommander then
		isCommander[udid] = true
	elseif ud.isFactory then
		isFactory[udid] = true
	elseif ud.canMove and ud.buildOptions and #ud.buildOptions > 0 and not ud.isFactory then
		isBuilder[udid] = true
	elseif ud.canMove and ud.weapons and #ud.weapons > 0 and not ud.isBuilding then
		isArmy[udid] = true
	end
end
local canBuild = {}
for udid, ud in pairs(UnitDefs) do
	if ud.buildOptions and #ud.buildOptions > 0 then
		canBuild[udid] = true
	end
end

local own = { com = {}, builder = {}, factory = {}, army = {} }
local myTeam = spGetMyTeamID()

local function kindOf(udid)
	if isCommander[udid] then
		return "com"
	elseif isBuilder[udid] then
		return "builder"
	elseif isFactory[udid] then
		return "factory"
	elseif isArmy[udid] then
		return "army"
	end
end

local function track(uid, udid, team)
	if team ~= myTeam then
		return
	end
	local k = kindOf(udid)
	if k then
		own[k][uid] = udid
	end
end

local function untrack(uid)
	for _, set in pairs(own) do
		set[uid] = nil
	end
end

local function rescan()
	myTeam = spGetMyTeamID()
	own = { com = {}, builder = {}, factory = {}, army = {} }
	for _, uid in ipairs(Spring.GetTeamUnits(myTeam) or {}) do
		track(uid, spGetUnitDefID(uid), myTeam)
	end
end

local function finished(uid)
	local _, _, _, _, bp = Spring.GetUnitHealth(uid)
	return bp == nil or bp >= 1
end

-- idle builders, the commander included (BAR's Idle Builders counts it too)
local idle = {}
local idleCount = 0
local idleAlertUntil = 0
local idleBannerAt = -100
local idleCursor = 0

-- A builder counts as idle once it has had no orders for 1.5 s, and never in the first
-- 5 s of the game: BAR hands the commander its pregame queue a few frames after the
-- start, and 0.21 announced "1 builder idle" in that gap (build 2208).
local idleSince = {}
local IDLE_AFTER = 1.5

local function refreshIdle()
	local list = {}
	local t = now()
	local early = Spring.GetGameFrame() < 150
	for _, set in ipairs({ own.com, own.builder }) do
		for uid in pairs(set) do
			local n = Spring.GetUnitCommandCount and Spring.GetUnitCommandCount(uid) or #(Spring.GetUnitCommands(uid, 1) or {})
			if finished(uid) and n == 0 and not early then
				idleSince[uid] = idleSince[uid] or t
				if t - idleSince[uid] >= IDLE_AFTER then
					list[#list + 1] = uid
				end
			else
				idleSince[uid] = nil
			end
		end
	end
	table.sort(list)
	local before = idleCount
	idle, idleCount = list, #list
	if idleCount > before then
		idleAlertUntil = now() + 4
		-- 0.25: no idle banner line; the idle tray's gold glow and haptic (Mobile
		-- Selection) replace it (docs/touch.md)
	end
end

local function commonest(set)
	local n, best, bestN = {}, nil, 0
	local total = 0
	for uid, udid in pairs(set) do
		if finished(uid) then
			total = total + 1
			n[udid] = (n[udid] or 0) + 1
			if n[udid] > bestN then
				best, bestN = udid, n[udid]
			end
		end
	end
	return best, total
end

local function centreOn(uids)
	local sx, sz, c = 0, 0, 0
	for _, uid in ipairs(uids) do
		local x, _, z = spGetUnitPosition(uid)
		if x then
			sx, sz, c = sx + x, sz + z, c + 1
		end
	end
	if c > 0 then
		local x, z = sx / c, sz / c
		Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0.3)
	end
end

local function keys(set)
	local out = {}
	for uid in pairs(set) do
		if finished(uid) then
			out[#out + 1] = uid
		end
	end
	table.sort(out)
	return out
end

local function selectUnits(uids, centre)
	Spring.SelectUnitArray(uids)
	if centre then
		centreOn(uids)
	end
end

local cycle = { factory = 0 }

local function sameSelection(uids)
	local sel = spGetSelectedUnits()
	if #sel ~= #uids then
		return false
	end
	local s = {}
	for _, u in ipairs(sel) do
		s[u] = true
	end
	for _, u in ipairs(uids) do
		if not s[u] then
			return false
		end
	end
	return true
end

local railActions = {
	com = {
		tap = function()
			local uids = keys(own.com)
			if #uids > 0 then
				selectUnits({ uids[1] }, true)
			end
		end,
	},
	idle = {
		tap = function()
			if idleCount == 0 then
				return
			end
			idleCursor = idleCursor % idleCount + 1
			selectUnits({ idle[idleCursor] }, true)
			buildOpen = true
		end,
		hold = function()
			if idleCount > 0 then
				selectUnits(idle, false)
			end
		end,
	},
	army = {
		tap = function()
			local uids = keys(own.army)
			if #uids == 0 then
				return
			end
			if sameSelection(uids) then
				centreOn(uids)
			else
				selectUnits(uids, false)
			end
		end,
	},
	factory = {
		tap = function()
			local uids = keys(own.factory)
			if #uids == 0 then
				return
			end
			cycle.factory = cycle.factory % #uids + 1
			selectUnits({ uids[cycle.factory] }, true)
		end,
		hold = function()
			local uids = keys(own.factory)
			if #uids > 0 then
				selectUnits(uids, false)
			end
		end,
	},
}

--------------------------------------------------------------------------------
-- layout, in pixels from the design's points

local L = {} -- topbar blocks, minimap, rail cells, banner, menu
local railShown = "" -- which rail cells are laid out (refreshRail)
local info -- the top bar info panel: { block = "metal" | "energy" | "wind", untilT }
local infoLayout, infoStepAt, applyStep -- the info panel's geometry and its step rows (0.29)
local infoPressed -- the step cell a finger is on
local menu -- nil when closed, else { page = "main" | "leave" | "resign" | "settings" }

local function layout()
	vsx, vsy = Spring.GetViewGeometry()
	local s = ui.safe()
	local pt = ui.pt
	L = {}

	-- top bar: 27 pt, blocks from the right edge of the safe area leftwards
	local h = pt(27)
	local gap = pt(3)
	local right = vsx - s.right
	local widths = { { "menu", 62 }, { "chat", 62 }, { "speed", 62 }, { "wind", 55 }, { "energy", 155 }, { "metal", 155 } }
	local x1 = right
	L.blocks = {}
	for _, b in ipairs(widths) do
		if (b[1] ~= "speed" or vsAI) and (b[1] ~= "chat" or canType()) then
			local w = pt(b[2])
			L.blocks[b[1]] = { x1 - w, vsy - h, x1, vsy }
			x1 = x1 - w - gap
		end
	end
	L.topbar = { x1 + gap, vsy - h, right, vsy }

	-- minimap: hangs from the top at 5 pt in from the safe edge, 128 x 82 pt at most
	-- the minimap hangs from the top, where the rounded corner reaches 55 pt in; the rail
	-- under it passes the island's band (up to 50 pt in), so 56 pt clears both (was 64)
	local mmL = s.left > 0 and math.max(s.edge or 0, s.left - pt(3)) or 0
	local maxW, maxH = pt(128), pt(82)
	local ratio = Game.mapX / Game.mapY
	local mw, mh = maxW, floor(maxW / ratio)
	if mh > maxH then
		mh, mw = maxH, floor(maxH * ratio)
	end
	local pad = pt(3)
	L.minimapFrame = { mmL, vsy - mh - pad * 2, mmL + mw + pad * 2, vsy }
	L.minimap = { mmL + pad, vsy - mh - pad, mmL + pad + mw, vsy - pad }

	-- rail: up to 4 cells under the minimap, only those with something to select
	-- (refreshRail, below)
	local cell, cg = ui.cell(), ui.gap()
	local rx = mmL
	local top = L.minimapFrame[2] - pt(6)
	L.railSlots = {}
	local rp = pt(3)
	for i = 1, 4 do
		local y1 = top - rp - (i - 1) * (cell + cg)
		L.railSlots[i] = { rx + rp, y1 - cell, rx + rp + cell, y1 }
	end
	L.railTop, L.railPad, L.railX = top, rp, rx
	L.rail, L.railPanel = {}, nil
	railShown = ""

	-- banner: centred under the top bar, 20 pt tall
	L.bannerY1 = vsy - h - pt(3)
	L.bannerY0 = L.bannerY1 - pt(20)

	ui.anchor("topbar", L.topbar)
	ui.anchor("minimap", L.minimapFrame)
	ui.anchor("rail", { rx, L.railSlots[4][2] - rp, rx + cell + rp * 2, top })
	ui.anchor("banner", { L.topbar[1], L.bannerY0, L.topbar[3], L.bannerY1 })
end

-- The rail (Commander, Idle builders, Army, Factories under the minimap) is gone from
-- BAR Mobile 0.22: players could not tell what it was, its slots showed units
-- they did not have, and the idle slot repeated the commander's picture. Shortcuts, idle
-- builders and control groups are to be redone the BAR way (docs/roadmap.md). Its
-- actions stay for the HUD's API; nothing draws or takes touches.
local RAIL = false
local function refreshRail()
	if not RAIL or not L.railSlots then
		L.rail, L.railPanel = {}, nil
		return
	end
	local names = {}
	if next(own.com) and select(2, commonest(own.com)) > 0 then
		names[#names + 1] = "com"
	end
	if idleCount > 0 then
		names[#names + 1] = "idle"
	end
	if select(2, commonest(own.army)) > 0 then
		names[#names + 1] = "army"
	end
	if select(2, commonest(own.factory)) > 0 then
		names[#names + 1] = "factory"
	end
	local key = table.concat(names, ",") .. ":" .. L.railTop
	if key == railShown then
		return
	end
	railShown = key
	L.rail = {}
	for i, n in ipairs(names) do
		local r = L.railSlots[i]
		L.rail[i] = { r[1], r[2], r[3], r[4], name = n }
	end
	if #names > 0 then
		L.railPanel = { L.railX, L.rail[#names][2] - L.railPad, L.railSlots[1][3] + L.railPad, L.railTop }
	else
		L.railPanel = nil
	end
end

--------------------------------------------------------------------------------
-- minimap: BAR's Minimap widget in our frame

local placedFrame
local function placeMinimap()
	local mm = WG.minimap
	if not (mm and mm.setExternalFrame) then
		return
	end
	local r = L.minimap
	local sig = table.concat(r, ",")
	if placedFrame == sig then
		return
	end
	placedFrame = sig
	mm.setExternalFrame(r[1], r[2], r[3], r[4], vsy - L.minimapFrame[2])
end

--------------------------------------------------------------------------------
-- game menu

local SPEEDS = { 0.5, 1, 2, 3 }

local function menuEntries()
	if menu.page == "leave" then
		return "Leave the game?", nil, { { id = "leaveYes", label = "Leave", danger = true }, { id = "back", label = "Back" } }
	elseif menu.page == "resign" then
		return "Resign and watch?", nil, { { id = "resignYes", label = "Resign", danger = true }, { id = "back", label = "Back" } }
	elseif menu.page == "gestures" then
		return "Gestures", nil, { { id = "resethints", label = "Show hints again" }, { id = "back", label = "Back" } }
	elseif menu.page == "settings" then
		local cell52 = ui.cellPoints() == 52
		return "Settings", nil, {
			{ id = "cellsize", label = cell52 and "Cells 52 pt" or "Cells 44 pt", lights = { count = 2, on = cell52 and 2 or 1, colors = { { 0.1, 1, 0.1 }, { 0.1, 1, 0.1 } } } },
			{ id = "haptics", label = "Haptics", lights = { count = 2, on = spGetConfigInt("TouchHaptics", 1) == 1 and 2 or 1 } },
			{ id = "rotate", label = "Rotation", lights = { count = 2, on = spGetConfigInt("TouchCameraRotate", 1) == 1 and 2 or 1 } },
			{ id = "options", label = "Game settings" },
			{ id = "back", label = "Back" },
		}
	end
	local spec = Spring.GetSpectatingState()
	local items = {
		{ id = "resume", label = "Resume" },
		{ id = "players", label = "Players", lit = playersOpen },
		{ id = "chat", label = unread > 0 and ("Chat " .. unread) or "Chat", lit = chatOpen },
		{ id = "settings", label = "Settings" },
		{ id = "gestures", label = "Gestures" },
		{ id = "resign", label = "Resign", danger = true, dim = spec or Spring.GetGameFrame() == 0 },
		{ id = "leave", label = "Leave", danger = true },
	}
	return nil, vsAI, items
end

local function menuLayout()
	local pt = ui.pt
	local title, speedRow, items = menuEntries()
	local w = pt(380)
	local pad = pt(20)
	local titleH = pt(34)
	local bh = pt(48)
	local gap = pt(6)
	local cols = 3
	local rows = math.ceil(#items / cols)
	local speedH = speedRow and (pt(40) + pt(14)) or 0
	-- the Gestures page: four rows, each a real cell and two words (0.25)
	local gestH = menu.page == "gestures" and (4 * pt(38) + pt(6)) or 0
	local h = pad + titleH + speedH + gestH + rows * bh + (rows - 1) * gap + pad
	local s = ui.safe()
	local cx = (s.left + vsx - s.right) / 2
	local cy = (s.bottom + vsy) / 2 - pt(6)
	local x0, y0 = floor(cx - w / 2), floor(cy - h / 2)
	local out = { panel = { x0, y0, x0 + w, y0 + h }, titleY = y0 + h - pad - titleH / 2, title = title, cells = {} }
	local top = y0 + h - pad - titleH
	local iw = w - pad * 2
	if gestH > 0 then
		out.gestures = { x0 = x0 + pad, x1 = x0 + w - pad, top = top, row = pt(38) }
		top = top - gestH
	end
	if speedRow then
		local n = #SPEEDS + 1
		local sg = pt(6)
		local sw = (iw - sg * (n - 1)) / n
		for i = 1, n do
			local bx = x0 + pad + (i - 1) * (sw + sg)
			out.cells[#out.cells + 1] = { floor(bx), top - pt(40), floor(bx + sw), top, item = { id = "speed", speed = i == 1 and 0 or SPEEDS[i - 1] } }
		end
		top = top - speedH
	end
	local bw = (iw - gap * (cols - 1)) / cols
	if #items == 2 then
		bw = (iw - gap) / 2
		cols = 2
	end
	for i, item in ipairs(items) do
		local c = (i - 1) % cols
		local r = floor((i - 1) / cols)
		local bx = x0 + pad + c * (bw + gap)
		local by1 = top - r * (bh + gap)
		out.cells[#out.cells + 1] = { floor(bx), by1 - bh, floor(bx + bw), by1, item = item }
	end
	return out
end

local function openMenu()
	menu = { page = "main", changedAt = now() }
	ui.sound("click")
end

local function closeMenu()
	menu = nil
end

local function setSpeed(sp)
	local _, _, paused = Spring.GetGameSpeed()
	if sp == 0 then
		Spring.SendCommands("pause " .. (paused and "0" or "1"))
		return
	end
	Spring.SendCommands("setminspeed " .. sp, "setmaxspeed " .. sp)
	if paused then
		Spring.SendCommands("pause 0")
	end
end

local function menuAction(item)
	ui.sound("click")
	local id = item.id
	if id == "speed" then
		setSpeed(item.speed)
	elseif id == "resume" then
		closeMenu()
	elseif id == "players" then
		setPlayers(not playersOpen)
		closeMenu()
	elseif id == "chat" then
		setChat(not chatOpen)
		closeMenu()
	elseif id == "settings" then
		menu.page = "settings"
	elseif id == "resign" then
		if not item.dim then
			menu.page = "resign"
		end
	elseif id == "leave" then
		menu.page = "leave"
	elseif id == "gestures" then
		menu.page = "gestures"
	elseif id == "resethints" then
		if WG.mobileGroups and WG.mobileGroups.resetHints then
			WG.mobileGroups.resetHints()
		end
		closeMenu()
	elseif id == "back" then
		menu.page = "main"
	elseif id == "resignYes" then
		closeMenu()
		Spring.SendCommands("spectator")
	elseif id == "leaveYes" then
		closeMenu()
		Spring.Echo("[BAR Mobile] leaving the game")
		Spring.SendCommands("QuitForce")
	elseif id == "cellsize" then
		Spring.SetConfigInt("TouchCellSize", ui.cellPoints() == 52 and 44 or 52)
		layout()
	elseif id == "haptics" then
		Spring.SetConfigInt("TouchHaptics", spGetConfigInt("TouchHaptics", 1) == 1 and 0 or 1)
	elseif id == "rotate" then
		Spring.SetConfigInt("TouchCameraRotate", spGetConfigInt("TouchCameraRotate", 1) == 1 and 0 or 1)
	elseif id == "options" then
		closeMenu()
		if WG.options and WG.options.toggle then
			WG.options.toggle(true)
		end
	end
end

local function cellAt(cells, x, y)
	for _, c in ipairs(cells) do
		if x >= c[1] and x <= c[3] and y >= c[2] and y <= c[4] then
			return c
		end
	end
end

--------------------------------------------------------------------------------
-- panels in the registry

local menuPressed -- the menu cell under the finger
local railPressed
local topPressed

local function registerPanels()
	ui.registerPanel({
		name = "hud.topbar",
		z = 10,
		rect = function()
			return L.topbar
		end,
		press = function(x, y)
			for name, r in pairs(L.blocks) do
				if x >= r[1] and x <= r[3] then
					topPressed = name
				end
			end
		end,
		tap = function(x)
			local hit
			for name, r in pairs(L.blocks) do
				if x >= r[1] and x <= r[3] then
					hit = name
				end
			end
			if hit == "menu" then
				info = nil
				openMenu()
			elseif hit == "chat" then
				info = nil
				ui.sound("click")
				toggleChatInput()
			elseif hit == "metal" or hit == "energy" or hit == "wind" then
				ui.sound("click")
				if info and info.block == hit then
					info = nil
				else
					info = { block = hit, untilT = now() + 8 }
				end
			elseif hit == "speed" then
				ui.sound("click")
				setSpeed(0)
			end
		end,
		release = function()
			topPressed = nil
		end,
	})
	ui.registerPanel({
		name = "hud.rail",
		z = 10,
		rect = function()
			return L.railPanel
		end,
		press = function(x, y)
			local c = cellAt(L.rail, x, y)
			railPressed = c and c.name
		end,
		tap = function(x, y)
			local c = cellAt(L.rail, x, y)
			if c and railActions[c.name].tap then
				ui.sound("click")
				railActions[c.name].tap()
			end
		end,
		hold = function(x, y)
			local c = cellAt(L.rail, x, y)
			if c and railActions[c.name].hold then
				ui.sound("click")
				railActions[c.name].hold()
			end
		end,
		release = function()
			railPressed = nil
		end,
	})
	-- the metal and energy panel's share and conversion steps (BAR Mobile 0.29): a tap on
	-- a 44 pt step sets it, a drag along the row moves step by step
	ui.registerPanel({
		name = "hud.info",
		z = 10,
		rect = function()
			local g = info and infoLayout()
			return g and g.rect or nil
		end,
		press = function(x, y)
			if info then
				info.untilT = now() + 8
			end
			infoPressed = infoStepAt(x, y)
		end,
		tap = function(x, y)
			local c = infoStepAt(x, y)
			if c then
				ui.sound("click")
				applyStep(c)
			end
		end,
		drag = function(phase, x, y)
			if phase == "cancel" then
				return
			end
			local c = infoStepAt(x, y, true)
			if c and not (infoPressed and infoPressed.kind == c.kind and infoPressed.value == c.value) then
				infoPressed = c
				applyStep(c)
				ui.haptic("light")
			end
		end,
		release = function()
			infoPressed = nil
		end,
	})
	ui.registerPanel({
		name = "hud.menu",
		z = 100,
		modal = true,
		rect = function()
			return menu and { 0, 0, vsx, vsy } or nil
		end,
		press = function(x, y)
			local c = cellAt(menuLayout().cells, x, y)
			menuPressed = c and c.item.id .. (c.item.speed or "")
		end,
		tap = function(x, y)
			-- a doubled tap (an app build with SDL's touch mouse sends some) must not act
			-- on the page the first one opened
			if now() - (menu.changedAt or 0) < 0.3 then
				return
			end
			local m = menuLayout()
			local c = cellAt(m.cells, x, y)
			if c then
				local page = menu.page
				menuAction(c.item)
				if menu and menu.page ~= page then
					menu.changedAt = now()
				end
			end
		end,
		release = function()
			menuPressed = nil
		end,
	})
end

--------------------------------------------------------------------------------
-- drawing

local function short(v)
	if v >= 10000 then
		return string.format("%dk", floor(v / 1000))
	elseif v >= 1000 then
		return string.format("%.1fk", v / 1000)
	end
	return tostring(floor(v))
end

local function slantPanel(r)
	local h = r[4] - r[2]
	local sl = ui.slant(h) * 0.5
	ui.panel(r[1], r[2], r[3], r[4], { hang = true, skew = { tlx = 0, trx = 0, blx = sl, brx = -sl } })
	return sl
end

local function icon(tex, cx, cy, half, a)
	gl.Color(1, 1, 1, a or 1)
	gl.Texture(tex)
	gl.TexRect(cx - half, cy - half, cx + half, cy + half)
	gl.Texture(false)
end

-- What the top bar shows, as strings and pixel widths; read every frame (cheap), drawn
-- only when it changes (drawTopBar below).
local function resourceState(res, r)
	local cur, stor, _, inc, exp = spGetTeamResources(myTeam, res)
	cur, stor, inc, exp = cur or 0, stor or 0, inc or 0, exp or 0
	local pt = ui.pt
	local sl = ui.slant(r[4] - r[2]) * 0.5
	local bx0, bx1 = r[1] + sl + pt(38), r[3] - sl - pt(4)
	local f = stor > 0 and min(1, cur / stor) or 0
	return { exp = "-" .. short(exp), inc = "+" .. short(inc), cur = short(cur), stor = short(stor),
		fill = floor((bx1 - bx0) * f + 0.5) }
end

local function drawResource(res, r, st)
	local pt = ui.pt
	local sl = slantPanel(r)
	local h = r[4] - r[2]
	local x0 = r[1] + sl
	local x1 = r[3] - sl
	local rowTop = r[4] - h * 0.36
	local rowBot = r[2] + h * 0.3
	icon(IMG[res], x0 + pt(10), r[2] + h * 0.5, pt(7), 0.9)
	ui.text(st.exp, x0 + pt(34), rowTop, 8.5, { font = 1, color = ui.color.expense, align = "r" })
	ui.text(st.inc, x0 + pt(34), rowBot, 8.5, { font = 1, color = ui.color.income, align = "r" })
	local bx0, bx1 = x0 + pt(38), x1 - pt(4)
	ui.text(st.cur, (bx0 + bx1) / 2, rowTop, 11, { font = 1, color = ui.color.white, align = "c" })
	ui.text(st.stor, bx1, rowTop, 7.5, { font = 1, color = ui.color.storage, align = "r" })
	local by0, by1 = rowBot - pt(1.5), rowBot + pt(1.5)
	gl.Color(0, 0, 0, 0.4)
	gl.Rect(bx0, by0, bx1, by1)
	local c = res == "metal" and ui.color.metal or ui.color.energy
	gl.Color(c[1], c[2], c[3], 0.9)
	gl.Rect(bx0, by0, bx0 + st.fill, by1)
	gl.Color(1, 1, 1, 1)
end

local function topBarState()
	local b = L.blocks
	local st = { metal = resourceState("metal", b.metal), energy = resourceState("energy", b.energy) }
	local _, _, _, strength = Spring.GetWind()
	st.wind = string.format("%.1f", strength or 0)
	if b.speed then
		local sp, _, paused = Spring.GetGameSpeed()
		st.paused = paused and true or false
		st.speed = paused and "II" or (sp == floor(sp) and string.format("%dx", sp) or string.format("%.1fx", sp))
	end
	st.badge = (unread > 0 and not chatOpen) and (unread > 9 and "9+" or tostring(unread)) or nil
	st.typing = b.chat ~= nil and chatInputActive()
	return st
end

local function drawTopBarContents(st)
	local pt = ui.pt
	local b = L.blocks
	drawResource("metal", b.metal, st.metal)
	drawResource("energy", b.energy, st.energy)
	do
		local r = b.wind
		slantPanel(r)
		local cy = (r[2] + r[4]) / 2
		icon(IMG.wind, r[1] + pt(18), cy, pt(7), 0.9)
		ui.text(st.wind, r[1] + pt(28), cy, 11, { font = 1 })
	end
	if b.speed then
		local r = b.speed
		slantPanel(r)
		local cy = (r[2] + r[4]) / 2
		if topPressed == "speed" then
			gl.Color(1, 1, 1, 0.12)
			gl.Rect(r[1] + pt(8), r[2] + pt(2), r[3] - pt(8), r[4])
		end
		icon(st.paused and IMG.play or IMG.pause, r[1] + pt(21), cy, pt(6), 0.9)
		ui.text(st.speed, r[1] + pt(32), cy, 11, { font = 1, color = st.paused and ui.color.gold or ui.color.text })
	end
	local function badge(r)
		local bx, by = r[3] - pt(14), r[4] - pt(8)
		gl.Color(0.85, 0.15, 0.12, 1)
		gl.Rect(bx - pt(6), by - pt(6), bx + pt(6), by + pt(6))
		ui.text(st.badge, bx, by, 8, { font = 1, align = "c" })
	end
	if b.chat then
		-- BAR's chat bubble from its player list; Cancel while the line is open
		local r = b.chat
		slantPanel(r)
		if topPressed == "chat" or st.typing then
			gl.Color(1, 1, 1, 0.12)
			gl.Rect(r[1] + pt(8), r[2] + pt(2), r[3] - pt(8), r[4])
		end
		local cx, cy = (r[1] + r[3]) / 2, (r[2] + r[4]) / 2
		if st.typing then
			ui.text("Cancel", cx, cy, 12, { font = 2, align = "c", color = ui.color.gold })
		else
			icon(IMG.chat, cx, cy, pt(8), 0.95)
			if st.badge then
				badge(r)
			end
		end
	end
	do
		local r = b.menu
		slantPanel(r)
		if topPressed == "menu" or menu then
			gl.Color(1, 1, 1, 0.12)
			gl.Rect(r[1] + pt(8), r[2] + pt(2), r[3] - pt(8), r[4])
		end
		local cy = (r[2] + r[4]) / 2
		ui.text("Menu", (r[1] + r[3]) / 2, cy, 12, { font = 2, align = "c", color = menu and ui.color.dimText or ui.color.text })
		if st.badge and not b.chat then
			badge(r)
		end
	end
	gl.Color(1, 1, 1, 1)
end

-- The top bar is drawn into one display list and redrawn only when what it shows changes:
-- at once for a press, the menu or the chat badge, at most five times a second for the
-- numbers. Drawn every frame it cost 20 to 27 ms of Lua a second on the iPhone 12 late in
-- a 2v2 (eleven text batches and five panels a frame; quality.md, Full content on the
-- iPhone 12).
local TOPBAR_EVERY = 0.2
local topBar = { sig = nil, urgent = nil, at = -1 }

local function drawTopBar()
	local st = topBarState()
	local urgent = table.concat({ tostring(topPressed), tostring(menu ~= nil), st.badge or "", st.speed or "",
		tostring(st.typing), table.concat(L.topbar, ",") }, "|")
	local m, e = st.metal, st.energy
	local sig = table.concat({ urgent, st.wind, m.exp, m.inc, m.cur, m.stor, m.fill, e.exp, e.inc, e.cur, e.stor, e.fill }, "|")
	local t = now()
	if sig ~= topBar.sig and (urgent ~= topBar.urgent or t - topBar.at >= TOPBAR_EVERY or not topBar.sig) then
		topBar.sig, topBar.urgent, topBar.at = sig, urgent, t
		ui.uncache("hud.topbar")
	end
	ui.cached("hud.topbar", "", function()
		drawTopBarContents(st)
	end)
end

local function drawMinimapFrame()
	local r = L.minimapFrame
	ui.cached("hud.minimap", table.concat(r, ","), function()
		ui.panel(r[1], r[2], r[3], r[4], { hang = true })
	end)
end

-- which rail kinds the selection holds, for the gold selected look (as the mockups)
local selKinds = {}
local function refreshSelKinds()
	selKinds = {}
	local sel = spGetSelectedUnits()
	for i = 1, math.min(#sel, 300) do
		local k = kindOf(spGetUnitDefID(sel[i]) or -1)
		if k then
			selKinds[k] = true
		end
	end
end

local function drawRail()
	local p = L.railPanel
	if not p then
		return
	end
	ui.cached("hud.rail", table.concat(p, ","), function()
		ui.panel(p[1], p[2], p[3], p[4])
	end)
	local t = now()
	for _, c in ipairs(L.rail) do
		local n = c.name
		local opts = {}
		if n == "com" then
			local uid = next(own.com)
			local udid = uid and own.com[uid]
			opts.unitDefID = udid or UnitDefNames["armcom"] and UnitDefNames["armcom"].id
			opts.dim = udid == nil
			opts.groupIcon = false
		elseif n == "idle" then
			local udid = idleCount > 0 and spGetUnitDefID(idle[1]) or commonest(own.builder) or (UnitDefNames["armck"] and UnitDefNames["armck"].id)
			opts.unitDefID = udid
			opts.count = idleCount > 0 and idleCount or nil
			opts.dim = idleCount == 0
			opts.zzz = true
			opts.groupIcon = false
			opts.selected = idleCount > 0 and t < idleAlertUntil
		elseif n == "army" then
			local udid, total = commonest(own.army)
			opts.unitDefID = udid or (UnitDefNames["armpw"] and UnitDefNames["armpw"].id)
			opts.count = total > 0 and total or nil
			opts.dim = total == 0
		elseif n == "factory" then
			local udid, total = commonest(own.factory)
			opts.unitDefID = udid or (UnitDefNames["armlab"] and UnitDefNames["armlab"].id)
			opts.count = total > 0 and total or nil
			opts.dim = total == 0
			opts.groupIcon = UnitDefs[opts.unitDefID or -1] and "LuaUI/Images/groupicons/builder.png" or false
		end
		local kind = n == "idle" and "builder" or n
		if selKinds[kind] and not opts.dim and n ~= "idle" then
			opts.selected = true
		end
		if opts.unitDefID then
			ui.unitCell(c[1], c[2], c[3], c[4], opts)
		end
		if railPressed == n then
			gl.Color(1, 1, 1, 0.18)
			gl.Rect(c[1], c[2], c[3], c[4])
			gl.Color(1, 1, 1, 1)
		end
	end
end

local function drawBanner()
	local segs = ui.currentBanner()
	if not segs then
		return
	end
	local pt = ui.pt
	local size = 11.5
	local sp = pt(10)
	local w = 0
	for i, s in ipairs(segs) do
		w = w + ui.textWidth(s[1], size, 2) + (i > 1 and sp or 0)
	end
	local pad = pt(10)
	local cx = (L.topbar[1] + L.topbar[3]) / 2
	local x0 = floor(cx - w / 2 - pad)
	local x1 = floor(cx + w / 2 + pad)
	ui.panel(x0, L.bannerY0, x1, L.bannerY1)
	local x = x0 + pad
	local cy = (L.bannerY0 + L.bannerY1) / 2
	for i, s in ipairs(segs) do
		ui.text(s[1], x, cy, size, { font = 2, color = s[2] or ui.color.text })
		x = x + ui.textWidth(s[1], size, 2) + sp
	end
end

-- A tap on metal, energy or wind shows what BAR's top bar tooltips show on the
-- desktop, with BAR's own labels, in a panel under the block; a second tap or 8 s
-- closes it (BAR Mobile 0.22). Phones have no hover.
local okWind, windFunctions = pcall(require, "common/wind_functions")
if not okWind then
	windFunctions = nil
end

local function fmt(v)
	v = v or 0
	if math.abs(v) >= 1000 then
		return string.format("%.1fk", v / 1000)
	end
	return string.format("%.1f", v)
end

local function infoRows(block)
	if block == "wind" then
		local minW, maxW = Game.windMin or 0, Game.windMax or 0
		local avg
		if windFunctions and windFunctions.averageWindLookup and windFunctions.averageWindLookup[minW] then
			avg = windFunctions.averageWindLookup[minW][maxW]
		end
		avg = avg or ("~" .. tostring(math.max(minW, maxW * 0.75)))
		local noWind = windFunctions and windFunctions.isNoWind and windFunctions.isNoWind()
		local risk = windFunctions and windFunctions.getWindRisk and windFunctions.getWindRisk()
		local _, _, _, now = Spring.GetWind()
		local rows = {
			{ BAR.I18N("ui.minimap.windAverage"), noWind and BAR.I18N("ui.topbar.wind.nowind1") or tostring(avg) },
			{ BAR.I18N("ui.minimap.windMinimum"), tostring(minW) },
			{ BAR.I18N("ui.minimap.windMaximum"), tostring(maxW) },
			{ "Now", string.format("%.1f", now or 0) },
		}
		if risk then
			rows[#rows + 1] = { BAR.I18N("ui.minimap.windLow"), tostring(risk) .. "%" }
		end
		return BAR.I18N("ui.topbar.windspeed"), rows, BAR.I18N("ui.minimap.windAdvice")
	end
	local cur, stor, pull, inc, exp, share = spGetTeamResources(myTeam, block)
	local name = BAR.I18N("ui.topbar.resources." .. block)
	return name, {
		{ BAR.I18N("ui.topbar.resources.incomeTooltip", { resource = name }), "+" .. fmt(inc) },
		{ "Expense", "-" .. fmt(exp) },
		{ "Pull", "-" .. fmt(pull) },
		{ BAR.I18N("ui.topbar.resources.storageTooltip", { resource = name }), fmt(cur) .. " / " .. fmt(stor) },
		{ "Share above", string.format("%d%%", floor((share or 0) * 100 + 0.5)) },
	}
end

-- BAR's share and conversion sliders as rows of 44 pt steps (BAR Mobile 0.29; BAR drags
-- a 2 mm knob along the resource bar): share above 0 to 100% as BAR's share slider, and
-- the energy conversion level within BAR's 12 to 88%
local SHARE_STEPS = { 0, 25, 50, 75, 100 }
local CONVERT_STEPS = { 12, 30, 50, 70, 88 }

local function convertLevel()
	local v = Spring.GetTeamRulesParam(myTeam, "mmLevel")
	return v and floor(v * 100 + 0.5) or nil
end

local function nearest(steps, v)
	local best
	for _, s in ipairs(steps) do
		if not best or math.abs(s - v) < math.abs(best - v) then
			best = s
		end
	end
	return best
end

applyStep = function(c)
	if Spring.GetSpectatingState() then
		return
	end
	if c.kind == "share" then
		Spring.SetShareLevel(c.block, c.value / 100)
	else
		Spring.SendLuaRulesMsg(string.format(string.char(137) .. "%i", c.value))
		if WG.topbar and WG.topbar.updateTopBarEnergy then
			WG.topbar.updateTopBarEnergy(c.value)
		end
	end
	if info then
		info.pending = info.pending or {}
		info.pending[c.kind] = { value = c.value, t = now() }
	end
end

-- the info panel's geometry: rect, text rows and step cells, in pixels
infoLayout = function()
	if not info then
		return nil
	end
	local b = L.blocks and L.blocks[info.block]
	if not b then
		return nil
	end
	local title, rows, note = infoRows(info.block)
	local pt = ui.pt
	local lh, pad, gap = pt(15), pt(8), ui.gap()
	local cell = ui.cell()
	local stepRows = {}
	if info.block == "metal" or info.block == "energy" then
		stepRows[1] = { kind = "share", steps = SHARE_STEPS }
		if info.block == "energy" and convertLevel() then
			stepRows[2] = { kind = "convert", steps = CONVERT_STEPS }
			rows[#rows + 1] = { "Convert above", convertLevel() .. "%" }
		end
	end
	local w = pt(230)
	if #stepRows > 0 then
		w = math.max(w, 5 * cell + 4 * gap + 2 * pad)
	end
	local h = pad * 2 + lh * (#rows + 1) + #stepRows * (cell + gap)
	local noteLines = {}
	if note then
		for line in tostring(note):gmatch("[^\n]+") do
			noteLines[#noteLines + 1] = line
		end
		h = h + lh * #noteLines + pt(4)
	end
	local x0 = math.max(ui.safe().left, math.min(b[1], vsx - ui.safe().right - w))
	local y1 = (L.bannerY0 or (b[2] - pt(3)))
	if ui.currentBanner() then
		y1 = L.bannerY0 - pt(3)
	end
	local y0 = y1 - h
	local g = { rect = { x0, y0, x0 + w, y1 }, title = title, rows = rows, noteLines = noteLines,
		lh = lh, pad = pad, cells = {} }
	-- the step rows sit at the bottom, under the text, the last one lowest
	local cy0 = y0 + pad
	for i = #stepRows, 1, -1 do
		local r = stepRows[i]
		for k, v in ipairs(r.steps) do
			local cx0 = x0 + pad + (k - 1) * (cell + gap)
			g.cells[#g.cells + 1] = { kind = r.kind, block = info.block, value = v,
				x0 = cx0, y0 = cy0, x1 = cx0 + cell, y1 = cy0 + cell }
		end
		cy0 = cy0 + cell + gap
	end
	return g
end

-- the step cell under a point; alongRow: any height within the panel, for a drag
infoStepAt = function(x, y, alongRow)
	local g = infoLayout()
	if not g then
		return nil
	end
	local slop = ui.pt(ui.HIT_SLOP)
	local best, bestD
	for _, c in ipairs(g.cells) do
		if x >= c.x0 - slop and x <= c.x1 + slop and y >= c.y0 - slop and y <= c.y1 + slop then
			return c
		end
		if alongRow and infoPressed and c.kind == infoPressed.kind then
			local d = math.abs(x - (c.x0 + c.x1) / 2)
			if not bestD or d < bestD then
				best, bestD = c, d
			end
		end
	end
	return best
end

-- the value a step row shows: what was just set until the game reports it, then the game's
local function stepValue(kind, block)
	local p = info.pending and info.pending[kind]
	local v
	if kind == "share" then
		local _, _, _, _, _, share = spGetTeamResources(myTeam, block)
		v = floor((share or 0) * 100 + 0.5)
	else
		v = convertLevel() or 0
	end
	if p and now() - p.t < 1 and v ~= p.value then
		return p.value
	end
	return v
end

local function drawInfo()
	if not info then
		return
	end
	if now() > info.untilT and not ui.isPressed("hud.info") then
		info = nil
		return
	end
	local g = infoLayout()
	if not g then
		return
	end
	local x0, y0, x1, y1 = g.rect[1], g.rect[2], g.rect[3], g.rect[4]
	local pt, lh, pad, size = ui.pt, g.lh, g.pad, 11
	ui.panel(x0, y0, x1, y1)
	local y = y1 - pad - lh / 2
	ui.text(g.title, x0 + pad, y, 12, { font = 2, color = ui.color.gold })
	for _, r in ipairs(g.rows) do
		y = y - lh
		ui.text(r[1], x0 + pad, y, size, { font = 1, color = ui.color.dimText })
		ui.text(r[2], x1 - pad, y, size, { font = 1, color = ui.color.text, align = "r" })
	end
	for _, line in ipairs(g.noteLines) do
		y = y - lh
		ui.text(line, x0 + pad, y - pt(2), 9.5, { font = 1, color = ui.color.dimText })
	end
	local spec = Spring.GetSpectatingState()
	local shown = {}
	for _, c in ipairs(g.cells) do
		local key = c.kind
		if shown[key] == nil then
			shown[key] = nearest(c.kind == "share" and SHARE_STEPS or CONVERT_STEPS, stepValue(c.kind, c.block))
		end
		local state
		if spec then
			state = "dim"
		elseif infoPressed and infoPressed.kind == c.kind and infoPressed.value == c.value then
			state = "pressed"
		elseif shown[key] == c.value then
			state = "lit"
		end
		ui.button(c.x0, c.y0, c.x1, c.y1, { label = c.value .. "%", fontSize = 11, state = state,
			labelColor = c.kind == "convert" and ui.color.energy or nil })
	end
end

local function clock()
	local s = floor(Spring.GetGameFrame() / 30)
	return string.format("%d:%02d", floor(s / 60), s % 60)
end

-- Menu, Gestures: the four gestures, each drawn on a real cell (BAR's Pawn picture),
-- with what it does (docs/touch.md)
local GESTURES = {
	{ "Tap", "select it" },
	{ "Tap again", "go to it" },
	{ "Hold", "all of that type, or open a group" },
	{ "Drag", "into a group, or off to drop" },
}
local function drawGestures(g)
	local def = UnitDefNames and UnitDefNames.armpw and UnitDefNames.armpw.id
	local cs = ui.pt(32)
	for i, row in ipairs(GESTURES) do
		local y1 = g.top - (i - 1) * g.row - ui.pt(3)
		local y0 = y1 - cs
		if def then
			ui.unitCell(g.x0, y0, g.x0 + cs, y1, { unitDefID = def, groupIcon = false })
		end
		local cx, cy = g.x0 + cs / 2, (y0 + y1) / 2
		local gc = ui.color.gold
		-- the finger: a gold ring on the cell, two for a second tap, a filled one for
		-- a hold, a ring with a line off the cell for a drag
		gl.Color(gc[1], gc[2], gc[3], 0.9)
		gl.LineWidth(2)
		local function ring(x, y, r)
			gl.BeginEnd(GL.LINE_LOOP, function()
				for k = 0, 23 do
					local a = k / 24 * 2 * math.pi
					gl.Vertex(x + r * math.cos(a), y + r * math.sin(a))
				end
			end)
		end
		ring(cx, cy, ui.pt(7))
		if i == 2 then
			ring(cx, cy, ui.pt(11))
		elseif i == 3 then
			ring(cx, cy, ui.pt(14))
			ring(cx, cy, ui.pt(13))
		elseif i == 4 then
			gl.BeginEnd(GL.LINES, function()
				gl.Vertex(cx + ui.pt(7), cy)
				gl.Vertex(cx + ui.pt(30), cy)
			end)
		end
		gl.LineWidth(1)
		gl.Color(1, 1, 1, 1)
		ui.text(row[1], g.x0 + cs + ui.pt(30), cy, 14, { font = 2, color = ui.color.gold })
		ui.text(row[2], g.x0 + cs + ui.pt(118), cy, 14, { font = 2, color = ui.color.text })
	end
end

local function drawMenu()
	local m = menuLayout()
	gl.Color(0, 0, 0, 0.45)
	gl.Rect(0, 0, vsx, vsy)
	local p = m.panel
	ui.panel(p[1], p[2], p[3], p[4], { opacity = 0.92 })
	local cx = (p[1] + p[3]) / 2
	if m.title then
		ui.text(m.title, cx, m.titleY, 14, { font = 2, align = "c", color = ui.color.gold })
	else
		local _, _, paused = Spring.GetGameSpeed()
		local segs = {}
		if paused then
			segs[#segs + 1] = { "Paused", ui.color.gold }
		end
		segs[#segs + 1] = { clock(), ui.color.text }
		if aiName then
			segs[#segs + 1] = { "vs " .. aiName, ui.color.text }
		end
		local sp = ui.pt(10)
		local w = 0
		for i, s in ipairs(segs) do
			w = w + ui.textWidth(s[1], 14, 2) + (i > 1 and sp or 0)
		end
		local x = cx - w / 2
		for _, s in ipairs(segs) do
			ui.text(s[1], x, m.titleY, 14, { font = 2, color = s[2] })
			x = x + ui.textWidth(s[1], 14, 2) + sp
		end
	end
	if m.gestures then
		drawGestures(m.gestures)
	end
	local userSpeed, _, paused = Spring.GetGameSpeed()
	for _, c in ipairs(m.cells) do
		local it = c.item
		local key = it.id .. (it.speed or "")
		local state
		if menuPressed == key then
			state = "pressed"
		elseif it.id == "speed" then
			if (it.speed == 0 and paused) or (it.speed ~= 0 and not paused and math.abs(userSpeed - it.speed) < 0.01) then
				state = "armed"
			end
		elseif it.lit then
			state = "lit"
		elseif it.dim then
			state = "dim"
		end
		local label = it.label
		local iconTex
		if it.id == "speed" then
			if it.speed == 0 then
				iconTex = IMG.pause
			else
				label = (it.speed == floor(it.speed) and string.format("%dx", it.speed) or string.format("%.1fx", it.speed))
			end
		end
		ui.button(c[1], c[2], c[3], c[4], {
			label = label,
			icon = iconTex,
			iconAlpha = state == "armed" and 0.7 or 0.9,
			state = state,
			danger = it.danger,
			lights = it.lights,
			fontSize = 15,
		})
	end
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- notch mask for desktop tests: the iPhone 15 in landscape, in points

local function drawMask(side)
	local safe = ui.safe()
	local ppp = mobileSafe.pixelsPerPoint(vsy)
	local function circleFan(cx, cy, r, a0, a1, outer)
		gl.BeginEnd(GL.TRIANGLE_FAN, function()
			gl.Vertex(outer[1], outer[2])
			for i = 0, 16 do
				local a = a0 + (a1 - a0) * i / 16
				gl.Vertex(cx + math.cos(a) * r, cy + math.sin(a) * r)
			end
		end)
	end
	gl.Color(0, 0, 0, 1)
	local r = 55 * ppp
	circleFan(r, r, r, math.pi, math.pi * 1.5, { 0, 0 })
	circleFan(vsx - r, r, r, math.pi * 1.5, math.pi * 2, { vsx, 0 })
	circleFan(vsx - r, vsy - r, r, 0, math.pi * 0.5, { vsx, vsy })
	circleFan(r, vsy - r, r, math.pi * 0.5, math.pi, { 0, vsy })
	local iw, ih, edge = 37 * ppp, 126 * ppp, 11 * ppp
	local ix0 = side == 2 and (vsx - edge - iw) or edge
	local iy0 = (vsy - ih) / 2
	local ir = iw / 2
	gl.Rect(ix0, iy0 + ir, ix0 + iw, iy0 + ih - ir)
	for _, c in ipairs({ { ix0 + ir, iy0 + ir, math.pi, math.pi * 2 }, { ix0 + ir, iy0 + ih - ir, 0, math.pi } }) do
		gl.BeginEnd(GL.TRIANGLE_FAN, function()
			gl.Vertex(c[1], c[2])
			for i = 0, 16 do
				local a = c[3] + (c[4] - c[3]) * i / 16
				gl.Vertex(c[1] + math.cos(a) * ir, c[2] + math.sin(a) * ir)
			end
		end)
	end
	gl.Color(1, 1, 1, 0.8)
	gl.Rect(vsx / 2 - 67 * ppp, 8 * ppp, vsx / 2 + 67 * ppp, 13 * ppp)
	gl.Color(0.2, 1, 0.4, 0.5)
	gl.LineWidth(1)
	gl.BeginEnd(GL.LINE_LOOP, function()
		gl.Vertex(safe.left, safe.bottom)
		gl.Vertex(vsx - safe.right, safe.bottom)
		gl.Vertex(vsx - safe.right, vsy - safe.top)
		gl.Vertex(safe.left, vsy - safe.top)
	end)
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- cursor

local function blankCursors()
	for _, name in ipairs(CURSORS) do
		Spring.ReplaceMouseCursor(name, BLANK_CURSOR, false)
	end
end

--------------------------------------------------------------------------------
-- call-ins

local function selectionCanBuild()
	for _, uid in ipairs(spGetSelectedUnits()) do
		if canBuild[spGetUnitDefID(uid) or -1] then
			return true
		end
	end
	return false
end

local couldBuild = false
function widget:SelectionChanged()
	refreshSelKinds()
	local can = selectionCanBuild()
	if can ~= couldBuild then
		buildOpen = can
	end
	couldBuild = can
end

function widget:UnitCreated(uid, udid, team)
	track(uid, udid, team)
end

function widget:UnitGiven(uid, udid, team)
	untrack(uid)
	track(uid, udid, team)
end

function widget:UnitTaken(uid)
	untrack(uid)
end

function widget:UnitDestroyed(uid)
	untrack(uid)
end

function widget:GameStart()
	cursorCheckAt = 0
	cursorSince = now()
end

function widget:PlayerChanged()
	if spGetMyTeamID() ~= myTeam then
		rescan()
	end
	readGame()
	layout()
end

function widget:Initialize()
	if not enabled then
		widgetHandler:RemoveWidget()
		return
	end
	readGame()
	rescan()
	layout()
	registerPanels()
	WG.mobileHud = {
		userPath = USER_PATH, -- loaded as a BAR user widget (or TouchDirect 1)
		buildMenuOpen = function()
			return buildOpen
		end,
		toggleBuildMenu = function()
			buildOpen = not buildOpen and selectionCanBuild()
		end,
		setBuildMenuOpen = function(open)
			buildOpen = open and true or false
		end,
		safeArea = function()
			return mobileSafe.get()
		end,
		chatOpen = function()
			return chatOpen
		end,
		setChat = setChat,
		-- typing: whether the Chat block shows, whether BAR's chat line is open, and the
		-- Chat block's tap (opens the line, or closes it unsent)
		canType = canType,
		chatInputActive = chatInputActive,
		toggleChatInput = toggleChatInput,
		playersOpen = function()
			return playersOpen
		end,
		setPlayers = setPlayers,
		onPlayerList = onPlayerList,
		unread = function()
			return unread
		end,
		menuOpen = function()
			return menu ~= nil
		end,
		openMenu = openMenu,
		closeMenu = closeMenu,
		menuPage = function() return menu and menu.page end,
		setMenuPage = function(page)
			if menu then
				menu.page = page
			end
		end,
		idleBuilders = function()
			return idle
		end,
		-- the top bar block whose info panel is open, or nil
		infoShown = function()
			return info and info.block or nil
		end,
		-- the info panel's step cells ({ kind, block, value, x0, y0, x1, y1 }), for tests
		infoSteps = function()
			local g = info and infoLayout()
			return g and g.cells or {}
		end,
		-- for scripted tests: a control's centre in pixels ("menu", "chat", "speed", "com",
		-- "idle", "army", "factory", or a menu entry id while the menu is open)
		button = function(name)
			local r
			if menu then
				-- the menu covers the screen: its entries first ("speed" is its pause cell)
				for _, c in ipairs(menuLayout().cells) do
					if not r and c.item.id == name then
						r = c
					end
				end
				if not r then
					return nil
				end
			end
			r = r or (L.blocks and L.blocks[name])
			if not r then
				for _, c in ipairs(L.rail or {}) do
					if c.name == name then
						r = c
					end
				end
			end
			if r then
				return (r[1] + r[3]) / 2, (r[2] + r[4]) / 2
			end
		end,
	}
	-- BAR widgets ask the top bar whether its quit screen shows and where it is; with BAR's
	-- Top Bar replaced, answer for it
	if not WG.topbar then
		WG.topbar = {
			mobileHud = true,
			showingQuit = function()
				return false
			end,
			hideWindows = function() end,
			GetPosition = function()
				local r = L.topbar
				return { r[1], r[2], r[3], r[4], ui.safe().ppp }
			end,
			GetFreeArea = function()
				local r = L.topbar
				return { L.minimapFrame[3], r[2], r[1], r[4], ui.safe().ppp }
			end,
			getShowButtons = function()
				return false
			end,
			phoneMenuOpen = function()
				return menu ~= nil
			end,
		}
	end
	if WG.chat and WG.chat.addChatProcessor then
		WG.chat.addChatProcessor("mobile_hud", chatProcessor)
	end
	setChat(false)
	if hideCursor then
		blankCursors()
	end
	-- what BAR's Top Bar and Info panel turned off: the engine's resource bar, unit
	-- tooltip and selected units count
	Spring.SendCommands("tooltip 0", "resbar 0")
	Spring.SetDrawSelectionInfo(false)
	local s = ui.safe()
	Spring.Echo(string.format("Mobile HUD: safe area left %d right %d top %d bottom %d px (%.2f px per pt)",
		s.left, s.right, s.top, s.bottom, s.ppp))
end

function widget:Shutdown()
	syncKeyboard(true)
	for _, n in ipairs({ "hud.topbar", "hud.rail", "hud.info", "hud.menu" }) do
		ui.unregisterPanel(n)
	end
	for _, k in ipairs({ "hud.minimap", "hud.rail", "hud.topbar" }) do
		ui.uncache(k)
	end
	if WG.chat then
		if WG.chat.removeChatProcessor then
			WG.chat.removeChatProcessor("mobile_hud")
		end
		if WG.chat.setHide then
			WG.chat.setHide(false)
		end
	end
	if not playersOpen and not USER_PATH then
		for _, name in ipairs(PLAYER_WIDGETS) do
			widgetHandler:EnableWidget(name)
		end
	end
	if placedFrame and WG.minimap and WG.minimap.setExternalFrame then
		WG.minimap.setExternalFrame()
	end
	if WG.topbar and WG.topbar.mobileHud then
		WG.topbar = nil
	end
	Spring.SendCommands("tooltip 1")
	Spring.SetDrawSelectionInfo(true)
	WG.mobileHud = nil
end

function widget:ViewResize()
	placedFrame = nil
	layout()
	cursorCheckAt = 0
	cursorSince = now()
end

local idleCheckAt = 0
function widget:Update()
	if closePlayers then
		closePlayers = false
		if playersOpen then
			setPlayers(false)
		end
	end
	local t = now()
	ui.update()
	refreshRail()
	if not started then
		started = true
		setPlayers(playersOpen)
		if not WG.minimap and not USER_PATH then
			widgetHandler:EnableWidget("Minimap")
		end
	end
	-- BAR swaps its cursor set in over the first frames, so the blank one goes back in
	-- twice a second at first; after 20 s once every 10 s is enough (each pass replaces 32
	-- cursors)
	if hideCursor and t >= cursorCheckAt then
		cursorCheckAt = t + (t - cursorSince < 20 and 0.5 or 10)
		blankCursors()
	end
	-- BAR's chat may load after this widget: the Chat block comes with it
	if L.blocks and (L.blocks.chat ~= nil) ~= canType() then
		layout()
	end
	syncKeyboard()
	if WG.chat and WG.chat.getHide and WG.chat.getHide() == chatOpen then
		WG.chat.setHide(not chatOpen)
		if WG.chat.addChatProcessor then
			WG.chat.addChatProcessor("mobile_hud", chatProcessor)
		end
	end
	if readoutsOffAt and t >= readoutsOffAt then
		readoutsOffAt = nil
		-- and the engine's own unit tooltip, which BAR's Info panel turned off
		Spring.SendCommands("clock 0", "speed 0", "fps 0", "tooltip 0")
	end
	if WG.music and WG.music.GetShowGui and WG.music.GetShowGui() ~= playersOpen then
		WG.music.SetShowGui(playersOpen)
	end
	if appliedVersion < DEFAULTS_VERSION then
		appliedVersion = DEFAULTS_VERSION
	end
	if t >= idleCheckAt then
		idleCheckAt = t + 0.5
		refreshIdle()
	end
	if idleBannerAt > 0 and t - idleBannerAt > 4 then
		ui.clearBanner("hud.idle")
	end
	placeMinimap()
end

-- desktop tests and SDL's touch mouse: real mouse presses go through the registry
function widget:IsAbove(x, y)
	return ui.isAbove(x, y)
end

function widget:MousePress(x, y, button)
	if playersOpen and not ui.panelAt(x, y) and not onPlayerList(x, y) then
		closePlayers = true -- in Update: switching widgets off inside a mouse call-in is unsafe
	end
	if button ~= 1 or ui.touching() then
		return ui.isAbove(x, y)
	end
	return ui.pointerDown(x, y, "mouse")
end

function widget:MouseMove(x, y)
	ui.pointerMove(x, y, "mouse")
end

function widget:MouseRelease(x, y)
	ui.pointerUp(x, y, "mouse")
	return false
end

function widget:KeyPress(key)
	-- Esc closes the menu
	if menu and key == 27 then
		closeMenu()
		return true
	end
end

function widget:DrawScreen()
	if Spring.IsGUIHidden() then
		return
	end
	drawTopBar()
	drawRail()
	drawBanner()
	drawInfo()
	if menu then
		drawMenu()
	end
	gl.Color(1, 1, 1, 1)
end

-- the minimap's frame goes under BAR's minimap, which draws in its own DrawScreen
function widget:DrawScreenEffects()
	if not Spring.IsGUIHidden() then
		drawMinimapFrame()
		gl.Color(1, 1, 1, 1)
	end
end

function widget:DrawScreenPost()
	local side = spGetConfigInt("TouchNotchMask", 0)
	if side > 0 then
		drawMask(side)
	end
end

function widget:GetConfigData()
	return { appliedVersion = appliedVersion }
end

function widget:SetConfigData(data)
	appliedVersion = tonumber(data.appliedVersion) or 0
end
