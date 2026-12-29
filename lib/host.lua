-- Everything that differs between operating systems.
local common = require("common")
local cmd = require("cmd")
local file = require("file")
local unix, windows = {}, {}

local function run(arguments)
	local quoted = {}
	for _, value in ipairs(arguments) do
		quoted[#quoted + 1] = "'" .. value:gsub("'", "'\\''") .. "'"
	end
	return cmd.exec(table.concat(quoted, " "))
end

function unix.path(path)
	return path
end

unix.link_folder = file.symlink

-- Hard-link the files of each source and target pair of folders.
function unix.share(folders)
	for _, pair in ipairs(folders) do
		file.mkdir(pair.target)
		run({ "cp", "-RPl", pair.source .. "/.", pair.target })
	end
end

-- Installations share these files, so an edit in one would change them all.
function unix.protect(folder)
	-- stylua: ignore
	run({
		"find", folder,
		"-type", "d", "-exec", "chmod", "u+w", "{}", "+", "-o",
		"-type", "f", "-exec", "chmod", "a-w", "{}", "+",
	})
end

-- List the packages in a store that nothing else links to, and old temporary folders.
function unix.unused(store)
	-- stylua: ignore
	return run({
		"find", store, "-mindepth", "1", "-maxdepth", "2",
		"(", "-name", "source.properties", "-links", "1", "-o", "-name", common.temporary .. "*", "-mtime", "+1", ")",
	})
end

function windows.path(path)
	return (path:gsub("/", "\\"))
end

-- Symbolic links need extra rights on Windows. Junctions don't.
function windows.link_folder(target, path)
	cmd.exec('mklink /J "%MISE_ANDROID_LINK%" "%MISE_ANDROID_TARGET%"', {
		env = { MISE_ANDROID_LINK = windows.path(path), MISE_ANDROID_TARGET = windows.path(target) },
	})
end

-- Environment variables avoid quoting problems, and "|" can't occur in a path.
local function powershell(action, paths)
	return cmd.exec(
		'powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "& $env:MISE_ANDROID_SCRIPT"',
		{
			env = {
				MISE_ANDROID_SCRIPT = RUNTIME.pluginDirPath .. "/lib/windows.ps1",
				MISE_ANDROID_ACTION = action,
				MISE_ANDROID_PATHS = windows.path(table.concat(paths, "|")),
			},
		}
	)
end

function windows.share(folders)
	local paths = {}
	for _, pair in ipairs(folders) do
		paths[#paths + 1] = pair.source
		paths[#paths + 1] = pair.target
	end
	powershell("share", paths)
end

-- Windows would share the read-only flag too, and refuse to delete the files.
function windows.protect() end

function windows.unused(store)
	return powershell("unused", { store })
end

return RUNTIME.osType == "windows" and windows or unix
