-- Order maths for Touch Input's direct path (docs/touch-controls.md, Touch as BAR user
-- widgets): the parameters a tap, a line or a circle turns into when the widget gives
-- the order itself instead of emulating a click or a drag.
--
-- Pure Lua 5.1, no Spring calls, so it can be tested off the engine
-- (widgets/tests/touch_gestures_test.lua). Reads the global CMD table when called.

local M = {}

local sqrt = math.sqrt

-- an area drawn smaller than this (elmos) is a point order
M.MIN_RADIUS = 16

local function cmd()
	return CMD or {}
end

-- commands whose drag is a formation line (BAR's customformations2 takes them on a
-- right drag); every other drawn command is an area
function M.isFormation(id)
	local C = cmd()
	return id ~= nil and (id == C.MOVE or id == C.FIGHT or id == C.PATROL)
end

local function takesUnit(id)
	local C = cmd()
	return id == C.ATTACK or id == C.GUARD or id == C.REPAIR or id == C.RECLAIM
		or id == C.CAPTURE or id == C.MANUALFIRE or id == C.LOAD_UNITS
end

local function takesFeature(id)
	local C = cmd()
	return id == C.RECLAIM or id == C.RESURRECT
end

-- The parameters of a point order: on a unit for the commands that take one, on a
-- feature (id past maxUnits) for reclaim and resurrect, else the ground point.
-- hitKind, hitID: what a screen ray found under the finger ("unit", "feature" or nil).
function M.pointParams(id, hitKind, hitID, x, y, z, maxUnits)
	if hitKind == "unit" and hitID and takesUnit(id) then
		return { hitID }
	end
	if hitKind == "feature" and hitID and takesFeature(id) then
		return { hitID + (maxUnits or 32000) }
	end
	if x then
		return { x, y, z }
	end
end

-- a drawn circle: the area form, or a point order when it is too small to mean an area
function M.areaParams(x, y, z, radius)
	if not radius or radius < M.MIN_RADIUS then
		return { x, y, z }
	end
	return { x, y, z, radius }
end

local function wp(p)
	return p.x or p[1], p.y or p[2], p.z or p[3]
end

-- n points spaced evenly along a drawn path (world points)
function M.formationTargets(points, n)
	if n <= 1 or #points == 1 then
		local x, y, z = wp(points[#points])
		return { { x, y, z } }
	end
	local cum = { 0 }
	for i = 2, #points do
		local ax, _, az = wp(points[i - 1])
		local bx, _, bz = wp(points[i])
		cum[i] = cum[i - 1] + sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
	end
	local total = cum[#points]
	local targets = {}
	local seg = 2
	for k = 0, n - 1 do
		local d = total * k / (n - 1)
		while seg < #points and cum[seg] < d do
			seg = seg + 1
		end
		local ax, ay, az = wp(points[seg - 1])
		local bx, by, bz = wp(points[seg])
		local len = cum[seg] - cum[seg - 1]
		local f = len > 0 and (d - cum[seg - 1]) / len or 0
		targets[#targets + 1] = { ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f }
	end
	return targets
end

-- A formation line as customformations2 lays one: units spread evenly along the path,
-- matched in order of their place along the line's direction so they do not cross.
-- units: { { id, x, z }, ... }. Returns { { id, { x, y, z } }, ... }.
function M.formation(points, units)
	local n = #units
	if n == 0 or #points == 0 then
		return {}
	end
	local targets = M.formationTargets(points, n)
	local sx, _, sz = wp(points[1])
	local ex, _, ez = wp(points[#points])
	local dx, dz = ex - sx, ez - sz
	local ranked = {}
	for i, u in ipairs(units) do
		local p = u[2] and ((u[2] - sx) * dx + (u[3] - sz) * dz) or 0
		ranked[#ranked + 1] = { id = u[1], p = p, i = i }
	end
	table.sort(ranked, function(a, b)
		if a.p == b.p then
			return a.i < b.i
		end
		return a.p < b.p
	end)
	local out = {}
	for i, r in ipairs(ranked) do
		out[i] = { r.id, targets[i] }
	end
	return out
end

-- A box selection as BAR's smart select gives one by default: buildings only when the
-- box holds no mobile unit. isMobile(unitID) -> bool.
function M.boxPick(units, isMobile)
	local mobile = {}
	for _, u in ipairs(units) do
		if isMobile(u) then
			mobile[#mobile + 1] = u
		end
	end
	if #mobile > 0 then
		return mobile
	end
	return units
end

-- The screen rectangle of a box from two corners: left, top, right, bottom in Lua
-- screen pixels (y up), as Spring.GetUnitsInScreenRectangle takes it.
function M.rect(x0, y0, x1, y1)
	return math.min(x0, x1), math.max(y0, y1), math.max(x0, x1), math.min(y0, y1)
end

-- One entry of Spring.GetTouches() as { kind, id, x, y, pressure }, or nil. The engine
-- names the kind "down", "move", "up" or "cancel"; the field holding it is read as
-- type, kind, event or the first array slot.
local KINDS = { down = true, move = true, up = true, cancel = true }
function M.touchEvent(e)
	if type(e) ~= "table" then
		return nil
	end
	local kind = e.type or e.kind or e.event or e[1]
	if not KINDS[kind] then
		return nil
	end
	local id = e.id or e.finger or e[2]
	local x, y = e.x or e[3], e.y or e[4]
	if id == nil or not x or not y then
		return nil
	end
	-- mouse: the engine gave this finger to the mouse (BAR's interface)
	return { kind = kind, id = id, x = x, y = y, pressure = e.pressure or e[5], mouse = e.mouse or nil }
end

return M
