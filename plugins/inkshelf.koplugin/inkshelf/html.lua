--[[--
Pattern-based HTML helpers. Not a full parser (too heavy for an e-reader),
but enough for well-formed pages: decode entities, pull out elements by tag
and class, and clean chapter bodies into simple XHTML for EPUB.
]]

local Html = {}

local named = {
    amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = "\194\160",
    hellip = "…", mdash = "—", ndash = "–", lsquo = "‘", rsquo = "’", ldquo = "“", rdquo = "”",
    laquo = "«", raquo = "»", copy = "©", reg = "®", trade = "™", deg = "°", middot = "·",
    bull = "•", times = "×", eacute = "é", egrave = "è", aacute = "á", agrave = "à",
    iacute = "í", oacute = "ó", uacute = "ú", ntilde = "ñ", uuml = "ü", ouml = "ö", auml = "ä", szlig = "ß",
}

local function utf8char(cp)
    cp = tonumber(cp)
    if not cp or cp < 0 or cp > 0x10FFFF then return "" end
    if cp < 0x80 then return string.char(cp)
    elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
                       0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end
Html.utf8char = utf8char

function Html.decode(s)
    if not s then return nil end
    s = s:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", utf8char)
    s = s:gsub("&(%a+);", function(n) return named[n] or ("&" .. n .. ";") end)
    return s
end

function Html.escape(s)
    return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

--- Plain text from an HTML fragment (block tags become new lines).
function Html.text(s)
    if not s then return nil end
    s = s:gsub("<[sS][cC][rR][iI][pP][tT].-</[sS][cC][rR][iI][pP][tT]>", "")
    s = s:gsub("<[sS][tT][yY][lL][eE].-</[sS][tT][yY][lL][eE]>", "")
    s = s:gsub("<[bB][rR]%s*/?>", "\n")
    s = s:gsub("</[pP]>", "\n\n"):gsub("</[dD][iI][vV]>", "\n"):gsub("</[lL][iI]>", "\n")
    s = s:gsub("<[^>]*>", "")
    s = Html.decode(s)
    s = s:gsub("\194\160", " "):gsub("[ \t]+", " "):gsub(" *\n *", "\n"):gsub("\n\n\n+", "\n\n")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Value of an attribute inside an opening tag string.
function Html.attr(tag, name)
    local v = tag:match("[%s]" .. name .. '%s*=%s*"([^"]*)"')
        or tag:match("[%s]" .. name .. "%s*=%s*'([^']*)'")
        or tag:match("[%s]" .. name .. "%s*=%s*([^%s>]+)")
    return v and Html.decode(v)
end

local function has_class(tag, class)
    if not class then return true end
    local c = Html.attr(tag, "class")
    if not c then return false end
    for word in c:gmatch("%S+") do
        if word == class then return true end
    end
    return false
end

--- Finds the end of the element whose opening tag ends at `pos`
-- (balanced on same-name tags). Returns inner_end, close_end.
local function element_end(html, tag, pos)
    local depth = 1
    local i = pos
    local open_pat = "<" .. tag .. "[%s>/]"
    local close_pat = "</" .. tag .. "%s*>"
    while true do
        local os_, _ = html:find(open_pat, i)
        local cs, ce = html:find(close_pat, i)
        if not cs then return #html, #html end
        if os_ and os_ < cs then
            depth = depth + 1
            i = os_ + 1
        else
            depth = depth - 1
            if depth == 0 then return cs - 1, ce end
            i = ce + 1
        end
    end
end

--- Iterates elements `tag` (lowercase) having CSS class `class` (optional).
-- Yields: opening_tag_string, inner_html
function Html.each(html, tag, class)
    local i = 1
    return function()
        while true do
            local s = html:find("<" .. tag .. "[%s/>]", i)
            if not s then return nil end
            local e = html:find(">", s, true)
            if not e then return nil end
            local open = html:sub(s, e)
            if has_class(open, class) then
                local inner_end, close_end = element_end(html, tag, e + 1)
                i = close_end + 1
                return open, html:sub(e + 1, inner_end)
            end
            i = e + 1
        end
    end
end

function Html.first(html, tag, class)
    local open, inner = Html.each(html, tag, class)()
    return inner, open
end

---------------------------------------------------------------------------
-- Clean a chapter body into conservative XHTML
---------------------------------------------------------------------------
local keep = {
    p = true, br = true, hr = true, em = true, i = true, strong = true, b = true, u = true, s = true,
    strike = true, del = true, ins = true, sub = true, sup = true, small = true, big = true,
    h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, blockquote = true,
    ul = true, ol = true, li = true, table = true, thead = true, tbody = true, tr = true, td = true,
    th = true, div = true, pre = true, code = true, center = true, span = true,
}
local void = { br = true, hr = true }
local xml_ok = { amp = true, lt = true, gt = true, quot = true, apos = true }

function Html.clean(fragment)
    local s = fragment or ""
    -- drop whole elements that never belong in a book
    for _, t in ipairs{ "script", "style", "noscript", "iframe", "form", "button", "svg", "template" } do
        s = s:gsub("<" .. t .. "[%s>].-</" .. t .. "%s*>", "")
        s = s:gsub("<" .. t:upper() .. "[%s>].-</" .. t:upper() .. "%s*>", "")
    end
    s = s:gsub("<!%-%-.-%-%->", "")
    -- normalise entities to XML-safe ones
    s = s:gsub("&(%a%w*);", function(name)
        if xml_ok[name] then return "&" .. name .. ";" end
        if named[name] then return named[name] end
        return "&amp;" .. name .. ";"
    end)
    -- escape every remaining "&" that does not start an entity
    s = s:gsub("&([^;%s&<]*;?)", function(rest)
        if rest:match("^#%d+;$") or rest:match("^#[xX]%x+;$") or rest:match("^%a%w*;$") then
            return "&" .. rest
        end
        return "&amp;" .. rest
    end)
    -- rebuild tags without attributes; keep text-align centre as <center>-ish class
    s = s:gsub("<(/?)(%a%w*)([^>]*)>", function(slash, tag, rest)
        tag = tag:lower()
        if not keep[tag] then return "" end
        if void[tag] then return slash == "" and ("<" .. tag .. "/>") or "" end
        if slash == "/" then return "</" .. tag .. ">" end
        local style = rest:match('style%s*=%s*"([^"]*)"') or ""
        if style:find("text%-align:%s*center") then return "<" .. tag .. ' class="c">' end
        return "<" .. tag .. ">"
    end)
    -- stray < that is not a tag
    s = s:gsub("<([^/%a])", "&lt;%1")
    -- remove empty paragraphs
    s = s:gsub("<p>%s*</p>", ""):gsub("<p>\194\160</p>", "")
    return s
end

return Html
