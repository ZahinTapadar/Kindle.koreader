-- smoke_render.lua: Renders all 5 Bookshelf micro-modules and upgraded Simple UI 3.1.1
-- chart widgets onto a 1072x1448 BB8 canvas and writes preview PGMs.
local RH_DIR = assert(os.getenv("RH_DIR"))
local KO_DIR = RH_DIR .. "/vendor/koreader"
local REPO   = assert(os.getenv("REPO_ROOT"))

-- Point package.path at repo's SimpleUI 3.1.1 patches first, then vendored KOReader + plugins
package.path = REPO .. "/configs/simpleui/plugin_patches/?.lua;"
    .. KO_DIR .. "/plugins/simpleui.koplugin/?.lua;"
    .. KO_DIR .. "/plugins/bookshelf.koplugin/?.lua;"
    .. KO_DIR .. "/?.lua;" .. package.path

local env = dofile(RH_DIR .. "/lib/boot.lua")
local bb  = env.Screen.bb
local BB  = env.BB
local Geom = require("ui/geometry")
local DataStorage = require("datastorage")

-- Copy live statistics.sqlite3 if available for realistic chart data
local lfs = require("libs/libkoreader-lfs")
local kindle_db = "/Volumes/Kindle/koreader/settings/statistics.sqlite3"
if lfs.attributes(kindle_db, "mode") == "file" then
    local f_in = assert(io.open(kindle_db, "rb"))
    local bytes = f_in:read("*a")
    f_in:close()
    local f_out = assert(io.open(DataStorage:getSettingsDir() .. "/statistics.sqlite3", "wb"))
    f_out:write(bytes)
    f_out:close()
end

-- Seed Bookshelf plugin runtime paths cleanly
local PluginPaths = require("infra/sui_paths")
if not PluginPaths.getPluginDir or PluginPaths.getPluginDir() == "" then
    function PluginPaths.getPluginDir() return KO_DIR .. "/plugins/simpleui.koplugin/" end
end
pcall(function()
    local bs_paths = require("lib/bookshelf_plugin_paths")
    bs_paths.ROOT = KO_DIR .. "/plugins/bookshelf.koplugin"
end)

local Font = require("ui/font")
-- Verify core Fonts resolve from KO_DIR/fonts
local ok_kit, Kit = pcall(require, "lib/bookshelf_module_kit")
print("Bookshelf Kit loaded:", ok_kit)

-- 1. Render all 5 Bookshelf micro-modules onto Page A
bb:fill(BB.COLOR_WHITE)
local modules = {
    { file = "roman_clock.lua",     x = 40,  y = 40,  w = 340, h = 340 },
    { file = "hourly_rhythm.lua",   x = 410, y = 40,  w = 620, h = 340 },
    { file = "weekly_chart.lua",    x = 40,  y = 420, w = 990, h = 340 },
    { file = "reading_heatmap.lua", x = 40,  y = 800, w = 640, h = 460 },
    { file = "artistic_clock.lua",  x = 710, y = 800, w = 320, h = 460 },
}
for _i, m in ipairs(modules) do
    local spec = dofile(REPO .. "/configs/bookshelf/micromodules/" .. m.file)
    local ok_r, w = pcall(spec.render, { width = m.w, height = m.h, scale = 100 })
    assert(ok_r and w, "Render failed for " .. m.file .. ": " .. tostring(w))
    bb:paintBorder(m.x - 1, m.y - 1, m.w + 2, m.h + 2, 1, BB.COLOR_GRAY)
    w:paintTo(bb, m.x, m.y)
    if w.free then pcall(w.free, w) end
    print("BOOKSHELF_OK:", m.file, "size=", w:getSize().w .. "x" .. w:getSize().h)
end

local function writePGM(path, buf)
    local bw, bh = buf:getWidth(), buf:getHeight()
    local f = assert(io.open(path, "wb"))
    f:write(string.format("P5\n%d %d\n255\n", bw, bh))
    for py = 0, bh - 1 do
        local row = {}
        for px = 0, bw - 1 do
            row[#row + 1] = string.char(buf:getPixel(px, py):getColor8().a)
        end
        f:write(table.concat(row))
    end
    f:close()
end
writePGM(env.HOME .. "/bookshelf_widgets.pgm", bb)

-- 2. Render Simple UI 3.1.1 Insights Charts + Frames onto Page B
bb:fill(BB.COLOR_WHITE)
local SUIStyle = require("features/sui_style")
local Charts   = require("engines/sui_stats_charts")
local Frames   = require("screens/insights/sui_insights_frames")
local UI       = require("infra/sui_core")
local SZ       = UI.SZ

local card_w    = Frames.cardWidth(992)
local content_w = Frames.contentWidth(992, SZ)
local face_lbl  = Font:getFace(SUIStyle.FACE_REGULAR, SZ(14))
local color     = SUIStyle.COLOR.text_primary

local tiles_w = Frames.tiles{
    w = card_w, SZ = SZ,
    items = {
        { icon = "clock", label = "Total time", value = "42m" },
        { icon = "page",  label = "Pages read", value = "63" },
    },
}
local dots_w = Charts.weekDots{
    states = { "read", "read", "frozen", "none", "read", "read", "read" },
    size = 36, gap = 16, color = color,
}
local bar_w, bar_gap = Charts.fitBars(7, content_w, 64, false)
local bars_w = Charts.bars{
    values = { 12, 0, 28, 19, 45, 33, 52 },
    bar_w = bar_w, gap = bar_gap, avail_h = 210, color = color, highlight = 7,
    labels = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" },
    label_face = face_lbl, label_color = color,
}
local lines_w = Charts.lines{
    series = {
        { values = { 20, 45, 30, 80, 65, 90, 50, 72, 110, 85, 95, 130 }, color = Charts.fade(color) },
        { values = { 1, 2, 1, 4, 3, 5, 2, 3, 6, 4, 5, 7 }, color = color },
    },
    n = 12, count = 12, w = content_w, avail_h = 180, line_w = 4, dot_r = 6,
    labels = { "J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D" },
    label_face = face_lbl, label_color = color,
}
local heat_levels = {}
for c = 1, 10 do
    heat_levels[c] = {}
    for r = 1, 7 do heat_levels[c][r] = (c + r) % 5 end
end
local heat_sz, heat_gap, _, heat_gx = Charts.fitGrid(7, 10, content_w, 220, 32, 7)
local heat_w = Charts.heatmap{
    levels = heat_levels, size = heat_sz, gap = heat_gap, gap_x = heat_gx,
    color = color, today = { 10, 1 },
}

local c1 = Frames.card{ w = card_w, SZ = SZ, title = "Daily Paws & Tempo", icon = "streak", content = dots_w }
local c2 = Frames.card{ w = card_w, SZ = SZ, title = "This Week", icon = "chart", content = bars_w }
local c3 = Frames.card{ w = card_w, SZ = SZ, title = "Yearly Ink Curve", icon = "book", content = lines_w }
local c4 = Frames.card{ w = card_w, SZ = SZ, title = "Activity Paw Matrix", icon = "calendar_select", content = heat_w }

local cy = 40
for _i, wdg in ipairs({ tiles_w, c1, c2, c3, c4 }) do
    wdg:paintTo(bb, 40, cy)
    cy = cy + wdg:getSize().h + 24
end
writePGM(env.HOME .. "/simpleui_insights.pgm", bb)

-- 3. Also load Reading Insights full window builder & Critter module to catch runtime errors
local Critter = require("modules/critter/module_critter")
assert(type(Critter) == "table", "module_critter did not return table")
local StatsWin = require("screens/sui_stats_windows")
assert(type(StatsWin) == "table" and StatsWin.showReadingInsightsWindow, "sui_stats_windows missing API")
local _ok_qs, QS = pcall(require, "screens/sui_quicksettings_bar")
assert(_ok_qs and QS, "sui_quicksettings_bar failed: " .. tostring(QS))
print("SIMPLEUI_OK total_h=" .. cy .. " critter=ok stats_win=ok qs=ok")
