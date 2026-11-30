-- mem_log.lua: test widget for the phone memory budget (docs/graphics.md).
-- Every 2 s writes one line to LuaUI/Config/bar-memlog.txt:
-- frame units features luaui_kb all_kb unsynced_kb synced_kb projectiles
function widget:GetInfo()
	return { name = "Mem Log", desc = "Lua heap and object counts for the memory budget", layer = 0, enabled = true }
end

local f
local last = 0

function widget:Initialize()
	f = io.open("LuaUI/Config/bar-memlog.txt", "a")
end

function widget:Update()
	local now = Spring.GetTimer()
	if last ~= 0 and Spring.DiffTimers(now, last) < 2 then return end
	last = now
	if not f then return end
	local own, _, all, _, uns, _, syn = Spring.GetLuaMemUsage()
	local proj = Spring.GetProjectilesInRectangle(0, 0, Game.mapSizeX, Game.mapSizeZ)
	f:write(string.format("%d %d %d %d %d %d %d %d\n", Spring.GetGameFrame(), #Spring.GetAllUnits(), #Spring.GetAllFeatures(),
		own, all, uns, syn, proj and #proj or -1))
	f:flush()
	-- one screenshot in each bench segment, to check the world still draws
	local fr = Spring.GetGameFrame()
	if (fr > 9600 and fr < 20000 and not shot1) or (fr > 63600 and not shot2) then
		if fr > 63600 then shot2 = true else shot1 = true end
		Spring.SendCommands("screenshot png")
	end
end

function widget:Shutdown()
	if f then f:close() end
end
