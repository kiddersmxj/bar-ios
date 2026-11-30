-- BAR Mobile build side: BAR's grid menu for a phone (docs/mobile-ui-design.md, v2).
--
-- With a mobile builder selected, BAR's 3 x 4 build grid sits bottom right, left of the
-- command column, over a row of BAR's four category tabs (Economy, Combat, Utility,
-- Production, with the grid menu's own group icons). Cells keep BAR's grid positions
-- (luaui/configs/gridmenu_config), unit pictures, radar and group icons and prices.
--
--   tap a cell         arm that building; the grid folds into the placing strip
--   tap the open tab   fold the grid to its tabs; tap any tab to open it again
--   double tap the extractor   area extractor (as a second click does in BAR)
--   tap the armed cell in the strip   stop placing, the grid comes back
--
-- With a building armed, one finger moves a ghost that sits 44 pt above it, snapped to
-- the build grid, extractors to the nearest free metal spot, green where it can go, red
-- where it cannot. Lifting parks the ghost; tapping it, or Place, queues it. Held still
-- for 0.3 s then dragged, the finger lays a row (Row lit) or a filled block (Grid lit),
-- queued on lift. The building stays armed for the next one.
--
-- Orders take their queue options from WG.mobileQueue (the Queue button, mobile_orders);
-- without it they add to the queue, as builders do by default. Map input comes from
-- WG.touchGestures when it is there (arm with a ghost or circle spec); otherwise from
-- WG.mobileBuild.touch(phase, x, y), which tests call directly, and from mouse input.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Build",
		desc = "BAR's build grid for phones: category tabs, a ghost above the finger, rows, blocks, area extractors",
		author = "kiddersmxj",
		date = "2026-11-30",
		license = "GNU GPL, v2 or later",
		layer = -1999997,
		enabled = true,
		-- BAR's desktop build menu: this widget is its phone form. A factory's grid is
		-- mobile_orders'. BAR turns it back on if this widget is switched off.
		replaces = { "Grid menu" },
	}
end

local ui = VFS.Include(LUAUI_DIRNAME .. "Include/bar_mobile_ui.lua")

local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetUnitDefID = Spring.GetUnitDefID
local spGetActiveCmdDescs = Spring.GetActiveCmdDescs
local spGetUnitCommands = Spring.GetUnitCommands
local spGiveOrderToUnitArray = Spring.GiveOrderToUnitArray
local spTraceScreenRay = Spring.TraceScreenRay
local spPos2BuildPos = Spring.Pos2BuildPos
local spTestBuildOrder = Spring.TestBuildOrder
local spGetGroundHeight = Spring.GetGroundHeight
local spGetBuildFacing = Spring.GetBuildFacing
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spGetMyTeamID = Spring.GetMyTeamID
local spGetTimer = Spring.GetTimer
local spDiffTimers = Spring.DiffTimers

local PAD = 4 -- points, inside the panel
local HOLD_TIME = 0.30 -- s still before a drag lays a row
local HOLD_SLOP = 6 -- pt a finger may wander and still be still
local DOUBLE_TAP = 0.35 -- s for the extractor's second tap
local NEAR_GHOST = 26 -- pt: a tap this close to the parked ghost queues it
local SPOT_SNAP = 220 -- elmos: an extractor ghost snaps to a free spot this near
local MAX_ROW, MAX_BLOCK = 30, 64

local GREEN = { 0.3, 0.9, 0.3 }
local RED = { 1, 0.27, 0.22 }
local GROUPS = "LuaUI/Images/groupicons/"
local TAB_ICONS = { GROUPS .. "energy.png", GROUPS .. "weapon.png", GROUPS .. "util.png", GROUPS .. "builder.png" }

local CATEGORIES = {
	BAR.I18N("ui.buildMenu.category_econ"),
	BAR.I18N("ui.buildMenu.category_combat"),
	BAR.I18N("ui.buildMenu.category_utility"),
	BAR.I18N("ui.buildMenu.category_production"),
}

local okGrid, gridConfig = pcall(require, "luaui/configs/gridmenu_config")
if not okGrid then
	gridConfig = nil
end

local timer0 = spGetTimer()
local function now()
	return spDiffTimers(spGetTimer(), timer0)
end

--------------------------------------------------------------------------------
-- unit facts, once

local isBuilder, isExtractor, iconFile, nameOf = {}, {}, {}, {}
local iconTypes = VFS.Include("gamedata/icontypes.lua") or {}
for udid, ud in pairs(UnitDefs) do
	if ud.isBuilder and not ud.isFactory and ud.canMove and ud.buildOptions and #ud.buildOptions > 0 then
		isBuilder[udid] = true
	end
	if (ud.extractsMetal or 0) > 0 then
		isExtractor[udid] = true
	end
	local it = iconTypes[ud.iconType]
	if it and it.bitmap then
		iconFile[udid] = it.bitmap -- the radar icon, as BAR's grid menu shows it bottom left
	end
	nameOf[udid] = ud.translatedHumanName or ud.humanName or ud.name
end

local mapHasWater = (select(1, Spring.GetGroundExtremes()) or 0) < 0

local function formatPrice(p)
	p = math.floor(p + 0.5)
	if p >= 1000 then
		return string.format("%s %03d", formatPrice(math.floor(p / 1000)), p % 1000)
	end
	return tostring(p)
end

--------------------------------------------------------------------------------
-- state

local vsx, vsy = Spring.GetViewGeometry()
local ppp = 1

local builders = {} -- selected mobile builders
local builderDefID -- the grid's builder type (BAR's active builder: the first selected)
local tab = 1
local lastTab = {} -- per builder type
local folded = false
local cells = {} -- index 1..12 -> unitDefID
local enabled = {} -- unitDefID -> buildable now
local queued = {} -- unitDefID -> count in the selected builders' queues
local queuedRects = {} -- footprints of the buildings in those queues

local armedDefID, areaMex, armedAt = nil, false, 0
local mode = "row" -- "row", "grid" or nil: what a hold then drag lays
local ghost -- { x, y, z, facing, valid, spot }
local touch -- finger in progress (fallback input)
local plan -- { points = {...}, kind } while a row or block is being dragged
local circle -- { x, y, z, r } while an area extractor circle is dragged
local first = false -- next placement goes to the front of the queue (More, "First")
local gestureHandle
local finger -- the gesture layer's touch in progress: { sx, sy, onGhost, moved }

local panel -- { x0, y0, x1, y1 }
local rects = {}
local pressed, pressedT

--------------------------------------------------------------------------------
-- queue options

local function queueOpts()
	local q = WG.mobileQueue
	if q and q.opts then
		return q.opts() or {}
	end
	return { "shift" }
end

local function frontOfQueue()
	local q = WG.mobileQueue
	return first or (q and q.first and q.first()) or false
end

local function haptic(kind)
	ui.haptic(kind)
end

local function sound(kind)
	ui.sound(kind)
end

-- what the gesture layer's finger is drawing now (a held ghost drag carries its start)
local function drawingNow()
	local g = WG.touchGestures
	return g and g.drawing and g.drawing() or nil
end

--------------------------------------------------------------------------------
-- the grid's content

-- Before the game starts there are no units: the grid is the start unit's (BAR's pregame
-- build, gui_pregame_build.lua), and placements go into that widget's queue, which BAR
-- hands to the commander at the start.
local function pregameBuild()
	if Spring.GetGameFrame() > 0 or Spring.GetSpectatingState() then
		return nil
	end
	return WG["pregame-build"]
end

local function pregameStartDef()
	local pb = pregameBuild()
	if not pb then
		return nil
	end
	local def = Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "startUnit")
	return def and UnitDefs[def] and def or nil
end

local function refreshEnabled()
	enabled = {}
	local start = pregameStartDef()
	if start and builderDefID == start then
		for _, b in ipairs(UnitDefs[start].buildOptions or {}) do
			enabled[b] = true
		end
	end
	for _, d in ipairs(spGetActiveCmdDescs() or {}) do
		if d.id < 0 and not d.disabled then
			enabled[-d.id] = true
		end
	end
	-- BAR's build blocks (api_build_blocking, read as its grid menu reads them): wind on
	-- a map with no wind, for one. The engine allows the order and the game drops it, so
	-- an undimmed cell would preview green and queue nothing.
	local team = Spring.GetMyTeamID()
	for udid in pairs(enabled) do
		local ud = UnitDefs[udid]
		if ud and (ud.minWaterDepth or 0) > 0 and not mapHasWater then
			enabled[udid] = nil -- water buildings dimmed on land, as BAR's grid shows them
		elseif Spring.GetTeamRulesParam(team, "unitdef_blocked_" .. udid)
			or (builderDefID and Spring.GetTeamRulesParam(team, "builder_blocked_" .. builderDefID .. "_" .. udid)) then
			enabled[udid] = nil
		end
	end
end

local function refreshQueued()
	queued, queuedRects = {}, {}
	local pb = pregameBuild()
	if pb and #builders == 0 then
		for _, q in ipairs(pb.getBuildQueue() or {}) do
			if q[1] and q[1] > 0 then
				queued[q[1]] = (queued[q[1]] or 0) + 1
			end
		end
		return
	end
	for i = 1, math.min(#builders, 12) do
		for _, c in ipairs(spGetUnitCommands(builders[i], 60) or {}) do
			if c.id < 0 then
				queued[-c.id] = (queued[-c.id] or 0) + 1
				local p = c.params
				local ud = UnitDefs[-c.id]
				if ud and p and p[3] then
					local hx, hz = ud.xsize * 4, ud.zsize * 4
					if (p[4] or 0) % 2 == 1 then
						hx, hz = hz, hx
					end
					queuedRects[#queuedRects + 1] = { p[1], p[3], hx, hz }
				end
			end
		end
	end
end

local function refreshGrid()
	cells = {}
	if not builderDefID then
		return
	end
	local opts
	if gridConfig then
		opts = gridConfig.getSortedGridForBuilder(builderDefID, UnitDefs[builderDefID].buildOptions, CATEGORIES[tab])
	end
	for i, o in pairs(opts or {}) do
		if i >= 1 and i <= 12 and o and o.id then
			cells[i] = -o.id
		end
	end
	refreshEnabled()
	refreshQueued()
end

local function buildersFor(udid)
	local out = {}
	for _, uid in ipairs(builders) do
		local ud = UnitDefs[spGetUnitDefID(uid) or -1]
		if ud then
			for _, b in ipairs(ud.buildOptions) do
				if b == udid then
					out[#out + 1] = uid
					break
				end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- world positions: grid snapping, metal spots, validity

local function facing()
	return spGetBuildFacing() or 0
end

local function footprint(udid, f)
	local ud = UnitDefs[udid]
	local sx, sz = ud.xsize * 8, ud.zsize * 8
	if f % 2 == 1 then
		sx, sz = sz, sx
	end
	return sx, sz
end

local function spots()
	local f = WG.resource_spot_finder
	if f and f.metalSpotsList and not f.isMetalMap and #f.metalSpotsList > 0 then
		return f.metalSpotsList
	end
end

-- a building already in the builders' queues under this footprint: placing there would
-- cancel it (the engine treats a placement on a queued building as removing it)
local function overQueued(udid, p)
	local sx, sz = footprint(udid, p.facing)
	local hx, hz = sx / 2, sz / 2
	for _, r in ipairs(queuedRects) do
		if math.abs(r[1] - p.x) < r[3] + hx and math.abs(r[2] - p.z) < r[4] + hz then
			return true
		end
	end
	return false
end

-- a build position for udid near world x, z: { x, y, z, facing, valid, spot }
local function snapRaw(udid, wx, wz)
	local f = facing()
	if isExtractor[udid] then
		local list, b = spots(), WG.resource_spot_builder
		if list and b then
			local spot = b.FindNearestValidSpotForExtractor(wx, wz, list, udid, true)
			if spot and (spot.x - wx) ^ 2 + (spot.z - wz) ^ 2 < SPOT_SNAP * SPOT_SNAP then
				local cmd = b.PreviewExtractorCommand({ wx, spGetGroundHeight(wx, wz), wz }, udid, spot)
				if cmd then
					local valid = spTestBuildOrder(udid, cmd[2], cmd[3], cmd[4], cmd[5]) ~= 0
					return { x = cmd[2], y = cmd[3], z = cmd[4], facing = cmd[5], valid = valid, spot = spot }
				end
			end
			-- no free spot near: shown, but red, as BAR's own ghost is off a spot
			local bx, by, bz = spPos2BuildPos(udid, wx, spGetGroundHeight(wx, wz), wz, f)
			return { x = bx, y = by, z = bz, facing = f, valid = false }
		end
	end
	local bx, by, bz = spPos2BuildPos(udid, wx, spGetGroundHeight(wx, wz), wz, f)
	return { x = bx, y = by, z = bz, facing = f, valid = spTestBuildOrder(udid, bx, by, bz, f) ~= 0 }
end

local function snap(udid, wx, wz)
	local p = snapRaw(udid, wx, wz)
	if p.valid and overQueued(udid, p) then
		p.valid = false
	end
	return p
end

-- a row (one footprint apart along the longer axis) or a filled block from a to b
local function planPoints(udid, kind, x0, z0, x1, z1)
	local f = facing()
	local sx, sz = footprint(udid, f)
	local dx, dz = x1 - x0, z1 - z0
	local pts, seen = {}, {}
	local function add(px, pz)
		local p = snap(udid, px, pz)
		local key = math.floor(p.x) .. ":" .. math.floor(p.z)
		if not seen[key] then
			seen[key] = true
			pts[#pts + 1] = p
		end
	end
	if kind == "grid" then
		local nx = math.min(math.floor(math.abs(dx) / sx + 0.5), 7)
		local nz = math.min(math.floor(math.abs(dz) / sz + 0.5), 7)
		local stepX = dx >= 0 and sx or -sx
		local stepZ = dz >= 0 and sz or -sz
		for j = 0, nz do
			for i = 0, nx do
				if #pts < MAX_BLOCK then
					add(x0 + i * stepX, z0 + j * stepZ)
				end
			end
		end
	else
		local n
		if math.abs(dx) / sx >= math.abs(dz) / sz then
			n = math.floor(math.abs(dx) / sx + 0.5)
		else
			n = math.floor(math.abs(dz) / sz + 0.5)
		end
		n = math.min(n, MAX_ROW - 1)
		for i = 0, n do
			local t = n > 0 and i / n or 0
			add(x0 + dx * t, z0 + dz * t)
		end
	end
	return pts
end

local function ghostOffset()
	return Spring.GetConfigFloat("TouchGhostOffset", 44) * ppp
end

local function ghostScreen()
	if not ghost then
		return
	end
	local sx, sy = spWorldToScreenCoords(ghost.x, ghost.y, ghost.z)
	return sx, sy
end

-- the gesture layer reports the ghost point, 44 pt above the finger: a touch is on the
-- parked ghost when the finger under that point, or the point itself, is on it
local function nearGhost(sx, sy)
	local gx, gy = ghostScreen()
	if not gx then
		return false
	end
	local near = NEAR_GHOST * ppp
	return math.abs(sx - gx) <= near and (math.abs(sy - ghostOffset() - gy) <= near or math.abs(sy - gy) <= near)
end

--------------------------------------------------------------------------------
-- orders

-- queue the valid ones of pts with the armed builders; returns how many were queued
local function pregameOrder(pb, udid, pts)
	-- always added (no selection, so no Queue button yet); First puts it in front
	local q = pb.getBuildQueue() or {}
	local n = 0
	for _, p in ipairs(pts) do
		if p.valid then
			n = n + 1
			local item = { udid, p.x, p.y, p.z, p.facing or 0 }
			if frontOfQueue() then
				table.insert(q, n, item)
			else
				q[#q + 1] = item
			end
		end
	end
	pb.setBuildQueue(q)
	if pb.forceRefresh then
		pb.forceRefresh()
	end
	return n
end

local function order(udid, pts)
	local pb = pregameBuild()
	if pb and #builders == 0 then
		local n = pregameOrder(pb, udid, pts)
		if n > 0 then
			sound("add")
			haptic("success")
			first = false
			if WG.mobileQueue and WG.mobileQueue.clearFirst then
				WG.mobileQueue.clearFirst()
			end
			refreshQueued()
		else
			haptic("error")
		end
		return n
	end
	local units = buildersFor(udid)
	if #units == 0 then
		return 0
	end
	local base = queueOpts()
	local front = frontOfQueue()
	local n = 0
	for _, p in ipairs(pts) do
		if p.valid then
			n = n + 1
			if front then
				spGiveOrderToUnitArray(units, CMD.INSERT, { n - 1, -udid, 0, p.x, p.y, p.z, p.facing }, { "alt" })
			else
				spGiveOrderToUnitArray(units, -udid, { p.x, p.y, p.z, p.facing }, n == 1 and base or { "shift" })
			end
		end
	end
	if n > 0 then
		sound("add")
		haptic("success")
		if first then
			first = false
		elseif WG.mobileQueue and WG.mobileQueue.clearFirst then
			WG.mobileQueue.clearFirst() -- "First" is for one placement, as for one order
		end
		refreshQueued()
	else
		haptic("error")
	end
	return n
end

local function areaExtractors(cx, cz, r)
	local list, b = spots(), WG.resource_spot_builder
	if not (list and b and armedDefID) or r <= 0 then
		return 0
	end
	local shift = false
	for _, o in ipairs(queueOpts()) do
		if o == "shift" then
			shift = true
		end
	end
	local inside = {}
	for _, s in ipairs(list) do
		if (s.x - cx) ^ 2 + (s.z - cz) ^ 2 < r * r
			and not (shift and b.SpotHasExtractorQueued(s)) then
			inside[#inside + 1] = s
		end
	end
	-- nearest neighbour from the builders, as BAR's Area Mex orders them
	local units = buildersFor(armedDefID)
	if #units == 0 then
		return 0
	end
	local bx, bz, nb = 0, 0, 0
	for _, uid in ipairs(units) do
		local x, _, z = Spring.GetUnitPosition(uid)
		if x then
			bx, bz, nb = bx + x, bz + z, nb + 1
		end
	end
	bx, bz = bx / math.max(nb, 1), bz / math.max(nb, 1)
	local cmds = {}
	while #inside > 0 do
		local bi, bd = 1, math.huge
		for i, s in ipairs(inside) do
			local d = (s.x - bx) ^ 2 + (s.z - bz) ^ 2
			if d < bd then
				bi, bd = i, d
			end
		end
		local s = table.remove(inside, bi)
		local cmd = b.PreviewExtractorCommand({ s.x, s.y, s.z }, armedDefID, s)
		if cmd then
			cmds[#cmds + 1] = cmd
			bx, bz = cmd[2], cmd[4]
		end
	end
	if #cmds == 0 then
		haptic("error")
		return 0
	end
	b.ApplyPreviewCmds(cmds, b.GetMexConstructors(), shift)
	sound("add")
	haptic("success")
	refreshQueued()
	return #cmds
end

--------------------------------------------------------------------------------
-- arming

local function gestures()
	local g = WG.touchGestures
	return g and g.arm and g or nil
end

local onGhostWorld, onTapWorld, onLineWorld, onCircleWorld, disarm

local function armGestures()
	local g = gestures()
	if not g then
		return
	end
	if gestureHandle and g.disarm then
		g.disarm(gestureHandle)
	end
	local spec = { owner = "Mobile Build" }
	if areaMex then
		spec.shape = "circle"
		spec.onCircle = function(x, y, z, r)
			onCircleWorld(x, z, r)
		end
	else
		spec.shape = "ghost"
		-- onGhost comes from touch-down on (the hover), so a finger that lands on the
		-- parked ghost leaves it alone until it moves: then a tap on it can queue it
		spec.onGhost = function(x, y, z, sx, sy)
			if not finger then
				finger = { sx = sx, sy = sy, onGhost = nearGhost(sx, sy) }
			end
			if not finger.moved and math.abs(sx - finger.sx) + math.abs(sy - finger.sy) > 10 * ppp then
				finger.moved = true
			end
			if finger.onGhost and not finger.moved then
				return
			end
			onGhostWorld(x, z)
		end
		spec.onPoint = function(x, y, z, unitID, sx, sy)
			local f = finger
			finger = nil
			if f then
				-- the hover already moved the ghost under this finger unless it landed on it
				onTapWorld(x, z, nil, nil, f.moved, f.onGhost)
			else
				onTapWorld(x, z, sx, sy, false, false)
			end
		end
		spec.onLine = function(points, held)
			finger = nil
			local a, b = points[1], points[#points]
			if a and b then
				onLineWorld(a[1] or a.x, a[3] or a.z, b[1] or b.x, b[3] or b.z)
			end
		end
	end
	spec.onCancel = function()
		finger = nil
		disarm()
	end
	gestureHandle = g.arm(spec)
end

local function arm(udid)
	armedDefID, areaMex, armedAt = udid, false, now()
	ghost, plan, circle, touch, finger = nil, nil, nil, nil, nil
	sound("click")
	armGestures()
end

local function armAreaMex(udid)
	armedDefID, areaMex, armedAt = udid, true, now()
	ghost, plan, circle, touch = nil, nil, nil, nil
	if WG.areamex and WG.areamex.setAreaMexType then
		WG.areamex.setAreaMexType(-udid)
	end
	sound("click")
	armGestures()
end

disarm = function()
	local g = gestures()
	if gestureHandle and g and g.disarm then
		g.disarm(gestureHandle)
	end
	gestureHandle = nil
	armedDefID, areaMex = nil, false
	ghost, plan, circle, touch = nil, nil, nil, nil
end

local function stripShown()
	return armedDefID and (areaMex or not isExtractor[armedDefID] or now() - armedAt > DOUBLE_TAP)
end

--------------------------------------------------------------------------------
-- what a finger on the map does while armed, in world terms

onGhostWorld = function(wx, wz)
	if armedDefID and not areaMex then
		ghost = snap(armedDefID, wx, wz)
	end
end

-- a lift: after a drag it parks the ghost; a tap on the parked ghost queues it,
-- anywhere else moves the ghost there
onTapWorld = function(wx, wz, sx, sy, dragged, onGhost)
	if not armedDefID or areaMex then
		return
	end
	if dragged then
		ghost = snap(armedDefID, wx, wz)
		return
	end
	if onGhost or (sx and nearGhost(sx, sy)) then
		if ghost and order(armedDefID, { ghost }) > 0 then
			ghost = nil
		end
		return
	end
	ghost = snap(armedDefID, wx, wz)
end

onLineWorld = function(x0, z0, x1, z1)
	if not armedDefID or areaMex then
		return
	end
	if not mode then
		ghost = snap(armedDefID, x1, z1) -- Row and Grid both off: a held drag only moves the ghost
		plan = nil
		return
	end
	local pts = planPoints(armedDefID, mode, x0, z0, x1, z1)
	order(armedDefID, pts)
	ghost, plan = nil, nil
end

onCircleWorld = function(cx, cz, r)
	if armedDefID and areaMex then
		areaExtractors(cx, cz, r)
		disarm()
	end
end

local function place()
	if armedDefID and ghost and order(armedDefID, { ghost }) > 0 then
		ghost = nil
	end
end

--------------------------------------------------------------------------------
-- fallback finger input (no WG.touchGestures): screen pixels, origin bottom left

local function ground(sx, sy)
	local _, pos = spTraceScreenRay(sx, sy, true)
	if pos then
		return pos[1], pos[2], pos[3]
	end
end

local function touchInput(phase, x, y)
	if not armedDefID then
		return false
	end
	local t = now()
	if phase == "down" then
		touch = { x0 = x, y0 = y, t0 = t, moved = false, held = false }
		if areaMex then
			local wx, wy, wz = ground(x, y)
			if wx then
				circle = { x = wx, y = wy, z = wz, r = 0 }
			end
			return true
		end
		local gx, gy = ghostScreen()
		local near = NEAR_GHOST * ppp
		touch.onGhost = gx and math.abs(x - gx) <= near and math.abs(y - gy) <= near
		if not touch.onGhost then
			-- ghost 44 pt above the finger from the moment it lands
			local wx, _, wz = ground(x, y + ghostOffset())
			if wx then
				ghost = snap(armedDefID, wx, wz)
			end
		end
		return true
	end
	if not touch then
		return false
	end
	if phase == "hold" then
		if not touch.moved and not touch.held then
			touch.held = true
			haptic("medium")
		end
		return true
	end
	if phase == "move" then
		if not touch.moved and math.abs(x - touch.x0) + math.abs(y - touch.y0) > HOLD_SLOP * ppp then
			touch.moved = true
			if touch.held and mode and not areaMex and ghost then
				plan = { x0 = ghost.x, z0 = ghost.z, points = { ghost } }
			end
		end
		if areaMex then
			local wx, _, wz = ground(x, y)
			if circle and wx then
				circle.r = math.sqrt((wx - circle.x) ^ 2 + (wz - circle.z) ^ 2)
			end
		elseif touch.moved then
			local wx, _, wz = ground(x, y + ghostOffset())
			if wx then
				if plan then
					plan.points = planPoints(armedDefID, mode, plan.x0, plan.z0, wx, wz)
				else
					ghost = snap(armedDefID, wx, wz)
				end
			end
		end
		return true
	end
	if phase == "up" then
		local tch = touch
		touch = nil
		if areaMex then
			local c = circle
			circle = nil
			if c and c.r > 0 then
				areaExtractors(c.x, c.z, c.r)
				disarm()
			end
		elseif plan then
			order(armedDefID, plan.points)
			plan, ghost = nil, nil
		elseif not tch.moved and tch.onGhost then
			place()
		end
		return true
	end
	if phase == "cancel" then
		touch, plan, circle = nil, nil, nil
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- layout, in points scaled to view pixels

local function layout()
	local s = ui.safe()
	ppp = s.ppp
	rects = {}
	panel = nil
	if not builderDefID then
		return
	end
	local cell, gap, pad = ui.cell(), ui.gap(), ui.pt(PAD)
	-- the command column (mobile_orders) takes the right edge, one cell in its own panel;
	-- the grid sits left of it, bottom aligned
	local col = ui.getRect("orders.column")
	local right = col and (col[1] - ui.pt(2)) or (vsx - s.right - (cell + 2 * pad) - ui.pt(2))
	local bottom = s.bottom
	if stripShown() then
		local items = areaMex and { "armed" } or { "armed", "place", "row", "grid", "rotate" }
		local w = #items * cell + (#items - 1) * gap + 2 * pad
		panel = { x0 = right - w, y0 = bottom, x1 = right, y1 = bottom + cell + 2 * pad }
		for i, what in ipairs(items) do
			local x0 = panel.x0 + pad + (i - 1) * (cell + gap)
			rects[#rects + 1] = { kind = "strip", what = what, x0 = x0, y0 = bottom + pad, x1 = x0 + cell, y1 = bottom + pad + cell }
		end
		return
	end
	local w = 4 * cell + 3 * gap + 2 * pad
	local h = folded and (cell + 2 * pad) or (4 * cell + 3 * gap + 2 * pad)
	panel = { x0 = right - w, y0 = bottom, x1 = right, y1 = bottom + h }
	for c = 1, 4 do
		local x0 = panel.x0 + pad + (c - 1) * (cell + gap)
		rects[#rects + 1] = { kind = "tab", index = c, x0 = x0, y0 = bottom + pad, x1 = x0 + cell, y1 = bottom + pad + cell }
	end
	if not folded then
		for r = 1, 3 do
			local y1 = panel.y1 - pad - (r - 1) * (cell + gap)
			for c = 1, 4 do
				local x0 = panel.x0 + pad + (c - 1) * (cell + gap)
				local i = (r - 1) * 4 + c
				rects[#rects + 1] = { kind = "cell", index = i, x0 = x0, y0 = y1 - cell, x1 = x0 + cell, y1 = y1 }
			end
		end
	end
end

local function hit(x, y)
	if not panel or x < panel.x0 or x > panel.x1 or y < panel.y0 or y > panel.y1 then
		return nil
	end
	for _, r in ipairs(rects) do
		if x >= r.x0 and x <= r.x1 and y >= r.y0 and y <= r.y1 then
			return r
		end
	end
	return { kind = "panel" }
end

local function tapRect(r)
	pressed, pressedT = r, now()
	if r.kind == "tab" then
		if r.index == tab and not folded then
			folded = true
		else
			tab = r.index
			if builderDefID then
				lastTab[builderDefID] = tab
			end
			folded = false
			refreshGrid()
		end
		if armedDefID then
			disarm()
		end
		sound("click")
	elseif r.kind == "cell" then
		local udid = cells[r.index]
		if not udid or not enabled[udid] then
			return
		end
		if armedDefID == udid and not areaMex then
			if isExtractor[udid] and now() - armedAt <= DOUBLE_TAP then
				armAreaMex(udid)
			else
				disarm()
				sound("rem")
			end
		else
			arm(udid)
		end
	elseif r.kind == "strip" then
		if r.what == "armed" then
			disarm()
			sound("rem")
		elseif r.what == "place" then
			place()
		elseif r.what == "row" then
			mode = mode ~= "row" and "row" or nil
			sound("click")
		elseif r.what == "grid" then
			mode = mode ~= "grid" and "grid" or nil
			sound("click")
		elseif r.what == "rotate" then
			Spring.SendCommands("buildfacing inc")
			if ghost then
				ghost = snap(armedDefID, ghost.x, ghost.z)
			end
			sound("click")
		end
	end
	haptic("light")
	layout()
end

local function tap(x, y)
	local r = hit(x, y)
	if r then
		tapRect(r)
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- selection

local function refreshSelection()
	builders = {}
	local sel = spGetSelectedUnits()
	for i = 1, math.min(#sel, 200) do
		if isBuilder[spGetUnitDefID(sel[i]) or -1] then
			builders[#builders + 1] = sel[i]
		end
	end
	local def = builders[1] and spGetUnitDefID(builders[1])
	if not def then
		def = pregameStartDef()
	end
	disarm()
	first = false
	if def ~= builderDefID then
		tab = def and lastTab[def] or 1
	end
	builderDefID = def
	folded = false
	refreshGrid()
	layout()
end

function widget:SelectionChanged()
	refreshSelection()
end

--------------------------------------------------------------------------------
-- drawing, with the BAR Mobile UI kit (BAR's FlowUI look at phone size)

local function bannerText()
	if not armedDefID then
		return
	end
	local name = nameOf[armedDefID]
	if areaMex then
		return "Area " .. name, "drag a circle over the metal spots"
	end
	local d = drawingNow()
	if plan or (d and d.held and d.x0) then
		return name, "held: " .. (mode or "row") .. "   lift to queue it"
	end
	if isExtractor[armedDefID] and not stripShown() then
		return name, "tap: place one   double tap: area"
	end
	if ghost then
		return name, ghost.valid and "tap the ghost or Place to queue it" or "blocked here"
	end
	return name, "touch the map: the ghost follows   hold then drag: " .. (mode or "move")
end

local bannerShown = false
local function updateBanner()
	local gold, text = bannerText()
	if gold then
		ui.setBanner("build", { { gold, ui.color.gold }, { "   " .. text, ui.color.white } }, 5)
		bannerShown = true
	elseif bannerShown then
		ui.clearBanner("build")
		bannerShown = false
	end
end

local function isPressed(r)
	return pressed and pressed.x0 == r.x0 and pressed.y0 == r.y0 and now() - pressedT < 0.15
end

local function drawCell(r, udid, selected)
	local ud = UnitDefs[udid]
	ui.unitCell(r.x0, r.y0, r.x1, r.y1, {
		unitDefID = udid,
		radarIcon = iconFile[udid],
		queue = queued[udid],
		metal = formatPrice(ud.metalCost),
		energy = formatPrice(ud.energyCost),
		selected = selected,
		dim = not enabled[udid],
	})
end

function widget:DrawScreen()
	if not panel then
		return
	end
	ui.panel(panel.x0, panel.y0, panel.x1, panel.y1)
	for _, r in ipairs(rects) do
		local state = isPressed(r) and "pressed" or nil
		if r.kind == "tab" then
			ui.button(r.x0, r.y0, r.x1, r.y1, {
				icon = TAB_ICONS[r.index],
				state = state or (r.index == tab and "lit" or nil),
				lights = r.index == tab and { count = 1, on = 1, colors = { ui.color.gold } } or nil,
			})
		elseif r.kind == "cell" then
			local udid = cells[r.index]
			if udid then
				drawCell(r, udid, armedDefID == udid)
			else
				ui.emptyCell(r.x0, r.y0, r.x1, r.y1)
			end
		elseif r.kind == "strip" then
			if r.what == "armed" then
				drawCell(r, armedDefID, true)
				if areaMex then
					local icon = ui.cmdIcon and ui.cmdIcon("areamex")
					if icon then
						local m = (r.x1 - r.x0) * 0.22
						gl.Color(1, 1, 1, 1)
						gl.Texture(icon)
						gl.TexRect(r.x0 + m, r.y0 + m, r.x1 - m, r.y1 - m)
						gl.Texture(false)
					end
				end
			elseif r.what == "place" then
				ui.button(r.x0, r.y0, r.x1, r.y1, { label = "Place", state = state or (not (ghost and ghost.valid) and "dim" or nil) })
			elseif r.what == "row" or r.what == "grid" then
				ui.button(r.x0, r.y0, r.x1, r.y1, {
					label = r.what == "row" and "Row" or "Grid",
					state = state,
					lights = { count = 2, on = mode == r.what and 2 or 0 },
				})
			elseif r.what == "rotate" then
				ui.button(r.x0, r.y0, r.x1, r.y1, { label = "Rotate", state = state })
			end
		end
	end
	gl.Color(1, 1, 1, 1)
end

-- ghosts: BAR's own model preview (DrawUnitShapeGL4, as pregame build uses) over a
-- footprint lit green where the building can go and red where it cannot
local shapes, shapeSeen = {}, {}

local function drawGhost(udid, p, alpha)
	local sx, sz = footprint(udid, p.facing)
	local c = p.valid and GREEN or RED
	gl.DepthTest(false)
	gl.Color(c[1], c[2], c[3], 0.28)
	gl.DrawGroundQuad(p.x - sx / 2, p.z - sz / 2, p.x + sx / 2, p.z + sz / 2)
	gl.Color(c[1], c[2], c[3], 0.95)
	gl.LineWidth(2)
	gl.Shape(GL.LINE_LOOP, {
		{ v = { p.x - sx / 2, p.y + 2, p.z - sz / 2 } },
		{ v = { p.x + sx / 2, p.y + 2, p.z - sz / 2 } },
		{ v = { p.x + sx / 2, p.y + 2, p.z + sz / 2 } },
		{ v = { p.x - sx / 2, p.y + 2, p.z + sz / 2 } },
	})
	gl.LineWidth(1)
	if isExtractor[udid] then
		gl.Color(c[1], c[2], c[3], 0.5)
		gl.DrawGroundCircle(p.x, p.y, p.z, Game.extractorRadius, 32)
	end
	if WG.DrawUnitShapeGL4 then
		local key = udid .. "_" .. math.floor(p.x) .. "_" .. math.floor(p.z) .. "_" .. p.facing
		shapeSeen[key] = true
		if not shapes[key] then
			shapes[key] = WG.DrawUnitShapeGL4(udid, p.x, p.y, p.z, p.facing * math.pi / 2, alpha, spGetMyTeamID(),
				nil, nil, nil, "Mobile Build")
		end
	end
end

local function dropShapes()
	for key, id in pairs(shapes) do
		if not shapeSeen[key] and WG.StopDrawUnitShapeGL4 then
			WG.StopDrawUnitShapeGL4(id)
			shapes[key] = nil
		end
	end
	shapeSeen = {}
end

function widget:DrawWorld()
	local d = armedDefID and not areaMex and drawingNow()
	if d and d.shape == "ghost" and d.held and d.x0 and mode then
		plan = { x0 = d.x0, z0 = d.z0, points = planPoints(armedDefID, mode, d.x0, d.z0, d.x, d.z), gesture = true }
	elseif plan and plan.gesture then
		plan = nil
	end
	if armedDefID and not areaMex then
		if plan then
			for _, p in ipairs(plan.points) do
				drawGhost(armedDefID, p, 0.5)
			end
		elseif ghost then
			drawGhost(armedDefID, ghost, 0.6)
		end
	end
	local c = circle
	if areaMex then
		local dd = drawingNow()
		if dd and dd.shape == "circle" then
			c = { x = dd.x, y = dd.y, z = dd.z, r = dd.radius or 0 }
		end
	end
	local circle = c
	if circle and circle.r > 0 then
		gl.Color(0.75, 1, 0.75, 0.9)
		gl.LineWidth(2)
		gl.DrawGroundCircle(circle.x, circle.y, circle.z, circle.r, 64)
		local list = spots()
		for _, s in ipairs(list or {}) do
			if (s.x - circle.x) ^ 2 + (s.z - circle.z) ^ 2 < circle.r ^ 2 then
				gl.DrawGroundCircle(s.x, s.y, s.z, Game.extractorRadius, 24)
			end
		end
		gl.LineWidth(1)
	end
	gl.Color(1, 1, 1, 1)
	gl.DepthTest(false)
	dropShapes()
end

--------------------------------------------------------------------------------
-- input. The panel is in the kit's registry, so the gesture layer (or Mobile HUD, for a
-- mouse) hands it its touches. The map goes through WG.touchGestures while armed; with
-- no gesture layer, mouse presses on the map drive the same fallback as touch().

local function panelRect()
	if panel then
		return { panel.x0, panel.y0, panel.x1, panel.y1 }
	end
end

local buildPanel = {
	name = "build",
	rect = panelRect,
	press = function(x, y)
		local r = hit(x, y)
		if r and r.kind ~= "panel" then
			pressed, pressedT = r, now()
		end
	end,
	tap = function(x, y)
		tap(x, y)
	end,
	hold = function(x, y) end, -- a builder's cells have no hold (a factory's +5 is mobile_orders)
}

function widget:IsAbove(x, y)
	return hit(x, y) ~= nil
end

local mouseOwned = false
function widget:MousePress(x, y, button)
	if gestures() or not armedDefID or ui.isAbove(x, y) then
		return false
	end
	if button == 1 or button == 3 then
		touchInput("down", x, y)
		mouseOwned = true
		return true
	end
	return false
end

function widget:MouseMove(x, y)
	if mouseOwned then
		touchInput("move", x, y)
	end
end

function widget:MouseRelease(x, y)
	if mouseOwned then
		mouseOwned = false
		touchInput("up", x, y)
	end
	return false
end

--------------------------------------------------------------------------------

-- Mobile HUD's build menu flag: the rail's Idle tap opens the grid
local hudOpen
local function syncHud()
	local h = WG.mobileHud
	if not (h and h.buildMenuOpen) then
		return
	end
	local open = h.buildMenuOpen() and true or false
	if open ~= hudOpen then
		hudOpen = open
		if open and folded then
			folded = false
		end
	end
	local mine = builderDefID ~= nil and not folded
	if h.setBuildMenuOpen and mine ~= hudOpen then
		h.setBuildMenuOpen(mine)
		hudOpen = mine
	end
end

local nextRefresh = 0
function widget:Update()
	local t = now()
	syncHud()
	if touch and not touch.moved and not touch.held and t - touch.t0 >= HOLD_TIME then
		touchInput("hold")
	end
	if t > nextRefresh then
		nextRefresh = t + 0.25
		-- pregame: the start unit can change (faction pick) and the game can start
		if #builders == 0 and builderDefID ~= pregameStartDef() and not armedDefID then
			refreshSelection()
		end
		if builderDefID then
			refreshEnabled()
			refreshQueued()
		end
	end
	layout() -- cheap; the strip appears when the double tap window closes
	updateBanner()
end

function widget:ViewResize(x, y)
	vsx, vsy = x, y
	layout()
end

-- for tests: a rect's centre as fractions of the view
local function centre(r)
	return (r.x0 + r.x1) / 2 / vsx, (r.y0 + r.y1) / 2 / vsy
end

function widget:Initialize()
	ui.registerPanel(buildPanel)
	refreshSelection()
	WG.mobileBuild = {
		armed = function()
			return armedDefID, areaMex
		end,
		-- fallback finger input on the map: phase is "down", "move", "hold", "up" or "cancel"
		touch = touchInput,
		tap = tap,
		isAbove = function(x, y)
			return hit(x, y) ~= nil
		end,
		getRect = function()
			if panel then
				return panel.x0, panel.y0, panel.x1, panel.y1
			end
		end,
		-- the next placement goes to the front of the queue (More, "First")
		setFirst = function(on)
			first = on and true or false
		end,
		state = function()
			return {
				visible = panel ~= nil,
				folded = folded,
				tab = tab,
				strip = stripShown() and true or false,
				armed = armedDefID,
				armedName = armedDefID and UnitDefs[armedDefID].name,
				areaMex = areaMex,
				mode = mode,
				ghost = ghost and { x = ghost.x, z = ghost.z, valid = ghost.valid } or nil,
				plan = plan and #plan.points or 0,
				cells = cells,
				enabled = enabled,
				first = first,
			}
		end,
		-- view fractions of a cell (unit name), a tab (1..4) or a strip item, for /touchsim
		where = function(kind, key)
			for _, r in ipairs(rects) do
				if r.kind == kind then
					if (kind == "tab" and r.index == key)
						or (kind == "strip" and r.what == key)
						or (kind == "cell" and cells[r.index] and UnitDefs[cells[r.index]].name == key) then
						return centre(r)
					end
				end
			end
		end,
		-- the screen point a finger goes to so the ghost lands over world x, z
		fingerFor = function(x, z)
			local sx, sy = spWorldToScreenCoords(x, spGetGroundHeight(x, z), z)
			return sx, sy - ghostOffset()
		end,
		ghostScreen = ghostScreen,
	}
end

function widget:Shutdown()
	disarm()
	for key, id in pairs(shapes) do
		if WG.StopDrawUnitShapeGL4 then
			WG.StopDrawUnitShapeGL4(id)
		end
		shapes[key] = nil
	end
	ui.unregisterPanel("build")
	ui.clearBanner("build")
	WG.mobileBuild = nil
end
