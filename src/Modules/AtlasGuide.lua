-- Shared, read-only Atlas reference. All progress is manual and belongs to
-- application settings, never to the active character or the calculation engine.
local locale = require("Modules.Localization")
local routes = require("Modules.AtlasRoutes")
local guide = { page = 1, scroll = 0, zoom = 1 }
local floor, min, max = math.floor, math.min, math.max

local function stageFor(route)
	local first = 1
	for index, stage in ipairs(route.stages) do
		if route.step <= stage.last then
			return stage, first, index
		end
		first = stage.last + 1
	end
end

-- The suggested order gives each link once. In game a branch may be
-- approached from either side when a quest blocks the recommended route.
for _, route in ipairs(routes) do
	route.adjacent = { [0] = { } }
	for i, node in ipairs(route.nodes) do
		route.adjacent[i] = { }
		for _, parent in ipairs(node.links) do
			table.insert(route.adjacent[i], parent)
			table.insert(route.adjacent[parent], i)
		end
	end
end

local function connected(route, index)
	for _, other in ipairs(route.adjacent[index]) do
		if other == 0 or route.done[other] then
			return true
		end
	end
	return false
end

-- Run only on restore or undo. A loop is valid only if it reaches the root.
local function reachable(route)
	local seen, queue = { [0] = true }, { 0 }
	local nextIndex = 1
	while nextIndex <= #queue do
		for _, i in ipairs(route.adjacent[queue[nextIndex]]) do
			if route.done[i] and not seen[i] then
				seen[i] = true
				table.insert(queue, i)
			end
		end
		nextIndex = nextIndex + 1
	end
	seen[0] = nil
	return seen, #queue - 1
end

function guide:Restore()
	local saved = main.atlasGuideV1 or ""
	local active, selected, marked = saved:match("^(%d+):([%d,]*):([%d,]*)$")
	local done, focus = { }, { }
	for id in (marked or ""):gmatch("%d+") do done[tonumber(id)] = true end
	for id in (selected or ""):gmatch("%d+") do focus[tonumber(id)] = true end
	self.route = routes[1]
	for _, route in ipairs(routes) do
		if route.nodes[1].id == tonumber(active) then self.route = route end
		route.done, route.count, route.step = { }, 0, 1
		for i, node in ipairs(route.nodes) do
			if done[node.id] then route.done[i] = true end
			if focus[node.id] then route.step = i end
		end
		route.done, route.count = reachable(route)
	end
	self.textKey = nil
	self.saved = main.atlasGuideV1
	self.scroll, self.zoom, self.notice = 0, 1, nil
end

function guide:Save()
	local selected, marked = { }, { }
	for i, route in ipairs(routes) do
		selected[i] = route.nodes[route.step].id
		for n, node in ipairs(route.nodes) do
			if route.done[n] then marked[#marked + 1] = node.id end
		end
	end
	self.saved = self.route.nodes[1].id .. ":" .. table.concat(selected, ",") .. ":" .. table.concat(marked, ",")
	main.atlasGuideV1 = self.saved
end

function guide:Select(route, step)
	if route ~= self.route then self.zoom = 1 end
	self.route = route
	route.step = max(1, min(step, #route.nodes))
	self.page, self.scroll, self.notice = 1, 0, nil
	self.textKey = nil
	self:Save()
end

function guide:FindNext(first)
	local route = self.route
	for offset = 0, #route.nodes - 1 do
		local i = (first + offset - 1) % #route.nodes + 1
		if not route.done[i] and connected(route, i) then
			self:Select(route, i)
			return
		end
	end
	self:Save()
	self.notice = "本树已全部标记"
end

function guide:Toggle()
	local route = self.route
	local step = route.step
	if route.done[step] then
		route.done[step] = nil
		local seen = reachable(route)
		for i = 1, #route.nodes do
			if route.done[i] and not seen[i] then
				route.done[step] = true
				self.notice = "第 " .. i .. " 点将断开，请先撤回或改道"
				return
			end
		end
		route.count = route.count - 1
		self:Select(route, step)
	elseif connected(route, step) then
		route.done[step] = true
		route.count = route.count + 1
		self:FindNext(step + 1)
	else
		self.notice = "请先标记前置点 " .. table.concat(route.nodes[step].links, " 或 ")
	end
end

function guide:Batch(clear)
	local route = self.route
	local last = route.step
	local msg = clear and "只清空当前玩法的本地标记，保留其他树。"
		or ("将第 1 至 " .. last .. " 点标为已点，保留其他标记。\n请先核对游戏中的解锁条件和实际点法。")
	main:OpenConfirmPopup(route.name, msg, clear and "清空本树" or "确认标记", function()
		if clear then
			route.done, route.count = { }, 0
			self:Select(route, 1)
		else
			for i = 1, last do route.done[i] = true end
			route.done, route.count = reachable(route)
			self:Select(route, last)
			self:FindNext(1)
		end
	end)
end

-- Text searches all trees. A bare step number stays within the current tree.
function guide:Search()
	local controls, matches, offset = { }, { }, 0
	local rows = 7
	local function search(text)
		matches, offset = { }, 0
		local term = text:lower():match("^%s*(.-)%s*$")
		local number = tonumber(term)
		for _, route in ipairs(routes) do
			if not number or route == self.route then
				for i, node in ipairs(route.nodes) do
					local body = table.concat({ route.name, node.name, node.english, node.effect, node.choice or "", node.gate or "" }, " ")
					if number == i or (not number and body:lower():find(term, 1, true)) then
						table.insert(matches, { route = route, step = i, label = route.name .. "   " .. i .. "   " .. node.name })
					end
				end
			end
		end
	end
	local function selectResult(row)
		local match = matches[offset + row]
		if match then
			self:Select(match.route, match.step)
			main:ClosePopup()
		end
	end
	-- EditControl's prompt is a permanent prefix. Leave the field's full
	-- width to the query, including while editing mixed CJK/Latin text.
	controls.query = new("EditControl"):EditControl(nil, { 0, 24, 460, 25 }, "", nil, "%c", 60, search, nil, nil, true)
	controls.query:SetPlaceholder("输入中英文名称、效果或本树点号")
	controls.query.enterFunc = function() selectResult(1) end
	-- Labels share the renderer's colour with the last control drawn.
	-- Give them explicit colours even when a nearby button is disabled.
	controls.summary = new("LabelControl"):LabelControl(nil, { 0, 59, 0, 15 }, function()
		if #matches == 0 then return "^7未找到节点，请换关键词" end
		return ("^7%d - %d  /  %d     回车打开本页首项"):format(offset + 1, min(offset + rows, #matches), #matches)
	end)
	for row = 1, rows do
		local button = new("ButtonControl"):ButtonControl(nil, { 0, 83 + (row - 1) * 31, 460, 24 }, function()
			return matches[offset + row] and matches[offset + row].label or ""
		end, function() selectResult(row) end)
		button.shown = function() return matches[offset + row] ~= nil end
		controls[row] = button
	end
	controls.prev = new("ButtonControl"):ButtonControl(nil, { -155, 309, 145, 25 }, "上一页", function()
		offset = max(0, offset - rows)
	end)
	controls.next = new("ButtonControl"):ButtonControl(nil, { 0, 309, 145, 25 }, "下一页", function()
		if offset + rows < #matches then offset = offset + rows end
	end)
	controls.prev.enabled = function() return offset > 0 end
	controls.next.enabled = function() return offset + rows < #matches end
	controls.close = new("ButtonControl"):ButtonControl(nil, { 155, 309, 145, 25 }, "关闭", function() main:ClosePopup() end)
	search("")
	main:OpenPopup(500, 356, "查找异界节点", controls, 1, "query", "close")
end

-- The calculator is a scratchpad per activity, kept only for this session.
function guide:OpenCalculator()
	local route = self.route
	local controls = { }
	local labels = { "完成图数", "总用时（分钟）", "已售及通货收入", "石板、门票等总成本" }
	for i, label in ipairs(labels) do
		local y = 64 + (i - 1) * 34
		controls["label"..i] = new("LabelControl"):LabelControl(nil, { -93, y, 0, 16 }, "^7" .. label)
		controls[i] = new("EditControl"):EditControl(nil, { 94, y - 3, 180, 23 },
			route.sample and route.sample[i] or "", nil, i == 1 and "^0-9" or "^0-9.", 10)
		controls[i]:SetPlaceholder(i == 1 and "正整数" or "数字")
		if i > 1 then controls[i]:AddToTabGroup(controls[1]) end
	end
	controls.hint = new("LabelControl"):LabelControl(nil, { 0, 25, 0, 15 }, "^7收支用同一通货，计入失败耗时，不计未售库存。Tab 换行。")
	local function amount(value)
		if math.abs(value) >= 1e7 then return ("%.4g"):format(value) end
		return ("%.2f"):format(value)
	end
	controls.result = new("LabelControl"):LabelControl(nil, { 0, 208, 0, 16 }, function()
		local count, minutes = tonumber(controls[1].buf), tonumber(controls[2].buf)
		local income, cost = tonumber(controls[3].buf), tonumber(controls[4].buf)
		if not count or count <= 0 or not minutes or minutes <= 0 or not income or not cost then
			return "^7填写四项后试算，图数和用时须大于零"
		end
		local net = income - cost
		return ("^xF4C77C净收益 %s  每图 %s  每小时 %s"):format(amount(net), amount(net / count), amount(net * 60 / minutes))
	end)
	controls.close = new("ButtonControl"):ButtonControl(nil, { 0, 248, 180, 25 }, "保留至退出并关闭", function()
		route.sample = { }
		for i = 1, 4 do route.sample[i] = controls[i].buf end
		main:ClosePopup()
	end)
	controls[4].enterFunc = controls.close.onClick
	main:OpenPopup(520, 292, route.name .. "   收益试算", controls, "close", 1, "close")
end

local bg, panel, border = "^x0D121A", "^x151E2A", "^x344458"
local white, muted, gold, mint = "^xEBF1F7", "^xA9B9CD", "^xF4C77C", "^x64D9BC"
local darkGold, darkMint, blue = "^x423424", "^x163B39", "^x263B53"

local function rect(x, y, w, h, color)
	SetDrawColor(color)
	DrawImage(nil, floor(x), floor(y), floor(w), floor(h))
end

local function label(x, y, size, text, color, centered)
	SetDrawColor(color or white)
	locale.DrawRaw(floor(x), floor(y), centered and "CENTER_X" or "LEFT", size, "VAR", text)
end

local function inside(x, y, w, h)
	local mx, my = GetCursorPos()
	return mx >= x and mx < x + w and my >= y and my < y + h
end

local function button(x, y, w, h, text, active, size)
	local hover = inside(x, y, w, h)
	rect(x, y, w, h, active and gold or hover and muted or border)
	-- At fractional display scaling a single virtual pixel can disappear.
	rect(x + 2, y + 2, w - 4, h - 4, hover and blue or active and darkGold or panel)
	size = size or 15
	label(x + w / 2, y + (h - size) / 2, size, text, active and gold or white, true)
	return hover and guide.click
end

local function edge(a, b, color, thickness)
	local dx, dy = b.x - a.x, b.y - a.y
	local scale = thickness / (2 * math.sqrt(dx * dx + dy * dy))
	local x, y = dy * scale, -dx * scale
	SetDrawColor(color)
	DrawImageQuad(nil, a.x + x, a.y + y, b.x + x, b.y + y, b.x - x, b.y - y, a.x - x, a.y - y)
end

-- Project the game's coordinates. Zoom follows the selected node so every
-- branch remains reachable with the stage buttons and the arrow keys.
local function positions(route, w, h, zoom)
	local root = route.nodes[0]
	local left, right, top, bottom = root.x, root.x, root.y, root.y
	for _, node in ipairs(route.nodes) do
		left, right = min(left, node.x), max(right, node.x)
		top, bottom = min(top, node.y), max(bottom, node.y)
	end
	local sx, sy = (w - 44) / (right - left), (h - 44) / (bottom - top)
	-- Allow the tall core tree to fill the available width.
	sx, sy = min(sx, sy * 2.5) * zoom, min(sy, sx * 1.4) * zoom
	local center = route.nodes[route.step]
	local cx = zoom == 1 and (left + right) / 2 or center.x
	local cy = zoom == 1 and (top + bottom) / 2 or center.y
	local result, spacing = { }, 40
	for i = 0, #route.nodes do
		local node = route.nodes[i]
		local x, y = floor(w / 2 + (node.x - cx) * sx), floor(h / 2 + (node.y - cy) * sy)
		result[i] = { x = x, y = y }
		for j = 0, i - 1 do
			local other = result[j]
			spacing = min(spacing, max(math.abs(x - other.x), math.abs(y - other.y)))
		end
	end
	return result, min(17, max(6, floor((spacing - 1) / 2)))
end

function guide:DrawMap(x, y, w, h)
	local route = self.route
	local key = table.concat({ route.nodes[1].id, route.step, w, h, self.zoom }, "-")
	if self.mapKey ~= key then
		self.points, self.radius = positions(route, w, h, self.zoom)
		self.mapKey = key
	end
	local points, radius = self.points, self.radius
	local mx, my = GetCursorPos()
	local hover, distance
	if inside(x, y, w, h) then
		for i, p in ipairs(points) do
			local d = max(math.abs(mx - x - p.x), math.abs(my - y - p.y))
			if d <= radius + 2 and (not distance or d < distance) then
				hover, distance = i, d
			end
		end
		if hover and self.click then
			self:Select(route, hover)
			if radius <= 10 then self.zoom = min(4, self.zoom * 2) end
		end
	end
	local stage, first = stageFor(route)
	local step = route.step
	local parents = { }
	for _, index in ipairs(route.adjacent[step]) do parents[index] = true end
	SetViewport(x, y, w, h)
	for i, n in ipairs(route.nodes) do
		for _, from in ipairs(n.links) do
			local marked = route.done[i] and (from == 0 or route.done[from])
			edge(points[i], points[from], marked and mint or border, marked and 3 or 2)
		end
	end
	for i in pairs(parents) do edge(points[i], points[step], gold, 3) end
	local function drawPoint(i)
		local p = points[i]
		local selected = step == i
		local r = selected and max(radius + 2, 11) or radius
		local done = route.done[i] or i == 0
		local inStage = i >= first and i <= stage.last
		local outline = selected and gold or hover == i and white or done and mint
			or parents[i] and gold or inStage and "^x81B8E7" or border
		local fill = selected and gold or done and darkMint or inStage and blue or panel
		rect(p.x - r, p.y - r, r * 2, r * 2, outline)
		local inset = r - 2
		rect(p.x - inset, p.y - inset, inset * 2, inset * 2, fill)
		local size = min(17, max(9, floor(r * 1.38)))
		label(p.x, p.y - size / 2, size, i == 0 and "起" or tostring(i),
			selected and bg or done and mint or white, true)
		if i > 0 and route.nodes[i].option and r >= 9 then
			rect(p.x + r - 5, p.y - r, 5, 5, selected and bg or gold)
		end
	end
	for i = 0, #route.nodes do
		if i ~= step then drawPoint(i) end
	end
	drawPoint(step)
	SetViewport()
	local hint = hover and ("第 " .. hover .. " 点   " .. route.nodes[hover].name)
		or (radius <= 10 and "点击节点自动放大" or w >= 350 and "金色当前   绿色已点   蓝色本阶段   金角可选" or "金色当前   绿色已点")
	label(x + w / 2, y + h + 6, min(14, floor(w / (hover and 20 or 14))), hint, hover and gold or muted, true)
end

local function describe(route, page, width)
	local lines, height = { }, 0
	local function paragraph(text, size, color, gap)
		-- Reserve space for closing punctuation, which should not start a line.
		local wrapped = locale.WrapCjk(text, width - size, function(s)
			return locale.WidthRaw(size, "VAR", s)
		end)
		for i = 2, #wrapped do
			local mark = wrapped[i]:sub(1, 3)
			if mark == "。" or mark == "，" or mark == "、" or mark == "）" or mark == "！" or mark == "？" then
				wrapped[i - 1] = wrapped[i - 1] .. mark
				wrapped[i] = wrapped[i]:sub(4)
			end
		end
		if wrapped[#wrapped] == "" then wrapped[#wrapped] = nil end
		for _, line in ipairs(wrapped) do
			lines[#lines + 1] = { y = height, text = line, size = size, color = color }
			height = height + size + 6
		end
		height = height + (gap or 9)
	end
	local function section(title, text)
		paragraph(title, 15, mint, 1)
		paragraph(text, 16, white)
	end
	if page == 1 then
		local i = route.step
		local n = route.nodes[i]
		local stage, first, stageIndex = stageFor(route)
		local links = n.links[1] == 0 and "起点" or ("第 " .. table.concat(n.links, " 或 ") .. " 点")
		for _, other in ipairs(route.adjacent[i]) do
			if other == 0 then break end
			if route.done[other] then
				links = "第 " .. other .. " 点"
				break
			end
		end
		paragraph(i .. " / " .. #route.nodes .. "    " .. n.name, 21, gold, 1)
		paragraph(n.english, 15, muted)
		paragraph("从" .. links .. "接入  /  " .. (route.done[i] and "已标记" or connected(route, i) and "前置已连通" or "前置未标记"), 15, muted, 3)
		if n.gate then paragraph("解锁条件    " .. n.gate, 16, gold, 7) end
		if n.option then
			paragraph("建议选第 " .. n.option .. " 项    " .. n.choice, 17, gold)
		end
		section("节点效果", n.effect)
		section("阶段 " .. stageIndex .. "    " .. first .. "-" .. stage.last .. " 点    " .. stage.title, stage.why)
		section("点数来源", route.earn)
		paragraph("按游戏内任务进度确认解锁。遇到未解锁节点，可先选其他连通支路。编号是建议顺序，选项以效果为准。", 14, muted)
	else
		paragraph(route.name .. "    " .. route.goal, 19, gold)
		section("去哪里拿点数", route.earn)
		for _, item in ipairs(route.tips) do section(item[1], item[2]) end
		paragraph("用相同图阶和投入各跑一批。点击收益试算，按实际售出的数量比较单位时间净收益。", 15, muted)
	end
	return { lines = lines, height = height }
end

function guide:DrawText(x, y, w, h)
	local route = self.route
	local key = table.concat({ route.nodes[1].id, route.step, self.page, route.count, w }, "-")
	if key ~= self.textKey then
		self.text = describe(route, self.page, w - 12)
		self.textKey = key
	end
	local limit = max(0, self.text.height - h)
	local thumb = max(14, h * h / self.text.height)
	local track = inside(x + w - 12, y, 12, h)
	if limit <= 0 or not IsKeyDown("LEFTBUTTON") or main.popups[1] then
		self.dragOffset = nil
	end
	if limit > 0 and (self.dragOffset or (self.click and track)) then
		local _, cursorY = GetCursorPos()
		local pos = cursorY - y
		if not self.dragOffset then
			local within = pos - (h - thumb) * self.scroll / limit
			self.dragOffset = within >= 0 and within < thumb and within or thumb / 2
		end
		self.scroll = floor((pos - self.dragOffset) * limit / (h - thumb))
	end
	self.scroll = min(limit, max(0, self.scroll))
	SetViewport(x, y, w, h)
	for _, line in ipairs(self.text.lines) do
		local offset = line.y - self.scroll
		if offset > h then break end
		if offset + line.size >= 0 then
			label(0, offset, line.size, line.text, line.color)
		end
	end
	if limit > 0 then
		local barWidth = (track or self.dragOffset) and 9 or 5
		rect(w - barWidth - 1, 0, barWidth, h, border)
		rect(w - barWidth - 1, (h - thumb) * self.scroll / limit, barWidth, thumb, gold)
	end
	SetViewport()
end

function guide:Draw(view, events)
	if not self.route or self.saved ~= main.atlasGuideV1 then self:Restore() end
	local route = self.route
	local x, y = view.x + 10, view.y + 8
	local w, h = view.width - 20, view.height - 16
	rect(view.x, view.y, view.width, view.height, bg)
	if w < 455 or h < 330 then
		label(x, y, 15, "请放大窗口以查看异界玩法", gold)
		return
	end
	local wide = w >= 800
	local rightW = max(min(282, floor(w * 0.55)), min(560, floor(w * 0.46)))
	local leftW = w - rightW - 10
	local right = x + leftW + 10
	local top, bottom = y + 116, y + h
	self.click = false
	for _, e in pairs(events) do
		if e.type == "KeyDown" then
			if e.key == "LEFTBUTTON" then
				self.click = true
			elseif (e.key == "LEFT" or e.key == "RIGHT") and not IsKeyDown("CTRL") then
				self:Select(route, route.step + (e.key == "LEFT" and -1 or 1))
			elseif e.key == "WHEELUP" or e.key == "WHEELDOWN" then
				local delta = e.key == "WHEELUP" and 1 or -1
				if inside(right, top, rightW, bottom - top) then
					self.scroll = self.scroll - delta * 65
				elseif inside(x, top, leftW, bottom - top) then
					self.zoom = min(4, max(1, self.zoom + delta * 0.5))
				end
			end
		end
	end
	label(x, y + 2, 19, "异界玩法   1.0", gold)
	local help = wide and "构筑共用   /   手动记录   /   不占角色点数" or "构筑共用"
	if w >= 505 then label(x + 139, y + 5, 14, help, muted) end
	if button(x + w - 292, y, 90, 25, "查找节点") then self:Search() end
	if button(x + w - 197, y, 106, 25, "标到第 " .. route.step .. " 点", false, 14) then self:Batch(false) end
	if button(x + w - 86, y, 86, 25, "清空本树", false, 14) then self:Batch(true) end

	local tab = (w + 5) / #routes
	for i, entry in ipairs(routes) do
		local tx = x + floor((i - 1) * tab)
		local width = floor(tab) - 5
		local current = route == entry
		local hover = inside(tx, y + 32, width, 47)
		rect(tx, y + 32, width, 47, hover and blue or current and darkGold or panel)
		label(tx + width / 2, y + 35, wide and 17 or 14, entry.name, current and gold or white, true)
		label(tx + width / 2, y + 57, 14, entry.count .. " / " .. #entry.nodes, entry.count > 0 and mint or muted, true)
		rect(tx, y + 77, width, 2, current and gold or border)
		if entry.count > 0 then rect(tx, y + 77, width * entry.count / #entry.nodes, 2, mint) end
		if hover and self.click then
			self:Select(entry, entry.step)
			route = entry
		end
	end
	local stage = stageFor(route)
	local size = (w + 4) / #route.stages
	local start = 1
	for j, part in ipairs(route.stages) do
		local text = start .. "-" .. part.last .. (size >= 78 and " 点" or "")
		if button(x + floor((j - 1) * size), y + 85, floor(size) - 4, 25, text, part == stage, wide and 15 or 13) then
			self:Select(route, start)
		end
		start = part.last + 1
	end

	rect(x, top, leftW, bottom - top, panel)
	local mapW = (leftW - 20) / 3
	if button(x + 6, top + 6, mapW, 26, "全图", self.zoom == 1) then self.zoom = 1 end
	if button(x + 10 + mapW, top + 6, mapW, 26, "放大", self.zoom > 1) then self.zoom = min(4, self.zoom + 1) end
	if button(x + 14 + 2 * mapW, top + 6, mapW, 26, "找未点") then self:FindNext(1) end
	self:DrawMap(x + 5, top + 38, leftW - 10, bottom - top - 104)
	if button(x + 6, bottom - 33, mapW, 27, "上一点") then self:Select(route, route.step - 1) end
	label(x + leftW / 2, bottom - 27, 15, route.step .. " / " .. #route.nodes, gold, true)
	if button(x + 14 + 2 * mapW, bottom - 33, mapW, 27, "下一点") then self:Select(route, route.step + 1) end

	rect(right, top, rightW, bottom - top, panel)
	local actionW = (rightW - 20) / 3
	for i, title in ipairs({ "逐点说明", "玩法收益", "收益试算" }) do
		if button(right + 6 + (i - 1) * (actionW + 4), top + 6, actionW, 26, title, self.page == i) then
			if i == 3 then
				self:OpenCalculator()
			else
				self.page, self.scroll, self.notice = i, 0, nil
			end
		end
	end
	self:DrawText(right + 14, top + 46, rightW - 22, bottom - top - 116)
	rect(right + 8, bottom - 65, rightW - 16, 2, border)
	local hint = self.notice or (self.page == 1 and "仅记录游戏中已点的节点" or "试算只保留到本次退出")
	if not self.notice and self.text.height > bottom - top - 116 then
		hint = rightW < 280 and "手动记录   /   滚轮阅读" or hint .. "  /  滚轮阅读"
	end
	label(right + rightW / 2, bottom - 59, rightW < 340 and 12 or 14, hint, self.notice and gold or muted, true)
	if self.page == 1 then
		local done = route.done[route.step]
		if button(right + 7, bottom - 36, rightW - 14, 29, done and "撤回本点" or "标记已点并继续", true, 16) then
			self:Toggle()
		end
	elseif button(right + 7, bottom - 36, rightW - 14, 29, "返回第 " .. route.step .. " 点", true, 16) then
		self:Select(route, route.step)
	end
	SetDrawColor(1, 1, 1)
end

return guide
