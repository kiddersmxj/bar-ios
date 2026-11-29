-- BAR's HUD laid out for a phone held in landscape.
--
-- Works with BAR's own widgets and the BAR Mobile copies of a few of them, which
-- read the safe area from Include/mobile_safe.lua. This widget adds what BAR has
-- no switch for:
--   * Chat folds into a Chat button with an unread count. Tap opens the chat
--     lines (BAR's chat widget, WG.chat.setHide), tap again folds it.
--   * The player list folds into a Players button, under the Chat one. Tap
--     brings back BAR's list, its clock line and music bar; tap again folds them.
--   * The build menu is a drawer (the BAR Mobile grid menu asks
--     WG.mobileHud.buildMenuOpen): it slides up when a builder or factory is
--     selected and goes down when none is; the Build touch button lowers and
--     raises it in between, to clear the map.
--   * BAR's minimap is made smaller (MinimapMaxHeight); the BAR Mobile copy of
--     gui_minimap.lua places it in the safe area. If the PIP minimap runs instead
--     (phone_widget_set.lua keeps it off), it is placed through its own
--     WG.minimap.setExternalFrame.
--   * The engine's clock, speed and fps readouts (top right corner) are off.
--   * The mouse cursor is hidden: on a touch screen it only marks where the
--     last finger lifted.
--   * TouchNotchMask 1 (island on the left) or 2 (right) draws the iPhone 15's
--     Dynamic Island, rounded corners and home indicator over everything, so a
--     desktop test shows what the phone would hide.
--
-- TouchHUD 0 turns all of it off. Sizes and the reasons: docs/touch-controls.md,
-- Phone layout.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile HUD",
		desc = "Phone layout: folds chat and the player list into buttons, makes the build menu a drawer, hides the cursor",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -1999997, -- input before BAR's panels, just behind the touch buttons
		enabled = true,
		handler = true, -- the real widget handler: folding the player list switches widgets

	}
end

local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")

local spGetConfigInt = Spring.GetConfigInt
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitDefID = Spring.GetUnitDefID

-- folded with the player list; BAR's list and the clock line that stacks on it.
-- (Player-TV is kept off on the phone by phone_widget_set.lua.)
local PLAYER_WIDGETS = { "AdvPlayersList", "AdvPlayersList Game Info" }

-- every cursor file BAR and its gadgets load (luaui/widgets/gui_cursor.lua and
-- the cursor gadgets); each is swapped for a transparent one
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

-- Bump when the once-per-write-dir defaults change, so they apply again.
local DEFAULTS_VERSION = 1

local enabled = spGetConfigInt("TouchHUD", 1) == 1
local hideCursor = spGetConfigInt("TouchHideCursor", 1) == 1

local vsx, vsy = Spring.GetViewGeometry()
local safe = mobileSafe.get()

-- state kept in the widget config
local appliedVersion = 0

-- state for this game: every game starts with chat and the player list folded
local playersOpen = false
local chatOpen = false
local unread = 0
local buildOpen = false
local buttons = {}
local pressed, pressedAt
local cursorCheckAt = 0
local started = false

local function now()
	return os.clock()
end

--------------------------------------------------------------------------------
-- player list

-- The engine's own clock, speed and fps readouts sit in the top right corner, under
-- the rounded corner and the menu button. BAR's Game Info turns them off while it runs
-- and back on when it stops, which folding the list does; so they go off again just
-- after (widget switches are queued). The app shows fps already.
local readoutsOffAt

local function setPlayers(open)
	playersOpen = open
	readoutsOffAt = now() + 0.2
	for _, name in ipairs(PLAYER_WIDGETS) do
		if open then
			widgetHandler:EnableWidget(name)
		else
			widgetHandler:DisableWidget(name)
		end
	end
	-- the music keeps playing; only its bar on the list is folded (BAR's own switch)
	if WG.music and WG.music.SetShowGui then
		WG.music.SetShowGui(open)
	end
end

--------------------------------------------------------------------------------
-- chat

local function setChat(open)
	chatOpen = open
	if open then
		unread = 0
	end
	if WG.chat and WG.chat.setHide then
		WG.chat.setHide(not open)
	end
end

-- lines a player would want to know about: chat from people and map marks
local COUNTED = { [1] = true, [2] = true, [3] = true }
local function chatProcessor(_, lineType, _, _, text)
	if not chatOpen and COUNTED[lineType] then
		unread = unread + 1
	end
	return text
end

--------------------------------------------------------------------------------
-- build drawer

local canBuild = {}
for udid, ud in pairs(UnitDefs) do
	if ud.buildOptions and #ud.buildOptions > 0 then
		canBuild[udid] = true
	end
end

local function selectionCanBuild()
	for _, uid in ipairs(spGetSelectedUnits()) do
		if canBuild[spGetUnitDefID(uid) or -1] then
			return true
		end
	end
	return false
end

-- up when a selection that can build is made, down when it is gone; the Build
-- touch button lowers and raises it in between
local couldBuild = false
function widget:SelectionChanged()
	local can = selectionCanBuild()
	if can ~= couldBuild then
		buildOpen = can
	end
	couldBuild = can
end

--------------------------------------------------------------------------------
-- cursor

local function blankCursors()
	for _, name in ipairs(CURSORS) do
		Spring.ReplaceMouseCursor(name, BLANK_CURSOR, false)
	end
end

--------------------------------------------------------------------------------
-- buttons: 44 pt tall (Apple's minimum target, 7.3 mm), labels 16 pt (cap height
-- about 2 mm on the phone)

local function layout()
	vsx, vsy = Spring.GetViewGeometry()
	safe = mobileSafe.get()
	local ppp = safe.ppp
	local h = math.floor(44 * ppp + 0.5)
	local fontSize = 16 * ppp
	local font = WG.fonts and WG.fonts.getFont(2)
	local function width(label)
		local tw = font and font:GetTextWidth(label) * fontSize or #label * fontSize * 0.55
		return math.max(h, math.floor(tw + 24 * ppp + 0.5))
	end
	local margin = math.floor(6 * ppp + 0.5)
	buttons = {}

	-- Chat: top left, right of the minimap, level with its top
	local mmRight = safe.left
	if minimapFrame then
		mmRight = minimapFrame[3]
	else
		local mmx, _, mmw = Spring.GetMiniMapGeometry()
		if mmx and mmw then
			mmRight = math.max(mmRight, mmx + mmw)
		end
	end
	-- Chat and Players: a column right of the minimap, from the top. The bottom right
	-- belongs to the idle builders icon and the touch buttons, the left column under
	-- the minimap to the build drawer.
	local x0 = mmRight + margin
	local top = vsy - safe.top
	buttons.chat = {
		x0 = x0, y0 = top - h, x1 = x0 + width("Chat"), y1 = top,
		label = "Chat", fontSize = fontSize,
	}
	buttons.players = {
		x0 = x0, y0 = top - 2 * h - margin, x1 = x0 + math.max(width("Players"), width("Hide")), y1 = top - h - margin,
		label = playersOpen and "Hide" or "Players", fontSize = fontSize,
	}
end

--------------------------------------------------------------------------------
-- minimap: BAR's PIP minimap fills a frame another widget gives it

local minimapFrame -- { l, b, r, t } as last given
local engineMinimapAt -- when to place the engine minimap ourselves (no minimap widget)
local function placeMinimap()
	local mm = WG.minimap
	local pip = mm and mm.setExternalFrame and mm.isPipMinimapActive and mm.isPipMinimapActive()
	if not pip and mm then
		-- BAR's Minimap widget (the BAR Mobile copy) places it
		minimapFrame = nil
		return
	end
	local ppp = safe.ppp
	local maxH = Spring.GetConfigFloat("MinimapMaxHeight", 0.22) * vsy
	local ratio = Game.mapX / Game.mapY
	local maxW = 0.25 * vsx
	if WG.topbar and WG.topbar.GetPosition then
		local tb = WG.topbar.GetPosition()
		if tb and tb[1] then
			maxW = math.min(maxW, tb[1] - safe.left - 6 * ppp)
		end
	end
	local w = math.floor(math.min(maxH * ratio, maxW))
	local h = math.floor(w / ratio)
	local l, t = safe.left, vsy - safe.top
	local f = minimapFrame
	if f and f[1] == l and f[2] == t - h and f[3] == l + w and f[4] == t then
		return
	end
	if not pip then
		-- No minimap widget at all: a write dir from before the phone widget set has
		-- BAR's Minimap switched off (the PIP minimap turned it off when it ran, and
		-- that is saved), so the engine draws its own at the top left corner. Place
		-- that one, once the widgets have had a few frames to start.
		if not engineMinimapAt or now() < engineMinimapAt then
			return
		end
		minimapFrame = { l, t - h, l + w, t }
		Spring.SendCommands(string.format("minimap geometry %d %d %d %d", l, vsy - t, w, h))
		return
	end
	minimapFrame = { l, t - h, l + w, t }
	mm.setExternalFrame(l, t - h, l + w, t, h)
end

local function hit(x, y)
	for name, b in pairs(buttons) do
		if x >= b.x0 and x <= b.x1 and y >= b.y0 and y <= b.y1 then
			return name, b
		end
	end
end

--------------------------------------------------------------------------------
-- notch mask for desktop tests: the iPhone 15 in landscape, in points

local function drawMask(side)
	local ppp = mobileSafe.pixelsPerPoint(vsy)
	local function circleFan(cx, cy, r, a0, a1, outer)
		-- fills between the arc and the square corner `outer` sits in
		gl.BeginEnd(GL.TRIANGLE_FAN, function()
			gl.Vertex(outer[1], outer[2])
			for i = 0, 16 do
				local a = a0 + (a1 - a0) * i / 16
				gl.Vertex(cx + math.cos(a) * r, cy + math.sin(a) * r)
			end
		end)
	end
	gl.Color(0, 0, 0, 1)
	local r = 55 * ppp -- the display's corner radius
	circleFan(r, r, r, math.pi, math.pi * 1.5, { 0, 0 })
	circleFan(vsx - r, r, r, math.pi * 1.5, math.pi * 2, { vsx, 0 })
	circleFan(vsx - r, vsy - r, r, 0, math.pi * 0.5, { vsx, vsy })
	circleFan(r, vsy - r, r, math.pi * 0.5, math.pi, { 0, vsy })
	-- Dynamic Island: 37 x 126 pt in landscape, 11 pt in from the edge, centred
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
	-- home indicator: 134 x 5 pt, 8 pt above the bottom edge
	gl.Color(1, 1, 1, 0.8)
	gl.Rect(vsx / 2 - 67 * ppp, 8 * ppp, vsx / 2 + 67 * ppp, 13 * ppp)
	-- the safe area's edges, thin, so a test screenshot shows the line nothing may cross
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
-- call-ins

function widget:Initialize()
	if not enabled then
		widgetHandler:RemoveWidget()
		return
	end
	WG.mobileHud = {
		buildMenuOpen = function()
			return buildOpen
		end,
		toggleBuildMenu = function()
			buildOpen = not buildOpen and selectionCanBuild()
		end,
		safeArea = function()
			return mobileSafe.get()
		end,
		chatOpen = function()
			return chatOpen
		end,
		setChat = setChat,
		playersOpen = function()
			return playersOpen
		end,
		setPlayers = setPlayers,
		unread = function()
			return unread
		end,
		-- for scripted tests: a button's centre in pixels
		button = function(name)
			local b = buttons[name]
			if b then
				return (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2
			end
		end,
	}
	if WG.chat and WG.chat.addChatProcessor then
		WG.chat.addChatProcessor("mobile_hud", chatProcessor)
	end
	setChat(false)
	if hideCursor then
		blankCursors()
	end
	layout()
	Spring.Echo(string.format("Mobile HUD: safe area left %d right %d top %d bottom %d px (%.2f px per pt)",
		safe.left, safe.right, safe.top, safe.bottom, safe.ppp))
end

function widget:Shutdown()
	if WG.chat then
		if WG.chat.removeChatProcessor then
			WG.chat.removeChatProcessor("mobile_hud")
		end
		if WG.chat.setHide then
			WG.chat.setHide(false)
		end
	end
	if not playersOpen then
		for _, name in ipairs(PLAYER_WIDGETS) do
			widgetHandler:EnableWidget(name)
		end
	end
	if minimapFrame and WG.minimap and WG.minimap.setExternalFrame then
		WG.minimap.setExternalFrame() -- back to its own place
	end
	if hideCursor and WG.cursors and WG.cursors.setcursor then
		WG.cursors.setcursor(WG.cursors.getcursor()) -- BAR's cursor set back
	end
	WG.mobileHud = nil
end

function widget:ViewResize()
	minimapFrame = nil
	layout()
	cursorCheckAt = 0
end

function widget:Update()
	local t = now()
	if not started then
		-- after every widget has loaded: the list's widgets save their own on/off
		-- state, so fold them for this game
		started = true
		setPlayers(playersOpen)
		-- see placeMinimap: bring BAR's Minimap back if a saved config has it off
		if not WG.minimap then
			widgetHandler:EnableWidget("Minimap")
		end
		engineMinimapAt = now() + 1
	end
	-- BAR's Cursor widget swaps its set in over several frames after a resize or a
	-- settings change; a swap to the same file is free, so check twice a second
	if hideCursor and t >= cursorCheckAt then
		cursorCheckAt = t + 0.5
		blankCursors()
	end
	-- BAR's chat may start after this widget; keep it folded
	if WG.chat and WG.chat.getHide and WG.chat.getHide() == chatOpen then
		WG.chat.setHide(not chatOpen)
		if WG.chat.addChatProcessor then
			WG.chat.addChatProcessor("mobile_hud", chatProcessor)
		end
	end
	if readoutsOffAt and t >= readoutsOffAt then
		readoutsOffAt = nil
		Spring.SendCommands("clock 0", "speed 0", "fps 0")
	end
	if WG.music and WG.music.GetShowGui and WG.music.GetShowGui() ~= playersOpen then
		WG.music.SetShowGui(playersOpen)
	end
	if appliedVersion < DEFAULTS_VERSION then
		-- a smaller minimap: 0.22 of the view tall instead of BAR's 0.32 (14 mm on the phone)
		Spring.SetConfigFloat("MinimapMaxHeight", 0.22)
		appliedVersion = DEFAULTS_VERSION
	end
	placeMinimap()
	layout()
end

function widget:IsAbove(x, y)
	return hit(x, y) ~= nil
end

function widget:MousePress(x, y, button)
	local name = hit(x, y)
	if not name then
		return false
	end
	pressed, pressedAt = name, now()
	return true
end

function widget:MouseRelease(x, y, button)
	local name = hit(x, y)
	if name and name == pressed then
		if name == "chat" then
			setChat(not chatOpen)
		elseif name == "players" then
			setPlayers(not playersOpen)
		end
	end
	return false
end

local function drawButton(b, lit, isPressed, ppp)
	local x0, y0, x1, y1 = b.x0, b.y0, b.x1, b.y1
	if isPressed then
		gl.Color(1, 1, 1, 0.45)
	elseif lit then
		gl.Color(0.95, 0.72, 0.15, 0.75)
	else
		gl.Color(0.05, 0.06, 0.08, 0.55)
	end
	gl.Rect(x0, y0, x1, y1)
	gl.Color(1, 1, 1, lit and 0.6 or 0.22)
	gl.LineWidth(1.5 * ppp)
	gl.BeginEnd(GL.LINE_LOOP, function()
		gl.Vertex(x0, y0)
		gl.Vertex(x1, y0)
		gl.Vertex(x1, y1)
		gl.Vertex(x0, y1)
	end)
	gl.LineWidth(1)
	local font = WG.fonts and WG.fonts.getFont(2)
	if font then
		font:Begin()
		font:SetTextColor(1, 1, 1, 1)
		font:Print(b.label, (x0 + x1) / 2, (y0 + y1) / 2, b.fontSize, "cvo")
		font:End()
	end
end

function widget:DrawScreen()
	local ppp = safe.ppp
	local t = now()
	if buttons.chat then
		local b = buttons.chat
		drawButton(b, chatOpen, pressed == "chat" and t - pressedAt < 0.18, ppp)
		if unread > 0 and not chatOpen then
			-- unread count: a red dot on the top right corner
			local r = 11 * ppp
			local cx, cy = b.x1 - r * 0.6, b.y1 - r
			gl.Color(0.85, 0.15, 0.12, 1)
			gl.BeginEnd(GL.TRIANGLE_FAN, function()
				gl.Vertex(cx, cy)
				for i = 0, 20 do
					local a = i / 20 * math.pi * 2
					gl.Vertex(cx + math.cos(a) * r, cy + math.sin(a) * r)
				end
			end)
			local font = WG.fonts and WG.fonts.getFont(2)
			if font then
				font:Begin()
				font:SetTextColor(1, 1, 1, 1)
				font:Print(unread > 9 and "9+" or tostring(unread), cx, cy, 13 * ppp, "cvo")
				font:End()
			end
		end
	end
	if buttons.players then
		drawButton(buttons.players, playersOpen, pressed == "players" and t - pressedAt < 0.18, ppp)
	end
	gl.Color(1, 1, 1, 1)
end

-- the mask goes over everything, BAR's own panels included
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
