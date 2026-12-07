--[[--
Custom Bookshelf micro-module: Roman Dial Clock.
Anti-aliased classic watch face with 60-tick chapter track, quarter Roman
numerals (XII / III / VI / IX), tapered hands, center jewel hub, and date line.
--]]--
local _ = require("lib/bookshelf_i18n").gettext

local DATE_KEY = "micromodule_roman_clock_date"

local function readShowDate()
    local Store = require("lib/bookshelf_settings_store")
    return Store.read(DATE_KEY, true) ~= false
end

local function showSettings(ctx)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager    = require("ui/uimanager")
    local Store        = require("lib/bookshelf_settings_store")
    local Kit          = require("lib/bookshelf_module_kit")
    local dialog
    dialog = ButtonDialog:new(Kit.withClose{
        title = _("Roman Dial Clock"),
        title_align = "center",
        width_factor = 0.65,
        buttons = {
            {
                Kit.radioRow{
                    label = _("Show date"),
                    active = readShowDate(),
                    toggle = true,
                    on_pick = function()
                        Store.save(DATE_KEY, not readShowDate())
                        Kit.settingsReopen(ctx, dialog, showSettings)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
end

local function buildDial(diam, now, scale_pct)
    local Blitbuffer      = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Geom            = require("ui/geometry")
    local Kit             = require("lib/bookshelf_module_kit")
    local OverlapGroup    = require("ui/widget/overlapgroup")
    local Screen          = require("device").screen
    local TextWidget      = require("lib/bookshelf_colour_text")
    local Widget          = require("ui/widget/widget")

    local unit = math.max(0.8, Screen:scaleBySize(1) * (scale_pct or 100) / 100)
    local function w(k) return unit * k end

    local face_ink, muted_ink = 0, 120
    pcall(function()
        if Kit.COLOR_PRIMARY then face_ink = Kit.COLOR_PRIMARY:getColor8().a end
        if Kit.COLOR_MUTED   then muted_ink = Kit.COLOR_MUTED:getColor8().a end
    end)

    local tm    = os.date("*t", now)
    local minA  = ((tm and tm.min or 0) / 60) * 2 * math.pi
    local hourA = ((((tm and tm.hour or 0) % 12) + (tm and tm.min or 0) / 60) / 12) * 2 * math.pi

    local r        = diam / 2
    local outer_r  = r - w(2)
    local inner_r  = r - w(6)
    local min_len  = r * 0.64
    local hour_len = r * 0.44
    local tail_len = math.max(w(3), r * 0.10)

    local DialCanvas = Widget:extend{}
    function DialCanvas:init() self.dimen = Geom:new{ w = diam, h = diam } end
    function DialCanvas:getSize() return Geom:new{ w = diam, h = diam } end
    function DialCanvas:paintTo(bb, x, y)
        self.dimen = Geom:new{ x = x, y = y, w = diam, h = diam }
        local sqrt, floor = math.sqrt, math.floor
        local x0, y0, x1b, y1b = x, y, x + diam - 1, y + diam - 1

        local function blend(px, py, cov, ink)
            if cov <= 0 or px < x0 or px > x1b or py < y0 or py > y1b then return end
            if cov > 1 then cov = 1 end
            ink = ink or face_ink
            local g = bb:getPixel(px, py):getColor8().a
            bb:setPixel(px, py, Blitbuffer.Color8(floor(g * (1 - cov) + ink * cov + 0.5)))
        end

        local function line(ax, ay, bx, by, wd, ink)
            local hw = wd / 2
            local dx, dy = bx - ax, by - ay
            local len2 = dx * dx + dy * dy
            local minx = floor(math.min(ax, bx) - hw - 1)
            local maxx = floor(math.max(ax, bx) + hw + 1)
            local miny = floor(math.min(ay, by) - hw - 1)
            local maxy = floor(math.max(ay, by) + hw + 1)
            for py = miny, maxy do
                for px = minx, maxx do
                    local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
                    if t < 0 then t = 0 elseif t > 1 then t = 1 end
                    local qx, qy = ax + t * dx, ay + t * dy
                    blend(px, py, hw + 0.5 - sqrt((px - qx) ^ 2 + (py - qy) ^ 2), ink)
                end
            end
        end

        local function disc(cx_d, cy_d, rad, ink)
            local minx, maxx = floor(cx_d - rad - 1), floor(cx_d + rad + 1)
            local miny, maxy = floor(cy_d - rad - 1), floor(cy_d + rad + 1)
            for py = miny, maxy do
                for px = minx, maxx do
                    local d = sqrt((px - cx_d) ^ 2 + (py - cy_d) ^ 2)
                    blend(px, py, rad + 0.5 - d, ink)
                end
            end
        end

        local cx, cy = x + r, y + r
        -- Subtle outer ring + 12 chapter ticks (quarter marks double-weighted)
        local ring_w = math.max(1, w(1.2))
        local min_rx, max_rx = floor(cx - outer_r - 2), floor(cx + outer_r + 2)
        local min_ry, max_ry = floor(cy - outer_r - 2), floor(cy + outer_r + 2)
        for py = min_ry, max_ry do
            for px = min_rx, max_rx do
                local d = sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
                local cov = (ring_w / 2) + 0.5 - math.abs(d - outer_r)
                if cov > 0 then blend(px, py, cov, muted_ink) end
            end
        end

        for i = 0, 11 do
            local a = i * (math.pi / 6)
            local is_q = (i % 3 == 0)
            local ro = inner_r
            local ri = ro - (is_q and w(3.5) or w(2.2))
            local sn, co = math.sin(a), math.cos(a)
            line(cx + ri * sn, cy - ri * co, cx + ro * sn, cy - ro * co,
                is_q and w(1.6) or w(1.0), is_q and face_ink or muted_ink)
        end

        -- Hands + center boss
        line(cx - tail_len * math.sin(hourA), cy + tail_len * math.cos(hourA),
             cx + hour_len * math.sin(hourA), cy - hour_len * math.cos(hourA), w(2.4), face_ink)
        line(cx - tail_len * math.sin(minA), cy + tail_len * math.cos(minA),
             cx + min_len * math.sin(minA), cy - min_len * math.cos(minA), w(1.4), face_ink)
        disc(cx, cy, w(2.6), face_ink)
    end

    local num_fs = math.max(8, math.floor(diam * 0.115))
    local face_num, bold_num = Kit.face(num_fs, 100, { bold = true })
    local box_s = math.max(12, math.floor(diam * 0.24))
    local rim_inset = math.floor(diam * 0.13)

    local function numeral(txt, ox, oy)
        local c = CenterContainer:new{
            dimen = Geom:new{ w = box_s, h = box_s },
            TextWidget:new{
                text    = txt,
                face    = face_num,
                bold    = bold_num,
                fgcolor = Kit.COLOR_PRIMARY,
            },
        }
        c.overlap_offset = { ox, oy }
        return c
    end

    local mid = math.floor((diam - box_s) / 2)
    return OverlapGroup:new{
        dimen = Geom:new{ w = diam, h = diam },
        DialCanvas:new{},
        numeral("XII", mid, rim_inset),
        numeral("VI",  mid, diam - rim_inset - box_s),
        numeral("IX",  rim_inset, mid),
        numeral("III", diam - rim_inset - box_s, mid),
    }
end

return {
    key   = "roman_clock",
    title = _("Roman Dial Clock"),
    summary = _("Classic Roman numeral watch dial. Works offline."),
    category = "time",
    aspect = "square",
    min_w = 2,
    min_h = 2,
    wants_minute_tick = true,
    show_settings = showSettings,

    render = function(ctx)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local Fonts           = require("lib/bookshelf_fonts")
        local Geom            = require("ui/geometry")
        local Kit             = require("lib/bookshelf_module_kit")
        local LocalDate       = require("lib/bookshelf_localdate")
        local Screen          = require("device").screen
        local TextWidget      = require("lib/bookshelf_colour_text")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")

        local mw = math.max(50, ctx.width or 120)
        local mh = ctx.height
        local sc = Kit.sc(ctx.scale)
        local now = os.time()

        local show_date = readShowDate()
        local date_str = LocalDate.format(now)
        local date_px = math.max(10, math.min(sc(13), Screen:scaleBySize(13)))
        local date_face, date_bold = Fonts:getFace("cfont", date_px, { italic = true })
        local probe = TextWidget:new{ text = date_str, face = date_face, bold = date_bold }
        local date_h = probe:getSize().h
        probe:free()

        local pad = sc(4)
        local max_diam = mw - 2 * pad
        if mh and mh > 0 then
            local avail = show_date and (mh - 2 * pad - date_h - sc(4)) or (mh - 2 * pad)
            if avail < math.floor(mw * 0.45) then
                show_date = false
                avail = mh - 2 * pad
            end
            max_diam = math.min(max_diam, avail)
        elseif ctx.preview then
            max_diam = math.min(max_diam, Screen:scaleBySize(86))
        end

        local diam = math.max(44, math.floor(max_diam))
        local dial = buildDial(diam, now, ctx.scale)
        if not show_date then
            return CenterContainer:new{
                dimen = Geom:new{ w = mw, h = mh or diam },
                dial,
            }
        end

        local vg = VerticalGroup:new{
            align = "center",
            dial,
            VerticalSpan:new{ width = sc(3) },
            TextWidget:new{
                text      = date_str,
                face      = date_face,
                bold      = date_bold,
                fgcolor   = Kit.COLOR_MUTED,
                max_width = mw,
            },
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = mh or vg:getSize().h },
            vg,
        }
    end,
}
