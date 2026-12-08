--[[--
Small filesystem / serialization helpers shared by InkShelf modules.
Works on KOReader (via its bundled LuaFileSystem) and on plain LuaJIT.
]]

local Util = {}

local lfs
do
    local ok, m = pcall(require, "libs/libkoreader-lfs")
    if not ok then ok, m = pcall(require, "lfs") end
    if ok then lfs = m end
end
Util.lfs = lfs

function Util.exists(path)
    if lfs then return lfs.attributes(path, "mode") ~= nil end
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return os.execute("test -e '" .. path:gsub("'", "'\\''") .. "'") == 0
end

function Util.isDir(path)
    if lfs then return lfs.attributes(path, "mode") == "directory" end
    return os.execute("test -d '" .. path:gsub("'", "'\\''") .. "'") == 0
end

function Util.fileSize(path)
    if lfs then return lfs.attributes(path, "size") end
    local f = io.open(path, "rb")
    if not f then return nil end
    local n = f:seek("end"); f:close()
    return n
end

function Util.mkdirp(path)
    if Util.isDir(path) then return true end
    if lfs then
        local acc = path:sub(1, 1) == "/" and "" or "."
        for part in path:gmatch("[^/]+") do
            acc = acc .. "/" .. part
            if not Util.isDir(acc) then
                local ok, err = lfs.mkdir(acc)
                if not ok and not Util.isDir(acc) then return nil, err end
            end
        end
        return true
    end
    os.execute("mkdir -p '" .. path:gsub("'", "'\\''") .. "'")
    return Util.isDir(path)
end

--- Lists the plain files in a directory (names only, unsorted).
function Util.listDir(path)
    local out = {}
    if lfs then
        local ok, iter, dir_obj = pcall(lfs.dir, path)
        if not ok then return out end
        for name in iter, dir_obj do
            if name ~= "." and name ~= ".." then out[#out + 1] = name end
        end
        return out
    end
    local p = io.popen("ls -1A '" .. path:gsub("'", "'\\''") .. "' 2>/dev/null")
    for line in p:lines() do out[#out + 1] = line end
    p:close()
    return out
end

--- Removes a directory tree (only used on InkShelf's own folders).
function Util.rmtree(path)
    if not Util.exists(path) then return true end
    if Util.isDir(path) then
        for _, name in ipairs(Util.listDir(path)) do
            Util.rmtree(path .. "/" .. name)
        end
        if lfs then return lfs.rmdir(path) end
        return os.remove(path)
    end
    return os.remove(path)
end

function Util.dirname(path) return path:match("^(.*)/[^/]*$") or "." end
function Util.basename(path) return path:match("([^/]*)$") end

function Util.readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a"); f:close()
    return s
end

--- Writes atomically (tmp file + rename) so a crash never leaves half a file.
function Util.writeFile(path, data)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return nil, err end
    f:write(data); f:close()
    os.remove(path)
    return os.rename(tmp, path)
end

-- Characters that FAT32 (Kindle's /mnt/us) and most filesystems reject.
function Util.safeName(s, maxlen)
    s = tostring(s or "untitled")
    s = s:gsub("[%c<>:\"/\\|%?%*]", " "):gsub("%s+", " "):gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    maxlen = maxlen or 80
    if #s > maxlen then
        -- cut on a UTF-8 boundary
        local cut = maxlen
        while cut > 0 and (s:byte(cut + 1) or 0) >= 0x80 and (s:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
        s = s:sub(1, cut):gsub("[%s%.]+$", "")
    end
    if s == "" then s = "untitled" end
    return s
end

--- Short stable hash (djb2) for file names derived from ids.
function Util.hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

---------------------------------------------------------------------------
-- Lua table serialization (data only: strings, numbers, booleans, tables)
---------------------------------------------------------------------------
local function ser(v, out, indent)
    local t = type(v)
    if t == "string" then out[#out + 1] = string.format("%q", v)
    elseif t == "number" or t == "boolean" then out[#out + 1] = tostring(v)
    elseif t == "table" then
        out[#out + 1] = "{\n"
        local pad = indent .. "  "
        local n = #v
        for i = 1, n do
            out[#out + 1] = pad; ser(v[i], out, pad); out[#out + 1] = ",\n"
        end
        local keys = {}
        for k in pairs(v) do
            if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            local x = v[k]
            local tx = type(x)
            if tx == "string" or tx == "number" or tx == "boolean" or tx == "table" then
                out[#out + 1] = pad .. "["
                ser(k, out, pad)
                out[#out + 1] = "] = "
                ser(x, out, pad)
                out[#out + 1] = ",\n"
            end
        end
        out[#out + 1] = indent .. "}"
    else
        out[#out + 1] = "nil"
    end
end

function Util.serialize(v)
    local out = { "return " }
    ser(v, out, "")
    out[#out + 1] = "\n"
    return table.concat(out)
end

--- Loads a file written by Util.serialize in an empty sandbox.
function Util.loadData(path)
    local s = Util.readFile(path)
    if not s then return nil end
    local chunk = loadstring and loadstring(s, "=" .. path) or load(s, "=" .. path)
    if not chunk then return nil end
    if setfenv then setfenv(chunk, {}) end
    local ok, v = pcall(chunk)
    if ok and type(v) == "table" then return v end
    return nil
end

function Util.saveData(path, v)
    return Util.writeFile(path, Util.serialize(v))
end

--- First UTF-8 character of s (skipping leading spaces and punctuation).
function Util.firstChar(s)
    s = tostring(s or ""):gsub("^[%s%p]+", "")
    return s:match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
end

function Util.trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Formats a chapter number like 12, 12.5 without trailing zeros.
function Util.fmtNum(n)
    if not n then return nil end
    if n == math.floor(n) then return string.format("%d", n) end
    return (string.format("%.2f", n):gsub("0+$", ""))
end

function Util.shallowCopy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

function Util.startsWith(s, prefix)
    s, prefix = tostring(s or ""), tostring(prefix or "")
    return s:sub(1, #prefix) == prefix
end

function Util.endsWith(s, suffix)
    s, suffix = tostring(s or ""), tostring(suffix or "")
    return suffix == "" or s:sub(-#suffix) == suffix
end

function Util.urlDecode(s)
    return (tostring(s or ""):gsub("+", " "):gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

return Util
