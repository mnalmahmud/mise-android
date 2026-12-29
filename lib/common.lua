local M = {}

function M.trim(value)
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.package(value)
	if type(value) ~= "string" or value == "" or value:find("//", 1, true) or value:sub(-1) == "/" then
		error("Invalid Android package name: " .. tostring(value))
	end
	for part in value:gmatch("[^/]+") do
		if not part:match("^[%w_][%w_.+%-]*$") then
			error("Invalid Android package name: " .. value)
		end
	end
	if value:sub(1, 1) == "/" then
		error("Package names must not start with /")
	end
	return value
end

function M.revision(value)
	if type(value) ~= "string" then
		error("Android versions must be strings")
	end
	value = M.trim(value):lower()
	local base, kind, number = value:match("^(%d[%d%.]*)[%s%-]*(%a+)[%.%s]*(%d+)$")
	if not base then
		base = value:match("^(%d[%d%.]*)$")
	end
	if
		not base
		or base:sub(-1) == "."
		or base:find("..", 1, true)
		or (kind and kind ~= "alpha" and kind ~= "beta" and kind ~= "rc")
	then
		error("Invalid Android version: " .. value)
	end
	local parts = {}
	for part in base:gmatch("[^.]+") do
		if #part > 15 then
			error("Android version number is too large")
		end
		parts[#parts + 1] = string.format("%.0f", tonumber(part))
	end
	local result = table.concat(parts, ".")
	if kind then
		if #number > 15 then
			error("Android preview number is too large")
		end
		result = result .. "-" .. kind .. "." .. tonumber(number)
	end
	return result
end

function M.less(left, right)
	local function parts(value)
		local normalized = M.revision(value)
		local base, kind, number = normalized:match("^(.-)%-(%a+)%.(%d+)$")
		local result = {}
		for part in (base or normalized):gmatch("%d+") do
			result[#result + 1] = tonumber(part)
		end
		return result, ({ alpha = 0, beta = 1, rc = 2 })[kind] or 3, tonumber(number) or 0
	end
	local a, ak, an = parts(left)
	local b, bk, bn = parts(right)
	for index = 1, math.max(#a, #b) do
		if (a[index] or 0) ~= (b[index] or 0) then
			return (a[index] or 0) < (b[index] or 0)
		end
	end
	if ak ~= bk then
		return ak < bk
	end
	return an < bn
end

function M.keys(values)
	local result = {}
	for key in pairs(values) do
		result[#result + 1] = key
	end
	table.sort(result)
	return result
end

function M.url(value)
	if type(value) ~= "string" or value:find("[%s%c]") then
		error("repository_url must be an HTTPS address or an absolute file:// address")
	end
	local host = value:match("^https://([^/?#]+)")
	if host then
		local name, port
		if host:sub(1, 1) == "[" then
			name, port = host:match("^(%[[%x:%.]+%]):(%d+)$")
			name = name or host:match("^%[[%x:%.]+%]$")
		else
			name, port = host:match("^([%w_.%-]+):(%d+)$")
			name = name or host:match("^[%w_.%-]+$")
		end
		if name and (not port or (tonumber(port) >= 1 and tonumber(port) <= 65535)) then
			return value
		end
	end
	if value:match("^file:///") or value:match("^file://localhost/") then
		return value
	end
	error("repository_url must be an HTTPS address or an absolute file:// address")
end

function M.local_path(url)
	if url:match("^file://") then
		local path = url:gsub("^file://localhost", ""):gsub("^file://", "")
		return (path:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end))
	end
end

function M.data()
	local base = os.getenv("MISE_DATA_DIR")
		or ((os.getenv("XDG_DATA_HOME") or (assert(os.getenv("HOME")) .. "/.local/share")) .. "/mise")
	assert(base:sub(1, 1) == "/", "mise's data folder must be absolute")
	return base .. "/android"
end

function M.exec(arguments)
	local quoted = {}
	for _, value in ipairs(arguments) do
		quoted[#quoted + 1] = "'" .. value:gsub("'", "'\\''") .. "'"
	end
	return require("cmd").exec(table.concat(quoted, " "))
end

function M.temp(directory)
	require("file").mkdir(directory)
	return M.trim(M.exec({ "mktemp", directory .. "/.mise-android.XXXXXXXX" }))
end

function M.temp_dir(directory)
	require("file").mkdir(directory)
	return M.trim(M.exec({ "mktemp", "-d", directory .. "/.mise-android.XXXXXXXX" }))
end

function M.remove(path)
	M.exec({ "rm", "-rf", "--", path })
end

function M.atomic(path, content)
	local temporary = M.temp(assert(path:match("^(.*)/[^/]+$")))
	local ok, message = pcall(function()
		local stream = assert(io.open(temporary, "wb"))
		local written, reason = stream:write(content)
		local closed, close_reason = stream:close()
		assert(written, reason)
		assert(closed, close_reason)
		assert(os.rename(temporary, path))
	end)
	os.remove(temporary)
	if not ok then
		error(message)
	end
end

return M
