-- Test aid (not shipped): stalls random frames, to shake out timing faults in the live tests.
-- Copy it into LuaUI/Widgets next to a test widget. StallRate (default 0.03) is the share of
-- frames stalled for 0.1 to 0.6 s, StallSeed seeds the draw (docs/touch-controls.md, Orders flake).
function widget:GetInfo()
	return { name = "Stall Probe", desc = "", author = "test", layer = -2000, enabled = true }
end
local seed = tonumber(Spring.GetConfigString("StallSeed", "0")) or 0
local rate = tonumber(Spring.GetConfigString("StallRate", "0.03")) or 0.03
local function busy(s)
	local t0 = Spring.GetTimer()
	while Spring.DiffTimers(Spring.GetTimer(), t0) < s do end
end
function widget:Initialize()
	math.randomseed(seed > 0 and seed or os.time())
end
function widget:Update()
	if Spring.GetGameFrame() > 200 and math.random() < rate then
		local s = 0.1 + math.random() * 0.5
		Spring.Echo(string.format("[orderstest] stall %.2f s at frame %d", s, Spring.GetGameFrame()))
		busy(s)
	end
end
