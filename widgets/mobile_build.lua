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
--   Queue / Direct, Snap, Rotate in the strip   see below
--
-- With a building armed (BAR Mobile 0.24, docs/touch-controls.md, Placement 0.24). Only a
-- second, deliberate touch queues anything, so a stray touch never builds:
--   drag               the ghost rides 44 pt above the finger (a line joins them) so the
--                      finger does not hide it; lifting parks it there
--   tap                parks the ghost under the finger; a tap on the parked ghost places
--                      it (so a double tap on a spot places one there)
--   hold 0.3 s, drag   a row along the finger's path, straight or not, buildings flush,
--                      the next one once the path has room for it; placed on lift
--   two finger tap     a block filling the rectangle between the two fingers (BAR's
--                      shift+alt drag), parked; a tap inside it places the block
--   over a queued building   the placement cancels that queued building instead, as
--                      BAR does (shift+click on a queued building, and its pregame queue)
--   Snap               positions on BAR's building grid (Building Grid GL4: 3 build
--                      squares, 48 elmos), drawn round the ghost while on
-- The ghost is snapped to the build grid, extractors to the nearest free metal spot,
-- green where it can go, red where it cannot, and a red cross over a queued building it
-- would cancel. While a building is armed the camera looks down from overhead
-- (touch_camera.lua, TouchBuildOverhead).
--
-- Queue or Direct (the strip's toggle and the order column's top button, one state:
-- WG.mobileQueue, mobile_orders): Queue adds after the builders' queue and the building
-- stays armed, as shift+click in BAR; Direct replaces the queue and then stops placing,
-- as a plain click in BAR. Before the game starts the same goes for BAR's pregame queue.
-- Map input comes from WG.touchGestures when it is there (arm with a ghost or circle
-- spec); otherwise from WG.mobileBuild.touch(phase, x, y), which tests call directly,
-- and from mouse input.
--
-- Two paths (docs/touch-controls.md, Touch as BAR user widgets). As a game widget (the
-- Touch overlay on an own server) the cursor is moved with debug.emulateMouseMove. As a BAR
-- user widget, or with TouchDirect 1, nothing is emulated: Spring.WarpMouse keeps the
-- cursor on the ghost for BAR's previews, a mouse press (the engine's touch to mouse on
-- BAR's interface) drops the previewed build first so the engine never places it, and a
-- building armed in the engine by anything else is taken over by the ghost and ordered
-- here. Placing is GiveOrderToUnitArray with -defID at a Pos2BuildPos point either way.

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
		control = true, -- gives build orders: BAR skips it where unit control widgets are off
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
local spGetActiveCommand = Spring.GetActiveCommand
local spSetActiveCommand = Spring.SetActiveCommand
local spGetCmdDescIndex = Spring.GetCmdDescIndex
local spGetMouseState = Spring.GetMouseState
-- a game widget's debug table has it (a user widget's does not)
-- rawget: BAR's user widget debug answers any name the real one has with a stub that only
-- warns, so a plain lookup is never nil there
local emulateMouseMove = debug and rawget(debug, "emulateMouseMove")
local spWarpMouse = Spring.WarpMouse
-- the direct path: a BAR user widget (no input emulation), or forced for tests
local direct = Spring.GetConfigInt("TouchDirect", 0) == 1 or not emulateMouseMove
local moveCursor = direct and spWarpMouse or emulateMouseMove

local PAD = 4 -- points, inside the panel
local HOLD_TIME = 0.30 -- s still before a drag lays a row
local HOLD_SLOP = 6 -- pt a finger may wander and still be still
local DOUBLE_TAP = 0.35 -- s for the extractor's second tap
local SPOT_SNAP = 220 -- elmos: an extractor ghost snaps to a free spot this near
local MAX_ROW, MAX_BLOCK = 30, 64

local GREEN = { 0.3, 0.9, 0.3 }
local drawBuildGrid -- defined with the drawing below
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
local tab = 0 -- 0: BAR's home page (quick builds), 1 to 4: its categories
local lastTab = {} -- per builder type
local folded = false
local cells = {} -- index 1..12 -> unitDefID
local enabled = {} -- unitDefID -> buildable now
local queued = {} -- unitDefID -> count in the selected builders' queues
local queuedRects = {} -- footprints of the queued buildings: { x, z, hx, hz, udid, unit, tag, index }

local armedDefID, areaMex, armedAt = nil, false, 0
-- Snap (0.24): positions on BAR's building grid, 48 elmos (Building Grid GL4's gridSize 3
-- build squares). Kept across games (TouchBuildSnap). 0.22 and 0.23 had Row and Grid
-- toggles here; a held drag lays a row and a two finger tap a block instead.
local GRID_STEP = 48
local snapOn = Spring.GetConfigInt("TouchBuildSnap", 0) == 1
local ghost -- { x, y, z, facing, valid, spot, parked }
local touch -- finger in progress (fallback input)
local plan -- { points = {...}, gesture } while a row is being dragged
local block -- { points = {...}, x0, z0, x1, z1 } a parked block from a two finger tap
local circle -- { x, y, z, r } while an area extractor circle is dragged
local first = false -- next placement goes to the front of the queue (More, "First")
local gestureHandle
local previewDefID -- the build armed in the engine for BAR's previews (syncPreview), or nil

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

-- Queue (adds, stays armed) or Direct (replaces, then stops placing)
local function queueOn()
	local q = WG.mobileQueue
	if q and q.on then
		return q.on() and true or false
	end
	return true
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
	local function half(udid, f)
		local ud = UnitDefs[udid]
		local hx, hz = ud.xsize * 4, ud.zsize * 4
		if (f or 0) % 2 == 1 then
			hx, hz = hz, hx
		end
		return hx, hz
	end
	local pb = pregameBuild()
	if pb and #builders == 0 then
		for i, q in ipairs(pb.getBuildQueue() or {}) do
			if q[1] and q[1] > 0 and UnitDefs[q[1]] then
				queued[q[1]] = (queued[q[1]] or 0) + 1
				local hx, hz = half(q[1], q[5])
				queuedRects[#queuedRects + 1] = { q[2], q[4], hx, hz, q[1], nil, nil, i }
			end
		end
		return
	end
	for i = 1, math.min(#builders, 12) do
		for _, c in ipairs(spGetUnitCommands(builders[i], 60) or {}) do
			if c.id < 0 then
				queued[-c.id] = (queued[-c.id] or 0) + 1
				local p = c.params
				if UnitDefs[-c.id] and p and p[3] then
					local hx, hz = half(-c.id, p[4])
					queuedRects[#queuedRects + 1] = { p[1], p[3], hx, hz, -c.id, builders[i], c.tag }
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
		-- tab 0 is BAR's home page (no category): the quick builds for this builder type,
		-- the page BAR opens first when a builder is selected (homeOptionsForBuilder)
		opts = gridConfig.getSortedGridForBuilder(builderDefID, UnitDefs[builderDefID].buildOptions,
			tab ~= 0 and CATEGORIES[tab] or nil)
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

-- the queued buildings this footprint overlaps (BAR's DoBuildingsClash), or nil. A
-- placement there cancels them instead, as BAR's pregame queue does and as the engine
-- does for a shift order on a queued building.
local function overQueued(udid, p)
	local sx, sz = footprint(udid, p.facing)
	local hx, hz = sx / 2, sz / 2
	local out
	for _, r in ipairs(queuedRects) do
		if math.abs(r[1] - p.x) < r[3] + hx and math.abs(r[2] - p.z) < r[4] + hz then
			out = out or {}
			out[#out + 1] = r
		end
	end
	return out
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
	if snapOn then
		-- the footprint's corner on BAR's building grid; the corner lands on a multiple of
		-- 16, so the engine's own snap below keeps it
		local sx, sz = footprint(udid, f)
		wx = math.floor((wx - sx / 2) / GRID_STEP + 0.5) * GRID_STEP + sx / 2
		wz = math.floor((wz - sz / 2) / GRID_STEP + 0.5) * GRID_STEP + sz / 2
	end
	local bx, by, bz = spPos2BuildPos(udid, wx, spGetGroundHeight(wx, wz), wz, f)
	return { x = bx, y = by, z = bz, facing = f, valid = spTestBuildOrder(udid, bx, by, bz, f) ~= 0 }
end

-- Placements given in the last moments that the builders' queues do not show yet (an
-- order reaches the queue a sim frame or two later). Two fast taps on one metal spot
-- queued two extractors there in 0.21; a placement over one of these is refused.
local pending = {} -- { x, z, hx, hz, t }
local PENDING_TIME = 1.5

local function overPending(udid, p)
	local sx, sz = footprint(udid, p.facing)
	local t = now()
	for i = #pending, 1, -1 do
		local r = pending[i]
		if t - r[5] > PENDING_TIME then
			table.remove(pending, i)
		elseif math.abs(r[1] - p.x) < r[3] + sx / 2 and math.abs(r[2] - p.z) < r[4] + sz / 2 then
			return true
		end
	end
	return false
end

-- before the start: BAR's pregame queue refuses a building over the commander's start
-- position (gui_pregame_build, checkCommanderClash)
local function overStart(udid, p)
	local start = pregameStartDef()
	if not start or #builders > 0 then
		return false
	end
	local cx, cy, cz = Spring.GetTeamStartPosition(spGetMyTeamID())
	if not cx or cx <= 0 then
		return false
	end
	local bx, _, bz = spPos2BuildPos(start, cx, cy, cz)
	local ax, az = footprint(udid, p.facing)
	local ox, oz = footprint(start, 0)
	return math.abs(bx - p.x) < (ax + ox) / 2 and math.abs(bz - p.z) < (az + oz) / 2
end

local function snap(udid, wx, wz)
	local p = snapRaw(udid, wx, wz)
	p.cancel = overQueued(udid, p)
	if p.cancel then
		p.valid = false
	elseif overPending(udid, p) or overStart(udid, p) then
		p.valid = false
	end
	return p
end

-- A row or a filled block from a to b, as BAR lays them: buildings flush, one footprint
-- apart along the drag's longer axis, and the next one only once the drag has made room
-- for all of it (0.21 spread n buildings over the drag, rounding up, so they squeezed
-- together and overlapped). A point overlapping one already planned is left out.
local function planPoints(udid, kind, x0, z0, x1, z1)
	local f = facing()
	local sx, sz = footprint(udid, f)
	local dx, dz = x1 - x0, z1 - z0
	local pts, seen = {}, {}
	local function clashes(p)
		local psx, psz = footprint(udid, p.facing)
		for _, q in ipairs(pts) do
			if math.abs(q.x - p.x) < psx - 0.5 and math.abs(q.z - p.z) < psz - 0.5 then
				return true
			end
		end
		return false
	end
	local function add(px, pz)
		local p = snap(udid, px, pz)
		local key = math.floor(p.x) .. ":" .. math.floor(p.z)
		if not seen[key] and not clashes(p) then
			seen[key] = true
			pts[#pts + 1] = p
		end
	end
	if kind == "grid" then
		local nx = math.min(math.floor(math.abs(dx) / sx), 7)
		local nz = math.min(math.floor(math.abs(dz) / sz), 7)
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
		-- along the longer axis (in footprints), one footprint a step; the other axis
		-- follows the drag's slope
		local n, stepX, stepZ
		if math.abs(dx) / sx >= math.abs(dz) / sz then
			n = math.floor(math.abs(dx) / sx)
			stepX = dx >= 0 and sx or -sx
			stepZ = dx ~= 0 and dz * sx / math.abs(dx) or 0
		else
			n = math.floor(math.abs(dz) / sz)
			stepZ = dz >= 0 and sz or -sz
			stepX = dz ~= 0 and dx * sz / math.abs(dz) or 0
		end
		n = math.min(n, MAX_ROW - 1)
		for i = 0, n do
			add(x0 + stepX * i, z0 + stepZ * i)
		end
	end
	return pts
end

-- A row along a drawn path (BAR Mobile 0.24): the first building under the start, then
-- along the path, densified to 8 elmo steps, a building wherever the next snapped
-- position no longer overlaps one already in the row. Straight drags give BAR's flush
-- row, diagonal ones a staircase, curved ones follow the finger.
-- state (optional) carries the plan between calls while the finger moves: only the path
-- points added since the last call are walked, and a step still inside the last
-- building's footprint is skipped before any snap, so a long drag costs a few snaps a
-- frame rather than the whole path again.
local function planPath(udid, path, state)
	state = state or {}
	local pts = state.pts or {}
	state.pts = pts
	state.seen = state.seen or {}
	local seen = state.seen
	if not path or #path == 0 then
		return pts, state
	end
	local function px(p) return p[1] or p.x end
	local function pz(p) return p[3] or p.z end
	local f = facing()
	local fx, fz = footprint(udid, f)
	local function clashes(p)
		for _, q in ipairs(pts) do
			if math.abs(q.x - p.x) < fx - 0.5 and math.abs(q.z - p.z) < fz - 0.5 then
				return true
			end
		end
		return false
	end
	local function try(x, z)
		if #pts >= MAX_ROW then
			return
		end
		local last = pts[#pts]
		if last and math.abs(last.x - x) < fx / 2 and math.abs(last.z - z) < fz / 2 then
			return -- still over the last building
		end
		local p = snap(udid, x, z)
		local key = math.floor(p.x) .. ":" .. math.floor(p.z)
		if not seen[key] then
			seen[key] = true
			if not clashes(p) then
				pts[#pts + 1] = p
			end
		end
	end
	local done = state.done or 0
	if done == 0 then
		try(px(path[1]), pz(path[1]))
		done = 1
	end
	for i = done + 1, #path do
		local ax, az, bx, bz = px(path[i - 1]), pz(path[i - 1]), px(path[i]), pz(path[i])
		local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		local n = math.max(1, math.ceil(len / 8))
		for k = 1, n do
			try(ax + (bx - ax) * k / n, az + (bz - az) * k / n)
		end
	end
	state.done = #path
	return pts, state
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


--------------------------------------------------------------------------------
-- orders

-- queue the valid ones of pts with the armed builders; returns how many were queued
local function pregameOrder(pb, udid, pts)
	-- Queue adds, Direct replaces BAR's pregame queue (its shift+click and plain click);
	-- First puts it in front
	local q = pb.getBuildQueue() or {}
	local n = 0
	local replace = not queueOn() and not frontOfQueue()
	for _, p in ipairs(pts) do
		if p.valid then
			n = n + 1
			local item = { udid, p.x, p.y, p.z, p.facing or 0 }
			if replace and n == 1 then
				q = { item }
			elseif frontOfQueue() then
				table.insert(q, n, item)
			else
				q[#q + 1] = item
			end
		end
	end
	if n == 0 then
		return 0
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
			local sx, sz = footprint(udid, p.facing)
			pending[#pending + 1] = { p.x, p.z, sx / 2, sz / 2, now() }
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

-- cancel queued buildings (entries of queuedRects): the builders' commands by tag, or
-- the entries of BAR's pregame queue
local function cancelQueued(list)
	if not list or #list == 0 then
		return 0
	end
	local pb = pregameBuild()
	if pb and #builders == 0 then
		local q = pb.getBuildQueue() or {}
		local drop = {}
		for _, r in ipairs(list) do
			if r[8] then
				drop[r[8]] = true
			end
		end
		local keep = {}
		for i, it in ipairs(q) do
			if not drop[i] then
				keep[#keep + 1] = it
			end
		end
		pb.setBuildQueue(keep)
		if pb.forceRefresh then
			pb.forceRefresh()
		end
	else
		local byUnit = {}
		for _, r in ipairs(list) do
			if r[6] and r[7] then
				byUnit[r[6]] = byUnit[r[6]] or {}
				table.insert(byUnit[r[6]], r[7])
			end
		end
		for uid, tags in pairs(byUnit) do
			Spring.GiveOrderToUnit(uid, CMD.REMOVE, tags, 0)
		end
	end
	sound("rem")
	haptic("medium")
	refreshQueued()
	return #list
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

local onGhostWorld, onTapWorld, onLineWorld, onPathWorld, onTwoTapWorld, onCircleWorld, disarm

-- the overhead view while placing (touch_camera.lua)
local function overheadCamera(on)
	local cam = WG.touchCamera
	if cam and cam.setOverhead then
		cam.setOverhead(on)
	end
end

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
		-- the ghost follows the finger: under it until it moves, then 44 pt above it
		spec.onGhost = function(x, y, z, sx, sy, lifted)
			onGhostWorld(x, z, lifted)
		end
		-- a tap (under the finger: park, or place on the parked ghost) or the lift after a
		-- drag (park where the ghost was)
		spec.onPoint = function(x, y, z, unitID, sx, sy, how)
			onTapWorld(x, z, sx, sy, how)
		end
		-- a held drag: a row along the finger's path
		spec.onLine = function(points, held)
			onPathWorld(points)
		end
		-- two fingers: a block between them, parked
		spec.onTwoTap = function(a, b)
			onTwoTapWorld(a, b)
		end
	end
	spec.onCancel = function()
		disarm()
	end
	gestureHandle = g.arm(spec)
end

local function arm(udid)
	armedDefID, areaMex, armedAt = udid, false, now()
	ghost, plan, circle, touch, block = nil, nil, nil, nil, nil
	sound("click")
	armGestures()
	overheadCamera(true)
end

local function armAreaMex(udid)
	armedDefID, areaMex, armedAt = udid, true, now()
	ghost, plan, circle, touch, block = nil, nil, nil, nil, nil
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
	if armedDefID then
		overheadCamera(false)
	end
	armedDefID, areaMex = nil, false
	ghost, plan, circle, touch, block = nil, nil, nil, nil, nil
end

local function stripShown()
	return armedDefID and (areaMex or not isExtractor[armedDefID] or now() - armedAt > DOUBLE_TAP)
end

--------------------------------------------------------------------------------
-- what a finger on the map does while armed, in world terms

-- the finger moving with the ghost above it (lifted), or a finger landing (not lifted):
-- a landing finger shows the ghost under it only while nothing is parked, so the touch
-- that confirms a parked ghost does not move it first
onGhostWorld = function(wx, wz, lifted)
	if not armedDefID or areaMex then
		return
	end
	if lifted then
		block = nil
		ghost = snap(armedDefID, wx, wz)
	elseif not (ghost and ghost.parked) and not block then
		ghost = snap(armedDefID, wx, wz)
	end
end

-- Direct (not Queue): one placement replaces the queue and stops placing, as a plain
-- click does in BAR
local function afterPlacement()
	if not queueOn() and not areaMex then
		disarm()
	end
end

-- the finger's tap on the parked ghost: within 22 pt of its centre, or inside its
-- footprint on screen
local function onParked(sx, sy, wx, wz)
	if not (ghost and ghost.parked) then
		return false
	end
	if sx then
		local gx, gy = spWorldToScreenCoords(ghost.x, ghost.y, ghost.z)
		if gx and (gx - sx) ^ 2 + (gy - sy) ^ 2 <= (22 * ppp) ^ 2 then
			return true
		end
	end
	local fx, fz = footprint(armedDefID, ghost.facing)
	return math.abs(wx - ghost.x) <= fx / 2 + 8 and math.abs(wz - ghost.z) <= fz / 2 + 8
end

local function inBlock(wx, wz)
	if not block then
		return false
	end
	local m = 8
	return wx >= block.x0 - m and wx <= block.x1 + m and wz >= block.z0 - m and wz <= block.z1 + m
end

-- place the parked ghost: over a queued building, cancel that one instead; where nothing
-- can go, keep the red ghost there to show why
local function placeGhost()
	local p = snap(armedDefID, ghost.x, ghost.z)
	if p.cancel then
		cancelQueued(p.cancel)
		ghost = nil
		return
	end
	if p.valid and order(armedDefID, { p }) > 0 then
		ghost = nil
		afterPlacement()
		return
	end
	haptic("error")
	p.parked = true
	ghost = p
end

-- A tap (how "tap") or the lift after a drag (how "lift", at the lifted ghost). Only a
-- tap on what is parked queues anything (BAR Mobile 0.24): a tap inside a parked block
-- places the block, a tap on the parked ghost places it; any other tap, and every lift,
-- parks the ghost there. So a stray touch never builds, and a double tap on a spot does.
onTapWorld = function(wx, wz, sx, sy, how)
	if not armedDefID or areaMex then
		return
	end
	if how ~= "lift" then
		if block and inBlock(wx, wz) then
			-- checked again now: something may have been queued or built there since
			local pts = {}
			for _, q in ipairs(block.points) do
				local p = snap(armedDefID, q.x, q.z)
				if not p.cancel then
					pts[#pts + 1] = p
				end
			end
			block = nil
			if order(armedDefID, pts) > 0 then
				ghost = nil
				afterPlacement()
			end
			return
		end
		if onParked(sx, sy, wx, wz) then
			placeGhost()
			return
		end
	end
	block = nil
	ghost = snap(armedDefID, wx, wz)
	ghost.parked = true
	haptic("light")
end

-- a held drag: a row along the path, placed on lift (the hold is the deliberate act)
onPathWorld = function(path)
	if not armedDefID or areaMex then
		return
	end
	local pts = planPath(armedDefID, path)
	local n = order(armedDefID, pts)
	ghost, plan, block = nil, nil, nil
	if n > 0 then
		afterPlacement()
	end
end

-- the fallback input's held drag: a straight row from a to b
onLineWorld = function(x0, z0, x1, z1)
	onPathWorld({ { x0, 0, z0 }, { x1, 0, z1 } })
end

-- a two finger tap: the block between the fingers, parked until a tap inside it
onTwoTapWorld = function(a, b)
	if not armedDefID or areaMex or not (a and b) then
		return
	end
	local pts = planPoints(armedDefID, "grid", a[1], a[3], b[1], b[3])
	if #pts == 0 then
		return
	end
	local x0, z0, x1, z1 = math.huge, math.huge, -math.huge, -math.huge
	for _, p in ipairs(pts) do
		local fx, fz = footprint(armedDefID, p.facing)
		x0, z0 = math.min(x0, p.x - fx / 2), math.min(z0, p.z - fz / 2)
		x1, z1 = math.max(x1, p.x + fx / 2), math.max(z1, p.z + fz / 2)
	end
	block = { points = pts, x0 = x0, z0 = z0, x1 = x1, z1 = z1 }
	ghost = nil
	haptic("medium")
end

onCircleWorld = function(cx, cz, r)
	if armedDefID and areaMex then
		areaExtractors(cx, cz, r)
		disarm()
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
		-- the ghost under the finger until it moves, unless one is parked
		local wx, _, wz = ground(x, y)
		if wx then
			onGhostWorld(wx, wz, false)
			touch.wx, touch.wz = wx, wz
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
			if touch.held and not areaMex and touch.wx then
				plan = { path = { { touch.wx, 0, touch.wz } }, points = {} }
			end
		end
		if areaMex then
			local wx, _, wz = ground(x, y)
			if circle and wx then
				circle.r = math.sqrt((wx - circle.x) ^ 2 + (wz - circle.z) ^ 2)
			end
		elseif touch.moved then
			-- held: the row ends under the finger; a plain drag lifts the ghost above it
			local wx, _, wz = ground(x, plan and y or (y + ghostOffset()))
			if wx then
				if plan then
					plan.path[#plan.path + 1] = { wx, 0, wz }
					plan.points = planPath(armedDefID, plan.path)
				else
					onGhostWorld(wx, wz, true)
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
			local pl = plan
			plan = nil
			onPathWorld(pl.path)
		elseif not tch.moved then
			if tch.wx then
				onTapWorld(tch.wx, tch.wz, tch.x0, tch.y0, "tap")
			end
		elseif ghost then
			onTapWorld(ghost.x, ghost.z, nil, nil, "lift")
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
	-- BAR Mobile 0.25: the groups and shortcuts have the right side for now
	local groups = WG.mobileGroups
	if groups and groups.rightBusy and groups.rightBusy() then
		return
	end
	local cell, gap, pad = ui.cell(), ui.gap(), ui.pt(PAD)
	-- BAR Mobile 0.22: the order row (mobile_orders) runs along the bottom edge; the grid
	-- stands on it at the right side inset (it reaches the Dynamic Island's band), and
	-- the one row placing strip, which stays below the band, docks to the edge. With no
	-- order row (before the start) they stand on the bottom inset.
	local col = ui.getRect("orders.column")
	local bottom = col and (col[4] + gap) or s.bottom
	local right = vsx - s.right
	if stripShown() then
		right = vsx - s.edge
		local items = areaMex and { "armed", "queue" } or { "armed", "queue", "snap", "rotate" }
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
	-- five tabs over the four columns: BAR's home page first, then its four categories
	local tw = (4 * cell + 3 * gap - 4 * gap) / 5
	for c = 0, 4 do
		local x0 = math.floor(panel.x0 + pad + c * (tw + gap))
		rects[#rects + 1] = { kind = "tab", index = c, x0 = x0, y0 = bottom + pad, x1 = math.floor(x0 + tw), y1 = bottom + pad + cell }
	end
	if not folded then
		-- BAR's grid indices: 1 to 4 the bottom row (just above the tabs), 9 to 12 the
		-- top (gui_gridmenu setupCells). Until 0.22 the phone grid was upside down.
		for r = 1, 3 do
			local y1 = bottom + pad + cell + gap + r * (cell + gap) - gap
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
		elseif r.what == "queue" then
			local q = WG.mobileQueue
			if q and q.set then
				q.set(not queueOn())
			end
			sound("click")
		elseif r.what == "snap" then
			snapOn = not snapOn
			Spring.SetConfigInt("TouchBuildSnap", snapOn and 1 or 0)
			if ghost then
				local parked = ghost.parked
				ghost = snap(armedDefID, ghost.x, ghost.z)
				ghost.parked = parked
			end
			block = nil
			sound("click")
		elseif r.what == "rotate" then
			Spring.SendCommands("buildfacing inc")
			if ghost then
				local parked = ghost.parked
				ghost = snap(armedDefID, ghost.x, ghost.z)
				ghost.parked = parked
			end
			block = nil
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
	-- BAR opens its home page whenever a builder is selected
	tab = 0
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

-- The banner names what is armed and, in red, a placement that cannot go (blocked) or
-- will cancel a queued building. No help text (decided 2026-11-30): the gestures are plain
-- and the lines took space (BAR Mobile 0.22 removed them).
local function bannerText()
	if not armedDefID then
		return
	end
	local name = nameOf[armedDefID]
	if areaMex then
		return "Area " .. name
	end
	if block then
		return name .. " x" .. #block.points
	end
	if ghost and ghost.cancel then
		return name, "cancel"
	end
	if ghost and not ghost.valid then
		return name, "blocked"
	end
	return name
end

local bannerShown = false
local function updateBanner()
	local gold, state = bannerText()
	if gold then
		local segs = { { gold, ui.color.gold } }
		if state then
			segs[#segs + 1] = { state, ui.color.stop }
		end
		ui.setBanner("build", segs, 5)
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

local function drawGrid()
	ui.panel(panel.x0, panel.y0, panel.x1, panel.y1)
	for _, r in ipairs(rects) do
		local state = isPressed(r) and "pressed" or nil
		if r.kind == "tab" then
			ui.button(r.x0, r.y0, r.x1, r.y1, {
				icon = r.index == 0 and builderDefID and ui.unitPic(builderDefID) or TAB_ICONS[r.index],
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
			elseif r.what == "queue" then
				-- BAR's state command look: the label names the state, red or green light
				local on = queueOn()
				ui.button(r.x0, r.y0, r.x1, r.y1, {
					label = on and "Queue" or "Direct",
					fontSize = 12,
					state = state,
					lights = { count = 2, on = on and 2 or 1 },
				})
			elseif r.what == "snap" then
				ui.button(r.x0, r.y0, r.x1, r.y1, {
					label = "Snap",
					state = state,
					lights = { count = 2, on = snapOn and 2 or 1 },
				})
			elseif r.what == "rotate" then
				ui.button(r.x0, r.y0, r.x1, r.y1, { label = "Rotate", fontSize = 11, state = state })
			end
		end
	end
	gl.Color(1, 1, 1, 1)
end

-- What the grid shows, as one string: the layout, the page, each cell's unit, whether it
-- can be built and its queue count, what is armed, the pressed cell and the switches. The
-- grid is drawn into a display list and only redrawn when this changes. Drawn cell by cell
-- every frame it cost 56 to 61 ms of Lua a second on the iPhone 12 with a builder selected
-- (quality.md, The 2.5 min drop).
local sigParts = {}
local function gridSig()
	local n = 0
	local function add(v)
		n = n + 1
		sigParts[n] = v
	end
	add(panel.x0) add(panel.y0) add(panel.x1) add(panel.y1)
	add(tab) add(builderDefID or 0) add(armedDefID or 0) add(areaMex and 1 or 0)
	add(queueOn() and 1 or 0) add(snapOn and 1 or 0)
	for i, r in ipairs(rects) do
		add(r.kind) add(r.x0) add(r.y0)
		if isPressed(r) then add("p") end
		if r.kind == "cell" then
			local udid = cells[r.index]
			if udid then
				add(udid) add(enabled[udid] and 1 or 0) add(queued[udid] or 0)
			else
				add("-")
			end
		elseif r.kind == "strip" then
			add(r.what)
			if r.what == "armed" and armedDefID then add(queued[armedDefID] or 0) add(enabled[armedDefID] and 1 or 0) end
		end
	end
	for i = n + 1, #sigParts do
		sigParts[i] = nil
	end
	return table.concat(sigParts, ",")
end

function widget:DrawScreen()
	if not panel then
		return
	end
	ui.cached("build.grid", gridSig(), drawGrid)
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

-- the queued buildings a placement here would cancel: their footprints in red with a
-- cross over each
local function drawCancel(list)
	gl.DepthTest(false)
	for _, r in ipairs(list) do
		local x0, z0, x1, z1 = r[1] - r[3], r[2] - r[4], r[1] + r[3], r[2] + r[4]
		local y = spGetGroundHeight(r[1], r[2]) + 3
		gl.Color(RED[1], RED[2], RED[3], 0.4)
		gl.DrawGroundQuad(x0, z0, x1, z1)
		gl.Color(RED[1], RED[2], RED[3], 1)
		gl.LineWidth(2 * ppp)
		gl.Shape(GL.LINE_LOOP, {
			{ v = { x0, y, z0 } }, { v = { x1, y, z0 } }, { v = { x1, y, z1 } }, { v = { x0, y, z1 } },
		})
		local m = math.min(r[3], r[4]) * 0.6
		gl.LineWidth(3 * ppp)
		gl.Shape(GL.LINES, {
			{ v = { r[1] - m, y, r[2] - m } }, { v = { r[1] + m, y, r[2] + m } },
			{ v = { r[1] - m, y, r[2] + m } }, { v = { r[1] + m, y, r[2] - m } },
		})
		gl.LineWidth(1)
	end
end

-- BAR's Building Grid GL4 look while Snap is on: lines every 48 elmos round the ghost in
-- its pale green, faint, and every fourth line strong. Drawn on the ground in short
-- segments, 11 lines each way.
local GRID_LINES, GRID_SEG = 5, 16
-- one display list per grid square the ghost is over: the lines follow the ground, so they
-- are built once (about 700 height samples) and replayed until the ghost moves a square
local gridList, gridKey
local function buildGridLines(bx, bz)
	local span = GRID_LINES * GRID_STEP
	gl.LineWidth(1.5)
	for k = -GRID_LINES, GRID_LINES do
		local x = bx + k * GRID_STEP
		local z = bz + k * GRID_STEP
		local strong = (math.floor(x / GRID_STEP + 0.5) % 4 == 0)
		gl.Color(0.7, 1, 0.7, strong and 0.6 or 0.25)
		gl.BeginEnd(GL.LINE_STRIP, function()
			for zz = bz - span, bz + span, GRID_SEG do
				gl.Vertex(x, spGetGroundHeight(x, zz) + 2, zz)
			end
		end)
		strong = (math.floor(z / GRID_STEP + 0.5) % 4 == 0)
		gl.Color(0.7, 1, 0.7, strong and 0.6 or 0.25)
		gl.BeginEnd(GL.LINE_STRIP, function()
			for xx = bx - span, bx + span, GRID_SEG do
				gl.Vertex(xx, spGetGroundHeight(xx, z) + 2, z)
			end
		end)
	end
	gl.LineWidth(1)
end

drawBuildGrid = function(cx, cz)
	local bx = math.floor(cx / GRID_STEP + 0.5) * GRID_STEP
	local bz = math.floor(cz / GRID_STEP + 0.5) * GRID_STEP
	local key = bx .. ":" .. bz
	if key ~= gridKey then
		if gridList then
			gl.DeleteList(gridList)
		end
		gridList = gl.CreateList(buildGridLines, bx, bz)
		gridKey = key
	end
	gl.DepthTest(false)
	gl.CallList(gridList)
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
	if d and d.shape == "ghost" and d.held and d.x0 then
		-- the held row so far, extended with the path points added since last frame
		local path = d.path or { { d.x0, d.y0, d.z0 } }
		if not (plan and plan.gesture and plan.path == path) then
			plan = { gesture = true, path = path, state = {} }
		end
		if plan.state.done ~= #path then
			plan.points = planPath(armedDefID, path, plan.state)
		end
	elseif plan and plan.gesture then
		plan = nil
	end
	if armedDefID and not areaMex then
		if snapOn then
			local gp = plan and plan.points[#plan.points] or ghost or (block and block.points[1])
			if gp then
				drawBuildGrid(gp.x, gp.z)
			end
		end
		if plan then
			for _, p in ipairs(plan.points) do
				drawGhost(armedDefID, p, 0.5)
			end
		elseif block then
			for _, p in ipairs(block.points) do
				drawGhost(armedDefID, p, 0.5)
			end
		elseif ghost and ghost.cancel then
			drawCancel(ghost.cancel)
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
	-- direct path: a real press is the engine's touch to mouse on BAR's interface (the
	-- minimap); the previewed build goes before the engine sees the press
	if direct and previewDefID then
		local _, active = spGetActiveCommand()
		if active == -previewDefID then
			spSetActiveCommand(nil)
		end
	end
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

-- BAR's previews while placing (docs/touch-controls.md, Ranges while placing). On the
-- desktop the range rings under a building being placed come from the armed build command
-- and the cursor: the engine draws the radar, sonar, jammer, shield, interceptor and
-- build ranges there, Defense Range GL4 the weapon ring, Sensor Ranges Radar Preview and
-- Jammer Preview the terrain aware coverage, Attack Range GL4 the builders' ranges. A
-- touch ghost is ours, so while one is shown the same build is armed in the engine and its
-- cursor kept on the ghost, and BAR draws all of these as it does on a PC. Taps on the map
-- never reach the engine while the ghost's gesture is armed, and Touch Input drops the
-- preview before it sends a finger on BAR's interface (the minimap) as a click, so the
-- engine never places anything itself. Not before the game starts: BAR's pregame build
-- widget then takes clicks. On the direct path the engine sends such a finger as a mouse
-- press itself, so MousePress below drops the preview and it stays off while a button
-- is down.
local function mouseDown()
	local _, _, l, m, r = spGetMouseState()
	return l or m or r
end

local function syncPreview()
	local g = ghost
	local tg = WG.touchGestures
	local want = armedDefID and not areaMex and g and not plan and not block and not pregameBuild()
		and not (tg and tg.uiHeld and tg.uiHeld()) and not (direct and mouseDown()) and moveCursor
		and armedDefID or nil
	local _, active = spGetActiveCommand()
	if want and active ~= -want then
		local idx = spGetCmdDescIndex(-want)
		if idx then
			spSetActiveCommand(idx)
			_, active = spGetActiveCommand()
		end
	end
	if want and active == -want then
		previewDefID = want
		local sx, sy = spWorldToScreenCoords(g.x, g.y, g.z)
		sx, sy = math.floor(sx + 0.5), math.floor(sy + 0.5)
		local mx, my = spGetMouseState()
		if mx ~= sx or my ~= sy then
			moveCursor(sx, sy)
		end
	elseif previewDefID then
		if active == -previewDefID then
			spSetActiveCommand(nil)
		end
		previewDefID = nil
	end
end

-- direct path: a building armed in the engine (BAR's interface, a key) and not by us is
-- placed with the ghost and our own order instead of an engine click; it becomes the
-- previewed build, so syncPreview keeps it off until a ghost is shown
local function adoptEngineBuild()
	if not direct or armedDefID or previewDefID or pregameBuild() then
		return
	end
	local _, active = spGetActiveCommand()
	if active and active < 0 and UnitDefs[-active] and #buildersFor(-active) > 0 then
		arm(-active)
		previewDefID = -active
		syncPreview()
	end
end

local nextRefresh = 0
function widget:Update()
	local t = now()
	syncHud()
	syncPreview()
	adoptEngineBuild()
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
		-- the build armed in the engine only so BAR draws its previews at the ghost
		previewing = function()
			return previewDefID
		end,
		-- true on the direct path (user widget, no input emulation)
		direct = function()
			return direct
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
				snap = snapOn,
				parked = ghost and ghost.parked and true or false,
				block = block and #block.points or 0,
				ghost = ghost and { x = ghost.x, z = ghost.z, valid = ghost.valid, cancel = ghost.cancel and #ghost.cancel or 0,
					parked = ghost.parked and true or false } or nil,
				queued = #queuedRects,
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
		-- the screen point a finger goes to so the building lands at world x, z: under
		-- the finger for a tap or a held drag, 44 pt lower for a plain drag (lifted)
		fingerFor = function(x, z, lifted)
			local sx, sy = spWorldToScreenCoords(x, spGetGroundHeight(x, z), z)
			return sx, lifted and (sy - ghostOffset()) or sy
		end,
		queueOn = queueOn,
		ghostScreen = ghostScreen,
		-- the parked block's buildings { x, z, ... }, or nil
		blockPoints = function()
			return block and block.points or nil
		end,
	}
end

function widget:Shutdown()
	disarm()
	syncPreview()
	if gridList then
		gl.DeleteList(gridList)
		gridList = nil
	end
	for key, id in pairs(shapes) do
		if WG.StopDrawUnitShapeGL4 then
			WG.StopDrawUnitShapeGL4(id)
		end
		shapes[key] = nil
	end
	ui.uncache("build.grid")
	ui.unregisterPanel("build")
	ui.clearBanner("build")
	WG.mobileBuild = nil
end
