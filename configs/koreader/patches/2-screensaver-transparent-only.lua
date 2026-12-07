-- Apply transparent screensaver background ("none") ONLY to explicit transparent*.png overlays.
-- All other wallpapers and book covers clear the screen and use an opaque background.

local Screensaver = require("ui/screensaver")
local orig_setup = Screensaver.setup

function Screensaver:setup(event, event_message)
    orig_setup(self, event, event_message)
    if self:modeIsImage() then
        local name = self.image_file and self.image_file:match("([^/]+)$") or ""
        if name:match("^transparent.*%.png$") then
            self.screensaver_background = "none"
        elseif self.screensaver_background == "none" or not self.screensaver_background then
            self.screensaver_background = "white"
        end
    end
end
