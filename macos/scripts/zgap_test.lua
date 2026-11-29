-- Zink gap probe: draws the GL features BAR leans on that the Metal drivers lack,
-- reads back a pixel from each, takes a screenshot and quits.
function widget:GetInfo()
	return { name = "Zink Gap Probe", desc = "logicOp, polygon mode, wide and stippled lines",
		author = "bar", layer = 1000000, enabled = true }
end

local startFrame, shotFrame, quitFrame = 300, 330, 360
local frame = 0
local vsx, vsy = Spring.GetViewGeometry()

local function px(fx) return math.floor(vsx * fx) end
local function py(fy) return math.floor(vsy * fy) end

local function loop(x1, y1, x2, y2)
	gl.BeginEnd(GL.LINE_LOOP, function()
		gl.Vertex(x1, y1); gl.Vertex(x2, y1); gl.Vertex(x2, y2); gl.Vertex(x1, y2)
	end)
end

local boxes = {
	{ "polygonmode", 0.05, 0.55, 0.25, 0.75 },
	{ "lineloop",    0.30, 0.55, 0.50, 0.75 },
	{ "logicop",     0.55, 0.55, 0.75, 0.75 },
	{ "wideline",    0.05, 0.25, 0.25, 0.45 },
	{ "stipple",     0.30, 0.25, 0.50, 0.45 },
	{ "reference",   0.55, 0.25, 0.75, 0.45 },
}

local function draw(name, x1, y1, x2, y2)
	if name == "polygonmode" then
		-- BAR gui_selectionbox's outline
		gl.PolygonMode(GL.FRONT_AND_BACK, GL.LINE)
		gl.LineWidth(1.5)
		gl.Color(1, 1, 1, 1)
		gl.Rect(x1, y1, x2, y2)
		gl.PolygonMode(GL.FRONT_AND_BACK, GL.FILL)
	elseif name == "lineloop" then
		gl.LineWidth(1.5)
		gl.Color(1, 1, 1, 1)
		loop(x1, y1, x2, y2)
	elseif name == "logicop" then
		gl.LogicOp(0x150A) -- GL_INVERT
		gl.Color(1, 1, 1, 1)
		gl.Rect(x1, y1, x2, y2)
		gl.LogicOp(false)
	elseif name == "wideline" then
		gl.LineWidth(8)
		gl.Color(0, 1, 0, 1)
		loop(x1, y1, x2, y2)
		-- a horizontal wide line through the middle, sampled below
		gl.BeginEnd(GL.LINES, function() gl.Vertex(x1, (y1 + y2) / 2); gl.Vertex(x2, (y1 + y2) / 2) end)
		gl.LineWidth(1)
	elseif name == "stipple" then
		gl.LineStipple(true)
		gl.LineWidth(2)
		gl.Color(1, 1, 0, 1)
		loop(x1, y1, x2, y2)
		gl.LineStipple(false)
		gl.LineWidth(1)
	end
	gl.Color(1, 1, 1, 1)
end

function widget:GameFrame(n) frame = n end

local function sample(x, y)
	local r, g, b = gl.ReadPixels(x, y, 1, 1)
	if type(r) == "table" then r, g, b = r[1], r[2], r[3] end
	return string.format("%.2f %.2f %.2f", r or -1, g or -1, b or -1)
end

local reported = false
function widget:DrawScreen()
	if frame < startFrame then return end
	for _, b in ipairs(boxes) do
		draw(b[1], px(b[2]), py(b[3]), px(b[4]), py(b[5]))
	end
	if frame >= shotFrame and not reported then
		reported = true
		for _, b in ipairs(boxes) do
			local x1, y1, x2, y2 = px(b[2]), py(b[3]), px(b[4]), py(b[5])
			local cx, cy = math.floor((x1 + x2) / 2), math.floor((y1 + y2) / 2)
			Spring.Echo(string.format("[zgap] %s centre=%s centre+3=%s", b[1], sample(cx, cy), sample(cx, cy + 3)))
		end
		Spring.SendCommands("screenshot png")
	end
	if frame >= quitFrame then Spring.SendCommands("quitforce") end
end

function widget:ViewResize(x, y) vsx, vsy = x, y end
