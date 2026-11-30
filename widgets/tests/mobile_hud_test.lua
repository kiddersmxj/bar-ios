-- Live test of the v2 phone frame (not shipped). A user widget: in a BAR Mobile skirmish
-- against AI at the phone's view it taps the rail, the top bar and the game menu with
-- /touchsim (through Touch Input and the panel kit, as a finger would), checks what each
-- does, and takes screenshots. Logs [hudtest] PASS or FAIL lines, then quits.
-- Docs: docs/touch-controls.md, Testing.

function widget:GetInfo()
	return { name = "Mobile HUD Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }

local function log(s)
	Spring.Echo("[hudtest] " .. s)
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

local function tap(name, kind)
	local x, y = hud().button(name)
	if not x then
		log("no control " .. name)
		return
	end
	local vsx, vsy = Spring.GetViewGeometry()
	Spring.SendCommands(string.format("touchsim %s %.4f %.4f", kind or "tap", x / vsx, y / vsy))
end

local function menuOpen()
	return hud().menuOpen()
end

local function selectedCommander()
	local sel = Spring.GetSelectedUnits()
	if #sel ~= 1 then
		return false
	end
	local ud = UnitDefs[Spring.GetUnitDefID(sel[1])]
	return ud and ud.customParams and ud.customParams.iscommander and true or false
end

local steps = {
	{ 4, function()
		check("hud running", hud() ~= nil and WG.barMobileUI ~= nil)
		check("panels registered", WG.barMobileUI.getPanel("hud.topbar") and WG.barMobileUI.getPanel("hud.rail") and true)
		Spring.SelectUnitArray({})
	end },
	{ 6, function()
		check("commander idle counts as idle", #hud().idleBuilders() >= 1)
		shot("frame")
		tap("com")
	end },
	{ 7, function()
		check("rail Commander selects the commander", selectedCommander())
		shot("commander")
		Spring.SelectUnitArray({})
		tap("idle")
	end },
	{ 8, function()
		check("rail Idle selects an idle builder", #Spring.GetSelectedUnits() == 1)
		Spring.SelectUnitArray({})
		tap("speed")
	end },
	{ 9, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("speed block pauses", paused)
		tap("speed")
	end },
	{ 10, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("speed block resumes", not paused)
		tap("menu")
	end },
	{ 11, function()
		check("Menu opens the game menu", menuOpen())
		check("menu has its entries", hud().button("resume") and hud().button("players") and hud().button("chat")
			and hud().button("settings") and hud().button("resign") and hud().button("leave") and true)
		tap("speed") -- the menu's pause cell (first of the speed row)
	end },
	{ 12, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("menu pause cell pauses", paused)
		shot("menu")
		tap("settings")
	end },
	{ 13, function()
		check("settings page", hud().button("cellsize") ~= nil)
		shot("menu-settings")
		tap("back")
	end },
	{ 14, function()
		tap("leave")
	end },
	{ 15, function()
		check("leave asks first", hud().button("leaveYes") ~= nil and hud().button("resume") == nil)
		shot("menu-leave")
		tap("back")
	end },
	{ 16, function()
		tap("speed")
	end },
	{ 17, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("menu pause cell resumes", not paused)
		tap("resume")
	end },
	{ 18, function()
		check("Resume closes the menu", not menuOpen())
		tap("com")
	end },
	{ 20, function()
		shot("commander-2")
	end },
	{ 22, function()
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
