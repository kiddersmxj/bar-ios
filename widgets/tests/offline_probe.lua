-- Offline skirmish probe: every 30 s of game time, logs each team's unit count and its
-- kills and losses, so a test run shows BARb building and fighting (docs/offline.md).
-- Not part of BAR Mobile. ios/App/scripts/offline-run.sh copies it into the write dir's
-- LuaUI/Widgets/. Lines start with "[offline]" in infolog.txt.

function widget:GetInfo()
	return {
		name = "Offline Probe",
		desc = "Unit counts, kills and losses per team every 30 s (offline skirmish test)",
		author = "kiddersmxj",
		date = "2026-12-18",
		license = "GPL v2 or later",
		layer = 0,
		enabled = true,
	}
end

local EVERY = 30 * 30

local function teamLine(teamID)
	local n = Spring.GetTeamUnitCount(teamID)
	local _, leader, _, isAI = Spring.GetTeamInfo(teamID, false)
	local killed, died = "?", "?"
	local count = Spring.GetTeamStatsHistory(teamID)
	if count and count > 0 then
		local h = Spring.GetTeamStatsHistory(teamID, count)
		local s = h and h[1]
		if s then killed, died = s.unitsKilled, s.unitsDied end
	end
	return string.format("team %d%s units %s killed %s died %s", teamID, isAI and " ai" or "", tostring(n), tostring(killed), tostring(died))
end

local function report(frame)
	local parts = {}
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if teamID ~= Spring.GetGaiaTeamID() then parts[#parts + 1] = teamLine(teamID) end
	end
	local visible = 0
	local myAlly = Spring.GetMyAllyTeamID()
	for _, u in ipairs(Spring.GetAllUnits()) do
		local t = Spring.GetUnitTeam(u)
		if t and select(6, Spring.GetTeamInfo(t, false)) ~= myAlly then visible = visible + 1 end
	end
	Spring.Echo(string.format("[offline] frame %d min %.1f %s; enemy units seen %d", frame, frame / 1800, table.concat(parts, "; "), visible))
end

function widget:GameStart()
	Spring.Echo("[offline] game start")
end

function widget:GameFrame(f)
	if f % EVERY == 0 then report(f) end
end

function widget:GameOver(winners)
	Spring.Echo("[offline] game over, winners " .. table.concat(winners or {}, ","))
	report(Spring.GetGameFrame())
end
