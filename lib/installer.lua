local common = require("common")
local xml = require("xml")
local archiver = require("archiver")
local checksum = require("checksum")
local file = require("file")
local host = require("host")
local http = require("http")
local M = {}

local function copy(source, target)
	local input, output = assert(io.open(source, "rb")), assert(io.open(target, "wb"))
	for block in
		function()
			return input:read(1048576)
		end
	do
		assert(output:write(block))
	end
	input:close()
	assert(output:close())
end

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
	file.mkdir(directory)
	local temporary = directory .. "/" .. common.unique()
	local ok, message = pcall(function()
		print("Downloading " .. item.url)
		local source = common.local_path(item.url)
		if source then
			copy(source, temporary)
		else
			http.download_file({ url = item.url }, temporary)
		end
		if not valid(temporary) then
			error("Archive checksum or size mismatch for " .. package.package)
		end
		file.move(temporary, archive)
	end)
	common.remove(temporary)
	if not ok then
		error(message)
	end
	return archive
end

-- Android tools recognize a license by the SHA-1 of its text, after joining wrapped lines.
function M.license_text(text)
	text = text:gsub("(%s)[ \t]+", "%1"):gsub("\n+", function(breaks)
		return #breaks == 1 and " " or breaks
	end)
	return common.trim((text:gsub(" +", " ")))
end

function M.accept_licenses(packages, root)
	local digests, files = {}, {}
	for _, name in ipairs(common.keys(packages)) do
		local license = packages[name].license
		if license then
			assert(license.text and license.text ~= "", "Package list is missing the license text for " .. name)
			if not digests[license.text] then
				local source = root .. "/" .. common.unique()
				common.write(source, M.license_text(license.text))
				digests[license.text] = checksum.digest(source, "sha1")
				common.remove(source)
				files[license.id] = (files[license.id] or "") .. digests[license.text] .. "\n"
			end
		end
	end
	file.mkdir(root .. "/licenses")
	for id, content in pairs(files) do
		common.write(root .. "/licenses/" .. id, content)
	end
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

function M.unpack(package, target)
	local archive = download(package)
	print("Unpacking " .. package.package)
	-- Most archives hold a single folder. CMake's has several, which can't be stripped.
	local stripped = pcall(archiver.decompress, archive, target, { strip_components = 1 })
	if not stripped or not file.exists(target .. "/source.properties") then
		common.remove(target)
		archiver.decompress(archive, target)
	end
	assert(file.exists(target .. "/source.properties"), "Archive is missing Android source.properties")
	verify(target, package)
	common.write(target .. "/package.xml", package.metadata())
	host.protect(target)
end

return M
