-- PoE2DB 1.0 Atlas sprites. Keep the original files in the user's cache.
-- Only an explicit click downloads anything. No character data is sent.
local sha256 = require("sha2").sha256
local art = { }
local source = "https://poe2db.tw/data/atlas-skill-tree/1.0/"
local files = {
	{ name = "data_cn.json", hash = "92c93b541aad650f1388cfb940b498e6c4504c7d616eaff5aa9c6fadd339d05f" },
	{ name = "atlas-skills-4.webp", hash = "caa9e8de1b5cb8efdd5a03dd438984b57af26f61c10caae52b66f145e7ed9935" },
	{ name = "atlas-frame-4.webp", hash = "9d3a03db16cd340ae602b2f96537342f1aedfb5e8ac755c06355113fa6759b05" },
	{ name = "genesis-cn.json", hash = "e843497beee0e11ef81c19822ecab05d516779f94b99b4b3a6fd941cf7598853",
		url = "https://poe2db.tw/data/the-genesis-tree/1.0/data_cn.json" },
	{ name = "KeepersCurrencyNode.webp", hash = "0acff3b090b8c64ae46a735597729ea295c53a7b5dc75aeafbedfe4b83d5002d",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersCurrencyNode.webp" },
	{ name = "KeepersCurrencyNotable.webp", hash = "e02b847939206acf868a4d6dc2c7d84a4b9dc88723f585b67f25575db244cd72",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersCurrencyNotable.webp" },
	{ name = "KeepersEquipmentNode.webp", hash = "448508b63b66ea5643f0c6a1be0acebab71caa642c177043f56dded8f855a9f6",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersEquipmentNode.webp" },
	{ name = "KeepersEquipmentNotable.webp", hash = "1c4518e88e9d5de0833f6d1f9203352937181e01202f8b13d34adf2afce28d42",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersEquipmentNotable.webp" },
	{ name = "KeepersMiscellaneousNode.webp", hash = "46c3d5c209b615191e7f21f194af2cb8ffc1fae64758010f988af564d13a3ad2",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersMiscellaneousNode.webp" },
	{ name = "KeepersMiscellaneousNotable.webp", hash = "22861e79cd3bc9261717a43ba3d4e846ea0741601b5ca4731544acf3e218261a",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersMiscellaneousNotable.webp" },
	{ name = "KeepersUniqueNode.webp", hash = "f7e48d2c249ed7b0431a0614584a5d85913cd2e1e43a6c10402919597b43b986",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersUniqueNode.webp" },
	{ name = "KeepersUniqueNotable.webp", hash = "d00c9c0ff887005a8af057bbdfa1db8cb957c7d97e3d4c63279cc96de1daf3e5",
		url = "https://cdn.poe2db.tw/image/Art/2DArt/SkillIcons/passives/KeepersUniqueNotable.webp" },
}

local function readFile(path, file)
	local handle = io.open(path .. file.name, "rb")
	if not handle then return end
	local bytes = handle:read(512 * 1024)
	handle:close()
	if bytes and sha256(bytes) == file.hash then return bytes end
end

local function sprite(image, sheet, name)
	local box = sheet.coords[name]
	return { image, (box.x + 0.5) / sheet.w, (box.y + 0.5) / sheet.h,
		(box.x + box.w - 0.5) / sheet.w, (box.y + box.h - 0.5) / sheet.h }
end

-- Only four wombs have spendable passives. Use the slot as the origin.
-- The muted branches are landmarks, never steps in the suggested route.
local function loadWombs(path, nodes, borders)
	local json = readFile(path, files[4])
	if not json then return end
	local icons = { }
	for i = 5, #files do
		local file = files[i]
		if not readFile(path, file) then return end
		local image = NewImageHandle()
		image:Load(path .. file.name, "CLAMP")
		if not image:IsValid() then return end
		icons[file.name] = { image, 0, 0, 1, 1 }
	end
	local data = require("dkjson").decode(json)
	local all, neighbours = { }, { }
	for key, entry in pairs(data.nodes) do
		local id = tonumber(key)
		if id then
			local group = data.groups[tostring(entry.group)]
			local orbit = entry.orbit + 1
			local angle = 2 * math.pi * entry.orbitIndex / data.constants.skillsPerOrbit[orbit]
			local radius = data.constants.orbitRadii[orbit]
			all[id] = { id = id, name = entry.name,
				x = math.floor(group.x + radius * math.sin(angle) + 0.5),
				y = math.floor(group.y - radius * math.cos(angle) + 0.5) }
			neighbours[id] = { }
			local icon = icons[(entry.icon:match("([^/]+)%.png$") or "") .. ".webp"]
			if icon then
				nodes[id] = { icon = icon, frames = entry.isNotable and borders.notable or borders.normal }
			end
		end
	end
	for _, entry in pairs(data.nodes) do
		for _, connection in ipairs(entry.connections or { }) do
			local a, b = entry.skill, tonumber(connection.id)
			neighbours[a][b], neighbours[b][a] = true, true
		end
	end
	for _, route in ipairs(require("Modules.AtlasRoutes")) do
		if route.slot then
			local seen, queue = { [route.slot] = true }, { route.slot }
			local context = { nodes = { }, edges = { } }
			local chosen = { [route.slot] = true }
			for _, node in ipairs(route.nodes) do chosen[node.id] = true end
			for _, id in ipairs(queue) do
				if not chosen[id] then table.insert(context.nodes, all[id]) end
				for nextId in pairs(neighbours[id]) do
					if nodes[nextId] or nextId == route.slot then
						if not seen[nextId] then
							seen[nextId] = true
							table.insert(queue, nextId)
						end
						if id < nextId and not (chosen[id] and chosen[nextId]) then
							table.insert(context.edges, { all[id], all[nextId] })
						end
					end
				end
			end
			route.context = context
		end
	end
	return true
end

-- Resolve node IDs once. Different node classes can use the same art name
-- with different crops, so use both class and icon when looking up the UVs.
function art:Load()
	self.path = main.userPath .. "Atlas-1.0/"
	local json = readFile(self.path, files[1])
	if not json then return end
	local images = { }
	for i = 2, 3 do
		if not readFile(self.path, files[i]) then return end
		local image = NewImageHandle()
		image:Load(self.path .. files[i].name, "CLAMP")
		if not image:IsValid() then return end
		images[i] = image
	end
	local tree = require("dkjson").decode(json)
	local frames = { }
	local sheet = tree.sprites.frame["0.5"]
	for name in pairs(sheet.coords) do
		frames[name] = sprite(images[3], sheet, name)
	end
	local borders = {
		normal = { frames.PSSkillFrame, frames.PSSkillFrameHighlighted, frames.PSSkillFrameActive },
		notable = { frames.NotableFrameUnallocated, frames.NotableFrameCanAllocate, frames.NotableFrameAllocated },
		keystone = { frames.KeystoneFrameUnallocated, frames.KeystoneFrameCanAllocate, frames.KeystoneFrameAllocated },
	}
	self.nodes = { }
	for _, route in ipairs(require("Modules.AtlasRoutes")) do
		if not route.slot then
			for _, node in ipairs(route.nodes) do
				local entry = tree.nodes[tostring(node.id)]
				local kind = entry.isKeystone and "keystone" or entry.isNotable and "notable" or "normal"
				local icons = tree.sprites[kind .. "Active"]["0.5"]
				self.nodes[node.id] = { icon = sprite(images[2], icons, entry.icon), frames = borders[kind] }
			end
		end
	end
	self.wombs = loadWombs(self.path, self.nodes, borders)
	self.ring = NewImageHandle()
	self.ring:Load("Assets/small_ring.png", "CLAMP")
end

function art:Download()
	if self.pending or self.wombs then return end
	MakeDir(self.path)
	local function fail(reason)
		self.pending = nil
		main:OpenMessagePopup("PoE2DB  1.0", reason .. "\n可继续使用编号图，稍后重试。")
	end
	local function fetch(i)
		local file = files[i]
		if not file then
			self.pending = nil
			self:Load()
			if not self.wombs then fail("无法读取原图缓存。") end
			return
		end
		if readFile(self.path, file) then return fetch(i + 1) end
		self.pending = i .. "/" .. #files
		local url = file.url or source .. (i == 1 and "" or "assets/") .. file.name
		launch:DownloadPage(url, function(response, err)
			if err or not response or not response.body then
				ConPrintf("Atlas download failed: %s", tostring(err))
				return fail("下载失败，请检查网络。")
			end
			if sha256(response.body) ~= file.hash then return fail("原图与 1.0 数据不匹配。") end
			local handle = io.open(self.path .. file.name, "wb")
			if not handle then return fail("无法写入原图缓存。") end
			local ok = handle:write(response.body)
			if not handle:close() or not ok then return fail("缓存写入失败。") end
			fetch(i + 1)
		end)
	end
	fetch(1)
end

local function draw(spriteData, x, y, r)
	DrawImage(spriteData[1], x - r, y - r, r * 2, r * 2, unpack(spriteData, 2))
end

function art:Draw(id, x, y, radius, state, outline)
	local item = self.nodes[id]
	local light = state == 1 and 0.7 or 1
	SetDrawColor(light, light, light)
	draw(item.icon, x, y, math.floor(radius * 0.65 + 0.5))
	SetDrawColor(1, 1, 1)
	draw(item.frames[state], x, y, radius)
	if outline then
		SetDrawColor(outline)
		DrawImage(self.ring, x - radius, y - radius, radius * 2, radius * 2)
	end
end

-- PoE2DB's v6 share format (big-endian). Share the recommended stage only,
-- independent of the user's manual progress and current character.
function art:StageURL(route, last)
	if route.free then return "https://poe2db.tw/cn/Atlas_passive_skill" end
	local parts = { string.char(0, 0, 0, 6, 0, 0, last + (route.slot and 1 or 0)) }
	if route.slot then parts[2] = string.char(math.floor(route.slot / 256), route.slot % 256) end
	for i = 1, last do
		local id = route.nodes[i].id
		parts[#parts + 1] = string.char(math.floor(id / 256), id % 256)
	end
	local data = common.base64.encode(table.concat(parts) .. "\0\0"):gsub("+", "-"):gsub("/", "_")
	return "https://poe2db.tw/cn/" .. (route.slot and "the-genesis-tree/" or "atlas-skill-tree/") .. data
end

return art
