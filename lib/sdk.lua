local common = require("common")
local file = require("file")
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
	ndk = "",
}

-- mise rewrites PATH entries inside an installation to its version link, which
-- another project can redirect. This link always leads to one installation.
function M.stable_path(ctx)
	local path = ctx.install_path
	assert(path and path:sub(1, 1) == "/", "Expected an absolute mise installation path")
	local id = path:match("/([%w_%-]+%-%w+)$")
	assert(id, 'Set experimental = true and install_layout = "identity" in mise settings')
	return common.data() .. "/paths/" .. id
end

function M.install(ctx, packages)
	local stable = M.stable_path(ctx)
	local root = ctx.install_path
	local installed, unpacked = {}, {}
	for _, name in ipairs(common.keys(packages)) do
		local package = packages[name]
		local key = store.key(package)
		if not store.attach(key, root .. "/" .. name) then
			installer.unpack(package, root)
			unpacked[#unpacked + 1] = name
		end
		installer.accept_license(package, root)
		installed[name] = key
	end
	-- Share packages only once they are all valid, so a failure leaves nothing behind.
	for _, name in ipairs(unpacked) do
		store.publish(installed[name], root .. "/" .. name)
	end
	common.atomic(root .. manifest, json.encode(installed))
	file.mkdir(common.data() .. "/paths")
	os.remove(stable)
	file.symlink(root, stable)
	store.prune()
end

function M.remove(ctx)
	os.remove(M.stable_path(ctx))
	local record = ctx.install_path .. manifest
	if file.exists(record) then
		-- mise deletes the folder after this hook, too late for the link counts.
		for name in pairs(json.decode(file.read(record))) do
			common.remove(ctx.install_path .. "/" .. common.package(name))
		end
	end
	store.prune()
end

function M.environment(ctx)
	local stable = M.stable_path(ctx)
	local root = ctx.install_path
	local env = {}
	local function add(key, value)
		env[#env + 1] = { key = key, value = value }
	end
	if ctx.tool == "sdk" then
		add("ANDROID_HOME", root)
	end
	for _, name in ipairs(common.keys(json.decode(file.read(root .. manifest)))) do
		assert(
			file.exists(root .. "/" .. name .. "/source.properties"),
			"Missing " .. name .. "; reinstall android:" .. ctx.tool
		)
		local family = name:match("^[^/]+")
		if family == "ndk" then
			add("ANDROID_NDK_HOME", root .. "/" .. name)
		end
		if path_folders[family] then
			add("PATH", stable .. "/" .. name .. path_folders[family])
		end
	end
	return { env_vars = env }
end

return M
