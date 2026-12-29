local common = require("common")
local M = {}

M.channels = { stable = 0, beta = 1, canary = 3 }
local image_archs = { x86 = true, x86_64 = true, ["arm64-v8a"] = true, ["armeabi-v7a"] = true }
-- Settings that take one version or a list, and those Google offers one version of.
local lists = { "build_tools", "cmdline_tools", "ndk", "cmake", "skiaparser", "platforms", "sources" }
local singles = { "emulator", "desktop_head_unit" }

local function check_keys(raw, names, kind)
	local allowed = {}
	for _, name in ipairs(names) do
		allowed[name] = true
	end
	for key in pairs(raw) do
		assert(allowed[key], "Unknown " .. kind .. " setting: " .. tostring(key))
	end
end

function M.image_arch(architecture)
	local arch = ({ amd64 = "x86_64", x86_64 = "x86_64", arm64 = "arm64-v8a", aarch64 = "arm64-v8a" })[architecture]
	return assert(arch, "Choose an image architecture with arch")
end

function M.image(raw)
	check_keys(raw, { "variant", "arch", "api" }, "image")
	local variant = raw.variant == nil and "google_apis" or raw.variant
	assert(
		type(variant) == "string" and variant:match("^[%w_][%w_%-]*$"),
		"variant must be an Android image variant, such as google_apis"
	)
	local arch = raw.arch == nil and M.image_arch(RUNTIME.archType) or raw.arch
	assert(image_archs[arch], "arch must be x86, x86_64, arm64-v8a, or armeabi-v7a")
	return { variant = variant, arch = arch, api = raw.api ~= nil and common.revision(raw.api) or nil }
end

-- Accept a variant name, one image table or a list of either.
local function images(raw)
	if raw == nil then
		return {}
	end
	if type(raw) ~= "table" or not raw[1] then
		raw = { raw }
	end
	for key in pairs(raw) do
		assert(type(key) == "number" and key >= 1 and key <= #raw, "Expected a list of system images")
	end
	local result = {}
	for _, entry in ipairs(raw) do
		if type(entry) == "string" then
			entry = { variant = entry }
		end
		assert(type(entry) == "table" and next(entry), "Specify an image variant or API")
		result[#result + 1] = M.image(entry)
	end
	return result
end

local function version(value, name)
	assert(type(value) == "string", name .. " must be a version, such as " .. '"30.0.16248370"')
	return value == "latest" and value or common.revision(value)
end

local function versions(raw, name)
	raw = type(raw) == "table" and raw or { raw }
	local result = {}
	for key in pairs(raw) do
		assert(type(key) == "number", name .. " must be a version or a list of versions")
	end
	for _, value in ipairs(raw) do
		result[#result + 1] = version(value, name)
	end
	return result
end

function M.parse(raw, tool)
	raw = raw == nil and {} or raw
	assert(type(raw) == "table", "Tool settings must be a table")
	local names = { "channel", "repository_url" }
	if tool == "sdk" then
		names[#names + 1] = "system_image"
		for _, group in ipairs({ lists, singles }) do
			for _, name in ipairs(group) do
				names[#names + 1] = name
			end
		end
	end
	check_keys(raw, names, "Android")

	local channel = raw.channel == nil and "stable" or raw.channel
	assert(M.channels[channel], "channel must be stable, beta, or canary")
	local repository_url = raw.repository_url ~= nil and common.url(raw.repository_url) or nil
	local result = { channel = channel, repository_url = repository_url }
	if tool == "sdk" then
		for _, name in ipairs(lists) do
			local value = raw[name]
			-- mise passes true as a string when it lists versions.
			local switch = name == "sources" and tostring(value)
			if switch == "true" then
				result[name] = true -- The SDK's own API level.
			else
				result[name] = switch == "false" and {} or versions(value, name)
			end
		end
		for _, name in ipairs(singles) do
			result[name] = raw[name] ~= nil and version(raw[name], name) or nil
		end
		result.images = images(raw.system_image)
		for _, image in ipairs(result.images) do
			image.channel, image.repository_url = channel, repository_url
		end
	end
	return result
end

return M
