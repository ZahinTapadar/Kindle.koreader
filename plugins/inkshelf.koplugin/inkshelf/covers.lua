--[[--
Cover thumbnails: one small image file per series, named after the series
key, kept in settings/inkshelf/covers. Fetched only while InkShelf is
already online (opening or refreshing a series, browsing a source), never
in the background. Unused covers are pruned so the folder stays small.
]]

local Http = require("inkshelf/http")
local Util = require("inkshelf/util")

local Covers = { dir = nil, max_files = 400 }

local EXTS = { "jpg", "png", "webp", "gif" }

local function sniff(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(12) or ""
    f:close()
    local b1, b2 = head:byte(1, 2)
    if b1 == 0xFF and b2 == 0xD8 then return "jpg" end
    if b1 == 0x89 and b2 == 0x50 then return "png" end
    if head:sub(1, 3) == "GIF" then return "gif" end
    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then return "webp" end
    return nil
end

function Covers.init(dir)
    Covers.dir = dir
    Util.mkdirp(dir)
    return Covers
end

local MAX_COVER_W = 240

local function shrink_to_png(src_path, dst_png)
    local ok_ri, RenderImage = pcall(require, "ui/renderimage")
    if not ok_ri or not RenderImage then return false end
    local ok, res = pcall(function()
        local bb = RenderImage:renderImageFile(src_path, false, nil, nil)
        if not bb then return false end
        local w, h = bb:getWidth(), bb:getHeight()
        if not w or not h or w <= 0 or h <= 0 or (w * h) > 20e6 then
            bb:free()
            return false
        end
        if w > MAX_COVER_W then
            local nh = math.max(1, math.floor(h * MAX_COVER_W / w + 0.5))
            local scaled = RenderImage:scaleBlitBuffer(bb, MAX_COVER_W, nh, true)
            if scaled and scaled ~= bb then bb:free(); bb = scaled end
        end
        local okw = bb:writePNG(dst_png)
        bb:free()
        return okw ~= false and (Util.fileSize(dst_png) or 0) > 100
    end)
    if ok and res then return true end
    os.remove(dst_png)
    return false
end

local function base(key) return Covers.dir .. "/" .. Util.hash(key) end

--- Path of the cached cover for a series key, or nil.
function Covers.file(key)
    if not Covers.dir or not key then return nil end
    local b = base(key)
    for _, ext in ipairs(EXTS) do
        local p = b .. "." .. ext
        if Util.exists(p) then
            -- Re-save older oversized or .webp covers once as lightweight PNGs so PW3 ImageCache stays happy.
            if (ext == "webp" or (Util.fileSize(p) or 0) > 180 * 1024) and shrink_to_png(p, b .. ".png.tmp") then
                local final_png = b .. ".png"
                if p ~= final_png then os.remove(p) else os.remove(final_png) end
                os.rename(b .. ".png.tmp", final_png)
                return final_png
            end
            return p
        end
    end
    return nil
end

--- Downloads a cover if it isn't cached yet. Call only while online.
function Covers.fetch(key, url, headers)
    if not Covers.dir or not key or type(url) ~= "string" or url == "" then return nil end
    local have = Covers.file(key)
    if have then return have end
    local tmp = base(key) .. ".tmp"
    local ok = Http.download(url, tmp, { headers = headers })
    if not ok then os.remove(tmp); return nil end
    local ext = sniff(tmp)
    if not ext or (Util.fileSize(tmp) or 0) > 2 * 1024 * 1024 then os.remove(tmp); return nil end
    if ext == "webp" or (Util.fileSize(tmp) or 0) > 120 * 1024 then
        local png_tmp = base(key) .. ".png.tmp"
        if shrink_to_png(tmp, png_tmp) then
            os.remove(tmp)
            local final_png = base(key) .. ".png"
            os.remove(final_png)
            os.rename(png_tmp, final_png)
            return final_png
        end
        os.remove(png_tmp)
    end
    local final = base(key) .. "." .. ext
    os.rename(tmp, final)
    return final
end

--- Fetches covers for a list of { key=, url= } (at most `limit`).
-- `progress(i, n)` may return false to stop.
function Covers.fetchMany(list, limit, headers_for, progress)
    local todo = {}
    for _, e in ipairs(list) do
        if e.key and e.url and not Covers.file(e.key) then todo[#todo + 1] = e end
        if limit and #todo >= limit then break end
    end
    for i, e in ipairs(todo) do
        if progress and progress(i, #todo) == false then break end
        Covers.fetch(e.key, e.url, headers_for and headers_for(e))
    end
    return #todo
end

--- Removes the oldest covers of series not in `keep` (set of keys) once the
-- folder holds more than max_files.
function Covers.prune(keep)
    local lfs = Util.lfs
    if not Covers.dir or not lfs then return end
    local keep_names = {}
    for key in pairs(keep or {}) do keep_names[Util.hash(key)] = true end
    local files = {}
    for name in lfs.dir(Covers.dir) do
        local stem = name:match("^(.+)%.%w+$")
        if stem and not keep_names[stem] then
            local p = Covers.dir .. "/" .. name
            files[#files + 1] = { p = p, t = lfs.attributes(p, "modification") or 0 }
        end
    end
    local total = #files
    for _ in pairs(keep_names) do total = total + 1 end
    if total <= Covers.max_files then return end
    table.sort(files, function(a, b) return a.t < b.t end)
    for i = 1, math.min(#files, total - Covers.max_files) do os.remove(files[i].p) end
end

return Covers
