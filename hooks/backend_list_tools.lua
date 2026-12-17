function PLUGIN:BackendListTools()
	local descriptions = require("android").tools
	local tools = {}
	for _, name in ipairs(require("common").keys(descriptions)) do
		tools[#tools + 1] = { name = name, description = descriptions[name] }
	end
	return { tools = tools }
end
