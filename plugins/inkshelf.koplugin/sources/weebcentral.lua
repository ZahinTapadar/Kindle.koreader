--[[--
WeebCentral (weebcentral.com): large fast manga, manhwa & manhua library.
Ported cleanly from weebcentral.koplugin for unified InkShelf browsing.
]]

local BASE = "https://weebcentral.com"
local COVER_FALLBACK = "https://temp.compsci88.com/cover/fallback/%s.jpg"

local S = {
    id = "weebcentral",
    name = "WeebCentral",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Fast, clean manga & manhwa catalog with full-chapter feeds.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["weebcentral.com"] = 0.5 },
    settings = {
        { key = "type", title = "Popular feed filter", default = "Any", options = { "Any", "Manga", "Manhwa", "Manhua" } },
    },
}

local function headers()
    return { Accept = "*/*", Referer = BASE .. "/" }
end

local function parse_cards(html, ctx)
    local items, seen = {}, {}
    local H = ctx.html
    local marker = '<article class="bg-base-300'
    local pos = 1
    while true do
        local s = html:find(marker, pos, true)
        if not s then break end
        local ns = html:find(marker, s + #marker, true)
        local card = ns and html:sub(s, ns - 1) or html:sub(s)
        pos = ns or (#html + 1)

        local sid, sslug = card:match('href="https://weebcentral%.com/series/([A-Z0-9]+)/([^"]+)"')
        if not sid then sid, sslug = card:match('href="/series/([A-Z0-9]+)/([^"]+)"') end
        if sid and not seen[sid] then
            seen[sid] = true
            local raw_alt = card:match('alt="([^"]+)"') or sslug
            local title = H.decode(raw_alt):gsub("%s+cover$", "")
            title = ctx.util.trim(title)
            local cover = card:match('<img[^>]+src="([^"]+)"')
            if cover then cover = ctx.http.absolute(BASE, H.decode(cover)) end
            items[#items + 1] = {
                id = sid,
                title = title,
                cover_url = cover or string.format(COVER_FALLBACK, sid),
                url = BASE .. "/series/" .. sid .. "/" .. sslug,
            }
        end
    end
    return { items = items, has_next = false }
end

function S:popular(page, ctx)
    if page > 1 then return { items = {}, has_next = false } end
    local params = {
        { "sort", "Popularity" }, { "order", "Descending" }, { "display_mode", "Full Display" },
    }
    if ctx.settings.type and ctx.settings.type ~= "Any" then
        params[#params + 1] = { "included_type", ctx.settings.type }
    end
    local html, err = ctx.http.get(BASE .. "/search/data?" .. ctx.http.query(params), { headers = headers() })
    if not html then return nil, err end
    return parse_cards(html, ctx)
end

function S:latest(page, ctx)
    if page > 1 then return { items = {}, has_next = false } end
    local html, err = ctx.http.get(BASE .. "/search/data?" .. ctx.http.query{
        { "sort", "Latest Updates" }, { "order", "Descending" }, { "display_mode", "Full Display" },
    }, { headers = headers() })
    if not html then return nil, err end
    return parse_cards(html, ctx)
end

function S:search(query, page, ctx)
    if page > 1 then return { items = {}, has_next = false } end
    local html, err = ctx.http.get(BASE .. "/search/data?" .. ctx.http.query{
        { "text", query }, { "sort", "Popularity" }, { "order", "Descending" }, { "display_mode", "Full Display" },
    }, { headers = headers() })
    if not html then return nil, err end
    return parse_cards(html, ctx)
end

function S:details(series, ctx)
    local url = series.url or (BASE .. "/series/" .. series.id)
    local html, err = ctx.http.get(url, { headers = headers() })
    if not html then return nil, err end
    local H = ctx.html
    local s = ctx.util.shallowCopy(series)
    local h1 = html:match("<h1[^>]*>(.-)</h1>")
    if h1 then s.title = H.text(h1) end
    local og = html:match('<meta[^>]+property="og:image"[^>]+content="([^"]+)"')
    if og and og ~= "" then s.cover_url = H.decode(og) end
    local status_b = html:match("<strong>Status:%s*</strong>(.-)</li>")
    if status_b then s.status = H.text(status_b) end
    local author_b = html:match("<strong>Author%(s%):%s*</strong>(.-)</li>")
    if author_b then s.author = H.text(author_b) end
    local tags_b = html:match("<strong>Tags%(s%):%s*</strong>(.-)</li>")
    if tags_b then
        local tags = {}
        for _, inner in H.each(tags_b, "a") do
            local t = ctx.util.trim(H.text(inner) or "")
            if t ~= "" then tags[#tags + 1] = t end
        end
        if #tags > 0 then s.tags = tags end
    end
    local desc_b = html:match("<strong>Description:?%s*</strong>(.-)</li>")
    if desc_b then s.description = H.text(desc_b) end
    return s
end

function S:chapters(series, ctx)
    local html, err = ctx.http.get(BASE .. "/series/" .. series.id .. "/full-chapter-list", { headers = headers() })
    if not html then return nil, err end
    local H = ctx.html
    local raw, seen = {}, {}
    for url_part, inner in html:gmatch('<a[^>]*href="([^"]*/chapters/[A-Z0-9]+)"[^>]*>(.-)</a>') do
        local cid = url_part:match("/chapters/([A-Z0-9]+)$")
        if cid and not seen[cid] then
            seen[cid] = true
            local label = inner:match('<span class="">([^<]+)</span>')
            if not label then
                for sp in inner:gmatch("<span[^>]*>([^<]+)</span>") do
                    local cl = ctx.util.trim(H.text(sp) or "")
                    if cl ~= "" and cl ~= "Last Read" then label = cl break end
                end
            end
            label = label and ctx.util.trim(H.text(label) or "") or ("Chapter " .. tostring(#raw + 1))
            raw[#raw + 1] = {
                id = cid,
                num = tonumber(label:match("(%d+%.?%d*)")),
                title = label,
                url = ctx.http.absolute(BASE, url_part),
            }
        end
    end
    local ordered = {}
    for i = #raw, 1, -1 do
        local ch = raw[i]
        ch.order = #ordered + 1
        ordered[#ordered + 1] = ch
    end
    return ordered
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(
        BASE .. "/chapters/" .. chapter.id .. "/images?is_prev=False&current_page=1&reading_style=long_strip",
        { headers = headers() })
    if not html then return nil, err end
    local pages = {}
    for src in html:gmatch('<img[^>]+src="(https://[^"]+)"') do
        if not src:find("broken_image", 1, true) then
            pages[#pages + 1] = { url = ctx.html.decode(src), headers = { Referer = BASE .. "/" } }
        end
    end
    if #pages == 0 then return nil, "No chapter images found." end
    return pages
end

return S
