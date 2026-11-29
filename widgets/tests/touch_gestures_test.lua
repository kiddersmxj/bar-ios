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
	check("pan", kinds(log), "camstart pan pan camend")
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
	local g = Gestures.new(emit)
	g:down(1, 200, 200, 0)
	g:down(2, 300, 200, 0.01)
	g:move(2, 300, 260, 0.05) -- rotate counter clockwise about finger 1
	g:update(0.05)
	g:up(1, 200, 200, 0.1)
	g:up(2, 300, 260, 0.1)
	local total = 0
	for _, e in ipairs(log) do
		if e.kind == "twist" then
			total = total + e.args[1]
		end
	end
	check("twist is counter clockwise", tostring(total > 0.4), "true")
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
	check("finger left after camera", kinds(log), "camstart pan pinch camend")
	-- and the next touch starts clean
	g:down(3, 50, 50, 2.0)
	g:up(3, 50, 50, 2.05)
	check("next touch after camera", kinds(log), "camstart pan pinch camend tap")
end

do -- cancel releases a held button
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:update(0.6)
	g:cancel()
	check("cancel during long press", kinds(log), "rarm rpress rrelease")
end

-- profiles from classify (touch_input.lua picks one per touch)
local MAP = { drag = "pan", hold = "left", long = true }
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

do -- map: hold still past the long press gives the right press
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:update(0.6)
	g:up(1, 100, 100, 0.7)
	check("map long press", kinds(log), "holdarm rarm rpress rrelease")
end

do -- map: a short hold then lift is still a tap
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:update(0.35)
	g:up(1, 100, 100, 0.4)
	check("held tap", kinds(log), "holdarm tap")
end

do -- map: a second finger during a one finger pan becomes a two finger gesture
	local log, g = withProfile(MAP)
	g:down(1, 100, 100, 0)
	g:move(1, 200, 100, 0.05)
	g:down(2, 400, 100, 0.1)
	g:move(2, 500, 100, 0.15)
	g:update(0.15)
	g:up(2, 500, 100, 0.2)
	g:up(1, 200, 100, 0.2)
	check("pan then second finger", kinds(log), "camstart pan camend camstart pan pinch camend")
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

if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("all passed")
