--[[--
Minimal streaming ZIP writer (STORE method, no compression).

Used to build CBZ (manga) and EPUB (novels). Images are already
compressed, and storing avoids burning the e-reader's slow CPU. Entries are
written one at a time, so only one page is held in RAM.

    local z = Zip.new(path)
    z:add("mimetype", "application/epub+zip")
    z:add("0001.jpg", data)
    z:close()
]]

local bit = require("bit")
local band, bxor, rshift = bit.band, bit.bxor, bit.rshift

local Zip = {}
Zip.__index = Zip

local crc_table = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)) else c = rshift(c, 1) end
    end
    crc_table[i] = c
end

local has_ffi, ffi = pcall(require, "ffi")

local function crc32(s)
    local crc = 0xFFFFFFFF
    local n = #s
    if has_ffi then
        local p = ffi.cast("const uint8_t *", s)
        for i = 0, n - 1 do
            crc = bxor(rshift(crc, 8), crc_table[band(bxor(crc, p[i]), 0xFF)])
        end
    else
        local byte = string.byte
        for i = 1, n do
            crc = bxor(rshift(crc, 8), crc_table[band(bxor(crc, byte(s, i)), 0xFF)])
        end
    end
    crc = bxor(crc, 0xFFFFFFFF)
    if crc < 0 then crc = crc + 4294967296 end
    return crc
end
Zip.crc32 = crc32

local function u16(n) return string.char(n % 256, math.floor(n / 256) % 256) end
local function u32(n)
    return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end

local function dos_time(t)
    local d = os.date("*t", t or os.time())
    local time = math.floor(d.sec / 2) + d.min * 32 + d.hour * 2048
    local date = d.day + d.month * 32 + math.max(d.year - 1980, 0) * 512
    return time, date
end

function Zip.new(path)
    local f, err = io.open(path, "wb")
    if not f then return nil, err end
    local time, date = dos_time()
    return setmetatable({ f = f, path = path, offset = 0, entries = {}, time = time, date = date }, Zip)
end

function Zip:add(name, data)
    local crc, size = crc32(data), #data
    local header = "PK\3\4" .. u16(20) .. u16(0x0800) .. u16(0) -- version, flags (UTF-8 names), store
        .. u16(self.time) .. u16(self.date) .. u32(crc) .. u32(size) .. u32(size)
        .. u16(#name) .. u16(0) .. name
    self.f:write(header)
    self.f:write(data)
    self.entries[#self.entries + 1] = { name = name, crc = crc, size = size, offset = self.offset }
    self.offset = self.offset + #header + size
    return true
end

function Zip:close()
    local cd_start, parts = self.offset, {}
    for _, e in ipairs(self.entries) do
        parts[#parts + 1] = "PK\1\2" .. u16(20) .. u16(20) .. u16(0x0800) .. u16(0)
            .. u16(self.time) .. u16(self.date) .. u32(e.crc) .. u32(e.size) .. u32(e.size)
            .. u16(#e.name) .. u16(0) .. u16(0) .. u16(0) .. u16(0) .. u32(0) .. u32(e.offset) .. e.name
    end
    local cd = table.concat(parts)
    self.f:write(cd)
    self.f:write("PK\5\6" .. u16(0) .. u16(0) .. u16(#self.entries) .. u16(#self.entries)
        .. u32(#cd) .. u32(cd_start) .. u16(0))
    self.f:close()
    self.f = nil
    return true
end

--- Closes and deletes an unfinished archive.
function Zip:abort()
    if self.f then self.f:close(); self.f = nil end
    os.remove(self.path)
end

return Zip
