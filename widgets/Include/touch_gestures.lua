-- Touch gesture recogniser for BAR on iPhone (v2 gestures, docs/mobile-ui-design.md,
-- Map gestures).
--
-- Pure Lua 5.1, no Spring calls, so it can be tested off the engine
-- (see widgets/tests/touch_gestures_test.lua). The touch_input widget feeds it
-- finger events and a clock, and turns what it emits into emulated mouse input,
-- armed order shapes and camera moves.
--
-- Coordinates are Lua screen pixels (origin bottom left), times are seconds.
--
-- The rule: how many fingers and whether the first one waited decide
-- everything. A gesture is classified once, in its first `slop` of movement
-- (10 pt) or `holdTime` (0.3 s), and does not change until every finger lifts.
--
-- What a one finger touch does depends on where it lands and what is armed, so
-- at touch-down the recogniser asks classify(x, y) for a profile:
--   drag   what moving the finger does at once:
--            "pan"    move the camera (the map, nothing armed)
--            "left"   left drag after the two finger grace: an armed order
--                     being drawn, a slider, the minimap
--            "right"  right drag after the grace (legacy formation line)
--            "hover"  move the cursor only (a build ghost follows the finger)
--   hold   what moving after a still hold of holdTime does: "left" (box
--          select on the map, a row of buildings with a ghost) or nil
--   long   true: still for longPress gives a right press (legacy; the v2 map
--          has no long press)
-- With no classify every touch gets { drag = "left", long = true }.
--
-- Two fingers, decided in their first `slop` of movement:
--   "zoompan"  the centroid pans and the spread zooms; a twist of twistLock
--              (12 degrees) from the start then also rotates, if cfg.rotate
-- A second finger that lands during a one finger pan, within panJoin (0.35 s) of
-- the pan starting, turns it into a two finger gesture: people rarely put both
-- fingers of a twist or pinch down in the same instant.
--   "tilt"     both fingers moving the same way vertically with steady
--              spacing: the centroid's vertical movement tilts
--
-- Emitted events, as emit(kind, ...):
--   "hover", x, y            move the cursor without pressing
--   "tap", x, y              a touch that ended without moving
--   "holdarm", x, y          still for holdTime: the next move is a hold drag
--   "lpress", x, y           left drag starts (box, drawn order, row)
--   "ldrag", x, y            left drag moved
--   "lrelease", x, y         left drag over
--   "rarm", x, y             long press threshold reached (draw feedback)
--   "rpress", x, y           right button down (long press, or a right drag)
--   "rdrag", x, y            right button held, moved (formation line)
--   "rrelease", x, y         right button up
--   "camstart", cx, cy       camera gesture begins (one finger pan or two fingers)
--   "pan", x0, y0, x1, y1    the finger, or the two finger centroid, moved
--   "pinch", scale, cx, cy   finger spread changed by factor scale (>1 = apart)
--   "twist", radians, cx, cy finger pair rotated (counter clockwise positive)
--   "tilt", dy               the pair moved dy px vertically in tilt mode
--   "camlock", mode          the two finger gesture was classified ("zoompan", "tilt")
--   "camend"                 camera gesture over
--   "twotap", cx, cy, ax, ay, bx, by   two fingers down and up without moving; the
--                            centroid, then each finger where it landed

local Gestures = {}
Gestures.__index = Gestures

local sqrt, atan2, pi, abs = math.sqrt, math.atan2, math.pi, math.abs

local DEFAULTS = {
	slop = 10 * 3,          -- px a gesture has to classify itself (10 pt at 3x)
	stillSlop = 6 * 3,      -- px a finger may wander and still start a hold (6 pt)
	holdTime = 0.30,        -- s held still before a drag becomes the hold drag (box select)
	longPress = 0.55,       -- s held still before it becomes a right press (legacy profiles)
	twoFingerGrace = 0.09,  -- s to wait for a second finger before a one finger draw starts
	twoTapMaxTime = 0.30,   -- s both fingers may be down for a two finger tap
	twistLock = 12 * pi / 180, -- rad of twist before rotation starts (25 until BAR Mobile 0.22)
	panJoin = 0.35,         -- s after a one finger pan starts in which a second finger joins it
	pinchDeadzone = 0.04,   -- fraction of spread change before zoom starts reporting
	rotate = false,         -- two finger rotation on (Settings; off by default)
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
	self.fingers = {}   -- id -> {x, y, x0, y0, t0, far}
	self.count = 0
	self.state = "idle"
	return self
end

Gestures.DEFAULTS = DEFAULTS

local function dist(ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	return sqrt(dx * dx + dy * dy)
end

local function wrapAngle(a)
	while a > pi do a = a - 2 * pi end
	while a < -pi do a = a + 2 * pi end
	return a
end

-- the two fingers driving a camera gesture, in a stable order
function Gestures:pair()
	return self.fingers[self.camA], self.fingers[self.camB]
end

function Gestures:pairGeometry()
	local fa, fb = self:pair()
	local cx, cy = (fa.x + fb.x) * 0.5, (fa.y + fb.y) * 0.5
	local spread = dist(fa.x, fa.y, fb.x, fb.y)
	local angle = atan2(fb.y - fa.y, fb.x - fa.x)
	return cx, cy, spread, angle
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
	self.camMode = nil
	local fa, fb = self:pair()
	-- measure the pair from where each finger is now, not where it landed
	fa.cx0, fa.cy0, fb.cx0, fb.cy0 = fa.x, fa.y, fb.x, fb.y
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
	self.fingers[id] = { x = x, y = y, x0 = x, y0 = y, t0 = t, far = 0 }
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
		-- the first finger has not classified yet: two fingers it is
		self:startCamera(t)
	elseif self.count == 2 and st == "pan1" and self.panT0 and t - self.panT0 <= self.cfg.panJoin then
		-- a one finger pan that just started: the second finger of a twist or pinch
		-- landing a moment late. The pan has only moved the camera, so hand over.
		self.emit("camend")
		self:startCamera(t)
	end
	-- a finger landing once a gesture is decided (pan, box, a drawn order, a
	-- right hold, a camera gesture, the wait for the last lift) changes nothing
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

function Gestures:startPan(t)
	local f = self.fingers[self.primary]
	self.state = "pan1"
	self.panT0 = t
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
	local d = dist(f.x0, f.y0, x, y)
	if d > f.far then
		f.far = d
	end
	local st = self.state
	local p = self.profile

	if (st == "pending" or st == "held") and id == self.primary then
		if not self.moved and d > self.cfg.slop then
			self.moved = true
		end
		if not self.moved then
			self.emit("hover", x, y)
		elseif st == "held" then
			self:startDrag(p.hold)
		elseif p.drag == "pan" then
			self:startPan(t)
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

-- classify a two finger gesture once either finger has moved `slop`
function Gestures:classifyCamera()
	local fa, fb = self:pair()
	local ax, ay = fa.x - fa.cx0, fa.y - fa.cy0
	local bx, by = fb.x - fb.cx0, fb.y - fb.cy0
	local _, _, spread = self:pairGeometry()
	local dSpread = abs(spread - self.camSpread0)
	-- Both fingers going the same way up or down, mostly vertically, spacing steady, as a
	-- maps app reads a two finger pitch. Judged on the pair's centre: real fingers on the
	-- phone never move in step, so until 0.24 a test per finger (the slower one at least
	-- half the slop, each 1.5 times as vertical as sideways, spread within 0.4 of the
	-- slower one's movement) rarely passed, and the drag zoomed and panned instead.
	local dcx, dcy = (ax + bx) * 0.5, (ay + by) * 0.5
	local slow, fast = math.min(abs(ay), abs(by)), math.max(abs(ay), abs(by))
	if ay * by > 0 and slow >= 0.3 * fast
		and abs(dcy) > self.cfg.slop * 0.4
		and abs(dcy) > 1.5 * abs(dcx)
		and dSpread < 0.5 * abs(dcy) then
		return "tilt"
	end
	return "zoompan"
end

function Gestures:cameraMove()
	local cfg = self.cfg
	local cx, cy, spread, angle = self:pairGeometry()
	local fa, fb = self:pair()

	if not self.camMoved then
		if dist(fa.cx0, fa.cy0, fa.x, fa.y) > cfg.slop or dist(fb.cx0, fb.cy0, fb.x, fb.y) > cfg.slop then
			self.camMoved = true
			self.camMode = self:classifyCamera()
			self.emit("camlock", self.camMode)
			-- report from the classification point on, so the first 10 pt
			-- (spent deciding) are not lost: pan and zoom catch up at once
		else
			return
		end
	end

	if self.camMode == "tilt" then
		if cy ~= self.camCy then
			self.emit("tilt", cy - self.camCy)
			self.camCx, self.camCy = cx, cy
		end
		return
	end

	if cx ~= self.camCx or cy ~= self.camCy then
		self.emit("pan", self.camCx, self.camCy, cx, cy)
		self.camCx, self.camCy = cx, cy
	end

	if not self.pinching and self.camSpread0 > 0
		and abs(spread / self.camSpread0 - 1) > cfg.pinchDeadzone then
		self.pinching = true
	end
	if self.pinching and self.camSpread > 0 and spread > 0 and spread ~= self.camSpread then
		self.emit("pinch", spread / self.camSpread, cx, cy)
		self.camSpread = spread
	end

	if cfg.rotate and not self.twisting and abs(wrapAngle(angle - self.camAngle0)) > cfg.twistLock then
		self.twisting = true
		self.camAngle = angle -- rotation starts here, without a jump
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
			self:startPan(t)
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
		self.emit("camend")
		if not self.camMoved and t - self.camT0 <= self.cfg.twoTapMaxTime then
			-- with each finger's point: a two finger tap with a building armed fills the
			-- block between them (BAR Mobile 0.24)
			local fa, fb = self:pair()
			self.emit("twotap", self.camCx0, self.camCy0, fa and fa.cx0, fa and fa.cy0, fb and fb.cx0, fb and fb.cy0)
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
	elseif st == "pending" and p.hold and f.far <= self.cfg.stillSlop and t - f.t0 >= self.cfg.holdTime then
		self.state = "held"
		self.emit("holdarm", f.x, f.y)
	end
end

-- what the touch in progress is, for the API and the feedback drawing
function Gestures:phase()
	local st = self.state
	if st == "pan1" then return "pan" end
	if st == "camera" then return "camera" end
	if st == "ldrag" or st == "rhold" then return "drag" end
	if st == "held" then return "held" end
	if st == "pending" then return "pending" end
	return "idle"
end

-- drop everything, for example when the app loses focus. discard: the system cancelled
-- the touch, so a left drag ends with "lcancel" (its owner drops it) instead of "lrelease"
function Gestures:cancel(discard)
	local st = self.state
	local f = self.primary and self.fingers[self.primary]
	if st == "ldrag" and f then
		self.emit(discard and "lcancel" or "lrelease", f.x, f.y)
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
