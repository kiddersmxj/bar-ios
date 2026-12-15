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

-- millimetres on an iPhone 15 in landscape: the view height is 65.1 mm there
-- (1179 px at 460 ppi), whatever the window size of the test
local function mm(px)
	local _, vsy = vs()
	return px * 65.1 / vsy
end

local function cellCentre(cmdID)
	local om = WG.ordermenu
	if not (om and om.getCellRect) then
		return nil
	end
	local l, b, r, t = om.getCellRect(cmdID)
	if not l then
		return nil
	end
	local vsx, vsy = vs()
	return (l + r) * 0.5 / vsx, (b + t) * 0.5 / vsy, r - l, t - b
end

-- tap an order menu cell; false if the command has no cell
local function tapOrder(cmdID)
	local fx, fy = cellCentre(cmdID)
	if not fx then
		log("FAIL no order menu cell for %d", cmdID)
		return false
	end
	sim("tap", fx, fy, 0.6)
	return true
end

local function measure()
	local vsx, vsy = vs()
	log("sizes at %dx%d, ui_scale %.2f, as mm on the phone", vsx, vsy, Spring.GetConfigFloat("ui_scale", 1))
	local _, _, w, h = cellCentre(CMD.ATTACK)
	if w then
		log("size order menu cell %.0fx%.0f px = %.1f x %.1f mm", w, h, mm(w), mm(h))
	end
	if WG.ordermenu then
		local x, y, ow, oh = WG.ordermenu.getPosition()
		log("size order menu panel %.1f x %.1f mm", mm(ow * vsx), mm(oh * vsy))
	end
	if WG.info and WG.info.getPosition then
		local iw, ih = WG.info.getPosition()
		log("size unit info panel %.1f x %.1f mm", mm(iw * vsx), mm(ih * vsy))
	end
	if WG.minimap then
		log("size minimap height %.1f mm", mm(WG.minimap.getHeight()))
	end
	if WG.topbar and WG.topbar.GetPosition then
		local tb = WG.topbar.GetPosition()
		if tb then
			log("size top bar height %.1f mm", mm(tb[4] - tb[2]))
		end
	end
	if WG.topbar and WG.topbar.GetButtonsPosition then
		local bp = WG.topbar.GetButtonsPosition()
		if bp then
			log("size top bar buttons strip %.1f x %.1f mm", mm(bp[3] - bp[1]), mm(bp[4] - bp[2]))
		end
	end
	if WG.idlebuilders then
		local l, b, r, t = WG.idlebuilders.getPosition()
		log("size idle builders panel %.1f x %.1f mm", mm(r - l * vsx), mm(t - b * vsy))
	end
	if WG.advplayerlist_api and WG.advplayerlist_api.GetPosition then
		local p = WG.advplayerlist_api.GetPosition()
		if p and p[1] then
			log("size player list %.1f x %.1f mm", mm(math.abs(p[4] - p[2])), mm(math.abs(p[3] - p[1])))
		end
	end
	return h and mm(h) or 0
end

-- v2 gestures (docs/mobile-ui-design.md, Map gestures): tilt, zoom tilt, an
-- order armed through WG.touchGestures drawing a line, a circle and a ghost,
-- two fingers moving the camera while armed, panels keeping touches off the map
-- BAR Mobile 0.24: no edge scrolling with the cursor parked at the top edge (the Ready
-- tap bug), a tap on a nanoframe with the commander selected gives repair, and BAR's
-- BuildETA text at the phone's camera distance
function fixes024(com, cx, cz)
	lookAt(cx, cz)
	wait(0.5)
	local vsx, vsy = vs()
	local cs0 = Spring.GetCameraState()
	Spring.WarpMouse(math.floor(vsx / 2), vsy - 1)
	wait(1.5)
	local cs1 = Spring.GetCameraState()
	local moved = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("no-edge-scroll", moved < 2, "camera moved %.0f elmos in 1.5 s with the cursor at the top edge (edge move %d %d)",
		moved, Spring.GetConfigInt("WindowedEdgeMove", -1), Spring.GetConfigInt("FullscreenEdgeMove", -1))
	Spring.WarpMouse(math.floor(vsx / 2), math.floor(vsy / 2))

	-- a nanoframe: the commander starts a Bot Lab (long enough to stay a frame), then
	-- stops (it decays)
	local lab = UnitDefNames.armlab.id
	local ux, _, uz = Spring.GetUnitPosition(com)
	local bx, by, bz
	for d = 120, 400, 40 do
		local x, z = ux + d, uz - d * 0.5
		bx, by, bz = Spring.Pos2BuildPos(lab, x, Spring.GetGroundHeight(x, z), z, 0)
		if Spring.TestBuildOrder(lab, bx, by, bz, 0) ~= 0 then
			break
		end
	end
	Spring.SelectUnitArray({ com })
	Spring.GiveOrderToUnit(com, -lab, { bx, by, bz, 0 }, 0)
	local frame
	for _ = 1, 20 do
		wait(0.5)
		for _, u in ipairs(Spring.GetUnitsInCylinder(bx, bz, 30, Spring.GetMyTeamID()) or {}) do
			if Spring.GetUnitDefID(u) == lab and Spring.GetUnitIsBeingBuilt(u) then
				frame = u
			end
		end
		local _, p = frame and Spring.GetUnitIsBeingBuilt(frame)
		if p and p > 0.05 then
			break
		end
	end
	if not frame then
		check("nanoframe-repair", false, "no nanoframe started")
		return
	end
	-- BuildETA over it at the phone's distance (BAR's text reads "Time 00:nn")
	lookAt(bx, bz)
	local cs = Spring.GetCameraState()
	if cs.dist then
		cs.dist = 1500
		Spring.SetCameraState(cs, 0)
	end
	wait(1.5)
	shot("v024-buildeta")
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
	wait(1)
	Spring.SelectUnitArray({ com })
	local bb, bp = Spring.GetUnitIsBeingBuilt(frame)
	log("frame %d being built %s, progress %.2f", frame, tostring(bb), bp or -1)
	-- left alone it decays after the game's construction decay time: BuildETA's
	-- "Cancelled" flashing red and white
	wait(12)
	bb, bp = Spring.GetUnitIsBeingBuilt(frame)
	log("frame %d after 12 s: being built %s, progress %.2f", frame, tostring(bb), bp or -1)
	shot("v024-decay")
	wait(0.25)
	shot("v024-decay2")
	if not Spring.ValidUnitID(frame) or not Spring.GetUnitIsBeingBuilt(frame) then
		check("nanoframe-repair", false, "the frame decayed away before the tap")
		return
	end
	local fx, fy = Spring.WorldToScreenCoords(bx, by + 10, bz)
	sim("tap", fx / vsx, fy / vsy, 1.0)
	local cmds = Spring.GetUnitCommands(com, 5) or {}
	local c = cmds[1]
	local sel = Spring.GetSelectedUnits()
	check("nanoframe-repair", c and c.id == CMD.REPAIR and c.params[1] == frame and #sel == 1 and sel[1] == com,
		"first order %s on %s (frame %d), selected %s", tostring(c and c.id), tostring(c and c.params[1]), frame,
		tostring(sel[1]))
	shot("v024-nanoframe-repair")
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
end

local function v2Gestures(com, army, cx, cz)
	local tg = WG.touchGestures
	if not tg then
		check("v2-api", false, "WG.touchGestures missing")
		return
	end
	check("v2-api", tg.version == 1, "version %s", tostring(tg.version))
	Spring.SelectUnitArray({})
	local function rx() return Spring.GetCameraState().rx or -1 end

	-- tilt: two fingers up together flatten the view
	lookAt(cx, cz)
	wait(1)
	local cs0 = Spring.GetCameraState()
	sim("tilt", 0.45, 0.40, 0.8)
	local cs1 = Spring.GetCameraState()
	local moved = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("tilt", cs1.rx and cs0.rx and cs1.rx < cs0.rx - 0.05 and moved < 40,
		"rx %.2f to %.2f, target moved %.0f, dist %.0f to %.0f", cs0.rx or -1, cs1.rx or -1, moved,
		cs0.dist or -1, cs1.dist or -1)
	shot("v2-tilt")
	cs1.rx = cs0.rx
	Spring.SetCameraState(cs1, 0)
	wait(0.3)

	-- a real pitch: the fingers out of step, one leading (BAR Mobile 0.24; until then it
	-- zoomed and panned instead)
	cs0 = Spring.GetCameraState()
	sim("tiltreal", 0.45, 0.40, 0.8)
	cs1 = Spring.GetCameraState()
	check("tilt-uneven", cs1.rx and cs0.rx and cs1.rx < cs0.rx - 0.05 and math.abs((cs1.dist or 0) - (cs0.dist or 0)) < 1,
		"rx %.2f to %.2f, dist %.0f to %.0f", cs0.rx or -1, cs1.rx or -1, cs0.dist or -1, cs1.dist or -1)
	cs1.rx = cs0.rx
	Spring.SetCameraState(cs1, 0)
	wait(0.3)

	-- zoom keeps the pitch (BAR Mobile 0.24, as BAR's spring camera; it tilted toward a
	-- side view until then)
	cs0 = Spring.GetCameraState()
	sim("pinch", 0.6, 0.5, 0.8)
	cs1 = Spring.GetCameraState()
	check("zoom-keeps-pitch", cs1.dist < cs0.dist and math.abs(cs1.rx - cs0.rx) < 0.005, "dist %.0f to %.0f, rx %.2f to %.2f",
		cs0.dist or -1, cs1.dist or -1, cs0.rx or -1, cs1.rx or -1)
	lookAt(cx, cz)
	cs1 = Spring.GetCameraState()
	cs1.rx, cs1.dist = cs0.rx, cs0.dist
	Spring.SetCameraState(cs1, 0)
	wait(0.5)

	-- an armed line: one finger draws, nothing pans, the owner gets world points
	local got = {}
	local spec = tg.arm({
		owner = "touchtest", shape = "line",
		onLine = function(points, held) got.line = points; got.held = held end,
		onPoint = function(x, y, z, uid) got.point = { x, z, uid } end,
	})
	cs0 = Spring.GetCameraState()
	sim("draw", 0.40, 0.40, 0.2)
	local mid = tg.drawing()
	wait(0.8)
	cs1 = Spring.GetCameraState()
	local n = got.line and #got.line or 0
	local span = 0
	if n > 1 then
		local a, b = got.line[1], got.line[n]
		span = math.sqrt((b[1] - a[1]) ^ 2 + (b[3] - a[3]) ^ 2)
	end
	check("armed-line", n >= 3 and span > 100 and got.held == false and math.abs(cs1.px - cs0.px) < 1,
		"%d points over %.0f elmos, held %s, camera moved %.0f, preview mid-drag %s", n, span,
		tostring(got.held), math.abs(cs1.px - cs0.px), tostring(mid and mid.shape))
	shot("v2-armed-line")

	-- armed: a tap is a point, with the unit under it
	got = {}
	local ux, _, uz = Spring.GetUnitPosition(com)
	local vsx, vsy = vs()
	local sx, sy = Spring.WorldToScreenCoords(ux, Spring.GetGroundHeight(ux, uz) + 8, uz)
	sim("tap", sx / vsx, sy / vsy, 0.5)
	check("armed-point", got.point and got.point[3] == com, "point %s unit %s",
		tostring(got.point ~= nil), tostring(got.point and got.point[3]))
	check("armed-tap-no-select", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())

	-- armed: two fingers move the camera and draw nothing
	got = {}
	cs0 = Spring.GetCameraState()
	sim("pan", 0.45, 0.5, 0.6)
	cs1 = Spring.GetCameraState()
	moved = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("armed-pan2", moved > 20 and got.line == nil and got.point == nil, "camera moved %.0f, line %s",
		moved, tostring(got.line ~= nil))

	-- an armed circle, held first
	lookAt(cx, cz)
	wait(0.5)
	got = {}
	tg.arm({ owner = "touchtest", shape = "circle",
		onCircle = function(x, y, z, r, held) got.circle = { x, z, r, held } end })
	sim("holdbox", 0.40, 0.40, 1.0)
	check("armed-circle", got.circle and got.circle[3] > 50 and got.circle[4] == true,
		"radius %.0f, held %s", got.circle and got.circle[3] or -1, tostring(got.circle and got.circle[4]))

	-- a ghost: dragging moves it (onGhost), lifting places it (onPoint)
	got = { ghosts = 0 }
	local cancelled = false
	tg.arm({ owner = "touchtest", shape = "ghost",
		onGhost = function() got.ghosts = got.ghosts + 1 end,
		onPoint = function(x, y, z, uid, sx, sy, how) got.point = { x, z, how } end,
		onLine = function(points, held) got.row = { #points, held, points } end,
		onCancel = function() cancelled = true end })
	sim("drag", 0.40, 0.40, 0.8)
	check("armed-ghost", got.ghosts >= 3 and got.point ~= nil and got.row == nil, "%d ghost moves, placed %s",
		got.ghosts, tostring(got.point ~= nil))
	-- a plain drag places where the ghost rode, 44 pt above where the finger lifted
	do
		local vsx3, vsy3 = vs()
		local ppp = vsy3 / 393
		local lx, lz = groundAt(0.60, 0.50 + 44 * ppp / vsy3)
		local d = got.point and lx and math.sqrt((got.point[1] - lx) ^ 2 + (got.point[2] - lz) ^ 2) or -1
		check("ghost-lift-at-ghost", got.point and got.point[3] == "lift" and d >= 0 and d < 16,
			"how %s, %.0f elmos from the ghost point", tostring(got.point and got.point[3]), d)
	end
	-- a tap places exactly under the finger (BAR Mobile 0.22; was 44 pt above it)
	got = { ghosts = 0 }
	sim("tap", 0.55, 0.45, 0.6)
	do
		local tx, tz = groundAt(0.55, 0.45)
		local d = got.point and tx and math.sqrt((got.point[1] - tx) ^ 2 + (got.point[2] - tz) ^ 2) or -1
		check("ghost-tap-under-finger", got.point and got.point[3] == "tap" and d >= 0 and d < 8,
			"how %s, %.1f elmos from the point under the finger", tostring(got.point and got.point[3]), d)
	end
	got = { ghosts = 0 }
	sim("holdbox", 0.40, 0.40, 1.0)
	check("armed-ghost-row", got.row and got.row[1] >= 2 and got.row[2] == true, "row %s",
		got.row and (got.row[1] .. " points, held " .. tostring(got.row[2])) or "none")
	-- a held row is the finger's path, from under the held finger to under the lifted one
	do
		local ax, az = groundAt(0.40, 0.40)
		local bx, bz = groundAt(0.60, 0.60)
		local p = got.row and got.row[3]
		local e = p and p[#p]
		local da = p and ax and math.sqrt((p[1][1] - ax) ^ 2 + (p[1][3] - az) ^ 2) or -1
		local db = e and bx and math.sqrt((e[1] - bx) ^ 2 + (e[3] - bz) ^ 2) or -1
		check("ghost-row-under-finger", da >= 0 and da < 8 and db >= 0 and db < 8, "start %.1f, end %.1f elmos off", da, db)
	end
	tg.arm({ owner = "touchtest-2", shape = "point" })
	check("arm-replaces", cancelled, "onCancel called %s", tostring(cancelled))
	tg.disarm(tg.armed())
	check("disarm", tg.armed() == nil, "armed %s", tostring(tg.armed()))

	-- panels: a touch on a registered panel never reaches the map, and a
	-- finger held on it leaves the other hand free to tap the map
	local kit = WG.barMobileUI
	if not (kit and kit.registerPanel) then
		check("panel-kit", false, "WG.barMobileUI missing")
		return
	end
	local hits = { taps = 0, holds = 0, ups = 0 }
	local r = { vsx * 0.45, vsy * 0.45, vsx * 0.55, vsy * 0.55 }
	kit.registerPanel({ name = "touchtest", rect = r, z = 50,
		touch = function(phase, id, x, y)
			if phase == "down" then hits.down = true end
			if phase == "up" then hits.ups = hits.ups + 1 end
		end })
	lookAt(cx, cz)
	wait(0.5)
	Spring.SelectUnitArray({})
	cs0 = Spring.GetCameraState()
	sim("drag", 0.48, 0.48, 0.8)
	cs1 = Spring.GetCameraState()
	check("panel-drag", hits.down and hits.ups == 1 and math.abs(cs1.px - cs0.px) < 1,
		"panel down %s ups %d, camera moved %.0f", tostring(hits.down), hits.ups, math.abs(cs1.px - cs0.px))
	-- hold the panel with one finger, tap the commander with the other
	ux, _, uz = Spring.GetUnitPosition(com)
	sx, sy = Spring.WorldToScreenCoords(ux, Spring.GetGroundHeight(ux, uz) + 8, uz)
	kit.registerPanel({ name = "touchtest", rect = { sx - 0.2 * vsx - 30, sy - 30, sx - 0.2 * vsx + 30, sy + 30 },
		z = 50, touch = function(phase) if phase == "up" then hits.ups = hits.ups + 1 end end })
	Spring.SelectUnitArray({})
	-- holdandtap's second finger lands 0.2 of the view right of the first
	sim("holdandtap", (sx - 0.2 * vsx) / vsx, sy / vsy, 1.0)
	local _, set = selected()
	check("panel-hold-and-tap", set[com] == true and hits.ups == 2, "commander selected %s, panel ups %d",
		tostring(set[com]), hits.ups)
	kit.unregisterPanel("touchtest")
	Spring.SelectUnitArray({})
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
	-- two idle constructors, so the idle builders panel shows
	Spring.SendCommands(string.format("give 2 %s @%d,%d,%d", side == "cor" and "corck" or "armck", cx - 150, cy, cz + 350))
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

	local function hasCmd(u, id)
		for _, uc in ipairs(cmds(u)) do
			if uc.id == id then
				return true
			end
		end
		return false
	end
	local function count(list, pred)
		local n = 0
		for _, u in ipairs(list) do
			if pred(u) then n = n + 1 end
		end
		return n
	end
	local function shown()
		local tc = WG.touchCommands
		local list = tc and tc.shown and tc.shown() or {}
		local set = {}
		for _, n in ipairs(list) do set[n] = true end
		return set, table.concat(list, " ")
	end

	-- the 0.10 touch buttons; v2 replaces them with the phone panels (mobile_orders,
	-- mobile_build, mobile_selection), which test themselves
	local legacy = WG.touchCommands ~= nil
	log("0.10 touch buttons %s", legacy and "present" or "absent: their checks skipped")
	local function stopAll()
		if legacy then
			tapButton("Stop")
		else
			Spring.GiveOrderToUnitArray(Spring.GetSelectedUnits(), CMD.STOP, {}, 0)
			Spring.SetActiveCommand(nil)
		end
	end
	local function armCmd(id)
		Spring.SetActiveCommand(Spring.GetCmdDescIndex(id))
		wait(0.3)
	end

	-- BAR saves the camera between games, and the twist test turns it
	local csr = Spring.GetCameraState()
	if csr.ry then
		csr.ry = 0
		-- and the tilt and zoom tilt tests tilt it
		csr.rx = 2.6
		Spring.SetCameraState(csr, 0)
	end

	-- 1 nothing selected: only the essentials
	Spring.SelectUnitArray({})
	lookAt(cx, cz)
	wait(1)
	if legacy then
		local set0, names0 = shown()
		check("buttons-none", set0.Army and set0.Builder and not set0.Fight and not set0.Stop, "shown: %s", names0)
	end
	shot("controls-none")

	-- 2 tap selects
	local vsx, vsy = vs()
	local kind, id = Spring.TraceScreenRay(vsx * 0.5, vsy * 0.5)
	log("centre ray: %s %s", tostring(kind), tostring(id))
	sim("tap")
	local _, set = selected()
	check("tap", set[com] == true, "selected %d units, commander %s", #Spring.GetSelectedUnits(), tostring(set[com]))

	-- 3 the commander's buttons: builder and fighter
	wait(0.4)
	if legacy then
		local setC, namesC = shown()
		check("buttons-commander", setC.Repair and setC.Reclaim and setC.Stop and setC.Deselect and not setC.Army,
			"shown: %s", namesC)
	end
	shot("controls-commander")

	-- 4 with a selection, a tap on the ground is the context order (move)
	sim("tap", 0.62, 0.45, 0.6)
	local c = cmds(com)
	check("tap-move", #c > 0 and c[1].id == CMD.MOVE and #Spring.GetSelectedUnits() == 1,
		"commander has %d commands, first %s, still selected %d", #c, tostring(c[1] and c[1].id), #Spring.GetSelectedUnits())
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)

	-- 5 Deselect button
	if legacy then
		tapButton("Deselect")
		check("deselect", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())
	end
	Spring.SelectUnitArray({})

	-- 6 one finger drag pans and selects nothing
	lookAt(cx, cz)
	wait(1)
	local cs0 = Spring.GetCameraState()
	shot("pan1-before")
	sim("drag", 0.40, 0.40, 0.8)
	local cs1 = Spring.GetCameraState()
	local moved1 = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("pan1", moved1 > 20 and #Spring.GetSelectedUnits() == 0, "camera moved %.0f, selected %d",
		moved1, #Spring.GetSelectedUnits())
	shot("pan1-after")

	-- 7 hold then drag: box select around the commander
	lookAt(cx, cz)
	wait(1)
	Spring.SelectUnitArray({})
	sim("holdbox", 0.40, 0.40, 0.55)
	shot("controls-box-during")
	wait(0.4)
	_, set = selected()
	check("holdbox", set[com] == true, "selected %d, commander %s", #Spring.GetSelectedUnits(), tostring(set[com]))

	-- 8 Box mode: a plain drag boxes instead of panning
	Spring.SelectUnitArray({})
	if legacy then
	lookAt(cx, cz)
	wait(0.8)
	tapButton("Box")
	cs0 = Spring.GetCameraState()
	sim("drag", 0.40, 0.40, 0.8)
	_, set = selected()
	cs1 = Spring.GetCameraState()
	check("boxmode", set[com] == true and math.abs(cs1.px - cs0.px) < 1, "selected %d, commander %s",
		#Spring.GetSelectedUnits(), tostring(set[com]))
	if WG.touchCommands.boxMode() then
		WG.touchCommands.setBoxMode(false)
	end
	end

	-- 9 a long still hold then lift: a tap, so the context order (v2 has no long press)
	Spring.SelectUnitArray({ com })
	wait(0.3)
	sim("long", 0.62, 0.5, 0.65)
	shot("long-during")
	wait(0.5)
	c = cmds(com)
	check("long", #c > 0 and c[1].id == CMD.MOVE, "commander has %d commands, first %s", #c, tostring(c[1] and c[1].id))
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)

	-- 10 the army's buttons, then Fight armed and dragged: a formation line
	lookAt(cx + 900, cz)
	wait(0.8)
	Spring.SelectUnitArray(army)
	wait(0.4)
	local activeID
	if legacy then
		local setA, namesA = shown()
		check("buttons-army", setA.Fight and setA.Move and setA.Patrol and setA.Stop and not setA.Repair,
			"shown: %s", namesA)
		shot("controls-army")
		tapButton("Fight")
		_, activeID = Spring.GetActiveCommand()
		check("fight-arm", activeID == CMD.FIGHT, "active command %s", tostring(activeID))
		local setF, namesF = shown()
		check("buttons-armed", setF.Cancel and setF.Fight and not setF.Stop, "shown: %s", namesF)
	else
		armCmd(CMD.FIGHT) -- armed in the engine, no spec: the formation line path
	end
	shot("controls-fight-armed")
	sim("drag", 0.42, 0.45, 1.0)
	local distinct = {}
	local nf = count(army, function(u)
		local uc = cmds(u)
		if uc[1] and uc[1].id == CMD.FIGHT then
			distinct[string.format("%.0f,%.0f", uc[1].params[1], uc[1].params[3])] = true
			return true
		end
	end)
	local nd = 0
	for _ in pairs(distinct) do nd = nd + 1 end
	check("fight-line", nf == #army and nd > 1, "%d of %d fight, %d distinct targets", nf, #army, nd)
	shot("controls-fight-line")

	-- 11 Stop
	if legacy then
		stopAll()
	else
		Spring.GiveOrderToUnitArray(army, CMD.STOP, {}, 0)
		Spring.SetActiveCommand(nil)
	end
	wait(0.3)
	check("stop", count(army, function(u) return #cmds(u) > 0 end) == 0, "orders cleared")

	-- 12 double tap on a Pawn selects every Pawn on screen
	Spring.SelectUnitArray({})
	local ax, _, az = Spring.GetUnitPosition(army[3])
	lookAt(ax, az)
	wait(1)
	local sx, sy = Spring.WorldToScreenCoords(ax, Spring.GetGroundHeight(ax, az) + 8, az)
	sim("doubletap", sx / vsx, sy / vsy, 0.8)
	local nsel = #Spring.GetSelectedUnits()
	check("doubletap", nsel >= #army - 1, "selected %d (army %d)", nsel, #army)

	-- 13 two finger pan
	Spring.SelectUnitArray({})
	lookAt(cx, cz)
	wait(1)
	local gx0, gz0 = groundAt(0.5, 0.5)
	cs0 = Spring.GetCameraState()
	sim("pan")
	local gx1, gz1 = groundAt(0.4, 0.5)
	cs1 = Spring.GetCameraState()
	local drift = (gx0 and gx1) and math.sqrt((gx1 - gx0) ^ 2 + (gz1 - gz0) ^ 2) or -1
	local moved = math.sqrt((cs1.px - cs0.px) ^ 2 + (cs1.pz - cs0.pz) ^ 2)
	check("pan", moved > 20 and drift >= 0 and drift < moved * 0.25, "camera moved %.0f, start point drift %.0f", moved, drift)

	-- 14 pinch about a point: that point stays put
	lookAt(cx, cz)
	wait(1)
	local px, py = 0.65, 0.5
	gx0, gz0 = groundAt(px, py)
	cs0 = Spring.GetCameraState()
	sim("pinch", px - 0.05, py)
	cs1 = Spring.GetCameraState()
	gx1, gz1 = groundAt(px, py)
	drift = (gx0 and gx1) and math.sqrt((gx1 - gx0) ^ 2 + (gz1 - gz0) ^ 2) or -1
	local d0 = cs0.dist or cs0.height or 0
	local d1 = cs1.dist or cs1.height or 0
	check("pinch", d1 < d0 * 0.8 and drift >= 0 and drift < 60, "camera %s %.0f to %.0f, pinch point drift %.0f", cs0.name, d0, d1, drift)

	-- 15 twist: on by default from BAR Mobile 0.22 (was off in v2), nothing with it off;
	-- the map follows the fingers: the ground under the second finger's start ends under
	-- its end, as the camera turns about the fingers, not the view centre
	lookAt(cx, cz)
	wait(1)
	check("twist-default-on", WG.touchGestures.rotationEnabled(), "rotation %s", tostring(WG.touchGestures.rotationEnabled()))
	WG.touchGestures.setRotationEnabled(false)
	cs0 = Spring.GetCameraState()
	sim("twist", 0.45, 0.5)
	cs1 = Spring.GetCameraState()
	check("twist-off", math.abs((cs1.ry or 0) - (cs0.ry or 0)) < 0.01, "ry %.2f to %.2f with rotation off",
		cs0.ry or -1, cs1.ry or -1)
	WG.touchGestures.setRotationEnabled(true)
	lookAt(cx, cz)
	wait(1)
	cs0 = Spring.GetCameraState()
	local vsx2, vsy2 = vs()
	local tgx, tgz = groundAt(0.55, 0.5)
	sim("twist", 0.45, 0.5)
	wait(0.3)
	cs1 = Spring.GetCameraState()
	local twSx, twSy = Spring.WorldToScreenCoords(tgx, Spring.GetGroundHeight(tgx, tgz), tgz)
	-- the turn's direction: the ground under finger 2's start, seen from finger 1, should
	-- end turned the way finger 2 went (counter clockwise); the 12 degree lock, the zoom
	-- from the spread change and the zoom tilt keep it from exact
	local f1x, f1y = 0.45 * vsx2, 0.5 * vsy2
	local turned = math.deg(math.atan2(twSy - f1y, twSx - f1x))
	local follow = math.sqrt((twSx - 0.50 * vsx2) ^ 2 + (twSy - 0.70 * vsy2) ^ 2)
	check("twist", cs0.ry and cs1.ry and math.abs(cs1.ry - cs0.ry) > 0.2, "ry %.2f to %.2f", cs0.ry or -1, cs1.ry or -1)
	local fingerTurn = math.deg(math.atan2(0.20 * vsy2, 0.05 * vsx2))
	check("twist-follows-fingers", turned > 20 and turned < fingerTurn + 15,
		"the ground under finger 2 turned %.0f degrees about finger 1 (finger 2 turned %.0f, less the %d degree lock), ends %.0f px from it",
		turned, fingerTurn, 12, follow)
	shot("twist-after")
	cs1 = Spring.GetCameraState()
	cs1.ry = cs0.ry
	Spring.SetCameraState(cs1, 0)
	lookAt(cx, cz)
	wait(1)
	cs0 = Spring.GetCameraState()
	sim("twistlate", 0.45, 0.5)
	wait(0.3)
	cs1 = Spring.GetCameraState()
	check("twist-late-second-finger", cs0.ry and cs1.ry and math.abs(cs1.ry - cs0.ry) > 0.2, "ry %.2f to %.2f",
		cs0.ry or -1, cs1.ry or -1)
	cs1.ry = cs0.ry
	Spring.SetCameraState(cs1, 0)

	-- 16 two finger tap deselects
	Spring.SelectUnitArray({ com })
	wait(0.3)
	sim("twotap")
	check("twotap", #Spring.GetSelectedUnits() == 0, "selected %d", #Spring.GetSelectedUnits())

	if legacy then
	-- 17 build placement: arm a solar, drag the ghost, rotate, confirm
	lookAt(cx + 300, cz - 200)
	wait(1)
	Spring.SelectUnitArray({ com })
	wait(0.5)
	local solar = UnitDefNames[side == "cor" and "corsolar" or "armsolar"]
	local idx = Spring.GetCmdDescIndex(-solar.id)
	Spring.SetActiveCommand(idx)
	wait(0.4)
	local setB, namesB = shown()
	check("buttons-build", setB.Place and setB.Rotate and setB.Cancel, "shown: %s", namesB)
	log("ghost: widget at start %s", tostring(WG.touchCommands.widgetAt(0.40 * vsx, 0.35 * vsy)))
	local cam0 = Spring.GetCameraState()
	sim("drag", 0.40, 0.35, 0.8)
	local cam1 = Spring.GetCameraState()
	local ghostX = WG.touchInput.ghost()
	check("ghost-drag", ghostX and math.abs(cam1.px - cam0.px) < 1 and not hasCmd(com, -solar.id),
		"ghost %s, camera moved %.0f, building ordered %s", tostring(ghostX), math.abs(cam1.px - cam0.px), tostring(hasCmd(com, -solar.id)))
	local f0 = Spring.GetBuildFacing()
	tapButton("Rotate")
	local f1 = Spring.GetBuildFacing()
	check("rotate", f1 ~= f0, "facing %s to %s", tostring(f0), tostring(f1))
	shot("controls-build-ghost")
	tapButton("Place")
	wait(0.3)
	check("place", hasCmd(com, -solar.id), "commander has %d commands", #cmds(com))
	shot("controls-build-placed")
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
	Spring.SetActiveCommand(nil)

	-- 18 line of buildings: hold then drag with the ghost
	Spring.SelectUnitArray({ com })
	wait(0.3)
	local wind = solar -- BAR disables wind turbines on low wind maps such as Red Comet
	Spring.SetActiveCommand(Spring.GetCmdDescIndex(-wind.id))
	wait(0.3)
	local _, windArmed = Spring.GetActiveCommand()
	log("line: armed %s (wind %d), widget at start %s", tostring(windArmed), -wind.id,
		tostring(WG.touchCommands.widgetAt(0.35 * vsx, 0.45 * vsy)))
	logCommands = true
	sim("line", 0.35, 0.45, 1.2)
	logCommands = false
	local nb = 0
	for _, uc in ipairs(cmds(com)) do
		if uc.id == -wind.id then nb = nb + 1 end
	end
	check("line-build", nb >= 2, "%d solar collectors ordered", nb)
	shot("controls-build-line")
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
	Spring.SetActiveCommand(nil)

	-- 19 Queue holds shift; two taps on the ground queue two moves
	Spring.SelectUnitArray({ com })
	lookAt(cx, cz)
	wait(0.8)
	tapButton("Queue")
	local _, _, _, shift = Spring.GetModKeyState()
	check("queue-on", shift == true, "shift %s", tostring(shift))
	sim("tap", 0.62, 0.45, 0.6)
	sim("tap", 0.66, 0.6, 0.6)
	c = cmds(com)
	check("queue", #c >= 2, "commander has %d commands", #c)
	tapButton("Queue")
	_, _, _, shift = Spring.GetModKeyState()
	check("queue-off", shift == false, "shift %s", tostring(shift))
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)

	-- 20 control groups: "+" stores the army as group 1, the chip selects it
	Spring.SelectUnitArray(army)
	wait(0.4)
	local px1, py1 = WG.touchCommands.chip("+")
	if px1 then
		sim("tap", px1, py1, 0.6)
	end
	local g1 = Spring.GetGroupUnits(1) or {}
	check("group-make", #g1 == #army, "group 1 has %d", #g1)
	Spring.SelectUnitArray({})
	wait(0.4)
	shot("controls-groups")
	local gx, gy = WG.touchCommands.chip(1)
	if gx then
		sim("tap", gx, gy, 0.6)
	end
	check("group-select", #Spring.GetSelectedUnits() == #army, "selected %d", #Spring.GetSelectedUnits())

	-- 21 Army and Builder buttons
	Spring.SelectUnitArray({})
	wait(0.4)
	tapButton("Army")
	_, set = selected()
	check("army", #Spring.GetSelectedUnits() >= #army and not set[com], "selected %d, commander %s",
		#Spring.GetSelectedUnits(), tostring(set[com]))
	Spring.SelectUnitArray({})
	wait(0.4)
	tapButton("Builder")
	check("builder", #Spring.GetSelectedUnits() == 1, "selected %d", #Spring.GetSelectedUnits())
	end -- legacy

	if WG.ordermenu and WG.ordermenu.getCellRect then
	-- 14 order menu: sizes with the commander selected
	Spring.SelectUnitArray({ com })
	wait(1.0)
	shot("ordermenu-com")
	local cellMM = measure()
	check("ordermenu-size", cellMM >= 7, "order menu cell %.1f mm tall", cellMM)
	check("ordermenu-hidden", cellCentre(CMD.MOVE) == nil and cellCentre(CMD.FIGHT) == nil,
		"Move and Fight not in the order menu (long press and the Fight button give them)")
	check("keyboard-widgets-off", WG.keybinds == nil and WG.tooltip == nil,
		"key list %s, tooltip %s", tostring(WG.keybinds ~= nil), tostring(WG.tooltip ~= nil))

	-- 15 order menu: a state button (fire state) cycles the army's state
	lookAt(cx + 220, cz)
	wait(0.8)
	Spring.SelectUnitArray(army)
	wait(0.6)
	shot("ordermenu-army")
	local fs0 = Spring.GetUnitStates(army[1]).firestate
	tapOrder(CMD.FIRE_STATE)
	local fs1 = Spring.GetUnitStates(army[1]).firestate
	check("order-firestate", fs1 ~= fs0, "fire state %s to %s", tostring(fs0), tostring(fs1))
	tapOrder(CMD.FIRE_STATE)
	tapOrder(CMD.FIRE_STATE)

	-- 16 move state
	local ms0 = Spring.GetUnitStates(army[1]).movestate
	tapOrder(CMD.MOVE_STATE)
	local ms1 = Spring.GetUnitStates(army[1]).movestate
	check("order-movestate", ms1 ~= ms0, "move state %s to %s", tostring(ms0), tostring(ms1))

	-- 17 Attack: the button arms it, a tap on the ground gives it
	tapOrder(CMD.ATTACK)
	_, activeID = Spring.GetActiveCommand()
	check("order-attack-arm", activeID == CMD.ATTACK, "active command %s", tostring(activeID))
	shot("ordermenu-attack-armed")
	sim("tap", 0.35, 0.65, 0.6)
	local na = 0
	for _, u in ipairs(army) do
		local uc = cmds(u)
		if uc[1] and uc[1].id == CMD.ATTACK then na = na + 1 end
	end
	check("order-attack", na == #army, "%d of %d have attack", na, #army)
	stopAll()

	-- 18 Patrol
	tapOrder(CMD.PATROL)
	sim("tap", 0.35, 0.65, 0.6)
	local np = 0
	for _, u in ipairs(army) do
		for _, uc in ipairs(cmds(u)) do
			if uc.id == CMD.PATROL then np = np + 1 break end
		end
	end
	check("order-patrol", np == #army, "%d of %d have patrol", np, #army)

	-- 19 Wait goes in front of the patrol
	tapOrder(CMD.WAIT)
	wait(0.3)
	local nw = 0
	for _, u in ipairs(army) do
		local uc = cmds(u)
		if uc[1] and uc[1].id == CMD.WAIT then nw = nw + 1 end
	end
	check("order-wait", nw == #army, "%d of %d wait", nw, #army)
	shot("ordermenu-after")
	stopAll()
	end -- order menu

	v2Gestures(com, army, cx, cz)
	fixes024(com, cx, cz)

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
