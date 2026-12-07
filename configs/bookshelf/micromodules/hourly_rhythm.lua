--[[--
Custom Bookshelf micro-module: Hourly Reading Rhythm & Reader Persona.
Buckets reading activity from statistics.sqlite3 into 8 × 3-hour windows
(12a..9p), detects peak window ("Morning Reader" / "Night Owl", etc.), and renders
an artistic histogram card.
--]]--
local _ = require("lib/bookshelf_i18n").gettext

local CACHE_TTL = 45
local _cache

local BUCKET_LABELS = { "12a", "3a", "6a", "9a", "12p", "3p", "6p", "9p" }
local PERSONA_NAMES = {
    "Midnight Kitty",
    "Dawn Whiskers",
    "Early Purr",
    "Sunbeam Cat",
    "Afternoon Napper",
    "Dusk Reader",
    "Evening Purrs",
    "Night Owl Cat",
}

local function queryRhythm()
    local RT = require("lib/bookshelf_reading_time")
    return RT.withStats(function(conn)
        local secs = { 0, 0, 0, 0, 0, 0, 0, 0 }
        local stmt = conn:prepare([[
            SELECT CAST(strftime('%H', start_time, 'unixepoch', 'localtime') AS INTEGER) AS hr,
                   SUM(duration) AS d
            FROM page_stat
            GROUP BY hr
        ]])
        if stmt then
            local row = stmt:step()
            while row do
                local hr = tonumber(row[1]) or 0
                local d  = tonumber(row[2]) or 0
                local idx = math.floor((hr % 24) / 3) + 1
                secs[idx] = secs[idx] + d
                row = stmt:step()
            end
            stmt:close()
        end

        local max_s, peak_idx, total_s = 0, 1, 0
        for i = 1, 8 do
            total_s = total_s + secs[i]
            if secs[i] > max_s then
                max_s = secs[i]
                peak_idx = i
            end
        end
        return {
            secs     = secs,
            max_s    = math.max(1, max_s),
            peak_idx = peak_idx,
            has_data = total_s > 0,
        }
    end)
end

local function readRhythm()
    local now = os.time()
    if _cache and now - _cache.at < CACHE_TTL then
        return _cache.data or nil
    end
    local res = queryRhythm()
    _cache = { at = now, data = res or false }
    return res
end

local function caveatFace(size, scale_pct)
    local Font  = require("ui/font")
    local Fonts = require("lib/bookshelf_fonts")
    local ok, f = pcall(Font.getFace, Font, "Caveat-Regular.ttf", size)
    if ok and f then return f, false end
    return Fonts:getFace("cfont", size, { italic = true })
end

return {
    key      = "hourly_rhythm",
    title    = _("Reading Rhythm"),
    summary  = _("24h reading histogram & peak persona. Works offline."),
    category = "reading",
    min_w    = 2,
    min_h    = 2,
    keep_open = true,
    on_tap = function(ctx)
        pcall(function()
            require("lib/bookshelf_action_exec").dispatch({ action = "reading_progress" }, ctx and ctx.bw)
        end)
    end,

    render = function(ctx)
        local BottomContainer = require("ui/widget/container/bottomcontainer")
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer  = require("ui/widget/container/framecontainer")
        local Geom            = require("ui/geometry")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan  = require("ui/widget/horizontalspan")
        local Kit             = require("lib/bookshelf_module_kit")
        local LineWidget      = require("ui/widget/linewidget")
        local TextWidget      = require("lib/bookshelf_colour_text")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")

        local mw = math.max(70, ctx.width or 160)
        local mh = ctx.height
        local sc = Kit.sc(ctx.scale)
        local data = readRhythm()

        if not data or not data.has_data then
            return CenterContainer:new{
                dimen = Geom:new{ w = mw, h = mh or sc(90) },
                TextWidget:new{
                    text      = _("Read to reveal rhythm"),
                    face      = Kit.face(13, ctx.scale),
                    fgcolor   = Kit.COLOR_MUTED,
                    max_width = mw,
                },
            }
        end

        local face_hdr, bold_hdr = Kit.face(11, ctx.scale, { bold = true })
        local face_per, bold_per = caveatFace(sc(18), ctx.scale)
        local face_tick          = Kit.face(9, ctx.scale)

        local hdr = TextWidget:new{
            text      = _("READING RHYTHM"),
            face      = face_hdr,
            bold      = bold_hdr,
            fgcolor   = Kit.COLOR_MUTED,
            max_width = mw,
        }
        local persona = TextWidget:new{
            text      = _(PERSONA_NAMES[data.peak_idx] or "Reader"),
            face      = face_per,
            bold      = bold_per,
            fgcolor   = Kit.COLOR_PRIMARY,
            max_width = mw,
        }
        local probe = TextWidget:new{ text = "12a", face = face_tick }
        local tick_h = probe:getSize().h
        probe:free()
        local top_h = hdr:getSize().h + persona:getSize().h + sc(8)
        local bar_area_h
        if mh and mh > 0 then
            bar_area_h = math.max(sc(20), mh - top_h - tick_h - sc(8))
        else
            bar_area_h = sc(44)
        end

        local col_gap = math.max(sc(3), math.floor(mw * 0.02))
        local col_w = math.max(sc(6), math.floor((mw - col_gap * 7) / 8))
        local bars_w = col_w * 8 + col_gap * 7

        local bars = HorizontalGroup:new{ align = "bottom" }
        local ticks = HorizontalGroup:new{ align = "top" }
        for i = 1, 8 do
            local ratio = data.secs[i] / data.max_s
            local bh = math.floor(ratio * bar_area_h + 0.5)
            if bh == 0 and data.secs[i] > 0 then bh = 2 end
            local is_peak = (i == data.peak_idx)
            local color = is_peak and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED

            local col_item
            if bh > 0 then
                col_item = FrameContainer:new{
                    bordersize = 0, padding = 0, margin = 0,
                    radius = math.max(1, sc(2)),
                    background = color,
                    require("ui/widget/widget"):new{ dimen = Geom:new{ w = col_w, h = bh } },
                }
            else
                col_item = LineWidget:new{
                    dimen      = Geom:new{ w = col_w, h = 1 },
                    background = Kit.COLOR_MUTED,
                }
            end
            bars[#bars + 1] = BottomContainer:new{
                dimen = Geom:new{ w = col_w, h = bar_area_h },
                col_item,
            }
            local lbl = (i % 2 == 1) and BUCKET_LABELS[i] or ""
            ticks[#ticks + 1] = CenterContainer:new{
                dimen = Geom:new{ w = col_w, h = tick_h },
                TextWidget:new{
                    text    = lbl,
                    face    = face_tick,
                    fgcolor = is_peak and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED,
                },
            }
            if i < 8 then
                bars[#bars + 1] = HorizontalSpan:new{ width = col_gap }
                ticks[#ticks + 1] = HorizontalSpan:new{ width = col_gap }
            end
        end

        local Blitbuffer = require("ffi/blitbuffer")
        local Widget     = require("ui/widget/widget")
        local base_h     = math.max(4, sc(4))
        local day_seed   = (tonumber(os.date("%Y%m%d")) or 1) % 73
        local base_ink   = 115
        pcall(function() if Kit.COLOR_MUTED then base_ink = Kit.COLOR_MUTED:getColor8().a end end)
        local wiggly_axis = Widget:extend{}
        function wiggly_axis:init() self.dimen = Geom:new{ w = bars_w, h = base_h } end
        function wiggly_axis:getSize() return Geom:new{ w = bars_w, h = base_h } end
        function wiggly_axis:paintTo(bb, bx, by)
            self.dimen = Geom:new{ x = bx, y = by, w = bars_w, h = base_h }
            local mid_y = by + base_h / 2
            local amp = math.max(0.7, base_h * 0.22)
            local x0, y0, x1b, y1b = bx, by, bx + bars_w - 1, by + base_h - 1
            for px = math.floor(bx), math.floor(bx + bars_w - 1) do
                local wy = mid_y + math.sin((px - bx) * 0.16 + day_seed * 0.6) * amp
                for py = math.floor(wy - 1), math.floor(wy + 1) do
                    if px >= x0 and px <= x1b and py >= y0 and py <= y1b then
                        local cov = 1.0 - math.min(1, math.abs(py - wy))
                        if cov > 0.1 then
                            local g = bb:getPixel(px, py):getColor8().a
                            bb:setPixel(px, py, Blitbuffer.Color8(math.floor(g * (1 - cov) + base_ink * cov + 0.5)))
                        end
                    end
                end
            end
        end

        local vg = VerticalGroup:new{
            align = "center",
            hdr,
            persona,
            VerticalSpan:new{ width = sc(3) },
            bars,
            wiggly_axis:new{},
            VerticalSpan:new{ width = sc(2) },
            ticks,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = mh or vg:getSize().h },
            vg,
        }
    end,
}
