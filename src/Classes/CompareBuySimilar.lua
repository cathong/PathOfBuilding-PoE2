-- Path of Building
--
-- Module: Compare Buy Similar
-- Buy Similar popup UI and trade search URL builder for the Compare tab.
--
local t_insert = table.insert
local m_floor = math.floor
local tradeHelpers = LoadModule("Classes/TradeHelpers")
local tradeStats = tradeHelpers.getTradeStats()

-- Map available trade IDs to their canonical text.
local existingStats = {}
for _, cat in ipairs(tradeStats or {}) do
	for _, entry in ipairs(cat.entries) do
		existingStats[entry.id] = entry.text:lower()
	end
end

local M = {}

-- Listed status display names and their API option values
local LISTED_STATUS_OPTIONS = {
	{ label = "Instant Buyout", apiValue = "securable" },
	{ label = "Instant Buyout & In Person", apiValue = "available" },
	{ label = "In Person (Online)", apiValue = "online" },
	{ label = "Any", apiValue = "any" },
}
local LISTED_STATUS_LABELS = { }
for i, entry in ipairs(LISTED_STATUS_OPTIONS) do
	LISTED_STATUS_LABELS[i] = entry.label
end



-- Build the trade search URL based on popup selections
local function buildQuery(item, slotName, controls, modEntries, defenceEntries, isUnique)
	-- Determine listed status from dropdown
	local listedIndex = controls.listedDrop and controls.listedDrop.selIndex or 1
	local listedApiValue = LISTED_STATUS_OPTIONS[listedIndex] and LISTED_STATUS_OPTIONS[listedIndex].apiValue or "available"

	-- Build query
	local queryTable = {
		status = { option = listedApiValue },
		stats = {
			{
				type = "and",
				filters = {}
			}
		},
	}
	local queryFilters = {}

	if isUnique then
		-- Search by unique name
		-- Strip "Foulborn" prefix from unique name for trade search
		local tradeName = (item.title or item.name):gsub("^Foulborn%s+", "")
		-- only strip a trailing numeric identifier to avoid e.g. including
		-- timeless jewel ids or other numbers appended to the item name.
		tradeName = tradeName:gsub("%s+$", "")
		local title = tradeName:match("^(.-)%s+%d+$") or tradeName
		tradeName = title:lower()
		-- verify the name since the trade site will error on an invalid name
		for _, dbUnique in pairs(main.uniqueDB.list) do
			if tradeName:find(dbUnique.title:lower(), 1, true) then
				queryTable.name = dbUnique.title
				break
			end
		end
		-- New uniques can already be present in the game terms before the PoB database.
		if not queryTable.name and require("Modules.Localization").Term("uniques", title, true) ~= title then
			queryTable.name = title
		end
		queryTable.type = item.baseName
		-- If item is Foulborn, add the foulborn_item filter
		if item.foulborn then
			queryFilters.misc_filters = queryFilters.misc_filters or { filters = {} }
			queryFilters.misc_filters.filters.foulborn_item = { option = "true" }
		end
	else
		-- Category filter
		local categoryStr, _ = tradeHelpers.getTradeCategory(slotName, item)
		if categoryStr then
			queryFilters.type_filters = {
				filters = {
					category = { option = categoryStr }
				}
			}
		end

		-- Base type filter
		if controls.baseTypeCheck and controls.baseTypeCheck.state then
			queryTable.type = item.baseName
		end

		-- Item level filter
		local ilvlMin = controls.ilvlMin and tonumber(controls.ilvlMin.buf)
		local ilvlMax = controls.ilvlMax and tonumber(controls.ilvlMax.buf)
		if ilvlMin or ilvlMax then
			local ilvlFilter = {}
			if ilvlMin then ilvlFilter.min = ilvlMin end
			if ilvlMax then ilvlFilter.max = ilvlMax end
			queryFilters.misc_filters = {
				filters = {
					ilvl = ilvlFilter
				}
			}
		end

		-- Defence stat filters
		local armourFilters = {}
		for i, def in ipairs(defenceEntries) do
			local prefix = "def" .. i
			if controls[prefix .. "Check"] and controls[prefix .. "Check"].state then
				local minVal = tonumber(controls[prefix .. "Min"].buf)
				local maxVal = tonumber(controls[prefix .. "Max"].buf)
				local filter = {}
				if minVal then filter.min = minVal end
				if maxVal then filter.max = maxVal end
				if minVal or maxVal then
					armourFilters[def.tradeKey] = filter
				end
			end
		end
		if next(armourFilters) then
			queryFilters.equipment_filters = {
				filters = armourFilters
			}
		end
	end

	-- Mod filters
	for i, entry in ipairs(modEntries) do
		local prefix = "mod" .. i
		local function getFilter(tradeId)
			local filter = { id = tradeId }
			if entry.isOption then
				filter.value = { min = entry.value, max = entry.value }
			elseif entry.value then
				local minVal = tonumber(controls[prefix .. "Min"].buf)
				local maxVal = tonumber(controls[prefix .. "Max"].buf)
				local value = {}
				if minVal then
					value.min = minVal
				end
				if maxVal then
					value.max = maxVal
				end
				if entry.invert then
					value.min, value.max = value.max, value.min
					value.min = value.min and -value.min
					value.max = value.max and -value.max
				end
				if next(value) then
					filter.value = value
				end
			end
			return filter
		end
		if controls[prefix .. "Check"] and controls[prefix .. "Check"].state then
			if #entry.tradeIds == 1 then
				-- 1 id entries are added to the stat filters section
				t_insert(queryTable.stats[1].filters, getFilter(entry.tradeIds[1]))
			elseif #entry.tradeIds > 1 then
				-- ambiguous entries are added as a separate count filter
				local countFilter = { type = "count", value = { min = 1 }, filters = {} }
				for _, tradeId in ipairs(entry.tradeIds) do
					t_insert(countFilter.filters, getFilter(tradeId))
				end
				t_insert(queryTable.stats, countFilter)
			end
		end
	end

	-- Only include filters if we have any
	if next(queryFilters) then
		queryTable.filters = queryFilters
	end

	return queryTable
end

---@param item any
---@param modTypeSources ModTypeSources
---@return table[] entries mod entries used in buy similar popup
function M.addModEntries(item, modTypeSources)
	local modEntries = {}
	-- this adds a single aggregated entry for matching stats (e.g. transformed flat dmg mods) which
	-- avoids issues with confusing results. mods with different types are not summed as e.g.
	-- implicit and explicit mods are separate in the search. options are also avoided as they don't
	-- represent values that can be added combined
	local function insertOrAddToExisting(entry)
		for _, existingFilter in ipairs(modEntries) do
			-- check if all result trade ids are equal
			local sameHashes = #entry.tradeIds > 0 and tableDeepEquals(entry.tradeIds, existingFilter.tradeIds)
			if sameHashes and existingFilter.type == entry.type and not entry.isOption then
				if entry.value then
					local value = (entry.invert ~= existingFilter.invert) and -entry.value or entry.value or 0
					existingFilter.value = (existingFilter.value or 0) + value
				end
				t_insert(existingFilter.formattedLines, entry.formattedLines[1])
				return
			end
			::continue::
		end
		t_insert(modEntries, entry)
	end
	for _, source in ipairs(modTypeSources) do
		if source.list then
			for _, modLine in ipairs(source.list) do
				if item:CheckModLineVariant(modLine) then
					local modLine = copyTable(modLine)
					-- remove unsupported data. the formatting of unsupported
					-- mods is confusing here
					modLine.extra = nil
					local formatted = itemLib.formatModLine(modLine)
					if formatted then
						-- Use range-resolved text for matching
						local resolvedLine = (modLine.range and itemLib.applyRange(modLine.line, modLine.range, modLine.valueScalar)) or
							modLine.line
						-- check option first, because even if we match a line via the descriptors, the trade id formatting is different for options. e.g.: explicit.stat_345345|33
						local tradeId, value = tradeHelpers.findTradeIdOption(resolvedLine, source.type)

						local entry = {
							-- this array will always start with one line, but if multiple mods are
							-- aggregated together it will contain the original mod lines for each
							formattedLines = { formatted },
							type = source.type,
							isOption = not not tradeId,
							invert = false,
							tradeIds = { tradeId },
							value = value,
						}
						if not tradeId then
							local resultHashes, value, invert = tradeHelpers.findTradeHash(resolvedLine)
							-- convert hashes to string ids
							local resultIds = {}
							local exactMatch = false
							local tradeLine = resolvedLine:gsub("\n", " "):lower()
							if resultHashes then
								for idx = 1, #resultHashes do
									local id = string.format("%s.stat_%s", source.type, resultHashes[idx])
									if existingStats[id] == tradeLine then
										-- Prefer literal trade text over alternate numeric forms, e.g. Instant Recovery.
										if not exactMatch then
											resultIds = {}
											value, invert = nil, false
											exactMatch = true
										end
										t_insert(resultIds, id)
									elseif existingStats[id] and not exactMatch then
										t_insert(resultIds, id)
									end
								end
							end
							entry.tradeIds = resultIds
							entry.value = value
							entry.invert = invert
						end
						insertOrAddToExisting(entry)
					end
				end
			end
		end
	end
	return modEntries
end

-- Open the Buy Similar popup for a compared item
function M.openPopup(item, slotName, primaryBuild)
	if not item then return end

	local isUnique = item.rarity == "UNIQUE" or item.rarity == "RELIC"
	local controls = {}
	local uri = ""
	local rowHeight = 24
	local popupWidth = 700
	local leftMargin = 20
	local minFieldX = popupWidth - 130
	local maxFieldX = popupWidth - 50
	local fieldW = 74
	local fieldH = 20
	local checkboxSize = 20


	---@class ModTypeSources
	local modTypeSources = {
		{ list = item.enchantModLines,  type = "enchant" },
		{ list = item.implicitModLines, type = "implicit" },
		{ list = item.explicitModLines, type = "explicit" },
	}

	-- Collect mod entries with trade IDs
	local modEntries = M.addModEntries(item, modTypeSources)

	-- Collect defence stats for non-unique gear items
	local defenceEntries = {}
	if not isUnique and item.armourData and item.base and item.base.armour then
		local defences = {
			{ key = "Armour", label = "Armour", tradeKey = "ar" },
			{ key = "Evasion", label = "Evasion", tradeKey = "ev" },
			{ key = "EnergyShield", label = "Energy Shield", tradeKey = "es" },
			{ key = "Ward", label = "Runic Ward", tradeKey = "ward" },
		}
		for _, def in ipairs(defences) do
			local val = item.armourData[def.key]
			if val and val > 0 then
				t_insert(defenceEntries, {
					label = def.label,
					value = val,
					tradeKey = def.tradeKey,
				})
			end
		end
	end

	-- Build controls
	local ctrlY = 25

	-- Realm and league dropdowns
	local tradeQuery = primaryBuild.itemsTab and primaryBuild.itemsTab.tradeQuery
	local tradeQueryRequests = tradeQuery and tradeQuery.tradeQueryRequests
	if not tradeQueryRequests then
		tradeQueryRequests = new("TradeQueryRequests"):TradeQueryRequests()
	end
	local revision = 0
	local function rebuildUrl()
		local league = controls.leagueDrop:GetSelValue()
		if not league or league == "Loading..." then
			uri = ""
			return
		end
		local query = buildQuery(item, slotName, controls, modEntries, defenceEntries, isUnique)
		uri = tradeQueryRequests:BrowserURL(controls.realmDrop.selIndex == 2, league, query)
	end

	local function selectMarket(index)
		revision = revision + 1
		local request = revision
		local china = index == 2
		M.lastRealmIdx = index
		uri = ""
		controls.leagueDrop:SetList({"Loading..."})
		controls.leagueDrop.selIndex = 1
		tradeQueryRequests:FetchLeagues("poe2", function(leagues, errMsg)
			if request ~= revision then return end
			local selected = china and M.lastChinaLeague or nil
			if not china then
				local sorted = {}
				for _, name in ipairs(leagues) do
					if name ~= "Standard" and name ~= "Hardcore" and name ~= "Ruthless" and name ~= "Hardcore Ruthless" then
						if name:find("Hardcore") or name:find("Ruthless") then
							t_insert(sorted, name)
						else
							t_insert(sorted, 1, name)
						end
					end
				end
				for _, name in ipairs({"Standard", "Hardcore", "Ruthless", "Hardcore Ruthless"}) do
					t_insert(sorted, name)
				end
				leagues = sorted
			end
			local idx = not china and M.lastLeagueIdx or 1
			for i, name in ipairs(leagues) do
				if name == selected then idx = i end
			end
			controls.leagueDrop:SetList(leagues)
			controls.leagueDrop:SetSel(idx, true)
			controls.leagueDrop.tooltipText = errMsg and ("League list unavailable: " .. errMsg) or nil
			rebuildUrl()
		end, china)
	end

	controls.realmLabel = new("LabelControl"):LabelControl({ "TOPLEFT", nil, "TOPLEFT" }, { leftMargin, ctrlY, 0, 16 }, "^7Realm:")
	controls.realmDrop = new("DropDownControl"):DropDownControl({ "LEFT", controls.realmLabel, "RIGHT" }, { 4, 0, 110, 20 }, tradeQueryRequests:MarketNames(), selectMarket)
	controls.realmDrop:SetSel(M.lastRealmIdx or 1, true)
	controls.leagueLabel = new("LabelControl"):LabelControl({ "LEFT", controls.realmDrop, "RIGHT" }, { 12, 0, 0, 16 }, "^7League:")
	controls.leagueDrop = new("DropDownControl"):DropDownControl({ "LEFT", controls.leagueLabel, "RIGHT" }, { 4, 0, 155, 20 }, { "Loading..." }, function(index, value)
		if controls.realmDrop.selIndex == 2 then
			M.lastChinaLeague = value
		else
			M.lastLeagueIdx = index
		end
		rebuildUrl()
	end)
	controls.leagueDrop.enableDroppedWidth = true
	controls.leagueDrop.enabled = function() return controls.leagueDrop.list[1] ~= "Loading..." end

	-- Listed status dropdown
	controls.listedDrop = new("DropDownControl"):DropDownControl({ "TOPRIGHT", nil, "TOPRIGHT" }, { -leftMargin, ctrlY, 210, 20 }, LISTED_STATUS_LABELS, function(index, value)
		M.lastListedIndex = index
		rebuildUrl()
	end)
	if M.lastListedIndex then
		controls.listedDrop:SetSel(M.lastListedIndex, true)
	end
	controls.listedLabel = new("LabelControl"):LabelControl({ "RIGHT", controls.listedDrop, "LEFT" }, { -4, 0, 0, 16 }, "^7Listed:")

	-- Fetch initial leagues for the selected realm
	selectMarket(controls.realmDrop.selIndex)
	ctrlY = ctrlY + rowHeight + 4


	if isUnique then
		-- Unique item name label
		controls.nameLabel = new("LabelControl"):LabelControl(nil, { 0, ctrlY, 0, 16 }, "^x" .. (colorCodes[item.rarity] or "FFFFFF"):gsub("%^x", "") .. item.name)
		ctrlY = ctrlY + rowHeight
	else
		-- Category label
		local categoryLabel = tradeHelpers.getTradeCategoryLabel(slotName, item)
		controls.categoryLabel = new("LabelControl"):LabelControl({ "TOPLEFT", nil, "TOPLEFT" }, { leftMargin, ctrlY, 0, 16 }, "^7Category: " .. categoryLabel)
		ctrlY = ctrlY + rowHeight

		-- Base type checkbox
		controls.baseTypeCheck = new("CheckBoxControl"):CheckBoxControl(nil, { -popupWidth / 2 + leftMargin + checkboxSize / 2, ctrlY, checkboxSize }, "", rebuildUrl)
		controls.baseTypeLabel = new("LabelControl"):LabelControl({ "LEFT", controls.baseTypeCheck, "RIGHT" }, { 4, 0, 0, 16 }, "^7Use specific base: " .. (item.baseName or "Unknown"))
		ctrlY = ctrlY + rowHeight

		-- Item level
		ctrlY = ctrlY + 4
		controls.ilvlLabel = new("LabelControl"):LabelControl({ "TOPLEFT", nil, "TOPLEFT" }, { leftMargin, ctrlY, 0, 16 }, "^7Item Level:")
		controls.ilvlMin = tradeHelpers.newPlainNumericEdit(nil, { minFieldX - popupWidth / 2, ctrlY, fieldW, fieldH }, "", "Min", 4, true, rebuildUrl)
		controls.ilvlMax = tradeHelpers.newPlainNumericEdit(nil, { maxFieldX - popupWidth / 2, ctrlY, fieldW, fieldH }, "", "Max", 4, true, rebuildUrl)
		ctrlY = ctrlY + rowHeight

		-- Defence stat rows
		for i, def in ipairs(defenceEntries) do
			local prefix = "def" .. i
			controls[prefix .. "Check"] = new("CheckBoxControl"):CheckBoxControl(nil, { -popupWidth / 2 + leftMargin + checkboxSize / 2, ctrlY, checkboxSize }, "", rebuildUrl)
			controls[prefix .. "Label"] = new("LabelControl"):LabelControl({ "LEFT", controls[prefix .. "Check"], "RIGHT" }, { 4, 0, 0, 16 }, "^7" .. def.label)
			controls[prefix .. "Min"] = tradeHelpers.newPlainNumericEdit(nil, { minFieldX - popupWidth / 2, ctrlY, fieldW, fieldH }, tostring(m_floor(def.value)), "Min", 6, true, rebuildUrl)
			controls[prefix .. "Max"] = tradeHelpers.newPlainNumericEdit(nil, { maxFieldX - popupWidth / 2, ctrlY, fieldW, fieldH }, "", "Max", 6, true, rebuildUrl)
			ctrlY = ctrlY + rowHeight
		end

		-- Separator between defence stats and mods
		if #defenceEntries > 0 then
			ctrlY = ctrlY + 8
		end
	end

	-- Mod rows
	local prevType
	for i, entry in ipairs(modEntries) do
		-- add extra row to separate e.g. implicits
		if prevType and prevType ~= entry.type then
			ctrlY = ctrlY + rowHeight
		end
		prevType = entry.type
		local prefix = "mod" .. i
		local canSearch = #entry.tradeIds > 0

		local rows = #entry.formattedLines

		local fontSize = 16
		-- adjust down by half a text row for each row over 1
		local controlYPos = ctrlY + (rows - 1) * 8
		local checkBoxXPos = -popupWidth/2 + leftMargin + checkboxSize/2
		controls[prefix .. "Check"] = new("CheckBoxControl"):CheckBoxControl(nil, { checkBoxXPos, controlYPos, checkboxSize }, "", rebuildUrl)
		controls[prefix .. "Check"].enabled = function() return canSearch end


		-- Truncate long mod text to fit
		--- @type string[]
		local displayTexts = entry.formattedLines
		for index, displayText in ipairs(displayTexts) do
			-- shorten time-lost jewel affix labels to fit better
			displayText = displayText:gsub(" Passive Skills in Radius also grant", ":")
			local colorCodeLength = displayText:match("(%^x%x%x%x%x%x%x)") or displayText:gsub("(%^%x)", "") or ""

			if not canSearch then
				-- strip color codes and replace with gray
				displayText = "^8" .. displayText:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%x", "")
			end
			if #displayText > (#colorCodeLength + 62) then
				displayText = displayText:sub(1, #colorCodeLength + 54) .. "..."
			end
			displayTexts[index] = displayText
		end


		local displayText = table.concat(displayTexts, "\n")
		-- labels anchor based on the first row instead of the middle row, so adjust upwards
		local labelXOffset = (rows - 1) * -8

		controls[prefix .. "Label"] = new("LabelControl"):LabelControl({ "LEFT", controls[prefix .. "Check"], "RIGHT" }, { 4, labelXOffset, 0, fontSize },
			displayText)
		-- when the trade site has a dropdown for the value, we opt to disable
		-- the inputs as they are numeric
		if not (entry.isOption or entry.needsExactValue) and entry.value then
			controls[prefix .. "Min"] = tradeHelpers.newPlainNumericEdit(nil, { minFieldX - popupWidth / 2, controlYPos, fieldW, fieldH }, entry.value ~= 0 and tostring(entry.value) or "", "Min", 8, nil, rebuildUrl)
			controls[prefix .. "Max"] = tradeHelpers.newPlainNumericEdit(nil, { maxFieldX - popupWidth / 2, controlYPos, fieldW, fieldH }, "", "Max", 8, nil, rebuildUrl)
			if not canSearch then
				controls[prefix .. "Min"].enabled = function() return false end
				controls[prefix .. "Max"].enabled = function() return false end
			end
		end
		ctrlY = ctrlY + math.max(rowHeight, fontSize*rows + 8)
	end

	-- Rebuild after all filter controls exist even with a synchronous league provider.
	rebuildUrl()
	-- Search button
	ctrlY = ctrlY + 8
	controls.search = new("ButtonControl"):ButtonControl(nil, { 0, ctrlY, 110, 20 }, "Open URL", function()
		Copy(uri)
		OpenURL(uri)
	end, nil)
	controls.search.tooltipText = "The URL is also copied to the clipboard."
	controls.search.enabled = function()
		return uri and uri ~= ""
	end

	controls.close = new("ButtonControl"):ButtonControl(nil, { popupWidth / 2 - 50, ctrlY, 60, 20 }, "Close", function()
		main:ClosePopup()
	end)

	-- Calculate popup height from final control position
	local popupHeight = ctrlY + fieldH + 16
	if popupHeight > 600 then popupHeight = 600 end

	local title = "Buy Similar"
	main:OpenPopup(popupWidth, popupHeight, title, controls, "search", nil, "close")
end

return M
