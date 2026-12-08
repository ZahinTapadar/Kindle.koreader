--[[--
Builds small EPUB 3 files (with an EPUB 2 NCX for older readers) from
cleaned HTML fragments. KOReader opens these with crengine.

    Epub.build(path, {
        title = "...", author = "...", lang = "en", id = "unique id",
        chapters = { { title = "Chapter 1", html = "<p>...</p>" }, ... },
    })
]]

local Zip = require("inkshelf/zip")
local Html = require("inkshelf/html")

local Epub = {}

local CSS = [[
body { margin: 0; text-align: justify; }
h1 { font-size: 1.3em; text-align: center; margin: 1em 0 1.2em 0; page-break-before: always; }
p { margin: 0; text-indent: 1.2em; }
p + p { margin-top: 0.3em; }
.c { text-align: center; text-indent: 0; }
blockquote { margin: 0.6em 1.2em; font-style: italic; }
hr { border: 0; border-top: 1px solid #888; margin: 1em 20%; }
table { border-collapse: collapse; margin: 0.5em auto; }
td, th { border: 1px solid #888; padding: 0.2em 0.4em; }
]]

local function page(title, body)
    return '<?xml version="1.0" encoding="utf-8"?>\n'
        .. '<!DOCTYPE html>\n<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">\n'
        .. "<head><title>" .. Html.escape(title) .. '</title><link rel="stylesheet" type="text/css" href="style.css"/></head>\n'
        .. "<body>\n" .. body .. "\n</body>\n</html>\n"
end

local MIME_BY_EXT = {
    jpg = "image/jpeg", jpeg = "image/jpeg", png = "image/png",
    gif = "image/gif", webp = "image/webp",
}

local function detect_cover(path)
    if not path then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    if not data or #data < 12 then return nil end
    local b1, b2 = data:byte(1, 2)
    local ext
    if b1 == 0xFF and b2 == 0xD8 then ext = "jpg"
    elseif b1 == 0x89 and b2 == 0x50 then ext = "png"
    elseif data:sub(1, 3) == "GIF" then ext = "gif"
    elseif data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then ext = "webp"
    else ext = path:lower():match("%.(%w+)$") end
    local mime = MIME_BY_EXT[ext]
    if not mime then return nil end
    return "cover." .. ext, mime, data
end

function Epub.build(path, book)
    local tmp = path .. ".part"
    local z, err = Zip.new(tmp)
    if not z then return nil, err end
    local title = book.title or "Untitled"
    local id = book.id or ("inkshelf-" .. os.time())
    local lang = book.lang or "en"

    z:add("mimetype", "application/epub+zip") -- must be first and stored
    z:add("META-INF/container.xml", [[<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
]])
    z:add("OEBPS/style.css", CSS)

    local manifest, spine, navpoints, navlis = {}, {}, {}, {}
    local cover_file, cover_mime, cover_data = detect_cover(book.cover_path)
    if cover_file then
        z:add("OEBPS/" .. cover_file, cover_data)
        manifest[#manifest + 1] = string.format(
            '<item id="cover-img" href="%s" media-type="%s" properties="cover-image"/>', cover_file, cover_mime)
    end
    for i, ch in ipairs(book.chapters) do
        local file = string.format("c%04d.xhtml", i)
        local body = "<h1>" .. Html.escape(ch.title or ("Chapter " .. i)) .. "</h1>\n" .. (ch.html or "")
        z:add("OEBPS/" .. file, page(ch.title or title, body))
        manifest[#manifest + 1] = string.format('<item id="c%d" href="%s" media-type="application/xhtml+xml"/>', i, file)
        spine[#spine + 1] = string.format('<itemref idref="c%d"/>', i)
        navpoints[#navpoints + 1] = string.format(
            '<navPoint id="n%d" playOrder="%d"><navLabel><text>%s</text></navLabel><content src="%s"/></navPoint>',
            i, i, Html.escape(ch.title or ("Chapter " .. i)), file)
        navlis[#navlis + 1] = string.format('<li><a href="%s">%s</a></li>', file, Html.escape(ch.title or ("Chapter " .. i)))
    end

    z:add("OEBPS/nav.xhtml", page(title,
        '<nav epub:type="toc" id="toc"><ol>\n' .. table.concat(navlis, "\n") .. "\n</ol></nav>"))
    z:add("OEBPS/toc.ncx", '<?xml version="1.0" encoding="UTF-8"?>\n'
        .. '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head>'
        .. '<meta name="dtb:uid" content="' .. Html.escape(id) .. '"/></head>'
        .. "<docTitle><text>" .. Html.escape(title) .. "</text></docTitle><navMap>"
        .. table.concat(navpoints) .. "</navMap></ncx>\n")
    z:add("OEBPS/content.opf", '<?xml version="1.0" encoding="UTF-8"?>\n'
        .. '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">\n'
        .. '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
        .. '<dc:identifier id="bookid">' .. Html.escape(id) .. "</dc:identifier>\n"
        .. "<dc:title>" .. Html.escape(title) .. "</dc:title>\n"
        .. "<dc:creator>" .. Html.escape(book.author or "Unknown") .. "</dc:creator>\n"
        .. "<dc:language>" .. Html.escape(lang) .. "</dc:language>\n"
        .. (cover_file and '<meta name="cover" content="cover-img"/>\n' or "")
        .. (book.series and ('<meta name="calibre:series" content="' .. Html.escape(book.series) .. '"/>\n') or "")
        .. (book.series_index and ('<meta name="calibre:series_index" content="' .. tostring(book.series_index) .. '"/>\n') or "")
        .. '<meta property="dcterms:modified">' .. os.date("!%Y-%m-%dT%H:%M:%SZ") .. "</meta>\n"
        .. "</metadata>\n<manifest>\n"
        .. '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\n'
        .. '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>\n'
        .. '<item id="css" href="style.css" media-type="text/css"/>\n'
        .. table.concat(manifest, "\n") .. "\n</manifest>\n"
        .. '<spine toc="ncx">\n' .. table.concat(spine, "\n") .. "\n</spine>\n</package>\n")
    z:close()
    os.remove(path)
    local ok, rerr = os.rename(tmp, path)
    if not ok then return nil, rerr end
    return true
end

return Epub
