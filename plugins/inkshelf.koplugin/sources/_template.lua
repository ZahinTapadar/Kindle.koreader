--[[--
Template for a new InkShelf source. Copy it to
koreader/settings/inkshelf/sources/<yoursource>.lua, rename the id, and
fill in the functions; or put it in a repository (see README.md here).
It runs in the extension sandbox: plain Lua plus ctx, no require/io/os.
Files whose name starts with "_" are ignored, so this one never loads.

Everything you need comes in `ctx`:
  ctx.http   get(url, opts) -> body | nil, err      getJson(url) -> table
             post(url, body, opts)                 postJson(url, tbl) -> table
             postForm(url, params, opts)
             request(url, {method, headers, body}) -> {code, headers, body}
             query({{k, v}, ...}) -> "k=v&..."      urlencode(s)  sleep(sec)
  ctx.json   decode(s), encode(t), isnull(v), str(v)
  ctx.html   each(html, tag, class) iterator -> open_tag, inner_html
             first(html, tag, class) -> inner_html, open_tag
             attr(open_tag, name)  text(html)  decode(s)  clean(html)
  ctx.util   hash, safeName, trim, fmtNum, shallowCopy, firstChar,
             startsWith, endsWith, urlDecode
  ctx.settings  values of the options declared in S.settings
  ctx.now()  current time in seconds
Return nil, "message" on failure; the UI shows the message.
]]

local S = {
    id = "example",                -- unique and stable: used in saved library keys
    name = "Example",
    kind = "manga",                -- "manga" -> pages() / "novel" -> chapterContent() or chapterFile()
    lang = "en",
    version = 1,                   -- bump it so InkShelf offers the update
    description = "One line shown in Browse and Extensions.",
    site = "https://example.org",
    supports = { popular = true, latest = false, search = true },
    rate_limits = { ["example.org"] = 1.0 }, -- seconds between requests per host
    settings = {
        -- { key = "lang", title = "Language", default = "en", options = { "en", "fr" } },
        -- { key = "flag", title = "Some switch", default = false },
    },
}

-- Listing: return { items = { {id=, title=, cover_url=, author=, url=}, ... }, has_next = bool }
function S:popular(page, ctx) return { items = {}, has_next = false } end
function S:latest(page, ctx) return { items = {}, has_next = false } end
function S:search(query, page, ctx) return { items = {}, has_next = false } end

-- Full info for one series: same fields plus description, status, tags.
function S:details(series, ctx) return series end

-- Chapters in any order; InkShelf sorts by num, then order.
-- { { id=, num=12.5 (optional), vol=, title=, group=, date="YYYY-MM-DD", order=, url= }, ... }
function S:chapters(series, ctx) return {} end

-- Manga: list of page images { { url=, headers={...} }, ... }
function S:pages(chapter, series, ctx) return {} end

-- Novels: either the chapter body as HTML (InkShelf cleans it and builds an EPUB)...
-- function S:chapterContent(chapter, series, ctx) return "<p>...</p>" end
-- ...or a ready-made file: { url = "...", ext = "epub" }
-- function S:chapterFile(chapter, series, ctx) return { url = "...", ext = "epub" } end

return S
