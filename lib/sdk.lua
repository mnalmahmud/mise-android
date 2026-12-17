local common = require("common")
local file = require("file")
local json = require("json")
local installer = require("installer")
local M = {}
local manifest = "/.mise-android.json"

local function data()
	local base = os.getenv("MISE_DATA_DIR")
		or ((os.getenv("XDG_DATA_HOME") or (assert(os.getenv("HOME")) .. "/.local/share")) .. "/mise")
	assert(base:sub(1, 1) == "/", "mise's data folder must be absolute")
	return base .. "/android"
end

function M.check_path(ctx)
	local path = ctx.install_path
	assert(path and path:sub(1, 1) == "/", "Expected an absolute mise installation path")
	local id = path:match("/([%w_%-]+%-%w+)$")
	assert(id, 'Set experimental = true and install_layout = "identity" in mise settings')
	return data() .. "/paths/" .. id
end

local function link(target, path)
	common.mkdir(assert(path:match("^(.*)/[^/]+$")))
	common.exec({ "ln", "-s", target, path })
end

-- Include the archive digest so different hosts and repositories can coexist.
local function location(name, key)
	assert(key:match("^[%w%.%-]+%-%x+$"), "Invalid package record")
	return data() .. "/packages/" .. common.package(name) .. "/" .. key
end

local function records(root)
	return json.decode(common.read(root .. manifest))
end

-- Each stable PATH link also points to the package list of a live installation.
local function release(unused)
	local paths = data() .. "/paths"
	if file.exists(paths) then
		for _, path in ipairs(file.list(paths)) do
			if file.exists(path .. manifest) then
				for name, key in pairs(records(path)) do
					if unused[name] == key then
						unused[name] = nil
					end
				end
			end
		end
	end
	for name, key in pairs(unused) do
		local dir = location(name, key)
		if file.exists(dir) then
			common.exec({ "chmod", "-R", "u+w", dir })
			common.remove(dir)
		end
	end
end

local function attach(root, package, source)
	local target = root .. "/" .. package.package
	if package.package:match("^cmdline%-tools/") then
		-- Google resolves the SDK relative to the physical launcher directory.
		common.mkdir(target)
		for _, entry in ipairs(file.list(source)) do
			local name = entry:match("([^/]+)$")
			if name == "lib" then
				link(entry, target .. "/lib")
			else
				common.exec({ "cp", "-R", entry, target })
			end
		end
		-- A reused package is read-only. Keep the copied launchers removable.
		common.exec({ "chmod", "-R", "u+w", target .. "/bin" })
		assert(
			file.exists(target .. "/bin/sdkmanager") and file.exists(target .. "/lib"),
			"Incomplete command-line tools"
		)
	else
		link(source, target)
	end
end

-- Only the lock holder uses this directory. Record the intended changes before
-- publishing any package so a later process can clean up after a hard stop.
local function recover(workspace)
	if file.exists(workspace .. manifest) then
		release(records(workspace))
	end
	if file.exists(workspace) then
		common.remove(workspace)
	end
end

function M.lock(timeout, run)
	return require("lock").run(data() .. "/install.lock", timeout, function()
		local workspace = data() .. "/staging"
		recover(workspace)
		local ok, message = pcall(run, workspace)
		if not ok then
			recover(workspace)
			error(message)
		end
	end)
end

function M.install(ctx, packages, timeout, workspace)
	local alias = M.check_path(ctx)
	local root = ctx.install_path
	local installed = {}
	for name, package in pairs(packages) do
		local key = common.revision(package.revision) .. "-" .. package.download.checksum:lower()
		location(name, key)
		installed[name] = key
	end
	common.atomic(workspace .. manifest, json.encode(installed))
	for _, name in ipairs(common.keys(packages)) do
		local package = packages[name]
		local source = location(name, installed[name])
		local created = installer.ensure(package, source, workspace, timeout)
		installer.accept_license(package, workspace, root)
		attach(root, package, source)
		if created then
			common.exec({ "chmod", "-R", "a-w", source }, timeout)
		end
	end
	common.atomic(root .. manifest, json.encode(installed))
	os.remove(alias)
	link(root, alias)
	common.remove(workspace)
end

function M.remove(ctx, workspace)
	local alias = M.check_path(ctx)
	if not file.exists(ctx.install_path .. manifest) then
		return
	end
	common.atomic(workspace .. manifest, common.read(ctx.install_path .. manifest))
	os.remove(alias)
	recover(workspace)
end

function M.environment(ctx)
	local alias = M.check_path(ctx)
	local root = ctx.install_path
	local env = {}
	local function add(key, value)
		env[#env + 1] = { key = key, value = value }
	end
	if ctx.tool == "sdk" then
		add("ANDROID_HOME", root)
	end
	local packages = records(root)
	for _, name in ipairs(common.keys(packages)) do
		local key = packages[name]
		local source = location(name, key)
		assert(
			file.exists(root .. "/" .. name .. "/source.properties"),
			"Missing " .. name .. "; reinstall android:" .. ctx.tool
		)
		local family = name:match("^[^/]+")
		if family == "ndk" then
			add("ANDROID_NDK_HOME", source)
		end
		if family == "cmdline-tools" then
			assert(
				file.exists(alias .. "/" .. name .. "/lib"),
				"Missing command-line tools; reinstall android:" .. ctx.tool
			)
			add("PATH", alias .. "/" .. name .. "/bin")
		elseif family == "cmake" then
			add("PATH", source .. "/bin")
		elseif family == "build-tools" or family == "ndk" or family == "platform-tools" or family == "emulator" then
			add("PATH", source)
		end
	end
	return { env_vars = env }
end
return M
