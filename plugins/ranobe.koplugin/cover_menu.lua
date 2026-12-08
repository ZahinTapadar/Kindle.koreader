--[[--
Async Cover-aware Menu widget (Z-Library style).
Runs cover downloads off the main UI thread via AsyncRunner (ffiUtil.runInSubProcess)
with 2 concurrent workers, instant page-turn cancellation on fast flips, in-memory
path caching, and debounced e-ink repaints.
--]]--

local AsyncRunner = require("async_runner")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local Screen = require("device").screen
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")

local CoverMenu = Menu:extend{
    show_cover = false,
    cover_loader = nil,
    _channel = nil,
    _refresh_cb = nil,
    _failed_keys = nil,
    _path_cache = nil,
    _queued_keys = nil,
    _active_page = nil,
    _dirty_pending = false,
    _is_closed = false,
}

local function getKey(item)
    return item.id or item.series_id or item.slug or item.series_name
end

local function getArg(item)
    return item.cover_url or item.first_file
end

local function getLabel(item)
    return item.title or item.series_name or item.text
end

function CoverMenu:init()
    self._is_closed = false
    self._failed_keys = {}
    self._path_cache = {}
    self._queued_keys = {}
    self._active_page = nil
    self._dirty_pending = false
    if self.show_cover then
        self.items_per_page = self.items_per_page or 6
    else
        self.items_per_page = self.items_per_page or 12
    end
    Menu.init(self)
end

function CoverMenu:stopBackgroundFetch()
    if self._refresh_cb then
        UIManager:unschedule(self._refresh_cb)
        self._refresh_cb = nil
    end
    self._dirty_pending = false
    self._queued_keys = {}
    if self._channel then
        self._channel:clear()
    end
end

function CoverMenu:onCloseWidget()
    self._is_closed = true
    self:stopBackgroundFetch()
    if self.item_table then
        for _i, item in ipairs(self.item_table) do
            if item.state and item.state.free then
                pcall(item.state.free, item.state)
            end
            item.state = nil
        end
    end
    if Menu.onCloseWidget then
        Menu.onCloseWidget(self)
    end
end

local function makePlaceholder(label, cw, ch)
    local border = Size.border.thin
    local in_w, in_h = math.max(10, cw - 2 * border), math.max(10, ch - 2 * border)
    local first = (label or "?"):match("[%w]") or "?"
    return FrameContainer:new{
        width = cw,
        height = ch,
        bordersize = border,
        margin = 0,
        padding = 0,
        CenterContainer:new{
            dimen = Geom:new{ w = in_w, h = in_h },
            TextBoxWidget:new{
                text = first:upper(),
                face = Font:getFace("cfont", math.floor(math.min(in_w * 0.55, in_h * 0.45))),
                bold = true,
                width = in_w,
                alignment = "center",
            },
        },
    }
end

local function makeCoverWidget(path, cw, ch)
    return CenterContainer:new{
        dimen = Geom:new{ w = cw, h = ch },
        ImageWidget:new{
            file = path,
            width = cw,
            height = ch,
            scale_factor = 0,
            file_do_cache = true,
            alpha = false,
            use_legacy_image_scaling = true,
        },
    }
end

function CoverMenu:_scheduleCoalescedRefresh(page_num)
    if self._is_closed or self._refresh_cb then return end
    self._dirty_pending = true
    local cb
    cb = function()
        self._refresh_cb = nil
        if self._is_closed or not self._dirty_pending or (self.page or 1) ~= page_num then
            return
        end
        self._dirty_pending = false
        self:_applyPageStates(false)
        Menu.updateItems(self, nil, true)
        UIManager:setDirty(self, "ui")
    end
    self._refresh_cb = cb
    UIManager:scheduleIn(0.15, cb)
end

function CoverMenu:_applyPageStates(enqueue_missing)
    local row_h = (self.item_dimen and self.item_dimen.h) or Screen:scaleBySize(110)
    local ch = math.max(Screen:scaleBySize(64), row_h - 2 * Size.line.medium)
    local cw = math.floor(ch * 2 / 3)
    self.state_w = cw + 4 * Size.padding.small

    local perpage = self.perpage or self.items_per_page or 6
    local current_page = self.page or 1
    local offset = (current_page - 1) * perpage
    local to_fetch = {}

    for idx = 1, perpage do
        local item = self.item_table[offset + idx]
        local key = item and getKey(item)
        if item and key then
            local cached = self._path_cache[key]
            if cached == nil then
                cached = self.cover_loader.getCachedCover(key) or false
                if cached then
                    self._path_cache[key] = cached
                end
            end

            if cached then
                if item._state_kind ~= "cover" or item._state_key ~= key then
                    if item.state and item.state.free then
                        pcall(item.state.free, item.state)
                    end
                    item.state = makeCoverWidget(cached, cw, ch)
                    item._state_kind = "cover"
                    item._state_key = key
                end
            else
                if not item.state or item._state_key ~= key then
                    if item.state and item.state.free then
                        pcall(item.state.free, item.state)
                    end
                    item.state = makePlaceholder(getLabel(item), cw, ch)
                    item._state_kind = "placeholder"
                    item._state_key = key
                end
                if enqueue_missing and not self._failed_keys[key] and not self._queued_keys[key] then
                    to_fetch[#to_fetch + 1] = {
                        key = key,
                        arg = getArg(item),
                    }
                end
            end
        end
    end

    if enqueue_missing and #to_fetch > 0 and NetworkMgr:isConnected() and not self._is_closed then
        local loader = self.cover_loader
        if not self._channel then
            self._channel = AsyncRunner.Channel:new("covers", 2, function()
                if not self._is_closed and self._dirty_pending then
                    if self._refresh_cb then
                        UIManager:unschedule(self._refresh_cb)
                        self._refresh_cb = nil
                    end
                    self._dirty_pending = false
                    self:_applyPageStates(false)
                    Menu.updateItems(self, nil, true)
                    UIManager:setDirty(self, "ui")
                end
            end)
        end
        for _i, job in ipairs(to_fetch) do
            self._queued_keys[job.key] = true
            self._channel:push(function()
                return loader.fetchCover(job.key, job.arg)
            end, function(ok, res, extra)
                self._queued_keys[job.key] = nil
                local path = type(res) == "table" and res.path or res
                local meta = type(res) == "table" and res.meta or extra
                if ok and type(path) == "string" and path ~= "" then
                    self._path_cache[job.key] = path
                    if meta and loader.onCoverMeta then
                        pcall(loader.onCoverMeta, job.key, meta)
                    end
                    if not self._is_closed and (self.page or 1) == current_page then
                        self:_scheduleCoalescedRefresh(current_page)
                    end
                else
                    self._failed_keys[job.key] = true
                end
            end, { timeout = 16 })
        end
    end
end

function CoverMenu:updateItems(select_number, no_recalculate_dimen)
    if self.show_cover and self.item_table and self.cover_loader then
        local current_page = self.page or 1
        if self._active_page ~= current_page then
            -- Cancel queued covers from previous page immediately on fast page flips
            self:stopBackgroundFetch()
            self._active_page = current_page
        end
        self:_applyPageStates(true)
    else
        self:stopBackgroundFetch()
        if self.item_table then
            for _i, item in ipairs(self.item_table) do
                if item.state then
                    if item.state.free then pcall(item.state.free, item.state) end
                    item.state = nil
                    item._state_kind = nil
                end
            end
        end
        self.state_w = 0
    end

    return Menu.updateItems(self, select_number, no_recalculate_dimen)
end

return CoverMenu
