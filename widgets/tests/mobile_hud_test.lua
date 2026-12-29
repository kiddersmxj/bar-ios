-- Live test of the v2 phone frame (not shipped). A user widget: in a BAR Mobile skirmish
-- against AI at the phone's view it taps the rail, the top bar and the game menu with
-- /touchsim (through Touch Input and the panel kit, as a finger would), checks what each
-- does, and takes screenshots. Logs [hudtest] PASS or FAIL lines, then quits.
-- Docs: docs/touch-controls.md, Testing.

function widget:GetInfo()
	return { name = "Mobile HUD Test", desc = "", author = "test", layer = 0, enabled = true }
end

local results = { pass = 0, fail = 0 }
local stepAt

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

-- dx: a few pixels off, so a second tap on the same control is not the same command
-- text (the engine drops an identical action sent again so soon: seen 2026-11-30)
local function tap(name, kind, dx)
	local x, y = hud().button(name)
	x = x and (x + (dx or 0))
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
	{ 7, function()
		-- 0.22: the rail is gone; the commander, given no orders, still counts as
		-- idle once it has waited 1.5 s past the first 5 s
		check("commander idle counts as idle", #hud().idleBuilders() >= 1)
		check("no rail", hud().button("com") == nil and hud().button("idle") == nil and WG.barMobileUI.getRect("hud.rail") == nil)
		shot("frame")
		tap("speed")
	end },
	{ 8, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("speed block pauses", paused)
		tap("speed")
	end },
	{ 9.5, function()
		local _, _, paused = Spring.GetGameSpeed()
		check("speed block resumes", not paused)
		tap("wind")
	end },
	{ 9.8, function()
		check("a tap on wind shows BAR's wind info", hud().infoShown and hud().infoShown() == "wind",
			tostring(hud().infoShown and hud().infoShown()))
		shot("info-wind")
		tap("metal")
	end },
	{ 10.1, function()
		check("a tap on metal shows BAR's metal info", hud().infoShown() == "metal")
		shot("info-metal")
	end },
	-- a screenshot stalls the next frames: the tap goes in a step of its own
	{ 10.4, function()
		tap("metal", nil, 3)
	end },
	{ 10.55, function()
		check("a second tap closes it", hud().infoShown() == nil)
	end },
	{ 10.6, function()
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
	-- 0.29: the share and conversion sliders as 44 pt steps in the metal and energy panels
	{ 21, function()
		Spring.SelectUnitArray({})
		tap("metal", nil, 5)
	end },
	{ 21.5, function()
		local cells = hud().infoSteps and hud().infoSteps() or {}
		local share, small = 0, 0
		for _, c in ipairs(cells) do
			if c.kind == "share" then share = share + 1 end
			if c.x1 - c.x0 < WG.barMobileUI.cell() - 1 then small = small + 1 end
		end
		check("metal panel: five share steps, each 44 pt", share == 5 and small == 0)
		stepAt = nil
		for _, c in ipairs(cells) do
			if c.kind == "share" and c.value == 50 then stepAt = c end
		end
		if stepAt then
			local vsx, vsy = Spring.GetViewGeometry()
			Spring.SendCommands(string.format("touchsim tap %.4f %.4f", (stepAt.x0 + stepAt.x1) / 2 / vsx, (stepAt.y0 + stepAt.y1) / 2 / vsy))
		end
	end },
	{ 22.2, function()
		local _, _, _, _, _, share = Spring.GetTeamResources(Spring.GetMyTeamID(), "metal")
		check("a tap on 50% sets the metal share level", share and math.abs(share - 0.5) < 0.01, tostring(share))
		shot("ui029-metal-steps")
	end },
	{ 22.6, function()
		tap("energy")
	end },
	{ 23, function()
		local cells = hud().infoSteps and hud().infoSteps() or {}
		local conv, share = {}, 0
		for _, c in ipairs(cells) do
			if c.kind == "convert" then conv[c.value] = c end
			if c.kind == "share" then share = share + 1 end
		end
		check("energy panel: share and conversion steps", share == 5 and conv[12] and conv[88] and true or false)
		local vsx, vsy = Spring.GetViewGeometry()
		local a, b = conv[30], conv[88]
		if a and b then
			-- a drag along the row moves step by step, from 30 to 88
			Spring.SendCommands(string.format("touchsim dragto %.4f %.4f %.4f %.4f", (a.x0 + a.x1) / 2 / vsx,
				(a.y0 + a.y1) / 2 / vsy, (b.x0 + b.x1) / 2 / vsx, (b.y0 + b.y1) / 2 / vsy))
		end
	end },
	{ 24.5, function()
		local mm = Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "mmLevel")
		check("a drag along the conversion steps sets 88%", mm and math.abs(mm - 0.88) < 0.006, tostring(mm))
		shot("ui029-energy-steps")
	end },
	-- the player list: folded, the menu's Players opens it, a map tap folds it. As user
	-- widgets (or TouchUserPath 1) it is Mobile Players and BAR's list never loaded; as
	-- game widgets it is BAR's own, switched by the HUD
	{ 25, function()
		check("player list folded at the start", not hud().playersOpen())
		if hud().userPath then
			check("user path: Mobile Players runs", WG.mobilePlayers ~= nil and WG.advplayerlist_api ~= nil)
			check("user path: folded list has no rect", WG.mobilePlayers and WG.mobilePlayers.rect() == nil)
			local ok, files = pcall(function() return widgetHandler:GetActiveWidgetFiles() end)
			if ok and type(files) == "table" and #files > 0 then
				local bar = false
				for _, f in ipairs(files) do
					local l = f:lower()
					if l:find("gui_advplayerslist.lua", 1, true) or l:find("gui_advplayerslist_gameinfo.lua", 1, true) then
						bar = true
					end
				end
				check("user path: BAR's AdvPlayersList and Game Info replaced", not bar)
			end
		end
		tap("menu")
	end },
	{ 25.5, function()
		tap("players")
	end },
	{ 26, function()
		check("Players opens the list", hud().playersOpen() and not menuOpen())
		if hud().userPath then
			local r = WG.mobilePlayers and WG.mobilePlayers.rect()
			check("user path: list drawn on the right, above the order row", r ~= nil and r[3] > r[1] and r[4] > r[2])
			local rows = WG.mobilePlayers and WG.mobilePlayers.rows() or {}
			local me = false
			for _, row in ipairs(rows) do
				if row.me then me = true end
			end
			check("user path: the list names this player's team", me)
			local p = WG.advplayerlist_api.GetPosition()
			check("user path: GetPosition is the open panel", r ~= nil and p[1] == r[4] and p[2] == r[1])
		else
			check("game path: BAR's list on", WG.advplayerlist_api ~= nil)
		end
		shot("players-open")
	end },
	{ 26.5, function()
		-- the middle of the map, clear of every panel
		Spring.SendCommands(string.format("touchsim tap %.4f %.4f", 0.45, 0.5))
	end },
	{ 27.5, function()
		check("a map tap folds the list", not hud().playersOpen())
		if hud().userPath then
			check("user path: folded again, nothing drawn", WG.mobilePlayers and WG.mobilePlayers.rect() == nil)
			local vsx, vsy = Spring.GetViewGeometry()
			check("user path: folded GetPosition is off screen", WG.advplayerlist_api.GetPosition()[3] >= vsy)
		end
		shot("players-folded")
	end },
	{ 28, function()
		log(string.format("result %d pass %d fail", results.pass, results.fail))
		Spring.SendCommands("QuitForce")
	end },
}

local i = 1
local timer
local lag = 0
function widget:Update()
	if not timer then
		if Spring.GetGameFrame() < 1 then
			return
		end
		timer = Spring.GetTimer()
	end
	local t = Spring.DiffTimers(Spring.GetTimer(), timer)
	local step = steps[i]
	-- a step that ran late (a screenshot stalls a frame) pushes the rest back with it
	if step and t >= step[1] + lag then
		lag = math.max(lag, t - step[1])
		local ok, err = pcall(step[2])
		if not ok then
			check("step " .. i .. " ran: " .. tostring(err), false)
		end
		i = i + 1
	end
end
