--[[--
Custom Bookshelf micro-module: Editorial Cat Clock & Greeting.
Features handwritten Caveat cat greeting & date paired with Inter-ExtraBold time
and a hand-drawn cat-whisker ink divider (zero missing Unicode box glyphs).
--]]--
local _ = require("lib/bookshelf_i18n").gettext

local FMT_KEY = "micromodule_artistic_clock_format" -- "follow" | "12" | "24"

local function readFormat()
    local Store = require("lib/bookshelf_settings_store")
    local v = Store.read(FMT_KEY, "follow")
    if v ~= "12" and v ~= "24" then v = "follow" end
    return v
end

local function greetingForHour(h)
    if h >= 5 and h < 12 then return _("Morning Purrs")
    elseif h >= 12 and h < 17 then return _("Sunbeam Pages")
    elseif h >= 17 and h < 22 then return _("Evening Whiskers")
    else return _("Midnight Kitty") end
end

local function loadFace(face_name, size, fallback_opts)
    local Font  = require("ui/font")
    local Fonts = require("lib/bookshelf_fonts")
    local ok, f = pcall(Font.getFace, Font, face_name, size)
    if ok and f then return f, false end
    return Fonts:getFace("cfont", size, fallback_opts)
end

-- Crisp hand-drawn mini kitty silhouette + side whiskers divider (no missing glyph risk).
local function buildCatDivider(mw, sc, primary_color, muted_color)
    local Blitbuffer = require("ffi/blitbuffer")
    local Geom       = require("ui/geometry")
    local Widget     = require("ui/widget/widget")

    local h = math.max(20, sc(22))
    local w = math.max(52, math.floor(mw * 0.78))
    local ink_p, ink_m = 0, 128
    pcall(function()
        if primary_color then ink_p = primary_color:getColor8().a end
        if muted_color   then ink_m = muted_color:getColor8().a end
    end)

    local day_seed = (tonumber(os.date("%Y%m%d")) or 1) % 97
    local Div = Widget:extend{}
    function Div:init() self.dimen = Geom:new{ w = w, h = h } end
    function Div:getSize() return Geom:new{ w = w, h = h } end
    function Div:paintTo(bb, x, y)
        self.dimen = Geom:new{ x = x, y = y, w = w, h = h }
        local cx, cy = x + w / 2, y + h / 2
        local x0, y0, x1, y1 = x, y, x + w - 1, y + h - 1
        local floor, sqrt = math.floor, math.sqrt

        local function blend(px, py, cov, ink)
            if cov <= 0 or px < x0 or px > x1 or py < y0 or py > y1 then return end
            if cov > 1 then cov = 1 end
            local g = bb:getPixel(px, py):getColor8().a
            bb:setPixel(px, py, Blitbuffer.Color8(floor(g * (1 - cov) + ink * cov + 0.5)))
        end

        local function disc(dx, dy, rad, ink)
            for py = floor(dy - rad - 1), floor(dy + rad + 1) do
                for px = floor(dx - rad - 1), floor(dx + rad + 1) do
                    blend(px, py, rad + 0.5 - sqrt((px - dx)^2 + (py - dy)^2), ink)
                end
            end
        end

        local function seg(ax, ay, bx, by, wd, ink)
            local hw = wd / 2
            local dx, dy = bx - ax, by - ay
            local len2 = dx * dx + dy * dy
            for py = floor(math.min(ay, by) - hw - 1), floor(math.max(ay, by) + hw + 1) do
                for px = floor(math.min(ax, bx) - hw - 1), floor(math.max(ax, bx) + hw + 1) do
                    local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
                    if t < 0 then t = 0 elseif t > 1 then t = 1 end
                    blend(px, py, hw + 0.5 - sqrt((px - (ax + t * dx))^2 + (py - (ay + t * dy))^2), ink)
                end
            end
        end

        local cat_r = math.max(5.5, h * 0.27)
        local gap_c = cat_r + math.max(6, sc(7))
        -- Wiggly left & right ink rules
        local seg_w = math.max(2, sc(3))
        for side = -1, 1, 2 do
            local sx = cx + side * gap_c
            local ex = (side < 0) and (x + 2) or (x + w - 3)
            local steps = math.max(3, floor(math.abs(ex - sx) / seg_w))
            local px_prev, py_prev = sx, cy
            for k = 1, steps do
                local t = k / steps
                local nx = sx + (ex - sx) * t
                local ny = cy + math.sin(t * math.pi * 3 + day_seed * 0.4 + side) * math.max(0.7, h * 0.04)
                seg(px_prev, py_prev, nx, ny, math.max(1, sc(1)), ink_m)
                px_prev, py_prev = nx, ny
            end
        end

        -- Crisp kitty face + pointed ears + subtle tiny whiskers
        local head_y = cy + cat_r * 0.16
        disc(cx, head_y, cat_r, ink_p)
        local ear_h = cat_r * 0.95
        local sw_ear = math.max(1.5, sc(1.6))
        for side = -1, 1, 2 do
            local ex_outer = cx + side * cat_r * 0.92
            local ey_outer = head_y - cat_r * 0.18
            local ex_tip   = cx + side * cat_r * 0.76
            local ey_tip   = head_y - cat_r - ear_h * 0.55
            local ex_inner = cx + side * cat_r * 0.16
            local ey_inner = head_y - cat_r * 0.74
            seg(ex_outer, ey_outer, ex_tip, ey_tip, sw_ear, ink_p)
            seg(ex_tip, ey_tip, ex_inner, ey_inner, sw_ear, ink_p)
            seg(ex_outer, ey_outer, cx + side * cat_r * 0.55, head_y - cat_r * 0.65, sw_ear, ink_p)
        end
    end
    return Div:new{}
end

local function showSettings(ctx)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager    = require("ui/uimanager")
    local Store        = require("lib/bookshelf_settings_store")
    local Kit          = require("lib/bookshelf_module_kit")
    local dialog
    local function fmtBtn(label, mode)
        return Kit.radioRow{
            label = label,
            active = readFormat() == mode,
            on_pick = function()
                Store.save(FMT_KEY, mode)
                Kit.settingsReopen(ctx, dialog, showSettings)
            end,
        }
    end
    dialog = ButtonDialog:new(Kit.withClose{
        title = _("Editorial Cat Clock"),
        title_align = "center",
        width_factor = 0.65,
        buttons = {
            { fmtBtn(_("Follow KOReader"), "follow") },
            { fmtBtn(_("12-hour"), "12") },
            { fmtBtn(_("24-hour"), "24") },
        },
    })
    UIManager:show(dialog)
end

return {
    key   = "artistic_clock",
    title = _("Editorial Cat Clock"),
    summary = _("Caveat cat greeting, bold timepiece & hand-drawn kitty divider."),
    category = "time",
    min_w = 2,
    wants_minute_tick = true,
    show_settings = showSettings,

    render = function(ctx)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local Geom            = require("ui/geometry")
        local Kit             = require("lib/bookshelf_module_kit")
        local LocalDate       = require("lib/bookshelf_localdate")
        local TextWidget      = require("lib/bookshelf_colour_text")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")

        local mw = math.max(60, ctx.width or 120)
        local sc = Kit.sc(ctx.scale)
        local now = os.time()
        local tm = os.date("*t", now)

        local fmt = readFormat()
        local twelve
        if fmt == "12" then twelve = true
        elseif fmt == "24" then twelve = false
        else twelve = G_reader_settings and G_reader_settings:isTrue("twelve_hour_clock") end

        local time_str
        local ok_dt, datetime = pcall(require, "datetime")
        if ok_dt and type(datetime) == "table" and datetime.secondsToHour then
            time_str = datetime.secondsToHour(now, twelve)
        else
            time_str = os.date(twelve and "%I:%M %p" or "%H:%M", now)
        end

        local time_sz = sc(40)
        local face_t, bold_t = loadFace("Inter-ExtraBold.ttf", time_sz, { bold = true })
        local probe = TextWidget:new{ text = time_str, face = face_t, bold = bold_t }
        local nw = probe:getSize().w
        probe:free()
        if nw > mw then
            time_sz = math.max(sc(18), math.floor(time_sz * mw / nw))
            face_t, bold_t = loadFace("Inter-ExtraBold.ttf", time_sz, { bold = true })
        end

        local face_script, bold_s = loadFace("Caveat-Regular.ttf", sc(20), { italic = true })
        local face_date, bold_d   = loadFace("Caveat-Regular.ttf", sc(17), { italic = true })

        local greet_w = TextWidget:new{
            text      = greetingForHour(tm and tm.hour or 12),
            face      = face_script,
            bold      = bold_s,
            fgcolor   = Kit.COLOR_MUTED,
            max_width = mw,
        }
        local time_w = TextWidget:new{
            text    = time_str,
            face    = face_t,
            bold    = bold_t,
            fgcolor = Kit.COLOR_PRIMARY,
        }
        local divider = buildCatDivider(mw, sc, Kit.COLOR_PRIMARY, Kit.COLOR_MUTED)

        local date_str = LocalDate.fitted(now, function(s)
            local p = TextWidget:new{ text = s, face = face_date, bold = bold_d }
            local sw = p:getSize().w
            p:free()
            return sw
        end, math.max(20, mw - sc(8)))
        local date_w = TextWidget:new{
            text      = date_str,
            face      = face_date,
            bold      = bold_d,
            fgcolor   = Kit.COLOR_PRIMARY,
            max_width = mw,
        }

        local vg = VerticalGroup:new{
            align = "center",
            greet_w,
            VerticalSpan:new{ width = sc(2) },
            time_w,
            VerticalSpan:new{ width = sc(3) },
            divider,
            VerticalSpan:new{ width = sc(3) },
            date_w,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = ctx.height or vg:getSize().h },
            vg,
        }
    end,
}
