--[[--
Flame Comics (flamecomics.xyz): popular action and fantasy manhwa scanlations.
Reads Next.js `__NEXT_DATA__` JSON directly from the site.
]]

local BASE = "https://flamecomics.xyz"
local CDN = "https://cdn.flamecomics.xyz/uploads/images/series"
local PER_PAGE = 24

local S = {
    id = "flamecomics",
    name = "Flame Comics",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Popular action and fantasy manhwa scanlations.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["flamecomics.xyz"] = 0.6 },
}

local function next_data(html, ctx)
    local raw = html:match('<script[^>]*id="__NEXT_DATA__"[^>]*>(.-)</script>')
    if not raw then return nil end
    local d = ctx.json.decode(raw)
    return d and d.props and d.props.pageProps
end

local function make_item(it)
    local sid = tostring(it.series_id or it.id)
    local cov = it.cover and (CDN .. "/" .. sid .. "/" .. it.cover) or nil
    local auth
    if type(it.author) == "table" and #it.author > 0 then auth = table.concat(it.author, ", ")
    elseif type(it.author) == "string" then auth = it.author end
    return {
        id = sid,
        title = it.title or ("Series " .. sid),
        author = auth,
        cover_url = cov,
        description = type(it.description) == "string" and it.description or nil,
        status = type(it.status) == "string" and it.status or nil,
        tags = type(it.categories) == "table" and it.categories or nil,
        url = BASE .. "/series/" .. sid,
    }
end

local function browse(ctx, page, mode, query)
    local html, err = ctx.http.get(BASE .. "/browse", { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local pp = next_data(html, ctx)
    local list = {}
    local q = query and query:lower() or nil
    for _, it in ipairs((pp and pp.series) or {}) do
        if not q or tostring(it.title or ""):lower():find(q, 1, true) then
            list[#list + 1] = it
        end
    end
    if mode == "latest" then
        table.sort(list, function(a, b) return (a.last_edit or 0) > (b.last_edit or 0) end)
    else
        table.sort(list, function(a, b) return (a.popularityRank or 9999) < (b.popularityRank or 9999) end)
    end
    local items = {}
    local from = (page - 1) * PER_PAGE + 1
    for i = from, math.min(#list, from + PER_PAGE - 1) do
        items[#items + 1] = make_item(list[i])
    end
    return { items = items, has_next = from + PER_PAGE - 1 < #list }
end

function S:popular(page, ctx) return browse(ctx, page, "popular") end
function S:latest(page, ctx) return browse(ctx, page, "latest") end
function S:search(q, page, ctx) return browse(ctx, page, "popular", q) end

function S:details(series, ctx)
    local html, err = ctx.http.get(BASE .. "/series/" .. series.id, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local pp = next_data(html, ctx)
    if pp and pp.series then return make_item(pp.series) end
    return series
end

function S:chapters(series, ctx)
    local html, err = ctx.http.get(BASE .. "/series/" .. series.id, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local pp = next_data(html, ctx)
    local chs = (pp and pp.chapters) or {}
    local out = {}
    for i, c in ipairs(chs) do
        local token = tostring(c.token or c.chapter_id)
        local t = type(c.title) == "string" and ctx.util.trim(c.title) or nil
        out[#out + 1] = {
            id = token,
            num = tonumber(c.chapter),
            title = (t and t ~= "") and t or nil,
            date = tonumber(c.release_date) and os.date("%Y-%m-%d", tonumber(c.release_date)) or nil,
            order = #chs - i + 1,
            url = BASE .. "/series/" .. series.id .. "/" .. token,
        }
    end
    return out
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local pp = next_data(html, ctx)
    local ch = pp and pp.chapter
    local imgs = ch and ch.images
    if type(imgs) ~= "table" then return nil, "No chapter images found." end
    local keys = {}
    for k in pairs(imgs) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb then return na < nb end
        return tostring(a) < tostring(b)
    end)
    local token = ch.token or chapter.id
    local sid = ch.series_id or series.id
    local pages = {}
    for _, k in ipairs(keys) do
        local im = imgs[k]
        if type(im) == "table" and im.name then
            pages[#pages + 1] = {
                url = string.format("%s/%s/%s/%s", CDN, tostring(sid), tostring(token), tostring(im.name)),
                headers = { Referer = BASE .. "/" },
            }
        end
    end
    return pages
end

return S
