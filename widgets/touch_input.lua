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

local timer0
local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

local gestures
local engineHasTouch = false
local armX, armY, armT -- long press feedback ring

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

--------------------------------------------------------------------------------
-- gesture output

local function camera()
	return WG.touchCamera
end

local function cursorTo(x, y)
	emulateMouseMove(math.floor(x + 0.5), math.floor(y + 0.5))
end

local handlers = {}

function handlers.hover(x, y)
	cursorTo(x, y)
end

function handlers.tap(x, y)
	cursorTo(x, y)
	emulateMousePress(LEFT)
	emulateMouseRelease(LEFT)
end

function handlers.lpress(x, y)
	cursorTo(x, y)
	emulateMousePress(LEFT)
end

function handlers.ldrag(x, y)
	cursorTo(x, y)
end

function handlers.lrelease(x, y)
	cursorTo(x, y)
	emulateMouseRelease(LEFT)
end

function handlers.rarm(x, y)
	armX, armY, armT = x, y, now()
end

function handlers.rpress(x, y)
	cursorTo(x, y)
	emulateMousePress(RIGHT)
end

function handlers.rdrag(x, y)
	cursorTo(x, y)
end

function handlers.rrelease(x, y)
	cursorTo(x, y)
	emulateMouseRelease(RIGHT)
	armX = nil
end

function handlers.camstart(cx, cy)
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

function handlers.twist(radians, cx, cy)
	local cam = camera()
	if cam then
		cam.rotate(radians)
	end
end

function handlers.camend()
	local cam = camera()
	if cam then
		cam.finish()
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
end

-- TouchCameraOnly 1: drop one finger output, keep two finger camera moves.
-- For a Mac trackpad, whose fingers also drive the real mouse.
local cameraKinds = { camstart = true, pan = true, pinch = true, twist = true, camend = true }
local cameraOnly = false

local function emit(kind, ...)
	if cameraOnly and not cameraKinds[kind] then
		return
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
	gestures:down(id, x, y, now())
end

local function touchMove(id, x, y, dx, dy, pressure)
	gestures:move(id, x, y, now())
end

local function touchUp(id, x, y)
	gestures:up(id, x, y, now())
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
	gestures = Gestures.new(emit, { slop = 10 * ppp })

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
	WG.touchInput = { engineHasTouch = engineHasTouch }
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

function widget:Update()
	stepSim()
	if gestures then
		gestures:update(now())
	end
end

-- long press feedback: a ring that closes over the first quarter second
function widget:DrawScreen()
	if not armX then
		return
	end
	local age = now() - armT
	local ppp = pxPerPoint()
	local r = (28 - math.min(age / 0.25, 1) * 10) * ppp
	gl.Color(1, 0.85, 0.3, 0.9)
	gl.LineWidth(2 * ppp)
	gl.BeginEnd(GL.LINE_LOOP, function()
		for i = 0, 31 do
			local a = i / 32 * 2 * math.pi
			gl.Vertex(armX + math.cos(a) * r, armY + math.sin(a) * r)
		end
	end)
	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
end
