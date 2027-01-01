-- Touch input for BAR on iPhone (v2 gestures: docs/mobile-ui-design.md, Map gestures;
-- docs/touch-controls.md).
--
-- Takes finger events from the engine's touch call-ins (TouchDown, TouchMove,
-- TouchUp: added by our engine patch patches/recoil/touch-callins.patch), and
-- routes each finger once, at touch-down:
--   * a finger on a phone panel (WG.barMobileUI registry) belongs to that panel
--     until it lifts: record.touch("down"|"move"|"up", id, x, y). It never
--     reaches the map, and other fingers stay free (hold Queue with one thumb,
--     tap the map with the other hand);
--   * every other finger goes to the gesture recogniser (Include/touch_gestures.lua),
--     whose output becomes emulated mouse input (select, box, context order),
--     shapes for an armed order (WG.touchGestures, below) and camera moves
--     (WG.touchCamera, touch_camera.lua).
--
-- Map gestures (v2): one finger moving at once pans; held still 0.3 s (haptic
-- tick, small gold ring) then dragged box-selects; two fingers pinch zoom, move
-- together sideways to pan, move up or down together to tilt, twist past 12 degrees
-- to rotate. Decided in the first 10 pt and fixed until every finger lifts. A tap
-- selects my unit or gives the context order; a double tap on my unit selects all of
-- its type on screen. With builders selected, a tap on one of my buildings still
-- being built (or decaying) gives the context order, repair, as BAR's right click on
-- a nanoframe does (BAR Mobile 0.24).
-- While an order or building is armed one finger draws it and two fingers move
-- the camera.
--
-- WG.touchGestures (version 1), for the order and build widgets:
--
--   handle = WG.touchGestures.arm(spec)   arm an order or building; replaces (and
--                                         onCancel()s) any spec armed before
--   WG.touchGestures.disarm(handle)       gestures never disarm on their own
--   WG.touchGestures.armed() -> spec or nil
--   WG.touchGestures.drawing() -> what one finger is drawing now, for previews:
--       { shape = "line", points = { {x, y, z}, ... }, held }
--       { shape = "circle", x, y, z, radius, held }
--       { shape = "ghost", x, y, z, held, x0, y0, z0, fx, fy, lifted, path }  (x0.. =
--         held start point; fx, fy the finger in screen px; lifted: the ghost rides above
--         it; path: a held drag's world points so far, at least 8 elmos apart)
--       or nil
--   spec = {
--     owner = "mobile_orders",
--     shape = "line" | "circle" | "point" | "ghost",
--     onPoint(x, y, z, unitID, sx, sy, how)  a tap; unitID is any unit under the finger
--                                       (9 pt forgiving) or nil; sx, sy screen px.
--                                       how is "tap", or "lift" for a ghost after a plain
--                                       drag. Ghost: a tap is exactly under the finger, a
--                                       lift where the ghost was (44 pt above the finger)
--     onLine(points, held)              one finger drag: world points along the path,
--                                       at least 8 elmos apart. Ghost: held drags only
--                                       (and plain ones when lineDrag says so), the
--                                       finger's path from the held point to the lift
--     onCircle(x, y, z, radius, held)   one finger drag, centred at touch-down
--     onGhost(x, y, z, sx, sy, lifted) ghost: every move while touching. Before the
--                                       finger moves, the point under it; during a plain
--                                       drag (lifted) the point 44 pt above it
--                                       (TouchGhostOffset). A held drag reports onLine
--     lineDrag()                        optional, ghost: true makes a plain drag act as a
--                                       held one (Row or Grid on in the build strip)
--     onCancel()                        replaced by another arm()
--     onTwoTap(a, b)                    optional: two finger tap while armed; a and b are
--                                       the world points under each finger { x, y, z }
--                                       (nil off the map)
--   }
--   held is true when the finger waited 0.3 s before moving. World points come
--   from a ground ray; past the map edge, the plane at height 0.
--   WG.touchGestures.state() -> "idle" | "pending" | "held" | "pan" | "drag" | "camera"
--   WG.touchGestures.setRotationEnabled(bool), .rotationEnabled()  (TouchCameraRotate, the Settings choice)
--   WG.touchGestures.resetRotation()      camera north up (the minimap marker)
--   WG.touchGestures.haptic(kind)
--
-- An order armed in the engine (Spring.SetActiveCommand) with no spec keeps the
-- 0.10 behaviour: Move, Fight and Patrol draw a formation line (right drag), other
-- orders an area (left drag), a building a ghost under the finger. The 0.10 touch
-- buttons (WG.touchCommands) keep working until mobile_orders replaces them.
--
-- The iOS build turns SDL's own touch-to-mouse emulation off (config
-- TouchMouseEmulation 0), so nothing but this widget presses mouse buttons. On an
-- engine without the touch call-ins the widget only offers the /touchsim test action.
--
-- An app build whose profile lacks TouchMouseEmulation 0 also sends each first
-- finger as a real left click (the "echo"). When the echo shows up, the widget
-- stops clicking on interface itself (the echo does it) and writes
-- TouchMouseEmulation 0 to the settings (docs/touch-controls.md, Doubled taps).
--
-- A touch the system cancels (iOS touch cancel: a notification, the home gesture, a
-- system alert) acts on nothing. The engine has no cancel call-in, so the app marks it:
-- a TouchMove with pressure -1, then the TouchUp (ios/App/Sources/Engine/BarDisplay.m).
-- A cancelled finger on a panel gets "cancel" instead of "up" (no tap, no drop, the
-- panel puts back what it changed); on the map an armed shape or a building row is
-- dropped unfinished. A plain left or right drag still lets go of its emulated button.
--
-- Two paths, picked at load:
--   * emulated (the own server game, through the Touch overlay as a game widget): the above,
--     with debug.emulateMouse* clicks and drags;
--   * direct (docs/touch-controls.md, Touch as BAR user widgets): as a user widget in
--     the write dir's LuaUI/Widgets, whose sandboxed debug has no emulate functions, or
--     with TouchDirect 1. No emulated input at all: a tap selects with SelectUnitArray, a
--     double tap selects that def in view, a tap with a selection gives BAR's default
--     command (WarpMouse to the point, GetDefaultCommand, GiveOrderToUnitArray), a hold
--     and drag draws our own box (GetUnitsInScreenRectangle, my units), and an order or
--     building armed in the engine is drawn and given here (formation points and area
--     radius from Include/touch_orders.lua). Queue is "shift" in each order's options.
--     Taps on BAR's interface are left to the engine (touch patch v2, touch to mouse).
-- Fingers come from Spring.GetTouches() polled each frame when the engine has it (touch
-- patch v2); otherwise from the call-ins above, which BAR refuses a user widget.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Touch Input",
		desc = "Touch gestures to selection, orders and camera, for phones",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -2000000, -- before everything else
		enabled = true,
		control = true, -- gives orders: BAR skips it where unit control widgets are off
	}
end

local Gestures = VFS.Include(LUAUI_DIRNAME .. "Include/touch_gestures.lua")
local Orders = VFS.Include(LUAUI_DIRNAME .. "Include/touch_orders.lua")

-- the phone panel kit (panel registry, drawing); absent in archives before v2
local ui
do
	local path = LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua"
	if VFS.FileExists(path) then
		local ok, kit = pcall(VFS.Include, path)
		ui = ok and kit or nil
	end
end
local function UI()
	return WG.barMobileUI or ui
end

local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local spEcho = Spring.Echo
local spGetActiveCommand = Spring.GetActiveCommand
local spSetActiveCommand = Spring.SetActiveCommand
local spSelectUnitArray = Spring.SelectUnitArray

-- rawget: BAR's user widget debug answers any name the real one has with a stub that only
-- warns, so a plain lookup is never nil there
local emulateMouseMove = rawget(debug, "emulateMouseMove")
local emulateMousePress = rawget(debug, "emulateMousePress")
local emulateMouseRelease = rawget(debug, "emulateMouseRelease")
local clearEmulatedInput = rawget(debug, "clearEmulatedInput")

-- the direct path (header): BAR's user widget sandbox has no emulate functions;
-- TouchDirect 1 picks it in a game widget too
local direct = not (emulateMouseMove and emulateMousePress and emulateMouseRelease)
	or Spring.GetConfigInt("TouchDirect", 0) == 1

local LEFT, RIGHT = 1, 3

local spGetSelectedUnitsCount = Spring.GetSelectedUnitsCount
local spTraceScreenRay = Spring.TraceScreenRay
local spGetUnitTeam = Spring.GetUnitTeam
local spGetMyTeamID = Spring.GetMyTeamID
local spIsAboveMiniMap = Spring.IsAboveMiniMap
local spSendCommands = Spring.SendCommands

local timer0
local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

local gestures
local engineHasTouch = false
local armX, armY, armT -- long press feedback ring (legacy profiles)
local holdX, holdY, holdT -- hold feedback ring (box select, a row of buildings)

-- Lua pixels per iOS point. The view is the screen at RenderScale (0.5 on the
-- phone: 1278 x 590 px on an iPhone 15, whose screen is 393 pt tall in
-- landscape), so it comes from the view height. TouchPixelsPerPoint overrides.
local function pxPerPoint()
	local set = Spring.GetConfigFloat("TouchPixelsPerPoint", 0)
	if set > 0 then
		return set
	end
	local _, vsy = Spring.GetViewGeometry()
	return vsy / Spring.GetConfigFloat("TouchScreenHeightPoints", 393)
end

-- TouchDebug 1 logs each gesture event and its mode, for the Mac tests
local debugLog = Spring.GetConfigInt("TouchDebug", 0) == 1

-- iOS haptics need an app hook (docs/touch-controls.md, Haptics)
local function haptic(kind)
	local kit = UI()
	if kit and kit.haptic then
		kit.haptic(kind)
	elseif Spring.TouchHaptic then
		Spring.TouchHaptic(kind)
	end
end

--------------------------------------------------------------------------------
-- armed orders (WG.touchGestures.arm)

local armedSpec -- the spec in force, or nil
local engineArmedSpec -- direct path: a spec made for this touch from an order armed in the engine
local drawn     -- what one finger is drawing now (WG.touchGestures.drawing)
local heldDrag  -- the drag in progress started from a still hold

local function call(fn, ...)
	if fn then
		local ok, err = pcall(fn, ...)
		if not ok then
			spEcho("Touch Input: armed order handler failed: " .. tostring(err))
		end
	end
end

-- the ground under a screen point; past the map edge the plane at height 0
local function groundPoint(x, y)
	local kind, pos = spTraceScreenRay(x, y, true)
	if kind == "ground" and pos then
		return pos[1], pos[2], pos[3]
	end
	local cx, cy, cz = Spring.GetCameraPosition()
	local dx, dy, dz = Spring.GetPixelDir(x, y)
	if cy and dy and dy < -1e-4 then
		local t = -cy / dy
		return cx + dx * t, 0, cz + dz * t
	end
end

-- a point clamped to the map's edge, on the ground there (BAR Mobile 0.29): a formation
-- line started or drawn past the edge lays its points along the edge, where BAR's
-- formation widget gave no order for a line whose first point was off the map
local function onMap(wx, wy, wz)
	local mx, mz = Game.mapSizeX or math.huge, Game.mapSizeZ or math.huge
	local cx, cz = math.min(math.max(wx, 0), mx), math.min(math.max(wz, 0), mz)
	if cx ~= wx or cz ~= wz then
		return cx, Spring.GetGroundHeight(cx, cz) or wy, cz
	end
	return wx, wy, wz
end

-- a finger is wide: look for a unit under the point and a little around it
local PROBES = { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local function pickUnit(x, y, mineOnly)
	local r = 9 * pxPerPoint()
	local myTeam = spGetMyTeamID()
	for _, o in ipairs(PROBES) do
		local kind, id = spTraceScreenRay(x + o[1] * r, y + o[2] * r)
		if kind == "unit" and (not mineOnly or spGetUnitTeam(id) == myTeam) then
			return id, x + o[1] * r, y + o[2] * r
		end
	end
end

local function pickMyUnit(x, y)
	return pickUnit(x, y, true)
end

-- the spec one finger draws: one armed through WG.touchGestures, else on the direct path
-- the one made at touch-down for an order armed in the engine
local function drawSpec()
	return armedSpec or engineArmedSpec
end

-- units that help build or repair (BAR's builders and the commander; not factories)
local canRepair = {}
for udid, ud in pairs(UnitDefs) do
	if (ud.canRepair or (ud.isBuilder and ud.canAssist)) and not ud.isFactory then
		canRepair[udid] = true
	end
end

-- a tap on uid gives repair rather than selecting it: uid is a building still being
-- built (a nanoframe, decaying or not) and another selected unit can repair. Mobile
-- units in production are left out, so a tap on a busy factory still selects it.
local isStatic = {}
for udid, ud in pairs(UnitDefs) do
	isStatic[udid] = ud.isImmobile or (ud.speed or 0) == 0 -- factories "can move" (their rally)
end
local function repairsFrame(uid)
	if not Spring.GetUnitIsBeingBuilt(uid) or not isStatic[Spring.GetUnitDefID(uid) or -1] then
		return false
	end
	local sel = Spring.GetSelectedUnits()
	for i = 1, math.min(#sel, 300) do
		local u = sel[i]
		if u ~= uid and canRepair[Spring.GetUnitDefID(u) or -1] then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- direct orders (the direct path, header): what the emulated clicks and drags did,
-- given with GiveOrder* and SelectUnitArray

local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spGiveOrderToUnit = Spring.GiveOrderToUnit

local function queueHeld()
	local tc = WG.touchCommands
	return tc and tc.queueHeld and tc.queueHeld()
end

-- Queue on: Mobile Orders' Queue, else the 0.10 touch buttons' hold
local function queueOn()
	local q = WG.mobileQueue
	if q and q.on then
		return q.on() and true or false
	end
	return queueHeld() and true or false
end

local function orderOpts()
	local q = WG.mobileQueue
	if q and q.opts then
		return q.opts()
	end
	return queueHeld() and { "shift" } or {}
end

local function debugOrder(what, id, n)
	if debugLog then
		spEcho(string.format("[touch] direct %s cmd %s units %d", what, tostring(id), n or 0))
	end
end

-- an order armed in the engine is given: it stays armed only with Queue on, as with
-- shift held on the desktop
local function afterArmed()
	if not queueOn() then
		spSetActiveCommand(nil)
	end
	haptic("light")
end

local function giveArmed(id, params)
	local sel = Spring.GetSelectedUnits()
	if params and #sel > 0 then
		spGiveOrderToUnitArray(sel, id, params, orderOpts())
		debugOrder("order", id, #sel)
	end
	afterArmed()
end

-- a formation line: each unit to its own point along it (Include/touch_orders.lua)
local function giveLine(id, points)
	local sel = Spring.GetSelectedUnits()
	if #sel == 0 or not points or #points == 0 then
		afterArmed()
		return
	end
	if #sel == 1 or #points == 1 then
		local p = points[#points]
		giveArmed(id, { p[1], p[2], p[3] })
		return
	end
	local units = {}
	for i, u in ipairs(sel) do
		local ux, _, uz = Spring.GetUnitPosition(u)
		units[i] = { u, ux, uz }
	end
	local opts = orderOpts()
	for _, a in ipairs(Orders.formation(points, units)) do
		spGiveOrderToUnit(a[1], id, a[2], opts)
	end
	debugOrder("line", id, #sel)
	afterArmed()
end

-- whether the command takes an area (CMDTYPE ICON_AREA and the unit or area forms)
local function takesArea(id)
	local index = Spring.GetCmdDescIndex and Spring.GetCmdDescIndex(id)
	local desc = index and Spring.GetActiveCmdDesc(index)
	local t = desc and desc.type
	return t ~= nil and CMDTYPE ~= nil and (t == CMDTYPE.ICON_AREA or t == CMDTYPE.ICON_UNIT_OR_AREA
		or t == CMDTYPE.ICON_UNIT_FEATURE_OR_AREA)
end

-- a spec for an order armed in the engine with no spec of its own: Move, Fight and Patrol
-- draw a formation line, area orders a circle, the rest a point
local function engineSpec(id)
	local shape = Orders.isFormation(id) and "line" or (takesArea(id) and "circle" or "point")
	local spec = { owner = "touch_input", shape = shape, engine = id }
	function spec.onPoint(x, y, z, uid, sx, sy)
		local kind, hit
		if uid then
			kind, hit = "unit", uid
		elseif sx then
			kind, hit = spTraceScreenRay(sx, sy)
		end
		giveArmed(id, Orders.pointParams(id, kind, hit, x, y, z, Game.maxUnits))
	end
	function spec.onCircle(x, y, z, radius)
		giveArmed(id, Orders.areaParams(x, y, z, radius))
	end
	function spec.onLine(points)
		giveLine(id, points)
	end
	return spec
end

-- A tap on the map with units selected: BAR's default command there (move, attack,
-- repair, reclaim, guard, rally) on the unit or feature under the finger, else the ground.
-- The cursor goes to the point first so the engine picks the command it would for a
-- right click there. BAR widgets that hook CommandNotify do not see it.
local function contextOrder(x, y)
	local sel = Spring.GetSelectedUnits()
	if #sel == 0 then
		return
	end
	local uid, ux, uy = pickUnit(x, y, false)
	local px, py = ux or x, uy or y
	Spring.WarpMouse(math.floor(px + 0.5), math.floor(py + 0.5))
	local _, id = Spring.GetDefaultCommand()
	id = id or CMD.MOVE
	local kind, hit
	if uid then
		kind, hit = "unit", uid
	else
		kind, hit = spTraceScreenRay(px, py)
	end
	local wx, wy, wz = groundPoint(px, py)
	local params = Orders.pointParams(id, kind, hit, wx, wy, wz, Game.maxUnits)
	if params then
		spGiveOrderToUnitArray(sel, id, params, orderOpts())
		debugOrder("context", id, #sel)
	end
	haptic("light")
end

-- a building armed in the engine placed where the finger put its ghost
local function placeBuilding(x, y)
	local _, id = spGetActiveCommand()
	if not (id and id < 0) then
		return
	end
	local wx, wy, wz = groundPoint(x, y)
	local sel = Spring.GetSelectedUnits()
	if wx and #sel > 0 then
		local facing = Spring.GetBuildFacing() or 0
		local bx, by, bz = Spring.Pos2BuildPos(-id, wx, wy, wz, facing)
		spGiveOrderToUnitArray(sel, id, { bx, by, bz, facing }, orderOpts())
		debugOrder("build", id, #sel)
	end
	if not queueOn() then
		spSetActiveCommand(nil)
	end
	haptic("success")
end

-- our own selection box (BAR's box is driven by the mouse button we no longer press)
local box -- { x0, y0, x1, y1 } in screen px while a hold drag on the map boxes

local function boxSelect(b)
	local l, t, r, bt = Orders.rect(b.x0, b.y0, b.x1, b.y1)
	local units = Spring.GetUnitsInScreenRectangle(l, t, r, bt, spGetMyTeamID()) or {}
	units = Orders.boxPick(units, function(u)
		return not isStatic[Spring.GetUnitDefID(u) or -1]
	end)
	spSelectUnitArray(units)
	debugOrder("box", nil, #units)
end

--------------------------------------------------------------------------------
-- what a touch means, decided at touch-down

-- commands a drag turns into a formation line (BAR's customformations2 takes
-- them on a right drag); every other armed command gets a left drag, which is
-- the area form (area attack, area reclaim, area repair)
local FORMATION = { [CMD.MOVE] = true, [CMD.FIGHT] = true, [CMD.PATROL] = true }

local PROFILES = {
	buttons = { drag = "hover", long = true },
	ui = { drag = "left", long = true },
	map = { drag = "pan", hold = "left" },
	boxmode = { drag = "left", long = true },
	draw = { drag = "left", hold = "left" },        -- a spec armed: one finger draws
	ghost = { drag = "hover", hold = "left", long = false },
	armedLeft = { drag = "left", long = true },
	armedRight = { drag = "right", long = true },
}

-- the direct path presses no mouse button: no long press right click
local DIRECT_PROFILES = {
	ui = { drag = "left" },
	boxmode = { drag = "left" },
}

local mode = "map" -- the profile name of the touch in progress

-- the SDL echo (header): fingers down now, whether our own emulated press is
-- running, and whether this engine run has shown an echo
local fingersDown = 0
local emitting = false
local echoMode = false
local ghostX, ghostY -- where the legacy build ghost is parked (the cursor)

local function commands()
	return WG.touchCommands
end

local function activeCmd()
	local _, id = spGetActiveCommand()
	return id
end

-- While a ghost is shown, Mobile Build arms the same build in the engine so BAR draws its
-- range rings (docs/touch-controls.md, Ranges while placing). A finger on BAR's interface
-- (the minimap) is sent as a mouse click, and with a build armed the engine would order
-- that building where the click lands. So such a finger drops the preview first, and
-- Mobile Build arms it again once the finger is up (uiHeld below).
local uiHeld = false

local function dropPreview()
	local mb = WG.mobileBuild
	local p = mb and mb.previewing and mb.previewing()
	if p and activeCmd() == -p then
		spSetActiveCommand(nil)
	end
end

-- BAR's pregame Ready button (gui_pregameui and its draft form, copied into BAR
-- Mobile with an IsAbove): a tap there is a click whatever is armed. Before 0.22 a
-- building armed in the pregame took the tap and Ready never got it.
local function overPregameUI(x, y)
	local reg = WG.barMobilePregameUI
	if reg then
		for name, isAbove in pairs(reg) do
			local ok, above = pcall(isAbove, x, y)
			if ok and above then
				return name
			end
		end
	end
end

local function overUI(x, y)
	if spIsAboveMiniMap(x, y) then
		return true
	end
	local pre = overPregameUI(x, y)
	if pre then
		spEcho(string.format("Touch Input: touch on %s at %d %d, sent as a click", pre, x, y))
		return true
	end
	local tc = commands()
	return tc and tc.isAboveUI and tc.isAboveUI(x, y) or false
end

local function phoneMenuOpen()
	return WG.topbar and WG.topbar.phoneMenuOpen and WG.topbar.phoneMenuOpen() or false
end

local function classify(x, y)
	heldDrag = nil
	engineArmedSpec = nil
	box = nil
	local tc = commands()
	if phoneMenuOpen() then
		mode = "ui" -- the game menu covers everything, the touch buttons too
	elseif tc and tc.hit and tc.hit(x, y) then
		mode = "buttons"
		tc.press(x, y)
	elseif overUI(x, y) then
		mode = "ui"
	elseif armedSpec then
		mode = "draw"
	else
		local id = activeCmd()
		if id and id < 0 then
			mode = "ghost"
		elseif id and direct then
			engineArmedSpec = engineSpec(id)
			mode = "draw"
		elseif id then
			mode = FORMATION[id] and "armedRight" or "armedLeft"
		elseif tc and tc.boxMode and tc.boxMode() then
			mode = "boxmode"
		else
			mode = "map"
		end
	end
	if direct and mode == "ui" then
		-- the engine turns this finger into the mouse (touch patch v2); a building armed
		-- only for Mobile Build's previews must not take the click
		uiHeld = true
		dropPreview()
	elseif direct and mode ~= "buttons" then
		-- a finger on the map folds the player list, as a press there does through
		-- Mobile HUD's MousePress; on this path the map gets no mouse press
		local hud = WG.mobileHud
		if hud and hud.playersOpen and hud.playersOpen() and hud.setPlayers
			and not (hud.onPlayerList and hud.onPlayerList(x, y)) then
			hud.setPlayers(false)
		end
		-- and closes the group panel and its hint, as a map press does in Mobile Groups
		local groups = WG.mobileGroups
		if groups and groups.mapPress then
			groups.mapPress()
		end
	end
	return (direct and DIRECT_PROFILES[mode]) or PROFILES[mode]
end

-- the build ghost sits this far above the finger, so the finger does not hide it
local function ghostOffset()
	return Spring.GetConfigFloat("TouchGhostOffset", 44) * pxPerPoint()
end

-- Where a touch puts a building (BAR Mobile 0.22): a tap, and a hold then drag (a row
-- or a block), go exactly under the finger, as a click does on the desktop. Only a
-- plain drag lifts the ghost 44 pt above the finger, so the finger does not hide it
-- while it is being moved; a line from the finger to it shows the lift, and lifting
-- the finger places the building where the ghost is. The legacy ghost (a building
-- armed in the engine, no spec) keeps the offset for every touch.
local function place(x, y, lifted)
	local spec = drawSpec()
	if mode == "ghost" or (lifted and mode == "draw" and spec and spec.shape == "ghost") then
		return x, y + ghostOffset()
	end
	return x, y
end

--------------------------------------------------------------------------------
-- gesture output

local function camera()
	return WG.touchCamera
end

local function cursorTo(x, y)
	if direct then
		Spring.WarpMouse(math.floor(x + 0.5), math.floor(y + 0.5))
		return
	end
	emulateMouseMove(math.floor(x + 0.5), math.floor(y + 0.5))
end

local function press(button)
	if direct then
		return
	end
	emitting = true
	emulateMousePress(button)
	emitting = false
end

local function release(button)
	if not direct then
		emulateMouseRelease(button)
	end
end

local function click(button)
	press(button)
	release(button)
end

-- with the echo, a left click on interface or a touch button has already happened
local function echoDidIt()
	return echoMode and (mode == "ui" or mode == "buttons")
end

-- an armed spec: the finger is drawing its shape
local LINE_STEP = 8 -- elmos between line points

local function drawStart(x, y)
	local spec = drawSpec()
	if not spec then
		return
	end
	-- a spec can make a plain drag lay its line at once, as a held one does (Row or Grid
	-- on: BAR's shift+drag lays a row without waiting)
	local held = heldDrag == true or (spec.lineDrag and spec.lineDrag() and true or false)
	local sx, sy = place(x, y, not held)
	local wx, wy, wz = groundPoint(sx, sy)
	if not wx then
		return
	end
	if spec.shape == "circle" then
		drawn = { shape = "circle", x = wx, y = wy, z = wz, radius = 0, held = held }
	elseif spec.shape == "ghost" then
		drawn = { shape = "ghost", x = wx, y = wy, z = wz, x0 = wx, y0 = wy, z0 = wz, held = held,
			fx = x, fy = y, lifted = not held, path = held and { { wx, wy, wz } } or nil }
		if not held then
			call(spec.onGhost, wx, wy, wz, sx, sy, true)
		end
	elseif spec.shape == "point" then
		drawn = { shape = "point", x = wx, y = wy, z = wz, held = held }
	else
		drawn = { shape = "line", points = { { onMap(wx, wy, wz) } }, held = held }
	end
end

local function drawMove(x, y)
	local spec = drawSpec()
	if not (spec and drawn) then
		return
	end
	local sx, sy = place(x, y, drawn.lifted)
	if drawn.shape == "ghost" then
		drawn.fx, drawn.fy = x, y
	end
	local wx, wy, wz = groundPoint(sx, sy)
	if not wx then
		return
	end
	if drawn.shape == "circle" then
		drawn.radius = math.sqrt((wx - drawn.x) ^ 2 + (wz - drawn.z) ^ 2)
	elseif drawn.shape == "line" then
		wx, wy, wz = onMap(wx, wy, wz)
		local last = drawn.points[#drawn.points]
		if (wx - last[1]) ^ 2 + (wz - last[3]) ^ 2 >= LINE_STEP * LINE_STEP then
			drawn.points[#drawn.points + 1] = { wx, wy, wz }
		end
		drawn.tail = { wx, wy, wz }
	else
		drawn.x, drawn.y, drawn.z = wx, wy, wz
		if drawn.shape == "ghost" and not drawn.held then
			call(spec.onGhost, wx, wy, wz, sx, sy, true)
		elseif drawn.path then
			local last = drawn.path[#drawn.path]
			if (wx - last[1]) ^ 2 + (wz - last[3]) ^ 2 >= LINE_STEP * LINE_STEP then
				drawn.path[#drawn.path + 1] = { wx, wy, wz }
			end
		end
	end
end

local function drawEnd(x, y)
	drawMove(x, y)
	local spec, d = drawSpec(), drawn
	drawn = nil
	if not (spec and d) then
		return
	end
	local sx, sy = place(x, y, d.lifted)
	if d.shape == "circle" then
		call(spec.onCircle, d.x, d.y, d.z, d.radius, d.held)
	elseif d.shape == "line" then
		local last = d.points[#d.points]
		if d.tail and (d.tail[1] ~= last[1] or d.tail[3] ~= last[3]) then
			d.points[#d.points + 1] = d.tail
		end
		call(spec.onLine, d.points, d.held)
	elseif d.shape == "ghost" then
		if d.held then
			local path = d.path or { { d.x0, d.y0, d.z0 } }
			local last = path[#path]
			if last[1] ~= d.x or last[3] ~= d.z then
				path[#path + 1] = { d.x, d.y, d.z }
			end
			call(spec.onLine, path, true)
		else
			call(spec.onPoint, d.x, d.y, d.z, nil, sx, sy, "lift")
		end
	else
		call(spec.onPoint, d.x, d.y, d.z, nil, sx, sy)
	end
	haptic("light")
end

local function drawTap(x, y)
	local spec = drawSpec()
	local sx, sy = place(x, y, false)
	local wx, wy, wz = groundPoint(sx, sy)
	local uid
	if spec.shape ~= "ghost" then
		uid = pickUnit(x, y, false)
		if uid then
			wx, wy, wz = Spring.GetUnitPosition(uid)
		end
	end
	if wx then
		call(spec.onPoint, wx, wy, wz, uid, sx, sy, "tap")
		haptic("light")
	end
end

local handlers = {}
local lastTapX, lastTapY, lastTapT = 0, 0, nil

function handlers.hover(x, y)
	if mode == "buttons" then
		return -- the cursor (and a parked build ghost) stays where it was
	end
	x, y = place(x, y, false)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
	elseif mode == "draw" and drawSpec() and drawSpec().shape == "ghost" then
		-- a finger that has not moved yet: the ghost sits under it, where a tap places it
		local wx, wy, wz = groundPoint(x, y)
		if wx then
			call(drawSpec().onGhost, wx, wy, wz, x, y, false)
		end
	end
end

-- A tap means, in order:
--   on a touch button or chip (0.10 buttons): that button
--   with a spec armed: onPoint
--   with an engine building armed: on the parked ghost, build it; elsewhere, move the ghost
--   on BAR's interface, with any other command armed, or with nothing selected:
--     a left click (select, press, give the armed order)
--   on one of my units: select it (a double tap selects all of its type on screen)
--   anywhere else on the map with units selected: the context order (move,
--     attack, reclaim, rally), as a right click
function handlers.tap(x, y)
	if echoDidIt() then
		return
	end
	if mode == "buttons" then
		local tc = commands()
		if tc then
			tc.tap(x, y)
			haptic("light")
		end
		return
	end
	if mode == "draw" and drawSpec() then
		drawTap(x, y)
		return
	end
	if mode == "ghost" then
		local near = 22 * pxPerPoint()
		if ghostX and math.abs(x - ghostX) <= near and math.abs(y - ghostY) <= near then
			cursorTo(ghostX, ghostY)
			if direct then
				placeBuilding(ghostX, ghostY)
			else
				click(LEFT)
				haptic("success")
			end
		else
			ghostX, ghostY = place(x, y)
			cursorTo(ghostX, ghostY)
		end
		return
	end
	if direct and mode == "ui" then
		return -- the engine's touch to mouse clicks BAR's interface
	end
	if direct and activeCmd() then
		-- armed after this finger came down: given as a tap on that order
		engineArmedSpec = engineSpec(activeCmd())
		drawTap(x, y)
		return
	end
	if mode == "ui" or activeCmd() then
		if mode == "ui" then
			dropPreview()
		end
		cursorTo(x, y)
		click(LEFT)
		if mode == "ui" and not activeCmd() then
			-- a finger leaves no pointer behind: park the cursor at the top edge, or BAR's
			-- hover highlight stays on what was tapped (the faction picker showed the tapped
			-- faction lit while the chosen one, not yet confirmed by the host, stayed lit too)
			local vsx, vsy = Spring.GetViewGeometry()
			cursorTo(vsx * 0.5, vsy - 1)
		end
		return
	end
	-- a second tap where the last one selected a single kind of unit selects
	-- every one of mine of that kind on screen (the desktop double click)
	local t = now()
	if lastTapT and t - lastTapT < 0.4 and math.abs(x - lastTapX) < 20 * pxPerPoint()
		and math.abs(y - lastTapY) < 20 * pxPerPoint() then
		lastTapT = nil
		local sel = Spring.GetSelectedUnits()
		local udid = sel[1] and Spring.GetUnitDefID(sel[1])
		if udid and #sel == 1 then
			local same = {}
			for _, u in ipairs(Spring.GetVisibleUnits(spGetMyTeamID()) or {}) do
				if Spring.GetUnitDefID(u) == udid then
					same[#same + 1] = u
				end
			end
			spSelectUnitArray(same)
			return
		end
	end
	local uid, ux, uy = pickMyUnit(x, y)
	if uid and repairsFrame(uid) then
		-- one of my buildings still being built (or decaying) and builders selected: the
		-- context order, which the engine makes repair (BAR's right click on a nanoframe).
		-- Mobile Orders adds shift when Queue is on, as for any context order.
		lastTapT = nil
		if direct then
			contextOrder(ux, uy)
			return
		end
		cursorTo(ux, uy)
		click(RIGHT)
		haptic("light")
		return
	end
	if uid or spGetSelectedUnitsCount() == 0 then
		lastTapX, lastTapY, lastTapT = x, y, t
	end
	if direct then
		if uid then
			spSelectUnitArray({ uid })
		elseif spGetSelectedUnitsCount() > 0 then
			contextOrder(x, y)
		end
		return
	end
	if uid then
		cursorTo(ux, uy)
		click(LEFT)
	elseif spGetSelectedUnitsCount() > 0 then
		cursorTo(x, y)
		click(RIGHT)
		haptic("light")
	else
		cursorTo(x, y)
		click(LEFT)
	end
end

function handlers.holdarm(x, y)
	holdX, holdY, holdT = x, y, now()
	heldDrag = true
	haptic("light") -- the tick: from here a drag boxes (or lays a row)
end

-- A row of buildings with an engine-armed building (no spec), laid by Touch
-- Input itself: the engine's own build drag drops the armed building without
-- ordering anything when driven by emulated input (Mac test, 2026-11-29).
-- Positions are snapped with Pos2BuildPos, one footprint apart along the longer
-- axis of the drag, as the engine's line does.
local row -- {udid, x0, z0, x1, z1, points}

local function rowPoints(udid, x0, z0, x1, z1)
	local ud = UnitDefs[udid]
	local facing = Spring.GetBuildFacing() or 0
	local sx, sz = ud.xsize * 8, ud.zsize * 8
	if facing % 2 == 1 then
		sx, sz = sz, sx
	end
	local dx, dz = x1 - x0, z1 - z0
	local n, stepX, stepZ
	if math.abs(dx) / sx >= math.abs(dz) / sz then
		n = math.floor(math.abs(dx) / sx + 0.5)
	else
		n = math.floor(math.abs(dz) / sz + 0.5)
	end
	n = math.min(n, 30)
	stepX, stepZ = (n > 0) and dx / n or 0, (n > 0) and dz / n or 0
	local pts, seen = {}, {}
	for i = 0, n do
		local px, pz = x0 + stepX * i, z0 + stepZ * i
		local bx, by, bz = Spring.Pos2BuildPos(udid, px, Spring.GetGroundHeight(px, pz), pz, facing)
		local key = bx .. ":" .. bz
		if bx and not seen[key] then
			seen[key] = true
			pts[#pts + 1] = { bx, by, bz, facing }
		end
	end
	return pts
end

local function rowStart(x, y)
	local id = activeCmd()
	local wx, _, wz = groundPoint(x, y)
	if id and id < 0 and wx then
		row = { udid = -id, x0 = wx, z0 = wz, x1 = wx, z1 = wz }
		row.points = rowPoints(row.udid, wx, wz, wx, wz)
	end
end

local function rowMove(x, y)
	local wx, _, wz = groundPoint(x, y)
	if row and wx then
		row.x1, row.z1 = wx, wz
		row.points = rowPoints(row.udid, row.x0, row.z0, wx, wz)
	end
end

local function rowFinish()
	if debugLog then
		spEcho(string.format("[touch] row %s points %d", tostring(row and row.udid), row and #row.points or -1))
	end
	if not row then
		return
	end
	local sel = Spring.GetSelectedUnits()
	local queue = (direct and queueOn()) or queueHeld()
	for i, p in ipairs(row.points) do
		local opts = (queue or i > 1) and { "shift" } or {}
		Spring.GiveOrderToUnitArray(sel, -row.udid, p, opts)
	end
	row = nil
	if not queue then
		spSetActiveCommand(nil)
	end
end

function handlers.lpress(x, y)
	if mode == "draw" then
		drawStart(x, y)
		return
	end
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowStart(x, y)
		return
	end
	if direct then
		if mode == "map" or mode == "boxmode" then
			box = { x0 = x, y0 = y, x1 = x, y1 = y }
		end
		return
	end
	if echoDidIt() then
		return
	end
	if mode == "ui" then
		uiHeld = true
		dropPreview()
	end
	press(LEFT)
end

function handlers.ldrag(x, y)
	if mode == "draw" then
		drawMove(x, y)
		return
	end
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowMove(x, y)
	elseif box then
		box.x1, box.y1 = x, y
	end
end

function handlers.lrelease(x, y)
	heldDrag = nil
	uiHeld = false
	if mode == "draw" then
		drawEnd(x, y)
		return
	end
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowMove(x, y)
		rowFinish()
		haptic("success")
		return
	end
	if box then
		box.x1, box.y1 = x, y
		boxSelect(box)
		box = nil
		return
	end
	if echoDidIt() then
		return
	end
	release(LEFT)
end

-- the system cancelled a left drag: an armed shape or a building row is dropped
-- unfinished; a box selection still lets go of the button (the engine has no cancel)
function handlers.lcancel(x, y)
	heldDrag = nil
	uiHeld = false
	if mode == "draw" then
		drawn = nil
		return
	end
	if mode == "ghost" then
		row = nil
		return
	end
	if box then
		box = nil
		return
	end
	if echoDidIt() then
		return
	end
	x, y = place(x, y)
	cursorTo(x, y)
	release(LEFT)
end

function handlers.rarm(x, y)
	holdX = nil
	if mode == "buttons" then
		return
	end
	armX, armY, armT = x, y, now()
	haptic("medium")
end

function handlers.rpress(x, y)
	if mode == "buttons" then
		local tc = commands()
		if tc and tc.longPress then
			tc.longPress(x, y)
			haptic("medium")
		end
		return
	end
	if mode == "ui" then
		uiHeld = true
		dropPreview()
	end
	cursorTo(x, y)
	press(RIGHT)
end

function handlers.rdrag(x, y)
	if mode == "buttons" then
		return
	end
	cursorTo(x, y)
end

function handlers.rrelease(x, y)
	armX = nil
	uiHeld = false
	if mode == "buttons" then
		return
	end
	cursorTo(x, y)
	release(RIGHT)
end

function handlers.camstart(cx, cy)
	holdX = nil
	local cam = camera()
	if cam then
		cam.begin(cx, cy)
	end
end

function handlers.pan(x0, y0, x1, y1)
	local cam = camera()
	if cam then
		cam.pan(x0, y0, x1, y1)
	end
end

function handlers.pinch(scale, cx, cy)
	local cam = camera()
	if cam then
		cam.zoom(scale, cx, cy)
	end
end

function handlers.tilt(dy)
	local cam = camera()
	if cam and cam.tilt then
		cam.tilt(dy)
	end
end

-- with an engine building armed a twist turns the building a quarter at a time
-- instead of the camera
local twistAcc = 0
function handlers.twist(radians, cx, cy)
	local id = activeCmd()
	if id and id < 0 and not armedSpec then
		twistAcc = twistAcc + radians
		while twistAcc > math.pi / 4 do
			spSendCommands("buildfacing inc")
			twistAcc = twistAcc - math.pi / 2
			haptic("light")
		end
		while twistAcc < -math.pi / 4 do
			spSendCommands("buildfacing dec")
			twistAcc = twistAcc + math.pi / 2
			haptic("light")
		end
		return
	end
	local cam = camera()
	if cam then
		cam.rotate(radians, cx, cy)
	end
end

function handlers.camend()
	twistAcc = 0
	local cam = camera()
	if cam then
		cam.finish()
	end
	-- the legacy ghost stays where it was parked (a spec's ghost keeps the cursor itself)
	if ghostX and activeCmd() and activeCmd() < 0 and not armedSpec then
		cursorTo(ghostX, ghostY)
	end
end

-- two finger tap: the armed order's owner decides; else back out of what is armed
function handlers.twotap(cx, cy, ax, ay, bx, by)
	if armedSpec then
		local a, b
		if ax and bx then
			local x1, y1, z1 = groundPoint(ax, ay)
			local x2, y2, z2 = groundPoint(bx, by)
			a = x1 and { x1, y1, z1 } or nil
			b = x2 and { x2, y2, z2 } or nil
		end
		call(armedSpec.onTwoTap, a, b)
		return
	end
	local activeIndex = spGetActiveCommand()
	if activeIndex and activeIndex > 0 then
		spSetActiveCommand(nil)
	else
		spSelectUnitArray({})
	end
	haptic("light")
end

-- TouchCameraOnly 1: drop one finger output, keep two finger camera moves.
-- For a Mac trackpad, whose fingers also drive the real mouse.
local cameraKinds = { camstart = true, pan = true, pinch = true, twist = true, tilt = true, camend = true, camlock = true }
local cameraOnly = false

local UI_ENDS = { tap = true, lrelease = true, lcancel = true, rrelease = true }

local function emit(kind, ...)
	if cameraOnly and not cameraKinds[kind] then
		return
	end
	if direct and mode == "ui" and not cameraKinds[kind] then
		-- the engine's touch to mouse has this finger; Mobile Build waits for it to lift
		if UI_ENDS[kind] then
			uiHeld = false
		end
		return
	end
	if debugLog and kind ~= "hover" and kind ~= "pan" and kind ~= "ldrag" and kind ~= "rdrag" and kind ~= "tilt" then
		spEcho(string.format("[touch] %s mode %s active %s %s", kind, mode, tostring(activeCmd()),
			kind == "camlock" and tostring((...)) or ""))
	end
	local h = handlers[kind]
	if h then
		h(...)
	end
end

--------------------------------------------------------------------------------
-- finger routing: a finger that lands on a phone panel belongs to it until it
-- lifts; every other finger goes to the recogniser

local panelFinger = {} -- finger id -> panel record
-- every finger down now, real or /touchsim: id -> { x, y, t } (WG.touchGestures.fingers)
local fingerMarks = {}
local fingerDownCount = 0

local function fingerDown(id, x, y)
	fingerMarks[id] = { x = x, y = y, t = now() }
	fingerDownCount = fingerDownCount + 1
	local kit = UI()
	local p = kit and kit.panelAt and kit.panelAt(x, y)
	if p and p.touch then
		panelFinger[id] = p
		p.touch("down", id, x, y)
		return
	end
	gestures:down(id, x, y, now())
end

local function fingerMove(id, x, y)
	local f = fingerMarks[id]
	if f then
		f.x, f.y = x, y
	end
	local p = panelFinger[id]
	if p then
		p.touch("move", id, x, y)
		return
	end
	gestures:move(id, x, y, now())
end

local function fingerUp(id, x, y)
	fingerMarks[id] = nil
	local p = panelFinger[id]
	if p then
		panelFinger[id] = nil
		p.touch("up", id, x, y)
		return
	end
	gestures:up(id, x, y, now())
end

-- the system took the finger: a panel gets "cancel", the map drops what it was doing
local function fingerCancel(id, x, y)
	fingerMarks[id] = nil
	local p = panelFinger[id]
	if p then
		panelFinger[id] = nil
		p.touch("cancel", id, x, y)
		return
	end
	gestures:cancel(true)
	heldDrag = nil -- a hold that had not moved yet arms nothing for the next touch
end

-- fingers the app marked cancelled (a move with pressure below 0), until they lift
local cancelled = {}

local function fingerLift(id, x, y)
	if cancelled[id] then
		cancelled[id] = nil
		fingerCancel(id, x, y)
	else
		fingerUp(id, x, y)
	end
end

--------------------------------------------------------------------------------
-- Finger events, one list for both sources: Spring.GetTouches() (touch patch v2) polled
-- each Update, or the engine's touch call-ins (registered as globals, see Initialize),
-- turned into the same events as they arrive. x, y are screen pixels in the MousePress
-- convention; the device 0..1 position is unused here.

local touchSource -- "poll", "callins" or nil (only /touchsim)
local fingerIsDown = {} -- real fingers down now, so an up or cancel is counted once

-- Polled fingers the engine turned into the mouse (touch patch v2, touch to mouse on
-- BAR's interface) are left alone: known by a mouse flag on the event, or by a left press
-- this widget did not make (it makes none) arriving just before the finger.
local mouseFinger = {}
local enginePressT

local function touchEvent(kind, id, x, y, pressure, toMouse)
	if touchSource == "poll" then
		if kind == "down" and (toMouse or (enginePressT and now() - enginePressT < 0.25)) then
			enginePressT = nil
			mouseFinger[id] = true
			return
		end
		if mouseFinger[id] then
			if kind == "up" or kind == "cancel" then
				mouseFinger[id] = nil
			end
			return
		end
	end
	if kind == "down" then
		if not fingerIsDown[id] then
			fingerIsDown[id] = true
			fingersDown = fingersDown + 1
		end
		fingerDown(id, x, y)
	elseif kind == "move" then
		if pressure and pressure < 0 then
			cancelled[id] = true -- the app's cancel mark; the up follows
			return
		end
		fingerMove(id, x, y)
	elseif kind == "up" or kind == "cancel" then
		if fingerIsDown[id] then
			fingerIsDown[id] = nil
			fingersDown = math.max(0, fingersDown - 1)
		end
		if kind == "cancel" then
			cancelled[id] = true
		end
		fingerLift(id, x, y)
	end
end

local function pollTouches()
	local list = Spring.GetTouches()
	if type(list) ~= "table" then
		return
	end
	for _, raw in ipairs(list) do
		local e = Orders.touchEvent(raw)
		if e then
			touchEvent(e.kind, e.id, e.x, e.y, e.pressure, e.mouse)
		end
	end
end

-- Returning nothing lets other handlers see the event too.
local function touchDown(id, x, y, pressure)
	touchEvent("down", id, x, y, pressure)
end

local function touchMove(id, x, y, dx, dy, pressure)
	touchEvent("move", id, x, y, pressure)
end

local function touchUp(id, x, y)
	touchEvent("up", id, x, y)
end

-- A left press while a finger is down that this widget did not make is SDL's
-- echo of the finger. Seen once, it is there for the rest of this engine run.
-- Never claims the press: the echo still has to reach the interface.
function widget:MousePress(x, y, button)
	if touchSource == "poll" and button == LEFT then
		enginePressT = now()
		return false
	end
	if touchSource == "callins" and not direct and button == LEFT and not emitting and fingersDown > 0
		and not echoMode then
		echoMode = true
		spEcho("Touch Input: SDL also sends fingers as mouse clicks; clicking on interface is left to it, "
			.. "and TouchMouseEmulation is set to 0 for the next start")
		Spring.SetConfigInt("TouchMouseEmulation", 0)
	end
	return false
end

--------------------------------------------------------------------------------
-- /touchsim: scripted finger sequences, for testing on a desktop build with no
-- touch screen. Each step is {delay, "down"|"move"|"up"|"cancel", id, fx, fy} with fx,fy
-- as fractions of the view, so a script plays the same at any resolution. The
-- fingers go through the same routing as real ones (panels first).

local scripts = {
	tap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.08, "up", 1, 0.50, 0.50 },
	},
	-- one finger drag: pans the map; with an order or a building armed, it
	-- draws the order or moves the ghost
	drag = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.05, "move", 1, 0.45, 0.45 },
		{ 0.10, "move", 1, 0.55, 0.50 },
		{ 0.10, "move", 1, 0.60, 0.50 },
		{ 0.10, "up", 1, 0.60, 0.50 },
	},
	-- a slow drag of many steps, for drawn lines and circles
	draw = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.05, "move", 1, 0.43, 0.41 },
		{ 0.05, "move", 1, 0.46, 0.42 },
		{ 0.05, "move", 1, 0.49, 0.43 },
		{ 0.05, "move", 1, 0.52, 0.44 },
		{ 0.05, "move", 1, 0.55, 0.45 },
		{ 0.05, "move", 1, 0.58, 0.46 },
		{ 0.05, "up", 1, 0.58, 0.46 },
	},
	-- hold, then drag: box select on the map, a row of buildings with a ghost
	holdbox = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.40, "move", 1, 0.45, 0.45 },
		{ 0.10, "move", 1, 0.55, 0.55 },
		{ 0.10, "move", 1, 0.60, 0.60 },
		{ 0.10, "up", 1, 0.60, 0.60 },
	},
	-- hold still, then lift: a tap
	holdtap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.50, "up", 1, 0.50, 0.50 },
	},
	doubletap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.06, "up", 1, 0.50, 0.50 },
		{ 0.10, "down", 1, 0.50, 0.50 },
		{ 0.06, "up", 1, 0.50, 0.50 },
	},
	-- a 90 degree twist about the first finger
	twist = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.02, "down", 2, 0.55, 0.50 },
		{ 0.05, "move", 2, 0.55, 0.58 },
		{ 0.05, "move", 2, 0.53, 0.65 },
		{ 0.05, "move", 2, 0.50, 0.70 },
		{ 0.05, "up", 1, 0.45, 0.50 },
		{ 0.00, "up", 2, 0.50, 0.70 },
	},
	-- a twist whose second finger lands late: the first finger has already moved
	-- 15 pt and started a one finger pan (BAR Mobile 0.22 hands that to the twist)
	twistlate = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.03, "move", 1, 0.45, 0.535 },
		{ 0.08, "down", 2, 0.55, 0.50 },
		{ 0.05, "move", 2, 0.55, 0.58 },
		{ 0.05, "move", 2, 0.53, 0.65 },
		{ 0.05, "move", 2, 0.50, 0.70 },
		{ 0.05, "up", 1, 0.45, 0.535 },
		{ 0.00, "up", 2, 0.50, 0.70 },
	},
	-- both fingers up together, spacing steady
	tilt = {
		{ 0.00, "down", 1, 0.45, 0.40 },
		{ 0.02, "down", 2, 0.55, 0.40 },
		{ 0.05, "move", 1, 0.45, 0.46 },
		{ 0.00, "move", 2, 0.55, 0.46 },
		{ 0.05, "move", 1, 0.45, 0.52 },
		{ 0.00, "move", 2, 0.55, 0.52 },
		{ 0.05, "move", 1, 0.45, 0.58 },
		{ 0.00, "move", 2, 0.55, 0.58 },
		{ 0.05, "up", 1, 0.45, 0.58 },
		{ 0.00, "up", 2, 0.55, 0.58 },
	},
	-- hold, then drag right and then up: a bent row of buildings (BAR Mobile 0.24)
	bentline = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.45, "move", 1, 0.44, 0.40 },
		{ 0.05, "move", 1, 0.48, 0.40 },
		{ 0.05, "move", 1, 0.52, 0.40 },
		{ 0.05, "move", 1, 0.52, 0.45 },
		{ 0.05, "move", 1, 0.52, 0.50 },
		{ 0.05, "move", 1, 0.52, 0.55 },
		{ 0.05, "up", 1, 0.52, 0.55 },
	},
	-- two fingers tapped apart diagonally: a block of buildings between them
	blocktap = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.02, "down", 2, 0.52, 0.56 },
		{ 0.10, "up", 1, 0.40, 0.40 },
		{ 0.00, "up", 2, 0.52, 0.56 },
	},
	-- a real two finger pitch: the fingers out of step, one leading, drifting a little
	tiltreal = {
		{ 0.00, "down", 1, 0.45, 0.40 },
		{ 0.02, "down", 2, 0.55, 0.395 },
		{ 0.05, "move", 2, 0.553, 0.45 },
		{ 0.00, "move", 1, 0.447, 0.42 },
		{ 0.05, "move", 2, 0.556, 0.51 },
		{ 0.00, "move", 1, 0.444, 0.47 },
		{ 0.05, "move", 2, 0.558, 0.57 },
		{ 0.00, "move", 1, 0.442, 0.54 },
		{ 0.05, "up", 1, 0.442, 0.54 },
		{ 0.00, "up", 2, 0.558, 0.57 },
	},
	box = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.05, "move", 1, 0.45, 0.45 },
		{ 0.10, "move", 1, 0.55, 0.55 },
		{ 0.10, "move", 1, 0.60, 0.60 },
		{ 0.10, "up", 1, 0.60, 0.60 },
	},
	long = {
		{ 0.00, "down", 1, 0.60, 0.50 },
		{ 0.60, "up", 1, 0.60, 0.50 },
	},
	line = {
		{ 0.00, "down", 1, 0.50, 0.40 },
		{ 0.60, "move", 1, 0.55, 0.40 },
		{ 0.05, "move", 1, 0.60, 0.40 },
		{ 0.05, "move", 1, 0.65, 0.40 },
		{ 0.05, "up", 1, 0.65, 0.40 },
	},
	pan = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.02, "down", 2, 0.55, 0.50 },
		{ 0.05, "move", 1, 0.40, 0.50 },
		{ 0.00, "move", 2, 0.50, 0.50 },
		{ 0.05, "move", 1, 0.35, 0.50 },
		{ 0.00, "move", 2, 0.45, 0.50 },
		{ 0.05, "up", 1, 0.35, 0.50 },
		{ 0.00, "up", 2, 0.45, 0.50 },
	},
	pinch = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.02, "down", 2, 0.55, 0.50 },
		{ 0.05, "move", 1, 0.40, 0.50 },
		{ 0.00, "move", 2, 0.60, 0.50 },
		{ 0.05, "move", 1, 0.35, 0.50 },
		{ 0.00, "move", 2, 0.65, 0.50 },
		{ 0.05, "up", 1, 0.35, 0.50 },
		{ 0.00, "up", 2, 0.65, 0.50 },
	},
	twotap = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.02, "down", 2, 0.55, 0.50 },
		{ 0.10, "up", 1, 0.45, 0.50 },
		{ 0.00, "up", 2, 0.55, 0.50 },
	},
	-- finger 1 held on a point (a panel: hold Queue) while finger 2 taps the
	-- map at fx + 0.2: two hands at once
	holdandtap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.30, "down", 2, 0.70, 0.50 },
		{ 0.08, "up", 2, 0.70, 0.50 },
		{ 0.30, "up", 1, 0.50, 0.50 },
	},
}

local sim -- {steps, i, nextT}
-- scripts sent while one is still playing (BAR Mobile 0.30): each waits for the one
-- before it to lift. Until 0.30 a new /touchsim replaced the script in progress, so on a
-- frame stall longer than a test's wait the old finger never lifted: the recogniser kept
-- it down, and the next map touch's lift tapped where the old one had landed
-- (docs/touch-controls.md, Orders flake)
local simQueue = {}

local function startSim(s)
	s.i, s.nextT = 1, now() + s.steps[1][1]
	sim = s
end

local function playSim(s)
	if sim then
		simQueue[#simQueue + 1] = s
	else
		startSim(s)
	end
end

local function runSim(_, _, words)
	local name = words and words[1]
	local steps = name and scripts[name]
	if not steps and name ~= "dragto" then
		local names = {}
		for k in pairs(scripts) do
			names[#names + 1] = k
		end
		table.sort(names)
		spEcho("touchsim: one of " .. table.concat(names, ", "))
		return true
	end
	-- "/touchsim tap 0.9 0.5": move the whole script so it starts at fx, fy
	local fx, fy = tonumber(words[2]), tonumber(words[3])
	if name == "dragto" then
		-- "/touchsim dragto fx fy tx ty": a finger from one point to another in 0.6 s,
		-- still for 0.15 s at the end, then up (a card onto a group, a type off a panel).
		-- "/touchsim dragto fx fy tx ty cancel": the system cancels it instead of the lift
		local tx, ty = tonumber(words[4]), tonumber(words[5])
		if not (fx and fy and tx and ty) then
			spEcho("touchsim dragto needs fx fy tx ty")
			return true
		end
		local st = { { 0.00, "down", 1, fx, fy } }
		for i = 1, 12 do
			local k = i / 12
			st[#st + 1] = { 0.05, "move", 1, fx + (tx - fx) * k, fy + (ty - fy) * k }
		end
		st[#st + 1] = { 0.15, words[6] == "cancel" and "cancel" or "up", 1, tx, ty }
		playSim({ steps = st, ox = 0, oy = 0 })
		return true
	end
	local ox, oy = 0, 0
	if fx and fy then
		ox, oy = fx - steps[1][4], fy - steps[1][5]
	end
	playSim({ steps = steps, ox = ox, oy = oy })
	return true
end

local function stepSim()
	if not sim then
		return
	end
	local vsx, vsy = Spring.GetViewGeometry()
	local t = now()
	while sim and t >= sim.nextT do
		local s = sim.steps[sim.i]
		local x, y = (s[4] + sim.ox) * vsx, (s[5] + sim.oy) * vsy
		local id = 100 + s[3] -- clear of real finger slots 0 to 9
		if s[2] == "down" then
			fingerDown(id, x, y)
		elseif s[2] == "move" then
			fingerMove(id, x, y)
		elseif s[2] == "cancel" then
			-- as the app sends it: the mark, then the lift
			cancelled[id] = true
			fingerLift(id, x, y)
		else
			fingerUp(id, x, y)
		end
		sim.i = sim.i + 1
		local nextStep = sim.steps[sim.i]
		if nextStep then
			sim.nextT = sim.nextT + nextStep[1]
		else
			sim = nil
			if simQueue[1] then
				startSim(table.remove(simQueue, 1))
			end
		end
	end
end

--------------------------------------------------------------------------------
-- WG.touchGestures (header)

local api = { version = 1 }

-- a finger on BAR's interface is pressing: Mobile Build keeps its preview off meanwhile
function api.uiHeld()
	return uiHeld
end

function api.arm(spec)
	assert(type(spec) == "table", "touchGestures.arm needs a spec table")
	local old = armedSpec
	armedSpec = spec
	drawn = nil
	if old and old ~= spec then
		call(old.onCancel)
	end
	return spec
end

function api.disarm(handle)
	if handle == nil or handle == armedSpec then
		armedSpec = nil
		drawn = nil
	end
end

function api.armed()
	return armedSpec
end

function api.drawing()
	return drawn
end

function api.state()
	if not gestures then
		return "idle"
	end
	local ph = gestures:phase()
	if ph == "drag" and mode == "map" then
		return "box"
	end
	if ph == "drag" and mode == "draw" then
		return "draw"
	end
	return ph
end

function api.rotationEnabled()
	return Spring.GetConfigInt("TouchCameraRotate", 1) == 1
end

function api.setRotationEnabled(on)
	Spring.SetConfigInt("TouchCameraRotate", on and 1 or 0)
	if gestures then
		gestures.cfg.rotate = on and true or false
	end
end

function api.resetRotation()
	local cam = camera()
	if cam and cam.resetRotation then
		cam.resetRotation()
	end
end

api.haptic = haptic

-- the fingers down now (real and /touchsim): { [id] = { x, y, t } }, and how many have
-- come down so far (hints close on any touch; the test videos draw the fingers)
function api.fingers()
	return fingerMarks
end

function api.fingerDownCount()
	return fingerDownCount
end

-- /touchsim scripts still to play, the one playing included (0.30, for the live tests)
function api.simPending()
	return (sim and 1 or 0) + #simQueue
end

--------------------------------------------------------------------------------

function widget:Initialize()
	timer0 = spGetTimer()
	cameraOnly = Spring.GetConfigInt("TouchCameraOnly", 0) == 1
	-- No edge scrolling (BAR Mobile 0.24): a finger leaves the cursor where it lifted, and
	-- after a tap on interface the cursor is parked at the top edge. The engine scrolls the
	-- camera while the cursor sits at a screen edge (WindowedEdgeMove, FullscreenEdgeMove,
	-- on by default), so a tap on Ready sent the camera off into the distance until the
	-- next touch moved the cursor. Set in the overlay, not saved: TouchEdgeMove 1 keeps it.
	if Spring.GetConfigInt("TouchEdgeMove", 0) ~= 1 then
		Spring.SetConfigInt("WindowedEdgeMove", 0, true)
		Spring.SetConfigInt("FullscreenEdgeMove", 0, true)
	end
	local ppp = pxPerPoint()
	gestures = Gestures.new(emit, {
		slop = 10 * ppp,
		stillSlop = 6 * ppp,
		rotate = api.rotationEnabled(),
	}, classify)

	local callins = Script.GetCallInList and Script.GetCallInList() or {}
	if Spring.GetTouches then
		touchSource = "poll"
	elseif callins.TouchDown ~= nil and callins.TouchMove ~= nil and callins.TouchUp ~= nil then
		-- BAR refuses a user widget engine call-in names: RegisterGlobal says false. Older
		-- handlers return nothing, and the emulated path registers as it always has.
		local ok = widgetHandler:RegisterGlobal("TouchDown", touchDown)
		if ok ~= false or not direct then
			widgetHandler:RegisterGlobal("TouchMove", touchMove)
			widgetHandler:RegisterGlobal("TouchUp", touchUp)
			Script.UpdateCallIn("TouchDown")
			Script.UpdateCallIn("TouchMove")
			Script.UpdateCallIn("TouchUp")
			touchSource = "callins"
		else
			spEcho("Touch Input: the touch call-ins are refused here and the engine has no "
				.. "Spring.GetTouches, only /touchsim works")
		end
	else
		spEcho("Touch Input: engine has no touch call-ins, only /touchsim works")
	end
	engineHasTouch = touchSource ~= nil
	if direct then
		spEcho("Touch Input: direct orders (no emulated input), fingers from "
			.. (touchSource == "poll" and "Spring.GetTouches" or touchSource or "/touchsim only"))
	end

	widgetHandler:AddAction("touchsim", runSim, nil, "t")
	WG.touchInput = {
		engineHasTouch = engineHasTouch,
		direct = direct, -- orders given directly, no emulated input (header)
		-- where a parked build ghost is, for the confirm button
		ghost = function() return ghostX, ghostY end,
		haptic = haptic,
	}
	WG.touchGestures = api
end

function widget:Shutdown()
	if gestures then
		gestures:cancel()
	end
	for id, p in pairs(panelFinger) do
		p.touch("cancel", id)
	end
	panelFinger = {}
	if clearEmulatedInput and not direct then
		clearEmulatedInput()
	end
	if touchSource == "callins" then
		for _, name in ipairs({ "TouchDown", "TouchMove", "TouchUp" }) do
			widgetHandler:DeregisterGlobal(name)
			Script.UpdateCallIn(name)
		end
	end
	widgetHandler:RemoveAction("touchsim")
	WG.touchInput = nil
	if WG.touchGestures == api then
		WG.touchGestures = nil
	end
end

-- a building picked in the build menu leaves the cursor on the menu, so park
-- its ghost in the middle of the view where it can be seen and dragged
local lastBuild
local function watchBuild()
	local id = activeCmd()
	local building = id and id < 0 and id or nil
	if building and building ~= lastBuild then
		local vsx, vsy = Spring.GetViewGeometry()
		ghostX, ghostY = vsx * 0.5, vsy * 0.5
		if not armedSpec then
			cursorTo(ghostX, ghostY)
		end
	elseif not building then
		ghostX, ghostY = nil, nil
	end
	lastBuild = building
end

function widget:Update()
	if touchSource == "poll" then
		pollTouches()
	end
	watchBuild()
	stepSim()
	if gestures then
		-- Settings can turn rotation on or off mid-game
		gestures.cfg.rotate = Spring.GetConfigInt("TouchCameraRotate", 1) == 1
		gestures:update(now())
	end
	local kit = UI()
	if kit and kit.update and not WG.mobileHud then
		kit.update() -- panel hold timers, when Mobile HUD is not there to run them
	end
end

-- direct path: what one finger draws for an order armed in the engine (Mobile Orders
-- draws its own orders), a line with a dot per unit or the area circle
function widget:DrawWorld()
	local d = drawn
	if not (d and engineArmedSpec and not armedSpec) then
		return
	end
	gl.DepthTest(false)
	gl.Color(0.5, 1, 0.5, 0.85)
	gl.LineWidth(3)
	if d.shape == "line" and d.points then
		local pts = d.points
		if d.tail then
			pts = { unpack(pts) }
			pts[#pts + 1] = d.tail
		end
		gl.BeginEnd(GL.LINE_STRIP, function()
			for _, p in ipairs(pts) do
				gl.Vertex(p[1], p[2] + 4, p[3])
			end
		end)
		local n = math.max(1, Spring.GetSelectedUnitsCount())
		gl.PointSize(8)
		gl.BeginEnd(GL.POINTS, function()
			for _, t in ipairs(Orders.formationTargets(pts, n)) do
				gl.Vertex(t[1], t[2] + 5, t[3])
			end
		end)
		gl.PointSize(1)
	elseif d.shape == "circle" and d.radius and d.radius > 0 then
		gl.BeginEnd(GL.LINE_LOOP, function()
			for i = 0, 47 do
				local a = i / 48 * 2 * math.pi
				local x, z = d.x + math.cos(a) * d.radius, d.z + math.sin(a) * d.radius
				gl.Vertex(x, (Spring.GetGroundHeight(x, z) or d.y) + 4, z)
			end
		end)
	end
	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
	gl.DepthTest(true)
end

local function ring(x, y, t, r, g, b, maxPt, minPt)
	local age = now() - t
	local ppp = pxPerPoint()
	local rad = (maxPt - math.min(age / 0.25, 1) * (maxPt - minPt)) * ppp
	gl.Color(r, g, b, 0.9)
	gl.LineWidth(2 * ppp)
	gl.BeginEnd(GL.LINE_LOOP, function()
		for i = 0, 31 do
			local a = i / 32 * 2 * math.pi
			gl.Vertex(x + math.cos(a) * rad, y + math.sin(a) * rad)
		end
	end)
	gl.LineWidth(1)
end

local GOLD = { 1, 0.85, 0.2 }

-- feedback: a small gold ring that closes over the first quarter second when a
-- hold is ready to box select (or lay a row), and stays round the start point
-- while the box is dragged; the legacy long press ring
function widget:DrawScreen()
	local ph = gestures and gestures.state
	if holdX and (ph == "held" or ph == "ldrag") then
		local kit = UI()
		local gold = kit and kit.color and kit.color.gold or GOLD
		ring(holdX, holdY, holdT, gold[1], gold[2], gold[3], 18, 12)
	elseif holdX then
		holdX = nil
	end
	if armX then
		ring(armX, armY, armT, 1, 0.85, 0.3, 28, 18)
	end
	-- a ghost lifted above a dragging finger: a line from the finger up to it and a small
	-- ring where the finger is, so the gap reads as deliberate
	local d = drawn
	if d and d.shape == "ghost" and d.lifted and d.fx then
		local ppp = pxPerPoint()
		local gy = d.fy + ghostOffset()
		local kit = UI()
		local w = kit and kit.color and kit.color.white or { 1, 1, 1, 1 }
		gl.Color(w[1], w[2], w[3], 0.55)
		gl.LineWidth(1.5 * ppp)
		gl.BeginEnd(GL.LINES, function()
			gl.Vertex(d.fx, d.fy + 7 * ppp)
			gl.Vertex(d.fx, gy - 4 * ppp)
		end)
		gl.LineWidth(1)
		ring(d.fx, d.fy, now() - 1, w[1], w[2], w[3], 7, 7)
	end
	-- the direct path's own selection box: a light fill and an outline, as BAR's
	local b = box
	if b and (b.x0 ~= b.x1 or b.y0 ~= b.y1) then
		local l, t, r, bt = Orders.rect(b.x0, b.y0, b.x1, b.y1)
		gl.Color(1, 1, 1, 0.12)
		gl.Rect(l, bt, r, t)
		gl.Color(1, 1, 1, 0.85)
		gl.LineWidth(1.5 * pxPerPoint())
		gl.BeginEnd(GL.LINE_LOOP, function()
			gl.Vertex(l, bt)
			gl.Vertex(r, bt)
			gl.Vertex(r, t)
			gl.Vertex(l, t)
		end)
		gl.LineWidth(1)
	end
	-- a row of buildings being laid: a square per footprint
	if row and row.points then
		local ppp = pxPerPoint()
		local h = 5 * ppp
		gl.Color(0.4, 1, 0.45, 0.9)
		for _, p in ipairs(row.points) do
			local sx, sy = Spring.WorldToScreenCoords(p[1], p[2], p[3])
			gl.Rect(sx - h, sy - h, sx + h, sy + h)
		end
	end
	gl.Color(1, 1, 1, 1)
end
