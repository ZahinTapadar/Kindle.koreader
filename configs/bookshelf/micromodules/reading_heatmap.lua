--[[--
Custom Bookshelf micro-module: 35-Day Reading Heatmap Calendar.
Draws a 5-week × 7-day (Mon–Sun) GitHub-style intensity grid shaded dynamically
between Kit.CARD_BG and Kit.COLOR_PRIMARY so it works on both light and dark themes.
--]]--
local _ = require("lib/bookshelf_i18n").gettext
local T = require("ffi/util").template

local CACHE_TTL = 30
local _cache

local function queryHeatmap()
    local RT = require("lib/bookshelf_reading_time")
    return RT.withStats(function(conn)
        local now = os.time()
        local today_ymd = os.date("%Y-%m-%d", now)
        -- 5 weeks: start 4 Mondays before this week's Monday -> 35 days total.
        -- Noon anchor: +/-86400 from midnight drifts a day across DST changes.
        local grid_noon = RT.weekStart(now) + 43200 - 28 * 86400
        local grid_start = RT.dayStart(grid_noon)

        local mins_by_day = {}
        local stmt = conn:prepare([[
            SELECT date(start_time, 'unixepoch', 'localtime') AS d,
                   SUM(duration) AS secs
            FROM page_stat
            WHERE start_time >= ?
            GROUP BY d
        ]])
        if stmt then
            stmt:reset():bind(grid_start)
            local row = stmt:step()
            while row do
                mins_by_day[tostring(row[1])] = math.floor((tonumber(row[2]) or 0) / 60 + 0.5)
                row = stmt:step()
            end
            stmt:close()
        end

        local cells, active_days, total_mins = {}, 0, 0
        for i = 0, 34 do
            local ymd = os.date("%Y-%m-%d", grid_noon + i * 86400)
            local is_future = ymd > today_ymd
            local mins = is_future and 0 or (mins_by_day[ymd] or 0)
            if mins > 0 then
                active_days = active_days + 1
                total_mins = total_mins + mins
            end
            local lvl = 0
            if mins >= 60 then lvl = 4
            elseif mins >= 30 then lvl = 3
            elseif mins >= 12 then lvl = 2
            elseif mins >= 1  then lvl = 1 end
            cells[#cells + 1] = {
                lvl       = lvl,
                is_today  = (ymd == today_ymd),
                is_future = is_future,
            }
        end
        return {
            cells       = cells,
            active_days = active_days,
            total_mins  = total_mins,
        }
    end)
end

local function readHeatmap()
    local now = os.time()
    if _cache and now - _cache.at < CACHE_TTL then
        return _cache.data or nil
    end
    local res = queryHeatmap()
    _cache = { at = now, data = res or false }
    return res
end

local function blendTone(frac)
    local Blitbuffer = require("ffi/blitbuffer")
    local Kit = require("lib/bookshelf_module_kit")
    local bg, fg = 238, 0
    pcall(function()
        if Kit.CARD_BG       then bg = Kit.CARD_BG:getColor8().a end
        if Kit.COLOR_PRIMARY then fg = Kit.COLOR_PRIMARY:getColor8().a end
    end)
    return Blitbuffer.Color8(math.floor(bg * (1 - frac) + fg * frac + 0.5))
end

return {
    key      = "reading_heatmap",
    title    = _("Reading Heatmap (35d)"),
    summary  = _("5-week calendar consistency grid. Works offline."),
    category = "reading",
    min_w    = 3,
    min_h    = 2,
    keep_open = true,
    on_tap = function(ctx)
        pcall(function()
            require("lib/bookshelf_action_exec").dispatch({ action = "stats_calendar_view" }, ctx and ctx.bw)
        end)
    end,

    render = function(ctx)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer  = require("ui/widget/container/framecontainer")
        local Geom            = require("ui/geometry")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan  = require("ui/widget/horizontalspan")
        local Kit             = require("lib/bookshelf_module_kit")
        local LeftContainer   = require("ui/widget/container/leftcontainer")
        local OverlapGroup    = require("ui/widget/overlapgroup")
        local RightContainer  = require("ui/widget/container/rightcontainer")
        local TextWidget      = require("lib/bookshelf_colour_text")
        local VerticalGroup   = require("ui/widget/verticalgroup")
        local VerticalSpan    = require("ui/widget/verticalspan")

        local mw = math.max(90, ctx.width or 200)
        local mh = ctx.height
        local sc = Kit.sc(ctx.scale)
        local data = readHeatmap()

        if not data then
            return CenterContainer:new{
                dimen = Geom:new{ w = mw, h = mh or sc(90) },
                TextWidget:new{
                    text      = _("No heatmap data yet"),
                    face      = Kit.face(14, ctx.scale),
                    fgcolor   = Kit.COLOR_MUTED,
                    max_width = mw,
                },
            }
        end

        local face_hdr, bold_hdr = Kit.face(12, ctx.scale, { bold = true })
        local face_wd, bold_wd   = Kit.face(10, ctx.scale, { bold = true })
        local face_sub           = Kit.face(11, ctx.scale)

        local hdr_l = TextWidget:new{
            text    = _("35-DAY PAW MATRIX"),
            face    = face_hdr,
            bold    = bold_hdr,
            fgcolor = Kit.COLOR_MUTED,
        }
        local hdr_r = TextWidget:new{
            text    = T(_("%1d active"), data.active_days),
            face    = face_hdr,
            bold    = bold_hdr,
            fgcolor = Kit.COLOR_PRIMARY,
        }
        local hdr_h = math.max(hdr_l:getSize().h, hdr_r:getSize().h)
        local hdr = OverlapGroup:new{
            dimen = Geom:new{ w = mw, h = hdr_h },
            LeftContainer:new{ dimen = Geom:new{ w = mw, h = hdr_h }, hdr_l },
            RightContainer:new{ dimen = Geom:new{ w = mw, h = hdr_h }, hdr_r },
        }

        local probe = TextWidget:new{ text = "M", face = face_wd, bold = bold_wd }
        local wd_h = probe:getSize().h
        probe:free()
        probe = TextWidget:new{ text = "Less More", face = face_sub }
        local ftr_h = probe:getSize().h
        probe:free()
        local gap_v = math.max(sc(3), 2)

        local cell_gap = math.max(sc(3), 2)
        local cell_by_w = math.floor((mw - 6 * cell_gap) / 7)
        local cell_sz = cell_by_w
        if mh and mh > 0 then
            local avail_grid_h = mh - hdr_h - wd_h - ftr_h - sc(16)
            local cell_by_h = math.floor((avail_grid_h - 4 * cell_gap) / 5)
            cell_sz = math.min(cell_by_w, math.max(sc(10), cell_by_h))
        else
            cell_sz = math.min(cell_by_w, sc(20))
        end
        cell_sz = math.max(8, cell_sz)

        local tones = {
            [0] = Kit.CARD_BG,
            [1] = blendTone(0.25),
            [2] = blendTone(0.50),
            [3] = blendTone(0.76),
            [4] = Kit.COLOR_PRIMARY,
        }
        local border_empty = blendTone(0.25)

        local wd_names = { "M", "T", "W", "T", "F", "S", "S" }
        local wd_row = HorizontalGroup:new{ align = "center" }
        for c = 1, 7 do
            wd_row[#wd_row + 1] = CenterContainer:new{
                dimen = Geom:new{ w = cell_sz, h = wd_h },
                TextWidget:new{ text = wd_names[c], face = face_wd, bold = bold_wd, fgcolor = Kit.COLOR_MUTED },
            }
            if c < 7 then wd_row[#wd_row + 1] = HorizontalSpan:new{ width = cell_gap } end
        end

        local grid_vg = VerticalGroup:new{ align = "center", wd_row, VerticalSpan:new{ width = gap_v } }
        local rad = math.max(1, math.floor(cell_sz * 0.22))
        for wk = 0, 4 do
            local row = HorizontalGroup:new{ align = "center" }
            for d = 1, 7 do
                local cell = data.cells[wk * 7 + d]
                local bdr = cell.is_today and math.max(1, sc(2)) or (cell.lvl == 0 and 1 or 0)
                local inner_sz = math.max(2, cell_sz - 2 * bdr)
                local bcolor = cell.is_today and Kit.COLOR_PRIMARY or border_empty
                local bg = cell.is_future and Kit.CARD_BG or tones[cell.lvl]
                row[#row + 1] = FrameContainer:new{
                    bordersize = bdr,
                    color      = bcolor,
                    background = bg,
                    radius     = rad,
                    padding    = 0,
                    margin     = 0,
                    dimen      = Geom:new{ w = cell_sz, h = cell_sz },
                    require("ui/widget/widget"):new{ dimen = Geom:new{ w = inner_sz, h = inner_sz } },
                }
                if d < 7 then row[#row + 1] = HorizontalSpan:new{ width = cell_gap } end
            end
            grid_vg[#grid_vg + 1] = row
            if wk < 4 then grid_vg[#grid_vg + 1] = VerticalSpan:new{ width = cell_gap } end
        end

        local leg_sz = math.max(sc(8), 7)
        local leg = HorizontalGroup:new{
            align = "center",
            TextWidget:new{ text = _("Less") .. " ", face = face_sub, fgcolor = Kit.COLOR_MUTED },
        }
        for lv = 0, 4 do
            local b = lv == 0 and 1 or 0
            local inner_leg = math.max(2, leg_sz - 2 * b)
            leg[#leg + 1] = FrameContainer:new{
                bordersize = b,
                color      = border_empty,
                background = tones[lv],
                radius     = 1,
                padding    = 0, margin = 0,
                require("ui/widget/widget"):new{ dimen = Geom:new{ w = inner_leg, h = inner_leg } },
            }
            leg[#leg + 1] = HorizontalSpan:new{ width = math.max(2, sc(2)) }
        end
        leg[#leg + 1] = TextWidget:new{ text = " " .. _("More"), face = face_sub, fgcolor = Kit.COLOR_MUTED }

        local vg = VerticalGroup:new{
            align = "center",
            hdr,
            VerticalSpan:new{ width = sc(4) },
            grid_vg,
            VerticalSpan:new{ width = sc(5) },
            leg,
        }
        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = mh or vg:getSize().h },
            vg,
        }
    end,
}
