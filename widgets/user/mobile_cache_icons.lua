-- Mobile Cache Icons: BAR's Cache Icons for a phone, as a user widget.
--
-- BAR's Cache Icons loads every unit's picture in the first minute, about 1200 textures,
-- 0.4 GB in game on the Mac with BC hidden (docs/graphics.md, LuaUI memory). This one takes
-- its place (GetInfo replaces) and loads only the start units' build options at frame 0;
-- the rest load when a menu first shows them. It replaces game/overrides' copy of
-- gui_cache_icons.lua on the user widget path (docs/touch-controls.md, Touch as BAR user
-- widgets).

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mobile Cache Icons",
		desc = "Loads only the start units' pictures at the start, in place of BAR's Cache Icons",
		author = "kiddersmxj",
		date = "2026-12-29",
		license = "GNU GPL, v2 or later",
		layer = -9999999,
		enabled = true,
		replaces = "Cache Icons",
	}
end

local iconTypes = require("gamedata/icontypes")

local function startBuildOptions()
	local list = Spring.GetTeamRulesParam(Spring.GetLocalTeamID(), "validStartUnits")
		or Spring.GetGameRulesParam("validStartUnits")
		or ""
	local out = {}
	for s in string.gmatch(list, "[^|]+") do
		local def = UnitDefs[tonumber(s) or -1]
		if def then
			out[def.id] = true
			for _, optionID in pairs(def.buildOptions) do
				out[optionID] = true
			end
		end
	end
	return out
end

function widget:Initialize()
	if Spring.GetGameFrame() > 0 then
		widgetHandler:RemoveWidget()
	end
end

function widget:DrawScreen()
	widgetHandler:RemoveWidget()
	if Spring.GetGameFrame() > 0 then
		return
	end
	local vsx = Spring.GetViewGeometry()
	local bitmaps = {}
	local count = 0
	gl.Translate(-vsx, 0, 0)
	gl.Color(1, 1, 1, 0.001)
	for id in pairs(startBuildOptions()) do
		gl.Texture("#" .. id)
		local icon = iconTypes[UnitDefs[id].iconType]
		local bitmap = icon and icon.bitmap
		if bitmap and not bitmaps[bitmap] then
			bitmaps[bitmap] = true
			gl.Texture(":l:" .. bitmap)
		end
		count = count + 1
	end
	gl.Color(1, 1, 1, 1)
	gl.Texture(false)
	gl.Translate(vsx, 0, 0)
	Spring.Echo("Mobile Cache Icons: " .. count .. " start pictures loaded")
end
