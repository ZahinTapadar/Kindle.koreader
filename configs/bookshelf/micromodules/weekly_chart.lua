--[[--
Custom Bookshelf micro-module: Weekly Reading Bar Chart (Last 7 Days).
Queries statistics.sqlite3 (page_stat) with a 30s TTL cache and renders a
7-day bar chart with Today emphasized, weekday ticks, and daily average.
--]]--
local _ = require("lib/bookshelf_i18n").gettext
local T = require("ffi/util").template

local CACHE_TTL = 30
local _cache

local function query7Days()
    local RT = require("lib/bookshelf_reading_time")
    return RT.withStats(function(conn)
        local now = os.time()
        -- Noon anchor: +/-86400 from midnight drifts a day across DST changes.
        local noon = RT.dayStart(now) + 43200
        local start_7 = RT.dayStart(noon - 6 * 86400)

        local mins_by_day = {}
        local stmt = conn:prepare([[
            SELECT date(start_time, 'unixepoch', 'localtime') AS d,
                   SUM(duration) AS secs
            FROM page_stat
            WHERE start_time >= ?
            GROUP BY d
        ]])
        if stmt then
            stmt:reset():bind(start_7)
            local row = stmt:step()
            while row do
                mins_by_day[tostring(row[1])] = math.floor((tonumber(row[2]) or 0) / 60 + 0.5)
                row = stmt:step()
            end
            stmt:close()
        end

        local wd_short = { "S", "M", "T", "W", "T", "F", "S" }
        local days, total_mins, max_mins = {}, 0, 1
        for offset = 6, 0, -1 do
            local ts = noon - offset * 86400
            local t = os.date("*t", ts)
            local ymd = os.date("%Y-%m-%d", ts)
            local mins = mins_by_day[ymd] or 0
            total_mins = total_mins + mins
            if mins > max_mins then max_mins = mins end
            days[#days + 1] = {
                label    = offset == 0 and _("Today") or (wd_short[t and t.wday or 1] or "?"),
                mins     = mins,
                is_today = (offset == 0),
            }
        end
        return {
            days       = days,
            total_mins = total_mins,
            avg_mins   = math.floor(total_mins / 7 + 0.5),
            max_mins   = max_mins,
        }
    end)
end

local function read7Days()
    local now = os.time()
    if _cache and now - _cache.at < CACHE_TTL then
        return _cache.data or nil
    end
    local res = query7Days()
    _cache = { at = now, data = res or false }
    return res
end

local function fmtMins(m)
    if m <= 0 then return "0m" end
    if m >= 60 then
        local h = math.floor(m / 60)
        local r = m % 60
        return r > 0 and string.format("%dh %dm", h, r) or string.format("%dh", h)
    end
    return string.format("%dm", m)
end

return {
    key      = "weekly_chart",
    title    = _("Weekly Reading Chart"),
    summary  = _("7-day reading bar chart from KOReader stats. Works offline."),
    category = "reading",
    min_w    = 3,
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
        local LeftContainer   = require("ui/widget/container/leftcontainer")
        local LineWidget      = require("ui/widget/linewidget")
        local OverlapGroup    = require("ui/widget/overlapgroup")
        local RightContainer  = require("ui/widget/container/rightcontainer")
        local TextWidget      = require("lib/bookshelf_colour_text")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")

        local mw = math.max(90, ctx.width or 220)
        local mh = ctx.height
        local sc = Kit.sc(ctx.scale)
        local data = read7Days()

        if not data then
            return CenterContainer:new{
                dimen = Geom:new{ w = mw, h = mh or sc(90) },
                TextWidget:new{
                    text      = _("No reading stats yet"),
                    face      = Kit.face(14, ctx.scale),
                    fgcolor   = Kit.COLOR_MUTED,
                    max_width = mw,
                },
            }
        end

        local face_hdr, bold_hdr = Kit.face(12, ctx.scale, { bold = true })
        local face_val, bold_val = Kit.face(10, ctx.scale)
        local face_day, bold_day = Kit.face(11, ctx.scale, { bold = true })

        local hdr_left = TextWidget:new{
            text    = _("7-DAY PAW TEMPO"),
            face    = face_hdr,
            bold    = bold_hdr,
            fgcolor = Kit.COLOR_MUTED,
        }
        local hdr_right = TextWidget:new{
            text    = T(_("%1 · %2/d"), fmtMins(data.total_mins), fmtMins(data.avg_mins)),
            face    = face_hdr,
            bold    = bold_hdr,
            fgcolor = Kit.COLOR_PRIMARY,
        }
        local hdr_h = math.max(hdr_left:getSize().h, hdr_right:getSize().h)
        local hdr = OverlapGroup:new{
            dimen = Geom:new{ w = mw, h = hdr_h },
            LeftContainer:new{ dimen = Geom:new{ w = mw, h = hdr_h }, hdr_left },
            RightContainer:new{ dimen = Geom:new{ w = mw, h = hdr_h }, hdr_right },
        }

        local probe = TextWidget:new{ text = "99m", face = face_val }
        local val_h = probe:getSize().h
        probe:free()
        probe = TextWidget:new{ text = "Today", face = face_day, bold = bold_day }
        local lbl_h = probe:getSize().h
        probe:free()
        local axis_h = math.max(1, sc(1))
        local gap_top = sc(6)
        local gap_lbl = sc(4)

        local plot_h
        if mh and mh > 0 then
            plot_h = math.max(sc(28), mh - hdr_h - gap_top - val_h - axis_h - gap_lbl - lbl_h - sc(6))
        else
            plot_h = sc(64)
        end

        local n_cols = 7
        local col_gap = math.max(sc(4), math.floor(mw * 0.025))
        local col_w = math.max(sc(14), math.floor((mw - col_gap * (n_cols - 1)) / n_cols))
        local bar_w = math.max(sc(8), math.floor(col_w * 0.62))
        local bars_total_w = col_w * n_cols + col_gap * (n_cols - 1)

        local bars_hg = HorizontalGroup:new{ align = "bottom" }
        local lbls_hg = HorizontalGroup:new{ align = "top" }

        for i, d in ipairs(data.days) do
            local ratio = data.max_mins > 0 and (d.mins / data.max_mins) or 0
            local bh = math.floor(ratio * plot_h + 0.5)
            if bh == 0 and d.mins > 0 then bh = math.max(2, sc(3)) end

            local Blitbuffer = require("ffi/blitbuffer")
            local Widget = require("ui/widget/widget")
            local bar_color = d.is_today and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED
            local raw_val = d.mins > 0 and (d.mins >= 60 and string.format("%.1fh", d.mins / 60) or (d.mins .. "m")) or ""
            local val_str = (d.is_today and d.mins > 0) and ("* " .. raw_val) or raw_val

            local col = VerticalGroup:new{
                align = "center",
                CenterContainer:new{
                    dimen = Geom:new{ w = col_w, h = val_h },
                    TextWidget:new{
                        text    = val_str,
                        face    = face_val,
                        bold    = bold_val,
                        fgcolor = d.is_today and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED,
                    },
                },
            }
            if bh > 0 then
                -- Hand-drawn sketchy bar with subtle daily ink outline on Today
                col[#col + 1] = FrameContainer:new{
                    bordersize = d.is_today and math.max(1, sc(1.5)) or 0,
                    color      = Kit.COLOR_PRIMARY,
                    padding    = 0, margin = 0,
                    radius     = math.max(2, sc(4)),
                    background = bar_color,
                    Widget:new{ dimen = Geom:new{ w = math.max(4, bar_w - (d.is_today and 2 or 0)), h = math.max(2, bh - (d.is_today and 2 or 0)) } },
                }
            else
                col[#col + 1] = LineWidget:new{
                    dimen      = Geom:new{ w = bar_w, h = math.max(1, sc(2)) },
                    background = Kit.COLOR_MUTED,
                }
            end

            bars_hg[#bars_hg + 1] = BottomContainer:new{
                dimen = Geom:new{ w = col_w, h = val_h + plot_h },
                col,
            }
            lbls_hg[#lbls_hg + 1] = CenterContainer:new{
                dimen = Geom:new{ w = col_w, h = lbl_h },
                TextWidget:new{
                    text      = d.label,
                    face      = d.is_today and face_day or Kit.face(11, ctx.scale),
                    bold      = d.is_today and bold_day or false,
                    fgcolor   = d.is_today and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED,
                    max_width = col_w,
                },
            }
            if i < n_cols then
                bars_hg[#bars_hg + 1] = HorizontalSpan:new{ width = col_gap }
                lbls_hg[#lbls_hg + 1] = HorizontalSpan:new{ width = col_gap }
            end
        end

        -- Hand-drawn wiggly ink baseline (daily deterministic wave, zero e-ink ghosting)
        local Blitbuffer = require("ffi/blitbuffer")
        local Widget     = require("ui/widget/widget")
        local base_h     = math.max(4, axis_h + sc(3))
        local day_seed   = (tonumber(os.date("%Y%m%d")) or 1) % 79
        local base_ink   = 115
        pcall(function() if Kit.COLOR_MUTED then base_ink = Kit.COLOR_MUTED:getColor8().a end end)
        local baseline = Widget:extend{}
        function baseline:init() self.dimen = Geom:new{ w = bars_total_w, h = base_h } end
        function baseline:getSize() return Geom:new{ w = bars_total_w, h = base_h } end
        function baseline:paintTo(bb, bx, by)
            self.dimen = Geom:new{ x = bx, y = by, w = bars_total_w, h = base_h }
            local mid_y = by + base_h / 2
            local amp = math.max(0.7, base_h * 0.22)
            local x0, y0, x1b, y1b = bx, by, bx + bars_total_w - 1, by + base_h - 1
            for px = math.floor(bx), math.floor(bx + bars_total_w - 1) do
                local wy = mid_y + math.sin((px - bx) * 0.14 + day_seed * 0.5) * amp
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
        baseline = baseline:new{}

        local vg = VerticalGroup:new{
            align = "center",
            hdr,
            VerticalSpan:new{ width = gap_top },
            bars_hg,
            baseline,
            VerticalSpan:new{ width = gap_lbl },
            lbls_hg,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = mh or vg:getSize().h },
            vg,
        }
    end,
}
