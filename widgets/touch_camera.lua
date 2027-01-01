-- Touch camera for BAR on iPhone: one and two finger pan, pinch zoom, two finger
-- tilt (pitch), twist rotate (v2 gestures, docs/mobile-ui-design.md), and an overhead
-- view while a building is being placed (BAR Mobile 0.24).
--
-- Driven by touch_input.lua through WG.touchCamera. Moves are collected as
-- they arrive and applied once per frame in Update, because several finger
-- events can land in one frame and screen rays still use last frame's camera.
--
-- Works with the "spring" camera (BAR's default) and the "ta" overhead
-- camera. Other camera modes are left alone.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Touch Camera",
		desc = "Two finger pan, pinch zoom and twist for phones",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = -1999999,
		enabled = true,
	}
end

local spGetCameraState = Spring.GetCameraState
local spSetCameraState = Spring.SetCameraState
local spTraceScreenRay = Spring.TraceScreenRay
local spGetGroundHeight = Spring.GetGroundHeight
local spGetCameraPosition = Spring.GetCameraPosition
local spGetPixelDir = Spring.GetPixelDir
local spSendCommands = Spring.SendCommands
local spGetConfigInt = Spring.GetConfigInt

local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ

-- pending moves since the last frame
local panFrom, panTo        -- {x, y} screen points
local zoomScale, zoomX, zoomY
local twist = 0
local twistX, twistY -- the finger centroid the twist turns about
local twistG         -- { gx, gz }: the ground point under the centroid when the twist began
local twistDirty     -- the camera turned last frame: bring twistG back under the centroid
local tiltPx = 0

local PI = math.pi
local RX_MIN, RX_MAX = PI * 0.51, PI * 0.99 -- the spring controller's own clamp

-- Zoom tilt: the spring camera's pitch follows its distance, flatter close in
-- and closer to overhead far out. Applied as a change, so a tilt the player set by
-- hand is kept as an offset. Off by default from BAR Mobile 0.24 (TouchZoomTilt 1 turns
-- it on): BAR's spring camera keeps its pitch when zooming, and in testing zooming
-- in toward a side view made buildings impossible to place.
local TILT_NEAR_DIST, TILT_FAR_DIST = 600, 4000
local TILT_NEAR_RX, TILT_FAR_RX = PI * 0.70, PI * 0.86
local function zoomPitch(d)
	if d <= TILT_NEAR_DIST then return TILT_NEAR_RX end
	if d >= TILT_FAR_DIST then return TILT_FAR_RX end
	local f = math.log(d / TILT_NEAR_DIST) / math.log(TILT_FAR_DIST / TILT_NEAR_DIST)
	return TILT_NEAR_RX + (TILT_FAR_RX - TILT_NEAR_RX) * f
end

local function clampRx(rx)
	if rx < RX_MIN then return RX_MIN end
	if rx > RX_MAX then return RX_MAX end
	return rx
end

-- the ground point under a screen point. Off the map edge the ray hits
-- nothing, so fall back to the plane at height 0; without it a pinch or pan
-- that starts past the edge would not move about the fingers.
local function groundAt(x, y)
	local kind, pos = spTraceScreenRay(x, y, true)
	if kind == "ground" and pos then
		return pos[1], pos[3]
	end
	local cx, cy, cz = spGetCameraPosition()
	local dx, dy, dz = spGetPixelDir(x, y)
	if cy and dy and dy < -1e-4 then
		local t = -cy / dy
		return cx + dx * t, cz + dz * t
	end
	return nil
end

local function clampTarget(cs)
	if cs.px < 0 then cs.px = 0 elseif cs.px > mapX then cs.px = mapX end
	if cs.pz < 0 then cs.pz = 0 elseif cs.pz > mapZ then cs.pz = mapZ end
	cs.py = spGetGroundHeight(cs.px, cs.pz)
end

local function supported(cs)
	return cs.name == "spring" or cs.name == "ta"
end

-- keep the ground point that was under (x0, y0) under (x1, y1)
local function applyPan(x0, y0, x1, y1)
	local ax, az = groundAt(x0, y0)
	local bx, bz = groundAt(x1, y1)
	if not (ax and bx) then
		return
	end
	local cs = spGetCameraState()
	if not supported(cs) then
		return
	end
	cs.px = cs.px + (ax - bx)
	cs.pz = cs.pz + (az - bz)
	clampTarget(cs)
	spSetCameraState(cs, 0)
end

-- zoom about the ground point under the fingers: scaling the camera about that
-- point keeps it fixed on screen (exact on flat ground)
local function applyZoom(scale, x, y)
	local cs = spGetCameraState()
	if not supported(cs) or scale <= 0 then
		return
	end
	local field = (cs.name == "spring") and "dist" or "height"
	local before = cs[field]
	if not before or before <= 0 then
		return
	end
	cs[field] = before / scale
	spSetCameraState(cs, 0)

	-- the camera tilts as it zooms (spring camera only: "ta" has its own angle)
	if cs.name == "spring" and cs.rx and spGetConfigInt("TouchZoomTilt", 0) == 1 then
		local now = spGetCameraState()
		now.rx = clampRx(now.rx + zoomPitch(now.dist) - zoomPitch(before))
		spSetCameraState(now, 0)
	end

	-- the controller clamps the distance; use what it kept
	cs = spGetCameraState()
	local k = cs[field] / before
	local gx, gz = groundAt(x, y)
	if gx and k ~= 1 then
		cs.px = gx + (cs.px - gx) * k
		cs.pz = gz + (cs.pz - gz) * k
		clampTarget(cs)
		spSetCameraState(cs, 0)
	end
end

-- fingers moving up flatten the view toward the horizon, down looks overhead
local overhead -- { rx = pitch to go back to, tilted = the player tilted while placing }
local function applyTilt(dy)
	if overhead then
		overhead.tilted = true
	end
	local cs = spGetCameraState()
	local _, vsy = Spring.GetViewGeometry()
	if cs.name == "spring" and cs.rx then
		cs.rx = clampRx(cs.rx - dy / vsy * 1.2)
		spSetCameraState(cs, 0)
	elseif cs.name == "ta" and cs.angle then
		cs.angle = math.max(0.01, math.min(PI * 0.5, cs.angle + dy / vsy * 1.2))
		spSetCameraState(cs, 0)
	end
end

-- Rotation is gated by the recogniser (TouchCameraRotate, on by default from BAR Mobile
-- 0.22). The spring camera turns about its target, the middle of the view; a twist turns
-- about the fingers, as a phone map does. So the ground point under the finger centroid
-- is remembered, and on the next frame (once the new camera is in the screen rays) the
-- camera pans to put it back under the centroid. TouchTwistSign -1 flips the direction.
local function applyTwist(radians, x, y)
	local cs = spGetCameraState()
	if cs.name ~= "spring" then
		return
	end
	if x and not twistG then
		local gx, gz = groundAt(x, y)
		if gx then
			twistG = { gx, gz }
		end
	end
	local sign = spGetConfigInt("TouchTwistSign", 1)
	cs.ry = cs.ry + radians * sign
	spSetCameraState(cs, 0)
	twistDirty = x ~= nil
end

local function applyPivot()
	if not (twistDirty and twistG and twistX) then
		return
	end
	twistDirty = false
	local gx, gz = twistG[1], twistG[2]
	local sx, sy = Spring.WorldToScreenCoords(gx, spGetGroundHeight(gx, gz), gz)
	if sx then
		applyPan(sx, sy, twistX, twistY)
	end
end

local api = {}

function api.begin(cx, cy)
	spSendCommands({ "trackoff" })
	panFrom, panTo = nil, nil
	zoomScale = nil
	twist = 0
	twistG, twistDirty = nil, false
	tiltPx = 0
end

function api.pan(x0, y0, x1, y1)
	if not panFrom then
		panFrom = { x0, y0 }
	end
	panTo = { x1, y1 }
end

function api.zoom(scale, x, y)
	zoomScale = (zoomScale or 1) * scale
	zoomX, zoomY = x, y
end

function api.rotate(radians, cx, cy)
	twist = twist + radians
	twistX, twistY = cx, cy
end

function api.tilt(dy)
	tiltPx = tiltPx + dy
end

-- north up again (the minimap's north marker)
function api.resetRotation()
	local cs = spGetCameraState()
	if cs.name == "spring" and cs.ry and cs.ry ~= 0 then
		cs.ry = 0
		spSetCameraState(cs, 0.3)
	end
end

-- Overhead while placing (BAR Mobile 0.24, TouchBuildOverhead, on by default): a building
-- armed turns the spring camera to look nearly straight down, as BAR's overhead camera
-- does, so footprints and the build grid read true; disarming puts the pitch back, unless
-- the player tilted by hand meanwhile. The pitch eases over a quarter second.
local OVERHEAD_RX = PI * 0.94
function api.setOverhead(on)
	local cs = spGetCameraState()
	if cs.name ~= "spring" or not cs.rx then
		overhead = nil
		return
	end
	if on then
		if spGetConfigInt("TouchBuildOverhead", 1) ~= 1 then
			return
		end
		if not overhead then
			overhead = { rx = cs.rx, tilted = false }
		end
		if cs.rx < OVERHEAD_RX then
			cs.rx = OVERHEAD_RX
			spSetCameraState(cs, 0.25)
		end
	elseif overhead then
		local back = overhead
		overhead = nil
		if not back.tilted and back.rx < OVERHEAD_RX then
			cs.rx = clampRx(back.rx)
			spSetCameraState(cs, 0.25)
		end
	end
end

function api.overhead()
	return overhead ~= nil
end

-- the camera's turn from north, radians (0 = north up), for the minimap marker
function api.rotation()
	local cs = spGetCameraState()
	return cs.name == "spring" and cs.ry or 0
end

function api.finish()
	-- whatever is still pending goes out on the next Update
end

function widget:Update()
	applyPivot()
	if panFrom and panTo then
		applyPan(panFrom[1], panFrom[2], panTo[1], panTo[2])
		panFrom, panTo = nil, nil
	end
	if zoomScale then
		applyZoom(zoomScale, zoomX, zoomY)
		zoomScale = nil
	end
	if twist ~= 0 then
		applyTwist(twist, twistX, twistY)
		twist = 0
	end
	if tiltPx ~= 0 then
		applyTilt(tiltPx)
		tiltPx = 0
	end
end

function widget:Initialize()
	WG.touchCamera = api
end

function widget:Shutdown()
	WG.touchCamera = nil
end
