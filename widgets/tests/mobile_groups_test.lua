-- Live test of the shortcuts v2 widgets (not shipped): the idle tray, control groups and
-- shortcuts, card drags and the group panel (widgets/mobile_groups.lua,
-- widgets/mobile_selection.lua). A user widget: copy it to <write dir>/LuaUI/Widgets/
-- and start a BAR Mobile skirmish (one human player, Armada) at the phone's view. It
-- gives units with cheats, plays touches through the UI kit's pointer (and /touchsim
-- for map taps), checks the result through the Lua API and the engine's own control
-- groups, logs [groupstest] PASS or FAIL lines and quits.
--
-- Draws a gold circle where each finger is (the test's pointer and /touchsim fingers).
-- With TouchTestFilm 1 in springsettings it also takes a JPEG every 0.2 s for a video.
-- Docs: docs/mobile-ui-design.md (Shortcuts v2), docs/touch-controls.md (Testing).

function widget:GetInfo()
	return { name = "Mobile Groups Test", desc = "", author = "test", layer = -2000001, enabled = true }
end

local t0, co
local waitUntil = 0
local pass, fail = 0, 0
local film = Spring.GetConfigInt("TouchTestFilm", 0) == 1
local nextFrame = 0
local marks = {} -- id -> { x, y, up = time lifted }

local function now()
	return Spring.DiffTimers(Spring.GetTimer(), t0)
end

local function log(fmt, ...)
	Spring.Echo("[groupstest] " .. string.format(fmt, ...))
end

local function check(name, ok, detail)
	if ok then pass = pass + 1 else fail = fail + 1 end
	log("%s %s%s", ok and "PASS" or "FAIL", name, detail and (": " .. tostring(detail)) or "")
end

local function wait(s)
	waitUntil = now() + s
	coroutine.yield()
end

local function shot(name)
	log("shot %s", name)
	if not film then
		Spring.SendCommands("screenshot png")
		wait(0.4)
	end
end

local function G() return WG.mobileGroups end
local function S() return WG.mobileSelection end
local function O() return WG.mobileOrders end
local function kit() return WG.barMobileUI end

local function px(fx, fy)
	local vsx, vsy = Spring.GetViewGeometry()
	return fx * vsx, fy * vsy
end

-- the test's finger, through the kit (as touch_input routes a finger on a panel)
local function down(fx, fy)
	local x, y = px(fx, fy)
	marks.test = { x = x, y = y }
	kit().pointerDown(x, y, "test")
end

local function move(fx, fy)
	local x, y = px(fx, fy)
	if marks.test then
		marks.test.x, marks.test.y = x, y
	end
	kit().pointerMove(x, y, "test")
end

local function up(fx, fy)
	local x, y = px(fx, fy)
	kit().pointerUp(x, y, "test")
	if marks.test then
		marks.test.up = now()
	end
end

local function noPoint(name)
	log("FAIL no point for %s", name)
	fail = fail + 1
end

local function tap(name, pt, after)
	local fx, fy = pt[1], pt[2]
	if not fy then return noPoint(name) end
	down(fx, fy)
	wait(0.08)
	up(fx, fy)
	wait(after or 0.3)
end

local function hold(name, pt, after)
	local fx, fy = pt[1], pt[2]
	if not fy then return noPoint(name) end
	down(fx, fy)
	wait(0.7)
	up(fx, fy)
	wait(after or 0.4)
end

-- from a point to a target read once the drag has started; onHover runs before the lift.
-- cancel: the system cancels the touch over the target instead of the lift
local function dragTo(name, pt, target, onHover, cancel)
	local fx, fy = pt[1], pt[2]
	if not fy then return noPoint(name) end
	down(fx, fy)
	wait(0.05)
	move(fx, fy + 0.04)
	wait(0.1)
	local tx, ty = target()
	if not ty then
		noPoint(name .. " target")
		up(fx, fy)
		return
	end
	local sx, sy = fx, fy + 0.04
	for i = 1, 14 do
		move(sx + (tx - sx) * i / 14, sy + (ty - sy) * i / 14)
		wait(0.04)
	end
	wait(0.15)
	if onHover then onHover() end
	if cancel then
		kit().pointerCancel("test")
		if marks.test then marks.test.up = now() end
	else
		up(tx, ty)
	end
	wait(0.5)
end

local function slide(fromN, toN, cancel)
	local fx, fy = G().sliderAt(fromN)
	local tx, ty = G().sliderAt(toN)
	if not (fy and ty) then return noPoint("slider") end
	down(fx, fy)
	for i = 1, 8 do
		move(fx + (tx - fx) * i / 8, fy)
		wait(0.04)
	end
	if cancel then
		kit().pointerCancel("test")
		if marks.test then marks.test.up = now() end
	else
		up(tx, ty)
	end
	wait(0.3)
end

local function mapTap(fx, fy)
	Spring.SendCommands(string.format("touchsim tap %.4f %.4f", fx, fy))
	wait(0.5)
end

local function sameSet(a, b)
	if #a ~= #b then return false end
	local s = {}
	for _, u in ipairs(a) do s[u] = true end
	for _, u in ipairs(b) do if not s[u] then return false end end
	return true
end

local function contains(list, u)
	for _, v in ipairs(list) do if v == u then return true end end
	return false
end

local function kinds(list)
	local out = {}
	for _, c in ipairs(list) do out[#out + 1] = c.kind .. (c.gid or "") end
	return table.concat(out, ",")
end

local function camPos()
	local x, _, z = Spring.GetCameraPosition()
	return x, z
end

local function moved(x0, z0)
	local x, z = camPos()
	return math.abs(x - x0) + math.abs(z - z0) > 40
end

local function selected()
	return Spring.GetSelectedUnits()
end

local function run()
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
	-- only the idle tray's hint, so the others do not cover what the shots show
	Spring.SetConfigInt("TouchHints", 1)
	Spring.SetConfigInt("TouchHintIdle", 0)
	Spring.SetConfigInt("TouchHintGroups", 1)
	Spring.SetConfigInt("TouchHintCards", 1)
	local cx, cy, cz = Spring.GetUnitPosition(com)
	Spring.SendCommands("cheat 1")
	wait(0.3)
	Spring.SendCommands(string.format("give 6 armpw @%d,%d,%d", cx + 250, cy, cz - 80))
	Spring.SendCommands(string.format("give 4 armrock @%d,%d,%d", cx + 300, cy, cz + 60))
	Spring.SendCommands(string.format("give 1 armck @%d,%d,%d", cx - 200, cy, cz + 250))
	Spring.SendCommands(string.format("give 1 armck @%d,%d,%d", cx + 700, cy, cz - 500))
	Spring.SendCommands(string.format("give 1 armlab @%d,%d,%d", cx + 380, cy, cz + 360))
	Spring.SendCommands("cheat 0")
	wait(1)
	local pawns, rocks, cks, lab = {}, {}, {}, nil
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
		local name = UnitDefs[Spring.GetUnitDefID(u)].name
		if name == "armpw" then pawns[#pawns + 1] = u
		elseif name == "armrock" then rocks[#rocks + 1] = u
		elseif name == "armck" then cks[#cks + 1] = u
		elseif name == "armlab" then lab = u end
	end
	log("gave %d armpw, %d armrock, %d armck, lab %s", #pawns, #rocks, #cks, tostring(lab))
	Spring.GiveOrderToUnit(com, CMD.STOP, {}, 0)
	Spring.SelectUnitArray({})
	Spring.SetCameraTarget(cx + 150, cy, cz + 100, 0)
	local PW, RK, CK = UnitDefNames.armpw.id, UnitDefNames.armrock.id, UnitDefNames.armck.id
	while Spring.GetGameFrame() < 160 do wait(0.5) end
	wait(2.5)

	-- 1 the idle tray: builders only, and its one time hint
	local idleKinds = {}
	for _, c in ipairs(S().cells()) do
		if c.segment == "idle" and c.kind == "idle" then idleKinds[c.udid] = c.count end
	end
	check("idle tray shows the 2 constructors", idleKinds[CK] == 2, tostring(idleKinds[CK]))
	check("idle tray has no fighters", idleKinds[PW] == nil and idleKinds[RK] == nil)
	check("idle tray has the empty lab (BAR's rule)", idleKinds[UnitDefNames.armlab.id] == 1)
	check("idle hint shows", G().hint() == "TouchHintIdle", tostring(G().hint()))
	shot("idle-tray")

	-- tap: the nearest; again: camera; again: the next one
	tap("idle ck", { S().cell("idle", CK) }, 0.5)
	check("hint closes on a touch", G().hint() == nil and Spring.GetConfigInt("TouchHintIdle", 0) == 1)
	local first = selected()[1]
	check("tap idle selects one constructor", #selected() == 1 and contains(cks, first))
	local x0, z0 = camPos()
	tap("idle ck again", { S().cell("idle", CK) }, 0.8)
	check("tap again moves the camera to it", moved(x0, z0) and selected()[1] == first)
	tap("idle ck next", { S().cell("idle", CK) }, 0.8)
	check("third tap selects the next one", #selected() == 1 and contains(cks, selected()[1]) and selected()[1] ~= first)
	Spring.SelectUnitArray({})
	wait(0.3)
	hold("idle ck hold", { S().cell("idle", CK) })
	check("hold idle selects every idle constructor", sameSet(selected(), cks))
	shot("idle-hold")
	Spring.SelectUnitArray({})
	Spring.SetCameraTarget(cx + 150, cy, cz + 100, 0)
	wait(0.5)

	-- 2 groups and shortcuts, engine control groups
	for _, u in ipairs(pawns) do Spring.SetUnitGroup(u, 1) end
	wait(0.4)
	check("right side: group 1 and the shortcuts", kinds(G().cells()) == "group1,com,all,damaged", kinds(G().cells()))
	tap("group 1", { G().cell("group", 1) }, 0.2)
	check("tap group selects it", sameSet(selected(), pawns))
	check("groups linger after the tap", G().mode() == "groups" and #O().shown() == 0, tostring(G().mode()))
	x0, z0 = camPos()
	tap("group 1 again", { G().cell("group", 1) }, 0.6)
	check("tap again moves the camera to the group", moved(x0, z0))
	wait(0.8)
	check("then the order row takes the right side", G().mode() == nil and #O().shown() > 0, #O().shown())
	Spring.SelectUnitArray({})
	wait(0.3)
	tap("commander", { G().cell("com") }, 0.3)
	check("commander shortcut selects it", #selected() == 1 and selected()[1] == com)
	wait(1)
	Spring.SelectUnitArray({})
	wait(0.3)
	tap("all units", { G().cell("all") }, 0.3)
	check("All units selects every unit that moves", #selected() == #pawns + #rocks + #cks + 1, #selected())
	wait(1)
	Spring.SelectUnitArray({})
	wait(0.3)

	-- 3 drags: a card onto a group, onto +, onto the map; Deselect off
	local mixed = {}
	for _, u in ipairs(pawns) do mixed[#mixed + 1] = u end
	for _, u in ipairs(rocks) do mixed[#mixed + 1] = u end
	Spring.SelectUnitArray(mixed)
	wait(0.5)
	shot("selection")
	local banner
	dragTo("rock card onto group 1", { S().cell("card", RK) }, function() return G().cell("group", 1) end,
		function() banner = G().banner() end)
	check("banner says what letting go does", banner == "Add 4 Rocketeers to group 1"
		or (banner or ""):find("^Add 4 .* to group 1$") ~= nil, banner)
	local g1 = Spring.GetGroupUnits(1) or {}
	check("card onto group 1 adds that type", #g1 == #pawns + #rocks, #g1)
	check("engine group of a rocketeer is 1", Spring.GetUnitGroup(rocks[1]) == 1)
	check("selection unchanged by the drop", sameSet(selected(), mixed))
	shot("drop-on-group")
	wait(1.6)
	dragTo("pawn card onto +", { S().cell("card", PW) }, function() return G().cell("plus") end)
	check("card onto + makes group 2 of pawns", sameSet(Spring.GetGroupUnits(2) or {}, pawns))
	check("one group per unit: pawns left group 1", #(Spring.GetGroupUnits(1) or {}) == #rocks)
	wait(1.6)
	dragTo("pawn card off", { S().cell("card", PW) }, function() return 0.45, 0.6 end)
	check("card onto the map drops that type", sameSet(selected(), rocks))
	Spring.SelectUnitArray(mixed)
	wait(0.5)
	local dx, dy = S().cell("close")
	dragTo("deselect off", { dx, dy }, function() return 0.45, 0.6 end)
	check("Deselect onto the map deselects all", #selected() == 0)
	-- a touch the system cancels (iOS touch cancel) acts on nothing (BAR Mobile 0.26)
	Spring.SelectUnitArray(mixed)
	wait(1.6)
	local g1n = #(Spring.GetGroupUnits(1) or {})
	dragTo("pawn card onto group 1, cancelled", { S().cell("card", PW) }, function() return G().cell("group", 1) end,
		nil, true)
	check("cancelled card drag adds nothing", #(Spring.GetGroupUnits(1) or {}) == g1n
		and sameSet(Spring.GetGroupUnits(2) or {}, pawns), #(Spring.GetGroupUnits(1) or {}))
	check("cancelled card drag keeps the selection", sameSet(selected(), mixed), #selected())
	check("cancelled card drag ends the drag", not G().dragging() and G().banner() == nil, G().banner())
	wait(1.6)
	-- the same through Touch Input, as the app sends it: a move with pressure -1, then the lift
	local cfx, cfy = S().cell("card", PW)
	if cfy then
		Spring.SendCommands(string.format("touchsim dragto %.4f %.4f 0.45 0.6 cancel", cfx, cfy))
		wait(1.4)
		check("cancel through Touch Input: card off the map keeps the selection", sameSet(selected(), mixed),
			#selected())
	else
		noPoint("pawn card for touchsim")
	end
	-- cancelled before the hold time: no hold (a held card selects all of its type)
	Spring.SelectUnitArray({ pawns[1], rocks[1] })
	wait(0.5)
	local hfx, hfy = S().cell("card", PW)
	if hfy then
		down(hfx, hfy)
		wait(0.2)
		kit().pointerCancel("test")
		wait(0.8)
		check("cancel before the hold: no hold", #selected() == 2, #selected())
	else
		noPoint("pawn card for hold")
	end
	Spring.SelectUnitArray({})
	wait(0.3)
	-- hold a card: every one of that type on the map
	Spring.SelectUnitArray({ pawns[1], rocks[1] })
	wait(0.5)
	hold("hold pawn card", { S().cell("card", PW) })
	check("hold a card selects every one of that type", sameSet(selected(), pawns))
	Spring.SelectUnitArray({})
	wait(0.4)

	-- 4 the group panel: group 1 of 6 pawns and 4 rocketeers
	for _, u in ipairs(mixed) do Spring.SetUnitGroup(u, 1) end
	Spring.SelectUnitArray({ cks[1] })
	wait(0.4)
	Spring.SelectUnitArray({})
	wait(1)
	hold("hold group 1", { G().cell("group", 1) }, 0.5)
	local ed = G().editor()
	check("hold opens the group panel", ed ~= nil and ed.gid == 1)
	check("hold does not overwrite the group", #(Spring.GetGroupUnits(1) or {}) == #mixed)
	local types = {}
	for _, c in ipairs(G().editorCells()) do
		if c.kind == "etype" then types[c.udid] = c.count end
	end
	check("one card per type with its count", types[PW] == 6 and types[RK] == 4)
	shot("group-panel")
	tap("rock type", { G().editorCell("etype", RK) }, 0.4)
	check("tap a type selects those", sameSet(selected(), rocks))
	check("panel stays open with a selection", G().editor() ~= nil and #O().shown() == 0)
	hold("pawn type", { G().editorCell("etype", PW) }, 0.4)
	check("hold a type opens the slider at all", G().editor().type == PW and G().editor().n == 6)
	slide(6, 3)
	check("slider sets 3", G().editor().n == 3, G().editor().n)
	shot("type-slider")
	tap("select 3", { G().editorCell("select") }, 0.4)
	check("Select N selects 3 pawns", #selected() == 3 and contains(pawns, selected()[1]))
	hold("pawn type again", { G().editorCell("etype", PW) }, 0.4)
	slide(6, 4, true)
	check("cancelled slide puts the slider back", G().editor().n == 6, G().editor().n)
	slide(6, 2)
	tap("take out 2", { G().editorCell("out") }, 0.5)
	check("Take out N leaves 8 in group 1", #(Spring.GetGroupUnits(1) or {}) == 8)
	dragTo("rock type off", { G().editorCell("etype", RK) }, function() return 0.4, 0.62 end,
		function() banner = G().banner() end)
	check("drag a type off takes it out of the group", #(Spring.GetGroupUnits(1) or {}) == 4, #(Spring.GetGroupUnits(1) or {}))
	check("its banner is red and says so", (banner or ""):find("^Take 4 .* out of group 1$") ~= nil, banner)
	Spring.SelectUnitArray({})
	wait(0.3)
	mapTap(0.42, 0.62)
	check("a tap on the map closes the panel", G().editor() == nil)
	hold("hold group 1 again", { G().cell("group", 1) }, 0.3)
	tap("same group", { G().cell("group", 1) }, 0.3)
	check("a tap on the open group closes it", G().editor() == nil)
	hold("group 1 for a cancelled drag", { G().cell("group", 1) }, 0.4)
	dragTo("pawn type off, cancelled", { G().editorCell("etype", PW) }, function() return 0.4, 0.62 end, nil, true)
	check("cancelled type drag takes nothing out", #(Spring.GetGroupUnits(1) or {}) == 4,
		#(Spring.GetGroupUnits(1) or {}))
	check("and leaves the panel open", G().editor() ~= nil)
	tap("same group, to close", { G().cell("group", 1) }, 0.3)

	-- 5 Menu, Gestures
	if WG.mobileHud and WG.mobileHud.setMenuPage then
		WG.mobileHud.openMenu()
		WG.mobileHud.setMenuPage("gestures")
		wait(0.5)
		check("Menu has a Gestures page", WG.mobileHud.menuPage() == "gestures")
		shot("menu-gestures")
		WG.mobileHud.closeMenu()
		wait(0.3)
	end

	-- 6 facts: a factory's group and its new units (engine Factory.cpp FinishBuild)
	if lab then
		Spring.SetUnitGroup(lab, 5)
		Spring.SendCommands("cheat 1")
		Spring.GiveOrderToUnit(lab, -PW, {}, 0)
		local before = {}
		for _, u in ipairs(Spring.GetTeamUnitsByDefs(Spring.GetMyTeamID(), PW) or {}) do before[u] = true end
		local newU
		for _ = 1, 60 do
			wait(0.5)
			for _, u in ipairs(Spring.GetTeamUnitsByDefs(Spring.GetMyTeamID(), PW) or {}) do
				if not before[u] and not Spring.GetUnitIsBeingBuilt(u) then newU = u end
			end
			if newU then break end
		end
		Spring.SendCommands("cheat 0")
		log("fact: a unit from the lab in group 5 has group %s (AutoAddBuiltUnitsToFactoryGroup %d)",
			tostring(newU and Spring.GetUnitGroup(newU)), Spring.GetConfigInt("AutoAddBuiltUnitsToFactoryGroup", 0))
	end

	log("done: %d pass, %d fail", pass, fail)
	wait(1)
	Spring.SendCommands("quitforce")
end

function widget:Initialize()
	t0 = Spring.GetTimer()
	co = coroutine.create(run)
	log("loaded%s", film and ", filming" or "")
end

function widget:Update()
	if film and now() >= nextFrame and co then
		nextFrame = now() + 0.2
		Spring.SendCommands("screenshot jpg")
	end
	if not co or now() < waitUntil then
		return
	end
	if Spring.GetGameFrame() < 1 then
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

-- a gold circle under each finger: the test's own pointer and /touchsim's fingers
local function circle(x, y, r, fill, a)
	gl.Color(1, 0.84, 0, fill * a)
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		gl.Vertex(x, y)
		for i = 0, 32 do
			local t = i / 32 * 2 * math.pi
			gl.Vertex(x + r * math.cos(t), y + r * math.sin(t))
		end
	end)
	gl.Color(1, 0.92, 0.3, 0.95 * a)
	gl.LineWidth(3)
	gl.BeginEnd(GL.LINE_LOOP, function()
		for i = 0, 31 do
			local t = i / 32 * 2 * math.pi
			gl.Vertex(x + r * math.cos(t), y + r * math.sin(t))
		end
	end)
	gl.LineWidth(1)
end

function widget:DrawScreen()
	local r = 18 * (kit() and kit().ppp() or 3)
	local t = now()
	for id, m in pairs(marks) do
		local a = m.up and math.max(0, 1 - (t - m.up) / 0.3) or 1
		if a <= 0 then
			marks[id] = nil
		else
			circle(m.x, m.y, r, 0.42, a)
		end
	end
	local g = WG.touchGestures
	for _, f in pairs(g and g.fingers and g.fingers() or {}) do
		circle(f.x, f.y, r, 0.42, 1)
	end
	gl.Color(1, 1, 1, 1)
end
