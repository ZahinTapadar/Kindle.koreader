--[[--
Optional page optimisation, run while a manga chapter downloads
(KOReader only; uses its MuPDF/BlitBuffer image code).

* Long-strip pages (manhwa/webtoons: images many screens tall) are cut
  into screen-shaped slices, so each slice fills a page instead of being
  shrunk to an unreadable sliver.
* Optionally every page is scaled to the screen width and stored as
  8-bit grayscale PNG: smaller files and faster page turns on e-ink.

Any failure returns nil and the original image is kept.
]]

local ImageOpt = {}

local MAX_PIXELS = 24e6 -- skip anything huge to stay safe on 512 MB devices

--- settings: { split = bool, downscale = bool, screen_w, screen_h, tmp_dir }
function ImageOpt.new(settings)
    local ok_ri, RenderImage = pcall(require, "ui/renderimage")
    local ok_bb, Blitbuffer = pcall(require, "ffi/blitbuffer")
    if not (ok_ri and ok_bb) then return nil end
    local self = { s = settings }

    local function write_png(bb)
        local tmp = settings.tmp_dir .. "/slice.png"
        local okw = bb:writePNG(tmp)
        if okw == false then return nil end
        local f = io.open(tmp, "rb")
        if not f then return nil end
        local data = f:read("*a"); f:close()
        os.remove(tmp)
        return data
    end

    function self.process(data, rec)
        local s = self.s
        if not s.split and not s.downscale then return nil end
        local ok, result = pcall(function()
            local bb = RenderImage:renderImageData(data, #data, false)
            if not bb then return nil end
            local w, h = bb:getWidth(), bb:getHeight()
            local tall = h / w > math.max(2.0, (s.screen_h / s.screen_w) * 1.4)
            local want_split = s.split and (tall or (rec and rec.long_strip and h / w > 1.6))
            if (not want_split and not s.downscale) or w * h > MAX_PIXELS then
                bb:free()
                return nil
            end
            -- grayscale copy, then scale to screen width (never upscale)
            local g = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
            g:blitFrom(bb)
            bb:free()
            local tw = math.min(w, s.screen_w)
            local th = math.floor(h * tw / w + 0.5)
            if tw < w then g = RenderImage:scaleBlitBuffer(g, tw, th, true) end
            local parts = {}
            if want_split then
                local slice_h = math.floor(tw * s.screen_h / s.screen_w)
                local y = 0
                while y < th do
                    local hh = math.min(slice_h, th - y)
                    -- fold a tiny remainder into the previous slice
                    if th - (y + hh) > 0 and th - (y + hh) < slice_h * 0.2 then hh = th - y end
                    local png = write_png(g:viewport(0, y, tw, hh))
                    if not png then g:free(); return nil end
                    parts[#parts + 1] = { ext = "png", data = png }
                    y = y + hh
                end
            else
                local png = write_png(g)
                if not png then g:free(); return nil end
                parts[1] = { ext = "png", data = png }
            end
            g:free()
            return parts
        end)
        if ok then return result end
        return nil
    end
    return self
end

return ImageOpt
