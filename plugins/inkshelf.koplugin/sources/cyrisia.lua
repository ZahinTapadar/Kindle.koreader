--[[--
Cyrisia (cyrisia.com): large web novel & light novel archive.
Uses trending/titles JSON APIs and `<article id="ch-text">` HTML chapters.
]]

local BASE = "https://cyrisia.com"
local PER_PAGE = 24

local S = {
    id = "cyrisia",
    name = "Cyrisia",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Large archive of web novels and light novels on Cyrisia.com.",
    site = BASE,
    supports = { popular = true, latest = false, search = true },
    rate_limits = { ["cyrisia.com"] = 0.5 },
}

function S:popular(page, ctx)
    local data, err = ctx.http.getJson(BASE .. "/api/trending-month")
    if not data then return nil, err end
    local list = data.trending or {}
    local from = (page - 1) * PER_PAGE + 1
    local items = {}
    for i = from, math.min(#list, from + PER_PAGE - 1) do
        local it = list[i]
        local nm = type(it) == "table" and it.series_name or it
        if type(nm) == "string" and nm ~= "" then
            items[#items + 1] = {
                id = nm,
                title = nm,
                cover_url = BASE .. "/api/cover?series=" .. ctx.http.urlencode(nm),
                url = BASE .. "/series/" .. ctx.http.urlencode(nm),
            }
        end
    end
    return { items = items, has_next = from + PER_PAGE - 1 < #list }
end

function S:search(query, page, ctx)
    local data, err = ctx.http.getJson(BASE .. "/api/titles")
    if not data then return nil, err end
    local q = query:lower()
    local matches = {}
    for _, row in ipairs(data) do
        local nm = type(row) == "table" and row[1] or row
        if type(nm) == "string" and nm:lower():find(q, 1, true) then
            matches[#matches + 1] = nm
        end
    end
    local from = (page - 1) * PER_PAGE + 1
    local items = {}
    for i = from, math.min(#matches, from + PER_PAGE - 1) do
        local nm = matches[i]
        items[#items + 1] = {
            id = nm,
            title = nm,
            cover_url = BASE .. "/api/cover?series=" .. ctx.http.urlencode(nm),
            url = BASE .. "/series/" .. ctx.http.urlencode(nm),
        }
    end
    return { items = items, has_next = from + PER_PAGE - 1 < #matches }
end

function S:details(series, ctx)
    local s = ctx.util.shallowCopy(series)
    local meta = ctx.http.getJson(BASE .. "/api/metadata?series=" .. ctx.http.urlencode(series.id))
    if meta then
        if type(meta.author) == "string" and meta.author ~= "" then s.author = meta.author end
        if type(meta.synopsis) == "string" and meta.synopsis ~= "" then s.description = meta.synopsis end
        if type(meta.genres) == "table" and #meta.genres > 0 then s.tags = meta.genres end
    end
    return s
end

function S:chapters(series, ctx)
    local url = series.url or (BASE .. "/series/" .. ctx.http.urlencode(series.id))
    local html, err = ctx.http.get(url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local out = {}
    local ch_json = html:match('<script[^>]*id="ch%-data"[^>]*>(.-)</script>')
    if ch_json then
        local parsed = ctx.json.decode(ch_json)
        if type(parsed) == "table" and type(parsed.rows) == "table" then
            for i, row in ipairs(parsed.rows) do
                if type(row) == "table" and row[1] and not tostring(row[1]):match("%.epub$") then
                    local file = tostring(row[1])
                    local title = tostring(row[2] or file)
                    out[#out + 1] = {
                        id = file,
                        num = tonumber(title:match("(%d+%.?%d*)")) or i,
                        title = title,
                        date = type(row[3]) == "string" and row[3]:sub(1, 10) or nil,
                        order = i,
                        url = BASE .. "/read/" .. ctx.http.urlencode(series.id) .. "/" .. ctx.http.urlencode(file),
                    }
                end
            end
        end
    end
    if #out == 0 then
        local seen = {}
        for file in html:gmatch('data%-file="([^"]+)"') do
            if not seen[file] and not file:match("%.epub$") then
                seen[file] = true
                local clean = ctx.util.trim(file:gsub("%.txt$", ""))
                out[#out + 1] = {
                    id = file,
                    num = tonumber(clean:match("(%d+%.?%d*)")) or (#out + 1),
                    title = clean,
                    order = #out + 1,
                    url = BASE .. "/read/" .. ctx.http.urlencode(series.id) .. "/" .. ctx.http.urlencode(file),
                }
            end
        end
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local art = html:match('<article[^>]*id="ch%-text"[^>]*>(.-)</article>')
        or html:match('<article[^>]*class="ch%-text"[^>]*>(.-)</article>')
    if not art or art == "" then return nil, "Could not extract chapter prose." end
    return art
end

return S
