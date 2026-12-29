-- Off-engine test for Mobile Panels (widgets/user/mobile_panels.lua): IsAbove for BAR's
-- settings window, chat input and end screen. Run from the repo root with LuaJIT:
--   luajit widgets/tests/user_panels_test.lua

local failures = 0
local function check(name, got, want)
	if got == want then
		print("ok   " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

local guiHidden = false
local env = setmetatable({}, { __index = _G })
env.Spring = { IsGUIHidden = function() return guiHidden end }
env.WG = {}
env.widgetHandler = {}
env.widget = env
local chunk = assert(loadfile("widgets/user/mobile_panels.lua"))
setfenv(chunk, env)
chunk()
local w = env

local text = assert(io.open("widgets/user/mobile_panels.lua")):read("*a")
check("no widget switching or input emulation", text:find("EnableWidget") or text:find("emulate") or text:find("handler = true"), nil)
check("not replacing anything", w:GetInfo().replaces, nil)

w:Initialize()
check("nothing open: the map is not above a panel", w:IsAbove(100, 100), false)

local optionsOpen = false
w.WG.options = { isvisible = function() return optionsOpen end }
check("settings closed: not above", w:IsAbove(100, 100), false)
optionsOpen = true
check("settings open: above anywhere", w:IsAbove(100, 100), true)
check("settings open: names it", w.WG.mobilePanels.windowAt(), "settings")
guiHidden = true
check("interface hidden: not above", w:IsAbove(100, 100), false)
guiHidden = false
optionsOpen = false

local typing = false
w.WG.chat = { isInputActive = function() return typing end }
check("chat log only: not above", w:IsAbove(100, 100), false)
typing = true
check("chat input open: above", w:IsAbove(2000, 900), true)
check("chat input open: names it", w.WG.mobilePanels.windowAt(), "chat")
typing = false

w:GameOver()
check("after the game: above (end screen)", w:IsAbove(100, 100), true)

w:Shutdown()
check("Shutdown clears WG.mobilePanels", w.WG.mobilePanels, nil)

print(failures == 0 and "all passed" or (failures .. " failed"))
os.exit(failures == 0 and 0 or 1)
