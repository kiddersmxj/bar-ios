-- SPDX-License-Identifier: GPL-2.0-or-later
-- Chat typing probe (docs/touch.md, Chat). Not part of BAR Mobile. A user widget for a
-- Simulator game launched with -BarTestKeyboardText: it taps Mobile HUD's Chat block
-- with /touchsim, as a finger would, and again once BAR's chat line has closed, and logs
-- when the line opens and closes and the console lines the typed text made. Lines start
-- with "[chatprobe]" in infolog.txt.

function widget:GetInfo()
	return {
		name = "Chat Typing Probe",
		desc = "Taps Chat twice and logs BAR's chat line and the console (Simulator test)",
		author = "kiddersmxj",
		date = "2027-01-02",
		license = "GPL v2 or later",
		layer = 0,
		enabled = true,
	}
end

local TAPS = 2
local taps = 0
local nextTapAt
local wasOpen = false
local clock = 0

-- infolog.txt is written in blocks: a blank filler line after each probe line pushes
-- it out while the game idles, so a test reading the file sees it at once
local FILLER = string.rep(" ", 8192)
local function log(s)
	Spring.Echo("[chatprobe] " .. s)
	Spring.Echo(FILLER)
end

local function tapChat()
	local hud = WG.mobileHud
	local x, y
	if hud and hud.button then
		x, y = hud.button("chat")
	end
	if not x then
		log("no Chat block")
		return false
	end
	local vsx, vsy = Spring.GetViewGeometry()
	taps = taps + 1
	log(string.format("tap %d on Chat at %d %d", taps, x, y))
	Spring.SendCommands(string.format("touchsim tap %.4f %.4f", x / vsx, y / vsy))
	return true
end

function widget:Initialize()
	nextTapAt = 8
end

function widget:Update(dt)
	clock = clock + dt
	local open = WG.chat and WG.chat.isInputActive and WG.chat.isInputActive() or false
	if open ~= wasOpen then
		wasOpen = open
		log(open and "chat line open" or "chat line closed")
		if not open and taps < TAPS then
			nextTapAt = clock + 3
		end
	end
	if nextTapAt and clock >= nextTapAt and not open then
		nextTapAt = nil
		if taps < TAPS and not tapChat() then
			nextTapAt = clock + 2
		end
	end
end

function widget:AddConsoleLine(msg)
	if msg:find("[chatprobe]", 1, true) then
		return
	end
	if msg:find("hello from ios", 1, true) or msg:find("slash works", 1, true) then
		log("console: " .. msg)
	end
end
