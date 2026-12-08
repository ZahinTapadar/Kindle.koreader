--[[--
Project Gutenberg: 75 000+ public-domain books (classic novels, many
translated), searched through Gutendex (https://gutendex.com), the free
JSON API for Gutenberg's catalogue. Each book is one EPUB file, so it
appears as a single "chapter".
]]

local API = "https://gutendex.com/books/"

local S = {
    id = "gutenberg",
    name = "Project Gutenberg",
    kind = "novel",
    lang = "multi",
    version = 1,
    description = "Over 70,000 public-domain classics, free to read and keep.",
    site = "https://www.gutenberg.org",
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["gutendex.com"] = 0.5, ["www.gutenberg.org"] = 1.0 },
    settings = {
        { key = "lang", title = "Book language", default = "en",
          options = { "en", "fr", "de", "es", "it", "pt", "nl", "fi", "ja", "zh", "any" } },
    },
}

local function str(v) if type(v) == "string" and v ~= "" then return v end end

local function epub_url(formats)
    if type(formats) ~= "table" then return nil end
    for _, mime in ipairs{ "application/epub+zip" } do
        if str(formats[mime]) then return formats[mime] end
    end
    for k, v in pairs(formats) do
        if k:find("^application/epub") and str(v) then return v end
    end
end

local function to_series(b)
    local authors = {}
    for _, a in ipairs(b.authors or {}) do
        if str(a.name) then
            -- "Shelley, Mary Wollstonecraft" -> "Mary Wollstonecraft Shelley"
            local last, first = a.name:match("^([^,]+),%s*(.+)$")
            authors[#authors + 1] = first and (first .. " " .. last) or a.name
        end
    end
    local desc
    if type(b.summaries) == "table" and str(b.summaries[1]) then desc = b.summaries[1] end
    local tags = {}
    for _, s in ipairs(b.subjects or {}) do if str(s) then tags[#tags + 1] = s end end
    if not desc and #tags > 0 then desc = "Subjects: " .. table.concat(tags, "; ") end
    return {
        id = tostring(b.id),
        title = str(b.title) or "Untitled",
        author = #authors > 0 and table.concat(authors, ", ") or nil,
        cover_url = type(b.formats) == "table" and str(b.formats["image/jpeg"]) or nil,
        url = "https://www.gutenberg.org/ebooks/" .. tostring(b.id),
        description = desc,
        status = "completed",
        tags = #tags > 0 and tags or nil,
        extra = { epub = epub_url(b.formats), downloads = b.download_count },
    }
end

local function list(ctx, page, extra)
    local q = { { "page", page } }
    if ctx.settings.lang and ctx.settings.lang ~= "any" then q[#q + 1] = { "languages", ctx.settings.lang } end
    for _, kv in ipairs(extra) do q[#q + 1] = kv end
    local data, err = ctx.http.getJson(API .. "?" .. ctx.http.query(q))
    if not data then return nil, err end
    local items = {}
    for _, b in ipairs(data.results or {}) do
        if epub_url(b.formats) then items[#items + 1] = to_series(b) end
    end
    return { items = items, has_next = str(data.next) ~= nil }
end

function S:popular(page, ctx) return list(ctx, page, {}) end
function S:latest(page, ctx) return list(ctx, page, { { "sort", "descending" } }) end

function S:search(query, page, ctx)
    local id = query:match("^%s*(%d+)%s*$") or query:match("gutenberg%.org/ebooks/(%d+)")
    if id then
        local one = self:details({ id = id }, ctx)
        if one then return { items = { one }, has_next = false } end
    end
    return list(ctx, page, { { "search", query } })
end

function S:details(series, ctx)
    local data, err = ctx.http.getJson(API .. series.id .. "/")
    if not data then return nil, err end
    if not data.id then return nil, "Gutenberg: book not found" end
    return to_series(data)
end

function S:chapters(series, ctx)
    return { { id = "book", num = 1, title = "Full book (EPUB)" } }
end

function S:chapterFile(chapter, series, ctx)
    local url = series.extra and series.extra.epub
    if not url then
        local d, err = self:details(series, ctx)
        if not d then return nil, err end
        url = d.extra and d.extra.epub
    end
    if not url then return nil, "No EPUB for this book" end
    return { url = url, ext = "epub" }
end

return S
