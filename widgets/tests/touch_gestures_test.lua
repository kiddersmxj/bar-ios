-- Off-engine tests for the touch gesture recogniser and Touch Input's direct path.
-- Run from the repo root with LuaJIT (Lua 5.1, as in Recoil):
--   luajit widgets/tests/touch_gestures_test.lua

local Gestures = dofile("widgets/Include/touch_gestures.lua")

local failures = 0

local function recorder()
	local log = {}
	local function emit(kind, ...)
		log[#log + 1] = { kind = kind, args = { ... } }
	end
	return log, emit
end

local function kinds(log)
	local out = {}
	for _, e in ipairs(log) do
		if e.kind ~= "hover" then
			out[#out + 1] = e.kind
		end
	end
	return table.concat(out, " ")
end

local function check(name, got, want)
	if got == want then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     got:  " .. tostring(got) .. "\n     want: " .. tostring(want))
	end
end

local function find(log, kind)
	for _, e in ipairs(log) do
		if e.kind == kind then
			return e
		end
	end
end

do -- quick tap
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:update(0.05)
	g:up(1, 102, 101, 0.08)
	check("tap", kinds(log), "tap")
	local e = find(log, "tap")
	check("tap at the touch-down point", e.args[1] .. "," .. e.args[2], "100,100")
end

do -- one finger drag becomes a left drag after the grace period
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.03) -- past slop, inside grace: wait
	g:update(0.05)
	g:move(1, 260, 100, 0.12)
	g:move(1, 300, 120, 0.15)
	g:up(1, 300, 120, 0.2)
	check("box drag", kinds(log), "lpress ldrag ldrag lrelease")
	local e = find(log, "lpress")
	check("drag starts at the touch-down point", e.args[1] .. "," .. e.args[2], "100,100")
end

do -- drag that stops moving before the grace ends still starts from update
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.02)
	g:update(0.1)
	g:up(1, 200, 100, 0.3)
	check("drag started by update", kinds(log), "lpress ldrag lrelease")
end

do -- long press is a right click; moving afterwards drags it
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:update(0.2)
	g:update(0.6)
	g:move(1, 180, 100, 0.7)
	g:up(1, 180, 100, 0.8)
	check("long press", kinds(log), "rarm rpress rdrag rrelease")
end

do -- small wobble during a long press does not cancel it
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:move(1, 110, 104, 0.2)
	g:update(0.6)
	g:up(1, 110, 104, 0.7)
	check("long press with wobble", kinds(log), "rarm rpress rrelease")
end

do -- two finger pan
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:down(2, 300, 100, 0.03)
	g:move(1, 130, 100, 0.04)
	g:move(2, 330, 100, 0.04)
	g:update(0.04)
	g:move(1, 160, 100, 0.06)
	g:move(2, 360, 100, 0.06)
	g:update(0.06)
	g:up(1, 160, 100, 0.1)
	g:up(2, 360, 100, 0.1)
	check("pan", kinds(log), "camstart camlock pan camend")
	local last
	for _, e in ipairs(log) do
		if e.kind == "pan" then
			last = e
		end
	end
	check("pan ends at the new centroid", last.args[3] .. "," .. last.args[4], "260,100")
end

do -- pinch apart
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 100, 0)
	g:down(2, 300, 100, 0.01)
	g:move(1, 175, 100, 0.03)
	g:move(2, 325, 100, 0.03)
	g:update(0.03)
	g:move(1, 150, 100, 0.05)
	g:move(2, 350, 100, 0.05)
	g:update(0.05)
	g:up(1, 150, 100, 0.1)
	g:up(2, 350, 100, 0.1)
	local scale = 1
	for _, e in ipairs(log) do
		if e.kind == "pinch" then
			scale = scale * e.args[1]
		end
	end
	check("pinch total scale", string.format("%.2f", scale), "2.00")
	check("pinch has no twist", tostring(find(log, "twist") == nil), "true")
end

do -- twist
	local log, emit = recorder()
	local g = Gestures.new(emit, { rotate = true })
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(2, 300, 260, 0.05) -- 31 degrees counter clockwise about finger 1: locks
	g:update(0.05)
	g:move(2, 250, 290, 0.08) -- on to 61 degrees
	g:update(0.08)
	g:up(1, 200, 200, 0.1)
	g:up(2, 250, 290, 0.1)
	local total = 0
	for _, e in ipairs(log) do
		if e.kind == "twist" then
			total = total + e.args[1]
		end
	end
	check("twist is counter clockwise", tostring(total > 0.4), "true")
	check("twist starts at the lock, no jump", tostring(total < 0.6), "true")
end

do -- two finger tap
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.02)
	g:up(1, 200, 200, 0.12)
	g:up(2, 300, 200, 0.13)
	check("two finger tap", kinds(log), "camstart camend twotap")
end

do -- a second finger during a drag is ignored
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.2)
	g:down(2, 400, 400, 0.25)
	g:move(2, 450, 400, 0.3)
	g:up(2, 450, 400, 0.35)
	g:up(1, 200, 100, 0.4)
	check("second finger during drag", kinds(log), "lpress ldrag lrelease")
end

do -- after a camera gesture the last finger left does nothing
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:down(2, 300, 100, 0.02)
	g:move(1, 160, 100, 0.06)
	g:update(0.06)
	g:up(2, 300, 100, 0.1)
	g:move(1, 220, 100, 0.2)
	g:update(1.0)
	g:up(1, 220, 100, 1.1)
	check("finger left after camera", kinds(log), "camstart camlock pan pinch camend")
	-- and the next touch starts clean
	g:down(3, 50, 50, 2.0)
	g:up(3, 50, 50, 2.05)
	check("next touch after camera", kinds(log), "camstart camlock pan pinch camend tap")
end

do -- cancel releases a held button
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:update(0.6)
	g:cancel()
	check("cancel during long press", kinds(log), "rarm rpress rrelease")
end

do -- a system cancel drops a left drag instead of finishing it
	local log, emit = recorder()
	local g = Gestures.new(emit, nil, function() return { drag = "pan", hold = "left" } end)
	g:down(1, 100, 100, 0)
	g:update(0.6)
	g:move(1, 160, 100, 0.7)
	g:cancel(true)
	check("system cancel of a held drag", kinds(log), "holdarm lpress ldrag lcancel")
end

-- profiles from classify (touch_input.lua picks one per touch)
local MAP = { drag = "pan", hold = "left" }
local GHOST = { drag = "hover", hold = "left", long = false }
local ARMED = { drag = "right", long = true }

local function withProfile(p)
	local log, emit = recorder()
	return log, Gestures.new(emit, nil, function() return p end)
end

do -- map: one finger drag pans
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.03)
	g:move(1, 260, 100, 0.06)
	g:up(1, 260, 100, 0.1)
	check("map drag pans", kinds(log), "camstart pan pan camend")
	local e = find(log, "pan")
	check("pan starts at touch-down", e.args[1] .. "," .. e.args[3], "100,200")
end

do -- map: hold then drag is a box (left drag from the touch-down point)
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:move(1, 200, 160, 0.4)
	g:move(1, 220, 180, 0.45)
	g:up(1, 220, 180, 0.5)
	check("hold then drag boxes", kinds(log), "holdarm lpress ldrag ldrag lrelease")
	check("box starts at touch-down", find(log, "lpress").args[1] .. "," .. find(log, "lpress").args[2], "100,100")
end

do -- map: no long press in v2; a long still hold then lift is a tap
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:update(0.9)
	g:up(1, 100, 100, 1.0)
	check("map long hold is a tap", kinds(log), "holdarm tap")
end

do -- map: a wobble past 6 pt before 0.3 s rules the hold out
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:move(1, 120, 100, 0.1) -- 20 px: past stillSlop (18), inside slop (30)
	g:update(0.4)
	g:move(1, 140, 100, 0.45) -- past slop: pans, no box
	g:up(1, 140, 100, 0.5)
	check("wobble then move pans", kinds(log), "camstart pan camend")
end

do -- map: a short hold then lift is still a tap
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:up(1, 100, 100, 0.4)
	check("held tap", kinds(log), "holdarm tap")
end

do -- map: a second finger soon after a one finger pan starts joins it (0.22: twist and
	-- pinch fingers rarely land together)
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.05)
	g:down(2, 400, 100, 0.1)
	g:move(2, 500, 100, 0.15)
	g:update(0.15)
	g:up(2, 500, 100, 0.2)
	g:up(1, 200, 100, 0.2)
	check("pan then a quick second finger: two finger gesture", kinds(log), "camstart pan camend camstart camlock pan pinch camend")
end

do -- map: a second finger long after a pan started changes nothing
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.05)
	g:move(1, 250, 100, 0.5)
	g:down(2, 400, 100, 0.6)
	g:move(2, 500, 100, 0.65)
	g:update(0.65)
	g:up(2, 500, 100, 0.7)
	g:up(1, 250, 100, 0.7)
	check("pan then a late second finger: fixed until lift", kinds(log), "camstart pan pan camend")
end

do -- build ghost: drag moves the cursor only, no press
	local log, g = withProfile(GHOST)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.03)
	g:update(0.5)
	g:move(1, 240, 100, 0.6)
	g:up(1, 240, 100, 0.7)
	check("ghost drag", kinds(log), "")
	local last
	for _, e in ipairs(log) do last = e end
	check("ghost follows", last.kind .. " " .. last.args[1], "hover 240")
end

do -- build ghost: hold then drag is a left drag (a line of buildings)
	local log, g = withProfile(GHOST)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:update(0.9) -- no long press with a ghost
	g:move(1, 300, 100, 1.0)
	g:up(1, 300, 100, 1.1)
	check("ghost line", kinds(log), "holdarm lpress ldrag lrelease")
end

do -- armed formation command: drag is a right drag after the grace
	local log, g = withProfile(ARMED)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.03)
	g:update(0.1)
	g:move(1, 260, 100, 0.12)
	g:up(1, 260, 100, 0.2)
	check("armed right drag", kinds(log), "rpress rdrag rdrag rrelease")
end

do -- two fingers up together: tilt, no pan or zoom
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(1, 202, 240, 0.05)
	g:move(2, 301, 241, 0.05)
	g:update(0.05)
	g:move(1, 203, 280, 0.08)
	g:move(2, 302, 281, 0.08)
	g:update(0.08)
	g:up(1, 203, 280, 0.1)
	g:up(2, 302, 281, 0.1)
	check("tilt", kinds(log), "camstart camlock tilt tilt camend")
	check("tilt locked", find(log, "camlock").args[1], "tilt")
	local total = 0
	for _, e in ipairs(log) do
		if e.kind == "tilt" then total = total + e.args[1] end
	end
	check("tilt total", tostring(total), "80.5")
end

do -- two fingers moving sideways together: pan, not tilt
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(1, 250, 205, 0.05)
	g:move(2, 350, 205, 0.05)
	g:update(0.05)
	g:up(1, 250, 205, 0.1)
	g:up(2, 350, 205, 0.1)
	check("sideways pan", find(log, "camlock").args[1], "zoompan")
end

do -- rotation off (the default): a big twist zooms and pans only
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(2, 250, 290, 0.05)
	g:update(0.05)
	g:up(1, 200, 200, 0.1)
	g:up(2, 250, 290, 0.1)
	check("no twist with rotation off", tostring(find(log, "twist") == nil), "true")
end

do -- rotation on: a twist under the 12 degree lock does not rotate
	local log, emit = recorder()
	local g = Gestures.new(emit, { rotate = true })
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(2, 300, 214, 0.05) -- 8 degrees
	g:update(0.05)
	g:up(1, 200, 200, 0.1)
	g:up(2, 300, 240, 0.1)
	check("small twist does not rotate", tostring(find(log, "twist") == nil), "true")
end

do -- a real two finger pitch: the fingers out of step, one leading (BAR Mobile 0.24)
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 330, 196, 0.02)
	g:move(2, 334, 228, 0.05) -- the leading finger past the slop
	g:move(1, 196, 214, 0.05) -- the other one a little behind and drifting
	g:update(0.05)
	g:move(2, 338, 270, 0.08)
	g:move(1, 193, 250, 0.08)
	g:update(0.08)
	g:up(1, 193, 250, 0.1)
	g:up(2, 338, 270, 0.1)
	check("uneven pitch is tilt", find(log, "camlock").args[1], "tilt")
	check("uneven pitch has no zoom", tostring(find(log, "pinch") == nil), "true")
end

do -- one finger still, the other moving up: not a pitch
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(2, 300, 240, 0.05)
	g:update(0.05)
	g:up(1, 200, 200, 0.1)
	g:up(2, 300, 240, 0.1)
	check("one finger moving is not tilt", find(log, "camlock").args[1], "zoompan")
end

do -- a pinch with the fingers above each other: zoom, not tilt
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 205, 300, 0.01)
	g:move(1, 200, 160, 0.05)
	g:move(2, 205, 340, 0.05)
	g:update(0.05)
	g:up(1, 200, 160, 0.1)
	g:up(2, 205, 340, 0.1)
	check("vertical pinch is zoom", find(log, "camlock").args[1], "zoompan")
end

do -- two finger tap: the centroid and each finger's point
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:down(2, 300, 200, 0.02)
	g:up(1, 100, 100, 0.1)
	g:up(2, 300, 200, 0.1)
	local e = find(log, "twotap")
	check("two tap points", table.concat(e.args, ","), "200,150,100,100,300,200")
end

-- armed order: one finger draws (left drag after the grace), hold then drag too
local DRAW = { drag = "left", hold = "left" }

do -- armed: one finger draws at once (after the grace)
	local log, g = withProfile(DRAW)
	g:down(1, 100, 100, 0)
	g:move(1, 150, 100, 0.05)
	g:update(0.1)
	g:move(1, 200, 100, 0.15)
	g:up(1, 200, 100, 0.2)
	check("armed draw", kinds(log), "lpress ldrag ldrag lrelease")
end

do -- armed: a second finger inside the grace makes it a camera gesture
	local log, g = withProfile(DRAW)
	g:down(1, 100, 100, 0)
	g:move(1, 140, 100, 0.03)
	g:down(2, 300, 100, 0.05)
	g:move(1, 180, 100, 0.08)
	g:move(2, 340, 100, 0.08)
	g:update(0.08)
	g:up(1, 180, 100, 0.12)
	g:up(2, 340, 100, 0.12)
	check("armed two fingers move the camera", kinds(log), "camstart camlock pan camend")
end

do -- armed: hold then drag (a row of buildings)
	local log, g = withProfile(DRAW)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:move(1, 200, 100, 0.4)
	g:up(1, 200, 100, 0.5)
	check("armed hold drag", kinds(log), "holdarm lpress ldrag lrelease")
end

do -- phase reports what the touch is
	local _, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	local a = g:phase()
	g:move(1, 200, 100, 0.05)
	local b = g:phase()
	g:up(1, 200, 100, 0.1)
	check("phase", a .. " " .. b .. " " .. g:phase(), "pending pan idle")
end

--------------------------------------------------------------------------------
-- Touch Input's direct path (docs/touch-controls.md, Touch as BAR user widgets): the
-- order maths in Include/touch_orders.lua, then the widget itself loaded with stubs for
-- BAR's user widget sandbox (a debug table with no emulate functions, Spring.GetTouches
-- in place of the call-ins), fingers fed through GetTouches and widget:Update.

CMD = {
	MOVE = 10, PATROL = 15, FIGHT = 16, ATTACK = 20, GUARD = 25, REPAIR = 40,
	RECLAIM = 90, RESURRECT = 125, CAPTURE = 130, MANUALFIRE = 105, LOAD_UNITS = 75,
}
CMDTYPE = { ICON_MAP = 10, ICON_AREA = 11, ICON_UNIT = 12, ICON_UNIT_OR_MAP = 13, ICON_UNIT_OR_AREA = 16,
	ICON_UNIT_FEATURE_OR_AREA = 17 }

local Orders = dofile("widgets/Include/touch_orders.lua")

local function near(a, b, eps)
	return math.abs(a - b) <= (eps or 0.01)
end

do -- point orders: unit, feature or ground by command
	local p = Orders.pointParams(CMD.ATTACK, "unit", 7, 1, 2, 3, 32000)
	check("attack on a unit takes the unit", table.concat(p, ","), "7")
	p = Orders.pointParams(CMD.MOVE, "unit", 7, 1, 2, 3, 32000)
	check("move on a unit goes to the ground point", table.concat(p, ","), "1,2,3")
	p = Orders.pointParams(CMD.RECLAIM, "feature", 5, 1, 2, 3, 32000)
	check("reclaim on a feature takes feature id past maxUnits", table.concat(p, ","), "32005")
	p = Orders.pointParams(CMD.ATTACK, "feature", 5, 1, 2, 3, 32000)
	check("attack on a feature goes to the ground", table.concat(p, ","), "1,2,3")
	check("no ground and no target gives nothing", tostring((Orders.pointParams(CMD.MOVE, nil, nil, nil))), "nil")
end

do -- area orders
	check("a circle is the area form", table.concat(Orders.areaParams(1, 2, 3, 80), ","), "1,2,3,80")
	check("a tiny circle is a point order", table.concat(Orders.areaParams(1, 2, 3, 10), ","), "1,2,3")
	check("formation commands", tostring(Orders.isFormation(CMD.FIGHT)) .. tostring(Orders.isFormation(CMD.ATTACK)),
		"truefalse")
end

do -- formation points spread evenly along a bent path
	local pts = { { 0, 0, 0 }, { 100, 0, 0 }, { 100, 0, 100 } }
	local t = Orders.formationTargets(pts, 3)
	check("three along a bent path: ends and middle", string.format("%d,%d %d,%d %d,%d",
		t[1][1], t[1][3], t[2][1], t[2][3], t[3][1], t[3][3]), "0,0 100,0 100,100")
	t = Orders.formationTargets(pts, 1)
	check("one unit goes to the end", t[1][1] .. "," .. t[1][3], "100,100")
	t = Orders.formationTargets(pts, 5)
	check("five points, quarter spacing", string.format("%d,%d", t[2][1], t[2][3]), "50,0")
end

do -- units matched along the line's direction, so they do not cross
	local pts = { { 0, 0, 0 }, { 300, 0, 0 } }
	local units = { { 11, 290, 50 }, { 12, 10, 50 }, { 13, 150, 50 } }
	local a = Orders.formation(pts, units)
	local got = {}
	for _, e in ipairs(a) do
		got[#got + 1] = e[1] .. "@" .. math.floor(e[2][1])
	end
	check("formation matched by place along the line", table.concat(got, " "), "12@0 13@150 11@300")
end

do -- box pick and rectangle
	local mobile = { [1] = true, [3] = true }
	local function isMobile(u) return mobile[u] == true end
	check("box with mobile units drops buildings", table.concat(Orders.boxPick({ 1, 2, 3 }, isMobile), ","), "1,3")
	check("box of buildings only keeps them", table.concat(Orders.boxPick({ 2, 4 }, isMobile), ","), "2,4")
	check("rect from any two corners", table.concat({ Orders.rect(50, 10, 20, 40) }, ","), "20,40,50,10")
end

do -- GetTouches entries
	local e = Orders.touchEvent({ type = "down", id = 3, x = 10, y = 20, pressure = 1 })
	check("touch event by name", e.kind .. e.id .. "," .. e.x .. "," .. e.y, "down3,10,20")
	e = Orders.touchEvent({ "cancel", 4, 1, 2 })
	check("touch event as array", e.kind .. e.id, "cancel4")
	check("unknown kind dropped", tostring(Orders.touchEvent({ type = "hover", id = 1, x = 1, y = 1 })), "nil")
end

-- the widget in a stub world: screen px are world x and z (y 0), so a tap at (x, y) is
-- the ground point (x, 0, y)
local function loadWidget(opts)
	opts = opts or {}
	local w = {
		clock = 0, touches = {}, orders = {}, selected = {}, warps = {}, emulated = {},
		active = nil, units = {}, config = { TouchPixelsPerPoint = 1, TouchDirect = opts.touchDirect },
		globals = {}, camera = {},
	}
	local function unitAt(x, y, r)
		for _, u in ipairs(w.units) do
			if math.abs(u.x - x) <= (r or 4) and math.abs(u.y - y) <= (r or 4) then
				return u
			end
		end
	end
	local function byID(id)
		for _, u in ipairs(w.units) do
			if u.id == id then return u end
		end
	end
	local mouseX, mouseY = 0, 0
	local Sp = {
		GetTimer = function() return w.clock end,
		DiffTimers = function(a, b) return a - b end,
		Echo = function() end,
		GetActiveCommand = function()
			if w.active then return 1, w.active end
		end,
		SetActiveCommand = function(c) if c == nil then w.active = nil end end,
		SelectUnitArray = function(list) w.selected = { unpack(list) } end,
		GetSelectedUnits = function() return { unpack(w.selected) } end,
		GetSelectedUnitsCount = function() return #w.selected end,
		TraceScreenRay = function(x, y)
			local u = unitAt(x, y)
			if u then return "unit", u.id end
			return "ground", { x, 0, y }
		end,
		GetUnitTeam = function(id) local u = byID(id) return u and u.team end,
		GetMyTeamID = function() return 0 end,
		IsAboveMiniMap = function(x, y) return x < 50 and y < 50 end,
		SendCommands = function() end,
		GetConfigFloat = function(k, d) return tonumber(w.config[k]) or d end,
		GetConfigInt = function(k, d) return tonumber(w.config[k]) or d end,
		SetConfigInt = function(k, v) w.config[k] = v end,
		GetViewGeometry = function() return 1000, 500 end,
		GetCameraPosition = function() return 0, 1000, 0 end,
		GetPixelDir = function() return 0, -1, 0 end,
		GetGroundHeight = function() return 0 end,
		GetUnitIsBeingBuilt = function() return false end,
		GetUnitDefID = function(id) local u = byID(id) return u and u.def end,
		GetVisibleUnits = function(team)
			local out = {}
			for _, u in ipairs(w.units) do
				if u.team == team then out[#out + 1] = u.id end
			end
			return out
		end,
		GetUnitPosition = function(id) local u = byID(id) if u then return u.x, 0, u.y end end,
		GiveOrderToUnitArray = function(units, id, params, o)
			w.orders[#w.orders + 1] = { units = units, id = id, params = params, opts = o }
		end,
		GiveOrderToUnit = function(u, id, params, o)
			w.orders[#w.orders + 1] = { units = { u }, id = id, params = params, opts = o }
		end,
		GetCmdDescIndex = function(id) return id end,
		GetActiveCmdDesc = function(i)
			if i == CMD.ATTACK or i == CMD.RECLAIM or i == CMD.REPAIR then return { type = CMDTYPE.ICON_UNIT_OR_AREA } end
			return { type = CMDTYPE.ICON_MAP }
		end,
		WarpMouse = function(x, y) mouseX, mouseY = x, y; w.warps[#w.warps + 1] = { x, y } end,
		GetDefaultCommand = function()
			local u = unitAt(mouseX, mouseY)
			if u and u.team ~= 0 then return 2, CMD.ATTACK end
			return 1, CMD.MOVE
		end,
		GetBuildFacing = function() return 1 end,
		Pos2BuildPos = function(udid, x, y, z) return math.floor(x / 16) * 16 + 8, 0, math.floor(z / 16) * 16 + 8 end,
		GetUnitsInScreenRectangle = function(l, t, r, b, team)
			local out = {}
			for _, u in ipairs(w.units) do
				if u.team == team and u.x >= l and u.x <= r and u.y >= b and u.y <= t then
					out[#out + 1] = u.id
				end
			end
			return out
		end,
		WorldToScreenCoords = function(x, y, z) return x, z end,
	}
	if opts.getTouches ~= false then
		Sp.GetTouches = function()
			local list = w.touches
			w.touches = {}
			return list
		end
	end
	local dbg = { traceback = debug.traceback }
	if opts.emulate then
		dbg.emulateMouseMove = function(x, y) w.emulated[#w.emulated + 1] = "move" end
		dbg.emulateMousePress = function(b) w.emulated[#w.emulated + 1] = "press" .. b end
		dbg.emulateMouseRelease = function(b) w.emulated[#w.emulated + 1] = "release" .. b end
	else
		-- as BAR's user widget debug: any name the real debug has answers a stub that warns
		local stubbed = { emulateMouseMove = true, emulateMousePress = true, emulateMouseRelease = true,
			emulateKeyPress = true, emulateKeyRelease = true, clearEmulatedInput = true, getlocal = true }
		setmetatable(dbg, { __index = function(_, k) return stubbed[k] and function() end or nil end })
	end
	local env = setmetatable({
		Spring = Sp,
		debug = dbg,
		VFS = {
			Include = function(path) return dofile(path) end,
			FileExists = function() return false end,
		},
		LUAUI_DIRNAME = "widgets/",
		Script = {
			GetCallInList = function()
				return opts.callins and { TouchDown = {}, TouchMove = {}, TouchUp = {} } or {}
			end,
			UpdateCallIn = function() end,
		},
		widgetHandler = {
			AddAction = function() end,
			RemoveAction = function() end,
			RemoveWidget = function() w.removed = true end,
			-- BAR refuses a user widget an engine call-in name
			RegisterGlobal = function(_, name, fn)
				if opts.sandbox then return false end
				w.globals[name] = fn
				return true
			end,
			DeregisterGlobal = function() end,
		},
		WG = {
			touchCamera = {
				begin = function() w.camera[#w.camera + 1] = "begin" end,
				pan = function() w.camera[#w.camera + 1] = "pan" end,
				zoom = function() w.camera[#w.camera + 1] = "zoom" end,
				rotate = function() end, finish = function() end,
			},
		},
		UnitDefs = {
			[1] = { speed = 60 }, -- a tank
			[2] = { speed = 60 }, -- another kind
			[3] = { isImmobile = true, speed = 0, xsize = 4, zsize = 4 }, -- a building
		},
		Game = { maxUnits = 32000, mapSizeX = 4000, mapSizeZ = 4000 },
		CMD = CMD, CMDTYPE = CMDTYPE,
		gl = setmetatable({}, { __index = function() return function() end end }),
		GL = {},
	}, { __index = _G })
	env.widget = env
	local chunk = assert(loadfile("widgets/touch_input.lua"))
	setfenv(chunk, env)
	chunk()
	env.widget:Initialize()
	w.env = env
	w.widget = env.widget
	w.WG = env.WG
	return w
end

-- steps: { dt, kind, id, x, y }; each step is one frame. A step with kind "wait" only
-- advances the clock.
local function play(w, steps)
	for _, s in ipairs(steps) do
		w.clock = w.clock + s[1]
		if s[2] ~= "wait" then
			if w.globals.TouchDown then
				local fn = ({ down = "TouchDown", move = "TouchMove", up = "TouchUp" })[s[2]]
				w.globals[fn](s[3], s[4], s[5], 1)
			else
				w.touches[#w.touches + 1] = { type = s[2], id = s[3], x = s[4], y = s[5], pressure = 1 }
			end
		end
		w.widget:Update()
	end
	-- let any double tap window close
	w.clock = w.clock + 1
	w.widget:Update()
end

local function tap(x, y)
	return { { 0, "down", 1, x, y }, { 0.08, "up", 1, x, y } }
end

local function lastOrder(w)
	return w.orders[#w.orders]
end

local function fmt(params)
	local out = {}
	for _, v in ipairs(params or {}) do
		out[#out + 1] = string.format("%g", math.floor(v + 0.5))
	end
	return table.concat(out, ",")
end

local function world()
	local w = loadWidget({ sandbox = true })
	w.units = {
		{ id = 1, team = 0, def = 1, x = 300, y = 200 },
		{ id = 2, team = 0, def = 1, x = 400, y = 200 },
		{ id = 3, team = 0, def = 2, x = 500, y = 200 },
		{ id = 4, team = 0, def = 3, x = 340, y = 240 }, -- my building
		{ id = 9, team = 1, def = 1, x = 700, y = 300 }, -- an enemy
	}
	return w
end

do -- load in the sandbox
	local w = world()
	check("direct path picked with no emulate functions", tostring(w.WG.touchInput.direct), "true")
	check("fingers from GetTouches, no call-ins registered", tostring(next(w.globals)), "nil")
	check("not removed in the sandbox", tostring(w.removed), "nil")
	check("touchGestures published", tostring(w.WG.touchGestures ~= nil), "true")
end

do -- tap select, forgiving 9 pt
	local w = world()
	play(w, tap(300, 200))
	check("tap selects my unit", table.concat(w.selected, ","), "1")
	play(w, tap(407, 200))
	check("7 pt off still selects it", table.concat(w.selected, ","), "2")
	check("no orders from selecting", #w.orders, 0)
end

do -- a tap on an enemy with nothing selected selects nothing
	local w = world()
	play(w, tap(700, 300))
	check("enemy not selected", #w.selected, 0)
	check("no order with nothing selected", #w.orders, 0)
end

do -- double tap: all of that def in view
	local w = world()
	play(w, { { 0, "down", 1, 300, 200 }, { 0.06, "up", 1, 300, 200 }, { 0.1, "down", 1, 300, 200 },
		{ 0.06, "up", 1, 300, 200 } })
	table.sort(w.selected)
	check("double tap selects that def in view", table.concat(w.selected, ","), "1,2")
end

do -- context order on the ground: BAR's default command, move
	local w = world()
	w.selected = { 1, 2 }
	play(w, tap(600, 100))
	local o = lastOrder(w)
	check("context order is a move", o and o.id, CMD.MOVE)
	check("move to the ground point", o and fmt(o.params), "600,0,100")
	check("cursor warped to the point first", w.warps[#w.warps][1] .. "," .. w.warps[#w.warps][2], "600,100")
	check("no queue, no shift", o and #o.opts, 0)
	check("context order keeps the selection", table.concat(w.selected, ","), "1,2")
end

do -- context order on an enemy: attack on the unit, queued with Queue on
	local w = world()
	w.selected = { 1 }
	w.WG.mobileQueue = { on = function() return true end, opts = function() return { "shift" } end }
	play(w, tap(706, 300))
	local o = lastOrder(w)
	check("context order on an enemy attacks it", o and (o.id .. ":" .. fmt(o.params)), CMD.ATTACK .. ":9")
	check("Queue on adds shift", o and table.concat(o.opts, ","), "shift")
end

do -- hold then drag: our own box, my mobile units only
	local w = world()
	w.selected = { 3 }
	play(w, { { 0, "down", 1, 280, 180 }, { 0.35, "wait" }, { 0.02, "move", 1, 300, 200 },
		{ 0.05, "move", 1, 380, 230 }, { 0.05, "move", 1, 420, 260 }, { 0.05, "up", 1, 420, 260 } })
	table.sort(w.selected)
	check("box selects my mobile units, not the building", table.concat(w.selected, ","), "1,2")
	check("no orders from a box", #w.orders, 0)
end

do -- the box is drawn while dragged
	local w = world()
	play(w, { { 0, "down", 1, 280, 180 }, { 0.35, "wait" }, { 0.05, "move", 1, 330, 230 } })
	check("box state while dragging", w.WG.touchGestures.state(), "box")
end

do -- one finger drag pans, two fingers pinch: unchanged
	local w = world()
	play(w, { { 0, "down", 1, 300, 300 }, { 0.03, "move", 1, 350, 300 }, { 0.03, "move", 1, 400, 300 },
		{ 0.03, "up", 1, 400, 300 } })
	check("one finger drag pans", table.concat(w.camera, " "):sub(1, 9), "begin pan")
	check("pan selects nothing", #w.selected, 0)
end

do -- two finger tap deselects
	local w = world()
	w.selected = { 1 }
	play(w, { { 0, "down", 1, 300, 300 }, { 0.02, "down", 2, 360, 300 }, { 0.08, "up", 1, 300, 300 },
		{ 0, "up", 2, 360, 300 } })
	check("two finger tap deselects", #w.selected, 0)
end

do -- Fight armed in the engine: a drawn formation line, each unit its own point
	local w = world()
	w.selected = { 1, 2, 3 }
	w.active = CMD.FIGHT
	play(w, { { 0, "down", 1, 200, 400 }, { 0.12, "move", 1, 260, 400 }, { 0.03, "move", 1, 330, 400 },
		{ 0.03, "move", 1, 400, 400 }, { 0.03, "up", 1, 400, 400 } })
	check("one order per unit", #w.orders, 3)
	local got = {}
	for _, o in ipairs(w.orders) do
		got[#got + 1] = o.units[1] .. "@" .. fmt(o.params)
	end
	check("units spread along the line in order", table.concat(got, " "), "1@200,0,400 2@300,0,400 3@400,0,400")
	check("fight orders", w.orders[1].id, CMD.FIGHT)
	check("disarmed after the order without Queue", tostring(w.active), "nil")
end

do -- Move armed with Queue on: stays armed, shift in options
	local w = world()
	w.selected = { 1 }
	w.active = CMD.MOVE
	w.WG.mobileQueue = { on = function() return true end, opts = function() return { "shift" } end }
	play(w, tap(800, 100))
	local o = lastOrder(w)
	check("armed move on a tap", o and (o.id .. ":" .. fmt(o.params)), CMD.MOVE .. ":800,0,100")
	check("queued armed order has shift", o and table.concat(o.opts, ","), "shift")
	check("stays armed with Queue on", w.active, CMD.MOVE)
end

do -- Patrol armed, one unit: the line's end
	local w = world()
	w.selected = { 1 }
	w.active = CMD.PATROL
	play(w, { { 0, "down", 1, 200, 400 }, { 0.12, "move", 1, 260, 400 }, { 0.03, "move", 1, 330, 420 },
		{ 0.03, "up", 1, 330, 420 } })
	local o = lastOrder(w)
	check("patrol line with one unit goes to the end", o and (o.id .. ":" .. fmt(o.params)), CMD.PATROL .. ":330,0,420")
end

do -- area attack: a drawn circle, radius computed here
	local w = world()
	w.selected = { 1, 2 }
	w.active = CMD.ATTACK
	play(w, { { 0, "down", 1, 600, 300 }, { 0.12, "move", 1, 640, 300 }, { 0.03, "move", 1, 680, 300 },
		{ 0.03, "up", 1, 680, 300 } })
	local o = lastOrder(w)
	check("area attack params", o and (o.id .. ":" .. fmt(o.params)), CMD.ATTACK .. ":600,0,300,80")
	check("area order to the whole selection", o and #o.units, 2)
end

do -- area reclaim and repair; repair tapped on a unit
	local w = world()
	w.selected = { 1 }
	w.active = CMD.RECLAIM
	play(w, { { 0, "down", 1, 600, 100 }, { 0.12, "move", 1, 650, 100 }, { 0.03, "up", 1, 650, 100 } })
	local o = lastOrder(w)
	check("area reclaim params", o and (o.id .. ":" .. fmt(o.params)), CMD.RECLAIM .. ":600,0,100,50")
	w.active = CMD.REPAIR
	play(w, tap(343, 240))
	o = lastOrder(w)
	check("repair tapped on a unit takes the unit", o and (o.id .. ":" .. fmt(o.params)), CMD.REPAIR .. ":4")
end

do -- a building armed in the engine: the ghost follows the cursor, a hold and drag lays a row
	local w = world()
	w.selected = { 1 }
	w.active = -3
	w.widget:Update() -- the ghost parks mid view (500, 250)
	check("cursor parked on the ghost for BAR's previews", w.warps[1] and (w.warps[1][1] .. "," .. w.warps[1][2]),
		"500,250")
	play(w, { { 0, "down", 1, 300, 200 }, { 0.35, "wait" }, { 0.02, "move", 1, 330, 200 },
		{ 0.05, "move", 1, 396, 200 }, { 0.05, "up", 1, 396, 200 } })
	local got = {}
	for _, o in ipairs(w.orders) do
		got[#got + 1] = fmt(o.params) .. (o.opts[1] and "+" or "")
	end
	check("row of buildings through Pos2BuildPos with facing", table.concat(got, " "),
		"296,0,248,1 328,0,248,1+ 360,0,248,1+ 392,0,248,1+")
	check("row given as build orders", w.orders[1] and w.orders[1].id, -3)
	check("nothing emulated for the row", #w.emulated, 0)
end

do -- a cancelled finger acts on nothing
	local w = world()
	w.selected = { 1 }
	w.active = CMD.FIGHT
	play(w, { { 0, "down", 1, 200, 400 }, { 0.12, "move", 1, 260, 400 }, { 0.03, "move", 1, 330, 400 },
		{ 0.03, "cancel", 1, 330, 400 } })
	check("cancelled line gives no order", #w.orders, 0)
	check("finger count back to none", next(w.WG.touchGestures.fingers()) == nil, true)
end

do -- a finger on BAR's interface is left to the engine
	local w = world()
	w.selected = { 1 }
	play(w, tap(20, 20))
	check("tap on the minimap gives no order", #w.orders, 0)
	check("and keeps the selection", table.concat(w.selected, ","), "1")
end

do -- a finger on the map folds the open player list (no mouse press reaches Mobile HUD)
	local w = world()
	local open, folds = true, 0
	w.WG.mobileHud = {
		playersOpen = function() return open end,
		setPlayers = function(on) open = on; folds = folds + 1 end,
		onPlayerList = function(x, y) return x > 900 end,
	}
	local groupPresses = 0
	w.WG.mobileGroups = { mapPress = function() groupPresses = groupPresses + 1 end }
	play(w, tap(950, 300))
	check("a finger on the player list keeps it open", open, true)
	play(w, tap(600, 100))
	check("a finger on the map folds the player list", open, false)
	play(w, tap(600, 100))
	check("folded once, not again while folded", folds, 1)
	check("each map finger tells Mobile Groups (its panel closes)", groupPresses, 3)
	open = true
	play(w, tap(20, 20))
	check("a finger on BAR's interface leaves it to the engine", open, true)
	check("and does not tell Mobile Groups", groupPresses, 3)
end

do -- a finger the engine gave to the mouse (BAR's interface) is left alone
	local w = world()
	w.selected = { 1 }
	w.touches = { { type = "down", id = 1, x = 600, y = 100, mouse = true } }
	w.widget:Update()
	play(w, { { 0.08, "up", 1, 600, 100 } })
	check("flagged finger gives no order", #w.orders, 0)
	w.widget:MousePress(600, 100, 1) -- the engine's press, just before the finger reaches us
	play(w, tap(600, 100))
	check("finger after an engine press gives no order", #w.orders, 0)
	play(w, tap(600, 100))
	check("the next finger is ours again", #w.orders, 1)
end

do -- TouchDirect 1 in a game widget with the call-ins: direct, fingers from the call-ins
	local w = loadWidget({ emulate = true, callins = true, getTouches = false, touchDirect = 1 })
	w.units = { { id = 1, team = 0, def = 1, x = 300, y = 200 } }
	check("TouchDirect 1 picks the direct path", tostring(w.WG.touchInput.direct), "true")
	check("call-ins registered for the shim", w.globals.TouchDown ~= nil, true)
	play(w, tap(300, 200))
	check("shim fingers select directly", table.concat(w.selected, ","), "1")
	check("nothing emulated on the direct path", #w.emulated, 0)
end

do -- the own server game: a game widget with emulation keeps the emulated path
	local w = loadWidget({ emulate = true, callins = true, getTouches = false })
	w.units = { { id = 1, team = 0, def = 1, x = 300, y = 200 } }
	check("emulated path with emulate functions", tostring(w.WG.touchInput.direct), "false")
	play(w, tap(300, 200))
	check("own server tap is an emulated left click", table.concat(w.emulated, " "):find("press1 release1") ~= nil, true)
	check("own server tap selects nothing itself", #w.selected, 0)
end

do -- GetTouches wins over the call-ins when the engine has both
	local w = loadWidget({ emulate = true, callins = true })
	check("GetTouches polled, call-ins left alone", tostring(next(w.globals)), "nil")
end

if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("all passed")
