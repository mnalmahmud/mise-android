-- These checks run both in Lua 5.1 and in mise's embedded Lua interpreter.
local root = RUNTIME and RUNTIME.pluginDirPath or "."
if not RUNTIME then
	RUNTIME = { osType = "linux", archType = "amd64", pluginDirPath = root }
	package.path = root .. "/lib/?.lua;" .. package.path
	package.preload.file = function()
		return {}
	end
	package.preload.json = function()
		return {}
	end
end
local common = require("common")
local settings = require("settings")
local xml = require("xml")
local catalog = require("catalog")
local android = require("android")
local count = 0
local function check(name, run)
	local ok, message = pcall(run)
	if not ok then
		error(name .. ": " .. tostring(message))
	end
	count = count + 1
end
local function equal(actual, expected)
	assert(actual == expected, "expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function rejects(run)
	assert(not pcall(run), "invalid input was accepted")
end
local function read(path)
	local stream = assert(io.open(path, "rb"))
	local content = stream:read("*a")
	stream:close()
	return content
end
local sample = read(root .. "/tests/data/repository.xml")

check("version normalization", function()
	equal(common.revision("030.00.01 rc2"), "30.0.1-rc.2")
	equal(common.revision("1.0beta3"), "1.0-beta.3")
end)
check("preview ordering", function()
	local values = { "30.0.1", "30.0.1-beta.1", "30.0.1-rc.1", "29.9", "30.0.1-alpha.9" }
	table.sort(values, common.less)
	equal(table.concat(values, ","), "29.9,30.0.1-alpha.9,30.0.1-beta.1,30.0.1-rc.1,30.0.1")
	assert(not common.less("1.0", "1.0.0"))
	assert(not common.less("1.0.0", "1.0"))
	assert(common.less("1.0.1", "1.1"))
end)
for _, value in ipairs({ "../ndk", "/ndk", "ndk/../x", "ndk;echo", "$(id)", "ndk//x", "-x", "ndk/", false }) do
	check("invalid package " .. tostring(value), function()
		rejects(function()
			common.package(value)
		end)
	end)
end
for _, value in ipairs({ "", "1..2", "1.", "1.2-x.3", "not-a-version", false, 30 }) do
	check("invalid version " .. tostring(value), function()
		rejects(function()
			common.revision(value)
		end)
	end)
end
for _, options in ipairs({
	{ unknown = true },
	{ channel = false },
	{ channel = "dev" },
	{ timeout = 60 },
	{ packages = false },
	{ packages = { ndk = 30 } },
	{ packages = { sdk = "36" } },
	{ repository_url = false },
}) do
	check("invalid option " .. count, function()
		rejects(function()
			settings.parse(options, "sdk")
		end)
	end)
end
check("standalone packages reject bundle options", function()
	rejects(function()
		settings.parse({ packages = {} }, "ndk")
	end)
end)
for _, url in ipairs({
	"",
	"http://example.invalid/repo",
	"https://[",
	"https:///repo",
	"https://example.invalid:bad/repo",
	"file:relative.xml",
	"file://remote.invalid/repo",
	"https://example.invalid/white space",
	"https://example.invalid:0/repo",
}) do
	check("invalid URL " .. url, function()
		rejects(function()
			common.url(url)
		end)
	end)
end
check("valid URLs", function()
	for _, url in ipairs({ "https://example.invalid/repo", "https://[::1]:443/repo", "file:///tmp/repo" }) do
		equal(common.url(url), url)
	end
end)
check("XML names, attributes, entities, and comments", function()
	local node = xml.parse(
		[=[<?xml version="1.0"?><r:root xmlns:r="test"><!-- hi --><child a='x &amp; y'>a &#65; &#x42;<![CDATA[<raw>]]></child></r:root>]=]
	)
	equal(node.name, "root")
	equal(node.children[1].attrs.a, "x & y")
	equal(node.children[1].text, "a A B<raw>")
end)
check("XML serialization preserves license text and attributes", function()
	local node = xml.parse(
		'<r:root xmlns:r="test" label="A &amp; B"><license id="sdk">A &amp; B &lt; C &quot;quoted&quot;</license></r:root>'
	)
	local copy = xml.parse(xml.serialize(node))
	equal(copy.attrs.label, "A & B")
	equal(xml.child(copy, "license").text, 'A & B < C "quoted"')
end)
check("XML line endings match Android license hashing", function()
	equal(xml.parse("<license>first\r\nsecond\rthird</license>").text, "first\nsecond\nthird")
end)
for _, source in ipairs({
	"not XML",
	"<a>",
	"<a></b>",
	"<a/><b/>",
	"<a x='1' x='2'/>",
	"<a x='1/>",
	"<!DOCTYPE a><a/>",
	"<a>&outside;</a>",
	"<a>bare &</a>",
	"<!--",
}) do
	check("invalid XML " .. source, function()
		rejects(function()
			xml.parse(source)
		end)
	end)
end
check("platform tool source and checksum", function()
	local package = catalog.parse(sample, "platform-tools", "stable", "linux", "amd64")["37.0.1"]
	equal(package.package, "platform-tools")
	equal(package.download.checksum_type, "sha1")
	assert(package.download.url:match("platform%-tools_r37.0.1%-linux.zip$"))
end)
check("SDK platform versions", function()
	local values = catalog.parse(sample, "sdk", "stable", "linux", "amd64")
	equal(values["36"].package, "platforms/android-36")
	equal(values["36"].revision, "2")
	equal(values["34"].revision, "3")
end)
check("only known tools can be requested", function()
	for _, tool in ipairs({ "platforms/android-34", "system-images/android-36/google_apis/x86_64" }) do
		rejects(function()
			android.versions({ tool = tool, options = {} })
		end)
	end
end)
check("previews excluded from stable", function()
	local stable = catalog.parse(sample, "ndk", "stable", "linux", "amd64")
	for version in pairs(stable) do
		assert(not version:find("-", 1, true))
	end
	assert(catalog.parse(sample, "ndk", "canary", "linux", "amd64")["30.0.14904198-rc.1"])
end)
check("host-specific downloads", function()
	local values = catalog.parse(sample, "cmdline-tools", "stable", "darwin", "arm64")
	assert(not values.latest)
	for _, package in pairs(values) do
		assert(package.download.url:find("arm64", 1, true))
	end
end)
check("Windows downloads and file URLs", function()
	local ndk = catalog.parse(sample, "ndk", "stable", "windows", "amd64")["30.0.16248370"]
	assert(ndk.download.url:match("windows%.zip$"))
	equal(common.local_path("file:///C:/a%20b.zip"), "C:/a b.zip")
	equal(common.local_path("file:///a%20b.zip"), "/a b.zip")
end)
check("Windows on ARM uses x64 packages, except the emulator", function()
	local function parse(tool, cpus)
		local archives = ""
		for _, cpu in ipairs(cpus) do
			archives = archives
				.. "<archive><host-os>windows</host-os><host-arch>"
				.. cpu
				.. "</host-arch><complete><url>"
				.. cpu
				.. ".zip</url></complete></archive>"
		end
		local data = '<sdk-repository><remotePackage path="'
			.. tool
			.. '"><revision><major>1</major></revision><archives>'
			.. archives
			.. "</archives></remotePackage></sdk-repository>"
		return catalog.parse(data, tool, "stable", "windows", "arm64")["1"].download.url:match("[^/]+$")
	end
	equal(parse("platform-tools", { "x86", "x64" }), "x64.zip")
	equal(parse("platform-tools", { "x64", "aarch64" }), "aarch64.zip")
	rejects(function()
		parse("emulator", { "x64" })
	end)
end)
check("system images come from the list that holds their variant", function()
	for variant, list in pairs({
		["ai-glasses"] = "google_xr",
		["android-automotive-distant-display-playstore"] = "android-automotive-distantdisplay",
		["android-automotive-playstore-ps16k"] = "android-automotive",
		["android-tv"] = "android-tv",
		["android-wear-signed"] = "android-wear",
		["android-xr-v3-playstore"] = "google_xr",
		["google-tv-ps16k"] = "google-tv",
		default = "android",
		google_apis = "google_apis",
		google_apis_playstore_ps16k = "google_apis_playstore",
		google_apis_playstore_tablet = "google_playstore_tablet",
	}) do
		local url = catalog.repository_url("system-image", { variant = variant })
		equal(url:match("/sys%-img/([^/]+)/sys%-img2%-3%.xml$"), list)
	end
end)
check("API levels with a suffix", function()
	equal(common.revision("36-ext19"), "36-ext.19")
	assert(common.less("36", "36-ext19") and common.less("36-ext19", "36.1"))
	assert(common.less("38.0-beta2", "38.0"))
end)
check("Linux NDK archives with omitted architecture require x64", function()
	for _, tool in ipairs({ "ndk", "ndk/30.0.16248370" }) do
		for _, arch in ipairs({ "arm64", "aarch64" }) do
			rejects(function()
				catalog.parse(sample, tool, "stable", "linux", arch)
			end)
		end
		assert(catalog.parse(sample, tool, "stable", "linux", "amd64")["30.0.16248370"])
	end
end)
check("Linux platform tools with omitted architecture require x64", function()
	rejects(function()
		catalog.parse(sample, "platform-tools", "stable", "linux", "aarch64")
	end)
	assert(catalog.parse(sample, "platform-tools", "stable", "darwin", "arm64")["37.0.1"])
end)
check("zero preview ordinal is stable", function()
	local source =
		'<sdk-repository><remotePackage path="platform-tools"><revision><major>37</major><preview>0</preview></revision><archives><archive><complete><url>sample.zip</url></complete></archive></archives></remotePackage></sdk-repository>'
	assert(catalog.parse(source, "platform-tools", "stable", "linux", "amd64")["37"])
end)
check("macOS NDK universal archives still support ARM64", function()
	local values = catalog.parse(sample, "ndk", "stable", "darwin", "arm64")
	assert(values["30.0.16248370"].download.url:match("darwin.zip$"))
end)
check("explicit NDK architecture takes precedence over omitted-architecture default", function()
	local source = sample:gsub("<host%-os>linux</host%-os>", "<host-os>linux</host-os><host-arch>aarch64</host-arch>")
	assert(catalog.parse(source, "ndk", "stable", "linux", "aarch64")["30.0.16248370"])
	rejects(function()
		catalog.parse(source, "ndk", "stable", "linux", "amd64")
	end)
end)
check("unsupported host is rejected", function()
	rejects(function()
		catalog.parse(sample, "sdk", "stable", "unknown", "amd64")
	end)
	rejects(function()
		catalog.parse(sample, "sdk", "stable", "linux", "unknown")
	end)
end)
check("invalid package lists", function()
	for _, source in ipairs({ "not XML", "<wrong/>", "<sdk-repository/>" }) do
		rejects(function()
			catalog.parse(source, "platform-tools")
		end)
	end
end)
check("system image address", function()
	equal(
		catalog.repository_url("system-image", settings.image({})),
		"https://dl.google.com/android/repository/sys-img/google_apis/sys-img2-3.xml"
	)
	equal(
		catalog.repository_url("system-image", settings.image({ variant = "google_apis_playstore" })),
		"https://dl.google.com/android/repository/sys-img/google_apis_playstore/sys-img2-3.xml"
	)
end)
check("image defaults and architecture names", function()
	equal(settings.image({}).variant, "google_apis")
	for _, host in ipairs({ "amd64", "x86_64" }) do
		equal(settings.image_arch(host), "x86_64")
	end
	for _, host in ipairs({ "arm64", "aarch64" }) do
		equal(settings.image_arch(host), "arm64-v8a")
	end
	equal(settings.image({ arch = "x86_64" }).arch, "x86_64")
end)
check("image settings validated and scoped to images", function()
	for _, options in ipairs({ { variant = "../x" }, { variant = false }, { arch = "amd64" }, { revision = "3" } }) do
		rejects(function()
			settings.image(options)
		end)
	end
	rejects(function()
		settings.parse({ variant = "google_apis" }, "sdk")
	end)
end)
check("image API levels select latest revisions for variant and CPU", function()
	local source = read(root .. "/tests/data/system-images.xml")
	local images = catalog.parse(source, "system-image", "stable", "linux", "amd64")
	equal(images["36"].revision, "5")
	equal(images["36"].package, "system-images/android-36/google_apis/x86_64")
	equal(images["37"].revision, "1")
	local arm = catalog.parse(source, "system-image", "stable", "darwin", "arm64")
	equal(arm["36"].package, "system-images/android-36/google_apis/arm64-v8a")
	local play =
		catalog.parse(source, "system-image", "stable", "linux", "amd64", nil, { variant = "google_apis_playstore" })
	equal(play["36"].revision, "2")
	assert(not play["37"])
	local override = catalog.parse(source, "system-image", "stable", "darwin", "arm64", nil, { arch = "x86_64" })
	equal(override["36"].package, images["36"].package)
end)
check("plan selects one requested package and latest version", function()
	local previous = catalog.versions
	local ok, message = pcall(function()
		catalog.versions = function()
			return {
				["29.0.1"] = { package = "ndk/29.0.1", revision = "29.0.1" },
				["30.0.1"] = { package = "ndk/30.0.1", revision = "30.0.1" },
			}
		end
		equal(android.plan("ndk", "latest", settings.parse({})).revision, "30.0.1")
		equal(android.plan("ndk", "29.0.1", settings.parse({})).revision, "29.0.1")
		rejects(function()
			android.plan("ndk", "99", settings.parse({}))
		end)
	end)
	catalog.versions = previous
	assert(ok, message)
end)
check("dependency minimum revisions are parsed", function()
	local node = xml.parse(
		'<remotePackage><dependencies><dependency path="emulator"><min-revision><major>35</major><minor>4</minor><micro>9</micro></min-revision></dependency><dependency path="platform-tools"/></dependencies></remotePackage>'
	)
	local dependencies = catalog.dependencies(node)
	equal(dependencies[1].package, "emulator")
	equal(dependencies[1].revision, "35.4.9")
	equal(dependencies[2].revision, "0")
end)
check("explicit emulator pins are checked before installation", function()
	local image = {
		package = "system-images/android-36/google_apis/x86_64",
		revision = "7",
		dependencies = { { package = "emulator", revision = "35.4.9" } },
	}
	local emulator = { package = "emulator", revision = "35.0.0" }
	local explicit = { [image.package] = image, emulator = emulator }
	rejects(function()
		android.preflight(explicit)
	end)
	emulator.revision = "35.4.9"
	android.preflight(explicit)
	emulator.revision = "37.0.0"
	android.preflight(explicit)
end)

print("Passed " .. count .. " Lua checks")
return count
