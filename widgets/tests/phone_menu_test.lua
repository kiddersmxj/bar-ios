-- Live test of the phone game menu (not shipped), on the v2 HUD (widgets/mobile_hud.lua).
-- A user widget: in a BAR Mobile skirmish at the phone's view it taps the top bar's Menu
-- block with /touchsim, checks the menu opens and stays open, taps Resume, opens it again
-- with a quick double tap (the doubled tap an app build with SDL's touch mouse sends),
-- goes through Leave, Back, Resign, Back, and at the end taps Leave and Leave, which must
-- quit the engine. mobile_hud_test.lua covers the rest of the HUD. Logs [menutest] PASS
-- or FAIL lines and takes screenshots. Docs: docs/touch-controls.md, Game menu, Testing.

function widget:GetInfo()
	return { name = "Phone Menu Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }

local function log(s)
	Spring.Echo("[menutest] " .. s)
end

local function check(name, ok)
	results[ok and "pass" or "fail"] = results[ok and "pass" or "fail"] + 1
	log((ok and "PASS " or "FAIL ") .. name)
end

local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
end

local function hud()
	return WG.mobileHud
end

local function open()
	return hud() and hud().menuOpen() or false
end

-- a control's centre as view fractions, or nil (while the menu is open only its entries
-- are found: it covers the screen)
local function at(name)
	local x, y = hud().button(name)
	if not x then
		return nil
	end
	local vsx, vsy = Spring.GetViewGeometry()
	return x / vsx, y / vsy
end

local function tapAt(fx, fy)
	Spring.SendCommands(string.format("touchsim tap %.4f %.4f", fx, fy))
end

local function tap(name)
	local fx, fy = at(name)
	if not fx then
		log("no control " .. name)
		return
	end
	tapAt(fx, fy)
end

local function entry(name)
	return at(name) ~= nil
end

local menuAt -- the Menu block, kept for the doubled tap (the open menu hides it)

local steps = {
	{ 6, function()
		check("hud running", hud() ~= nil)
		-- the same checks on both ways in: as user widgets (no real handler) or game widgets
		log("hud loaded as " .. (hud().userPath and "a user widget" or "a game widget"))
		menuAt = { at("menu") }
		check("top bar has the Menu block", menuAt[1] ~= nil)
		check("menu closed at start", not open())
		shot("before")
		tap("menu")
	end },
	{ 6.6, function() check("menu open after a tap", open()) end },
	{ 8.5, function()
		check("menu still open 2 s later", open())
		check("entries resume, players, chat, settings, leave", entry("resume") and entry("players")
			and entry("chat") and entry("settings") and entry("leave"))
		check("resign entry for a player", entry("resign"))
		shot("menu")
	end },
	{ 9, function() tap("resume") end },
	{ 9.6, function()
		check("resume closes it", not open())
		tapAt(menuAt[1], menuAt[2])
	end },
	{ 9.72, function() tapAt(menuAt[1], menuAt[2]) end }, -- the doubled tap
	{ 10.6, function() check("a double tap leaves it open", open()) end },
	{ 11, function() tap("leave") end },
	{ 11.6, function()
		check("leave asks first", entry("leaveYes") and entry("back") and not entry("resume"))
		shot("leave-confirm")
	end },
	{ 12, function() tap("back") end },
	{ 12.6, function() check("back returns to the menu", entry("resume") and open()) end },
	{ 13, function() tap("resign") end },
	{ 13.6, function()
		check("resign asks first", entry("resignYes") and not entry("resume"))
		shot("resign-confirm")
	end },
	{ 14, function() tap("back") end },
	{ 14.6, function()
		check("still a player", not Spring.GetSpectatingState())
		check("back from resign returns to the menu", entry("resume"))
	end },
	{ 15, function() tap("leave") end },
	{ 15.6, function()
		-- counted as a pass here; the engine quitting is the last check
		check("leave asks again", entry("leaveYes"))
		log(string.format("result %d pass %d fail (and the engine must quit next)", results.pass, results.fail))
		tap("leaveYes")
	end },
	{ 22, function()
		check("leave quit the engine", false)
		log(string.format("result %d pass %d fail", results.pass, results.fail))
		Spring.SendCommands("QuitForce")
	end },
}

local i = 1
local timer
function widget:Update()
	if not timer then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	if step and t >= step[1] then
		local ok, err = pcall(step[2])
		if not ok then
			check("step " .. i .. " ran: " .. tostring(err), false)
		end
		i = i + 1
	end
end
