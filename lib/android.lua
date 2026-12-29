local common = require("common")
local catalog = require("catalog")
local settings = require("settings")
local M = {}

M.tools = {
	sdk = "Android SDK for an API level",
	["platform-tools"] = "adb and fastboot",
	["build-tools"] = "APK packaging and signing tools",
	["cmdline-tools"] = "Android command-line tools",
	ndk = "Android native development kit",
	emulator = "Android emulator",
}

local function request(ctx)
	assert(M.tools[ctx.tool], "Unknown Android tool: " .. tostring(ctx.tool))
	local system, arch = RUNTIME.osType, RUNTIME.archType
	assert(
		system == "linux" or system == "darwin" or (system == "windows" and arch == "amd64"),
		"Android tools are not available for " .. system .. " " .. arch
	)
	return settings.parse(ctx.options, ctx.tool)
end

local function latest(available, major)
	local best
	for version in pairs(available) do
		if (not major or version:match("^%d+") == major) and (not best or common.less(best, version)) then
			best = version
		end
	end
	return best
end

function M.plan(tool, version, options, major)
	local available = catalog.versions(tool, options)
	if version == "latest" then
		version = latest(available, major) or latest(available)
	end
	return assert(available[version], "Package list does not offer " .. tool .. "@" .. tostring(version))
end

function M.preflight(packages, options)
	local queue = common.keys(packages)
	for _, name in ipairs(queue) do
		for _, dep in ipairs(packages[name].dependencies or {}) do
			local candidate = packages[dep.package]
			if not candidate then
				candidate = M.plan(dep.package, "latest", options)
				assert(candidate.package == dep.package, "Unexpected dependency path: " .. candidate.package)
				packages[dep.package] = candidate
				queue[#queue + 1] = dep.package
			end
			if common.less(candidate.revision, dep.revision) then
				error(
					name .. " requires " .. dep.package .. " >= " .. dep.revision .. "; selected " .. candidate.revision
				)
			end
		end
	end
	return packages
end

local function resolve(ctx, options)
	local packages = {}
	local api = common.revision(ctx.version)
	local function add(package)
		assert(not packages[package.package], "Duplicate package: " .. package.package)
		packages[package.package] = package
	end
	add(M.plan(ctx.tool, api, options))
	if ctx.tool == "sdk" then
		add(M.plan("platform-tools", "latest", options))
		add(M.plan("build-tools", options.build_tools or "latest", options, api:match("^%d+")))
		add(M.plan("cmdline-tools", options.cmdline_tools or "latest", options))
		for _, tool in ipairs({ "ndk", "cmake", "emulator" }) do
			if options[tool] then
				add(M.plan(tool, options[tool], options))
			end
		end
		for _, image in ipairs(options.images) do
			add(M.plan("system-image", image.api or api, image))
		end
	end
	return M.preflight(packages, options)
end

function M.versions(ctx)
	local options = request(ctx)
	local versions = common.keys(catalog.versions(ctx.tool, options))
	table.sort(versions, common.less)
	return { versions = versions }
end

function M.install(ctx)
	local options = request(ctx)
	local sdk = require("sdk")
	sdk.locate(ctx) -- Check the install layout before fetching anything.
	sdk.install(ctx, resolve(ctx, options))
	return {}
end

function M.environment(ctx)
	return require("sdk").environment(ctx)
end

function M.uninstall(ctx)
	require("sdk").remove(ctx)
end

return M
