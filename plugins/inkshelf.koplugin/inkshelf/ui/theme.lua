--[[--
InkShelf's look: a small palette of e-ink friendly grays (all multiples of
0x11, so they land exactly on the 16 levels of a Kindle panel), two type
families (Noto Serif for display, Noto Sans for interface) and a spacing
scale. Everything is scaled from a 600x800 design via scaleBySize, so it
also fits larger screens.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Screen = Device.screen

local Theme = {
    style = "cozy",
    font_dir = nil,
}

Theme.ink = Blitbuffer.COLOR_BLACK          -- titles, primary buttons
Theme.ink2 = Blitbuffer.Color8(0x33)        -- body text
Theme.muted = Blitbuffer.Color8(0x77)       -- secondary text
Theme.faint = Blitbuffer.Color8(0xAA)       -- read chapters, hints
Theme.line = Blitbuffer.Color8(0xCC)        -- hairlines, outlines
Theme.tint = Blitbuffer.Color8(0xEE)        -- card fills
Theme.soft = Blitbuffer.Color8(0xDD)        -- soft pill fills / shadows
Theme.paper = Blitbuffer.COLOR_WHITE

--- Scales a length from the 600x800 design.
function Theme.s(px) return Screen:scaleBySize(px) end

local FACES_EDITORIAL = {
    display = "NotoSerif-Bold.ttf",
    serif = "NotoSerif-Regular.ttf",
    serif_italic = "NotoSerif-Italic.ttf",
    script = "NotoSerif-Italic.ttf",
    sans = "NotoSans-Regular.ttf",
    sans_bold = "NotoSans-Bold.ttf",
    sans_italic = "NotoSans-Italic.ttf",
}
local FACES_COZY = {
    display = "Inter-ExtraBold.ttf",
    serif = "NotoSerif-Regular.ttf",
    serif_italic = "NotoSerif-Italic.ttf",
    script = "Caveat-Regular.ttf",
    sans = "RobotoCondensed-Regular.ttf",
    sans_bold = "RobotoCondensed-Bold.ttf",
    sans_italic = "RobotoCondensed-Italic.ttf",
}
local FALLBACK = {
    display = "NotoSerif-Bold.ttf",
    serif = "NotoSerif-Regular.ttf",
    serif_italic = "NotoSerif-Italic.ttf",
    script = "NotoSerif-Italic.ttf",
    sans = "NotoSans-Regular.ttf",
    sans_bold = "NotoSans-Bold.ttf",
    sans_italic = "NotoSans-Italic.ttf",
}
local UI_FALLBACK = {
    display = "tfont", serif = "cfont", serif_italic = "cfont", script = "cfont",
    sans = "cfont", sans_bold = "tfont", sans_italic = "cfont",
}
local cache = {}

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close(); return true end
    return false
end

local registered_dirs = {}
local function register_fonts(dir)
    if not dir or registered_dirs[dir] then return end
    registered_dirs[dir] = true
    local ok, FontList = pcall(require, "fontlist")
    if not ok or not FontList then return end
    local ok_l, list = pcall(FontList.getFontList, FontList)
    if not ok_l or type(list) ~= "table" then return end
    local seen = {}
    for _, v in ipairs(list) do seen[v] = true end
    for _, fname in ipairs{
        "Inter-ExtraBold.ttf", "Caveat-Regular.ttf",
        "RobotoCondensed-Regular.ttf", "RobotoCondensed-Bold.ttf", "RobotoCondensed-Italic.ttf",
    } do
        local p = dir .. "/" .. fname
        if file_exists(p) and not seen[p] then
            list[#list + 1] = p
            seen[p] = true
        end
    end
end

function Theme.configure(opts)
    opts = opts or {}
    if opts.font_dir then
        Theme.font_dir = opts.font_dir
        register_fonts(opts.font_dir)
    end
    if opts.style and opts.style ~= Theme.style then
        Theme.style = opts.style
        cache = {}
    end
end

--- Font face by role and (unscaled) size; prefers bundled Bookshelf fonts when "cozy".
function Theme.face(role, size)
    local k = (Theme.style or "cozy") .. ":" .. role .. ":" .. size
    if cache[k] == nil then
        local map = Theme.style == "editorial" and FACES_EDITORIAL or FACES_COZY
        local name = map[role] or map.sans
        local face
        if name then
            local ok, f = pcall(Font.getFace, Font, name, size)
            if ok and f then face = f end
        end
        if not face then
            local fb = FALLBACK[role] or FALLBACK.sans
            local ok, f = pcall(Font.getFace, Font, fb, size)
            if ok and f then face = f end
        end
        if not face then face = Font:getFace(UI_FALLBACK[role] or "cfont", size) end
        cache[k] = face
    end
    return cache[k]
end

Theme.margin = 24          -- page side margin
Theme.radius = 12          -- cards
Theme.cover_ratio = 1.42   -- height / width of a cover

return Theme
