-- Pauses an offline game when the app leaves the foreground (docs/offline.md, Pause
-- on leaving). Not part of BAR Mobile: the app copies it into the write dir's
-- LuaUI/Widgets/ for offline games only and removes it for online ones (Engine.swift).
--
-- The app has no command path into the engine, so it says "away" with a file: it
-- writes `LuaUI/bar-app-away` in the write dir before it stops the engine's drawing,
-- and removes it when the player is back. BAR lets user widgets read files only under
-- LuaUI/, so the file lives there. The engine runs this Update in the same loop
-- turn in which it stops (Recoil ios-0005 waits in Draw, after the Lua updates), so
-- the pause goes out before the engine thread stops. The pause is BAR's own, the one
-- the HUD's pause sends, and the phone is the host, so the server stops making frames
-- and BARb stops with the simulation. The game stays paused on return until the
-- player plays.

function widget:GetInfo()
	return {
		name = "Away Pause",
		desc = "Pauses an offline game while the app is in the background",
		author = "kiddersmxj",
		date = "2026-12-26",
		license = "GPL v2 or later",
		layer = 0,
		enabled = true,
	}
end

local SIGNAL = "LuaUI/bar-app-away"
local away = false

function widget:Update()
	local now = VFS.FileExists(SIGNAL, VFS.RAW) and true or false
	if now == away then return end
	away = now
	local _, _, paused = Spring.GetGameSpeed()
	local frame = Spring.GetGameFrame()
	if away then
		Spring.Echo(string.format("[away] app left at frame %d%s", frame, paused and ", already paused" or ", pausing"))
		if not paused then Spring.SendCommands("pause 1") end
	else
		Spring.Echo(string.format("[away] app back at frame %d, %s", frame, paused and "paused" or "running"))
	end
end
