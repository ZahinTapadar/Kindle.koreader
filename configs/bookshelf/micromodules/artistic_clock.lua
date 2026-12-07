--[[--
Custom Bookshelf micro-module: Editorial Clock & Greeting.
Features handwritten Caveat greeting/date paired with crisp Inter-ExtraBold time
and a subtle ornamental divider. Supports 12h/24h format and minute tick updates.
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
    if h >= 5 and h < 12 then return _("Morning Chapter")
    elseif h >= 12 and h < 17 then return _("Afternoon Pages")
    elseif h >= 17 and h < 22 then return _("Evening Reading")
    else return _("Midnight Quiet") end
end

local function loadFace(face_name, size, fallback_opts)
    local Font  = require("ui/font")
    local Fonts = require("lib/bookshelf_fonts")
    local ok, f = pcall(Font.getFace, Font, face_name, size)
    if ok and f then return f, false end
    return Fonts:getFace("cfont", size, fallback_opts)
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
        title = _("Editorial Clock"),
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
    title = _("Editorial Clock"),
    summary = _("Artistic timepiece & reading greeting. Works offline."),
    category = "time",
    min_w = 2,
    wants_minute_tick = true,
    show_settings = showSettings,

    render = function(ctx)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local Geom            = require("ui/geometry")
        local HorizontalGroup = require("ui/widget/horizontalgroup")
        local HorizontalSpan  = require("ui/widget/horizontalspan")
        local Kit             = require("lib/bookshelf_module_kit")
        local LineWidget      = require("ui/widget/linewidget")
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
        local face_date, bold_d   = loadFace("Caveat-Regular.ttf", sc(18), { italic = true })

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

        local rule_w = math.max(12, math.floor((mw - sc(22)) / 2))
        local rule_line = function()
            return LineWidget:new{
                dimen      = Geom:new{ w = rule_w, h = math.max(1, sc(1)) },
                background = Kit.COLOR_MUTED,
            }
        end
        local diamond = TextWidget:new{
            text    = "◆",
            face    = Kit.face(10, ctx.scale),
            fgcolor = Kit.COLOR_MUTED,
        }
        local ornament_row = HorizontalGroup:new{
            align = "center",
            rule_line(),
            HorizontalSpan:new{ width = sc(6) },
            diamond,
            HorizontalSpan:new{ width = sc(6) },
            rule_line(),
        }

        local date_str = LocalDate.format(now)
        local date_w = TextWidget:new{
            text      = date_str,
            face      = face_date,
            bold      = bold_d,
            fgcolor   = Kit.COLOR_PRIMARY,
            max_width = mw,
        }

        return CenterContainer:new{
            dimen = Geom:new{ w = mw, h = ctx.height or sc(120) },
            VerticalGroup:new{
                align = "center",
                greet_w,
                VerticalSpan:new{ width = sc(2) },
                time_w,
                VerticalSpan:new{ width = sc(4) },
                ornament_row,
                VerticalSpan:new{ width = sc(4) },
                date_w,
            },
        }
    end,
}
