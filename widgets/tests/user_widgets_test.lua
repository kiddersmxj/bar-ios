-- Off-engine test of the user widget path (roadmap step 4, chunk 4): Phone Widget Set,
-- Mobile Players and Mobile HUD (with its Chat block) loaded as BAR user widgets (BAR's sandboxed `debug`, the
-- proxy handler with no widget switching) and as game widgets (the full `debug`, the real
-- handler), which must behave as before.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/user_widgets_test.lua
-- Docs: docs/touch.md.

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

local function contains(list, name)
	for _, v in ipairs(list or {}) do
		if v == name then
			return true
		end
	end
	return false
end

local VSX, VSY = 2556, 1179
local config = {}
local frame = 0

-- a 2v2 against two AIs: my team 0 with ally 1 (who left), enemies an AI and a dead AI,
-- one spectator
local TEAMS = {
	[0] = { ally = 0, players = { 0 } },
	[1] = { ally = 0, players = { 1 } },
	[2] = { ally = 1, ai = "BARb" },
	[3] = { ally = 1, ai = "SimpleAI", dead = true },
	[4] = { ally = 2, gaia = true },
}
local PLAYERS = {
	[0] = { name = "Ada", active = true, team = 0, ping = 0.031 },
	[1] = { name = "tester", active = false, team = 1 },
	[2] = { name = "watcher", active = true, spec = true, team = 0 },
}

local function newSpring(cfg, calls)
	local S = {
		GetViewGeometry = function() return VSX, VSY end,
		GetConfigInt = function(k, d) return tonumber(cfg[k]) or d end,
		GetConfigFloat = function(k, d) return tonumber(cfg[k]) or d end,
		GetConfigString = function(k, d) return cfg[k] or d end,
		SetConfigInt = function(k, v) cfg[k] = v end,
		Echo = function() end,
		GetTimer = function() return 0 end,
		DiffTimers = function() return 0 end,
		GetGameFrame = function() return frame end,
		GetMyTeamID = function() return 0 end,
		GetMyAllyTeamID = function() return 0 end,
		GetMyPlayerID = function() return 0 end,
		GetGaiaTeamID = function() return 4 end,
		GetAllyTeamList = function() return { 2, 1, 0 } end,
		GetTeamList = function(ally)
			local out = {}
			for tid = 0, 4 do
				if ally == nil or TEAMS[tid].ally == ally then
					out[#out + 1] = tid
				end
			end
			return out
		end,
		GetTeamInfo = function(tid)
			local t = TEAMS[tid]
			return tid, 0, t.dead or false, t.ai ~= nil, "arm", t.ally
		end,
		GetAIInfo = function(tid)
			return 1, TEAMS[tid].ai, 0, TEAMS[tid].ai
		end,
		GetPlayerList = function(tid)
			local out = {}
			for pid = 0, 2 do
				if tid == nil or (PLAYERS[pid].team == tid) then
					out[#out + 1] = pid
				end
			end
			return out
		end,
		GetPlayerInfo = function(pid)
			local p = PLAYERS[pid]
			return p.name, p.active, p.spec or false, p.team, TEAMS[p.team].ally, p.ping or 0
		end,
		GetTeamColor = function(tid) return 0.1 * tid, 0.5, 1 end,
		GetSpectatingState = function() return false, false end,
		GetSelectedUnits = function() return {} end,
		GetTeamUnits = function() return {} end,
		GetTeamResources = function() return 0, 1000, 0, 0, 0, 0.5, 0, 0 end,
		GetGameSpeed = function() return 1, 1, false end,
		GetWind = function() return 0, 0, 0, 5 end,
		IsGUIHidden = function() return false end,
		GetMouseState = function() return 0, 0 end,
		SendCommands = function(...)
			for _, c in ipairs({ ... }) do
				calls.commands[#calls.commands + 1] = c
			end
		end,
	}
	-- anything else: a function that does nothing
	return setmetatable(S, { __index = function() return function() end end })
end

local function newGl(calls)
	return setmetatable({}, { __index = function(_, k)
		return function(...)
			calls.gl[#calls.gl + 1] = k
			if k == "CreateList" then
				local fn = ...
				fn()
				return 1
			end
		end
	end })
end

-- BAR's proxy handler for a user widget (luaui/barwidgets.lua at 2e6272b): call-ins,
-- actions and RemoveWidget; anything else answers a function that does nothing (with a
-- warning in BAR), noted here as a forbidden call.
local function proxyHandler(calls)
	local wh = {
		RemoveWidget = function() calls.removed = true end,
		RemoveCallIn = function(_, name) calls.callInsRemoved[#calls.callInsRemoved + 1] = name end,
		UpdateCallIn = function() end,
		AddAction = function(_, cmd) calls.actions[cmd] = true end,
		RemoveAction = function(_, cmd) calls.actions[cmd] = nil end,
		actionHandler = {
			AddAction = function(_, _, cmd) calls.actions[cmd] = true end,
			RemoveAction = function(_, _, cmd) calls.actions[cmd] = nil end,
		},
	}
	return setmetatable(wh, { __index = function(_, k)
		return function() calls.forbidden[#calls.forbidden + 1] = k end
	end })
end

-- the real handler, as a game widget with handler = true sees it
local function realHandler(calls, known)
	return {
		knownWidgets = known,
		EnableWidget = function(_, n) calls.enabled[#calls.enabled + 1] = n end,
		DisableWidget = function(_, n) calls.disabled[#calls.disabled + 1] = n end,
		RemoveWidget = function() calls.removed = true end,
		RemoveWidgetCallIn = function(_, name) calls.callInsRemoved[#calls.callInsRemoved + 1] = name end,
		RemoveCallIn = function(_, name) calls.callInsRemoved[#calls.callInsRemoved + 1] = name end,
		UpdateCallIn = function() end,
		AddAction = function(_, cmd) calls.actions[cmd] = true end,
		RemoveAction = function(_, cmd) calls.actions[cmd] = nil end,
		actionHandler = {
			AddAction = function(_, _, cmd) calls.actions[cmd] = true end,
			RemoveAction = function(_, _, cmd) calls.actions[cmd] = nil end,
		},
	}
end

-- Loads a widget file the way BAR would for `mode` ("user" or "game"), with a fresh WG
-- (or `shared` to share WG and the UI kit between widgets of one game).
local function load(file, mode, opts)
	opts = opts or {}
	local calls = {
		commands = {}, gl = {}, forbidden = {}, enabled = {}, disabled = {}, actions = {},
		callInsRemoved = {},
	}
	local cfg = opts.config or {}
	local env
	env = setmetatable({
		LUAUI_DIRNAME = "LuaUI/",
		WG = opts.WG or {},
		UnitDefs = {},
		Spring = newSpring(cfg, calls),
		gl = newGl(calls),
		GL = setmetatable({}, { __index = function() return 0 end }),
		Platform = { isHeadless = false, glVersionNum = 46 },
		Game = { gameSpeed = 30, mapX = 12, mapY = 12, windMin = 0, windMax = 25 },
		VFS = {
			RAW = "r",
			LoadFile = function() return nil end,
			FileExists = function() return false end,
			Include = function(path)
				local f = assert(loadfile((path:gsub("^LuaUI/", "widgets/"))))
				setfenv(f, env)
				return f()
			end,
		},
		-- BAR's sandboxed debug for a user widget; the whole library for a game widget
		debug = mode == "user" and { traceback = debug.traceback, getinfo = debug.getinfo } or debug,
	}, { __index = _G })
	env.widgetHandler = mode == "user" and proxyHandler(calls) or realHandler(calls, opts.known or {})
	env.widget = env
	if opts.debug then
		env.debug = opts.debug
	end
	if opts.spring then
		opts.spring(env.Spring)
	end
	local chunk = assert(loadfile(file))
	setfenv(chunk, env)
	chunk()
	local info = env.widget:GetInfo()
	-- BAR gives the real handler to a game widget only when it asks for it
	if mode == "game" and not info.handler then
		env.widgetHandler = proxyHandler(calls)
	end
	return env, info, calls
end

--------------------------------------------------------------------------------
-- Phone Widget Set

do
	local env, info, calls = load("widgets/phone_widget_set.lua", "user")
	check("set, user: no real handler asked for", info.handler, false)
	check("set, user: replaces BAR's effect widgets", contains(info.replaces, "SSAO"))
	check("set, user: replaces the default-off widgets (kept off)", contains(info.replaces, "Converter Usage")
		and contains(info.replaces, "Commander Name Tags") and contains(info.replaces, "Replay buttons"))
	check("set, user: replaces the governor's last effect widgets", contains(info.replaces, "Volumetric Clouds")
		and contains(info.replaces, "Depth of Field"))
	check("set, user: BuildETA and the range widgets stay", not contains(info.replaces, "BuildETA")
		and not contains(info.replaces, "Sensor Ranges Radar") and not contains(info.replaces, "Defense Range GL4"))
	env.widget:Update()
	check("set, user: Update switches no widget", #calls.forbidden, 0)
	check("set, user: Update removes itself through the proxy", calls.callInsRemoved[1], "Update")
	check("set, user: config untouched", env.widget:GetConfigData().appliedVersion, 0)
end

do
	local known = { ["Converter Usage"] = {}, ["Commander Name Tags"] = {}, ["Replay buttons"] = {} }
	local env, info, calls = load("widgets/phone_widget_set.lua", "game", { known = known })
	check("set, game: the real handler, as before", info.handler, true)
	check("set, game: default-off widgets not in replaces", not contains(info.replaces, "Converter Usage")
		and not contains(info.replaces, "Volumetric Clouds"))
	check("set, game: replaces BAR's effect widgets", contains(info.replaces, "SSAO"))
	env.widget:Update()
	check("set, game: switches the default-off widgets off once", #calls.disabled, 3)
	check("set, game: and remembers it", env.widget:GetConfigData().appliedVersion, 4)
end

do
	local _, info = load("widgets/phone_widget_set.lua", "game", { config = { TouchDirect = 1 } })
	check("set, TouchDirect 1: the user widget way", info.handler == false and contains(info.replaces, "Converter Usage"))
end

--------------------------------------------------------------------------------
-- Mobile Players

do
	local _, info, calls = load("widgets/mobile_players.lua", "game")
	check("players, game: replaces nothing", info.replaces, nil)
	local env = _
	env.widget:Initialize()
	check("players, game: removes itself (BAR's list stays)", calls.removed, true)
	check("players, game: no API answered", env.WG.advplayerlist_api, nil)
end

do
	local WG = {}
	local open = false
	WG.mobileHud = { playersOpen = function() return open end }
	local env, info, calls = load("widgets/mobile_players.lua", "user", { WG = WG })
	check("players, user: replaces AdvPlayersList", contains(info.replaces, "AdvPlayersList"))
	check("players, user: replaces its clock line", contains(info.replaces, "AdvPlayersList Game Info"))
	env.widget:Initialize()
	check("players, user: running", calls.removed == nil and WG.mobilePlayers ~= nil)
	check("players, user: answers BAR's player list API", WG.advplayerlist_api ~= nil)
	check("players, user: the engine's own roster off (info 0)", contains(calls.commands, "info 0"))
	check("players, user: folded with the HUD's state", WG.mobilePlayers.isOpen(), false)
	check("players, user: folded, no rect", WG.mobilePlayers.rect(), nil)
	local p = WG.advplayerlist_api.GetPosition()
	check("players, user: folded position sits at the top edge, off screen", p[1] == VSY and p[3] == VSY)
	check("players, user: folded panel not hit", WG.barMobileUI.panelAt(VSX - 100, 400), nil)
	calls.gl = {}
	env.widget:DrawScreen()
	check("players, user: folded draws nothing", #calls.gl, 0)

	open = true
	env.widget:Update()
	local r = WG.mobilePlayers.rect()
	check("players, user: open has a rect", r ~= nil)
	local s = WG.barMobileUI.safe()
	check("players, user: right edge on the safe area", r[3], VSX - s.right)
	check("players, user: above the order row", r[2] >= s.bottom + WG.barMobileUI.pt(55))
	check("players, user: under the top bar", r[4] <= VSY - WG.barMobileUI.pt(48))
	p = WG.advplayerlist_api.GetPosition()
	check("players, user: GetPosition is the panel (top, left, bottom, right)",
		p[1] == r[4] and p[2] == r[1] and p[3] == r[2] and p[4] == r[3])
	check("players, user: open panel takes the tap", WG.barMobileUI.panelAt((r[1] + r[3]) / 2, (r[2] + r[4]) / 2) ~= nil)

	local rows = WG.mobilePlayers.rows()
	local teams, gaps, specs = {}, 0, nil
	for _, row in ipairs(rows) do
		if row.kind == "team" then
			teams[#teams + 1] = row
		elseif row.kind == "gap" then
			gaps = gaps + 1
		elseif row.kind == "specs" then
			specs = row
		end
	end
	check("players, user: four teams, no Gaia", #teams, 4)
	check("players, user: own ally team first, own team marked", teams[1].me == true and teams[1].name == "Ada")
	check("players, user: own team says you", teams[1].status, "you")
	check("players, user: ally who left is dim", teams[2].status == "left" and teams[2].dim == true)
	check("players, user: AI named and marked", teams[3].name == "BARb" and teams[3].status == "AI")
	check("players, user: dead team marked out", teams[4].status == "out" and teams[4].dim == true)
	check("players, user: one gap between the ally teams", gaps, 1)
	check("players, user: spectators counted", specs and specs.name, "1 spectator")
	calls.gl = {}
	env.widget:DrawScreen()
	check("players, user: open draws", #calls.gl > 0)
	check("players, user: no widget switching", #calls.forbidden, 0)

	open = false
	env.widget:Update()
	check("players, user: folds again with the HUD", WG.mobilePlayers.rect(), nil)
	env.widget:Shutdown()
	check("players, user: shutdown drops the API", WG.advplayerlist_api == nil and WG.mobilePlayers == nil)
	check("players, user: shutdown drops the panel", WG.barMobileUI.getPanel("players"), nil)
end

do
	-- no Mobile HUD (TouchHUD 0): the list stays open
	local env = load("widgets/mobile_players.lua", "user")
	env.widget:Initialize()
	check("players, user, no HUD: open", env.WG.mobilePlayers.isOpen())
	env.widget:Shutdown()
end

do
	-- many players: rows shrink to fit between the order row and the top bar
	for tid = 5, 40 do
		TEAMS[tid] = { ally = tid % 2, ai = "BARb" }
	end
	local env = load("widgets/mobile_players.lua", "user")
	env.Spring.GetTeamList = function(ally)
		local out = {}
		for tid = 0, 40 do
			if TEAMS[tid] and TEAMS[tid].ally == ally then out[#out + 1] = tid end
		end
		return out
	end
	env.widget:Initialize()
	local r = env.WG.mobilePlayers.rect()
	check("players, user, 40 teams: still under the top bar", r[4] <= VSY - env.WG.barMobileUI.pt(48))
	env.widget:Shutdown()
	for tid = 5, 40 do TEAMS[tid] = nil end
end

--------------------------------------------------------------------------------
-- Mobile HUD: the player list fold on both ways in

local function hudLoad(mode)
	local env, info, calls = load("widgets/mobile_hud.lua", mode)
	env.widget:Initialize()
	return env, info, calls
end

do
	local env, info, calls = hudLoad("user")
	check("hud, user: no real handler asked for", info.handler, false)
	check("hud, user: running", calls.removed == nil and env.WG.mobileHud ~= nil)
	check("hud, user: says it is on the user path", env.WG.mobileHud.userPath, true)
	env.widget:Update()
	check("hud, user: first frame switches no widget (no Minimap, no player list)", #calls.forbidden, 0)
	env.WG.mobileHud.setPlayers(true)
	check("hud, user: Players opens", env.WG.mobileHud.playersOpen(), true)
	env.WG.mobileHud.setPlayers(false)
	check("hud, user: and folds", env.WG.mobileHud.playersOpen(), false)
	check("hud, user: no widget switched for the fold", #calls.forbidden, 0)
	env.widget:Shutdown()
	check("hud, user: shutdown switches no widget", #calls.forbidden, 0)
end

do
	local env, info, calls = hudLoad("game")
	check("hud, game: the real handler, as before", info.handler, true)
	env.widget:Update()
	check("hud, game: the player list folded by switching BAR's widgets", contains(calls.disabled, "AdvPlayersList")
		and contains(calls.disabled, "AdvPlayersList Game Info"))
	env.WG.mobileHud.setPlayers(true)
	check("hud, game: Players switches BAR's list on", contains(calls.enabled, "AdvPlayersList"))
	check("hud, game: says it is a game widget", env.WG.mobileHud.userPath, false)
	env.widget:Shutdown()
end

do
	-- the HUD and the list in one game, user widgets: the menu's Players opens the list
	local WG = {}
	local hud = load("widgets/mobile_hud.lua", "user", { WG = WG })
	local list = load("widgets/mobile_players.lua", "user", { WG = WG })
	hud.widget:Initialize()
	list.widget:Initialize()
	hud.widget:Update()
	list.widget:Update()
	check("together: folded at the start", WG.mobilePlayers.rect(), nil)
	WG.mobileHud.setPlayers(true)
	list.widget:Update()
	local r = WG.mobilePlayers.rect()
	check("together: Players opens the list", r ~= nil)
	check("together: the HUD sees a tap on the list as on it", WG.mobileHud.onPlayerList((r[1] + r[3]) / 2, (r[2] + r[4]) / 2))
	check("together: and a tap on the map as off it", WG.mobileHud.onPlayerList(VSX / 2, VSY / 2), false)
	-- a mouse press on the map folds it (in Update)
	hud.widget:MousePress(VSX / 2, VSY / 2, 1)
	hud.widget:MouseRelease(VSX / 2, VSY / 2, 1)
	hud.widget:Update()
	list.widget:Update()
	check("together: a map press folds it", WG.mobileHud.playersOpen() == false and WG.mobilePlayers.rect() == nil)
	list.widget:Shutdown()
	hud.widget:Shutdown()
end

--------------------------------------------------------------------------------
-- Mobile HUD: typing in chat (docs/touch.md, Chat)

-- BAR's chat as far as the HUD sees it: the line opens on Return and closes on Escape
local function fakeChat()
	local chat = { open = false, hidden = true }
	chat.api = {
		isInputActive = function() return chat.open end,
		setHide = function(v) chat.hidden = v end,
		getHide = function() return chat.hidden end,
	}
	chat.key = function(name)
		if name == "return" then
			chat.open = true
		elseif name == "escape" then
			chat.open = false
		end
	end
	return chat
end

local function tapAt(env, x, y)
	env.widget:MousePress(x, y, 1)
	env.widget:MouseRelease(x, y, 1)
end

do
	-- user path: Spring.TouchKey presses the keys
	local chat = fakeChat()
	local keys, keyboard = {}, {}
	local WG = { chat = chat.api }
	local env = load("widgets/mobile_hud.lua", "user", { WG = WG, spring = function(S)
		S.TouchKey = function(name)
			keys[#keys + 1] = name
			chat.key(name)
			return true
		end
		S.TouchKeyboard = function(show)
			keyboard[#keyboard + 1] = show
		end
	end })
	env.widget:Initialize()
	env.widget:Update()
	local x, y = WG.mobileHud.button("chat")
	check("chat, user: a Chat block in the top bar", x ~= nil)
	local mx = WG.mobileHud.button("menu")
	check("chat, user: left of Menu", x ~= nil and mx ~= nil and x < mx)
	check("chat, user: can type", WG.mobileHud.canType(), true)
	tapAt(env, x, y)
	check("chat, user: a tap presses Return", keys[1], "return")
	check("chat, user: BAR's line is open", WG.mobileHud.chatInputActive(), true)
	check("chat, user: the log unfolds with it", WG.mobileHud.chatOpen() == true and chat.hidden == false)
	check("chat, user: no keyboard before the line opened", #keyboard, 0)
	env.widget:Update()
	check("chat, user: the keyboard shows with the open line", keyboard[1], true)
	env.widget:Update()
	check("chat, user: asked once", #keyboard, 1)
	env.widget:DrawScreen()
	tapAt(env, x + 2, y)
	check("chat, user: a second tap presses Escape", keys[2], "escape")
	check("chat, user: the line is closed", WG.mobileHud.chatInputActive(), false)
	check("chat, user: nothing else pressed", #keys, 2)
	env.widget:Update()
	check("chat, user: the keyboard hides with it", keyboard[2], false)
	-- BAR closes the line itself (Return sent it): the keyboard follows
	chat.open = true
	env.widget:Update()
	chat.open = false
	env.widget:Update()
	check("chat, user: follows BAR's line however it changes", keyboard[3] == true and keyboard[4] == false)
	chat.open = true
	env.widget:Update()
	env.widget:Shutdown()
	check("chat, user: shutdown hides the keyboard", keyboard[#keyboard], false)
end

do
	-- BAR's chat loads after the HUD: the block comes when it does
	local WG = {}
	local env = load("widgets/mobile_hud.lua", "user", { WG = WG, spring = function(S)
		S.TouchKey = function() return true end
	end })
	env.widget:Initialize()
	check("chat, late: no block without BAR's chat", WG.mobileHud.button("chat"), nil)
	WG.chat = fakeChat().api
	env.widget:Update()
	check("chat, late: the block once BAR's chat runs", WG.mobileHud.button("chat") ~= nil)
	env.widget:Shutdown()
end

do
	-- user path on an engine without Spring.TouchKey: no way to press Return, no block
	local WG = { chat = fakeChat().api }
	local env = load("widgets/mobile_hud.lua", "user", { WG = WG, spring = function(S)
		rawset(S, "TouchKey", false)
	end })
	env.widget:Initialize()
	env.widget:Update()
	check("chat, no TouchKey, user: no Chat block", WG.mobileHud.button("chat"), nil)
	check("chat, no TouchKey, user: cannot type", WG.mobileHud.canType(), false)
	env.widget:Shutdown()
end

do
	-- game widget on an engine without Spring.TouchKey: emulated Return and Escape
	local chat = fakeChat()
	local emulated = {}
	local dbg = setmetatable({
		emulateKeyPress = function(k) emulated[#emulated + 1] = "down " .. k end,
		emulateKeyRelease = function(k)
			emulated[#emulated + 1] = "up " .. k
			chat.key(k == 13 and "return" or k == 27 and "escape" or nil)
		end,
	}, { __index = debug })
	local WG = { chat = chat.api }
	local env = load("widgets/mobile_hud.lua", "game", { WG = WG, debug = dbg, spring = function(S)
		rawset(S, "TouchKey", false)
	end })
	env.widget:Initialize()
	env.widget:Update()
	local x, y = WG.mobileHud.button("chat")
	check("chat, game: a Chat block", x ~= nil)
	tapAt(env, x, y)
	check("chat, game: Return emulated, pressed then released", table.concat(emulated, ","), "down 13,up 13")
	check("chat, game: BAR's line is open", WG.mobileHud.chatInputActive(), true)
	tapAt(env, x + 2, y)
	check("chat, game: Escape emulated", emulated[3] == "down 27" and emulated[4] == "up 27")
	env.widget:Shutdown()
end

print(string.format("%d passed, %d failed", passes, failures))
if failures > 0 then
	os.exit(1)
end
