--[[--
AllNovelFull (allnovelfull.net): large English web novel library.
Uses ReadNovelFull layout (`most-popular`, `latest-release-novel`, `/ajax/chapter-option`, `#chapter-content`).
]]

local BASE = "https://allnovelfull.net"

local S = {
    id = "allnovelfull",
    name = "AllNovelFull",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Large translated & English web novel archive on AllNovelFull.net.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["allnovelfull.net"] = 0.7 },
}

local function parse_list(html, ctx)
    local H, U = ctx.html, ctx.util
    local items, seen = {}, {}
    for _, cls in ipairs{ "li-row", "row" } do
        for _, row in H.each(html, "div", cls) do
            local tb = H.first(row, "h3", "tit") or H.first(row, "h3", "novel-title") or H.first(row, "h3", "truyen-title")
            if tb then
                local a_open, a_inner
                for open, ai in H.each(tb, "a") do a_open, a_inner = open, ai break end
                local href = a_open and H.attr(a_open, "href")
                if href and href:match("%.html") then
                    local id = href:gsub("^https?://[^/]+", ""):gsub("^/", "")
                    if not seen[id] then
                        seen[id] = true
                        local title = U.trim(H.text(a_inner) or H.attr(a_open, "title") or id)
                        local img = row:match("<img[^>]+>")
                        local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
                        if cov then cov = ctx.http.absolute(BASE, cov) end
                        local auth_b = H.first(row, "span", "author")
                        items[#items + 1] = {
                            id = id,
                            title = title,
                            author = auth_b and U.trim(H.text(auth_b) or "") or nil,
                            cover_url = cov,
                            url = BASE .. "/" .. id,
                        }
                    end
                end
            end
        end
    end
    local has_next = html:find("page%-item next") ~= nil or html:find('rel="next"') ~= nil or html:find("?page=") ~= nil
    return { items = items, has_next = has_next }
end

function S:popular(page, ctx)
    local html, err = ctx.http.get(BASE .. "/most-popular?page=" .. page, { headers = { Accept = "text/html" } })
    return html and parse_list(html, ctx) or nil, err
end

function S:latest(page, ctx)
    local html, err = ctx.http.get(BASE .. "/latest-release-novel?page=" .. page, { headers = { Accept = "text/html" } })
    return html and parse_list(html, ctx) or nil, err
end

function S:search(query, page, ctx)
    local u = string.format("%s/search?keyword=%s&page=%d", BASE, ctx.http.urlencode(query), page)
    local html, err = ctx.http.get(u, { headers = { Accept = "text/html" } })
    return html and parse_list(html, ctx) or nil, err
end

function S:details(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/" .. series.id), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local H, U = ctx.html, ctx.util
    local s = ctx.util.shallowCopy(series)
    local h1 = html:match("<h1[^>]*>(.-)</h1>") or H.first(html, "h3", "title")
    if h1 then s.title = U.trim(H.text(h1) or s.title) end
    local book_div = H.first(html, "div", "book")
    if book_div then
        local img = book_div:match("<img[^>]+>")
        local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
        if cov then s.cover_url = ctx.http.absolute(BASE, cov) end
    end
    local desc = H.first(html, "div", "desc-text")
    if desc then s.description = U.trim(H.text(desc) or "") end
    local info = H.first(html, "div", "info") or html
    local auth = info:match('Author:.-<a[^>]*>(.-)</a>')
    if auth then s.author = U.trim(H.text(auth) or "") end
    local status = info:match('Status:.-<a[^>]*>(.-)</a>') or info:match('Status:.-<span[^>]*>(.-)</span>')
    if status then s.status = U.trim(H.text(status) or "") end
    return s
end

function S:chapters(series, ctx)
    local url = series.url or (BASE .. "/" .. series.id)
    local html, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local nid = html:match('data%-novel%-id="?(%d+)"?')
    local src_html = html
    if nid then
        local opt = ctx.http.get(BASE .. "/ajax/chapter-option?novelId=" .. nid, {
            headers = { ["X-Requested-With"] = "XMLHttpRequest", Referer = url },
        })
        if opt and #opt > 40 then src_html = opt end
    end
    local H, U = ctx.html, ctx.util
    local out, seen = {}, {}
    for open, inner in H.each(src_html, "option") do
        local val = H.attr(open, "value")
        if val and val ~= "" and not seen[val] then
            seen[val] = true
            local title = U.trim(H.text(inner) or "")
            out[#out + 1] = {
                id = val:gsub("^https?://[^/]+", ""),
                num = tonumber(title:match("(%d+%.?%d*)")) or (#out + 1),
                title = title,
                order = #out + 1,
                url = ctx.http.absolute(BASE, val),
            }
        end
    end
    if #out == 0 then
        local lc = H.first(html, "ul", "list-chapter") or html
        for open, inner in H.each(lc, "a") do
            local href = H.attr(open, "href")
            if href and href:find("%.html") and not seen[href] then
                seen[href] = true
                local title = U.trim(H.text(inner) or "")
                out[#out + 1] = {
                    id = href:gsub("^https?://[^/]+", ""),
                    num = tonumber(title:match("(%d+%.?%d*)")) or (#out + 1),
                    title = title,
                    order = #out + 1,
                    url = ctx.http.absolute(BASE, href),
                }
            end
        end
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local body = ctx.html.first(html, "div", "chapter-c") or html:match('<div[^>]*id="chapter%-content"[^>]*>(.-)</div>%s*<div')
    if not body or #body < 40 then return nil, "Could not extract chapter prose." end
    return body
end

return S
