-- Touch gesture recogniser for BAR on iPhone.
--
-- Pure Lua 5.1, no Spring calls, so it can be tested off the engine
-- (see widgets/tests/touch_gestures_test.lua). The touch_input widget feeds it
-- finger events and a clock, and turns what it emits into emulated mouse input
-- and camera moves.
--
-- Coordinates are Lua screen pixels (origin bottom left), times are seconds.
--
-- Emitted events, as emit(kind, ...):
--   "hover", x, y            move the cursor without pressing
--   "tap", x, y              left click (press and release)
--   "lpress", x, y           left button down (start of a drag)
--   "ldrag", x, y            left button held, moved
--   "lrelease", x, y         left button up
--   "rarm", x, y             long press threshold reached (draw feedback)
--   "rpress", x, y           right button down (long press)
--   "rdrag", x, y            right button held, moved (formation line)
--   "rrelease", x, y         right button up
--   "camstart", cx, cy       two finger camera gesture begins
--   "pan", x0, y0, x1, y1    two finger centroid moved from x0,y0 to x1,y1
--   "pinch", scale, cx, cy   finger spread changed by factor scale (>1 = apart)
--   "twist", radians, cx, cy finger pair rotated (counter clockwise positive)
--   "camend"                 camera gesture over
--   "twotap", cx, cy         two fingers down and up without moving

local Gestures = {}
Gestures.__index = Gestures

local sqrt, atan2, pi = math.sqrt, math.atan2, math.pi

local DEFAULTS = {
	slop = 18 * 3,          -- px a finger may wander and still count as still (18 pt at 3x)
	longPress = 0.45,       -- s held still before it becomes a right press
	twoFingerGrace = 0.09,  -- s to wait for a second finger before a one finger drag starts
	twoTapMaxTime = 0.30,   -- s both fingers may be down for a two finger tap
	twistDeadzone = 0.12,   -- rad of rotation before twist starts reporting
	pinchDeadzone = 0.06,   -- fraction of spread change before pinch starts reporting
}

function Gestures.new(emit, config)
	local self = setmetatable({}, Gestures)
	self.emit = emit
	self.cfg = {}
	for k, v in pairs(DEFAULTS) do
		self.cfg[k] = (config and config[k] ~= nil) and config[k] or v
	end
	self.fingers = {}   -- id -> {x, y, x0, y0, t0}
	self.count = 0
	self.state = "idle"
	return self
end

local function dist(ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	return sqrt(dx * dx + dy * dy)
end

-- the two fingers driving a camera gesture, in a stable order
function Gestures:pair()
	local a, b = self.camA, self.camB
	return self.fingers[a], self.fingers[b]
end

function Gestures:pairGeometry()
	local fa, fb = self:pair()
	local cx, cy = (fa.x + fb.x) * 0.5, (fa.y + fb.y) * 0.5
	local spread = dist(fa.x, fa.y, fb.x, fb.y)
	local angle = atan2(fb.y - fa.y, fb.x - fa.x)
	return cx, cy, spread, angle
end

local function wrapAngle(a)
	while a > pi do a = a - 2 * pi end
	while a < -pi do a = a + 2 * pi end
	return a
end

function Gestures:startCamera(t)
	local ids = {}
	for id in pairs(self.fingers) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	self.camA, self.camB = ids[1], ids[2]
	self.state = "camera"
	self.camT0 = t
	self.camMoved = false
	local cx, cy, spread, angle = self:pairGeometry()
	self.camCx, self.camCy = cx, cy
	self.camCx0, self.camCy0 = cx, cy
	self.camSpread, self.camSpread0 = spread, spread
	self.camAngle, self.camAngle0 = angle, angle
	self.pinching, self.twisting = false, false
	self.camDirty = false
	self.emit("camstart", cx, cy)
end

function Gestures:down(id, x, y, t)
	if self.fingers[id] then
		return
	end
	self.fingers[id] = { x = x, y = y, x0 = x, y0 = y, t0 = t }
	self.count = self.count + 1

	if self.state == "idle" then
		self.state = "pending"
		self.primary = id
		self.moved = false
		self.emit("hover", x, y)
	elseif self.state == "pending" and self.count == 2 then
		self:startCamera(t)
	end
	-- a finger landing during a drag, a right hold, a camera gesture or the
	-- wait-for-lift state changes nothing
end

function Gestures:startLeftDrag()
	local f = self.fingers[self.primary]
	self.state = "ldrag"
	self.emit("lpress", f.x0, f.y0)
	self.emit("ldrag", f.x, f.y)
end

function Gestures:move(id, x, y, t)
	local f = self.fingers[id]
	if not f then
		return
	end
	f.x, f.y = x, y
	local st = self.state

	if st == "pending" and id == self.primary then
		if not self.moved and dist(f.x0, f.y0, x, y) > self.cfg.slop then
			self.moved = true
		end
		if self.moved and t - f.t0 >= self.cfg.twoFingerGrace then
			self:startLeftDrag()
		else
			self.emit("hover", x, y)
		end
	elseif st == "ldrag" and id == self.primary then
		self.emit("ldrag", x, y)
	elseif st == "rhold" and id == self.primary then
		self.emit("rdrag", x, y)
	elseif st == "camera" and (id == self.camA or id == self.camB) then
		-- fingers report one at a time; the pair is read once per frame in
		-- update(), so half-applied moves never look like a pinch or twist
		self.camDirty = true
	end
end

function Gestures:cameraMove()
	local cfg = self.cfg
	local cx, cy, spread, angle = self:pairGeometry()

	if not self.camMoved then
		local fa, fb = self:pair()
		if dist(fa.x0, fa.y0, fa.x, fa.y) > cfg.slop or dist(fb.x0, fb.y0, fb.x, fb.y) > cfg.slop then
			self.camMoved = true
		end
	end

	if cx ~= self.camCx or cy ~= self.camCy then
		self.emit("pan", self.camCx, self.camCy, cx, cy)
		self.camCx, self.camCy = cx, cy
	end

	if not self.pinching and self.camSpread0 > 0
		and math.abs(spread / self.camSpread0 - 1) > cfg.pinchDeadzone then
		self.pinching = true
	end
	if self.pinching and self.camSpread > 0 and spread > 0 and spread ~= self.camSpread then
		self.emit("pinch", spread / self.camSpread, cx, cy)
		self.camSpread = spread
	end

	if not self.twisting and math.abs(wrapAngle(angle - self.camAngle0)) > cfg.twistDeadzone then
		self.twisting = true
	end
	if self.twisting then
		local da = wrapAngle(angle - self.camAngle)
		if da ~= 0 then
			self.emit("twist", da, cx, cy)
			self.camAngle = angle
		end
	end
end

function Gestures:up(id, x, y, t)
	local f = self.fingers[id]
	if not f then
		return
	end
	if x then
		f.x, f.y = x, y
	end
	local st = self.state

	if st == "pending" and id == self.primary then
		self.emit("tap", f.x0, f.y0)
		self.state = "lift"
	elseif st == "ldrag" and id == self.primary then
		self.emit("lrelease", f.x, f.y)
		self.state = "lift"
	elseif st == "rhold" and id == self.primary then
		self.emit("rrelease", f.x, f.y)
		self.state = "lift"
	elseif st == "camera" and (id == self.camA or id == self.camB) then
		if self.camDirty then
			self.camDirty = false
			self:cameraMove()
		end
		if not self.camMoved and t - self.camT0 <= self.cfg.twoTapMaxTime then
			self.emit("camend")
			self.emit("twotap", self.camCx0, self.camCy0)
		else
			self.emit("camend")
		end
		self.state = "lift"
	end

	self.fingers[id] = nil
	self.count = self.count - 1
	if self.count <= 0 then
		self.count = 0
		self.state = "idle"
		self.primary = nil
	end
end

-- call every frame: long press, the deferred drag start and the camera pair
-- are all handled here
function Gestures:update(t)
	if self.state == "camera" and self.camDirty then
		self.camDirty = false
		self:cameraMove()
		return
	end
	if self.state ~= "pending" then
		return
	end
	local f = self.fingers[self.primary]
	if not f then
		return
	end
	if self.moved then
		if t - f.t0 >= self.cfg.twoFingerGrace then
			self:startLeftDrag()
		end
	elseif t - f.t0 >= self.cfg.longPress then
		self.state = "rhold"
		self.emit("rarm", f.x, f.y)
		self.emit("rpress", f.x, f.y)
	end
end

-- drop everything, for example when the app loses focus
function Gestures:cancel()
	local st = self.state
	local f = self.primary and self.fingers[self.primary]
	if st == "ldrag" and f then
		self.emit("lrelease", f.x, f.y)
	elseif st == "rhold" and f then
		self.emit("rrelease", f.x, f.y)
	elseif st == "camera" then
		self.emit("camend")
	end
	self.fingers = {}
	self.count = 0
	self.state = "idle"
	self.primary = nil
end

return Gestures
