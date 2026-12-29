-- Packages are shared between installations as hard links. The filesystem counts
-- them, so a package that only the store links to is unused. No lock is needed:
-- packages appear and disappear with a single rename.
local common = require("common")
local file = require("file")
local host = require("host")
local M = {}

-- Include the archive digest so different hosts and repositories can coexist.
function M.key(package)
	local key = package.package:gsub("/", "-") .. "-" .. package.revision .. "-" .. package.download.checksum:lower()
	assert(key:match("^[%w_][%w_.+%-]*$"), "Invalid package record")
	return key
end

-- Link stored packages into { key = target } folders. Returns the keys that must
-- be unpacked instead.
function M.attach(store, targets)
	local folders, missing = {}, {}
	for _, key in ipairs(common.keys(targets)) do
		if file.exists(store .. "/" .. key) then
			folders[#folders + 1] = { key = key, source = store .. "/" .. key, target = targets[key] }
		else
			missing[key] = true
		end
	end
	if #folders > 0 then
		local shared = pcall(host.share, folders)
		for _, pair in ipairs(folders) do
			-- If the source is gone, a concurrent prune may have cut the copy short.
			if not shared or not file.exists(pair.source) then
				common.remove(pair.target)
				missing[pair.key] = true
			end
		end
	end
	return missing
end

-- Add the packages in { key = target } folders to the store. Without hard links,
-- such as across filesystems, installations keep their own copies.
function M.publish(store, targets)
	local folders, taken = {}, {}
	for _, key in ipairs(common.keys(targets)) do
		folders[#folders + 1] = { key = key, source = targets[key], target = store .. "/" .. common.unique() }
	end
	if #folders == 0 then
		return
	end
	file.mkdir(store)
	local shared = pcall(host.share, folders)
	for _, pair in ipairs(folders) do
		if not shared or not os.rename(pair.target, store .. "/" .. pair.key) then
			common.remove(pair.target)
			taken[pair.key] = shared and pair.source .. ".shared" or nil
		end
	end
	-- Another process published these first. Share its copies.
	local missing = M.attach(store, taken)
	for key, folder in pairs(taken) do
		if not missing[key] then
			common.remove(targets[key])
			assert(os.rename(folder, targets[key]))
		end
	end
end

function M.prune(store)
	if not file.exists(store) then
		return
	end
	-- Concurrent changes can interrupt this. The next run retries.
	local ok, message = pcall(function()
		for line in host.unused(store):gmatch("[^\r\n]+") do
			local name = line:gsub("[/\\]source%.properties$", ""):match("[^/\\]+$")
			local trash = store .. "/" .. common.unique()
			if os.rename(store .. "/" .. name, trash) then
				common.remove(trash)
			end
		end
	end)
	if not ok then
		print("Skipped cleaning up unused Android packages: " .. tostring(message):match("^[^\n]*"))
	end
end

return M
