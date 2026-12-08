--[[--
LightNovelHeaven (lightnovelheaven.com): translated web novels.
Uses WordPress Madara Novel layout (`/series/`, `/ajax/chapters/`, `.reading-content`).
]]

local BASE = "https://lightnovelheaven.com"
local SUB = "series"

local S = {
    id = "lightnovelheaven",
    name = "LightNovelHeaven",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Translated Korean, Chinese & Japanese web novels on LightNovelHeaven.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["lightnovelheaven.com"] = 0.7 },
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
                url = BASE .. "/" .. SUB .. "/" .. id .. "/",
            }
        end
    end
    local has_next = html:find("nav%-previous") ~= nil or html:find("nextpostslink") ~= nil or html:find("/page/%d+") ~= nil
    return { items = items, has_next = has_next }
end

function S:popular(page, ctx)
    local p = page > 1 and ("page/" .. page .. "/") or ""
    local html, err = ctx.http.get(string.format("%s/%s/%s?m_orderby=views", BASE, SUB, p), { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, false) or nil, err
end

function S:latest(page, ctx)
    local p = page > 1 and ("page/" .. page .. "/") or ""
    local html, err = ctx.http.get(string.format("%s/%s/%s?m_orderby=latest", BASE, SUB, p), { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, false) or nil, err
end

function S:search(query, page, ctx)
    local html, err = ctx.http.get(
        string.format("%s/page/%d/?s=%s&post_type=wp-manga", BASE, page, ctx.http.urlencode(query)),
        { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx, true) or nil, err
end

function S:details(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/" .. SUB .. "/" .. series.id .. "/"), { headers = { Accept = "text/html" } })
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
    return s
end

function S:chapters(series, ctx)
    local url = series.url or (BASE .. "/" .. SUB .. "/" .. series.id .. "/")
    local aj = ctx.http.post(url:gsub("/+$", "") .. "/ajax/chapters/", "", {
        headers = { ["X-Requested-With"] = "XMLHttpRequest", Referer = url },
    })
    local src_html = aj
    if not src_html or #src_html < 30 then
        local err
        src_html, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
        if not src_html then return nil, err end
    end
    local H, U = ctx.html, ctx.util
    local out, seen = {}, {}
    for _, tagname in ipairs{ "li", "div" } do
        for _, inner in H.each(src_html, tagname, "wp-manga-chapter") do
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
    for i = 1, math.floor(#out / 2) do out[i], out[#out - i + 1] = out[#out - i + 1], out[i] end
    for i, ch in ipairs(out) do ch.order = i end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local rc = ctx.html.first(html, "div", "reading-content")
    if not rc then return nil, "Could not extract chapter prose." end
    return rc
end

return S
