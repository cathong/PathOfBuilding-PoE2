#@ SimpleGraphic
-- Portable entry point. The glyph renderer uses the shared SimpleGraphic API.
local locale = require("Modules.Localization")
locale.macFont = require("Modules.MacCjkFont")
locale.SetLanguage("zh-CN")
dofile("LaunchCore.lua")

-- The upstream updater would overwrite the localized files.
function launch:CheckForUpdate()
	self.lastUpdateCheck = GetTime()
end

function launch:ApplyUpdate() end

-- SimpleGraphic normally passes a single byte to Lua. Deliver committed
-- Unicode code points as UTF-8 and keep the built-in handler for ASCII.
local ffi = require("ffi")
if ffi.os ~= "Windows" then return end
local utf8 = require("lua-utf8")
ffi.cdef[[
typedef struct GLFWwindow GLFWwindow;
typedef void (*pob_glfw_char)(GLFWwindow*, unsigned int);
GLFWwindow* glfwGetCurrentContext(void);
pob_glfw_char glfwSetCharCallback(GLFWwindow*, pob_glfw_char);
]]
local glfw = ffi.load("glfw3")
local onFrame, onExit = launch.OnFrame, launch.OnExit
local window, callback, previous
function launch:OnFrame()
	if not callback then
		window = glfw.glfwGetCurrentContext()
		if window ~= nil then
			callback = ffi.cast("pob_glfw_char", function(source, point)
				if point < 128 then
					if previous ~= nil then previous(source, point) end
				elseif point <= 0x10FFFF and (point < 0xD800 or point > 0xDFFF) then
					launch:OnChar(utf8.char(point))
				end
			end)
			previous = glfw.glfwSetCharCallback(window, callback)
		end
	end
	onFrame(self)
end

function launch:OnExit(...)
	if callback then
		if glfw.glfwGetCurrentContext() == window then
			glfw.glfwSetCharCallback(window, previous)
		end
		callback:free()
	end
	return onExit(self, ...)
end
