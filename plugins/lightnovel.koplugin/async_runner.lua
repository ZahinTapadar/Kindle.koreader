--[[--
Non-blocking subprocess task runner for KOReader plugins (inspired by Z-Library's AsyncHelper).
Runs network/blocking work inside ffiUtil.runInSubProcess so touch input and page turns
never freeze on the main UI thread, with session-based cancellation when pages change.
--]]--

local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local buffer = require("string.buffer")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local time = require("ui/time")

local AsyncRunner = {}

local function safeCall(tag, fn, ...)
    if type(fn) ~= "function" then return true, nil end
    local ok, res = pcall(fn, ...)
    if not ok then
        logger.err("[AsyncRunner]", tag, tostring(res))
    end
    return ok, res
end

local function reapChild(pid, fd, retries)
    local count = 0
    local function step()
        count = count + 1
        if ffiUtil.isSubProcessDone(pid) then
            if fd then ffiUtil.readAllFromFD(fd) end
        elseif count >= (retries or 4) then
            ffiUtil.terminateSubProcess(pid)
            UIManager:scheduleIn(1, function()
                if ffiUtil.isSubProcessDone(pid) and fd then
                    ffiUtil.readAllFromFD(fd)
                end
            end)
        else
            if fd and ffiUtil.getNonBlockingReadSize(fd) ~= 0 then
                ffiUtil.readAllFromFD(fd)
                fd = nil
            end
            UIManager:scheduleIn(2, step)
        end
    end
    step()
end

local Channel = {}
Channel.__index = Channel

function Channel:new(name, max_workers, on_drain)
    return setmetatable({
        name = name or "worker",
        max_workers = max_workers or 2,
        active_workers = 0,
        session = 0,
        queue = {},
        on_drain = on_drain,
    }, self)
end

function Channel:clear()
    self.session = self.session + 1
    self.queue = {}
end

function Channel:push(fn, callback, opts)
    opts = opts or {}
    local node = {
        fn = fn,
        callback = callback,
        timeout = opts.timeout or 20,
        session = self.session,
    }
    if opts.front then
        table.insert(self.queue, 1, node)
    else
        self.queue[#self.queue + 1] = node
    end
    if self.active_workers < self.max_workers then
        self:_next()
    end
end

function Channel:_next()
    if #self.queue == 0 or self.active_workers >= self.max_workers then return end
    local task = table.remove(self.queue, 1)
    if task.session ~= self.session then
        if #self.queue > 0 then UIManager:nextTick(function() self:_next() end) end
        return
    end

    self.active_workers = self.active_workers + 1
    if self.active_workers == 1 then
        pcall(Device.enableCPUCores, Device, 2)
    end

    local started = time.now()
    local pid, read_fd

    local function finish(ok, r1, r2)
        if task.session == self.session and task.callback then
            safeCall("callback", task.callback, ok, r1, r2)
        end
        self.active_workers = math.max(0, self.active_workers - 1)
        if #self.queue == 0 and self.active_workers == 0 then
            pcall(Device.enableCPUCores, Device, 1)
            if self.on_drain and task.session == self.session then
                UIManager:nextTick(function()
                    if #self.queue == 0 and self.active_workers == 0 then
                        safeCall("on_drain", self.on_drain)
                    end
                end)
            end
        else
            UIManager:nextTick(function() self:_next() end)
        end
    end

    pid, read_fd = ffiUtil.runInSubProcess(function(_pid, write_fd)
        local job_ok, r1, r2 = pcall(task.fn)
        local ok_enc, payload = pcall(buffer.encode, {
            ok = job_ok,
            r1 = r1,
            r2 = r2,
        })
        if not ok_enc or not payload then
            payload = buffer.encode({ ok = false, r1 = "Serialization failed: " .. tostring(payload) }) or ""
        end
        ffiUtil.writeToFD(write_fd, payload, true)
    end, true)

    if not pid then
        finish(false, "Failed to start background worker")
        return
    end

    local chunks = {}
    local function poll()
        local elapsed = tonumber(time.to_s(time.since(started))) or 0
        if task.timeout and elapsed >= task.timeout then
            ffiUtil.terminateSubProcess(pid)
            reapChild(pid, read_fd, 4)
            finish(false, "Timed out after " .. tostring(task.timeout) .. "s")
            return
        end

        if read_fd and ffiUtil.getNonBlockingReadSize(read_fd) > 0 then
            local data = ffiUtil.readAllFromFD(read_fd)
            read_fd = nil
            if data and #data > 0 then chunks[#chunks + 1] = data end
        end

        if ffiUtil.isSubProcessDone(pid) then
            if read_fd then
                local rest = ffiUtil.readAllFromFD(read_fd)
                read_fd = nil
                if rest and #rest > 0 then chunks[#chunks + 1] = rest end
            end
            local raw = table.concat(chunks)
            if #raw == 0 then
                finish(false, "Empty worker response")
                return
            end
            local ok_dec, decoded = pcall(buffer.decode, raw)
            if not ok_dec or type(decoded) ~= "table" then
                finish(false, "Malformed worker response")
                return
            end
            finish(decoded.ok, decoded.r1, decoded.r2)
            return
        end

        UIManager:scheduleIn(0.08, poll)
    end
    UIManager:scheduleIn(0.08, poll)
end

AsyncRunner.Channel = Channel

--- Run a single async foreground task with a non-blocking InfoMessage banner.
function AsyncRunner.run(opts)
    local msg
    if opts.message then
        msg = InfoMessage:new{ text = opts.message }
        UIManager:show(msg)
        UIManager:forceRePaint()
    end

    local ch = Channel:new(opts.name or "task", 1)
    ch:push(opts.work, function(ok, r1, r2)
        if msg then UIManager:close(msg) end
        if opts.on_done then
            safeCall("on_done", opts.on_done, ok, r1, r2)
        end
    end, { timeout = opts.timeout or 45 })
    return ch
end

return AsyncRunner
