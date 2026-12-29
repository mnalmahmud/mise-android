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
		system == "linux" or system == "darwin" or system == "windows",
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
	local package = available[version]
	assert(package, "Package list does not offer " .. tool .. "@" .. tostring(version))
	return package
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
	local function add(package, files_only)
		assert(not packages[package.package], "Duplicate package: " .. package.package)
		package.files_only = files_only
		packages[package.package] = package
	end
	-- The first version listed is the one that runs. Others only add files.
	local function add_versions(tool, versions, major)
		for index, version in ipairs(versions) do
			add(M.plan(tool, version, options, major), index > 1)
		end
	end
	add(M.plan(ctx.tool, api, options))
	if ctx.tool == "sdk" then
		local function default(versions)
			return versions[1] and versions or { "latest" }
		end
		add(M.plan("platform-tools", "latest", options))
		add_versions("build-tools", default(options.build_tools), api:match("^%d+"))
		add_versions("cmdline-tools", default(options.cmdline_tools))
		add_versions("ndk", options.ndk)
		add_versions("cmake", options.cmake)
		add_versions("skiaparser", options.skiaparser)
		add_versions("sdk", options.platforms)
		add_versions("sources", options.sources == true and { (api:gsub("%-ext.*", "")) } or options.sources)
		for tool, version in pairs({ emulator = options.emulator, ["extras/google/auto"] = options.desktop_head_unit }) do
			add(M.plan(tool, version, options))
		end
		for _, image in ipairs(options.images) do
			add(M.plan("system-image", image.api or api, image))
		end
	end
	return M.preflight(packages, options)
end

-- Only the user can agree to a license, so installing needs their consent.
local function check_consent(packages)
	local licenses = {}
	for _, package in pairs(packages) do
		if package.license then
			licenses[package.license.id] = true
		end
	end
	if next(licenses) and os.getenv("ANDROID_SDK_ACCEPT_LICENSES") ~= "1" then
		error(
			"These Android packages need you to accept: "
				.. table.concat(common.keys(licenses), ", ")
				.. "\nRead https://developer.android.com/studio/terms and, if you agree, run this and install again:\n"
				.. "mise set -g ANDROID_SDK_ACCEPT_LICENSES=1",
			0
		)
	end
end

function M.versions(ctx)
	local options = request(ctx)
	local versions = {}
	for version in pairs(catalog.versions(ctx.tool, options)) do
		-- mise would pick an SDK extension such as 36-ext.19 as the latest API level.
		if not version:find("-ext", 1, true) then
			versions[#versions + 1] = version
		end
	end
	table.sort(versions, common.less)
	return { versions = versions }
end

function M.install(ctx)
	local options = request(ctx)
	local sdk = require("sdk")
	sdk.locate(ctx) -- Check the install layout before fetching anything.
	local packages = resolve(ctx, options)
	check_consent(packages)
	sdk.install(ctx, packages)
	return {}
end

function M.environment(ctx)
	return require("sdk").environment(ctx)
end

function M.uninstall(ctx)
	require("sdk").remove(ctx)
end

return M
