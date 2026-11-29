-- Touch gesture recogniser for BAR on iPhone.
--
-- Pure Lua 5.1, no Spring calls, so it can be tested off the engine
-- (see widgets/tests/touch_gestures_test.lua). The touch_input widget feeds it
-- finger events and a clock, and turns what it emits into emulated mouse input
-- and camera moves.
--
-- Coordinates are Lua screen pixels (origin bottom left), times are seconds.
--
-- What a one finger touch does depends on where it lands and what is armed, so
-- at touch-down the recogniser asks classify(x, y) for a profile:
--   drag   what moving the finger does at once:
--            "pan"    move the camera (the map, nothing armed)
--            "left"   left drag after the grace period (menus, sliders, the
--                     minimap, area commands)
--            "right"  right drag after the grace period (formation lines for
--                     an armed move, fight or patrol)
--            "hover"  move the cursor only (a build ghost follows the finger)
--   hold   what moving after a still hold of holdTime does: "left" (box
--          select on the map, a line of buildings with a build armed) or nil
--   long   true: still for longPress gives a right press (the context order)
-- With no classify every touch gets { drag = "left", long = true }.
--
-- Emitted events, as emit(kind, ...):
--   "hover", x, y            move the cursor without pressing
--   "tap", x, y              a touch that ended without moving
--   "holdarm", x, y          still for holdTime: the next move is a hold drag
--   "lpress", x, y           left button down (start of a drag)
--   "ldrag", x, y            left button held, moved
--   "lrelease", x, y         left button up
--   "rarm", x, y             long press threshold reached (draw feedback)
--   "rpress", x, y           right button down (long press, or a right drag)
--   "rdrag", x, y            right button held, moved (formation line)
--   "rrelease", x, y         right button up
--   "camstart", cx, cy       camera gesture begins (one finger pan or two fingers)
--   "pan", x0, y0, x1, y1    the finger, or the two finger centroid, moved
--   "pinch", scale, cx, cy   finger spread changed by factor scale (>1 = apart)
--   "twist", radians, cx, cy finger pair rotated (counter clockwise positive)
--   "camend"                 camera gesture over
--   "twotap", cx, cy         two fingers down and up without moving

local Gestures = {}
Gestures.__index = Gestures

local sqrt, atan2, pi = math.sqrt, math.atan2, math.pi

local DEFAULTS = {
	slop = 18 * 3,          -- px a finger may wander and still count as still (18 pt at 3x)
	holdTime = 0.30,        -- s held still before a drag becomes the hold drag (box select)
	longPress = 0.55,       -- s held still before it becomes a right press
	twoFingerGrace = 0.09,  -- s to wait for a second finger before a one finger drag starts
	twoTapMaxTime = 0.30,   -- s both fingers may be down for a two finger tap
	twistDeadzone = 0.12,   -- rad of rotation before twist starts reporting
	pinchDeadzone = 0.06,   -- fraction of spread change before pinch starts reporting
}

local LEGACY = { drag = "left", long = true }

function Gestures.new(emit, config, classify)
	local self = setmetatable({}, Gestures)
	self.emit = emit
	self.classify = classify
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

	local st = self.state
	if st == "idle" then
		self.state = "pending"
		self.primary = id
		self.moved = false
		self.held = false
		self.profile = (self.classify and self.classify(x, y)) or LEGACY
		self.emit("hover", x, y)
	elseif self.count == 2 and (st == "pending" or st == "held") then
		self:startCamera(t)
	elseif self.count == 2 and st == "pan1" then
		-- a one finger pan turns into a two finger camera gesture
		self.emit("camend")
		self:startCamera(t)
		self.camMoved = true -- not a two finger tap
	end
	-- a finger landing during a drag, a right hold, a camera gesture or the
	-- wait-for-lift state changes nothing
end

function Gestures:startDrag(button)
	local f = self.fingers[self.primary]
	if button == "right" then
		self.state = "rhold"
		self.emit("rpress", f.x0, f.y0)
		self.emit("rdrag", f.x, f.y)
	else
		self.state = "ldrag"
		self.emit("lpress", f.x0, f.y0)
		self.emit("ldrag", f.x, f.y)
	end
end

function Gestures:startPan()
	local f = self.fingers[self.primary]
	self.state = "pan1"
	self.emit("camstart", f.x0, f.y0)
	self.emit("pan", f.x0, f.y0, f.x, f.y)
	self.panX, self.panY = f.x, f.y
end

function Gestures:move(id, x, y, t)
	local f = self.fingers[id]
	if not f then
		return
	end
	f.x, f.y = x, y
	local st = self.state
	local p = self.profile

	if (st == "pending" or st == "held") and id == self.primary then
		if not self.moved and dist(f.x0, f.y0, x, y) > self.cfg.slop then
			self.moved = true
		end
		if not self.moved then
			self.emit("hover", x, y)
		elseif st == "held" then
			self:startDrag(p.hold)
		elseif p.drag == "pan" then
			self:startPan()
		elseif p.drag == "hover" then
			self.emit("hover", x, y)
		elseif t - f.t0 >= self.cfg.twoFingerGrace then
			self:startDrag(p.drag)
		else
			self.emit("hover", x, y)
		end
	elseif st == "pan1" and id == self.primary then
		self.emit("pan", self.panX, self.panY, x, y)
		self.panX, self.panY = x, y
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

	if (st == "pending" or st == "held") and id == self.primary then
		if not self.moved then
			self.emit("tap", f.x0, f.y0)
		elseif st == "held" then
			self:startDrag(self.profile.hold)
			self.emit(self.state == "ldrag" and "lrelease" or "rrelease", f.x, f.y)
		elseif self.profile.drag == "pan" then
			self:startPan()
			self.emit("camend")
		elseif self.profile.drag ~= "hover" then
			-- moved past slop and lifted inside the grace: a flick, still a drag
			self:startDrag(self.profile.drag)
			if self.state == "ldrag" then
				self.emit("lrelease", f.x, f.y)
			else
				self.emit("rrelease", f.x, f.y)
			end
		end
		self.state = "lift"
	elseif st == "pan1" and id == self.primary then
		self.emit("camend")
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

-- call every frame: hold, long press, the deferred drag start and the camera
-- pair are all handled here
function Gestures:update(t)
	local st = self.state
	if st == "camera" and self.camDirty then
		self.camDirty = false
		self:cameraMove()
		return
	end
	if st ~= "pending" and st ~= "held" then
		return
	end
	local f = self.fingers[self.primary]
	if not f then
		return
	end
	local p = self.profile
	if self.moved then
		if st == "pending" and (p.drag == "left" or p.drag == "right") and t - f.t0 >= self.cfg.twoFingerGrace then
			self:startDrag(p.drag)
		end
		return
	end
	if p.long and t - f.t0 >= self.cfg.longPress then
		self.state = "rhold"
		self.emit("rarm", f.x, f.y)
		self.emit("rpress", f.x, f.y)
	elseif st == "pending" and p.hold and t - f.t0 >= self.cfg.holdTime then
		self.state = "held"
		self.emit("holdarm", f.x, f.y)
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
	elseif st == "camera" or st == "pan1" then
		self.emit("camend")
	end
	self.fingers = {}
	self.count = 0
	self.state = "idle"
	self.primary = nil
end

return Gestures
