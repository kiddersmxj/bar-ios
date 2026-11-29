-- Touch camera for BAR on iPhone: two finger pan, pinch zoom, twist rotate.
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

local function applyTwist(radians)
	if spGetConfigInt("TouchTwist", 1) == 0 then
		return
	end
	local cs = spGetCameraState()
	if cs.name ~= "spring" then
		return
	end
	-- sign still to be checked on a device: TouchTwistSign = -1 flips it
	local sign = spGetConfigInt("TouchTwistSign", 1)
	cs.ry = cs.ry + radians * sign
	spSetCameraState(cs, 0)
end

local api = {}

function api.begin(cx, cy)
	spSendCommands({ "trackoff" })
	panFrom, panTo = nil, nil
	zoomScale = nil
	twist = 0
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

function api.rotate(radians)
	twist = twist + radians
end

function api.finish()
	-- whatever is still pending goes out on the next Update
end

function widget:Update()
	if panFrom and panTo then
		applyPan(panFrom[1], panFrom[2], panTo[1], panTo[2])
		panFrom, panTo = nil, nil
	end
	if zoomScale then
		applyZoom(zoomScale, zoomX, zoomY)
		zoomScale = nil
	end
	if twist ~= 0 then
		applyTwist(twist)
		twist = 0
	end
end

function widget:Initialize()
	WG.touchCamera = api
end

function widget:Shutdown()
	WG.touchCamera = nil
end
