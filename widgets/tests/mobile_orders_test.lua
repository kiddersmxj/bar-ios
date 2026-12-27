-- Live test of Mobile Orders and Mobile Selection (not shipped). A user widget: copy it
-- to <write dir>/LuaUI/Widgets/ and start a BAR Mobile skirmish (one human player,
-- Armada) at the phone's view. It gives units with cheats, plays touches through
-- /touchsim (and the UI kit's pointer for a long hold), checks the result through
-- the Lua API, takes screenshots, logs [orderstest] PASS or FAIL lines and quits.
-- Docs: docs/mobile-ui-design.md, docs/touch-controls.md (Testing).

function widget:GetInfo()
	return { name = "Mobile Orders Test", desc = "", author = "test", layer = 0, enabled = true }
end

local t0, co
local waitUntil = 0
local pass, fail = 0, 0
local unitCmds = {} -- unitID -> list of cmdIDs given since the last reset

local function now()
	return Spring.DiffTimers(Spring.GetTimer(), t0)
end

local function log(fmt, ...)
	Spring.Echo("[orderstest] " .. string.format(fmt, ...))
end

local function check(name, ok, detail)
	if ok then pass = pass + 1 else fail = fail + 1 end
	log("%s %s%s", ok and "PASS" or "FAIL", name, detail and (": " .. detail) or "")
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

local function sim(name, secs, fx, fy)
	if not fy then
		log("FAIL no point for %s", name)
		fail = fail + 1
		return
	end
	Spring.SendCommands(string.format("touchsim %s %.4f %.4f", name, fx, fy))
	wait(secs or 0.8)
	-- a frame stall can outlast the wait: check only once the finger has lifted (0.30)
	local g = WG.touchGestures
	local deadline = now() + 5
	while g and g.simPending and g.simPending() > 0 and now() < deadline do
		wait(0.05)
	end
end

local function orders()
	return WG.mobileOrders
end

local function groups()
	return WG.mobileGroups
end

-- a finger through the UI kit, from one point to another (a card onto a group): the
-- target is read once the drag has started, when the groups and + are showing
local function dragTo(name, pt, target)
	local fx, fy = pt[1], pt[2]
	if not fy then
		log("FAIL no point for %s", name)
		fail = fail + 1
		return
	end
	local kit = WG.barMobileUI
	local vsx, vsy = Spring.GetViewGeometry()
	kit.pointerDown(fx * vsx, fy * vsy, "test")
	wait(0.05)
	kit.pointerMove(fx * vsx, (fy + 0.04) * vsy, "test")
	wait(0.1)
	local tx, ty = target()
	if not ty then
		log("FAIL no drop target for %s", name)
		fail = fail + 1
		kit.pointerUp(fx * vsx, fy * vsy, "test")
		return
	end
	for i = 1, 10 do
		kit.pointerMove((fx + (tx - fx) * i / 10) * vsx, (fy + (ty - fy) * i / 10) * vsy, "test")
		wait(0.04)
	end
	kit.pointerUp(tx * vsx, ty * vsy, "test")
	wait(0.4)
end

local function strip()
	return WG.mobileSelection
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams)
	local l = unitCmds[unitID] or {}
	l[#l + 1] = { id = cmdID, n = #cmdParams }
	unitCmds[unitID] = l
end

local function gotCmd(u, id, nParams)
	for _, c in ipairs(unitCmds[u] or {}) do
		if c.id == id and (not nParams or c.n == nParams) then
			return true
		end
	end
	return false
end

local function countCmds(u, id)
	local n = 0
	for _, c in ipairs(Spring.GetUnitCommands(u, -1) or {}) do
		if c.id == id then
			n = n + 1
		end
	end
	return n
end

local function queued(fac, udid)
	local n = 0
	for _, e in ipairs(Spring.GetFullBuildQueue(fac) or {}) do
		n = n + (e[udid] or 0)
	end
	return n
end

local function sameSet(a, b)
	if #a ~= #b then
		return false
	end
	local s = {}
	for _, u in ipairs(a) do s[u] = true end
	for _, u in ipairs(b) do
		if not s[u] then return false end
	end
	return true
end

local function list(t)
	local out = {}
	for _, v in ipairs(t or {}) do out[#out + 1] = tostring(v) end
	return table.concat(out, " ")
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
	wait(3)
	local cx, cy, cz = Spring.GetUnitPosition(com)
	Spring.SetCameraTarget(cx + 150, cy, cz + 150, 0)
	Spring.SendCommands("cheat 1")
	wait(0.3)
	Spring.SendCommands(string.format("give 6 armpw @%d,%d,%d", cx + 250, cy, cz - 80))
	Spring.SendCommands(string.format("give 2 armck @%d,%d,%d", cx - 150, cy, cz + 250))
	Spring.SendCommands(string.format("give 1 armlab @%d,%d,%d", cx + 380, cy, cz + 320))
	Spring.SendCommands("cheat 0")
	wait(3)
	local pawns, cks, lab = {}, {}, nil
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
		local name = UnitDefs[Spring.GetUnitDefID(u)].name
		if name == "armpw" then pawns[#pawns + 1] = u
		elseif name == "armck" then cks[#cks + 1] = u
		elseif name == "armlab" then lab = u end
	end
	log("gave %d armpw, %d armck, lab %s; kit %s gestures %s", #pawns, #cks, tostring(lab),
		tostring(WG.barMobileUI ~= nil), tostring(WG.touchGestures ~= nil))
	for _, u in ipairs(pawns) do Spring.SetUnitGroup(u, 1) end
	for _, u in ipairs(cks) do Spring.SetUnitGroup(u, 2) end
	Spring.SelectUnitArray({})
	-- the camera over the pawns, close enough that a drawn line stays on the map
	local px, pz = 0, 0
	for _, u in ipairs(pawns) do
		local x, _, z = Spring.GetUnitPosition(u)
		px, pz = px + x / #pawns, pz + z / #pawns
	end
	Spring.SetCameraTarget(px + 150, Spring.GetGroundHeight(px, pz), pz - 100, 0)
	wait(0.5)
	local vsx0, vsy0 = Spring.GetViewGeometry()
	local psx, psy = Spring.WorldToScreenCoords(px, Spring.GetGroundHeight(px, pz), pz)
	local pfx, pfy = psx / vsx0, psy / vsy0
	log("pawns on screen at %.2f %.2f", pfx, pfy)

	-- 1 nothing selected: groups 1, 2 and the shortcuts on the right (0.25)
	local cells = groups() and groups().cells() or {}
	local kinds = {}
	for _, c in ipairs(cells) do kinds[#kinds + 1] = c.kind .. (c.gid or "") end
	check("groups and shortcuts with nothing selected", table.concat(kinds, ",") == "group1,group2,com,all,damaged", table.concat(kinds, ","))
	check("no column with nothing selected", #orders().shown() == 0)
	shot("none")

	-- 2 a group chip selects its units
	sim("tap", nil, groups().cell("group", 1))
	check("group 1 chip selects the pawns", sameSet(Spring.GetSelectedUnits(), pawns))
	wait(0.6) -- the groups stay 0.9 s after the tap, then the order row

	-- 3 the army column
	check("army column", list(orders().shown()) == "queue Fight Move Attack stop more", list(orders().shown()))
	check("Queue starts red for army", WG.mobileQueue.on() == false)

	-- 4 Fight armed, then a drawn line: every pawn gets Fight, one shot disarms
	sim("tap", nil, orders().button("Fight"))
	check("Fight armed", orders().armed() == CMD.FIGHT)
	local b = WG.barMobileUI.currentBanner and WG.barMobileUI.currentBanner()
	check("banner names Fight", b and b[1] and b[1][1] == "Fight", b and b[1] and b[1][1])
	unitCmds = {}
	Spring.SendCommands(string.format("touchsim draw %.3f %.3f", pfx + 0.08, pfy - 0.05))
	wait(0.25)
	shot("fight-line")
	wait(0.6)
	local n = 0
	for _, u in ipairs(pawns) do if gotCmd(u, CMD.FIGHT) then n = n + 1 end end
	check("line gives Fight to all 6", n == #pawns, n .. " of " .. #pawns)
	local tx = {}
	local distinct = 0
	for _, u in ipairs(pawns) do
		local c = (Spring.GetUnitCommands(u, 1) or {})[1]
		if c and c.params[1] then
			local k = math.floor(c.params[1]) .. ":" .. math.floor(c.params[3])
			log("unit %d first cmd %d at %s", u, c.id, k)
			if not tx[k] then distinct = distinct + 1 end
			tx[k] = true
		end
	end
	check("formation: 6 distinct points", distinct == #pawns, tostring(distinct))
	check("one shot: Fight disarmed after the line", orders().armed() == nil)
	shot("fight-after")

	-- 5 Attack held: locked; a circle gives area attack and it stays armed
	sim("long", 1.0, orders().button("Attack"))
	check("held Attack is armed and locked", orders().armed() == CMD.ATTACK and orders().locked())
	unitCmds = {}
	Spring.SendCommands(string.format("touchsim draw %.3f %.3f", pfx - 0.05, pfy + 0.02))
	wait(0.25)
	shot("attack-circle")
	wait(0.6)
	n = 0
	for _, u in ipairs(pawns) do if gotCmd(u, CMD.ATTACK, 4) then n = n + 1 end end
	check("circle gives area Attack (4 params)", n == #pawns, n .. " of " .. #pawns)
	check("locked Attack still armed after the order", orders().armed() == CMD.ATTACK)
	sim("tap", nil, orders().button("Attack"))
	check("tap on the white button disarms", orders().armed() == nil)

	-- 6 Queue: Move to A replaces, Queue green, Move to B adds
	sim("tap", nil, orders().button("stop"))
	sim("tap", nil, orders().button("Move"))
	sim("tap", nil, pfx + 0.05, pfy)
	sim("tap", nil, orders().button("queue"))
	check("Queue latched green", WG.mobileQueue.on() == true)
	sim("tap", nil, orders().button("Move"))
	sim("tap", nil, pfx + 0.12, pfy)
	check("Move with Queue green adds (2 moves)", countCmds(pawns[1], CMD.MOVE) == 2, tostring(countCmds(pawns[1], CMD.MOVE)))
	shot("queue-green")

	-- 7 More: fire state cycles
	sim("tap", nil, orders().button("more"))
	check("More opens", orders().moreOpen())
	local fs0 = Spring.GetUnitStates(pawns[1]).firestate
	shot("more")
	sim("tap", nil, orders().moreCell(CMD.FIRE_STATE))
	local fs1 = Spring.GetUnitStates(pawns[1]).firestate
	check("fire state cycles from More", fs0 ~= fs1, fs0 .. " to " .. fs1)
	sim("tap", nil, orders().button("more"))

	-- 8 cards: tap keeps a type, hold drops one
	local mixed = {}
	for _, u in ipairs(pawns) do mixed[#mixed + 1] = u end
	for _, u in ipairs(cks) do mixed[#mixed + 1] = u end
	Spring.SelectUnitArray(mixed)
	wait(0.5)
	check("mixed column", list(orders().shown()) == "queue Fight Move Reclaim stop more", list(orders().shown()))
	shot("cards")
	sim("tap", nil, strip().cell("card", UnitDefNames.armck.id))
	check("tap card keeps only constructors", sameSet(Spring.GetSelectedUnits(), cks))
	check("builder column, Queue green", list(orders().shown()) == "queue Reclaim Repair stop more"
		and WG.mobileQueue.on() == true, list(orders().shown()))
	Spring.SelectUnitArray(mixed)
	wait(0.5)
	dragTo("card off", { strip().cell("card", UnitDefNames.armpw.id) }, function() return 0.45, 0.55 end)
	check("drag card onto the map drops the pawns", sameSet(Spring.GetSelectedUnits(), cks))
	Spring.SelectUnitArray(mixed)
	wait(0.5)
	local dx, dy = strip().cell("close")
	dragTo("deselect onto +", { dx, dy }, function() return groups().cell("plus") end)
	check("Deselect dragged onto + stores the selection as group 3", #(Spring.GetGroupUnits(3) or {}) == #mixed,
		tostring(#(Spring.GetGroupUnits(3) or {})))
	wait(1.5)

	-- 9 factory: +1, +5, +20, repeat on, remove, rally
	Spring.SelectUnitArray({ lab })
	wait(0.6)
	check("factory column", list(orders().shown()) == "queue repeat Fight stop more", list(orders().shown()))
	local st = Spring.GetUnitStates(lab)
	check("new factory starts on repeat", st and st["repeat"] == true)
	local ck, pw = UnitDefNames.armck.id, UnitDefNames.armpw.id
	sim("tap", nil, orders().factoryCell(ck))
	check("tap +1", queued(lab, ck) == 1, tostring(queued(lab, ck)))
	sim("long", 1.0, orders().factoryCell(pw))
	check("hold +5", queued(lab, pw) == 5, tostring(queued(lab, pw)))
	local fx, fy = orders().factoryCell(pw)
	local vsx, vsy = Spring.GetViewGeometry()
	WG.barMobileUI.pointerDown(fx * vsx, fy * vsy, "test")
	wait(1.5)
	WG.barMobileUI.pointerUp(fx * vsx, fy * vsy, "test")
	wait(0.3)
	check("hold longer +20", queued(lab, pw) == 25, tostring(queued(lab, pw)))
	-- 0.24: what the lab builds shows BAR's progress sweep and the time left
	wait(2)
	local p, secs = orders().factoryProgress()
	check("factory shows progress and time left", p and p > 0 and secs and secs > 0,
		string.format("progress %s, %s s left", tostring(p), tostring(secs)))
	shot("factory")
	-- 0.24: the More sheet in BAR's words, inside the screen, text fitted, no factory grid
	sim("tap", nil, orders().button("more"))
	do
		local info = orders().moreInfo()
		local vsx2, vsy2 = Spring.GetViewGeometry()
		local raw, off, small, labels = 0, 0, 0, {}
		for _, c in ipairs(info) do
			labels[#labels + 1] = c.label
			if c.label:find("^%l+_%w+$") or c.label:find("^%l+_%d$") then
				raw = raw + 1
			end
			if c.y1 > vsy2 - 27 * vsy2 / 393 or c.x0 < 0 then
				off = off + 1
			end
			-- 9 pt from BAR Mobile 0.29 (7 before)
			if c.size < 8.95 then
				small = small + 1
			end
		end
		log("factory More: %s", table.concat(labels, " | "))
		for _, c in ipairs(info) do
			log("label %s %.1f pt %s line(s)", c.label, c.size, tostring(c.lines))
		end
		check("factory More uses BAR's names", #info > 0 and raw == 0, raw .. " raw names")
		check("factory More fits the screen and its cells", off == 0 and small == 0, off .. " off screen, " .. small .. " too small")
		check("factory grid hidden while More is open", orders().factoryCell(pw) == nil)
		shot("factory-more")
	end
	sim("tap", nil, orders().button("more"))
	sim("tap", nil, strip().cell("queued", pw))
	check("tap a queue cell removes one", queued(lab, pw) == 24, tostring(queued(lab, pw)))
	sim("long", 1.0, strip().cell("queued", ck))
	check("hold a queue cell removes all", queued(lab, ck) == 0, tostring(queued(lab, ck)))
	unitCmds = {}
	sim("tap", nil, pfx + 0.1, pfy + 0.15)
	check("tap ground with the factory: rally (move)", gotCmd(lab, CMD.MOVE), list((function()
		local o = {}
		for _, c in ipairs(unitCmds[lab] or {}) do o[#o + 1] = c.id end
		return o
	end)()))
	shot("factory-rally")

	-- 10 (0.29) labels at 9 pt or more; the player list clear of the order row and closed
	-- by a map tap; a formation line started past the map edge clamped onto it
	local function selState(when)
		local spec, full = Spring.GetSpectatingState()
		local alive = 0
		for _, u in ipairs(pawns) do
			if Spring.ValidUnitID(u) and Spring.GetUnitTeam(u) == Spring.GetMyTeamID() then alive = alive + 1 end
		end
		local gr, nf = groups(), 0
		for _ in pairs(WG.touchGestures.fingers and WG.touchGestures.fingers() or {}) do nf = nf + 1 end
		log("state %s: %d selected, spec %s %s, my team %d, own pawns %d, lab %s team %s, active %s, "
			.. "groups %s busy %s, gestures %s, %d finger(s) down", when,
			#Spring.GetSelectedUnits(), tostring(spec), tostring(full), Spring.GetMyTeamID(), alive,
			tostring(Spring.ValidUnitID(lab)), tostring(Spring.GetUnitTeam(lab)), tostring(Spring.GetActiveCommand()),
			tostring(gr and gr.mode()), tostring(gr and gr.rightBusy()), tostring(WG.touchGestures.state()), nf)
	end
	selState("after rally")
	Spring.SelectUnitArray(pawns)
	wait(1.2)
	selState("pawns selected")
	local small = {}
	local okInfo = orders().columnInfo ~= nil
	for _, c in ipairs(okInfo and orders().columnInfo() or {}) do
		log("label %s %.1f pt %d line(s)", c.label, c.size, c.lines)
		if c.size < 8.95 then small[#small + 1] = c.label end
	end
	sim("tap", nil, orders().button("more"))
	for _, c in ipairs(orders().moreInfo()) do
		log("label %s %.1f pt %s line(s)", c.label, c.size, tostring(c.lines))
		if c.size < 8.95 then small[#small + 1] = c.label end
	end
	check("order row and More labels 9 pt or more", okInfo and #small == 0, table.concat(small, ", "))
	shot("ui029-more")
	sim("tap", nil, orders().button("more"))

	local hudApi = WG.mobileHud
	hudApi.setPlayers(true)
	wait(1.5)
	local pl = WG.advplayerlist_api and WG.advplayerlist_api.GetPosition()
	local row = WG.barMobileUI.getRect("orders.column")
	log("player list %s, order row %s", pl and string.format("%d %d %d %d", pl[2], pl[3], pl[4], pl[1]) or "none",
		row and string.format("%d %d %d %d", row[1], row[2], row[3], row[4]) or "none")
	check("player list clear of the order row", pl and row and (pl[3] >= row[4] or pl[2] >= row[3] or pl[4] <= row[1]) and true or false)
	shot("ui029-players")
	sim("tap", nil, pfx - 0.25, pfy + 0.1)
	check("a map tap closes the player list", not hudApi.playersOpen())
	hudApi.setPlayers(false)
	wait(0.5)

	-- the camera over the west edge of the map; the line from 250 elmos past it to 300 in
	local ez = math.max(400, math.min(Game.mapSizeZ - 400, pz))
	Spring.SetCameraTarget(150, Spring.GetGroundHeight(150, ez), ez, 0)
	wait(0.6)
	local vsx3, vsy3 = Spring.GetViewGeometry()
	local ax, ay = Spring.WorldToScreenCoords(-250, 0, ez - 150)
	local bx, by = Spring.WorldToScreenCoords(300, Spring.GetGroundHeight(300, ez + 150), ez + 150)
	log("edge line from %.2f %.2f to %.2f %.2f", ax / vsx3, ay / vsy3, bx / vsx3, by / vsy3)
	Spring.SelectUnitArray(pawns)
	wait(1.2)
	sim("tap", nil, orders().button("Move"))
	unitCmds = {}
	for _, u in ipairs(pawns) do Spring.GiveOrderToUnit(u, CMD.STOP, {}, 0) end
	wait(0.3)
	Spring.SendCommands(string.format("touchsim dragto %.4f %.4f %.4f %.4f", ax / vsx3, ay / vsy3, bx / vsx3, by / vsy3))
	wait(1.5)
	local moved, inside = 0, 0
	for _, u in ipairs(pawns) do
		local c = (Spring.GetUnitCommands(u, 1) or {})[1]
		if c and c.id == CMD.MOVE then
			moved = moved + 1
			if c.params[1] >= 0 and c.params[1] <= Game.mapSizeX and c.params[3] >= 0 and c.params[3] <= Game.mapSizeZ then
				inside = inside + 1
			end
			log("unit %d move to %d %d", u, math.floor(c.params[1]), math.floor(c.params[3]))
		end
	end
	check("a line started past the map edge moves every pawn, onto the map", moved == #pawns and inside == #pawns,
		moved .. " moved, " .. inside .. " inside")
	shot("ui029-edge-line")

	-- 11 (0.30) a /touchsim sent while the one before is still down waits for its lift.
	-- Until 0.30 it replaced it: the held map finger never lifted, and the next map
	-- touch's lift tapped where that one had landed (touch-controls.md, Orders flake)
	local g = WG.touchGestures
	local mx, my = orders().button("more")
	if mx then
		Spring.SendCommands("touchsim long 0.40 0.60")
		wait(0.25)
		Spring.SendCommands(string.format("touchsim tap %.4f %.4f", mx, my))
		wait(1.5)
		local nf = 0
		for _ in pairs(g.fingers and g.fingers() or {}) do nf = nf + 1 end
		check("a touch sent mid hold waits for the lift: More opens, no finger left down",
			orders().moreOpen() and g.state() == "idle" and nf == 0,
			string.format("More %s, gestures %s, %d finger(s) down", tostring(orders().moreOpen()), tostring(g.state()), nf))
		if orders().moreOpen() then
			sim("tap", nil, orders().button("more"))
		end
	else
		log("FAIL no point for the back to back touches")
		fail = fail + 1
	end

	Spring.SelectUnitArray({})
	wait(0.5)
	shot("groups")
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
