-- Off-engine tests for the touch gesture recogniser.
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
		print("FAIL " .. name .. "\n     got:  " .. got .. "\n     want: " .. want)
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

if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("all passed")
