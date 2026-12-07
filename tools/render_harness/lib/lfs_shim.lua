-- Stand-in for KOReader's libs/libkoreader-lfs (an ARM .so on the Kindle),
-- built on Homebrew's luv (brew install luv). Only the calls the frontend,
-- Bookshelf and Simple UI make.
package.cpath = "/opt/homebrew/lib/lua/5.1/?.so;" .. package.cpath
local uv = require("luv")

local lfs = {}
local MODE = { file = "file", directory = "directory", link = "link" }

local function attrs(path, want, stat)
    local st, err = stat(path)
    if not st then return nil, err end
    local t = {
        mode = MODE[st.type] or st.type, size = st.size,
        modification = st.mtime.sec, access = st.atime.sec, change = st.ctime.sec,
        dev = st.dev, ino = st.ino, nlink = st.nlink, uid = st.uid, gid = st.gid,
        blocks = st.blocks, blksize = st.blksize,
    }
    if type(want) == "string" then return t[want] end
    return t
end

function lfs.attributes(path, want) return attrs(path, want, uv.fs_stat) end
function lfs.symlinkattributes(path, want) return attrs(path, want, uv.fs_lstat) end

function lfs.dir(path)
    local req = assert(uv.fs_scandir(path))
    local pre = { ".", ".." }
    return function()
        if #pre > 0 then return table.remove(pre, 1) end
        return (uv.fs_scandir_next(req))
    end
end

function lfs.mkdir(path)
    local ok, err = uv.fs_mkdir(path, tonumber("755", 8))
    if ok then return true end
    return nil, err
end

function lfs.rmdir(path)
    local ok, err = uv.fs_rmdir(path)
    if ok then return true end
    return nil, err
end

function lfs.currentdir() return uv.cwd() end
function lfs.chdir(path) return uv.chdir(path) end

function lfs.touch(path, atime, mtime)
    local now = os.time()
    local ok, err = uv.fs_utime(path, atime or now, mtime or atime or now)
    if ok then return true end
    return nil, err
end

return lfs
