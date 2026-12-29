-- Mobile Minimap: BAR's Minimap inside the phone's safe area, as a user widget.
--
-- Takes the place of BAR's Minimap (GetInfo replaces) and keeps its WG.minimap interface,
-- so Mobile HUD can put the map in its own frame (setExternalFrame) and BAR's options and
-- player list read its height. Without a frame the map sits in the top left corner moved
-- in by the safe area (Dynamic Island, rounded corner), which game/overrides' copy of
-- gui_minimap.lua did for the overlay. A tap on the map arrives as a mouse press from the
-- engine (touch to mouse where LuaUI IsAbove) and moves the camera there.
-- Docs: docs/touch-controls.md, Touch as BAR user widgets.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Minimap",
		desc = "The minimap inside the phone's safe area, in place of BAR's Minimap",
		author = "kiddersmxj",
		date = "2026-12-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		replaces = "Minimap",
	}
end

local mathFloor = math.floor
local mathMin = math.min
local isInRect = math.isInRect

local mmUtils = require("luaui/Include/minimap_utils")
local minimapToWorld = mmUtils.minimapToWorld
local getRotation = mmUtils.getCurrentMiniMapRotationOption
local ROTATION = mmUtils.ROTATION

local mobileSafe = VFS.Include(LUAUI_DIRNAME .. "Include/mobile_safe.lua")

local MAX_WIDTH_FRACTION = 0.25
local maxAllowedHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
local leftClickMove = Spring.GetConfigInt("MinimapLeftClickMove", 1) == 1
local baseIconScale = Spring.GetConfigFloat("MinimapIconScale", 3.5)

local vsx, vsy, _, vpy = Spring.GetViewGeometry()
local ratio = Game.mapX / Game.mapY
local lastRot = -1
local safe = mobileSafe.get()
local rect = { 0, 0, 0, 0 } -- the background frame
local mapRect = { 0, 0, 0, 0 } -- the map itself
local usedHeight = 0
local externalFrame -- { l, b, r, t, outerHeight } from another widget (Mobile HUD)
local oldGeometry
local dlistBackground, dlistGuishader
local minimized, maximized = false, false
local dragging = false
local sinceGeometry, sinceStart = 0, 0
local lastIconScale

local function clearBackground()
	if dlistBackground then
		gl.DeleteList(dlistBackground)
		dlistBackground = nil
	end
	if WG.FlowUI and WG.FlowUI.guishaderDeleteDlist then
		WG.FlowUI.guishaderDeleteDlist("minimap")
	end
	dlistGuishader = nil
end

local function sendGeometry()
	Spring.SendCommands(
		string.format(
			"minimap geometry %i %i %i %i",
			mapRect[1],
			vsy - mapRect[4],
			mapRect[3] - mapRect[1],
			mapRect[4] - mapRect[2]
		)
	)
end

local function layout()
	vsx, vsy, _, vpy = Spring.GetViewGeometry()
	safe = mobileSafe.get()
	local flow = WG.FlowUI
	local pad = flow and flow.elementPadding or 0
	local margin = flow and flow.elementMargin or 0

	local maxWidthFraction = MAX_WIDTH_FRACTION
	if WG.topbar and WG.topbar.GetPosition then
		local area = WG.topbar.GetPosition()
		if area and area[1] then
			maxWidthFraction = mathMin(MAX_WIDTH_FRACTION, (area[1] - safe.left - margin * 6) / vsx)
		end
	end
	local maxWidth = mathMin(maxAllowedHeight * ratio, maxWidthFraction * (vsx / vsy))
	local maxHeight = maxAllowedHeight
	if maxWidth >= maxWidthFraction * (vsx / vsy) then
		maxHeight = maxWidth / ratio
	end
	local w, h = mathFloor(maxWidth * vsy), mathFloor(maxHeight * vsy)

	clearBackground()
	if externalFrame then
		local f = externalFrame
		rect = { f.l, f.b, f.r, f.t }
		mapRect = { mathFloor(f.l), mathFloor(f.b), mathFloor(f.r), mathFloor(f.t) }
		usedHeight = f.outerHeight
	else
		-- the map starts a padding in from the frame once the frame is off the screen edge
		local inset = safe.left > 0 and pad or 0
		rect = { safe.left, vsy - safe.top - h - pad, safe.left + w + pad + inset, vsy - safe.top }
		mapRect = { rect[1] + inset, rect[2] + pad, rect[1] + inset + w, rect[4] }
		usedHeight = h + pad + safe.top
	end
	sendGeometry()
end

local function drawBackground()
	local flow = WG.FlowUI
	if externalFrame or not (flow and flow.Draw and flow.Draw.Element) then
		return
	end
	if not dlistBackground then
		dlistBackground = gl.CreateList(function()
			-- a corner is round once the frame is off the screen edge there
			flow.Draw.Element(
				rect[1], rect[2], rect[3], rect[4],
				(safe.left > 0 and safe.top > 0) and 1 or 0,
				safe.top > 0 and 1 or 0,
				1,
				safe.left > 0 and 1 or 0
			)
		end)
		if flow.guishaderCheckDlist then
			dlistGuishader = flow.guishaderCheckDlist(dlistGuishader, "minimap", function()
				flow.Draw.RectRound(rect[1], rect[2], rect[3], rect[4], flow.elementCorner)
			end, true)
		end
	end
	gl.CallList(dlistBackground)
end

function widget:Initialize()
	oldGeometry = Spring.GetMiniMapGeometry()
	gl.SlaveMiniMap(true)
	layout()
	if Spring.GetConfigInt("MinimapMinimize", 0) == 1 then
		Spring.SendCommands("minimap minimize 1")
	end

	WG.minimap = {
		owner = "Mobile Minimap",
		getHeight = function()
			return usedHeight
		end,
		-- l, b, r, t: the map's screen rect; outerHeight: how far down from the screen's top
		-- the frame reaches. No arguments: back to its own place and background.
		setExternalFrame = function(l, b, r, t, outerHeight)
			if l then
				externalFrame = { l = l, b = b, r = r, t = t, outerHeight = outerHeight or (vsy - b) }
			elseif externalFrame then
				externalFrame = nil
			else
				return
			end
			layout()
		end,
		getMaxHeight = function()
			return mathFloor(maxAllowedHeight * vsy), maxAllowedHeight
		end,
		setMaxHeight = function(value)
			Spring.SetConfigFloat("MinimapMaxHeight", value)
			maxAllowedHeight = value
			layout()
		end,
		getLeftClickMove = function()
			return leftClickMove
		end,
		setLeftClickMove = function(value)
			leftClickMove = value
			Spring.SetConfigInt("MinimapLeftClickMove", value and 1 or 0)
		end,
		setBaseIconScale = function(value)
			baseIconScale = value
		end,
	}
end

function widget:Shutdown()
	clearBackground()
	gl.SlaveMiniMap(false)
	Spring.SendCommands("minimap unitsize " .. baseIconScale)
	if oldGeometry then
		Spring.SendCommands("minimap geometry " .. oldGeometry)
	end
	WG.minimap = nil
end

function widget:ViewResize()
	layout()
end

function widget:GameStart()
	layout()
end

function widget:Update(dt)
	local rot = getRotation()
	if rot ~= lastRot then
		lastRot = rot
		if rot == ROTATION.DEG_90 or rot == ROTATION.DEG_270 then
			ratio = Game.mapY / Game.mapX
		else
			ratio = Game.mapX / Game.mapY
		end
		layout()
		return
	end
	-- BAR's top bar and FlowUI settle over the first seconds
	if sinceStart < 2 then
		sinceStart = sinceStart + dt
		if sinceStart >= 2 then
			layout()
		end
	end
	sinceGeometry = sinceGeometry + dt
	if sinceGeometry < 0.25 then
		return
	end
	sinceGeometry = 0

	local cfgHeight = Spring.GetConfigFloat("MinimapMaxHeight", 0.32)
	if cfgHeight ~= maxAllowedHeight then
		maxAllowedHeight = cfgHeight
		layout()
	end
	_, _, _, _, minimized, maximized = Spring.GetMiniMapGeometry()
	if minimized or maximized then
		return
	end
	-- the engine resets the geometry on some commands, so it goes back in four times a second
	sendGeometry()

	-- fewer and smaller icons with many units, a little larger on a dense screen (as BAR)
	local units = #Spring.GetAllUnits()
	local density = 1 - 0.5 * mathMin(units / 18000, 1)
	local resBoost = 1 + 0.18 * mathMin(math.max((vsy - 1080) / (2880 - 1080), 0), 1)
	local scale = baseIconScale * density * resBoost
	if scale ~= lastIconScale then
		lastIconScale = scale
		Spring.SendCommands("minimap unitsize " .. scale)
	end
end

function widget:DrawScreen()
	if minimized or maximized then
		clearBackground()
	else
		drawBackground()
	end
	gl.DrawMiniMap()
end

function widget:IsAbove(x, y)
	if minimized or maximized or Spring.IsGUIHidden() then
		return false
	end
	return isInRect(x, y, rect[1], rect[2], rect[3], rect[4])
end

function widget:MousePress(x, y, button)
	if minimized or Spring.IsGUIHidden() or not isInRect(x, y, rect[1], rect[2], rect[3], rect[4]) then
		return false
	end
	if WG.chat and WG.chat.isMapDrawActive and WG.chat.isMapDrawActive() then
		return false
	end
	local cmd = Spring.GetActiveCommand()
	if cmd and cmd ~= 0 then
		return false -- an armed order goes to the engine minimap as a target
	end
	if not isInRect(x, y, mapRect[1], mapRect[2], mapRect[3], mapRect[4]) then
		return true -- the frame
	end
	if button == 1 and leftClickMove then
		local px, py, pz = minimapToWorld(x, y, vpy)
		if py then
			dragging = true
			Spring.SetCameraTarget(px, py, pz, 0.2)
			return true
		end
	end
	return false
end

function widget:MouseMove(x, y)
	if dragging then
		local px, py, pz = minimapToWorld(x, y, vpy)
		if py then
			Spring.SetCameraTarget(px, py, pz, 0.04)
		end
	end
end

function widget:MouseRelease()
	dragging = false
end
