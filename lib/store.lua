-- Packages are shared between installations as hard links. The filesystem counts
-- them, so a package that only the store links to is unused. No lock is needed:
-- packages appear and disappear with a single rename.
local common = require("common")
local file = require("file")
local M = {}

local function root()
	return common.data() .. "/store"
end

-- Include the archive digest so different hosts and repositories can coexist.
function M.key(package)
	local key = package.package:gsub("/", "-") .. "-" .. package.revision .. "-" .. package.download.checksum:lower()
	assert(key:match("^[%w_][%w_.+%-]*$"), "Invalid package record")
	return key
end

local function link(source, target)
	file.mkdir(target)
	return (pcall(common.exec, { "cp", "-RPl", source .. "/.", target }))
end

-- Returns false when the package must be unpacked instead.
function M.attach(key, target)
	local source = root() .. "/" .. key
	if not file.exists(source) then
		return false
	end
	-- If the source is gone afterwards, a concurrent prune may have cut the copy short.
	if link(source, target) and file.exists(source) then
		return true
	end
	common.remove(target)
	return false
end

-- Without hard links, such as across filesystems, installations keep their own copies.
function M.publish(key, target)
	local temporary = common.temp_dir(root())
	local linked = link(target, temporary)
	if linked and os.rename(temporary, root() .. "/" .. key) then
		return
	end
	common.remove(temporary)
	-- Another process published this package first. Share its copy.
	local shared = target .. ".shared"
	if linked and M.attach(key, shared) then
		common.remove(target)
		assert(os.rename(shared, target))
	end
end

local function prune()
	local found =
		common.exec({ "find", root(), "-mindepth", "2", "-maxdepth", "2", "-name", "source.properties", "-links", "1" })
	for package in found:gmatch("([^\n]+)/source%.properties") do
		local trash = common.temp_dir(root())
		os.rename(package, trash)
		common.remove(trash)
	end
	-- Interrupted processes can leave temporary folders behind.
	common.exec({
		"find",
		root(),
		"-mindepth",
		"1",
		"-maxdepth",
		"1",
		"-name",
		".mise-android.*",
		"-mtime",
		"+1",
		"-exec",
		"rm",
		"-rf",
		"{}",
		"+",
	})
end

function M.prune()
	if not file.exists(root()) then
		return
	end
	-- Concurrent changes can interrupt the search. The next run retries.
	local ok, message = pcall(prune)
	if not ok then
		print("Skipped cleaning up unused Android packages: " .. tostring(message):match("^[^\n]*"))
	end
end

return M
