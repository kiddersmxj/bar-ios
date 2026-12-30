-- BAR Mobile's player list for official rooms: folded until the game menu's Players
-- opens it, then a phone sized panel above the order row on the right.
--
-- Runs only as a BAR user widget (or with TouchDirect 1). A user widget may not switch
-- BAR's widgets during a game, so Mobile HUD cannot fold BAR's AdvPlayersList live as it
-- does as a game widget; this one takes the place of AdvPlayersList and its clock line
-- (GetInfo `replaces`) and folds itself. It reads Mobile HUD's playersOpen each frame;
-- without Mobile HUD (TouchHUD 0) it stays open. Docs: docs/touch-controls.md, Touch as
-- BAR user widgets.
--
-- WG.advplayerlist_api is answered for the BAR widgets that stack on the list (the music
-- bar, Clearmapmarks, Player-TV): GetPosition gives the open panel, or a rect at the top
-- edge with no height while folded, so what sits on it is off screen. The setters BAR's
-- options call are kept and do nothing.

local widget = widget ---@type Widget

-- BAR's sandbox gives a user widget a `debug` with only traceback and getinfo
-- (luaui/barwidgets.lua at 2e6272b); a game widget has the whole library.
local USER_PATH = rawget(debug, "getlocal") == nil or Spring.GetConfigInt("TouchDirect", 0) == 1

function widget:GetInfo()
	return {
		name = "Mobile Players",
		desc = "Phone player list, folded until the game menu opens it (official rooms)",
		author = "kiddersmxj",
		date = "2026-12-29",
		license = "GNU GPL, v2 or later",
		layer = -4, -- where BAR's AdvPlayersList sits
		enabled = true,
		replaces = USER_PATH and { "AdvPlayersList", "AdvPlayersList Game Info" } or nil,
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local floor, max, min = math.floor, math.max, math.min

local WIDTH_PT = 210
local ROW_PT = 20
local MIN_ROW_PT = 14
local HEADER_PT = 24
local PAD_PT = 8
local GAP_PT = 6 -- between ally teams
local REFRESH = 1 -- seconds between reads of the teams while open

local vsx, vsy = Spring.GetViewGeometry()
local rows = {}       -- { kind = "team"|"gap"|"specs", name, color, status, dim, me }
local refreshAt = 0
local rect            -- open panel { x0, y0, x1, y1 }, or nil before the first layout
local rowH = 0
local lastOpen

local function isOpen()
	local hud = WG.mobileHud
	if hud and hud.playersOpen then
		return hud.playersOpen() and true or false
	end
	return true
end

--------------------------------------------------------------------------------
-- who plays

local function teamName(teamID, isAI)
	if isAI then
		local _, name, _, shortName = Spring.GetAIInfo(teamID)
		return (name and name ~= "" and name or shortName or "AI"), nil
	end
	local names, active, ping = {}, false, nil
	for _, pid in ipairs(Spring.GetPlayerList(teamID) or {}) do
		local name, act, spec, _, _, pingTime = Spring.GetPlayerInfo(pid, false)
		if name and not spec then
			names[#names + 1] = name
			if act then
				active = true
				ping = max(ping or 0, pingTime or 0)
			end
		end
	end
	if #names == 0 then
		return "Team " .. teamID, nil, false
	end
	return table.concat(names, ", "), ping, active
end

local function readRows()
	local out = {}
	local myTeam = Spring.GetMyTeamID()
	local myAlly = Spring.GetMyAllyTeamID()
	local gaia = Spring.GetGaiaTeamID and Spring.GetGaiaTeamID()
	local allies = Spring.GetAllyTeamList() or {}
	-- the player's own ally team first, then the others in order
	table.sort(allies, function(a, b)
		if (a == myAlly) ~= (b == myAlly) then
			return a == myAlly
		end
		return a < b
	end)
	for _, ally in ipairs(allies) do
		local first = true
		for _, tid in ipairs(Spring.GetTeamList(ally) or {}) do
			if tid ~= gaia then
				local _, _, isDead, isAI = Spring.GetTeamInfo(tid, false)
				local name, ping, active = teamName(tid, isAI)
				local status
				if isDead then
					status = "out"
				elseif isAI then
					status = "AI"
				elseif not active then
					status = "left"
				elseif tid == myTeam then
					status = "you"
				elseif ping then
					status = floor(ping * 1000 + 0.5) .. " ms"
				end
				if first and #out > 0 then
					out[#out + 1] = { kind = "gap" }
				end
				first = false
				local r, g, b = Spring.GetTeamColor(tid)
				out[#out + 1] = {
					kind = "team", team = tid, name = name, status = status,
					color = { r or 1, g or 1, b or 1, 1 }, dim = isDead or (not isAI and not active),
					me = tid == myTeam,
				}
			end
		end
	end
	local specs = 0
	for _, pid in ipairs(Spring.GetPlayerList() or {}) do
		local _, active, spec = Spring.GetPlayerInfo(pid, false)
		if spec and active then
			specs = specs + 1
		end
	end
	if specs > 0 then
		out[#out + 1] = { kind = "specs", name = specs .. (specs == 1 and " spectator" or " spectators") }
	end
	return out
end

--------------------------------------------------------------------------------
-- layout: right edge of the safe area, above the docked order row (as the 0.29 override
-- of BAR's list), under the top bar

local function layout()
	local pt = ui.pt
	local s = ui.safe()
	local bottom = s.bottom + pt(ui.cellPoints() + 11) + pt(4)
	local topLimit = vsy - s.top - pt(48) -- clear of the top bar
	local teamRows, gaps = 0, 0
	for _, r in ipairs(rows) do
		if r.kind == "gap" then
			gaps = gaps + 1
		else
			teamRows = teamRows + 1
		end
	end
	local fixed = pt(PAD_PT) * 2 + pt(HEADER_PT) + gaps * pt(GAP_PT)
	local room = topLimit - bottom - fixed
	rowH = pt(ROW_PT)
	if teamRows > 0 and rowH * teamRows > room then
		rowH = max(pt(MIN_ROW_PT), floor(room / teamRows))
	end
	local h = fixed + teamRows * rowH
	local x1 = vsx - s.right
	rect = { x1 - pt(WIDTH_PT), bottom, x1, min(topLimit, bottom + h) }
	-- names cut to the room left beside the chip and the status, once per layout
	local pad = pt(PAD_PT)
	local size = rowH >= pt(ROW_PT) and 13 or 11
	for _, r in ipairs(rows) do
		if r.name then
			local textX = rect[1] + pad + (r.kind == "team" and (floor(rowH * 0.5) + pt(6)) or 0)
			local statusW = r.status and (ui.textWidth(r.status, 11, 1) + pt(6)) or 0
			local room = x1 - pad - statusW - textX
			local name = r.name
			while #name > 1 and ui.textWidth(name, size, 2) > room do
				name = name:sub(1, #name - 1)
			end
			r.shown, r.size, r.textX = name, size, textX
		end
	end
end

local function refresh()
	rows = readRows()
	layout()
	refreshAt = ui.now() + REFRESH
end

-- BAR's widgetScale formula (gui_advplayerslist.lua), for the widgets that size by it
local function widgetScale()
	return (vsy / 980) * (1 + ((vsx / vsy) * 0.065))
end

local function position()
	local sc = widgetScale()
	if isOpen() and rect then
		return { rect[4], rect[1], rect[2], rect[3], sc, rect[3], false }
	end
	local x0 = rect and rect[1] or vsx - ui.pt(WIDTH_PT)
	return { vsy, x0, vsy, vsx, sc, vsx, false }
end

--------------------------------------------------------------------------------
-- drawing

local function clock()
	local secs = floor(Spring.GetGameFrame() / 30)
	return string.format("%d:%02d", floor(secs / 60), secs % 60)
end

local function draw()
	local pt = ui.pt
	local x0, y0, x1, y1 = rect[1], rect[2], rect[3], rect[4]
	ui.panel(x0, y0, x1, y1)
	local pad = pt(PAD_PT)
	local y = y1 - pad - pt(HEADER_PT) / 2
	ui.text("Players", x0 + pad, y, 14, { font = 2, color = ui.color.gold })
	ui.text(clock(), x1 - pad, y, 13, { font = 1, color = ui.color.text, align = "r" })
	y = y1 - pad - pt(HEADER_PT)
	for _, r in ipairs(rows) do
		if r.kind == "gap" then
			local gy = y - pt(GAP_PT) / 2
			gl.Color(1, 1, 1, 0.15)
			gl.Rect(x0 + pad, gy, x1 - pad, gy + 1)
			y = y - pt(GAP_PT)
		else
			local cy = y - rowH / 2
			if y - rowH < y0 + pad - 1 then
				break -- more rows than room even at the smallest size
			end
			if r.kind == "team" then
				local chip = floor(rowH * 0.5)
				local c = r.color
				gl.Color(c[1], c[2], c[3], r.dim and 0.4 or 1)
				gl.Rect(x0 + pad, cy - chip / 2, x0 + pad + chip, cy + chip / 2)
			end
			local col = r.dim and ui.color.dimText or (r.me and ui.color.white or ui.color.text)
			if r.kind == "specs" then
				col = ui.color.dimText
			end
			ui.text(r.shown or r.name, r.textX or (x0 + pad), cy, r.size or 13, { font = 2, color = col })
			if r.status then
				ui.text(r.status, x1 - pad, cy, 11, { font = 1, color = ui.color.dimText, align = "r" })
			end
			y = y - rowH
		end
	end
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------

local api = {
	GetPosition = position,
	GetScale = function() return 1 end,
	SetScale = function() end,
	GetAlwaysHideSpecs = function() return false end,
	SetAlwaysHideSpecs = function() end,
	GetAbsoluteResbars = function() return false end,
	SetAbsoluteResbars = function() end,
	GetModuleActive = function() return false end,
	SetModuleActive = function() end,
}

function widget:Initialize()
	if not USER_PATH then
		-- the game widget way keeps BAR's own list, folded by Mobile HUD
		widgetHandler:RemoveWidget()
		return
	end
	refresh()
	-- the engine's own player roster (ShowPlayerInfo), which BAR's AdvPlayersList turns
	-- off the same way; without it the roster's header stood in the bottom right corner
	if Spring.GetConfigInt("ShowPlayerInfo", 1) == 1 then
		Spring.SendCommands("info 0")
	end
	WG.advplayerlist_api = api
	WG.mobilePlayers = {
		isOpen = isOpen,
		rect = function() return isOpen() and rect or nil end,
		rows = function() return rows end,
		refresh = refresh,
	}
	-- a tap on the open list keeps it open and does not reach the map
	ui.registerPanel({
		name = "players",
		z = 5,
		rect = function() return isOpen() and rect or nil end,
		tap = function() end,
	})
end

function widget:Shutdown()
	if not USER_PATH then
		return
	end
	ui.unregisterPanel("players")
	if WG.advplayerlist_api == api then
		WG.advplayerlist_api = nil
	end
	WG.mobilePlayers = nil
end

function widget:ViewResize()
	vsx, vsy = Spring.GetViewGeometry()
	layout()
end

function widget:PlayerChanged()
	refresh()
end

function widget:PlayerAdded()
	refresh()
end

function widget:PlayerRemoved()
	refresh()
end

function widget:TeamDied()
	refresh()
end

function widget:Update()
	local open = isOpen()
	if open and (open ~= lastOpen or ui.now() >= refreshAt) then
		refresh()
	end
	lastOpen = open
end

function widget:DrawScreen()
	if not rect or not isOpen() or Spring.IsGUIHidden() then
		return
	end
	draw()
end
