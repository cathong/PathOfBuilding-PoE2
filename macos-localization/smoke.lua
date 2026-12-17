-- Run in a temporary copy of Resources/src with a new ../User/Builds folder.
-- Exercise the packaged launcher using the same graphics stubs as the upstream tests.
arg = { }
local runFile = dofile
function dofile(path)
	if path == "Launch.lua" then
		dofile = runFile
		function GetScriptPath() return "." end
		return runFile("mac_entry.lua")
	end
	return runFile(path)
end
local function check()
	assert(not launch.promptMsg, launch.promptMsg)
end
assert(not io.open("../User/Settings.xml"), "Use an isolated test folder")
dofile("HeadlessWrapper.lua")
check()
local locale = require("Modules.Localization")
assert(launch.devMode and locale.macFont and locale.language == "zh-CN")
assert(main.userPath == "./../User/" and main.disableDevAutoSave)
assert(main.controls.language and not main.controls.checkUpdate:IsShown())
assert(locale.Display("Tree") == "天赋树")
assert(locale.Display("^7Tree") == "^7天赋树")
assert(locale.Display("New untranslated placeholder") == "New untranslated placeholder")
assert(locale.Display("+25 to Spirit"):find("25", 1, true))
assert(locale.Display("+25 to Spirit"):find("精魂", 1, true))
assert(locale.Term("gems", "Fireball") == "火球")
assert(locale.Display("Monk") == "行者")
local font = require("Locales.CJK.glyphs")
local utf8 = require("lua-utf8")
for _, cp in utf8.codes("天赋树火球装备精魂构筑简体中文") do assert(font.glyphs[cp]) end
main.controls.language:Click()
check()
assert(locale.language == "en" and locale.Display("Tree") == "Tree")
local settings = assert(io.open("../User/Settings.xml", "r"))
assert(settings:read("*a"):find('interfaceLanguage="en"', 1, true))
settings:close()
newBuild()
build.skillsTab:PasteSocketGroup("Fireball 20/0  1")
runCallback("OnFrame")
check()
local out = build.calcsTab.mainOutput
local dps, life = out.TotalDPS, out.Life
assert(dps > 0 and life > 0)
local xml = assert(build:SaveDB("code"))
assert(xml:find("Fireball", 1, true))
main.controls.language:Click()
assert(locale.language == "zh-CN")
build.buildFlag = true
runCallback("OnFrame")
check()
assert(build.calcsTab.mainOutput.TotalDPS == dps and build.calcsTab.mainOutput.Life == life)
assert(build:SaveDB("code") == xml, "Language switch changed build export")
for _, mode in ipairs({"IMPORT", "NOTES", "CONFIG", "SKILLS", "ITEMS", "CALCS", "PARTY", "COMPARE", "TREE"}) do
	build.viewMode = mode
	runCallback("OnFrame")
	check()
end
local group = build.skillsTab.gemSlots[1].nameSpec
group:BuildList("火球")
assert(#group.list > 0)
local tree = build.treeTab.viewer
tree.searchStr = "生命"
tree:Draw(build, { x = 0, y = 0, width = 1600, height = 900 }, {})
local matches = 0
for _, match in pairs(tree.searchStrResults) do
	if match then matches = matches + 1 end
end
assert(matches > 0)
local items = new("ItemDBControl"):ItemDBControl(nil, {0, 0, 360, 240}, build.itemsTab, {list={}}, "RARE")
local ring = new("Item"):Item("Rarity: NORMAL\nGold Ring\nImplicits: 0\n+10 to maximum Life")
local zhName = locale.Display(ring.name)
assert(zhName ~= ring.name, ring.name)
items.controls.search:SetText(zhName)
assert(items:DoesItemMatchFilters(ring))
items.controls.search:SetText("生命")
assert(items:DoesItemMatchFilters(ring))
local name = "火球测试"
local path = main.buildPath .. name .. ".xml"
assert(not io.open(path))
build.dbFileName = path
local saved = build:SaveDB(path)
assert(not build:SaveDBFile())
local file = assert(io.open(path))
local copy = file:read("*a")
file:close()
assert(copy == saved and copy:find("Fireball", 1, true))
loadBuildFromXML(copy, name)
check()
assert(build.calcsTab.mainOutput.TotalDPS == dps)
assert(build.buildName == name)
print("PASS bilingual XML and calculation parity, nine views, glyphs, Chinese search, save and reload", dps, life, matches)
