--[[--
King of Shoujo (kingofshojo.com): romance, shojo & josei manhwa scanlations.
Uses standard MangaThemesia layout (`/manga/`, `#chapterlist`, `ts_reader.run`).
]]

local BASE = "https://kingofshojo.com"

local S = {
    id = "kingofshojo",
    name = "King of Shoujo",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Romance, shojo and josei manhwa on King of Shoujo.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["kingofshojo.com"] = 0.7 },
}

local function parse_cards(html, ctx)
    local H, U = ctx.html, ctx.util
    local items, seen = {}, {}
    for _, block in H.each(html, "div", "bsx") do
        local a_open = block:match("<a[^>]+href=[\"'][^\"']+[\"'][^>]*>")
        local href = a_open and H.attr(a_open, "href")
        if href and href:find("/manga/", 1, true) and not href:find("/feed", 1, true) then
            local id = href:match("/manga/([^/?#]+)")
            if id and not seen[id] then
                seen[id] = true
                local tt = H.first(block, "div", "tt")
                local title = tt and U.trim(H.text(tt) or "") or H.attr(a_open, "title") or id
                local img = block:match("<img[^>]+>")
                local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
                items[#items + 1] = {
                    id = id,
                    title = U.trim(title),
                    cover_url = cov and ctx.http.absolute(BASE, cov) or nil,
                    url = BASE .. "/manga/" .. id .. "/",
                }
            end
        end
    end
    local has_next = html:find("page%-numbers\">Next") ~= nil or html:find('class="r"') ~= nil or html:find("/page/%d+/%?") ~= nil
    return { items = items, has_next = has_next }
end

function S:popular(page, ctx)
    local u = string.format("%s/manga/?page=%d&order=popular", BASE, page)
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx) or nil, err
end

function S:latest(page, ctx)
    local u = string.format("%s/manga/?page=%d&order=update", BASE, page)
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx) or nil, err
end

function S:search(query, page, ctx)
    local u = string.format("%s/page/%d/?s=%s", BASE, page, ctx.http.urlencode(query))
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx) or nil, err
end

function S:details(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/manga/" .. series.id .. "/"), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local H, U = ctx.html, ctx.util
    local s = ctx.util.shallowCopy(series)
    local h1 = H.first(html, "h1", "entry-title") or html:match("<h1[^>]*>(.-)</h1>")
    if h1 then s.title = U.trim(H.text(h1) or s.title) end
    local thumb = H.first(html, "div", "thumb")
    if thumb then
        local img = thumb:match("<img[^>]+>")
        local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
        if cov then s.cover_url = ctx.http.absolute(BASE, cov) end
    end
    local desc = H.first(html, "div", "entry-content")
    if desc then s.description = U.trim(H.text(desc) or "") end
    local mgen = H.first(html, "span", "mgen")
    if mgen then
        local tags = {}
        for _, inner in H.each(mgen, "a") do
            local t = U.trim(H.text(inner) or "")
            if t ~= "" then tags[#tags + 1] = t end
        end
        if #tags > 0 then s.tags = tags end
    end
    local status = html:match("Status%s*<i>(.-)</i>") or html:match("Status%s*<span>(.-)</span>")
    if status then s.status = U.trim(H.text(status) or "") end
    local author = html:match("Author%s*<i>(.-)</i>") or html:match("Author%s*<span>(.-)</span>")
    if author and author ~= "-" then s.author = U.trim(H.text(author) or "") end
    return s
end

function S:chapters(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/manga/" .. series.id .. "/"), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local H, U = ctx.html, ctx.util
    local list_html = H.first(html, "div", "eplister") or html:match('<div[^>]*id="chapterlist"[^>]*>(.-)</div>%s*</div>') or html
    local out, seen = {}, {}
    for open, inner in H.each(list_html, "li") do
        local num_attr = H.attr(open, "data-num")
        local a_open = inner:match("<a[^>]+href=[\"'][^\"']+[\"'][^>]*>")
        local href = a_open and H.attr(a_open, "href")
        if href and not seen[href] then
            seen[href] = true
            local name_b = H.first(inner, "span", "chapternum")
            local date_b = H.first(inner, "span", "chapterdate")
            local title = name_b and U.trim(H.text(name_b) or "") or nil
            local n = tonumber(num_attr) or (title and tonumber(title:match("(%d+%.?%d*)")))
            out[#out + 1] = {
                id = href:gsub("^https?://[^/]+", ""),
                num = n,
                title = title,
                date = date_b and U.trim(H.text(date_b) or "") or nil,
                url = ctx.http.absolute(BASE, href),
            }
        end
    end
    for i = 1, math.floor(#out / 2) do out[i], out[#out - i + 1] = out[#out - i + 1], out[i] end
    for i, ch in ipairs(out) do ch.order = i end
    return out
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html", Referer = BASE .. "/" } })
    if not html then return nil, err end
    local pages = {}
    local ts_json = html:match("ts_reader%.run%((%b{})%)")
    if ts_json then
        local data = ctx.json.decode(ts_json)
        local srcs = data and data.sources
        if type(srcs) == "table" and srcs[1] and type(srcs[1].images) == "table" then
            for _, u in ipairs(srcs[1].images) do
                if type(u) == "string" and u ~= "" then
                    pages[#pages + 1] = { url = ctx.http.absolute(BASE, u), headers = { Referer = BASE .. "/" } }
                end
            end
        end
    end
    if #pages == 0 then
        local area = html:match('<div[^>]*id="readerarea"[^>]*>(.-)</div>') or html
        for tag in area:gmatch("<img[^>]+>") do
            local u = ctx.html.attr(tag, "data-src") or ctx.html.attr(tag, "src")
            if u and not u:find("readerarea") and u:match("^https?://") then
                pages[#pages + 1] = { url = u, headers = { Referer = BASE .. "/" } }
            end
        end
    end
    if #pages == 0 then return nil, "No chapter images found." end
    return pages
end

return S
