local common = require("common")
local xml = require("xml")
local archiver = require("archiver")
local checksum = require("checksum")
local file = require("file")
local http = require("http")
local M = {}

local function download(package)
	local item = package.download
	local length = ({ sha1 = 40, sha256 = 64, sha512 = 128 })[item.checksum_type]
	if not length or #item.checksum ~= length or item.checksum:find("[^%x]") then
		error("Missing or invalid archive checksum for " .. package.package)
	end
	if not item.size or item.size < 1 or item.size ~= math.floor(item.size) then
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
	local function valid(path)
		return file.stat(path).size == item.size and checksum.digest(path, item.checksum_type) == digest
	end
	if file.exists(archive) and valid(archive) then
		return archive
	end
	-- Concurrent installations and separate mise data folders can share this cache.
	local temporary = common.temp(directory)
	local ok, message = pcall(function()
		print("Downloading " .. item.url)
		local source = common.local_path(item.url)
		if source then
			common.exec({ "cp", source, temporary })
		else
			http.download_file({ url = item.url }, temporary)
		end
		if not valid(temporary) then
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
		if file.stat(child).is_dir and file.exists(child .. "/source.properties") then
			if root then
				error("Archive contains multiple Android packages")
			end
			root = child
		end
	end
	return assert(root, "Archive is missing Android source.properties")
end

function M.accept_license(package, root)
	local license = package.license
	if not license then
		return
	end
	if type(license.text) ~= "string" or license.text == "" then
		error("Package list is missing the license text for " .. package.package)
	end
	local path = root .. "/licenses/" .. license.id
	local text = file.exists(path) and file.read(path) or ""
	-- mise only hashes files, so write the license text to one first.
	local source = common.temp(root)
	common.atomic(source, license.text)
	local digest = checksum.digest(source, "sha1")
	os.remove(source)
	for line in text:gmatch("[^\r\n]+") do
		if line == digest then
			return
		end
	end
	common.atomic(path, text .. ((text == "" or text:sub(-1) == "\n") and "" or "\n") .. digest .. "\n")
end

local function verify(directory, package)
	local properties = file.read(directory .. "/source.properties")
	local value = ("\n" .. properties):match("[\r\n]%s*Pkg%.Revision%s*=%s*([^\r\n]+)")
	-- Google's XML only records the preview ordinal, even for NDK beta builds.
	local revision = value and common.revision(value):gsub("%-%a+%.", "-rc.")
	assert(
		revision == package.revision,
		"Expected " .. package.package .. "@" .. package.revision .. ", found " .. tostring(revision)
	)
	if file.exists(directory .. "/package.xml") then
		local root = xml.parse(file.read(directory .. "/package.xml"))
		local node = root.name == "localPackage" and root or xml.child(root, "localPackage")
		assert(
			node and (node.attrs.path or ""):gsub(";", "/") == package.package,
			"Installed package has the wrong name: " .. package.package
		)
	end
end

function M.unpack(package, root)
	local archive = download(package)
	local temporary = common.temp_dir(root)
	print("Unpacking " .. package.package)
	archiver.decompress(archive, temporary)
	local source = package_root(temporary)
	verify(source, package)
	common.atomic(source .. "/package.xml", package.metadata)
	-- Installations share these files, so an edit in one would change them all.
	common.exec({
		"find",
		source,
		"-type",
		"d",
		"-exec",
		"chmod",
		"u+w",
		"{}",
		"+",
		"-o",
		"-type",
		"f",
		"-exec",
		"chmod",
		"a-w",
		"{}",
		"+",
	})
	local target = root .. "/" .. package.package
	file.mkdir(assert(target:match("^(.*)/[^/]+$")))
	assert(os.rename(source, target))
	if source ~= temporary then
		common.remove(temporary)
	end
end

return M
