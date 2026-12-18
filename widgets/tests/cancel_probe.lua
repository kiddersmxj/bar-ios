-- Touch cancel probe, for the app's test touches in the Simulator (docs/touch-controls.md,
-- Touch cancel). Not part of BAR Mobile: copy it to the write dir's LuaUI/Widgets/
-- (offline-run.sh PROBE=...). Once the game runs it gives 6 Pawns and 4 Rocketeers by
-- cheat, selects all 10 and logs where the Pawn card is, as fractions of the view. Then
-- it logs every change to the selection and puts the 10 back 4 s later, so each test
-- touch (-BarTestTaps) starts from the same state. Lines start with "[cancel]".

function widget:GetInfo()
	return { name = "Cancel Probe", desc = "", author = "test", layer = 0, enabled = true }
end

local units -- the 10 given
local ready, lastKey, resetAt
local nextPos = 0

local function log(fmt, ...)
	Spring.Echo("[cancel] " .. string.format(fmt, ...))
end

local function key()
	local pw, rk = 0, 0
	for _, u in ipairs(Spring.GetSelectedUnits()) do
		local n = UnitDefs[Spring.GetUnitDefID(u)].name
		if n == "armpw" then pw = pw + 1 elseif n == "armrock" then rk = rk + 1 end
	end
	return string.format("sel %d pawns %d rockets %d", pw + rk, pw, rk)
end

local function setup()
	local com
	for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		local ud = UnitDefs[Spring.GetUnitDefID(u)]
		if ud and ud.customParams and ud.customParams.iscommander then com = u end
	end
	if not com then return end
	local cx, cy, cz = Spring.GetUnitPosition(com)
	Spring.SendCommands("cheat 1")
	Spring.SendCommands(string.format("give 6 armpw @%d,%d,%d", cx + 250, cy, cz - 80))
	Spring.SendCommands(string.format("give 4 armrock @%d,%d,%d", cx + 300, cy, cz + 60))
	Spring.SendCommands("cheat 0")
	Spring.SetConfigInt("TouchHints", 0)
	ready = Spring.GetGameFrame() + 30
end

function widget:GameFrame(f)
	if f < 90 then return end
	if not ready then
		setup()
		ready = ready or f + 300
		return
	end
	if not units and f >= ready then
		units = {}
		for _, u in ipairs(Spring.GetTeamUnits(Spring.GetMyTeamID())) do
			local n = UnitDefs[Spring.GetUnitDefID(u)].name
			if n == "armpw" or n == "armrock" then units[#units + 1] = u end
		end
		Spring.SelectUnitArray(units)
		log("ready, %d units", #units)
	end
end

function widget:Update()
	if not units then return end
	local now = Spring.DiffTimers(Spring.GetTimer(), WG.cancelProbeT0 or Spring.GetTimer())
	WG.cancelProbeT0 = WG.cancelProbeT0 or Spring.GetTimer()
	local k = key()
	if k ~= lastKey then
		log("%s (t %.1f)", k, now)
		lastKey = k
		if k ~= "sel 10 pawns 6 rockets 4" then resetAt = now + 4 end
	end
	if resetAt and now >= resetAt then
		resetAt = nil
		Spring.SelectUnitArray(units)
		log("reset")
	end
	if now >= nextPos then
		nextPos = now + 30
		local S = WG.mobileSelection
		local fx, fy
		if S and S.cell then fx, fy = S.cell("card", UnitDefNames.armpw.id) end
		local vsx, vsy = Spring.GetViewGeometry()
		log("pawn card at %s %s of %dx%d (t %.1f)", tostring(fx), tostring(fy), vsx, vsy, now)
	end
end

function widget:Initialize()
	log("loaded")
end
