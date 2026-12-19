-- Shared, read-only Atlas reference. All progress is manual and belongs to
-- application settings, never to the active character or the calculation engine.
local locale = require("Modules.Localization")
local routes = require("Modules.AtlasRoutes")
local art = require("Modules.AtlasArtwork")
local guide = { page = 1, scroll = 0 }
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
	self.scroll, self.map, self.notice = 0, nil, nil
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
	if self.map then self.map.cx, self.map.drag = nil, nil end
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
					local body = table.concat({ route.name, route.slot and "起源之树 创生之树 Genesis 孕囊" or "", node.name, node.english, node.effect, node.choice or "", node.gate or "" }, " ")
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
	if route.slot then labels[1], labels[4] = "孕育次数", "赠礼等总成本" end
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
			return "^7填写四项后试算，" .. labels[1] .. "和用时须大于零"
		end
		local net = income - cost
		return ("^xF4C77C净收益 %s  %s %s  每小时 %s"):format(amount(net), route.slot and "每次" or "每图", amount(net / count), amount(net * 60 / minutes))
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

local function hasArt(route)
	return art.nodes and (not route.slot or art.wombs)
end

-- A uniform world-to-screen scale keeps the game's angles and distances.
-- Recalculate the tightest pair only when switching trees or resizing.
local function layout(route, w, h)
	local root = route.nodes[0]
	local left, right, top, bottom = root.x, root.x, root.y, root.y
	local points, spacing = { [0] = { } }, math.huge
	for i, node in ipairs(route.nodes) do
		left, right = min(left, node.x), max(right, node.x)
		top, bottom = min(top, node.y), max(bottom, node.y)
		points[i] = { }
		for j = 0, i - 1 do
			local other = route.nodes[j]
			spacing = min(spacing, math.sqrt((node.x - other.x)^2 + (node.y - other.y)^2))
		end
	end
	-- The unnumbered landmarks can be much closer together than the
	-- recommended nodes. Only the numbered path needs room for badges.
	local routeSpacing = spacing
	local pathScale = min((w - 76) / (right - left), (h - 76) / (bottom - top))
	local pathX, pathY = (left + right) / 2, (top + bottom) / 2
	if route.context then
		local all = { }
		for i = 0, #route.nodes do table.insert(all, route.nodes[i]) end
		for _, node in ipairs(route.context.nodes) do
			left, right = min(left, node.x), max(right, node.x)
			top, bottom = min(top, node.y), max(bottom, node.y)
			for _, other in ipairs(all) do
				spacing = min(spacing, math.sqrt((node.x - other.x)^2 + (node.y - other.y)^2))
			end
			table.insert(all, node)
		end
	end
	local fit = min((w - 16) / (right - left + spacing), (h - 16) / (bottom - top + spacing))
	local map = { route = route, context = route.context, w = w, h = h, points = points, spacing = spacing, routeSpacing = routeSpacing,
		left = left, right = right, top = top, bottom = bottom,
		fit = fit, scale = max(fit, 60 / spacing), limit = max(fit, 150 / spacing) }
	-- Show the entire suggested path on entry when its labels will fit.
	if route.context and pathScale * routeSpacing >= 34 and pathScale > fit then
		map.scale = min(pathScale, map.scale)
		map.cx, map.cy = pathX, pathY
	end
	return map
end

-- Keep the active point in view without wasting half the canvas on the
-- empty space beyond a leaf. Explicit panning still allows free inspection.
local function focusAxis(pos, first, last, size, map)
	local half = max(0, size / 2 - max(25, map.spacing * map.scale * 0.65)) / map.scale
	if last - first <= 2 * half then return (first + last) / 2 end
	return min(last - half, max(first + half, pos))
end

local function project(map)
	local scale = map.scale
	if not map.cx and scale == map.fit then
		map.cx, map.cy = (map.left + map.right) / 2, (map.top + map.bottom) / 2
	elseif not map.cx then
		local focus = map.route.nodes[map.route.step]
		map.cx = focusAxis(focus.x, map.left, map.right, map.w, map)
		map.cy = focusAxis(focus.y, map.top, map.bottom, map.h, map)
	end
	map.cx = min(map.right, max(map.left, map.cx))
	map.cy = min(map.bottom, max(map.top, map.cy))
	for i = 0, #map.route.nodes do
		local n, p = map.route.nodes[i], map.points[i]
		p.x = floor(map.w / 2 + (n.x - map.cx) * scale)
		p.y = floor(map.h / 2 + (n.y - map.cy) * scale)
	end
	map.radius = min(40, max(4, floor(map.spacing * scale * 0.37)))
	map.showNumbers = map.radius >= 10 or map.routeSpacing * scale >= 28
end

-- Button zoom keeps the selected node in place, even near an edge. When
-- panned away from the selection, keep the user's viewport centre instead.
local function zoomButton(map, factor)
	if not map.cx then project(map) end
	local old = map.scale
	map.scale = min(map.limit, max(map.fit, old * factor))
	if map.scale == map.fit then
		map.cx = nil
		return
	end
	local pt = map.points[map.route.step]
	if pt.x < 0 or pt.x >= map.w or pt.y < 0 or pt.y >= map.h then return end
	local node = map.route.nodes[map.route.step]
	local margin = min(50, max(25, map.spacing * map.scale * 0.37 + 10))
	local function anchor(pos, centre, size)
		local span = max(0, size / 2 - margin)
		local offset = min(span, max(-span, (pos - centre) * old))
		return pos - offset / map.scale
	end
	map.cx = anchor(node.x, map.cx, map.w)
	map.cy = anchor(node.y, map.cy, map.h)
end

-- Pin the world point under the cursor when zooming, and wait until release
-- to distinguish a click from a drag that started on top of a node.
local function navigate(self, map, x, y)
	local mx, my = GetCursorPos()
	mx, my = mx - x, my - y
	local over = mx >= 0 and my >= 0 and mx < map.w and my < map.h
	if main.popups[1] then map.drag, over = nil, false end
	if not map.cx then project(map) end
	if self.wheel ~= 0 and over then
		local old = map.scale
		map.scale = min(map.limit, max(map.fit, old * 1.25 ^ self.wheel))
		map.cx = map.cx + (mx - map.w / 2) * (1 / old - 1 / map.scale)
		map.cy = map.cy + (my - map.h / 2) * (1 / old - 1 / map.scale)
		if map.scale == map.fit then map.cx = nil end
		map.drag = nil
	end
	if self.pressX and not main.popups[1] then
		local px, py = self.pressX - x, self.pressY - y
		if px >= 0 and py >= 0 and px < map.w and py < map.h then
			map.drag = { x = px, y = py, cx = map.cx, cy = map.cy }
		end
	end
	local drag, click = map.drag
	if drag then
		local dx, dy = mx - drag.x, my - drag.y
		if drag.moved or dx * dx + dy * dy > 16 then
			drag.moved = true
			map.cx, map.cy = drag.cx - dx / map.scale, drag.cy - dy / map.scale
		end
		if not IsKeyDown("LEFTBUTTON") then
			click, map.drag = not drag.moved, nil
		end
	end
	project(map)
	if not over or (drag and drag.moved) then return end
	local hover, distance
	for i, p in ipairs(map.points) do
		local dx, dy = mx - p.x, my - p.y
		local d = dx * dx + dy * dy
		if d <= (map.radius + 3)^2 and (not distance or d < distance) then
			hover, distance = i, d
		end
	end
	if click and hover then
		self:Select(map.route, hover)
		if map.radius < 15 then map.scale = 60 / map.spacing end
		project(map)
		return
	end
	return hover
end

function guide:DrawMap(x, y, w, h)
	local map, route = self.map, self.route
	local hover = navigate(self, map, x, y)
	local points, radius = map.points, map.radius
	local stage, first = stageFor(route)
	local step = route.step
	local parents = { }
	for _, index in ipairs(route.adjacent[step]) do parents[index] = true end
	SetViewport(x, y, w, h)
	rect(0, 0, w, h, bg)
	local landmark
	if route.context then
		local function place(n)
			n.screen = n.screen or { }
			n.screen.x = floor(w / 2 + (n.x - map.cx) * map.scale)
			n.screen.y = floor(h / 2 + (n.y - map.cy) * map.scale)
			return n.screen
		end
		for _, link in ipairs(route.context.edges) do
			edge(place(link[1]), place(link[2]), "^x293647", 1.5)
		end
		local mx, my = GetCursorPos()
		local size = max(4, floor(radius * 0.68))
		for _, n in ipairs(route.context.nodes) do
			local p = place(n)
			if p.x > -size and p.x < w + size and p.y > -size and p.y < h + size then
				art:Draw(n.id, p.x, p.y, size, 1)
				if (mx - x - p.x)^2 + (my - y - p.y)^2 <= size^2 then
					landmark = "备选    " .. n.name
				end
			end
		end
	end
	for i, n in ipairs(route.nodes) do
		for _, from in ipairs(n.links) do
			local marked = route.done[i] and (from == 0 or route.done[from])
			local active = i >= first and i <= stage.last
			if not route.free then
				local color = marked and mint or active and "^x77B4E9" or route.slot and "^x58758E" or border
				edge(points[i], points[from], color, (marked or active) and 3 or 2)
			end
		end
	end
	for i in pairs(parents) do
		if not route.free then edge(points[i], points[step], gold, 3) end
	end
	local function drawPoint(i)
		if i == 0 and route.free then return end
		local p = points[i]
		local selected = step == i
		local r = selected and max(radius + 2, 10) or radius
		if p.x < -r - 6 or p.x > w + r or p.y < -r - 6 or p.y > h + r then return end
		local done = route.done[i] or i == 0
		local inStage = i >= first and i <= stage.last
		local outline = selected and gold or hover == i and white or done and mint
			or inStage and "^x81B8E7"
		local node = route.nodes[i]
		if i ~= 0 and hasArt(route) then
			art:Draw(node.id, p.x, p.y, r, (selected or done) and 3 or outline and 2 or 1, outline)
			-- The full-tree overview may have only a few pixels per node.
			-- Keep the art visible and reveal numbers as soon as they fit.
			if map.showNumbers or selected or hover == i then
				local size = min(18, max(15, floor(r * 0.8)))
				local bx, by = p.x + floor(r * 0.7), p.y + floor(r * 0.68)
				local bw, bh = floor(size * (i < 10 and 0.86 or 1.34)), size + 3
				if p.x >= 0 and p.x < w and p.y >= 0 and p.y < h then
					if bx + bw / 2 >= w then bx = p.x - floor(r * 0.7) end
					if by + bh / 2 >= h then by = p.y - floor(r * 0.68) end
				end
				rect(bx - floor(bw / 2), by - floor(bh / 2), bw, bh, selected and gold or done and darkMint or panel)
				label(bx, by - size / 2, size, tostring(i), selected and bg or done and mint or white, true)
			end
		else
			local half = min(r, 16)
			rect(p.x - half, p.y - half, half * 2, half * 2, outline or border)
			rect(p.x - half + 2, p.y - half + 2, half * 2 - 4, half * 2 - 4, done and darkMint or panel)
			local size = min(17, max(9, floor(half * 1.3)))
			label(p.x, p.y - size / 2, size, i == 0 and "起" or tostring(i), outline or white, true)
		end
		if node.option and r >= 12 then
			rect(p.x + floor(r * 0.65), p.y - floor(r * 0.85), 5, 5, gold)
		end
		-- Unique maps reuse a single icon. Label the two rows outwards so
		-- the names never cross the other row or obscure the numbers.
		if route.free and p.x >= 0 and p.x < w and p.y >= 0 and p.y < h then
			local pitch = map.routeSpacing * map.scale
			if pitch >= 76 or selected or hover == i then
				local size = pitch >= 90 and 15 or 12
				local half = locale.WidthRaw(size, "VAR", node.gate) / 2 + 2
				local cx = min(w - half, max(half, p.x))
				local cy = node.y == map.top and p.y - r - size - 6 or p.y + r + 7
				if cy >= 0 and cy + size < h then
					label(cx, cy, size, node.gate, selected and gold or done and mint or white, true)
				end
			end
		end
	end
	for i = 0, #route.nodes do
		if i ~= step then drawPoint(i) end
	end
	drawPoint(step)
	SetViewport()
	local hint = hover and (route.free and route.nodes[hover].gate .. "   " .. route.nodes[hover].name or "第 " .. hover .. " 点   " .. route.nodes[hover].name)
		or landmark or (not map.showNumbers and "点击节点放大查看点号" or w >= 375 and "滚轮缩放   拖动平移   金色当前   绿色已点   蓝色本阶段" or "滚轮缩放   拖动平移")
	local size = min(14, floor(14 * (w - 6) / max(1, locale.WidthRaw(14, "VAR", hint))))
	label(x + w / 2, y + h + 6, size, hint, hover and gold or muted, true)
end

local function describe(route, page, width)
	local lines, height, indent = { }, 0, 0
	local function paragraph(text, size, color, gap)
		-- Reserve space for closing punctuation, which should not start a line.
		local wrapped = locale.WrapCjk(text, width - indent - size, function(s)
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
			lines[#lines + 1] = { x = indent, y = height, text = line, size = size, color = color }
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
		if hasArt(route) then indent = 74 end
		paragraph(i .. " / " .. #route.nodes .. "    " .. n.name, 21, gold, 1)
		paragraph(n.english, 15, muted)
		if hasArt(route) then indent, height = 0, max(72, height) end
		local status = route.done[i] and "已标记" or route.free and "未标记" or connected(route, i) and "前置已连通" or "前置未标记"
		paragraph((route.free and "独立解锁  /  " or "从" .. links .. "接入  /  ") .. status, 15, muted, 3)
		if n.gate then paragraph("解锁条件    " .. n.gate, 16, gold, 7) end
		if n.option then
			paragraph("建议选第 " .. n.option .. " 项    " .. n.choice, 17, gold)
		end
		section("节点效果", n.effect)
		section(route.free and stage.title or "阶段 " .. stageIndex .. "    " .. first .. "-" .. stage.last .. " 点    " .. stage.title, stage.why)
		section(route.free and "解锁方式" or "点数来源", route.earn)
		paragraph(route.free and "五个地点互相独立，不消耗异界核心点数。" or route.slot and "带编号的是推荐路线，暗色小图标为备选。槽位本身不花点，其他孕囊不能借用本槽点数。裂隙石槽只孕育，不加点。" or "按游戏内任务进度确认解锁。遇到未解锁节点，可先选其他连通支路。编号是建议顺序，选项以效果为准。", 14, muted)
	else
		paragraph(route.name .. "    " .. route.goal, 19, gold)
		section(route.free and "解锁方式" or "去哪里拿点数", route.earn)
		for _, item in ipairs(route.tips) do section(item[1], item[2]) end
		paragraph(route.slot and "每次换路线先用相同数量和等级的赠礼做对照。" or "用相同图阶和投入各跑一批。点击收益试算，按实际售出的数量比较单位时间净收益。", 15, muted)
	end
	return { lines = lines, height = height }
end

function guide:DrawText(x, y, w, h)
	local route = self.route
	local key = table.concat({ route.nodes[1].id, route.step, self.page, route.count, w, hasArt(route) and 1 or 0 }, "-")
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
	if self.page == 1 and hasArt(route) and self.scroll < 66 then
		art:Draw(route.nodes[route.step].id, 33, 33 - self.scroll, 33, 3, gold)
	end
	for _, line in ipairs(self.text.lines) do
		local offset = line.y - self.scroll
		if offset > h then break end
		if offset + line.size >= 0 then
			label(line.x, offset, line.size, line.text, line.color)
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
	if not art.path then art:Load() end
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
	self.click, self.wheel, self.pressX, self.pressY = false, 0, nil, nil
	for _, e in pairs(events) do
		if e.type == "KeyDown" then
			if e.key == "LEFTBUTTON" then
				local mx, my = GetCursorPos()
				self.pressX, self.pressY = e.pressX or mx, e.pressY or my
				self.click = math.abs(mx - self.pressX) <= 4 and math.abs(my - self.pressY) <= 4
			elseif (e.key == "LEFT" or e.key == "RIGHT") and not IsKeyDown("CTRL") then
				self:Select(route, route.step + (e.key == "LEFT" and -1 or 1))
			elseif e.key == "WHEELUP" or e.key == "WHEELDOWN" then
				local delta = e.key == "WHEELUP" and 1 or -1
				if inside(right, top, rightW, bottom - top) then
					self.scroll = self.scroll - delta * 65
				elseif inside(x, top, leftW, bottom - top) then
					self.wheel = self.wheel + delta
				end
			end
		end
	end
	label(x, y + 2, 19, "异界玩法   1.0", gold)
	local help = route.slot and wide and "起源之树   /   各槽单独计点   /   裂隙石槽无天赋" or wide and "构筑共用   /   手动记录   /   不占角色点数" or "构筑共用"
	if w >= 505 then label(x + 139, y + 5, 14, help, muted) end
	if button(x + w - 292, y, 90, 25, "查找节点") then self:Search() end
	if route.free then
		label(x + w - 144, y + 5, 14, "已标记 " .. route.count .. " / " .. #route.nodes, mint, true)
	elseif button(x + w - 197, y, 106, 25, "标到第 " .. route.step .. " 点", false, 14) then
		self:Batch(false)
	end
	if button(x + w - 86, y, 86, 25, "清空本树", false, 14) then self:Batch(true) end

	local twoRows = w < 1130
	for i, entry in ipairs(routes) do
		local row2 = twoRows and i > 7
		local tab = (w + 5) / (twoRows and (row2 and #routes - 7 or 7) or #routes)
		local tx = x + floor((i - (row2 and 8 or 1)) * tab)
		local width = floor(tab) - 5
		local ty, th = y + (row2 and 57 or 32), twoRows and 22 or 47
		local current = route == entry
		local hover = inside(tx, ty, width, th)
		rect(tx, ty, width, th, hover and blue or current and darkGold or panel)
		local nameSize = twoRows and 13 or 16
		label(tx + width / 2, ty + 3, nameSize, entry.name, current and gold or white, true)
		if not twoRows then
			label(tx + width / 2, ty + 25, 14, entry.count .. " / " .. #entry.nodes, entry.count > 0 and mint or muted, true)
		end
		rect(tx, ty + th - 2, width, 2, current and gold or border)
		if entry.count > 0 then rect(tx, ty + th - 2, width * entry.count / #entry.nodes, 2, mint) end
		if hover and self.click then
			self:Select(entry, entry.step)
			route = entry
		end
	end
	local stage = stageFor(route)
	local size = (w + 4) / #route.stages
	local start = 1
	for j, part in ipairs(route.stages) do
		local text = route.free and "独立解锁   /   不消耗核心点数" or start .. "-" .. part.last .. (size >= 78 and " 点" or "")
		if button(x + floor((j - 1) * size), y + 85, floor(size) - 4, 25, text, part == stage, wide and 15 or 13) then
			self:Select(route, start)
		end
		start = part.last + 1
	end

	rect(x, top, leftW, bottom - top, panel)
	local mapWidth, mapHeight = leftW - 10, bottom - top - 104
	if not self.map or self.map.route ~= route or self.map.context ~= route.context or self.map.w ~= mapWidth or self.map.h ~= mapHeight then
		self.map = layout(route, mapWidth, mapHeight)
	end
	local map = self.map
	local mapW = (leftW - 20) / 3
	local compact = leftW < 320
	local zoomW = compact and 0 or 64
	local toolW = floor((leftW - 24 - zoomW) / 4)
	local font = compact and 12 or 14
	local full = map.scale == map.fit and (not map.cx or (map.cx == (map.left + map.right) / 2 and map.cy == (map.top + map.bottom) / 2))
	if button(x + 6, top + 6, toolW, 26, "全图", full, font) then
		map.cx, map.scale = nil, map.fit
	end
	if button(x + 10 + toolW, top + 6, toolW, 26, "定位", false, font) then
		map.cx, map.scale = nil, min(map.limit, max(map.fit * 1.1, map.scale, 60 / map.spacing))
	end
	if not compact then
		local zx = x + 14 + 2 * toolW
		if button(zx, top + 6, 28, 26, "-", false, 18) then zoomButton(map, 1 / 1.25) end
		if button(zx + 32, top + 6, 28, 26, "+", false, 18) then zoomButton(map, 1.25) end
	end
	if button(x + 14 + 2 * toolW + zoomW, top + 6, toolW, 26, route.free and "未标记" or "找未点", false, font) then self:FindNext(1) end
	local source = hasArt(route) and (compact and "网页" or "PoE2DB") or art.pending or (compact and "原图" or "下载原图")
	if button(x + 18 + 3 * toolW + zoomW, top + 6, toolW, 26, source, false, font) then
		if hasArt(route) then
			OpenURL(art:StageURL(route, stage.last))
		else
			art:Download()
		end
	end
	self:DrawMap(x + 5, top + 38, mapWidth, mapHeight)
	if button(x + 6, bottom - 33, mapW, 27, route.free and "上一张" or "上一点") then self:Select(route, route.step - 1) end
	label(x + leftW / 2, bottom - 27, 15, route.step .. " / " .. #route.nodes, gold, true)
	if button(x + 14 + 2 * mapW, bottom - 33, mapW, 27, route.free and "下一张" or "下一点") then self:Select(route, route.step + 1) end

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
	local hint = self.notice or (self.page == 1 and (route.free and "仅记录游戏中已解锁的地图" or "仅记录游戏中已点的节点") or "试算只保留到本次退出")
	if not self.notice and self.text.height > bottom - top - 116 then
		hint = rightW < 280 and "手动记录   /   滚轮阅读" or hint .. "  /  滚轮阅读"
	end
	label(right + rightW / 2, bottom - 59, rightW < 340 and 12 or 14, hint, self.notice and gold or muted, true)
	if self.page == 1 then
		local done = route.done[route.step]
		local text = done and "撤回标记" or route.free and "标记已解锁并继续" or "标记已点并继续"
		if button(right + 7, bottom - 36, rightW - 14, 29, text, true, 16) then
			self:Toggle()
		end
	elseif button(right + 7, bottom - 36, rightW - 14, 29, "返回第 " .. route.step .. (route.free and " 张" or " 点"), true, 16) then
		self:Select(route, route.step)
	end
	SetDrawColor(1, 1, 1)
end

return guide
