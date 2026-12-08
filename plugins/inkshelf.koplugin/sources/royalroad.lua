--[[--
Royal Road (royalroad.com): free web serials and LitRPG / progression
fantasy, posted chapter by chapter by their authors.

Royal Road has no public API, so this source reads the same public pages a
browser does (like LNReader's Royal Road plugin). It waits a second between
requests. If Royal Road changes its page layout this file is the one to fix.
Please support the authors you read (follow, rate, Patreon).
]]

local BASE = "https://www.royalroad.com"

local S = {
    id = "royalroad",
    name = "Royal Road",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Free web serials: progression fantasy, LitRPG and sci-fi, updated by their authors.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["www.royalroad.com"] = 1.0 },
    settings = {
        { key = "list", title = "Popular list", default = "best-rated",
          options = { "best-rated", "trending", "weekly-popular", "active-popular", "complete" } },
        { key = "notes", title = "Include author's notes", default = false },
    },
}

local function parse_list(html, ctx, page)
    local H = ctx.html
    local items = {}
    for _, block in H.each(html, "div", "fiction-list-item") do
        local _, title_block = nil, H.first(block, "h2", "fiction-title")
        local link_open, link_inner
        for open, inner in H.each(title_block or block, "a") do
            if open:find("/fiction/%d+") then link_open, link_inner = open, inner break end
        end
        if link_open then
            local href = H.attr(link_open, "href")
            local id = href and href:match("/fiction/(%d+)")
            local cover
            for open in block:gmatch("<img[^>]+>") do
                cover = H.attr(open, "src") or H.attr(open, "data-src")
                if cover then break end
            end
            if cover and cover:find("nocover") then
                cover = nil
            elseif cover and cover:sub(1, 1) == "/" then
                cover = BASE .. cover
            end
            if id then
                items[#items + 1] = {
                    id = id,
                    title = H.text(link_inner),
                    url = BASE .. href:gsub("%?.*$", ""),
                    cover_url = cover,
                }
            end
        end
    end
    local has_next = html:find("[?&]page=" .. (page + 1) .. "[\"&']") ~= nil
    return { items = items, has_next = has_next }
end

local function get(ctx, url)
    local body, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
    if not body then return nil, err end
    return body
end

function S:popular(page, ctx)
    local list = ctx.settings.list or "best-rated"
    local html, err = get(ctx, BASE .. "/fictions/" .. list .. "?page=" .. page)
    if not html then return nil, err end
    return parse_list(html, ctx, page)
end

function S:latest(page, ctx)
    local html, err = get(ctx, BASE .. "/fictions/latest-updates?page=" .. page)
    if not html then return nil, err end
    return parse_list(html, ctx, page)
end

function S:search(query, page, ctx)
    local id = query:match("royalroad%.com/fiction/(%d+)") or query:match("^%s*(%d+)%s*$")
    if id then
        local one = self:details({ id = id }, ctx)
        if one then return { items = { one }, has_next = false } end
    end
    local html, err = get(ctx, BASE .. "/fictions/search?" .. ctx.http.query{ { "title", query }, { "page", page } })
    if not html then return nil, err end
    return parse_list(html, ctx, page)
end

local function parse_chapters(html, ctx)
    local out = {}
    -- Current layout: chapter list embedded as JSON in a script
    local js = html:match("window%.chapters%s*=%s*(%b[])")
    if js then
        local list = ctx.json.decode(js)
        if type(list) == "table" then
            for i, c in ipairs(list) do
                if c.visible == nil or c.visible == 1 or c.visible == true then
                    out[#out + 1] = {
                        id = tostring(c.id),
                        title = ctx.html.decode(c.title or ("Chapter " .. i)),
                        order = tonumber(c.order) and (tonumber(c.order) + 1) or i,
                        date = type(c.date) == "string" and c.date:sub(1, 10) or nil,
                        url = type(c.url) == "string" and (BASE .. c.url) or nil,
                    }
                end
            end
            return out
        end
    end
    -- Fallback: the chapters table
    local i = 0
    for open, row in ctx.html.each(html, "tr", "chapter-row") do
        local href = ctx.html.attr(open, "data-url")
        local _, a_inner = nil, nil
        if not href then
            local a = row:match("<a[^>]+href=\"([^\"]*/chapter/[^\"]+)\"")
            href = a
        end
        local cid = href and href:match("/chapter/(%d+)")
        if cid then
            i = i + 1
            local title = row:match("<a[^>]*>(.-)</a>")
            out[#out + 1] = { id = cid, title = ctx.html.text(title or ("Chapter " .. i)), order = i, url = BASE .. href }
        end
        local _ = a_inner
    end
    return out
end

function S:details(series, ctx)
    local H = ctx.html
    local html, err = get(ctx, BASE .. "/fiction/" .. series.id)
    if not html then return nil, err end
    local s = { id = tostring(series.id), url = BASE .. "/fiction/" .. series.id }
    local h1 = html:match("<h1[^>]*>(.-)</h1>")
    s.title = h1 and H.text(h1) or series.title or "Untitled"
    local author = html:match('<h4[^>]*>.-<a[^>]+href="/profile/%d+"[^>]*>(.-)</a>')
    if author then s.author = H.text(author) end
    local desc = H.first(html, "div", "description")
    if desc then s.description = H.text(H.first(desc, "div", "hidden-content") or desc) end
    for open in html:gmatch("<img[^>]+>") do
        if open:find("thumbnail") then s.cover_url = H.attr(open, "src") break end
    end
    if html:find(">%s*COMPLETED%s*<") then s.status = "completed"
    elseif html:find(">%s*ONGOING%s*<") then s.status = "ongoing"
    elseif html:find(">%s*HIATUS%s*<") then s.status = "hiatus" end
    local tags = {}
    for _, inner in H.each(html, "a", "fiction-tag") do tags[#tags + 1] = H.text(inner) end
    if #tags > 0 then s.tags = tags end
    s.extra = { chapters = parse_chapters(html, ctx) }
    return s
end

function S:chapters(series, ctx)
    local d, err = self:details(series, ctx)
    if not d then return nil, err end
    return d.extra.chapters
end

function S:chapterContent(chapter, series, ctx)
    local H = ctx.html
    local url = chapter.url or (BASE .. "/fiction/" .. series.id .. "/chapter/" .. chapter.id)
    local html, err = get(ctx, url)
    if not html then return nil, err end
    local body = H.first(html, "div", "chapter-content")
    if not body then return nil, "Royal Road: chapter text not found (layout changed?)" end
    if ctx.settings.notes then
        local notes = {}
        for _, inner in H.each(html, "div", "author-note") do notes[#notes + 1] = inner end
        if #notes > 0 then
            body = body .. "<hr/><p><b>Author's note</b></p>" .. table.concat(notes, "<hr/>")
        end
    end
    return body
end

return S
