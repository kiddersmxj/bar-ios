-- Touch input for BAR on iPhone.
--
-- Takes finger events from the engine's touch call-ins (TouchDown, TouchMove,
-- TouchUp: added by our engine patch patches/recoil/touch-callins.patch, see
-- docs/touch-controls.md), runs them
-- through the gesture recogniser, and turns the result into:
--   * emulated mouse input (debug.emulateMouse*), so taps, drags and long
--     presses reach the engine and every BAR widget exactly as clicks would;
--   * camera moves through WG.touchCamera (touch_camera.lua) for two fingers.
--
-- The iOS build turns SDL's own touch-to-mouse emulation off (config
-- TouchMouseEmulation 0), so nothing but this widget presses mouse buttons. On an engine without the touch call-ins
-- the widget only offers the /touchsim test action.
--
-- An app build whose profile lacks TouchMouseEmulation 0 also sends each first
-- finger as a real left click (the "echo"). Then every tap on a button arrived
-- twice: the echo at touch-down and this widget's click at touch-up, so the
-- Menu opened and shut at once. When the echo shows up, the widget stops
-- clicking on interface itself (the echo does it) and writes
-- TouchMouseEmulation 0 to the settings, so from the next engine start there is
-- no echo (docs/touch-controls.md, Doubled taps).
--
-- Ships inside the game archive (luaui/Widgets), not as a user widget: user
-- widgets get a sandboxed debug table without the emulate functions.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Touch Input",
		desc = "Touch gestures to mouse and camera, for phones",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -2000000, -- before everything else
		enabled = true,
	}
end

local Gestures = VFS.Include(LUAUI_DIRNAME .. "Include/touch_gestures.lua")

local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers
local spEcho = Spring.Echo
local spGetActiveCommand = Spring.GetActiveCommand
local spSetActiveCommand = Spring.SetActiveCommand
local spSelectUnitArray = Spring.SelectUnitArray

local emulateMouseMove = debug.emulateMouseMove
local emulateMousePress = debug.emulateMousePress
local emulateMouseRelease = debug.emulateMouseRelease
local clearEmulatedInput = debug.clearEmulatedInput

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
local armX, armY, armT -- long press feedback ring
local holdX, holdY, holdT -- hold feedback ring (box select, line build)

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

-- iOS haptics need an app hook (docs/touch-controls.md, Haptics). Until the
-- engine has Spring.TouchHaptic this does nothing.
-- TouchDebug 1 logs each gesture event and its mode, for the Mac tests
local debugLog = Spring.GetConfigInt("TouchDebug", 0) == 1

local function haptic(kind)
	if Spring.TouchHaptic then
		Spring.TouchHaptic(kind)
	end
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
	map = { drag = "pan", hold = "left", long = true },
	boxmode = { drag = "left", long = true },
	ghost = { drag = "hover", hold = "left", long = false },
	armedLeft = { drag = "left", long = true },
	armedRight = { drag = "right", long = true },
}

local mode = "map" -- the profile name of the touch in progress

-- the SDL echo (header): fingers down now, whether our own emulated press is
-- running, and whether this engine run has shown an echo
local fingersDown = 0
local emitting = false
local echoMode = false
local ghostX, ghostY -- where the build ghost is parked (the cursor)

local function commands()
	return WG.touchCommands
end

local function activeCmd()
	local _, id = spGetActiveCommand()
	return id
end

local function overUI(x, y)
	if spIsAboveMiniMap(x, y) then
		return true
	end
	local tc = commands()
	return tc and tc.isAboveUI and tc.isAboveUI(x, y) or false
end

local function phoneMenuOpen()
	return WG.topbar and WG.topbar.phoneMenuOpen and WG.topbar.phoneMenuOpen() or false
end

local function classify(x, y)
	local tc = commands()
	if phoneMenuOpen() then
		mode = "ui" -- the game menu covers everything, the touch buttons too
	elseif tc and tc.hit and tc.hit(x, y) then
		mode = "buttons"
		tc.press(x, y)
	elseif overUI(x, y) then
		mode = "ui"
	else
		local id = activeCmd()
		if id and id < 0 then
			mode = "ghost"
		elseif id then
			mode = FORMATION[id] and "armedRight" or "armedLeft"
		elseif tc and tc.boxMode and tc.boxMode() then
			mode = "boxmode"
		else
			mode = "map"
		end
	end
	return PROFILES[mode]
end

-- the build ghost sits this far above the finger, so the finger does not hide it
local function ghostOffset()
	return Spring.GetConfigFloat("TouchGhostOffset", 44) * pxPerPoint()
end

local function place(x, y)
	if mode == "ghost" then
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
	emulateMouseMove(math.floor(x + 0.5), math.floor(y + 0.5))
end

local function press(button)
	emitting = true
	emulateMousePress(button)
	emitting = false
end

local function click(button)
	press(button)
	emulateMouseRelease(button)
end

-- with the echo, a left click on interface or a touch button has already happened
local function echoDidIt()
	return echoMode and (mode == "ui" or mode == "buttons")
end

-- a finger is wide: look for one of my units under the tap and a little around it
local function pickMyUnit(x, y)
	local r = 9 * pxPerPoint()
	local myTeam = spGetMyTeamID()
	local probes = { { 0, 0 }, { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }
	for _, o in ipairs(probes) do
		local kind, id = spTraceScreenRay(x + o[1], y + o[2])
		if kind == "unit" and spGetUnitTeam(id) == myTeam then
			return id, x + o[1], y + o[2]
		end
	end
end

local handlers = {}
local lastTapX, lastTapY, lastTapT = 0, 0, nil

function handlers.hover(x, y)
	if mode == "buttons" then
		return -- the cursor (and a parked build ghost) stays where it was
	end
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
	end
end

-- A tap means, in order:
--   on a touch button or chip: that button
--   with a building armed: on the parked ghost, build it; elsewhere, move the ghost there
--   on BAR's interface, with any other command armed, or with nothing selected:
--     a left click (select, press, give the armed order)
--   on one of my units: select it (a double tap selects all of its type on screen)
--   anywhere else on the map with units selected: the context order (move,
--     attack, reclaim), as a right click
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
	if mode == "ghost" then
		local near = 22 * pxPerPoint()
		if ghostX and math.abs(x - ghostX) <= near and math.abs(y - ghostY) <= near then
			cursorTo(ghostX, ghostY)
			click(LEFT)
			haptic("success")
		else
			ghostX, ghostY = place(x, y)
			cursorTo(ghostX, ghostY)
		end
		return
	end
	if mode == "ui" or activeCmd() then
		cursorTo(x, y)
		click(LEFT)
		return
	end
	-- a second tap where the last one selected a single kind of unit selects
	-- every one of mine of that kind on screen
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
	if uid or spGetSelectedUnitsCount() == 0 then
		lastTapX, lastTapY, lastTapT = x, y, t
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
	haptic("medium")
end

-- A row of buildings, laid by Touch Input itself: the engine's own build drag
-- drops the armed building without ordering anything when driven by emulated
-- input (Mac test, 2026-11-29). Positions are snapped with Pos2BuildPos, one
-- footprint apart along the longer axis of the drag, as the engine's line does.
local row -- {udid, x0, z0, x1, z1, points}

local function queueHeld()
	local tc = commands()
	return tc and tc.queueHeld and tc.queueHeld()
end

local function groundPoint(x, y)
	local kind, pos = spTraceScreenRay(x, y, true)
	if kind == "ground" and pos then
		return pos[1], pos[2], pos[3]
	end
end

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
	local queue = queueHeld()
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
	holdX = nil
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowStart(x, y)
		return
	end
	if echoDidIt() then
		return
	end
	press(LEFT)
end

function handlers.ldrag(x, y)
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowMove(x, y)
	end
end

function handlers.lrelease(x, y)
	x, y = place(x, y)
	cursorTo(x, y)
	if mode == "ghost" then
		ghostX, ghostY = x, y
		rowMove(x, y)
		rowFinish()
		haptic("success")
		return
	end
	if echoDidIt() then
		return
	end
	emulateMouseRelease(LEFT)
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
	if mode == "buttons" then
		return
	end
	cursorTo(x, y)
	emulateMouseRelease(RIGHT)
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

-- with a building armed a twist turns the building a quarter at a time
-- instead of the camera
local twistAcc = 0
function handlers.twist(radians, cx, cy)
	local id = activeCmd()
	if id and id < 0 then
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
		cam.rotate(radians)
	end
end

function handlers.camend()
	twistAcc = 0
	local cam = camera()
	if cam then
		cam.finish()
	end
	-- the ghost stays where it was parked
	if ghostX and activeCmd() and activeCmd() < 0 then
		cursorTo(ghostX, ghostY)
	end
end

-- two finger tap: back out of whatever is in progress
function handlers.twotap(cx, cy)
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
local cameraKinds = { camstart = true, pan = true, pinch = true, twist = true, camend = true }
local cameraOnly = false

local function emit(kind, ...)
	if cameraOnly and not cameraKinds[kind] then
		return
	end
	if debugLog and kind ~= "hover" and kind ~= "pan" and kind ~= "ldrag" and kind ~= "rdrag" then
		spEcho(string.format("[touch] %s mode %s active %s", kind, mode, tostring(activeCmd())))
	end
	local h = handlers[kind]
	if h then
		h(...)
	end
end

--------------------------------------------------------------------------------
-- engine touch call-ins (registered as globals, see Initialize). x, y are
-- screen pixels in the MousePress convention; the engine also passes nx, ny
-- (0..1 of the touch device) last, unused here. Returning nothing lets other
-- handlers see the event too.

local function touchDown(id, x, y, pressure)
	fingersDown = fingersDown + 1
	gestures:down(id, x, y, now())
end

local function touchMove(id, x, y, dx, dy, pressure)
	gestures:move(id, x, y, now())
end

local function touchUp(id, x, y)
	fingersDown = math.max(0, fingersDown - 1)
	gestures:up(id, x, y, now())
end

-- A left press while a finger is down that this widget did not make is SDL's
-- echo of the finger. Seen once, it is there for the rest of this engine run.
-- Never claims the press: the echo still has to reach the interface.
function widget:MousePress(x, y, button)
	if engineHasTouch and button == LEFT and not emitting and fingersDown > 0 and not echoMode then
		echoMode = true
		spEcho("Touch Input: SDL also sends fingers as mouse clicks; clicking on interface is left to it, "
			.. "and TouchMouseEmulation is set to 0 for the next start")
		Spring.SetConfigInt("TouchMouseEmulation", 0)
	end
	return false
end

--------------------------------------------------------------------------------
-- /touchsim: scripted finger sequences, for testing on a desktop build with no
-- touch screen. Each step is {delay, "down"|"move"|"up", id, fx, fy} with fx,fy
-- as fractions of the view, so a script plays the same at any resolution.

local scripts = {
	tap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.08, "up", 1, 0.50, 0.50 },
	},
	-- one finger drag: pans the map; with a command or a building armed, a
	-- formation line, an area or the ghost following the finger
	drag = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.05, "move", 1, 0.45, 0.45 },
		{ 0.10, "move", 1, 0.55, 0.50 },
		{ 0.10, "move", 1, 0.60, 0.50 },
		{ 0.10, "up", 1, 0.60, 0.50 },
	},
	-- hold, then drag: box select on the map, a line of buildings with a ghost
	holdbox = {
		{ 0.00, "down", 1, 0.40, 0.40 },
		{ 0.40, "move", 1, 0.45, 0.45 },
		{ 0.10, "move", 1, 0.55, 0.55 },
		{ 0.10, "move", 1, 0.60, 0.60 },
		{ 0.10, "up", 1, 0.60, 0.60 },
	},
	doubletap = {
		{ 0.00, "down", 1, 0.50, 0.50 },
		{ 0.06, "up", 1, 0.50, 0.50 },
		{ 0.10, "down", 1, 0.50, 0.50 },
		{ 0.06, "up", 1, 0.50, 0.50 },
	},
	twist = {
		{ 0.00, "down", 1, 0.45, 0.50 },
		{ 0.02, "down", 2, 0.55, 0.50 },
		{ 0.05, "move", 2, 0.55, 0.58 },
		{ 0.05, "move", 2, 0.53, 0.65 },
		{ 0.05, "move", 2, 0.50, 0.70 },
		{ 0.05, "up", 1, 0.45, 0.50 },
		{ 0.00, "up", 2, 0.50, 0.70 },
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
}

local sim -- {steps, i, nextT}

local function runSim(_, _, words)
	local name = words and words[1]
	local steps = name and scripts[name]
	if not steps then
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
	local ox, oy = 0, 0
	if fx and fy then
		ox, oy = fx - steps[1][4], fy - steps[1][5]
	end
	sim = { steps = steps, i = 1, nextT = now() + steps[1][1], ox = ox, oy = oy }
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
		if s[2] == "down" then
			gestures:down(s[3], x, y, t)
		elseif s[2] == "move" then
			gestures:move(s[3], x, y, t)
		else
			gestures:up(s[3], x, y, t)
		end
		sim.i = sim.i + 1
		local nextStep = sim.steps[sim.i]
		if nextStep then
			sim.nextT = sim.nextT + nextStep[1]
		else
			sim = nil
		end
	end
end

--------------------------------------------------------------------------------

function widget:Initialize()
	if not (emulateMouseMove and emulateMousePress and emulateMouseRelease) then
		spEcho("Touch Input: debug.emulateMouse* missing, needs to run as a game widget on a recent engine")
		widgetHandler:RemoveWidget()
		return
	end

	timer0 = spGetTimer()
	cameraOnly = Spring.GetConfigInt("TouchCameraOnly", 0) == 1
	local ppp = pxPerPoint()
	gestures = Gestures.new(emit, { slop = 10 * ppp }, classify)

	local callins = Script.GetCallInList and Script.GetCallInList() or {}
	engineHasTouch = callins.TouchDown ~= nil and callins.TouchMove ~= nil and callins.TouchUp ~= nil
	if engineHasTouch then
		widgetHandler:RegisterGlobal("TouchDown", touchDown)
		widgetHandler:RegisterGlobal("TouchMove", touchMove)
		widgetHandler:RegisterGlobal("TouchUp", touchUp)
		Script.UpdateCallIn("TouchDown")
		Script.UpdateCallIn("TouchMove")
		Script.UpdateCallIn("TouchUp")
	else
		spEcho("Touch Input: engine has no touch call-ins, only /touchsim works")
	end

	widgetHandler:AddAction("touchsim", runSim, nil, "t")
	WG.touchInput = {
		engineHasTouch = engineHasTouch,
		-- where a parked build ghost is, for the confirm button
		ghost = function() return ghostX, ghostY end,
		haptic = haptic,
	}
end

function widget:Shutdown()
	if gestures then
		gestures:cancel()
	end
	if clearEmulatedInput then
		clearEmulatedInput()
	end
	if engineHasTouch then
		for _, name in ipairs({ "TouchDown", "TouchMove", "TouchUp" }) do
			widgetHandler:DeregisterGlobal(name)
			Script.UpdateCallIn(name)
		end
	end
	widgetHandler:RemoveAction("touchsim")
	WG.touchInput = nil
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
		cursorTo(ghostX, ghostY)
	elseif not building then
		ghostX, ghostY = nil, nil
	end
	lastBuild = building
end

function widget:Update()
	watchBuild()
	stepSim()
	if gestures then
		gestures:update(now())
	end
end

local function ring(x, y, t, r, g, b)
	local age = now() - t
	local ppp = pxPerPoint()
	local rad = (28 - math.min(age / 0.25, 1) * 10) * ppp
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

-- feedback rings that close over the first quarter second: blue when a hold
-- is ready to box select (or draw a line of buildings), gold when a long press
-- gave the context order
function widget:DrawScreen()
	if holdX and gestures and gestures.state == "held" then
		ring(holdX, holdY, holdT, 0.35, 0.75, 1)
	elseif holdX and gestures and gestures.state ~= "ldrag" then
		holdX = nil
	end
	if armX then
		ring(armX, armY, armT, 1, 0.85, 0.3)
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
