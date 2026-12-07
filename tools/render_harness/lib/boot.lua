-- boot.lua: bring up the real KOReader frontend headless on macOS.
-- Run with cwd = vendor/koreader (run.sh does this). Env: RH_DIR (harness),
-- KO_HOME (scratch data dir, read by the real datastorage.lua).
local ffi = require("ffi")
ffi.log = function() end -- silence ffi/loadlib's per-library trace
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
table.unpack = table.unpack or unpack

local H = assert(os.getenv("RH_DIR"), "RH_DIR not set")
local HOME = assert(os.getenv("KO_HOME"), "KO_HOME not set")
package.path = H .. "/lib/?.lua;" .. package.path
package.preload["libs/libkoreader-lfs"] = function() return require("lfs_shim") end
require("setupkoenv")

local W, HGT, DPI = 1072, 1448, 300 -- Kindle Paperwhite 3
local lfs = require("libs/libkoreader-lfs")
lfs.mkdir(HOME); lfs.mkdir(HOME .. "/settings")

G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open(HOME .. "/settings.reader.lua")
-- No libkoreader-xtext on the Mac: TextWidget/TextBoxWidget fall back to RenderText.
G_reader_settings:saveSetting("use_xtext", false)

local BB = require("ffi/blitbuffer")

-- Screen: the real ffi/framebuffer base over an 8-bit grey buffer, as on the PW3.
local FB = require("ffi/framebuffer"):extend{}
function FB:init()
    self.bb = BB.new(W, HGT, BB.TYPE_BB8)
    self.bb:fill(BB.COLOR_WHITE)
    FB.parent.init(self)
end

local function yes() return true end
local function no() return false end
local Generic = require("device/generic/device")
local Device = Generic:extend{
    model = "KindlePaperWhite3", display_dpi = DPI,
    isKindle = yes, isTouchDevice = yes, hasFrontlight = yes, hasKeys = no,
    hasDPad = no, hasKeyboard = no, hasColorScreen = no, isREAGL = yes,
    canHWInvert = yes, hasEinkScreen = yes, home_dir = HOME .. "/books",
}
Device.screen = FB:new{ device = Device, debug = function() end, isColorEnabled = no, fb_bpp = 8 }
Device.input = {
    group = setmetatable({}, { __index = function() return {} end }),
    fake_event_args = {},
    setTimeout = function() end,
    disableRotationMap = function() end, enableRotationMap = function() end,
    UIManagerReady = function() end,
}
Device.powerd = setmetatable({
    getCapacity = function() return 87 end,
    getCapacityHW = function() return 87 end,
    isCharging = no, isCharged = no, isChargingHW = no,
    frontlightIntensity = function() return 10 end,
    isFrontlightOn = no,
}, { __index = function() return function() end end })
package.loaded["device"] = Device
require("document/canvascontext"):init(Device)

-- UIManager: the real one, with scheduling and screen updates captured instead
-- of run. Widgets shown are kept in UIManager._rh_shown for the driver to paint.
local UIManager = require("ui/uimanager")
UIManager._rh_shown, UIManager._rh_tasks = {}, {}
function UIManager:show(w) table.insert(self._rh_shown, w); return w end
function UIManager:close(w)
    for i = #self._rh_shown, 1, -1 do
        if self._rh_shown[i] == w then table.remove(self._rh_shown, i) end
    end
end
function UIManager:setDirty() end
function UIManager:forceRePaint() end
function UIManager:waitForVSync() end
function UIManager:scheduleIn(_s, fn, ...) table.insert(self._rh_tasks, { fn, ... }) end
UIManager.schedule = function(self, _t, fn, ...) table.insert(self._rh_tasks, { fn, ... }) end
function UIManager:nextTick(fn, ...) table.insert(self._rh_tasks, { fn, ... }) end
function UIManager:tickAfterNext(fn, ...) table.insert(self._rh_tasks, { fn, ... }) end
function UIManager:unschedule() end
-- Run queued callbacks (a few rounds, since callbacks may queue more).
function UIManager:_rhDrain(rounds)
    for _r = 1, rounds or 3 do
        local tasks = self._rh_tasks
        if #tasks == 0 then return end
        self._rh_tasks = {}
        for _i, t in ipairs(tasks) do t[1](unpack(t, 2)) end
    end
end

return {
    W = W, H = HGT, DPI = DPI, HOME = HOME, RH_DIR = H,
    Device = Device, Screen = Device.screen, UIManager = UIManager, BB = BB,
}
