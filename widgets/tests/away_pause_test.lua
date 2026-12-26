-- Test for the app's Away Pause widget (ios/App/Resources/away_pause.lua,
-- docs/offline.md, Pause on leaving). Not part of BAR Mobile: offline-run.sh copies it
-- into the write dir with EXTRA_WIDGETS. Watches the same signal file as the app's
-- widget, logs the game frame and pause state when the app leaves and comes back,
-- checks the frame holds for 10 s after the return, then plays on ("pause 0", as the
-- HUD's play does) and logs the frame 20 s later. Lines start with "[awaytest]".

function widget:GetInfo()
	return {
		name = "Away Pause Test",
		desc = "Logs frames and pause state around the app going away (offline test)",
		author = "kiddersmxj",
		date = "2026-12-26",
		license = "GPL v2 or later",
		layer = 0,
		enabled = true,
	}
end

local SIGNAL = "LuaUI/bar-app-away"
local HOLD = 10   -- seconds paused after the return before playing on
local AFTER = 20  -- seconds after playing on to log again

local away = false
local leftFrame
local backAt, backFrame
local playAt, playFrame

local function echo(fmt, ...)
	Spring.Echo("[awaytest] " .. string.format(fmt, ...))
end

local function state()
	local _, _, paused = Spring.GetGameSpeed()
	return Spring.GetGameFrame(), paused and "paused" or "running"
end

function widget:Update()
	local now = VFS.FileExists(SIGNAL, VFS.RAW) and true or false
	local frame, p = state()
	if now and not away then
		away = true
		leftFrame = frame
		backAt, playAt = nil, nil
		echo("left at frame %d, %s", frame, p)
	elseif away and not now then
		away = false
		backAt, backFrame = Spring.GetTimer(), frame
		echo("back at frame %d (left at %d, %+d), %s", frame, leftFrame or -1, frame - (leftFrame or frame), p)
	end
	if backAt and Spring.DiffTimers(Spring.GetTimer(), backAt) >= HOLD then
		echo("%d s after return: frame %d (%+d since back), %s; playing on", HOLD, frame, frame - backFrame, p)
		backAt = nil
		playAt, playFrame = Spring.GetTimer(), frame
		Spring.SendCommands("pause 0")
	end
	if playAt and Spring.DiffTimers(Spring.GetTimer(), playAt) >= AFTER then
		echo("%d s after playing on: frame %d (%+d), %s", AFTER, frame, frame - playFrame, p)
		playAt = nil
	end
end
