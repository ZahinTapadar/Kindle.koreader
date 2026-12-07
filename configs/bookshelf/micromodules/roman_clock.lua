--[[--
Custom Bookshelf micro-module: Roman Cat Dial Clock.
Hand-drawn wobbly ink watch face with subtle kitty-ear bezel silhouette,
quarter Roman numerals (XII / III / VI / IX), sparkle accents, paw-hub center,
tapered hands, and localized date line via LocalDate.fitted.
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
        title = _("Roman Cat Clock"),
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

    local tm       = os.date("*t", now)
    local minA     = ((tm and tm.min or 0) / 60) * 2 * math.pi
    local hourA    = ((((tm and tm.hour or 0) % 12) + (tm and tm.min or 0) / 60) / 12) * 2 * math.pi
    local day_seed = (tonumber(os.date("%Y%m%d", now)) or 1) % 89

    -- Reserve gentle headroom at top for the kitty-ear notches.
    local r        = diam / 2
    local ear_head = math.max(w(4), r * 0.10)
    local dial_r   = r - ear_head
    local outer_r  = dial_r - w(1.5)
    local inner_r  = dial_r - w(5.2)
    local min_len  = dial_r * 0.65
    local hour_len = dial_r * 0.44
    local tail_len = math.max(w(2.5), dial_r * 0.11)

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
            for py = floor(math.min(ay, by) - hw - 1), floor(math.max(ay, by) + hw + 1) do
                for px = floor(math.min(ax, bx) - hw - 1), floor(math.max(ax, bx) + hw + 1) do
                    local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
                    if t < 0 then t = 0 elseif t > 1 then t = 1 end
                    local qx, qy = ax + t * dx, ay + t * dy
                    blend(px, py, hw + 0.5 - sqrt((px - qx) ^ 2 + (py - qy) ^ 2), ink)
                end
            end
        end

        local function disc(cx_d, cy_d, rad, ink)
            for py = floor(cy_d - rad - 1), floor(cy_d + rad + 1) do
                for px = floor(cx_d - rad - 1), floor(cx_d + rad + 1) do
                    blend(px, py, rad + 0.5 - sqrt((px - cx_d) ^ 2 + (py - cy_d) ^ 2), ink)
                end
            end
        end

        local function sparkle(sx, sy, sr, ink)
            disc(sx, sy, math.max(0.9, sr * 0.34), ink)
            line(sx - sr, sy, sx + sr, sy, math.max(1, w(0.8)), ink)
            line(sx, sy - sr, sx, sy + sr, math.max(1, w(0.8)), ink)
            local d = sr * 0.45
            line(sx - d, sy - d, sx + d, sy + d, math.max(0.8, w(0.6)), ink)
            line(sx - d, sy + d, sx + d, sy - d, math.max(0.8, w(0.6)), ink)
        end

        local cx, cy = x + r, y + ear_head * 1.15 + dial_r
        -- Hand-drawn subtly wobbly outer dial ring
        local ring_w = math.max(1.1, w(1.25))
        local wobble_amp = math.min(w(0.75), outer_r * 0.015)
        for py = floor(cy - outer_r - 3), floor(cy + outer_r + 3) do
            for px = floor(cx - outer_r - 3), floor(cx + outer_r + 3) do
                local ang = math.atan2(py - cy, px - cx)
                local target_r = outer_r + math.sin(ang * 7 + day_seed * 0.3) * wobble_amp
                local d = sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
                local cov = (ring_w / 2) + 0.5 - math.abs(d - target_r)
                if cov > 0 then blend(px, py, cov, muted_ink) end
            end
        end

        -- Cute cat ears perched at -38° and +38° from 12 o'clock with inner notch
        local ear_w = math.max(1.2, w(1.3))
        for side = -1, 1, 2 do
            local a1 = side * (math.pi * 0.14)
            local a2 = side * (math.pi * 0.30)
            local amid = (a1 + a2) / 2
            local bx1, by1 = cx + outer_r * math.sin(a1), cy - outer_r * math.cos(a1)
            local bx2, by2 = cx + outer_r * math.sin(a2), cy - outer_r * math.cos(a2)
            local tip_r = outer_r + ear_head * 0.92
            local tx, ty = cx + tip_r * math.sin(amid), cy - tip_r * math.cos(amid)
            line(bx1, by1, tx, ty, ear_w, face_ink)
            line(tx, ty, bx2, by2, ear_w, face_ink)
            -- Delicate inner ear triangle
            local itx, ity = cx + (outer_r + ear_head * 0.56) * math.sin(amid), cy - (outer_r + ear_head * 0.56) * math.cos(amid)
            local ibx1, iby1 = cx + (outer_r + w(1.2)) * math.sin(amid - side * 0.045), cy - (outer_r + w(1.2)) * math.cos(amid - side * 0.045)
            local ibx2, iby2 = cx + (outer_r + w(1.2)) * math.sin(amid + side * 0.045), cy - (outer_r + w(1.2)) * math.cos(amid + side * 0.045)
            line(ibx1, iby1, itx, ity, math.max(0.8, w(0.8)), muted_ink)
            line(itx, ity, ibx2, iby2, math.max(0.8, w(0.8)), muted_ink)
        end

        -- Two tiny 4-point sparkles beside top corners
        sparkle(cx - outer_r * 0.88, cy - outer_r * 0.82, math.max(2, w(2.8)), muted_ink)
        sparkle(cx + outer_r * 0.90, cy - outer_r * 0.80, math.max(1.8, w(2.2)), muted_ink)

        -- 12 chapter ticks
        for i = 0, 11 do
            local a = i * (math.pi / 6)
            local is_q = (i % 3 == 0)
            local ro = inner_r
            local ri = ro - (is_q and w(3.2) or w(2.0))
            local sn, co = math.sin(a), math.cos(a)
            line(cx + ri * sn, cy - ri * co, cx + ro * sn, cy - ro * co,
                is_q and w(1.5) or w(0.9), is_q and face_ink or muted_ink)
        end

        -- Tapered clock hands + kitty paw center hub
        line(cx - tail_len * math.sin(hourA), cy + tail_len * math.cos(hourA),
             cx + hour_len * math.sin(hourA), cy - hour_len * math.cos(hourA), w(2.3), face_ink)
        line(cx - tail_len * math.sin(minA), cy + tail_len * math.cos(minA),
             cx + min_len * math.sin(minA), cy - min_len * math.cos(minA), w(1.3), face_ink)
        disc(cx, cy, w(2.4), face_ink)
        local toe_r = math.max(0.9, w(0.95))
        local toe_d = w(2.9)
        disc(cx - toe_d * 0.72, cy - toe_d * 0.65, toe_r, face_ink)
        disc(cx,                cy - toe_d * 0.95, toe_r, face_ink)
        disc(cx + toe_d * 0.72, cy - toe_d * 0.65, toe_r, face_ink)
    end

    local num_fs = math.max(8, math.floor(dial_r * 0.21))
    local face_num, bold_num = Kit.face(num_fs, 100, { bold = true })
    local box_s = math.max(12, math.floor(dial_r * 0.44))
    local cy_off = math.floor(ear_head * 1.15)
    local rim_in = math.floor(dial_r * 0.23)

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

    local mid_x = math.floor((diam - box_s) / 2)
    local mid_y = math.floor(cy_off + dial_r - box_s / 2)
    return OverlapGroup:new{
        dimen = Geom:new{ w = diam, h = diam },
        DialCanvas:new{},
        numeral("XII", mid_x, cy_off + rim_in),
        numeral("VI",  mid_x, math.floor(cy_off + 2 * dial_r - rim_in - box_s)),
        numeral("IX",  math.floor(r - dial_r + rim_in), mid_y),
        numeral("III", math.floor(r + dial_r - rim_in - box_s), mid_y),
    }
end

return {
    key   = "roman_clock",
    title = _("Roman Cat Clock"),
    summary = _("Hand-drawn kitty-ear watch dial & Roman numerals. Works offline."),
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
        local date_px = math.max(10, math.min(sc(13), Screen:scaleBySize(13)))
        local date_face, date_bold = Fonts:getFace("cfont", date_px, { italic = true })
        local date_str = LocalDate.fitted(now, function(s)
            local p = TextWidget:new{ text = s, face = date_face, bold = date_bold }
            local sw = p:getSize().w
            p:free()
            return sw
        end, math.max(20, mw - sc(6)))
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
