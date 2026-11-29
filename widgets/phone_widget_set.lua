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

function widget:GetInfo()
	return {
		name = "Phone Widget Set",
		desc = "Keeps BAR widgets a phone does without switched off, to save memory",
		author = "kiddersmxj",
		date = "2026-11-29",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
		replaces = REPLACED,
	}
end
