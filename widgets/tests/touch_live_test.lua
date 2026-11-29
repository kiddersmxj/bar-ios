-- Scripted test of the touch widgets in a running game (docs/touch-controls.md).
--
-- A user widget: copy it to <write dir>/LuaUI/Widgets/ and start a skirmish of
-- BAR Mobile with one human player and cheats allowed. It gives the player a
-- few units, then plays each gesture through /touchsim and checks the result:
-- selection, orders, camera. Lines start "[touchtest]", with PASS or FAIL. It
-- takes a screenshot before and after each gesture and logs which file is
-- which, then quits.

function widget:GetInfo()
	return {
		name = "Touch Live Test",
		desc = "Plays /touchsim gestures and checks what they did",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local t0
local co
local waitUntil = 0
local results = {}

local function now()
	return Spring.DiffTimers(Spring.GetTimer(), t0)
end

local function log(fmt, ...)
	Spring.Echo("[touchtest] " .. string.format(fmt, ...))
end

local function check(name, ok, fmt, ...)
	results[#results + 1] = { name, ok }
	log("%s %s: " .. fmt, ok and "PASS" or "FAIL", name, ...)
end

local function wait(s)
	waitUntil = now() + s
	coroutine.yield()
end

local function shot(name)
	log("shot %s", name)
	Spring.SendCommands("screenshot png")
	wait(0.4)
end

local function sim(name, fx, fy, secs)
	local cmd = "touchsim " .. name
	if fx then
		cmd = cmd .. string.format(" %.3f %.3f", fx, fy)
	end
	Spring.SendCommands(cmd)
	wait(secs or 1.0)
end

local function vs()
	local x, y = Spring.GetViewGeometry()
	return x, y
end

local function groundAt(fx, fy)
	local vsx, vsy = vs()
	local kind, pos = Spring.TraceScreenRay(fx * vsx, fy * vsy, true)
	if kind == "ground" then
		return pos[1], pos[3]
	end
	-- off the map: the plane at height 0, as touch_camera.lua does
	local cx, cy, cz = Spring.GetCameraPosition()
	local dx, dy, dz = Spring.GetPixelDir(fx * vsx, fy * vsy)
	if dy and dy < -1e-4 then
		local t = -cy / dy
		return cx + dx * t, cz + dz * t
	end
end

local logCommands = false
function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams)
	if logCommands then
		log("command unit %d cmd %d params %d", unitID, cmdID, #cmdParams)
	end
end

local function selected()
	local s = Spring.GetSelectedUnits()
	local set = {}
	for _, u in ipairs(s) do
		set[u] = true
	end
	return s, set
end

local function cmds(u)
	return Spring.GetUnitCommands(u, -1) or {}
end

local function button(label)
	local tc = WG.touchCommands
	if tc and tc.button then
		return tc.button(label)
	end
end

local function tapButton(label)
	local bx, by = button(label)
	if not bx then
		log("FAIL no button %s", label)
		return false
	end
	sim("tap", bx, by, 0.6)
	return true
end

local function lookAt(x, z)
	Spring.SetCameraTarget(x, Spring.GetGroundHeight(x, z), z, 0)
end

local function run()
	-- wait for the commander
	local com
	while not com do
		wait(1)
		for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
			local ud = UnitDefs[Spring.GetUnitDefID(u)]
			if ud and ud.customParams and ud.customParams.iscommander then
				com = u
			end
		end
	end
	wait(4)
	local cx, cy, cz = Spring.GetUnitPosition(com)
	local vx, vy = vs()
	log("commander %d at %.0f %.0f, view %dx%d, touch call-ins %s", com, cx, cz, vx, vy,
		tostring(WG.touchInput and WG.touchInput.engineHasTouch))

	Spring.SendCommands("cheat 1")
	wait(0.3)
	local side = UnitDefs[Spring.GetUnitDefID(com)].name:sub(1, 3)
	local grunt = side == "cor" and "corak" or "armpw"
	-- six units in a row below the commander, out of the centre of the view
	Spring.SendCommands(string.format("give 6 %s @%d,%d,%d", grunt, cx + 220, cy, cz))
	Spring.SendCommands("cheat 0")
	wait(3)
	local army = {}
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
		if UnitDefs[Spring.GetUnitDefID(u)].name == grunt then
			army[#army + 1] = u
		end
	end
	log("gave %d %s", #army, grunt)
	-- stop the new units so the checks see only our orders
	Spring.SelectUnitArray({})

	-- 1 tap selects
	lookAt(cx, cz)
	wait(1)
	local vsx, vsy = vs()
	local kind, id = Spring.TraceScreenRay(vsx * 0.5, vsy * 0.5)
	log("centre ray: %s %s", tostring(kind), tostring(id))
	shot("tap-before")
	sim("tap")
	local _, set = selected()
	check("tap", set[com] == true, "selected %d units, commander %s", #Spring.GetSelectedUnits(), tostring(set[com]))
	shot("tap-after")

	-- 2 tap on empty ground deselects
	sim("tap", 0.15, 0.5)
	check("tap-ground", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())

	-- 3 box select around the commander
	Spring.SelectUnitArray({})
	shot("box-before")
	sim("box", 0.40, 0.40, 0.4)
	shot("box-during")
	wait(0.4)
	_, set = selected()
	check("box", set[com] == true, "selected %d, commander %s", #Spring.GetSelectedUnits(), tostring(set[com]))
	shot("box-after")

	-- 4 long press gives the context order (move)
	Spring.SelectUnitArray({ com })
	wait(0.3)
	shot("long-before")
	sim("long", 0.62, 0.5, 0.52)
	shot("long-during")
	wait(0.6)
	local c = cmds(com)
	check("long", #c > 0 and c[1].id == CMD.MOVE, "commander has %d commands, first %s", #c, tostring(c[1] and c[1].id))
	shot("long-after")
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)

	-- 5 long press then drag: formation line for the army. The commander
	-- starts near the west edge, so look further east: BAR's formation widget
	-- drops a line that starts off the map.
	lookAt(cx + 900, cz)
	wait(0.8)
	Spring.SelectUnitArray(army)
	wait(0.3)
	logCommands = true
	sim("line", 0.42, 0.45, 1.2)
	logCommands = false
	local targets, distinct = 0, {}
	for _, u in ipairs(army) do
		local uc = cmds(u)
		if uc[1] and uc[1].id == CMD.MOVE then
			targets = targets + 1
			distinct[string.format("%.0f,%.0f", uc[1].params[1], uc[1].params[3])] = true
		end
	end
	local nd = 0
	for _ in pairs(distinct) do nd = nd + 1 end
	local c1 = cmds(army[1])
	check("line", targets == #army and nd > 1, "%d of %d have a move, %d distinct targets, first unit's first command %s",
		targets, #army, nd, tostring(c1[1] and c1[1].id))
	shot("line-after")

	-- 6 two finger pan: the ground under the start point follows the fingers
	Spring.SelectUnitArray({})
	lookAt(cx, cz)
	wait(1)
	local gx0, gz0 = groundAt(0.5, 0.5)
	local cs0 = Spring.GetCameraState()
	shot("pan-before")
	sim("pan")
	local gx1, gz1 = groundAt(0.4, 0.5)
	local cs1 = Spring.GetCameraState()
	local drift = (gx0 and gx1) and math.sqrt((gx1 - gx0) ^ 2 + (gz1 - gz0) ^ 2) or -1
	local moved = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("pan", moved > 20 and drift >= 0 and drift < moved * 0.25,
		"camera moved %.0f, start point drift %.0f", moved, drift)
	check("pan-no-select", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())
	shot("pan-after")

	-- 7 pinch about a point left of centre: that point stays put
	lookAt(cx, cz)
	wait(1)
	local px, py = 0.65, 0.5
	gx0, gz0 = groundAt(px, py)
	cs0 = Spring.GetCameraState()
	shot("pinch-before")
	sim("pinch", px - 0.05, py)
	cs1 = Spring.GetCameraState()
	gx1, gz1 = groundAt(px, py)
	drift = (gx0 and gx1) and math.sqrt((gx1 - gx0) ^ 2 + (gz1 - gz0) ^ 2) or -1
	local d0 = cs0.dist or cs0.height or 0
	local d1 = cs1.dist or cs1.height or 0
	check("pinch", d1 < d0 * 0.8 and drift >= 0 and drift < 60,
		"camera %s %.0f to %.0f, pinch point drift %.0f", cs0.name, d0, d1, drift)
	shot("pinch-after")

	-- 8 two finger tap deselects
	lookAt(cx, cz)
	wait(0.8)
	Spring.SelectUnitArray({ com })
	wait(0.3)
	sim("twotap")
	check("twotap", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())

	-- 9 Fight button arms attack move, the next tap gives it
	lookAt(cx + 220, cz)
	wait(0.8)
	Spring.SelectUnitArray(army)
	wait(0.3)
	shot("fight-before")
	tapButton("Fight")
	local _, activeID = Spring.GetActiveCommand()
	check("fight-arm", activeID == CMD.FIGHT, "active command %s", tostring(activeID))
	shot("fight-armed")
	sim("tap", 0.3, 0.7, 0.6)
	local nf = 0
	for _, u in ipairs(army) do
		local uc = cmds(u)
		if uc[1] and uc[1].id == CMD.FIGHT then nf = nf + 1 end
	end
	check("fight", nf == #army, "%d of %d have fight", nf, #army)
	shot("fight-after")

	-- 10 Stop button
	tapButton("Stop")
	wait(0.3)
	local busy = 0
	for _, u in ipairs(army) do
		if #cmds(u) > 0 then busy = busy + 1 end
	end
	check("stop", busy == 0, "%d of %d still have orders", busy, #army)

	-- 11 Build button selects the commander
	Spring.SelectUnitArray({})
	wait(0.3)
	tapButton("Build")
	_, set = selected()
	check("build", set[com] == true and #Spring.GetSelectedUnits() == 1, "selected %d, commander %s",
		#Spring.GetSelectedUnits(), tostring(set[com]))
	shot("build-after")

	-- 12 Army button selects the armed units
	Spring.SelectUnitArray({})
	wait(0.3)
	tapButton("Army")
	local sel = Spring.GetSelectedUnits()
	check("army", #sel >= #army, "selected %d (army %d)", #sel, #army)
	_, set = selected()
	check("army-no-commander", not set[com], "commander %s", tostring(set[com]))
	shot("army-after")

	-- 13 Queue button holds shift, two long presses queue two moves
	Spring.SelectUnitArray({ com })
	lookAt(cx, cz)
	wait(0.8)
	tapButton("Queue")
	local _, _, _, shift = Spring.GetModKeyState()
	check("queue-on", shift == true, "shift %s", tostring(shift))
	shot("queue-on")
	sim("long", 0.62, 0.5, 1.0)
	sim("long", 0.66, 0.6, 1.0)
	c = cmds(com)
	check("queue", #c >= 2, "commander has %d commands", #c)
	shot("queue-after")
	tapButton("Queue")
	_, _, _, shift = Spring.GetModKeyState()
	check("queue-off", shift == false, "shift %s", tostring(shift))

	local pass, fail = 0, 0
	for _, r in ipairs(results) do
		if r[2] then pass = pass + 1 else fail = fail + 1 end
	end
	log("done: %d pass, %d fail", pass, fail)
	wait(1)
	Spring.SendCommands("quitforce")
end

function widget:Initialize()
	t0 = Spring.GetTimer()
	co = coroutine.create(run)
	log("loaded")
end

function widget:Update()
	if not co or now() < waitUntil then
		return
	end
	local ok, err = coroutine.resume(co)
	if not ok then
		log("FAIL error: %s", tostring(err))
		co = nil
		Spring.SendCommands("quitforce")
	elseif coroutine.status(co) == "dead" then
		co = nil
	end
end
