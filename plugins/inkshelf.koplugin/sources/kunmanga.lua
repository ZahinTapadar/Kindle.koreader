--[[--
Kun Manga (www.kunmanga.online): manga, manhwa & manhua library.
Uses WordPress Madara theme (`/manga/` cards + inline/ajax chapters).
]]

local BASE = "https://www.kunmanga.online"
local SUB = "manga"

local S = {
    id = "kunmanga",
    name = "Kun Manga",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Manga, manhwa and manhua catalog on KunManga.online.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["www.kunmanga.online"] = 0.7 },
}

local function parse_cards(html, ctx, is_search)
    local H, U = ctx.html, ctx.util
    local cls = is_search and "c-tabs-item__content" or "page-item-detail"
    local items, seen = {}, {}
    for _, block in H.each(html, "div", cls) do
        local tb = H.first(block, "div", "post-title")
        local a_open, a_inner
        if tb then
            for open, inner in H.each(tb, "a") do a_open, a_inner = open, inner break end
        end
        if not a_open then
            for open, inner in H.each(block, "a") do
                local hr = H.attr(open, "href") or ""
                if hr:find("/" .. SUB .. "/", 1, true) then a_open, a_inner = open, inner end
            end
        end
        local href = a_open and H.attr(a_open, "href")
        local id = href and href:match("/" .. SUB .. "/([^/?#]+)")
        if id and id ~= "feed" and not seen[id] then
            seen[id] = true
            local title = U.trim(H.text(a_inner) or H.attr(a_open, "title") or id)
            local img = block:match("<img[^>]+>")
            local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
            items[#items + 1] = {
                id = id,
                title = title,
                cover_url = cov and ctx.http.absolute(BASE, cov) or nil,
                url = BASE .. "/" .. SUB .. "/" .. id,
            }
        end
    end
    local has_next = html:find("nav%-previous") ~= nil or html:find("nextpostslink") ~= nil or html:find("/page/%d+") ~= nil
    return { items = items, has_next = has_next }
end

function S:popular(page, ctx)
    local p = page > 1 and ("/page/" .. page) or ""
    local u = string.format("%s/%s%s?m_orderby=views", BASE, SUB, p)
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, false) or nil, err
end

function S:latest(page, ctx)
    local p = page > 1 and ("/page/" .. page) or ""
    local u = string.format("%s/%s%s?m_orderby=latest", BASE, SUB, p)
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, false) or nil, err
end

function S:search(query, page, ctx)
    local p = page > 1 and ("/page/" .. page) or ""
    local u = string.format("%s%s?s=%s&post_type=wp-manga", BASE, p, ctx.http.urlencode(query))
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, true) or nil, err
end

function S:details(series, ctx)
    local url = (series.url or (BASE .. "/" .. SUB .. "/" .. series.id)):gsub("/+$", "")
    local html, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local H, U = ctx.html, ctx.util
    local s = ctx.util.shallowCopy(series)
    local pt = H.first(html, "div", "post-title")
    if pt then
        local h1 = pt:match("<h1[^>]*>(.-)</h1>")
        if h1 then s.title = U.trim(H.text(h1) or s.title) end
    end
    local img_wrap = H.first(html, "div", "summary_image")
    if img_wrap then
        local img = img_wrap:match("<img[^>]+>")
        local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
        if cov then s.cover_url = ctx.http.absolute(BASE, cov) end
    end
    local desc = H.first(html, "div", "description-summary") or H.first(html, "div", "summary__content")
    if desc then s.description = U.trim(H.text(desc) or "") end
    local auth = H.first(html, "div", "author-content")
    if auth then s.author = U.trim(H.text(auth) or "") end
    local gc = H.first(html, "div", "genres-content")
    if gc then
        local tags = {}
        for _, inner in H.each(gc, "a") do
            local t = U.trim(H.text(inner) or "")
            if t ~= "" then tags[#tags + 1] = t end
        end
        if #tags > 0 then s.tags = tags end
    end
    local ps = H.first(html, "div", "post-status")
    if ps then
        local st = H.first(ps, "div", "summary-content")
        if st then s.status = U.trim(H.text(st) or "") end
    end
    return s
end

local function extract_chapters(html, series_id, ctx)
    local H, U = ctx.html, ctx.util
    local out, seen = {}, {}
    for _, tagname in ipairs{ "li", "div" } do
        for _, inner in H.each(html, tagname, "wp-manga-chapter") do
            local a_open, a_inner
            for open, ai in H.each(inner, "a") do a_open, a_inner = open, ai break end
            local href = a_open and H.attr(a_open, "href")
            if href and not seen[href] then
                seen[href] = true
                local title = U.trim(H.text(a_inner) or "")
                local date_b = H.first(inner, "span", "chapter-release-date")
                out[#out + 1] = {
                    id = href:gsub("^https?://[^/]+", ""),
                    num = tonumber(title:match("(%d+%.?%d*)")) or tonumber(href:match("chapter%-(%d+%.?%d*)")),
                    title = title ~= "" and title or nil,
                    date = date_b and U.trim(H.text(date_b) or "") or nil,
                    url = ctx.http.absolute(BASE, href),
                }
            end
        end
    end
    if #out == 0 then
        local pat = "/" .. SUB .. "/" .. series_id:gsub("([^%w])", "%%%1") .. "/chapter[^\"'?#]+"
        for open, inner in H.each(html, "a") do
            local href = H.attr(open, "href") or ""
            if href:match(pat) and not seen[href] then
                seen[href] = true
                local title = U.trim(H.text(inner) or "")
                out[#out + 1] = {
                    id = href:gsub("^https?://[^/]+", ""),
                    num = tonumber(href:match("chapter%-(%d+%.?%d*)")),
                    title = title ~= "" and title or nil,
                    url = ctx.http.absolute(BASE, href),
                }
            end
        end
    end
    return out
end

function S:chapters(series, ctx)
    local api = ctx.http.getJson(BASE .. "/api/comics/" .. ctx.http.urlencode(series.id) .. "/chapters")
    local raw_list = api and api.data and api.data.chapters
    if type(raw_list) == "table" and #raw_list > 0 then
        local out = {}
        for i = #raw_list, 1, -1 do
            local c = raw_list[i]
            local slug = c.chapter_slug or ("chapter-" .. tostring(c.chapter_num or i))
            out[#out + 1] = {
                id = slug,
                num = tonumber(c.chapter_num),
                title = type(c.chapter_name) == "string" and c.chapter_name ~= "" and c.chapter_name or nil,
                date = type(c.updated_at) == "string" and c.updated_at:sub(1, 10) or nil,
                order = #out + 1,
                url = BASE .. "/" .. SUB .. "/" .. series.id .. "/" .. slug,
            }
        end
        return out
    end
    local url = (series.url or (BASE .. "/" .. SUB .. "/" .. series.id)):gsub("/+$", "")
    local aj = ctx.http.post(url .. "/ajax/chapters/", "", {
        headers = { ["X-Requested-With"] = "XMLHttpRequest", Referer = url },
    })
    local out = aj and extract_chapters(aj, series.id, ctx) or {}
    if #out == 0 then
        local html, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
        if not html then return nil, err end
        out = extract_chapters(html, series.id, ctx)
    end
    for i = 1, math.floor(#out / 2) do out[i], out[#out - i + 1] = out[#out - i + 1], out[i] end
    for i, ch in ipairs(out) do ch.order = i end
    return out
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html", Referer = BASE .. "/" } })
    if not html then return nil, err end
    local rc = ctx.html.first(html, "div", "reading-content") or html
    local pages = {}
    for tag in rc:gmatch("<img[^>]+>") do
        local u = ctx.html.attr(tag, "data-src") or ctx.html.attr(tag, "src")
        if u and u ~= "" then
            u = ctx.util.trim(u)
            if u:match("^https?://") then
                pages[#pages + 1] = { url = u, headers = { Referer = BASE .. "/" } }
            end
        end
    end
    if #pages == 0 then return nil, "No chapter images found." end
    return pages
end

return S
