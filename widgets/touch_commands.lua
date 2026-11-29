-- Touch command buttons and control group chips for BAR on iPhone.
--
-- A column of icon buttons on the right edge, in reach of the right thumb in
-- landscape, showing only what the selection can do:
--   nothing selected   Army, Idle builder, Box select
--   units selected     Fight, Move, Patrol (combat units), Repair, Reclaim
--                      (builders), Repeat (factories), Build (builders, when the
--                      HUD has a build drawer), Stop, Queue, Box, Deselect
--   building armed     Place, Rotate, Queue, Cancel
--   other order armed  that order lit, Queue, Cancel
-- Icons are BAR's own command cursors and group icons, read from the BAR
-- archive. A row of numbered chips beside the column holds the control groups:
-- tap selects, a second tap centres the camera, a long press stores the
-- selection, "+" makes a new group.
--
-- Touch Input routes taps on these straight here (WG.touchCommands.tap), so a
-- button press never moves the cursor: a parked build ghost stays put. With a
-- mouse they work as clicks. docs/touch-controls.md has the reasoning.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Touch Commands",
		desc = "Context command buttons and control group chips for phones",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -1999998, -- ahead of SmartSelect so a button tap never starts a box
		enabled = true,
		handler = true, -- the real handler, to ask whether BAR's interface is under a finger
	}
end

local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetSelectedUnitsCount = Spring.GetSelectedUnitsCount
local spSelectUnitArray = Spring.SelectUnitArray
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spSetActiveCommand = Spring.SetActiveCommand
local spGetActiveCommand = Spring.GetActiveCommand
local spGetActiveCmdDescs = Spring.GetActiveCmdDescs
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetUnitPosition = Spring.GetUnitPosition
local spGetConfigFloat = Spring.GetConfigFloat
local spGetGroupList = Spring.GetGroupList
local spGetGroupUnits = Spring.GetGroupUnits
local spSetUnitGroup = Spring.SetUnitGroup
local spGetUnitGroup = Spring.GetUnitGroup
local spSendCommands = Spring.SendCommands
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

local emulateKeyPress = debug.emulateKeyPress
local emulateKeyRelease = debug.emulateKeyRelease
local emulateMousePress = debug.emulateMousePress
local emulateMouseRelease = debug.emulateMouseRelease

-- debug.emulateKey* take SDL 1.2 keysyms, as BAR's keysym.h.lua lists them.
-- KEYSYMS is not a global in BAR's widget environment.
local KEY_LSHIFT = 304

local vsx, vsy = Spring.GetViewGeometry()
local buttons, chips = {}, {}
local queueHeld = false
local boxMode = false
local timer0 = spGetTimer()
local pressed, pressT -- the button or chip under a finger, for the pressed look

local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

--------------------------------------------------------------------------------
-- unit classes, worked out once from UnitDefs

local isArmy, isBuilder, isCommander, isFactory = {}, {}, {}, {}
for udid, ud in pairs(UnitDefs) do
	local mobile = ud.canMove and not ud.isFactory
	if ud.customParams and ud.customParams.iscommander then
		isCommander[udid] = true
	end
	if ud.isBuilder and mobile then
		isBuilder[udid] = true
	end
	if ud.isFactory then
		isFactory[udid] = true
	end
	if mobile and not ud.isBuilder and ud.weapons and #ud.weapons > 0 then
		isArmy[udid] = true
	end
end

local function myUnits(filter)
	local out = {}
	for _, uid in ipairs(spGetTeamUnits(spGetMyTeamID()) or {}) do
		local udid = spGetUnitDefID(uid)
		if udid and filter[udid] then
			out[#out + 1] = uid
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- what the selection can do, refreshed when the selection or armed order changes

local ctx = { has = {}, sel = 0, builders = 0, combat = 0, factories = 0, buildOptions = false }

local function refreshContext()
	local has = {}
	local buildOptions = false
	for _, d in ipairs(spGetActiveCmdDescs() or {}) do
		if not d.disabled then
			has[d.id] = d
			if d.id < 0 then
				buildOptions = true
			end
		end
	end
	local builders, combat, factories = 0, 0, 0
	local sel = spGetSelectedUnits()
	for i = 1, math.min(#sel, 200) do
		local udid = spGetUnitDefID(sel[i])
		if isBuilder[udid] then
			builders = builders + 1
		elseif isFactory[udid] then
			factories = factories + 1
		elseif isArmy[udid] then
			combat = combat + 1
		end
	end
	ctx.has, ctx.sel, ctx.builders, ctx.combat, ctx.factories = has, #sel, builders, combat, factories
	ctx.buildOptions = buildOptions
end

local function armed()
	local _, id = spGetActiveCommand()
	return id
end

local function buildArmed()
	local id = armed()
	return id ~= nil and id < 0
end

--------------------------------------------------------------------------------
-- actions

local function toggleArm(cmdID, name)
	if armed() == cmdID then
		spSetActiveCommand(nil)
	else
		spSetActiveCommand(name)
	end
end

local function stop()
	local sel = spGetSelectedUnits()
	if #sel > 0 then
		spGiveOrderToUnitArray(sel, CMD.STOP, {}, 0)
	end
end

-- idle builders first (commander included), then busy ones, one per tap
local builderCycle = 0
local function idleBuilder()
	local idle, busy = {}, {}
	for _, uid in ipairs(myUnits(isBuilder)) do
		if (spGetUnitCommandCount(uid) or 0) == 0 then
			idle[#idle + 1] = uid
		else
			busy[#busy + 1] = uid
		end
	end
	for _, uid in ipairs(busy) do
		idle[#idle + 1] = uid
	end
	if #idle == 0 then
		return
	end
	builderCycle = builderCycle % #idle + 1
	spSelectUnitArray({ idle[builderCycle] })
end

local function army()
	spSelectUnitArray(myUnits(isArmy))
end

local function setQueue(on)
	if not (emulateKeyPress and emulateKeyRelease) then
		return
	end
	if on and not queueHeld then
		emulateKeyPress(KEY_LSHIFT)
	elseif not on and queueHeld then
		emulateKeyRelease(KEY_LSHIFT)
	end
	queueHeld = on
end

-- build at the parked ghost: the cursor is there, since button taps never move it
local function placeBuilding()
	local ti = WG.touchInput
	local gx = ti and ti.ghost and ti.ghost()
	if not gx then
		return
	end
	emulateMousePress(1)
	emulateMouseRelease(1)
end

local function toggleRepeat()
	local sel = spGetSelectedUnits()
	local d = ctx.has[CMD.REPEAT]
	if #sel == 0 or not d then
		return
	end
	local on = d.params and tonumber(d.params[1]) == 1
	spGiveOrderToUnitArray(sel, CMD.REPEAT, { on and 0 or 1 }, 0)
end

local function hud()
	return WG.mobileHud
end

--------------------------------------------------------------------------------
-- icons: BAR's textures where BAR has one, simple shapes where it does not

local CUR = "anims/icexuick_200/cursor"
local GRP = "luaui/images/groupicons/"

local function line(x0, y0, x1, y1)
	gl.BeginEnd(GL.LINES, function()
		gl.Vertex(x0, y0)
		gl.Vertex(x1, y1)
	end)
end

local shapes = {}

function shapes.stop(cx, cy, r)
	gl.Color(0.95, 0.3, 0.25, 1)
	gl.Rect(cx - r * 0.55, cy - r * 0.55, cx + r * 0.55, cy + r * 0.55)
end

function shapes.cross(cx, cy, r, red)
	if red then
		gl.Color(1, 0.4, 0.35, 1)
	else
		gl.Color(1, 1, 1, 0.95)
	end
	line(cx - r * 0.55, cy - r * 0.55, cx + r * 0.55, cy + r * 0.55)
	line(cx - r * 0.55, cy + r * 0.55, cx + r * 0.55, cy - r * 0.55)
end

function shapes.cancel(cx, cy, r)
	shapes.cross(cx, cy, r, true)
end

function shapes.queue(cx, cy, r)
	gl.Color(1, 1, 1, 0.95)
	for i = -1, 1 do
		line(cx - r * 0.6, cy + i * r * 0.45, cx + r * 0.2, cy + i * r * 0.45)
	end
	line(cx + r * 0.45, cy - r * 0.2, cx + r * 0.45, cy - r * 0.7)
	line(cx + r * 0.2, cy - r * 0.45, cx + r * 0.7, cy - r * 0.45)
end

function shapes.check(cx, cy, r)
	gl.Color(0.4, 1, 0.45, 1)
	gl.BeginEnd(GL.LINE_STRIP, function()
		gl.Vertex(cx - r * 0.6, cy)
		gl.Vertex(cx - r * 0.15, cy - r * 0.5)
		gl.Vertex(cx + r * 0.65, cy + r * 0.5)
	end)
end

function shapes.rotate(cx, cy, r)
	gl.Color(1, 1, 1, 0.95)
	gl.BeginEnd(GL.LINE_STRIP, function()
		for i = 0, 20 do
			local a = math.pi * 0.25 + i / 20 * math.pi * 1.5
			gl.Vertex(cx + math.cos(a) * r * 0.55, cy + math.sin(a) * r * 0.55)
		end
	end)
	local ax, ay = cx + math.cos(math.pi * 1.75) * r * 0.55, cy + math.sin(math.pi * 1.75) * r * 0.55
	gl.BeginEnd(GL.TRIANGLES, function()
		gl.Vertex(ax - r * 0.25, ay - r * 0.05)
		gl.Vertex(ax + r * 0.2, ay - r * 0.2)
		gl.Vertex(ax + r * 0.05, ay + r * 0.28)
	end)
end

function shapes.box(cx, cy, r)
	gl.Color(0.55, 0.85, 1, 1)
	local s = r * 0.6
	local d = s / 3
	for i = 0, 2, 2 do
		local a, b = -s + i * d, -s + (i + 1) * d
		line(cx + a, cy + s, cx + b, cy + s)
		line(cx + a, cy - s, cx + b, cy - s)
		line(cx - s, cy + a, cx - s, cy + b)
		line(cx + s, cy + a, cx + s, cy + b)
	end
	line(cx + s * 2 / 3, cy + s, cx + s, cy + s)
	line(cx + s * 2 / 3, cy - s, cx + s, cy - s)
	line(cx - s, cy + s * 2 / 3, cx - s, cy + s)
	line(cx + s, cy + s * 2 / 3, cx + s, cy + s)
end

--------------------------------------------------------------------------------
-- the buttons. show(ctx) decides whether a button is there; listed in the
-- order they stack, from the bottom (nearest the thumb) up.

local function selected()
	return ctx.sel > 0 and not armed()
end

local defs = {
	-- building armed
	{ name = "Place", shape = "check", action = placeBuilding, show = buildArmed },
	{ name = "Rotate", shape = "rotate", action = function() spSendCommands("buildfacing inc") end, show = buildArmed },
	-- nothing selected
	{ name = "Army", tex = GRP .. "weapon.png", action = army,
		show = function() return ctx.sel == 0 and not armed() end },
	{ name = "Builder", tex = GRP .. "builder.png", action = idleBuilder,
		show = function() return ctx.sel == 0 and not armed() end },
	-- a selection
	{ name = "Fight", tex = CUR .. "fight_0.png", cmd = CMD.FIGHT, action = function() toggleArm(CMD.FIGHT, "fight") end,
		show = function() return ctx.has[CMD.FIGHT] and (selected() or armed() == CMD.FIGHT) end },
	{ name = "Move", tex = CUR .. "move_0.png", cmd = CMD.MOVE, action = function() toggleArm(CMD.MOVE, "move") end,
		show = function() return ctx.has[CMD.MOVE] and ctx.builders == 0 and (selected() or armed() == CMD.MOVE) end },
	{ name = "Patrol", tex = CUR .. "patrol_0.png", cmd = CMD.PATROL, action = function() toggleArm(CMD.PATROL, "patrol") end,
		show = function() return ctx.has[CMD.PATROL] and ctx.builders == 0 and ctx.factories == 0 and (selected() or armed() == CMD.PATROL) end },
	{ name = "Repair", tex = CUR .. "repair_0.png", cmd = CMD.REPAIR, action = function() toggleArm(CMD.REPAIR, "repair") end,
		show = function() return ctx.has[CMD.REPAIR] and ctx.builders > 0 and (selected() or armed() == CMD.REPAIR) end },
	{ name = "Reclaim", tex = CUR .. "reclamate_0.png", cmd = CMD.RECLAIM, action = function() toggleArm(CMD.RECLAIM, "reclaim") end,
		show = function() return ctx.has[CMD.RECLAIM] and ctx.builders > 0 and (selected() or armed() == CMD.RECLAIM) end },
	{ name = "Repeat", tex = "luaui/images/repeat.png", action = toggleRepeat,
		lit = function() local d = ctx.has[CMD.REPEAT] return d and d.params and tonumber(d.params[1]) == 1 end,
		show = function() return ctx.factories > 0 and ctx.has[CMD.REPEAT] and selected() end },
	{ name = "Build", tex = GRP .. "buildert2.png",
		action = function() local h = hud() if h and h.toggleBuildMenu then h.toggleBuildMenu() end end,
		lit = function() local h = hud() return h and h.buildMenuOpen and h.buildMenuOpen() end,
		show = function() local h = hud() return h and h.toggleBuildMenu and ctx.buildOptions and selected() end },
	{ name = "Stop", shape = "stop", action = stop, show = function() return ctx.has[CMD.STOP] and selected() end },
	-- with a selection or anything armed
	{ name = "Queue", shape = "queue", action = function() setQueue(not queueHeld) end,
		lit = function() return queueHeld end, show = function() return ctx.sel > 0 end },
	{ name = "Box", shape = "box", action = function() boxMode = not boxMode end,
		lit = function() return boxMode end, show = function() return not armed() end },
	{ name = "Cancel", shape = "cancel", action = function() spSetActiveCommand(nil) end,
		show = function() return armed() ~= nil end },
	{ name = "Deselect", shape = "cross", action = function() spSelectUnitArray({}) end, show = selected },
}

--------------------------------------------------------------------------------
-- layout, in iOS points scaled to Lua pixels. Same rule as touch_input.lua:
-- the view height is the screen's 393 pt (iPhone 15 landscape), whatever the
-- RenderScale; TouchPixelsPerPoint overrides.

local function pxPerPoint()
	local set = spGetConfigFloat("TouchPixelsPerPoint", 0)
	if set > 0 then
		return set
	end
	return vsy / spGetConfigFloat("TouchScreenHeightPoints", 393)
end

-- 44 pt buttons (Apple's minimum target, 7.3 mm) with 5 pt gaps, stacked up
-- from TouchButtonsBottom (84 pt, clear of BAR's player list) to
-- TouchButtonsTop under the screen top (44 pt, clear of BAR's menu buttons);
-- more than fit wrap into a second column to the left.
local layoutKey
local function layout()
	local visible = {}
	for _, def in ipairs(defs) do
		if def.show() then
			visible[#visible + 1] = def
		end
	end
	local key = {}
	for i, d in ipairs(visible) do
		key[i] = d.name
	end
	local groups = spGetGroupList() or {}
	local gids = {}
	for gid in pairs(groups) do
		gids[#gids + 1] = gid
	end
	table.sort(gids)
	key[#key + 1] = "|" .. table.concat(gids, ",") .. "|" .. tostring(ctx.sel > 0)
	key = table.concat(key, ",") .. vsx .. "x" .. vsy
	if key == layoutKey then
		return
	end
	layoutKey = key

	local ppp = pxPerPoint()
	local inset = spGetConfigFloat("TouchSafeInsetRight", 59) * ppp
	local size = 44 * ppp
	local gap = 5 * ppp
	local bottom = spGetConfigFloat("TouchButtonsBottom", 84) * ppp
	local top = vsy - spGetConfigFloat("TouchButtonsTop", 44) * ppp
	local perColumn = math.max(1, math.floor((top - bottom + gap) / (size + gap)))
	buttons = {}
	local leftmost = vsx - inset
	for i, def in ipairs(visible) do
		local col = math.floor((i - 1) / perColumn)
		local row = (i - 1) % perColumn
		local x1 = vsx - inset - col * (size + gap)
		local y0 = bottom + row * (size + gap)
		buttons[i] = { def = def, x0 = x1 - size, y0 = y0, x1 = x1, y1 = y0 + size }
		leftmost = math.min(leftmost, x1 - size)
	end

	-- control group chips: a row along the top, ending left of the buttons
	chips = {}
	local cs = 30 * ppp
	local cg = 4 * ppp
	local x1 = leftmost - 8 * ppp
	local y1 = top
	local list = {}
	for _, gid in ipairs(gids) do
		list[#list + 1] = { group = gid, label = tostring(gid) }
	end
	if ctx.sel > 0 and #gids < 9 then
		list[#list + 1] = { add = true, label = "+" }
	end
	for i = #list, 1, -1 do
		local c = list[i]
		c.x0, c.y0, c.x1, c.y1 = x1 - cs, y1 - cs, x1, y1
		chips[#chips + 1] = c
		x1 = x1 - cs - cg
	end
end

local function inRect(r, x, y)
	return x >= r.x0 and x <= r.x1 and y >= r.y0 and y <= r.y1
end

local function hit(x, y)
	for _, b in ipairs(buttons) do
		if inRect(b, x, y) then
			return b
		end
	end
	for _, c in ipairs(chips) do
		if inRect(c, x, y) then
			return c
		end
	end
end

--------------------------------------------------------------------------------
-- control groups (the engine's groups, as ctrl+number makes them)

local function groupCentre(gid)
	local sx, sz, n = 0, 0, 0
	for _, uid in ipairs(spGetGroupUnits(gid) or {}) do
		local x, _, z = spGetUnitPosition(uid)
		if x then
			sx, sz, n = sx + x, sz + z, n + 1
		end
	end
	if n > 0 then
		return sx / n, sz / n
	end
end

local function setGroup(gid)
	for _, uid in ipairs(spGetGroupUnits(gid) or {}) do
		spSetUnitGroup(uid, -1)
	end
	for _, uid in ipairs(spGetSelectedUnits()) do
		spSetUnitGroup(uid, gid)
	end
	layoutKey = nil
end

local lastChip, lastChipT = nil, 0
local function tapChip(c)
	if c.add then
		local used = spGetGroupList() or {}
		for gid = 1, 9 do
			if not used[gid] then
				setGroup(gid)
				return
			end
		end
		return
	end
	spSelectUnitArray(spGetGroupUnits(c.group) or {})
	if lastChip == c.group and now() - lastChipT < 0.4 then
		local x, z = groupCentre(c.group)
		if x then
			Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0.3)
		end
	end
	lastChip, lastChipT = c.group, now()
end

--------------------------------------------------------------------------------

function widget:ViewResize(x, y)
	vsx, vsy = x, y
	layoutKey = nil
	layout()
end

local function centre(r)
	return (r.x0 + r.x1) * 0.5 / vsx, (r.y0 + r.y1) * 0.5 / vsy
end

function widget:Initialize()
	refreshContext()
	layout()
	WG.touchCommands = {
		setQueue = setQueue,
		queueHeld = function() return queueHeld end,
		boxMode = function() return boxMode end,
		setBoxMode = function(on) boxMode = on and true or false end,
		-- touch input asks these at touch-down and on a tap
		hit = function(x, y) return hit(x, y) ~= nil end,
		press = function(x, y)
			pressed, pressT = hit(x, y), now()
		end,
		tap = function(x, y)
			local h = hit(x, y)
			if h and h.def then
				h.def.action()
			elseif h then
				tapChip(h)
			end
			refreshContext()
			layoutKey = nil
			layout()
		end,
		longPress = function(x, y)
			local h = hit(x, y)
			if h and h.group and ctx.sel > 0 then
				setGroup(h.group)
			end
		end,
		isAboveUI = function(x, y)
			return widgetHandler:IsAbove(x, y)
		end,
		-- the name of the widget that claims a point, for tests
		widgetAt = function(x, y)
			local w = widgetHandler:WidgetAt(x, y)
			return w and w.whInfo and w.whInfo.name
		end,
		-- for scripted tests and the HUD: names on show, centres as view fractions
		shown = function()
			local out = {}
			for _, b in ipairs(buttons) do
				out[#out + 1] = b.def.name
			end
			return out
		end,
		button = function(name)
			for _, b in ipairs(buttons) do
				if b.def.name == name then
					return centre(b)
				end
			end
		end,
		chip = function(label)
			for _, c in ipairs(chips) do
				if c.label == tostring(label) then
					return centre(c)
				end
			end
		end,
		-- the area the buttons and chips take, in pixels (x0, y0, x1, y1), or nil
		getRect = function()
			local r
			for _, list in ipairs({ buttons, chips }) do
				for _, b in ipairs(list) do
					if not r then
						r = { b.x0, b.y0, b.x1, b.y1 }
					else
						r = { math.min(r[1], b.x0), math.min(r[2], b.y0), math.max(r[3], b.x1), math.max(r[4], b.y1) }
					end
				end
			end
			return r and r[1], r and r[2], r and r[3], r and r[4]
		end,
	}
end

function widget:Shutdown()
	setQueue(false)
	WG.touchCommands = nil
end

function widget:SelectionChanged()
	refreshContext()
end

local lastArmed = false
local nextRefresh = 0
function widget:Update()
	local a = armed() or false
	local t = now()
	if a ~= lastArmed or t > nextRefresh then
		lastArmed = a
		nextRefresh = t + 0.25
		refreshContext()
	end
	layout()
end

function widget:IsAbove(x, y)
	return hit(x, y) ~= nil
end

function widget:GetTooltip(x, y)
	local h = hit(x, y)
	return h and (h.def and h.def.name or ("Group " .. h.label)) or nil
end

-- with a mouse, a click on a button works as a tap
function widget:MousePress(x, y, button)
	local h = hit(x, y)
	if not h then
		return false
	end
	pressed, pressT = h, now()
	if button == 1 then
		WG.touchCommands.tap(x, y)
	elseif button == 3 then
		WG.touchCommands.longPress(x, y)
	end
	return true
end

local function drawTile(r, lit, isPressed, ppp)
	local x0, y0, x1, y1 = r.x0, r.y0, r.x1, r.y1
	if isPressed then
		local s = 2 * ppp
		x0, y0, x1, y1 = x0 + s, y0 + s, x1 - s, y1 - s
	end
	if isPressed then
		gl.Color(1, 1, 1, 0.45)
	elseif lit then
		gl.Color(0.95, 0.72, 0.15, 0.75)
	else
		gl.Color(0.05, 0.06, 0.08, 0.55)
	end
	gl.Rect(x0, y0, x1, y1)
	-- a thin edge so a button reads against any ground
	if lit then
		gl.Color(1, 0.85, 0.3, 1)
	else
		gl.Color(1, 1, 1, 0.22)
	end
	gl.LineWidth(1.5 * ppp)
	gl.BeginEnd(GL.LINE_LOOP, function()
		gl.Vertex(x0, y0)
		gl.Vertex(x1, y0)
		gl.Vertex(x1, y1)
		gl.Vertex(x0, y1)
	end)
	return x0, y0, x1, y1
end

function widget:DrawScreen()
	local ppp = pxPerPoint()
	local t = now()
	local font = WG.fonts and WG.fonts.getFont()
	for _, b in ipairs(buttons) do
		local def = b.def
		local lit = (def.cmd and armed() == def.cmd) or (def.lit and def.lit())
		local isPressed = pressed == b and t - pressT < 0.18
		local x0, y0, x1, y1 = drawTile(b, lit, isPressed, ppp)
		local cx, cy = (x0 + x1) * 0.5, (y0 + y1) * 0.5
		local r = (x1 - x0) * 0.5
		if def.tex then
			gl.Color(1, 1, 1, 1)
			gl.Texture(def.tex)
			local m = r * 0.18
			gl.TexRect(x0 + m, y0 + m, x1 - m, y1 - m)
			gl.Texture(false)
		elseif def.shape then
			gl.LineWidth(3 * ppp)
			shapes[def.shape](cx, cy, r)
		end
	end
	gl.LineWidth(1)
	for _, c in ipairs(chips) do
		local isPressed = pressed == c and t - pressT < 0.18
		local x0, y0, x1, y1 = drawTile(c, false, isPressed, ppp)
		local cx, cy = (x0 + x1) * 0.5, (y0 + y1) * 0.5
		local label = c.label
		if c.group then
			local n = #(spGetGroupUnits(c.group) or {})
			if font then
				font:Begin()
				font:SetTextColor(0.75, 0.85, 1, 0.9)
				font:Print(tostring(n), x1 - 2 * ppp, y0 + 2 * ppp, 8 * ppp, "rbo")
				font:End()
			end
		end
		if font then
			font:Begin()
			font:SetTextColor(1, 1, 1, 1)
			font:Print(label, cx, cy, 15 * ppp, "cvo")
			font:End()
		else
			gl.Color(1, 1, 1, 1)
			gl.Text(label, cx, cy, 15 * ppp, "cvo")
		end
	end
	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
end
