--[[--
Keep `percent_finished` updated even when KOReader's ReaderFooter is disabled.
When `footer.disabled = true`, `ReaderFooter:init()` returns early via
`disableFooter()`, leaving `self.pages = nil` and `onReaderReady` as a no-op.
As a result `onPageUpdate`/`onPosUpdate` never set `self.percent_finished`,
and `ReaderRolling`/`ReaderPaging:onSaveSettings()` writes `nil` to sidecars.
--]]

local BookList = require("ui/widget/booklist")
local ReaderFooter = require("apps/reader/modules/readerfooter")

local orig_disableFooter = ReaderFooter.disableFooter

local function updateBookPercent(rf)
    local ui = rf.ui
    local doc = ui and ui.document
    if not doc then return end
    if not rf.pages or rf.pages <= 0 then
        rf.pages = doc:getPageCount()
    end
    if not rf.pageno and ui.getCurrentPage then
        rf.pageno = ui:getCurrentPage()
    end
    if rf.pages and rf.pages > 0 and rf.pageno then
        rf.percent_finished = rf:getBookProgress()
        if doc.file then
            BookList.setBookInfoCacheProperty(doc.file, "percent_finished", rf.percent_finished)
        end
    end
end

function ReaderFooter:disableFooter()
    orig_disableFooter(self)
    self.setTocMarkers = function() end
    local ui = self.ui
    if ui and ui.document and ui.document.info and ui.document.info.has_pages then
        self.pages = ui.document:getPageCount()
    end
    self.onReaderReady = function(rf)
        if rf.ui and rf.ui.rolling and rf.ui.document then
            rf.pages = rf.ui.document:getPageCount()
        end
        updateBookPercent(rf)
    end
    self.onSaveSettings = function(rf)
        updateBookPercent(rf)
    end
end
