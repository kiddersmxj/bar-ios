-- Spike helper: logs FPS, takes screenshots at set wall times, then quits.
function widget:GetInfo()
	return { name = "Spike Capture", desc = "FPS log, screenshots, quit", author = "bar spike",
		layer = 0, enabled = true, handler = true }
end

local t0 = nil
-- SpikeShots = 0 in the config skips the screenshots.
local shots = (Spring.GetConfigInt("SpikeShots", 1) ~= 0) and { 40, 70 } or {}
local quitAt = 90
local nextLog = 0
local samples = {}

function widget:Initialize()
	t0 = Spring.GetTimer()
	Spring.Echo("[spike] capture widget loaded")
	Spring.SendCommands("setmaxspeed 20", "setspeed 1")
end

function widget:Update()
	local t = Spring.DiffTimers(Spring.GetTimer(), t0)
	if t >= nextLog then
		local fps = Spring.GetFPS()
		samples[#samples + 1] = fps
		Spring.Echo(string.format("[spike] t=%.0f fps=%d frame=%d", t, fps, Spring.GetGameFrame()))
		nextLog = nextLog + 5
	end
	if shots[1] and t >= shots[1] then
		table.remove(shots, 1)
		Spring.SendCommands("screenshot png")
		Spring.Echo("[spike] screenshot")
	end
	if t >= quitAt then
		Spring.Echo("[spike] quitting")
		Spring.SendCommands("quitforce")
		quitAt = math.huge
	end
end
