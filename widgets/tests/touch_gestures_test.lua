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
	g:update(0.5)
	g:move(1, 180, 100, 0.6)
	g:up(1, 180, 100, 0.7)
	check("long press", kinds(log), "rarm rpress rdrag rrelease")
end

do -- small wobble during a long press does not cancel it
	local log, emit = recorder()
	local g = Gestures.new(emit)
	g:down(1, 100, 100, 0)
	g:move(1, 110, 104, 0.2)
	g:update(0.5)
	g:up(1, 110, 104, 0.6)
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
	g:update(0.5)
	g:cancel()
	check("cancel during long press", kinds(log), "rarm rpress rrelease")
end

if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("all passed")
