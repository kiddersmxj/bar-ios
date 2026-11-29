-- On-screen command buttons for BAR on iPhone.
--
-- A column of large buttons down the right edge, in reach of the right thumb
-- in landscape:
--   Fight  arm attack-move; the next tap on the map gives the order
--   Stop   stop the selected units
--   Build  select a builder (commander first) so the grid menu shows
--   Army   select every armed mobile unit that is not a builder
--   Queue  hold shift until tapped again, so orders queue
--
-- Taps reach these buttons as emulated left clicks from touch_input.lua, so
-- they work the same with a real mouse on a desktop build.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Touch Commands",
		desc = "Large command buttons for phones",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -1999998, -- ahead of SmartSelect so a button tap never starts a box
		enabled = true,
	}
end

local spGetSelectedUnits = Spring.GetSelectedUnits
local spSelectUnitArray = Spring.SelectUnitArray
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spSetActiveCommand = Spring.SetActiveCommand
local spGetActiveCommand = Spring.GetActiveCommand
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTeamUnits = Spring.GetTeamUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetConfigFloat = Spring.GetConfigFloat
local spPlaySoundFile = Spring.PlaySoundFile

local emulateKeyPress = debug.emulateKeyPress
local emulateKeyRelease = debug.emulateKeyRelease

-- debug.emulateKey* take SDL 1.2 keysyms, as BAR's keysym.h.lua lists them.
-- KEYSYMS is not a global in BAR's widget environment.
local KEY_LSHIFT = 304

local CMD_STOP = CMD.STOP
local CMD_FIGHT = CMD.FIGHT

local vsx, vsy = Spring.GetViewGeometry()
local buttons = {}
local queueHeld = false
local font

--------------------------------------------------------------------------------
-- unit classes, worked out once from UnitDefs

local isArmy, isBuilder, isCommander = {}, {}, {}
for udid, ud in pairs(UnitDefs) do
	local mobile = ud.canMove and not ud.isFactory
	if ud.customParams and ud.customParams.iscommander then
		isCommander[udid] = true
	end
	if ud.isBuilder and mobile then
		isBuilder[udid] = true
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
-- actions

local function fight()
	local _, cmdID = spGetActiveCommand()
	if cmdID == CMD_FIGHT then
		spSetActiveCommand(nil)
	else
		spSetActiveCommand("fight")
	end
end

local function stop()
	local sel = spGetSelectedUnits()
	if #sel > 0 then
		spGiveOrderToUnitArray(sel, CMD_STOP, {}, 0)
	end
end

-- commander first, then idle builders, then any builder; each tap moves on
local builderCycle = 0
local function build()
	local list = {}
	for _, uid in ipairs(myUnits(isCommander)) do
		list[#list + 1] = uid
	end
	local busy = {}
	for _, uid in ipairs(myUnits(isBuilder)) do
		if not isCommander[spGetUnitDefID(uid)] then
			if (spGetUnitCommandCount(uid) or 0) == 0 then
				list[#list + 1] = uid
			else
				busy[#busy + 1] = uid
			end
		end
	end
	for _, uid in ipairs(busy) do
		list[#list + 1] = uid
	end
	if #list == 0 then
		return
	end
	builderCycle = builderCycle % #list + 1
	spSelectUnitArray({ list[builderCycle] })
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

local function queue()
	setQueue(not queueHeld)
end

local function fightActive()
	local _, cmdID = spGetActiveCommand()
	return cmdID == CMD_FIGHT
end

local defs = {
	{ label = "Fight", action = fight, lit = fightActive },
	{ label = "Stop", action = stop },
	{ label = "Build", action = build },
	{ label = "Army", action = army },
	{ label = "Queue", action = queue, lit = function() return queueHeld end },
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

-- 48 pt buttons (8 mm on an iPhone 15 at 460 ppi; Apple's minimum is 44 pt)
-- with 6 pt gaps make a 264 pt column. Its bottom sits 84 pt up, clear of
-- BAR's player list in the bottom right corner at ui_scale 1.4 with four
-- players, and its top stays under BAR's top right menu bar.
local function layout()
	local ppp = pxPerPoint()
	local inset = spGetConfigFloat("TouchSafeInsetRight", 59) * ppp
	local size = 48 * ppp
	local gap = 6 * ppp
	local total = #defs * size + (#defs - 1) * gap
	local x1 = vsx - inset
	local x0 = x1 - size
	local bottom = spGetConfigFloat("TouchButtonsBottom", 84) * ppp
	local top = math.min(bottom + total, vsy - 28 * ppp)
	buttons = {}
	for i, def in ipairs(defs) do
		local y1 = top - (i - 1) * (size + gap)
		buttons[i] = { def = def, x0 = x0, y0 = y1 - size, x1 = x1, y1 = y1 }
	end
end

local function hit(x, y)
	for _, b in ipairs(buttons) do
		if x >= b.x0 and x <= b.x1 and y >= b.y0 and y <= b.y1 then
			return b
		end
	end
	return nil
end

--------------------------------------------------------------------------------

function widget:ViewResize(x, y)
	vsx, vsy = x, y
	layout()
end

function widget:Initialize()
	layout()
	if WG.fonts then
		font = WG.fonts.getFont()
	end
	WG.touchCommands = {
		setQueue = setQueue,
		-- centre of a button as fractions of the view, for scripted tests
		button = function(label)
			for _, b in ipairs(buttons) do
				if b.def.label == label then
					return (b.x0 + b.x1) * 0.5 / vsx, (b.y0 + b.y1) * 0.5 / vsy
				end
			end
		end,
	}
end

function widget:Shutdown()
	setQueue(false)
	WG.touchCommands = nil
end

function widget:IsAbove(x, y)
	return hit(x, y) ~= nil
end

function widget:GetTooltip(x, y)
	local b = hit(x, y)
	return b and b.def.label or nil
end

function widget:MousePress(x, y, button)
	if button ~= 1 then
		return false
	end
	local b = hit(x, y)
	if not b then
		return false
	end
	b.def.action()
	if spPlaySoundFile then
		spPlaySoundFile("LuaUI/Sounds/buildbar_waypoint.wav", 0.4, "ui")
	end
	return true
end

function widget:MouseRelease(x, y, button)
	return false
end

function widget:DrawScreen()
	local ppp = pxPerPoint()
	for _, b in ipairs(buttons) do
		local lit = b.def.lit and b.def.lit()
		if lit then
			gl.Color(0.95, 0.75, 0.2, 0.85)
		else
			gl.Color(0.08, 0.08, 0.08, 0.6)
		end
		gl.Rect(b.x0, b.y0, b.x1, b.y1)
		gl.Color(1, 1, 1, 0.25)
		gl.Rect(b.x0, b.y1 - ppp, b.x1, b.y1)
		local cx, cy = (b.x0 + b.x1) * 0.5, (b.y0 + b.y1) * 0.5
		local size = 13 * ppp
		if font then
			font:Begin()
			font:SetTextColor(1, 1, 1, 1)
			font:Print(b.def.label, cx, cy, size, "cvo")
			font:End()
		else
			gl.Color(1, 1, 1, 1)
			gl.Text(b.def.label, cx, cy, size, "cvo")
		end
	end
	gl.Color(1, 1, 1, 1)
end
