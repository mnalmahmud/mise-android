local common = require("common")
local file = require("file")
local host = require("host")
local json = require("json")
local installer = require("installer")
local store = require("store")
local M = {}
local manifest = "/.mise-android.json"
local path_folders = {
	["build-tools"] = "",
	["cmdline-tools"] = "/bin",
	["platform-tools"] = "",
	cmake = "/bin",
	emulator = "",
	extras = "",
	ndk = "",
}

-- Returns the installation, the shared store and a stable path to the installation.
-- mise rewrites PATH entries inside an installation to its version link, which
-- another project can redirect. The stable path always leads to one installation.
function M.locate(ctx)
	local root = assert(ctx.install_path, "mise did not provide an installation path"):gsub("\\", "/")
	local data, id = root:match("^(.+)/[^/]+/([%w_%-]+%-%w+)$")
	assert(id, 'Set experimental = true and install_layout = "identity" in mise settings')
	return root, data .. "/android/store", data .. "/android/paths/" .. id
end

local function remove_link(path)
	if file.stat(path) then
		file.remove(path)
	end
end

local function records(root)
	return json.decode(file.read(root .. manifest))
end

function M.install(ctx, packages)
	local root, store_path, stable = M.locate(ctx)
	local installed, targets, unpacked = {}, {}, {}
	for name, package in pairs(packages) do
		installed[name] = store.key(package)
		targets[installed[name]] = root .. "/" .. name
	end
	local missing = store.attach(store_path, targets)
	for _, name in ipairs(common.keys(packages)) do
		local key = installed[name]
		if missing[key] then
			installer.unpack(packages[name], targets[key])
			unpacked[key] = targets[key]
		end
	end
	installer.accept_licenses(packages, root)
	-- Share packages only once they are all valid, so a failure leaves nothing behind.
	store.publish(store_path, unpacked)
	local names = {}
	for name, package in pairs(packages) do
		names[name] = { on_path = not package.files_only }
	end
	common.write(root .. manifest, json.encode(names))
	file.mkdir(assert(stable:match("^(.*)/")))
	remove_link(stable)
	host.link_folder(root, stable)
	store.prune(store_path)
end

function M.remove(ctx)
	local root, store_path, stable = M.locate(ctx)
	remove_link(stable)
	if file.exists(root .. manifest) then
		-- mise deletes the folder after this hook, too late for the link counts.
		for name in pairs(records(root)) do
			common.remove(root .. "/" .. common.package(name))
		end
	end
	store.prune(store_path)
end

function M.environment(ctx)
	local root, _, stable = M.locate(ctx)
	local env = {}
	local function add(key, value)
		env[#env + 1] = { key = key, value = host.path(value) }
	end
	if ctx.tool == "sdk" then
		add("ANDROID_HOME", root)
		add("ANDROID_SDK_ROOT", root) -- Older tools read this name.
	end
	local installed = records(root)
	for _, name in ipairs(common.keys(installed)) do
		assert(
			file.exists(root .. "/" .. name .. "/source.properties"),
			"Missing " .. name .. "; reinstall android:" .. ctx.tool
		)
		local family = name:match("^[^/]+")
		-- Version 0.3.0 and earlier recorded a string for each package.
		local on_path = type(installed[name]) ~= "table" or installed[name].on_path
		if on_path and family == "ndk" then
			add("ANDROID_NDK_HOME", root .. "/" .. name)
		end
		if on_path and path_folders[family] then
			add("PATH", stable .. "/" .. name .. path_folders[family])
		end
	end
	return { env_vars = env }
end

return M
