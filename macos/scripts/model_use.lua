-- model_use.lua: test widget, records which unit and feature defs appear in a game, with
-- their model files, so the model buffer share of models never drawn can be measured.
-- Writes LuaUI/Config/bar-modeluse.txt at shutdown: "seen|all u|f defname modelname".
function widget:GetInfo()
	return { name = "Model Use", desc = "Which models a game shows", layer = 0, enabled = true }
end
local seenU, seenF, last = {}, {}, 0
function widget:GameFrame(f)
	if f - last < 150 then return end
	last = f
	for _, u in ipairs(Spring.GetAllUnits()) do seenU[Spring.GetUnitDefID(u) or -1] = true end
	for _, id in ipairs(Spring.GetAllFeatures()) do seenF[Spring.GetFeatureDefID(id) or -1] = true end
end
function widget:Shutdown()
	local f = io.open("LuaUI/Config/bar-modeluse.txt", "w")
	if not f then return end
	for id, d in pairs(UnitDefs) do
		f:write(string.format("%s u %s %s\n", seenU[id] and "seen" or "all", d.name, tostring(d.modelname)))
	end
	for id, d in pairs(FeatureDefs) do
		f:write(string.format("%s f %s %s\n", seenF[id] and "seen" or "all", d.name, tostring(d.modelname)))
	end
	f:close()
end
