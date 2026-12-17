-- SimpleGraphic's GLFW text callback feeds an 8-bit character to the Lua
-- event handler. Forward committed Unicode as UTF-8 through the same handler.
local ffi = require("ffi")
local utf8 = require("lua-utf8")
local locale = require("Modules.Localization")

ffi.cdef[[
typedef struct GLFWwindow GLFWwindow;
typedef void (*pob_glfw_char)(GLFWwindow*, unsigned int);
typedef void (*pob_glfw_key)(GLFWwindow*, int, int, int, int);
typedef void (*pob_glfw_mouse_button)(GLFWwindow*, int, int, int);
typedef struct { double x, y; } pob_cocoa_point;
GLFWwindow* glfwGetCurrentContext(void);
void* glfwGetCocoaWindow(GLFWwindow*);
void glfwGetWindowSize(GLFWwindow*, int*, int*);
pob_glfw_char glfwSetCharCallback(GLFWwindow*, pob_glfw_char);
pob_glfw_key glfwSetKeyCallback(GLFWwindow*, pob_glfw_key);
pob_glfw_mouse_button glfwSetMouseButtonCallback(GLFWwindow*, pob_glfw_mouse_button);
void* sel_registerName(const char*);
void* objc_getClass(const char*);
void objc_msgSend(void);
]]

local function install(launch)
	local resources = os.getenv("SG_BASE_PATH")
	if ffi.os ~= "OSX" or not resources then return end
	local glfw = ffi.load(resources .. "/../MacOS/libSimpleGraphic.dylib")
	local objc = ffi.load("/usr/lib/libobjc.A.dylib")
	local sendObject = ffi.cast("void*(*)(void*, void*)", objc.objc_msgSend)
	local sendBool = ffi.cast("bool(*)(void*, void*)", objc.objc_msgSend)
	-- Use the system's combined Shift state for English previews, independent
	-- of the engine's event-driven modifier tracking.
	local eventClass = objc.objc_getClass("NSEvent")
	if eventClass ~= nil then
		local modifierFlags = objc.sel_registerName("modifierFlags")
		local sendFlags = ffi.cast("unsigned long(*)(void*, void*)", objc.objc_msgSend)
		local shiftMask = 0x20000 -- NSEventModifierFlagShift
		locale.shiftHeld = function()
			return bit.band(tonumber(sendFlags(eventClass, modifierFlags)), shiftMask) ~= 0
		end
	end
	local contentView = objc.sel_registerName("contentView")
	local hasMarkedText = objc.sel_registerName("hasMarkedText")
	local app = sendObject(objc.objc_getClass("NSApplication"), objc.sel_registerName("sharedApplication"))
	local currentEvent = objc.sel_registerName("currentEvent")
	local eventWindow = objc.sel_registerName("window")
	local eventType = objc.sel_registerName("type")
	local locationInWindow = objc.sel_registerName("locationInWindow")
	local sendType = ffi.cast("unsigned long(*)(void*, void*)", objc.objc_msgSend)
	local sendPoint = ffi.cast("pob_cocoa_point(*)(void*, void*)", objc.objc_msgSend)
	local windowWidth, windowHeight = ffi.new("int[1]"), ffi.new("int[1]")
	local window, charCallback, keyCallback, mouseCallback, oldChar, oldKey, oldMouse
	local pendingClick, frameClick
	local suppressed = { }
	local cursorPosition = GetCursorPos

	-- GLFW's Cocoa cursor query reads the live pointer. A click delivered
	-- directly to this window can carry a different location in its event.
	-- Use that location for the input frame and the live pointer for hover.
	local function getCursorPosition()
		if frameClick then
			local width, height = GetVirtualScreenSize()
			return math.floor(frameClick.x * width), math.floor(frameClick.y * height)
		end
		return cursorPosition()
	end

	local function setup()
		window = glfw.glfwGetCurrentContext()
		if window == nil then return end
		local cocoaWindow = glfw.glfwGetCocoaWindow(window)
		local view = sendObject(cocoaWindow, contentView)
		if view == nil then return end
		charCallback = ffi.cast("pob_glfw_char", function(source, codepoint)
			if codepoint < 128 then
				if oldChar ~= nil then oldChar(source, codepoint) end
			elseif codepoint <= 0x10FFFF and (codepoint < 0xD800 or codepoint > 0xDFFF) then
				launch:OnChar(utf8.char(codepoint))
			end
		end)
		keyCallback = ffi.cast("pob_glfw_key", function(source, key, scan, action, mods)
			if action == 0 then
				if suppressed[key] then
					suppressed[key] = nil
					return
				end
			elseif suppressed[key] then
				return
			elseif action == 1 and sendBool(view, hasMarkedText) then
				-- GLFW reports the physical key before Cocoa processes it.
				-- Commit/candidate/navigation keys belong to the input method
				-- while it is composing. Command and Control shortcuts pass.
				if bit.band(mods, 10) == 0 and (key == 32 or key >= 256 and key <= 269
					or key >= 48 and key <= 57 or key == 335) then
					suppressed[key] = true
					return
				end
			end
			if oldKey ~= nil then oldKey(source, key, scan, action, mods) end
		end)
		mouseCallback = ffi.cast("pob_glfw_mouse_button", function(source, button, action, mods)
			local event = sendObject(app, currentEvent)
			if event ~= nil and sendObject(event, eventWindow) == cocoaWindow then
				-- Cocoa mouse down/up pairs are consecutive values.
				local downType = button == 0 and 1 or button == 1 and 3 or 25
				if sendType(event, eventType) == downType + (action == 0 and 1 or 0) then
					local point = sendPoint(event, locationInWindow)
					glfw.glfwGetWindowSize(source, windowWidth, windowHeight)
					if windowWidth[0] > 0 and windowHeight[0] > 0 then
						pendingClick = { x = point.x / windowWidth[0], y = 1 - point.y / windowHeight[0] }
					end
				end
			end
			if oldMouse ~= nil then oldMouse(source, button, action, mods) end
		end)
		oldChar = glfw.glfwSetCharCallback(window, charCallback)
		oldKey = glfw.glfwSetKeyCallback(window, keyCallback)
		oldMouse = glfw.glfwSetMouseButtonCallback(window, mouseCallback)
		GetCursorPos = getCursorPosition
		return true
	end

	local onFrame, onExit = launch.OnFrame, launch.OnExit
	function launch:OnFrame()
		if not charCallback then setup() end
		frameClick, pendingClick = pendingClick, nil
		onFrame(self)
		frameClick = nil
	end
	function launch:OnExit(...)
		if charCallback then
			if glfw.glfwGetCurrentContext() == window then
				glfw.glfwSetCharCallback(window, oldChar)
				glfw.glfwSetKeyCallback(window, oldKey)
				glfw.glfwSetMouseButtonCallback(window, oldMouse)
			end
			charCallback:free()
			keyCallback:free()
			mouseCallback:free()
			GetCursorPos = cursorPosition
		end
		if onExit then return onExit(self, ...) end
	end
end

return install
