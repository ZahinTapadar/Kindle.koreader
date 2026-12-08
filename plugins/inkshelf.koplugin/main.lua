--[[--
InkShelf: a Mihon / LNReader style manga, manhwa and web-novel reader for
KOReader. Entry point: registers menu entries and reader hooks only; the
rest loads the first time you open it.

@module koplugin.InkShelf
]]

local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local InkShelf = WidgetContainer:extend{
    name = "inkshelf",
    is_doc_only = false,
}

local function plugin_dir()
    local src = debug.getinfo(1, "S").source
    return src:match("^@(.*)/[^/]*$") or "plugins/inkshelf.koplugin"
end

local function app()
    return require("inkshelf/app"):init(plugin_dir())
end

function InkShelf:init()
    Dispatcher:registerAction("inkshelf_show", { category = "none", event = "ShowInkShelf",
        title = _("InkShelf library"), general = true })
    Dispatcher:registerAction("inkshelf_next_chapter", { category = "none", event = "InkShelfNextChapter",
        title = _("InkShelf: next chapter"), reader = true })
    self.ui.menu:registerToMainMenu(self)
end

function InkShelf:addToMainMenu(menu_items)
    if self.ui.document then
        menu_items.inkshelf = {
            text = _("InkShelf"),
            sorting_hint = "search",
            sub_item_table = {
                { text = _("Open library"), callback = function() self:onShowInkShelf() end },
                {
                    text = _("Next chapter"),
                    enabled_func = function() return self:currentChapter() ~= nil end,
                    callback = function() self:onInkShelfNextChapter() end,
                },
                {
                    text = _("Mark this chapter as read"),
                    enabled_func = function() return self:currentChapter() ~= nil end,
                    callback = function()
                        local rec, ch = self:currentChapter()
                        if rec then app():markRead(rec, ch) end
                        UIManager:show(InfoMessage:new{ text = _("Marked as read."), timeout = 1 })
                    end,
                },
            },
        }
    else
        menu_items.inkshelf = {
            text = _("InkShelf (manga & novels)"),
            sorting_hint = "search",
            callback = function() self:onShowInkShelf() end,
        }
    end
end

function InkShelf:onShowInkShelf()
    local a = app()
    if a.store:getSetting("classic_ui", false) then
        UIManager:show(require("inkshelf/browser"):new{})
    else
        UIManager:show(require("inkshelf/shelf"):new{})
    end
    return true
end

--- Returns series record and chapter if the open document is an InkShelf chapter.
function InkShelf:currentChapter()
    local doc = self.ui and self.ui.document
    if not doc or not doc.file then return nil end
    if self._chapter_file ~= doc.file then
        self._chapter_file = doc.file
        local rec, ch = app():chapterForFile(doc.file)
        self._chapter = rec and { rec, ch } or false
    end
    if self._chapter then return self._chapter[1], self._chapter[2] end
end

function InkShelf:onReaderReady()
    local rec, ch = self:currentChapter()
    if rec then
        local a = app()
        a.store:addHistory(rec, ch)
        a.store:saveSeries(rec)
    end
end

function InkShelf:onInkShelfNextChapter()
    local rec, ch = self:currentChapter()
    if not rec then
        UIManager:show(InfoMessage:new{ text = _("This book is not an InkShelf chapter."), timeout = 2 })
        return true
    end
    local a = app()
    a:markRead(rec, ch)
    a:openNext(rec, ch)
    return true
end

function InkShelf:onEndOfBook()
    local rec, ch = self:currentChapter()
    if not rec then return end
    local a = app()
    a:markRead(rec, ch)
    if not a.store:getSetting("auto_next", true) then return end
    -- KOReader's own "open next file" already walks our numbered files.
    if G_reader_settings:readSetting("end_document_action") == "next_file" then return end
    if not a.store:nextChapter(rec, ch.id) then return end
    UIManager:nextTick(function()
        local top = UIManager:getTopmostVisibleWidget()
        if top and top.name == "end_document" then UIManager:close(top) end
        a:openNext(rec, ch)
    end)
end

function InkShelf:onCloseDocument()
    local rec, ch = self:currentChapter()
    if not rec then return end
    -- count a chapter as read when closed on its last page
    local ok, finished = pcall(function()
        local doc = self.ui.document
        local total = doc:getPageCount()
        local cur
        if self.ui.paging then cur = self.ui.paging.current_page else cur = doc:getCurrentPage() end
        return cur and total and cur >= total
    end)
    if ok and finished then app():markRead(rec, ch) end
    self._chapter_file, self._chapter = nil, nil
end

return InkShelf
