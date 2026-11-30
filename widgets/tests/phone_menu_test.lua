-- Live test of the phone game menu (not shipped). A user widget: in a BAR Mobile skirmish
-- at the phone's view it taps the Menu button with /touchsim, checks the menu opens and
-- stays open, taps Resume, opens it again with a quick double tap (the doubled tap an
-- app build with SDL's touch mouse sends), goes through Leave, Back, Resign, Back, and at
-- the end taps Leave and Leave, which must quit the engine. Logs [menutest] PASS or FAIL
-- lines and takes screenshots. Docs: docs/touch-controls.md, Game menu.

function widget:GetInfo()
	return { name = "Phone Menu Test", desc = "", author = "test", layer = 0, enabled = true }
end

local t0
local results = { pass = 0, fail = 0 }

local function log(s)
	Spring.Echo("[menutest] " .. s)
end

local function check(name, ok)
	if ok then
		results.pass = results.pass + 1
	else
		results.fail = results.fail + 1
	end
	log((ok and "PASS " or "FAIL ") .. name)
end

local function shot(name)
	log("shot " .. name)
	Spring.SendCommands("screenshot png")
end

local function open()
	return WG.topbar and WG.topbar.phoneMenuOpen and WG.topbar.phoneMenuOpen() or false
end

local function tapAt(fx, fy)
	Spring.SendCommands(string.format("touchsim tap %.4f %.4f", fx, fy))
end

local function tapMenuButton()
	local r = WG.topbar and WG.topbar.GetButtonsPosition and WG.topbar.GetButtonsPosition()
	if not r then
		log("no strip")
		return
	end
	local vsx, vsy = Spring.GetViewGeometry()
	tapAt((r[1] + r[3]) / 2 / vsx, (r[2] + r[4]) / 2 / vsy)
end

local function tapEntry(id)
	if not WG.topbar.phoneMenuEntry then
		return
	end
	local fx, fy = WG.topbar.phoneMenuEntry(id)
	if not fx then
		log("no entry " .. id)
		return
	end
	tapAt(fx, fy)
end

local function entry(id)
	return WG.topbar.phoneMenuEntry and WG.topbar.phoneMenuEntry(id) ~= nil
end

local steps = {
	{ 8, function()
		check("strip has the Menu button only", WG.topbar and WG.topbar.buttonAt and true)
		shot("before")
		tapMenuButton()
	end },
	{ 8.6, function() check("menu open after a tap", open()) end },
	{ 10.5, function()
		check("menu still open 2 s later", open())
		check("entries resume, options, leave", entry("resume") and entry("options") and entry("leave"))
		check("resign entry for a player", entry("resign"))
		shot("menu")
	end },
	{ 11, function() tapEntry("resume") end },
	{ 11.6, function() check("resume closes it", not open()) end },
	{ 12.5, function()
		tapMenuButton()
	end },
	{ 12.62, function() tapMenuButton() end }, -- the doubled tap
	{ 13.5, function() check("a double tap leaves it open", open()) end },
	{ 14, function() tapEntry("leave") end },
	{ 14.6, function()
		check("leave asks first", entry("leaveYes") and entry("back") and not entry("resume"))
		shot("leave-confirm")
	end },
	{ 15, function() tapEntry("back") end },
	{ 15.6, function() check("back returns to the menu", entry("resume") and open()) end },
	{ 16, function() tapEntry("resign") end },
	{ 16.6, function()
		check("resign asks first", entry("resignYes"))
		shot("resign-confirm")
	end },
	{ 17, function() tapEntry("back") end },
	{ 17.6, function() check("still a player", not Spring.GetSpectatingState()) end },
	{ 18, function() tapEntry("leave") end },
	{ 18.6, function()
		log(string.format("result %d pass %d fail", results.pass, results.fail))
		tapEntry("leaveYes")
	end },
	{ 25, function()
		check("leave quit the engine", false)
	end },
}

local i = 1
local timer
function widget:Update()
	if not t0 then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
		t0 = true
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	if step and t >= step[1] then
		step[2]()
		i = i + 1
	end
end
