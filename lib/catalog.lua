local common = require("common")
local settings = require("settings")
local xml = require("xml")
local M = {}
local repositories = {}
local versioned = { ["build-tools"] = true, ["cmdline-tools"] = true, cmake = true, ndk = true }
local linux_native = { ndk = true, ["platform-tools"] = true, ["build-tools"] = true, cmake = true, emulator = true }
M.default_url = "https://dl.google.com/android/repository/repository2-3.xml"

function M.repository_url(tool, options)
	if tool == "system-image" then
		return options.repository_url
			or (
				"https://dl.google.com/android/repository/sys-img/"
				.. (options.variant or "google_apis")
				.. "/sys-img2-3.xml"
			)
	end
	return options.repository_url or M.default_url
end

local function archive(node, system, architecture, path)
	local host = ({ linux = "linux", darwin = "macosx", windows = "windows" })[system]
	local arch = ({ amd64 = "x64", x86_64 = "x64", arm64 = "aarch64", aarch64 = "aarch64" })[architecture]
	if not node or not host or not arch then
		return nil
	end
	for _, item in ipairs(node.children) do
		if item.name == "archive" then
			local os_name, cpu, bits =
				xml.text(item, "host-os"), xml.text(item, "host-arch"), xml.text(item, "host-bits")
			-- These native Linux packages omit host-arch in older repository entries.
			if cpu == "" and os_name == "linux" and linux_native[path:match("^[^/]+")] then
				cpu = "x64"
			end
			if (os_name == "" or os_name == host) and (cpu == "" or cpu == arch) and (bits == "" or bits == "64") then
				local complete = xml.child(item, "complete")
				if complete and xml.text(complete, "url") ~= "" then
					return complete
				end
			end
		end
	end
end

local function package_revision(node, path)
	if not node then
		error("Missing version for " .. path)
	end
	local parts = {}
	for _, name in ipairs({ "major", "minor", "micro" }) do
		local value = xml.text(node, name)
		if value == "" then
			if name == "major" then
				error("Missing version for " .. path)
			end
		elseif not value:match("^%d+$") then
			error("Invalid version for " .. path)
		else
			parts[#parts + 1] = value
		end
	end
	local result = table.concat(parts, ".")
	local preview = xml.text(node, "preview")
	if preview ~= "" then
		if not preview:match("^%d+$") then
			error("Invalid preview version for " .. path)
		end
		if tonumber(preview) > 0 then
			result = result .. "-rc." .. preview
		end
	end
	return common.revision(result)
end

function M.dependencies(node)
	local result = {}
	local dependencies = xml.child(node, "dependencies")
	for _, dependency in ipairs(dependencies and dependencies.children or {}) do
		if dependency.name == "dependency" then
			local path = common.package((dependency.attrs.path or ""):gsub(";", "/"))
			local minimum = xml.child(dependency, "min-revision")
			result[#result + 1] = {
				package = path,
				revision = minimum and package_revision(minimum, path) or "0",
			}
		end
	end
	return result
end

local function select_version(path, tool, options, architecture)
	if tool == "sdk" then
		local api = path:match("^platforms/android%-(%d[%d%.]*)$")
		return api and common.revision(api) or nil
	elseif tool == "system-image" then
		local api, variant, arch = path:match("^system%-images/android%-(%d[%d%.]*)/([^/]+)/([^/]+)$")
		if
			api
			and variant == (options.variant or "google_apis")
			and arch == (options.arch or settings.image_arch(architecture))
		then
			return common.revision(api)
		end
	elseif versioned[tool] then
		local family, version = path:match("^([^/]+)/([^/]+)$")
		if family == tool and version ~= "latest" then
			return common.revision(version)
		end
	elseif path == tool and not path:match("^platforms/") and not path:match("^system%-images/") then
		return false
	end
end

local function absolute_url(base, path)
	if path:match("^%a[%w+.-]*:") then
		return path
	end
	if path:sub(1, 1) == "/" then
		return (base:match("^(https://[^/]+)") or "file://") .. path
	end
	return (base:match("^(.*)/") or base) .. "/" .. path
end

local function find_license(root, node)
	local reference = xml.child(node, "uses-license")
	if not reference then
		return nil
	end
	local id = common.package(reference.attrs.ref or "")
	assert(not id:find("/", 1, true), "Invalid Android license name")
	for _, child in ipairs(root.children) do
		if child.name == "license" and child.attrs.id == id then
			return { id = id, text = child.text, node = child }
		end
	end
	return { id = id }
end

local function metadata(root, node)
	local attrs = {}
	for key, value in pairs(root.attrs) do
		if key:match("^xmlns:") then
			attrs[key] = value
		end
	end
	local prefix = "mise"
	while attrs["xmlns:" .. prefix] do
		prefix = prefix .. "_"
	end
	attrs["xmlns:" .. prefix] = "http://schemas.android.com/repository/android/common/02"
	local local_package = { name = "localPackage", attrs = { path = node.attrs.path }, children = {} }
	local keep = {
		["type-details"] = true,
		revision = true,
		["display-name"] = true,
		["uses-license"] = true,
		dependencies = true,
	}
	for _, child in ipairs(node.children) do
		if keep[child.name] then
			local_package.children[#local_package.children + 1] = child
		end
	end
	local children = { local_package }
	local license = find_license(root, node)
	if license and license.node then
		table.insert(children, 1, license.node)
	end
	return '<?xml version="1.0" encoding="UTF-8"?>\n'
		.. xml.serialize({ qualified = prefix .. ":repository", attrs = attrs, children = children })
		.. "\n"
end

-- Return the version to offer and its exact revision, or nil if the channel excludes it.
local function release(node, path, selected, channel)
	local reference = xml.child(node, "channelRef")
	local id = reference and reference.attrs.ref or "channel-0"
	local number = assert(id:match("^channel%-(%d+)$"), "Invalid channel for " .. path)
	if tonumber(number) > settings.channels[channel] then
		return nil
	end
	local revision = package_revision(xml.child(node, "revision"), path)
	local preview = revision:match("%-.*$")
	if preview and channel == "stable" then
		return nil
	end
	local version = selected or revision
	if preview and not version:find("-", 1, true) then
		version = version .. preview
	end
	return version, revision
end

local function describe(root, node, path, revision, download, url)
	local checksum = xml.child(download, "checksum")
	return {
		package = path,
		revision = revision,
		dependencies = M.dependencies(node),
		license = find_license(root, node),
		-- Listing versions doesn't need this, so build it on request.
		metadata = function()
			return metadata(root, node)
		end,
		download = {
			url = absolute_url(url, xml.text(download, "url")),
			checksum_type = checksum and (checksum.attrs.type or "sha1") or "",
			checksum = checksum and common.trim(checksum.text) or "",
			size = tonumber(xml.text(download, "size")),
		},
	}
end

-- An API level offers its newest revision. Any other duplicate is ambiguous.
local function prefer(previous, package, tool)
	if not previous then
		return package
	end
	if previous.package == package.package then
		if (tool == "sdk" or tool == "system-image") and previous.revision ~= package.revision then
			return common.less(previous.revision, package.revision) and package or previous
		end
		if
			previous.revision == package.revision
			and previous.download.url == package.download.url
			and previous.download.checksum == package.download.checksum
		then
			return previous
		end
	end
	error("More than one package matches " .. tool .. ": " .. package.package)
end

local function versions(root, tool, channel, system, architecture, url, options)
	if root.name ~= "sdk-repository" and root.name ~= "sdk-sys-img" then
		error("Not an Android package list")
	end
	assert(settings.channels[channel], "Unknown release channel")
	local result = {}
	local function add(node)
		local path = (node.attrs.path or ""):gsub(";", "/")
		local selected = select_version(path, tool, options or {}, architecture)
		if selected == nil then
			return
		end
		common.package(path)
		local version, revision = release(node, path, selected, channel)
		local download = version and archive(xml.child(node, "archives"), system, architecture, path)
		if download then
			local package = describe(root, node, path, revision, download, url)
			result[version] = prefer(result[version], package, tool)
		end
	end
	for _, node in ipairs(root.children) do
		if node.name == "remotePackage" then
			add(node)
		end
	end
	if next(result) == nil then
		error("No " .. channel .. " versions of " .. tool .. " are available for this machine")
	end
	return result
end

function M.fetch(url)
	local path = common.local_path(url)
	if path then
		return require("file").read(path)
	end
	local response = require("http").get({ url = url })
	assert(response.status_code == 200, "Could not fetch " .. url .. ": HTTP " .. tostring(response.status_code))
	return response.body
end

function M.parse(data, tool, channel, system, architecture, url, options)
	return versions(
		xml.parse(data),
		tool,
		channel or "stable",
		system or RUNTIME.osType,
		architecture or RUNTIME.archType,
		url or M.default_url,
		options
	)
end

function M.versions(tool, options)
	local url = M.repository_url(tool, options)
	if not repositories[url] then
		repositories[url] = xml.parse(M.fetch(url))
	end
	return versions(repositories[url], tool, options.channel, RUNTIME.osType, RUNTIME.archType, url, options)
end

return M
