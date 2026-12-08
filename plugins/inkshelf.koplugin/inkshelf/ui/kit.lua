--[[--
Building blocks for InkShelf's screens, made from KOReader's own widgets:
text, pills, chips, progress bars, covers (real or typographic), stat
cards, section headers, tab bar, segmented control and tap targets.

Tap targets: `Kit.hit(hits, widget, tap, hold)` wraps a widget; when it is
painted it records its rectangle in the `hits` list, and the screen
dispatches taps and holds to the topmost rectangle under the finger. This
keeps gesture handling in one place and costs nothing between paints.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Covers = require("inkshelf/covers")
local Theme = require("inkshelf/ui/theme")
local Util = require("inkshelf/util")

local S = Theme.s
local Kit = { icon_dir = nil }

---------------------------------------------------------------------------
-- layout primitives
---------------------------------------------------------------------------
function Kit.vspace(h) return VerticalSpan:new{ width = S(h) } end
function Kit.hspace(w) return HorizontalSpan:new{ width = S(w) } end
function Kit.vspace_px(h) return VerticalSpan:new{ width = h } end
function Kit.hspace_px(w) return HorizontalSpan:new{ width = w } end

function Kit.rule(w, color, thick)
    return LineWidget:new{ dimen = Geom:new{ w = w, h = thick or 1 }, background = color or Theme.line }
end

function Kit.left(w, h, child) return LeftContainer:new{ dimen = Geom:new{ w = w, h = h }, child } end
function Kit.center(w, h, child) return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, child } end

--- Puts `left` and `right` at the two ends of a row of width w.
function Kit.spread(w, left, right, align)
    local lw, rw = left:getSize().w, right and right:getSize().w or 0
    local row = HorizontalGroup:new{ align = align or "center", left }
    row[#row + 1] = HorizontalSpan:new{ width = math.max(0, w - lw - rw) }
    if right then row[#row + 1] = right end
    return row
end

---------------------------------------------------------------------------
-- tap targets
---------------------------------------------------------------------------
local Hit = WidgetContainer:extend{ hits = nil, tap = nil, hold = nil }
function Hit:getSize() return self[1]:getSize() end
function Hit:paintTo(bb, x, y)
    local s = self[1]:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    if self.hits then self.hits[#self.hits + 1] = self end
    self[1]:paintTo(bb, x, y)
end
Kit.Hit = Hit

function Kit.hit(hits, widget, tap, hold)
    return Hit:new{ hits = hits, tap = tap, hold = hold, widget }
end

---------------------------------------------------------------------------
-- text
---------------------------------------------------------------------------
function Kit.text(str, role, size, color, max_width)
    return TextWidget:new{
        text = str or "", face = Theme.face(role or "sans", size or 15),
        fgcolor = color or Theme.ink, max_width = max_width, padding = 0,
    }
end

local THIN = "\226\128\137" -- U+2009 thin space, used as letter spacing
--- Tracked small capitals, for labels like "CONTINUE READING".
function Kit.caps(str, size, color, max_width)
    local up = tostring(str):upper()
    local spaced = up:gsub("([%z\1-\127\194-\244][\128-\191]*)", "%1" .. THIN):gsub(THIN .. "$", "")
    return Kit.text(spaced, "sans_bold", size or 11, color or Theme.muted, max_width)
end

--- Wrapped text clamped to max_lines (with an ellipsis).
function Kit.para(str, role, size, width, color, max_lines, bg, align)
    local opts = {
        text = str or "", face = Theme.face(role or "sans", size or 15), width = width,
        fgcolor = color or Theme.ink, bgcolor = bg or Theme.paper, alignment = align or "left",
        line_height = 0.2,
    }
    local tb = TextBoxWidget:new(opts)
    if max_lines and tb.lines_per_page == nil then
        local line_h = math.floor((1 + opts.line_height) * opts.face.size + 0.5)
        if tb:getSize().h > line_h * max_lines + 2 then
            tb:free()
            opts.height = line_h * max_lines
            opts.height_adjust = true
            opts.height_overflow_show_ellipsis = true
            tb = TextBoxWidget:new(opts)
        end
    end
    return tb
end

---------------------------------------------------------------------------
-- icons
---------------------------------------------------------------------------
function Kit.icon(name, size)
    local px = S(size or 24)
    return IconWidget:new{ file = Kit.icon_dir .. "/" .. name .. ".svg", width = px, height = px, alpha = true }
end

--- A square tap target with a centered icon.
function Kit.iconButton(hits, name, tap, size, box)
    local b = S(box or 44)
    return Kit.hit(hits, Kit.center(b, b, Kit.icon(name, size or 24)), tap)
end

---------------------------------------------------------------------------
-- small custom paint widgets
---------------------------------------------------------------------------
Kit.use_wavy = true

--- Rounded or wavy progress bar.
local Bar = Widget:extend{ width = 100, height = 6, ratio = 0, track = nil, fill = nil, wavy = false }
function Bar:getSize()
    local h = self.wavy and math.max(self.height, S(10)) or self.height
    return Geom:new{ w = self.width, h = h }
end
function Bar:paintTo(bb, x, y)
    local r_ratio = math.max(0, math.min(1, self.ratio or 0))
    local fw = math.floor(self.width * r_ratio + 0.5)
    local fill = self.fill or Theme.ink
    local track = self.track or Theme.line
    if not self.wavy then
        local r = math.floor(self.height / 2)
        bb:paintRoundedRect(x, y, self.width, self.height, track, r)
        if fw > 0 then bb:paintRoundedRect(x, y, math.max(fw, self.height), self.height, fill, r) end
        return
    end
    local box_h = math.max(self.height, S(10))
    local cy = y + math.floor(box_h / 2)
    local th = math.max(2, math.floor(S(2)))
    local amp = math.max(2, math.floor(box_h * 0.34))
    local period = math.max(8, S(14))
    local two_pi_over_p = (2 * math.pi) / period
    local track_h = math.max(2, S(2))
    local track_x = math.max(0, fw - S(2))
    if track_x < self.width then
        bb:paintRoundedRect(x + track_x, cy - math.floor(track_h / 2), self.width - track_x, track_h, track,
            math.floor(track_h / 2))
    end
    if fw <= 0 then return end
    local dot_r = math.max(1, math.floor(th * 0.7))
    for dx = 0, fw do
        local wy = cy + math.floor(math.sin(dx * two_pi_over_p) * amp + 0.5)
        bb:paintCircle(x + dx, wy, dot_r, fill)
    end
    if fw >= S(8) then
        local end_y = cy + math.floor(math.sin(fw * two_pi_over_p) * amp + 0.5)
        bb:paintCircle(x + fw, end_y, dot_r + 1, fill)
    end
end
function Kit.bar(w, h, ratio, track, wavy)
    local use_wavy = wavy
    if use_wavy == nil then use_wavy = Kit.use_wavy end
    return Bar:new{ width = w, height = S(h or 6), ratio = ratio, track = track, wavy = use_wavy == true }
end

--- Filled circle (unread dot, monograms).
local Dot = Widget:extend{ size = 8, color = nil }
function Dot:getSize() return Geom:new{ w = self.size, h = self.size } end
function Dot:paintTo(bb, x, y)
    local r = math.floor(self.size / 2)
    bb:paintCircle(x + r, y + r, r, self.color or Theme.ink)
end
function Kit.dot(size, color) return Dot:new{ size = S(size or 8), color = color } end

--- Rounds the corners of whatever was painted under it, by painting the
-- background colour outside the arc, then draws a hairline outline.
local CornerMask = Widget:extend{ width = 0, height = 0, r = 8, bg = nil, outline = nil }
function CornerMask:getSize() return Geom:new{ w = self.width, h = self.height } end
function CornerMask:paintTo(bb, x, y)
    local w, h, r = self.width, self.height, self.r
    local bg = self.bg or Theme.paper
    for dy = 0, r - 1 do
        local yy = r - dy - 0.5
        local inside = math.sqrt(math.max(0, r * r - yy * yy))
        local cut = math.floor(r - inside + 0.5)
        if cut > 0 then
            bb:paintRect(x, y + dy, cut, 1, bg)
            bb:paintRect(x + w - cut, y + dy, cut, 1, bg)
            bb:paintRect(x, y + h - 1 - dy, cut, 1, bg)
            bb:paintRect(x + w - cut, y + h - 1 - dy, cut, 1, bg)
        end
    end
    if self.outline then bb:paintBorder(x, y, w, h, 1, self.outline, r) end
end

---------------------------------------------------------------------------
-- pills, chips, badges
---------------------------------------------------------------------------
--- Rounded button. style: "primary" (black), "outline", "soft" (gray fill).
function Kit.pill(label, opts)
    opts = opts or {}
    local style = opts.style or "outline"
    local h = S(opts.h or 40)
    local fg = style == "primary" and Theme.paper or Theme.ink
    local row = HorizontalGroup:new{ align = "center" }
    if opts.icon then
        row[#row + 1] = Kit.icon(opts.icon, opts.icon_size or 18)
        if label and label ~= "" then row[#row + 1] = Kit.hspace(8) end
    end
    if label and label ~= "" then
        local max_tw = (opts.w_px or (opts.w and S(opts.w)))
        row[#row + 1] = Kit.text(label, opts.role or "sans_bold", opts.size or 15, fg,
            max_tw and (max_tw - S(28) - (opts.icon and S(26) or 0)) or nil)
    end
    local inner_w = opts.w_px or (opts.w and S(opts.w)) or (row:getSize().w + S(opts.pad or 18) * 2)
    local bw = style == "outline" and S(1.5) or 0
    return FrameContainer:new{
        bordersize = bw, color = Theme.ink, radius = math.floor(h / 2),
        background = style == "primary" and Theme.ink or (style == "soft" and Theme.tint or Theme.paper),
        padding = 0, margin = 0,
        Kit.center(inner_w - 2 * bw, h - 2 * bw, row),
    }
end

function Kit.chip(label, bg)
    return FrameContainer:new{
        bordersize = 1, color = Theme.line, radius = S(10), background = bg or Theme.paper,
        padding = 0, padding_left = S(9), padding_right = S(9), padding_top = S(2), padding_bottom = S(3),
        Kit.text(label, "sans", 12, Theme.ink2),
    }
end

--- Small solid label drawn on top of covers ("12", "NEW", "READ").
function Kit.badge(label, style)
    local dark = style ~= "light"
    return FrameContainer:new{
        bordersize = dark and 0 or 1, color = Theme.ink, radius = S(9),
        background = dark and Theme.ink or Theme.paper,
        padding = 0, padding_left = S(7), padding_right = S(7), padding_top = S(1), padding_bottom = S(2),
        Kit.text(label, "sans_bold", 12, dark and Theme.paper or Theme.ink),
    }
end

---------------------------------------------------------------------------
-- covers
---------------------------------------------------------------------------
local STYLES = { "ink", "paper", "frame", "ink", "initial" }

--- Typographic cover for series without artwork (or before it downloads).
function Kit.placeholder(title, author, w, h)
    title = title or "?"
    local style = STYLES[(tonumber(Util.hash(title), 16) % #STYLES) + 1]
    local dark = style == "ink"
    local bg = dark and Theme.ink or (style == "paper" and Theme.tint or Theme.paper)
    local fg = dark and Theme.paper or Theme.ink
    if w < S(80) then
        -- thumbnail: just the initial, big and centered
        local inked = (tonumber(Util.hash(title), 16) % 2) == 0
        return FrameContainer:new{ width = w, height = h, bordersize = 0, padding = 0,
            background = inked and Theme.ink or Theme.tint,
            Kit.center(w, h, Kit.text(Util.firstChar(title), "display", math.floor(w * 0.45),
                inked and Theme.paper or Theme.ink)) }
    end
    local pad = math.max(S(8), math.floor(w * 0.09))
    local tw = w - 2 * pad
    local size = w >= S(140) and 17 or (w >= S(100) and 14 or 11)
    local col = VerticalGroup:new{ align = "left" }
    if style == "initial" then
        col[#col + 1] = Kit.text(Util.firstChar(title), "display",
            math.floor(size * 2.6), Theme.line)
    end
    col[#col + 1] = Kit.rule(math.floor(tw * 0.3), fg, S(2))
    col[#col + 1] = Kit.vspace(6)
    col[#col + 1] = Kit.para(title, "display", size, tw, fg, 4, bg)
    if author and author ~= "" and h > S(120) then
        col[#col + 1] = Kit.vspace(4)
        col[#col + 1] = Kit.para(author, "serif_italic", math.max(9, size - 5), tw, dark and Theme.line or Theme.muted, 1, bg)
    end
    local frame = FrameContainer:new{
        width = w, height = h, bordersize = 0, background = bg, padding = 0,
        padding_left = pad, padding_top = style == "initial" and math.floor(pad / 2) or math.floor(h * 0.16),
        col,
    }
    if style == "frame" then
        return OverlapGroup:new{ dimen = Geom:new{ w = w, h = h }, frame,
            FrameContainer:new{ width = w - 2 * S(5), height = h - 2 * S(5), bordersize = 1, color = Theme.ink,
                padding = 0, overlap_offset = { S(5), S(5) }, Kit.vspace_px(0) } }
    end
    return frame
end

--- Cover with rounded corners, optional subtle drop-shadow and badges.
-- o = { key, title, author, w, h, bg, badge, badge_style, corner (top-right label), bottom_bar (0..1), dim, shadow }
function Kit.cover(o)
    local off = o.shadow and S(3) or 0
    local w, h = o.w - off, o.h - off
    local file = Covers.file(o.key)
    local base
    if file then
        local img = ImageWidget:new{
            file = file, width = w, height = h, scale_factor = 0, crop_to_fit = true,
            file_do_cache = false, image_disposable = true, dim = o.dim,
        }
        -- Probe render safely so a corrupt image or tight LRU cache never crashes the whole view.
        local ok = pcall(img.getSize, img)
        if ok then
            base = img
        else
            pcall(img.free, img)
            file = nil
        end
    end
    if not base then
        base = Kit.placeholder(o.title, o.author, w, h)
    end
    local group = OverlapGroup:new{ dimen = Geom:new{ w = w, h = h }, base,
        CornerMask:new{ width = w, height = h, r = S(o.radius or 8), bg = o.bg,
            outline = file and Theme.muted or (o.outline ~= false and Theme.line) } }
    if o.badge then
        local b = Kit.badge(o.badge, o.badge_style)
        b.overlap_offset = { S(6), S(6) }
        group[#group + 1] = b
    end
    if o.corner then
        local c = Kit.badge(o.corner, "light")
        c.overlap_offset = { w - c:getSize().w - S(6), S(6) }
        group[#group + 1] = c
    end
    if o.bottom_bar and o.bottom_bar > 0 then
        local bw = w - S(12)
        local track = FrameContainer:new{
            bordersize = 0, padding = 0, margin = 0, radius = S(3), background = Theme.paper,
            Kit.center(bw, S(6), Bar:new{ width = bw - S(2), height = S(4), ratio = o.bottom_bar, track = Theme.line, fill = Theme.ink, wavy = false }),
        }
        track.overlap_offset = { S(6), h - S(11) }
        group[#group + 1] = track
    end
    if not o.shadow then return group end
    local shadow = FrameContainer:new{
        width = w, height = h, bordersize = 0, padding = 0, margin = 0,
        radius = S(o.radius or 8), background = Theme.line, overlap_offset = { off, off },
        Kit.vspace_px(0),
    }
    group.overlap_offset = { 0, 0 }
    return OverlapGroup:new{ dimen = Geom:new{ w = o.w, h = o.h }, shadow, group }
end

---------------------------------------------------------------------------
-- composite pieces
---------------------------------------------------------------------------
--- "CONTINUE READING ············ See all ›"
function Kit.section(hits, w, label, action, tap)
    local left = Kit.caps(label, 11, Theme.muted)
    local right
    if action then
        right = Kit.hit(hits, Kit.center(Kit.text(action, "sans_bold", 13, Theme.ink):getSize().w + S(12), S(24),
            Kit.text(action, "sans_bold", 13, Theme.ink)), tap)
    end
    return Kit.spread(w, left, right)
end

--- Stat card: big number over a small caps label.
function Kit.stat(w, number, label, sub)
    local col = VerticalGroup:new{ align = "left",
        Kit.text(tostring(number), "display", 26, Theme.ink),
        Kit.caps(label, 10, Theme.muted, w - S(24)),
    }
    if sub then col[#col + 1] = Kit.text(sub, "sans", 11, Theme.muted, w - S(24)) end
    return Kit.card(w, col, { pad = 12, pad_top = 8, pad_bottom = 10 })
end

--- Rounded card of exactly width w (FrameContainer alone sizes to its
-- content). o = { pad, pad_top, pad_bottom, bg, border, border_color, radius, shadow }
function Kit.card(w, child, o)
    o = o or {}
    local off = o.shadow and S(3) or 0
    local pad = S(o.pad or 14)
    local bw = o.border == false and 0 or (o.border_w or 1)
    local pt, pb = o.pad_top and S(o.pad_top) or pad, o.pad_bottom and S(o.pad_bottom) or pad
    local card_w = w - off
    local inner = card_w - 2 * pad - 2 * bw
    local frame = FrameContainer:new{
        bordersize = bw, color = o.border_color or Theme.line, radius = S(o.radius or Theme.radius),
        background = o.bg or Theme.paper, margin = 0,
        padding = pad, padding_top = pt, padding_bottom = pb,
        Kit.left(inner, child:getSize().h, child),
    }
    if not o.shadow then return frame end
    local fh = frame:getSize().h
    local shadow = FrameContainer:new{
        width = card_w, height = fh, bordersize = 0, padding = 0, margin = 0,
        radius = S(o.radius or Theme.radius), background = Theme.line, overlap_offset = { off, off },
        Kit.vspace_px(0),
    }
    return OverlapGroup:new{ dimen = Geom:new{ w = w, h = fh + off }, shadow, frame }
end

--- Quick action button tile for Bookshelf-style Home shortcut strip.
function Kit.quickAction(w, icon, label)
    local inner = VerticalGroup:new{ align = "center",
        Kit.icon(icon, 20),
        Kit.vspace(4),
        Kit.text(label, "sans_bold", 11, Theme.ink, w - S(8)),
    }
    return FrameContainer:new{
        bordersize = 1, color = Theme.line, radius = S(12), background = Theme.paper,
        padding = 0, margin = 0,
        Kit.center(w - 2, S(54), inner),
    }
end

--- Filter chip (All / Manga / Novels). Active chips are filled.
function Kit.filterChip(label, active, count)
    local h = S(32)
    local row = HorizontalGroup:new{ align = "center",
        Kit.text(label, active and "sans_bold" or "sans", 13, active and Theme.paper or Theme.ink) }
    if count then
        row[#row + 1] = Kit.hspace(5)
        row[#row + 1] = Kit.text(tostring(count), "sans", 11, active and Theme.line or Theme.muted)
    end
    local w = row:getSize().w + 2 * S(13)
    return FrameContainer:new{
        bordersize = active and 0 or 1, color = Theme.line, radius = math.floor(h / 2), padding = 0, margin = 0,
        background = active and Theme.ink or Theme.paper,
        Kit.center(w - (active and 0 or 2), h - (active and 0 or 2), row),
    }
end

--- Round black button with a white icon (the play button on cards).
function Kit.circleButton(icon, size)
    local px = S(size or 44)
    return OverlapGroup:new{ dimen = Geom:new{ w = px, h = px },
        Kit.dot(size or 44, Theme.ink),
        Kit.center(px, px, Kit.icon(icon, math.floor((size or 44) * 0.42))),
    }
end

--- Insight tile: icon, big number, label.
function Kit.tile(w, icon, number, label)
    local inner = w - 2 * S(12) - 2 - S(3)
    return Kit.card(w, VerticalGroup:new{ align = "left",
        Kit.icon(icon, 20),
        Kit.vspace(6),
        Kit.text(tostring(number), "display", 24, Theme.ink, inner),
        Kit.text(label, "sans", 12, Theme.muted, inner),
    }, { pad = 12, pad_top = 12, pad_bottom = 10, shadow = true })
end

--- One square of the reading heatmap. level 0..4; today gets a ring.
local Cell = Widget:extend{ size = 16, level = 0, today = false, empty = false }
local LEVELS = { 0xEE, 0xBB, 0x88, 0x44, 0x00 }
function Cell:getSize() return Geom:new{ w = self.size, h = self.size } end
function Cell:paintTo(bb, x, y)
    if self.empty then return end
    local r = math.floor(self.size / 4)
    bb:paintRoundedRect(x, y, self.size, self.size, Blitbuffer.Color8(LEVELS[self.level + 1]), r)
    if self.today then bb:paintBorder(x - 2, y - 2, self.size + 4, self.size + 4, 2, Theme.ink, r + 2) end
end
function Kit.cell(size, level, today, empty)
    return Cell:new{ size = S(size), level = level or 0, today = today, empty = empty }
end

--- Bottom navigation.
function Kit.tabbar(hits, w, tabs, active)
    local h = S(66)
    local cw = math.floor(w / #tabs)
    local row = HorizontalGroup:new{ align = "top" }
    for i, t in ipairs(tabs) do
        local on = t.id == active
        local cell = VerticalGroup:new{ align = "center",
            Kit.vspace(10),
            Kit.icon(on and (t.icon .. ".active") or t.icon, 24),
            Kit.vspace(3),
            Kit.text(t.label, on and "sans_bold" or "sans", 11, on and Theme.ink or Theme.muted),
        }
        local width = i == #tabs and (w - cw * (#tabs - 1)) or cw
        row[#row + 1] = Kit.hit(hits, Kit.center(width, h, cell), t.tap)
    end
    return VerticalGroup:new{ align = "left", Kit.rule(w, Theme.line), row }
end

--- Two- or three-way switch. items = { {label=, count=, tap=}... }
function Kit.segmented(hits, w, items, active)
    local h = S(40)
    local inner = w - 2 * S(1.5)
    local sw = math.floor((inner - S(8)) / #items)
    local row = HorizontalGroup:new{ align = "center" }
    for i, it in ipairs(items) do
        local on = i == active
        local label = HorizontalGroup:new{ align = "center",
            Kit.text(it.label, "sans_bold", 15, on and Theme.paper or Theme.ink) }
        if it.count then
            label[#label + 1] = Kit.hspace(8)
            label[#label + 1] = Kit.text(tostring(it.count), "sans", 13, on and Theme.line or Theme.muted)
        end
        local seg = FrameContainer:new{
            bordersize = 0, radius = math.floor((h - S(8)) / 2), padding = 0,
            background = on and Theme.ink or Theme.paper,
            Kit.center(sw, h - S(8), label),
        }
        row[#row + 1] = Kit.hit(hits, seg, it.tap)
    end
    return FrameContainer:new{
        bordersize = S(1.5), color = Theme.ink, radius = math.floor(h / 2), padding = 0,
        padding_left = S(4), padding_right = S(4), background = Theme.paper,
        Kit.center(inner - S(8), h - 2 * S(1.5), row),
    }
end

--- "‹  ● ○ ○  ›" page indicator.
function Kit.pager(hits, w, page, pages, prev, next, more_label)
    local h = S(30)
    if pages <= 1 and not more_label then return VerticalSpan:new{ width = h } end
    local dots = HorizontalGroup:new{ align = "center" }
    if pages > 1 and pages <= 9 then
        for i = 1, pages do
            if i > 1 then dots[#dots + 1] = Kit.hspace(7) end
            dots[#dots + 1] = i == page and Kit.dot(8) or Kit.dot(6, Theme.line)
        end
    elseif pages > 9 then
        dots[#dots + 1] = Kit.text(page .. " / " .. pages, "sans_bold", 13, Theme.ink)
    end
    if more_label then
        if #dots > 0 then dots[#dots + 1] = Kit.hspace(10) end
        dots[#dots + 1] = Kit.text(more_label, "sans_bold", 12, Theme.ink)
    end
    local row = HorizontalGroup:new{ align = "center",
        Kit.hit(hits, Kit.center(S(56), h, Kit.icon("back", 18)), prev),
        Kit.center(w - 2 * S(56), h, dots),
        Kit.hit(hits, Kit.center(S(56), h, Kit.icon("forward", 18)), next),
    }
    return row
end

return Kit
