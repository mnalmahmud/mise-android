local common = require("common")
local xml = require("xml")
local file = require("file")
local M = {}

local function download(package, timeout)
	local item = assert(package.download, "Missing archive for " .. package.package)
	local length = ({ sha1 = 40, sha256 = 64, sha512 = 128 })[item.checksum_type]
	if not length or type(item.checksum) ~= "string" or #item.checksum ~= length or item.checksum:find("[^%x]") then
		error("Missing or invalid archive checksum for " .. package.package)
	end
	if not item.size or item.size < 1 or item.size ~= math.floor(item.size) or item.size > 9007199254740991 then
		error("Missing or invalid archive size for " .. package.package)
	end
	common.url(item.url)
	local digest = item.checksum:lower()
	local directory = assert(RUNTIME.cacheDirPath, "mise did not provide a cache folder")
		.. "/archives/"
		.. item.checksum_type
		.. "/"
		.. digest
	local archive = directory .. "/package.zip"
	local stat = file.stat(archive)
	if stat and stat.is_file and stat.size == item.size and common.digest(archive, item.checksum_type) == digest then
		return archive
	end
	-- Separate mise data directories can share one archive cache.
	local temporary = common.temp(directory)
	local ok, message = pcall(function()
		print("Downloading " .. item.url)
		common.download(item.url, temporary, item.size, timeout)
		print("Verifying " .. package.package .. " checksum")
		if file.stat(temporary).size ~= item.size or common.digest(temporary, item.checksum_type) ~= digest then
			error("Archive checksum or size mismatch for " .. package.package)
		end
		assert(os.rename(temporary, archive))
	end)
	os.remove(temporary)
	if not ok then
		error(message)
	end
	return archive
end

local function package_root(directory)
	if file.exists(directory .. "/source.properties") then
		return directory
	end
	local root
	for _, child in ipairs(file.list(directory)) do
		if common.is_dir(child) and file.exists(child .. "/source.properties") then
			if root then
				error("Archive contains multiple Android packages")
			end
			root = child
		end
	end
	return assert(root, "Archive is missing Android source.properties")
end

function M.accept_license(package, workspace, root)
	local license = package.license
	if not license then
		return
	end
	if type(license.text) ~= "string" or license.text == "" then
		error("Package list is missing the license text for " .. package.package)
	end
	local source = workspace .. "/license"
	common.atomic(source, license.text)
	local digest = common.digest(source, "sha1")
	local path = root .. "/licenses/" .. license.id
	local text = file.exists(path) and common.read(path) or ""
	for line in text:gmatch("[^\r\n]+") do
		if line == digest then
			return
		end
	end
	common.atomic(path, text .. ((text == "" or text:sub(-1) == "\n") and "" or "\n") .. digest .. "\n")
end

local function verify(directory, package)
	local properties = common.read(directory .. "/source.properties")
	local value = ("\n" .. properties):match("[\r\n]%s*Pkg%.Revision%s*=%s*([^\r\n]+)")
	-- Google's XML only records the preview ordinal, even for NDK beta builds.
	local revision = value and common.revision(value):gsub("%-%a+%.", "-rc.")
	assert(
		revision == package.revision,
		"Expected " .. package.package .. "@" .. package.revision .. ", found " .. tostring(revision)
	)
	if file.exists(directory .. "/package.xml") then
		local root = xml.parse(common.read(directory .. "/package.xml"))
		local node = root.name == "localPackage" and root or xml.child(root, "localPackage")
		assert(
			node and (node.attrs.path or ""):gsub(";", "/") == package.package,
			"Installed package has the wrong name: " .. package.package
		)
	end
end

function M.ensure(package, destination, workspace, timeout)
	if file.exists(destination) then
		verify(destination, package)
		return false
	end
	local archive = download(package, timeout)
	local directory = common.temp_dir(workspace)
	print("Unpacking " .. package.package)
	common.exec({ "unzip", "-q", "-o", archive, "-d", directory }, timeout)
	local root = package_root(directory)
	verify(root, package)
	common.atomic(root .. "/package.xml", package.metadata)
	common.mkdir(assert(destination:match("^(.*)/[^/]+$")))
	assert(os.rename(root, destination))
	return true
end

return M
