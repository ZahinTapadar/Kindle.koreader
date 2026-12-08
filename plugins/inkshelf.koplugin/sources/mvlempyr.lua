--[[--
MVLEMPYR (mvlempyr.io): large translated & English web novel library.
Uses the public WordPress catalog API (`chap.heliosarchive.online`) and
chapter HTML pages (`www.mvlempyr.io/chapter/...`).
]]

local BASE = "https://www.mvlempyr.io"
local API = "https://chap.heliosarchive.online/wp-json/wp/v2"
local CDN = "https://assets.mvlempyr.app/images/600"
local MOD = 1999999997
local PER_PAGE = 24

local S = {
    id = "mvlempyr",
    name = "MVLEMPYR",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Large translated & English web novel catalog on MVLEMPYR.",
    site = BASE,
    supports = { popular = true, latest = false, search = true },
    rate_limits = { ["chap.heliosarchive.online"] = 0.5, ["www.mvlempyr.io"] = 0.5 },
}

-- Safe 64-bit modular multiplication within Lua's 53-bit exact double integer range.
local function mulmod(a, b)
    a = a % MOD
    b = b % MOD
    local hi = math.floor(b / 65536)
    local lo = b - hi * 65536
    local p = ((a * hi) % MOD) * 65536 + a * lo
    return p % MOD
end

local function convert_id(code)
    local res, base, e = 1, 7, tonumber(code) or 0
    while e > 0 do
        if e % 2 == 1 then res = mulmod(res, base) end
        base = mulmod(base, base)
        e = math.floor(e / 2)
    end
    return res
end

local function make_item(it, ctx)
    local code = it["novel-code"]
    local desc = type(it["synopsis-text"]) == "string" and it["synopsis-text"] or it.synopsis
    return {
        id = it.slug,
        title = it.name or it.slug,
        author = type(it["author-name"]) == "string" and it["author-name"] ~= "" and it["author-name"] or nil,
        cover_url = code and (CDN .. "/" .. tostring(code) .. ".webp") or nil,
        status = type(it.status) == "string" and it.status or nil,
        description = type(desc) == "string" and ctx.html.text(desc) or nil,
        tags = type(it.genre) == "table" and #it.genre > 0 and it.genre or nil,
        url = BASE .. "/novel/" .. it.slug,
        extra = { code = code },
    }
end

function S:popular(page, ctx)
    local url = string.format("%s/mvl-novels?per_page=%d&page=%d", API, PER_PAGE, page)
    local arr, err = ctx.http.getJson(url)
    if not arr then return nil, err end
    local items = {}
    for _, it in ipairs(arr) do
        if type(it) == "table" and it.slug then items[#items + 1] = make_item(it, ctx) end
    end
    return { items = items, has_next = #items == PER_PAGE }
end

function S:search(query, page, ctx)
    local q = query:lower()
    local matches = {}
    -- Check first few catalog pages (MVLEMPYR lists ~hundreds across pages of 100).
    for p = 1, 6 do
        local arr, err = ctx.http.getJson(string.format("%s/mvl-novels?per_page=100&page=%d", API, p))
        if not arr or #arr == 0 then
            if p == 1 and err then return nil, err end
            break
        end
        for _, it in ipairs(arr) do
            if type(it) == "table" and it.slug and tostring(it.name or ""):lower():find(q, 1, true) then
                matches[#matches + 1] = make_item(it, ctx)
            end
        end
        if #arr < 100 then break end
    end
    local from = (page - 1) * PER_PAGE + 1
    local items = {}
    for i = from, math.min(#matches, from + PER_PAGE - 1) do items[#items + 1] = matches[i] end
    return { items = items, has_next = from + PER_PAGE - 1 < #matches }
end

local function ensure_code(series, ctx)
    local code = series.extra and series.extra.code
    if code then return tonumber(code) end
    local html, err = ctx.http.get(series.url or (BASE .. "/novel/" .. series.id), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    code = html:match('id="novel%-code"[^>]*>(%d+)<') or html:match('novel%-code["\']?%s*:%s*(%d+)')
    return tonumber(code)
end

function S:details(series, ctx)
    if series.description and series.extra and series.extra.code then return series end
    local code = ensure_code(series, ctx)
    local s = ctx.util.shallowCopy(series)
    if code then
        s.extra = ctx.util.shallowCopy(series.extra or {})
        s.extra.code = code
        if not s.cover_url then s.cover_url = CDN .. "/" .. tostring(code) .. ".webp" end
    end
    return s
end

function S:chapters(series, ctx)
    local code, err = ensure_code(series, ctx)
    if not code then return nil, err or "Missing MVLEMPYR novel code." end
    local tid = convert_id(code)
    local out, page = {}, 1
    while page <= 25 do
        local arr, perr = ctx.http.getJson(string.format("%s/posts?tags=%s&per_page=100&page=%d",
            API, tostring(tid), page))
        if not arr then
            if page == 1 then return nil, perr else break end
        end
        if #arr == 0 then break end
        for _, p in ipairs(arr) do
            local acf = p.acf or {}
            local num = tonumber(acf.chapter_number)
            local ch_code = acf.novel_code or code
            if num then
                out[#out + 1] = {
                    id = tostring(p.id or num),
                    num = num,
                    title = type(acf.ch_name) == "string" and acf.ch_name ~= "" and acf.ch_name or nil,
                    date = type(p.date) == "string" and p.date:sub(1, 10) or nil,
                    url = string.format("%s/chapter/%s-%s", BASE, tostring(ch_code), tostring(num)),
                }
            end
        end
        if #arr < 100 then break end
        page = page + 1
    end
    table.sort(out, function(a, b) return (a.num or 0) < (b.num or 0) end)
    for i, ch in ipairs(out) do ch.order = i end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local div = html:match('<div[^>]*id="chapter"[^>]*>(.-)</div>%s*<div') or ctx.html.first(html, "div", "chapter-content")
    if not div or #div < 20 then return nil, "Could not extract chapter prose." end
    return div
end

return S
