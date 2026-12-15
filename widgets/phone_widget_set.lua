-- BAR Mobile's phone widget set: BAR widgets a phone does without, to save memory.
--
-- Uses BAR's own `replaces` in GetInfo, like Touch Layout: while this widget runs BAR's
-- handler does not start the widgets below at all (their Initialize never runs), and turns
-- them back on if this one is switched off in the widget selector. Measured on the Mac
-- with BC hidden, phone profile, 2v2 on Red Comet Mobile: about 0.4 GB less at the end of
-- Loading LuaUI and 0.3 GB less in game, Lua heap 78 MB down to 35 MB. Figures and how they
-- were taken: docs/graphics.md, LuaUI memory.

local widget = widget ---@type Widget

local REPLACED = {
	-- Screen effects. Each keeps screen sized render targets or its own instance buffers and
	-- shaders, and the phone profile already runs without them. The quality governor's
	-- level 2 switched most of these off during a game; now they never start.
	"Deferred rendering GL4", -- lights: the largest Lua heap of any widget (7.6 MB)
	"Bloom Shader Deferred",
	"SSAO",
	"Distortion GL4",
	"Contrast Adaptive Sharpen",
	"GUI Shader", -- blur behind UI panels: screen copies
	"Outline Shader GL4",
	"Decals GL4",
	"Map Edge Extension",
	"Map Grass GL4",
	"Snow",
	"Ground AO Plates GL4",
	"Ground AO Plates Features GL4",
	"Airjets GL4",
	"Orb Effects GL4",
	"Paralyze Effect",
	"Commander Hurt Vignette",
	"Self-Destruct Unit Pulse",
	"Highlight Commander Wrecks",
	"Mouse FX",
	"Fog Diagonal Lines GL4",
	"Norush Timer GL4",
	"Resurrection Halos GL4",
	"Reclaim Field Highlight",
	"Jammed Units Highlight",
	"CameraShake",
	-- A second view of the world, drawn every frame (21.6 MB Lua heap, 1% of frame time)
	"Picture-in-Picture Minimap",
	-- Icons over units: each loads its own textures (the cursor 7390 of them)
	"Cursor", -- BAR's cursor sets; a phone has no pointer to show
	"Rank Icons GL4",
	"Unit Idle Builder Icons", -- the Build touch button cycles idle builders
	"Self-Destruct Icons",
	"Unit Energy Icons",
	"Unit Wait Icons",
	"Unit Fire State Icons",
	"Unit Repeat Icons",
	-- Spectating, desktop and developer tools, analytics with nowhere to send to
	"Player-TV",
	"Spectate Next Alive Player",
	"Spectate Selected",
	"Ambient Player", -- ambient sound buffers (48 MB with sound on)
	"Unit Stats", -- hover stats; the Tooltip widget is off already (Touch Layout)
	"Save Game Menu",
	"Screen Mode Info",
	"Screen Mode/Resolution Switcher",
	"Volume OSD",
	"Test Runner",
	"Map Editor Session",
	"Terraform Suite Launcher",
	"Mission Battle Log API",
	"Mission Camera",
	"Mission Hint",
	"Analytics API",
	"Analytics - Widgets",
	"Self-D Resign Analytics Bridge",
	"Log UnitDefIDs",
	"Ruins Blueprint Generator",
	"AllyCursors", -- allies' mouse cursors: meaningless from a touch screen
	"Ally Selected Units",
	"Logo adjuster",
}

-- Off by default on a phone, but not kept off: switched off once per write dir with BAR's
-- own DisableWidget, so BAR's settings (or the widget list) turn any of them back on and
-- the choice is kept. Each costs Lua every frame; together about 25 ms a second late in a
-- 2v2 on the iPhone 12 (quality.md, Full content on the iPhone 12).
-- Kept on: Sensor Ranges Radar Preview and Jammer Preview (the range while placing a radar
-- or jammer, with no settings switch to bring them back) and AdvPlayersList Music Player
-- New, which plays BAR's music.
local DEFAULT_OFF = {
	"Sensor Ranges Radar", -- radar circles of own units; Settings, Interface
	"Sensor Ranges Sonar", -- Settings, Interface
	"Sensor Ranges LOS", -- Settings, Interface
	"Defense Range GL4", -- defence range rings; Settings, Interface
	"Attack Range GL4", -- selected units' range rings; Settings, Interface
	"Converter Usage", -- Settings, Interface
	"Commander Name Tags",
	"Replay buttons", -- replays only; the phone joins games
}

-- On again, once, for write dirs that had them switched off by an earlier version.
-- BuildETA (0.24): off in 0.23 for its cost (about 1 ms a second late in a 2v2, with
-- two others), but its build and decay timers are wanted; BAR Mobile's copy of it
-- (game/overrides) is sized for the phone and cheaper.
local ENABLE_ONCE = {
	[2] = { "BuildETA" },
}

-- Bump when DEFAULT_OFF gains a widget, so the new one is switched off once too, or when
-- ENABLE_ONCE gets an entry for the new number.
local DEFAULTS_VERSION = 2

function widget:GetInfo()
	return {
		name = "Phone Widget Set",
		desc = "Keeps BAR widgets a phone does without switched off, to save memory",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		handler = true, -- the real widgetHandler, for DisableWidget
		replaces = REPLACED,
	}
end

local appliedVersion = 0

function widget:Update()
	-- once the other widgets have started, so BAR finds them; DisableWidget is queued by
	-- the handler, so calling it here is safe
	if appliedVersion < DEFAULTS_VERSION then
		local off, on = {}, {}
		for _, name in ipairs(DEFAULT_OFF) do
			if widgetHandler.knownWidgets[name] then
				widgetHandler:DisableWidget(name)
				off[#off + 1] = name
			end
		end
		-- a write dir from before a version that turns one back on (a fresh one never
		-- switched it off, so there is nothing to undo)
		if appliedVersion > 0 then
			for v = appliedVersion + 1, DEFAULTS_VERSION do
				for _, name in ipairs(ENABLE_ONCE[v] or {}) do
					if widgetHandler.knownWidgets[name] then
						widgetHandler:EnableWidget(name)
						on[#on + 1] = name
					end
				end
			end
		end
		appliedVersion = DEFAULTS_VERSION
		Spring.Echo("Phone Widget Set: off by default (BAR's settings turn them back on): " .. table.concat(off, ", ")
			.. (#on > 0 and ("; on again: " .. table.concat(on, ", ")) or ""))
	end
	widgetHandler:RemoveWidgetCallIn("Update", widget)
end

function widget:GetConfigData()
	return { appliedVersion = appliedVersion }
end

function widget:SetConfigData(data)
	appliedVersion = tonumber(data.appliedVersion) or 0
end
