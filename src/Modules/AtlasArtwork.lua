-- PoE2DB 1.0 Atlas sprites. Keep the original files in the user's cache.
-- Only an explicit click downloads anything. No character data is sent.
local sha256 = require("sha2").sha256
local art = { }
local source = "https://poe2db.tw/data/atlas-skill-tree/1.0/"
local files = {
	{ name = "data_cn.json", hash = "92c93b541aad650f1388cfb940b498e6c4504c7d616eaff5aa9c6fadd339d05f" },
	{ name = "atlas-skills-4.webp", hash = "caa9e8de1b5cb8efdd5a03dd438984b57af26f61c10caae52b66f145e7ed9935" },
	{ name = "atlas-frame-4.webp", hash = "9d3a03db16cd340ae602b2f96537342f1aedfb5e8ac755c06355113fa6759b05" },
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
		for _, node in ipairs(route.nodes) do
			local entry = tree.nodes[tostring(node.id)]
			local kind = entry.isKeystone and "keystone" or entry.isNotable and "notable" or "normal"
			local icons = tree.sprites[kind .. "Active"]["0.5"]
			self.nodes[node.id] = { icon = sprite(images[2], icons, entry.icon), frames = borders[kind] }
		end
	end
	self.ring = NewImageHandle()
	self.ring:Load("Assets/small_ring.png", "CLAMP")
end

function art:Download()
	if self.pending or self.nodes then return end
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
			if not self.nodes then fail("无法读取原图缓存。") end
			return
		end
		if readFile(self.path, file) then return fetch(i + 1) end
		self.pending = i
		local url = source .. (i == 1 and "" or "assets/") .. file.name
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
	local parts = { string.char(0, 0, 0, 6, 0, 0, last) }
	for i = 1, last do
		local id = route.nodes[i].id
		parts[#parts + 1] = string.char(math.floor(id / 256), id % 256)
	end
	local data = common.base64.encode(table.concat(parts) .. "\0\0"):gsub("+", "-"):gsub("/", "_")
	return "https://poe2db.tw/cn/atlas-skill-tree/" .. data
end

return art
