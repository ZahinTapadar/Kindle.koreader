--[[--
Streaming Pure-Lua CBZ (ZIP STORE + CRC32) builder for WeebCentral.
Streams entries directly to disk so RAM usage stays minimal on e-readers,
and embeds ComicInfo.xml metadata for KOReader / Bookshelf.
--]]--

local bit = require("bit")
local util = require("util")

local M = {}

local crc_table
local function initCrcTable()
    if crc_table then return end
    crc_table = {}
    for i = 0, 255 do
        local c = i
        for _j = 1, 8 do
            if bit.band(c, 1) ~= 0 then
                c = bit.bxor(bit.rshift(c, 1), 0xEDB88320)
            else
                c = bit.rshift(c, 1)
            end
        end
        crc_table[i] = c
    end
end

local function crc32(data)
    initCrcTable()
    local c = 0xFFFFFFFF
    for i = 1, #data do
        local b = string.byte(data, i)
        c = bit.bxor(bit.rshift(c, 8), crc_table[bit.band(bit.bxor(c, b), 0xFF)])
    end
    local res = bit.bxor(c, 0xFFFFFFFF)
    if res < 0 then res = res + 4294967296 end
    return res
end

local function u16(n)
    n = n % 65536
    return string.char(n % 256, math.floor(n / 256) % 256)
end

local function u32(n)
    n = n % 4294967296
    return string.char(
        n % 256,
        math.floor(n / 256) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 16777216) % 256
    )
end

function M.buildComicInfoXml(opts)
    local title = opts.title or ""
    local series = opts.series or title
    local writer = opts.author or ""
    local summary = opts.description or ""
    local genre = type(opts.tags) == "table" and table.concat(opts.tags, ", ") or (opts.tags or "")
    local number = opts.number and tostring(opts.number) or ""
    local page_count = opts.page_count and tostring(opts.page_count) or "0"
    local is_manga = (opts.manga_type == "Manhwa" or opts.manga_type == "Manhua") and "Yes" or "YesAndRightToLeft"

    return table.concat({
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n",
        "<ComicInfo xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\n",
        "  <Title>", util.htmlEscape(title), "</Title>\n",
        "  <Series>", util.htmlEscape(series), "</Series>\n",
        (number ~= "" and ("  <Number>" .. util.htmlEscape(number) .. "</Number>\n") or ""),
        (writer ~= "" and ("  <Writer>" .. util.htmlEscape(writer) .. "</Writer>\n") or ""),
        (summary ~= "" and ("  <Summary>" .. util.htmlEscape(summary) .. "</Summary>\n") or ""),
        (genre ~= "" and ("  <Genre>" .. util.htmlEscape(genre) .. "</Genre>\n") or ""),
        "  <PageCount>", page_count, "</PageCount>\n",
        "  <Manga>", is_manga, "</Manga>\n",
        "</ComicInfo>\n",
    })
end

--- Builds a CBZ at `out_path` from an array of { name = "...", data = "..." }.
function M.writeZip(out_path, entries)
    local tmp_path = out_path .. ".part"
    local f, err = io.open(tmp_path, "wb")
    if not f then
        return false, err
    end

    local central = {}
    local offset = 0

    for _i, entry in ipairs(entries) do
        local name = entry.name
        local data = entry.data or ""
        local crc = crc32(data)
        local len = #data

        local lfh = table.concat({
            "PK\3\4",
            u16(20),
            u16(0),
            u16(0), -- STORE
            u16(0),
            u16(0x5421),
            u32(crc),
            u32(len),
            u32(len),
            u16(#name),
            u16(0),
            name,
        })
        f:write(lfh)
        f:write(data)

        local cdh = table.concat({
            "PK\1\2",
            u16(20),
            u16(20),
            u16(0),
            u16(0),
            u16(0),
            u16(0x5421),
            u32(crc),
            u32(len),
            u32(len),
            u16(#name),
            u16(0),
            u16(0),
            u16(0),
            u16(0),
            u32(0),
            u32(offset),
            name,
        })
        central[#central + 1] = cdh
        offset = offset + #lfh + len
    end

    local cd_data = table.concat(central)
    local eocd = table.concat({
        "PK\5\6",
        u16(0),
        u16(0),
        u16(#entries),
        u16(#entries),
        u32(#cd_data),
        u32(offset),
        u16(0),
    })
    f:write(cd_data)
    f:write(eocd)
    f:close()
    os.rename(tmp_path, out_path)
    return true, nil
end

return M
