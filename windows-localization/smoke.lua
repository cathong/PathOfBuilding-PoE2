-- Run only inside the temporary extracted copy prepared by verify.py.
local reopen = arg[1] == "reopen"
arg = { }
local runFile = dofile
function dofile(path)
	if path == "Launch.lua" then
		dofile = runFile
		-- The headless implementation returns an empty string.
		function GetScriptPath() return "." end
	end
	return runFile(path)
end

local function check()
	assert(not launch.promptMsg, launch.promptMsg)
end

dofile("HeadlessWrapper.lua")
check()
local locale = require("Modules.Localization")
assert(not launch.devMode and launch.versionPlatform == "win32")
assert(locale.macFont and not package.loaded["Modules.MacTextInput"])
assert(main.userPath == "./User/" and main.disableDevAutoSave)
assert(main.buildPath == "./POB/" .. latestTreeVersion:gsub("_", ".") .. "/")
assert(main.controls.language and not main.controls.checkUpdate:IsShown())
if reopen then
	assert(locale.language == "en" and locale.Display("Tree") == "Tree")
	print("PASS English setting persisted across launches")
	return
end
assert(locale.language == "zh-CN" and locale.Display("Tree") == "天赋树")
launch:CheckForUpdate()
launch:ApplyUpdate("basic")
assert(not launch.updateCheckRunning and not launch.updateAvailable)

local edit = new("EditControl"):EditControl(nil, { 20, 20, 180, 20 }, "")
local oldKey, oldPaste = IsKeyDown, Paste
function IsKeyDown(key) return key == "CTRL" end
function Paste() return "火球" end
edit:OnKeyDown("v")
IsKeyDown, Paste = oldKey, oldPaste
assert(edit.buf == "火球")
edit:OnChar("猫")
assert(edit.buf == "火球猫")
edit:OnKeyDown("LEFT")
edit:OnKeyDown("BACK")
assert(edit.buf == "火猫")
edit:OnKeyDown("DELETE")
assert(edit.buf == "火")

newBuild()
build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
runCallback("OnFrame")
check()
local out = build.calcsTab.mainOutput
local dps, life = out.TotalDPS, out.Life
assert(dps > 0 and life > 0)
local xml = assert(build:SaveDB("code"))
assert(xml:find("Fireball", 1, true))
local group = build.skillsTab.gemSlots[1].nameSpec
group:BuildList("火球")
assert(#group.list > 0)
for _, mode in ipairs({"IMPORT", "NOTES", "CONFIG", "SKILLS", "ITEMS", "CALCS", "PARTY", "COMPARE", "TREE"}) do
	build.viewMode = mode
	runCallback("OnFrame")
	check()
end
main.controls.language:Click()
assert(locale.language == "en")
build.buildFlag = true
runCallback("OnFrame")
check()
assert(build.calcsTab.mainOutput.TotalDPS == dps and build.calcsTab.mainOutput.Life == life)
assert(build:SaveDB("code") == xml)
local name = "火球测试"
local path = main.buildPath .. name .. ".xml"
build.dbFileName = path
local saved = build:SaveDB(path)
assert(not build:SaveDBFile())
local file = assert(io.open(path))
local copy = file:read("*a")
file:close()
assert(copy == saved)
loadBuildFromXML(copy, name)
check()
assert(build.calcsTab.mainOutput.TotalDPS == dps and build.buildName == name)
print("PASS portable profile, UTF-8 editing, nine views, bilingual parity and XML save/reload", dps, life)
