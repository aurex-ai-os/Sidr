-- Sidr Capture Bar (`SUPER + SHIFT + S`): compact bottom-center pill bar with
--   Type: Shot (0) | Record (1) | Text OCR (2) | Lens (3)
--   Area: Region (0) | Window (1) | Full (2)
--   Audio (when Record selected): Sys (0) | Mic (1) -> synced with Sidr's `rec_sys` / `rec_mic`
-- Every mode freezes the exact current frame (zero blur, zero dimming) the moment the bar opens,
-- and holds that frozen frame while picking a region/window so animations, hover menus, tooltips,
-- and auto-hide bars never move or vanish mid-capture. Uses `bin/sidr-capbar` so no raw `sh`/`rm`/`python3`
-- permission is added to `vitreus.plm`.
return function()
    local freeze_seq = 0
    local freeze_file = nil
    local freeze_mon = { name = "", x = 0, y = 0, lw = 1920, lh = 1080 }
    local opening = false

    local function rm_file(path)
        if path and path ~= "" then
            run("sidr-capbar", { "rm", path }, function() end)
        end
    end

    local function close(keep_file)
        if fact.capbar_picking then
            run("pkill", { "-x", "slurp" }, function() end)
        end
        fact.capbar_picking = false
        fact.capbar_frozen = false
        fact.capbar_open = false
        text.capbar_freeze_path = ""
        local old = freeze_file
        freeze_file = nil
        if old and not keep_file then
            rm_file(old)
        end
    end

    local function pick_geom(carea, cb)
        run("sidr-capbar", { "pick", (carea == 1) and "window" or "region" }, function(out, code)
            local geom = (out or ""):gsub("%s+$", "")
            if code == 0 and geom:match("^%-?%d+,%-?%d+ %d+x%d+$") then
                cb(geom)
            else
                cb(nil)
            end
        end)
    end

    local function crop_from_freeze(src_png, geom, dst_png, cb)
        run("sidr-capbar", {
            "crop", src_png, dst_png, geom,
            tostring(freeze_mon.x), tostring(freeze_mon.y),
            tostring(freeze_mon.lw), tostring(freeze_mon.lh),
        }, function(_, code)
            cb(code == 0)
        end)
    end

    local function launch_snap_from_freeze(src_png, full)
        run("sidr-capbar", { "snap", src_png, full and "1" or "0", freeze_mon.name or "" }, function() end, { output = false })
        after(180, function()
            close(true)
            rm_file(src_png)
        end)
    end

    local function launch_snap_crop(crop_png, orig_png)
        run("sidr-capbar", { "snap-crop", crop_png, freeze_mon.name or "" }, function() end, { output = false })
        after(180, function()
            close(true)
            rm_file(orig_png)
        end)
    end

    local function finish_ocr(img_path, cleanup_extra)
        exec_on_desktop(
            'if ! command -v tesseract >/dev/null 2>&1; then notify-send -a Sidr "OCR unavailable" "Install tesseract to grab text from screen."; rm -f "' .. img_path .. '"' .. (cleanup_extra and (' "' .. cleanup_extra .. '"') or '') .. '; exit 1; fi; '
            .. 'txt=$(magick -limit thread 1 "' .. img_path .. '" -colorspace Gray -resize 200% png:- 2>/dev/null | tesseract stdin stdout 2>/dev/null | sed -e "s/^[[:space:]]*//" -e "s/[[:space:]]*$//" || tesseract "' .. img_path .. '" stdout 2>/dev/null); '
            .. 'rm -f "' .. img_path .. '"' .. (cleanup_extra and (' "' .. cleanup_extra .. '"') or '') .. '; '
            .. 'if [ -n "$txt" ]; then printf "%s" "$txt" | wl-copy; prev=$(printf "%s" "$txt" | tr "\\n" " " | cut -c1-90); notify-send -a Sidr "Text copied" "$prev"; '
            .. 'else notify-send -a Sidr "No text found" "Try selecting a sharper region with readable text."; fi'
        )
    end

    local function finish_lens(img_path, cleanup_extra)
        exec_on_desktop(
            'wl-copy -t image/png < "' .. img_path .. '" 2>/dev/null || true; '
            .. 'notify-send -a Sidr "Google Lens" "Uploading capture for visual search…"; '
            .. 'url=$(curl -fsS -m 12 -F "reqtype=fileupload" -F "time=1h" -F "fileToUpload=@' .. img_path .. '" https://litterbox.catbox.moe/resources/internals/api.php 2>/dev/null || true); '
            .. 'if ! printf "%s" "$url" | grep -q "^https://"; then url=$(curl -fsS -m 12 -F "files[]=@' .. img_path .. '" https://uguu.se/upload 2>/dev/null | jq -r ".files[0].url // empty" 2>/dev/null || true); fi; '
            .. 'rm -f "' .. img_path .. '"' .. (cleanup_extra and (' "' .. cleanup_extra .. '"') or '') .. '; '
            .. 'if printf "%s" "$url" | grep -q "^https://"; then '
            .. '  enc=$(python3 -c "import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=\"\"))" "$url"); '
            .. '  xdg-open "https://lens.google.com/uploadbyurl?url=$enc" >/dev/null 2>&1 & '
            .. 'else '
            .. '  xdg-open "https://lens.google.com/" >/dev/null 2>&1 & '
            .. '  notify-send -a Sidr "Google Lens" "Image copied to clipboard — press Ctrl+V on Lens."; '
            .. 'fi'
        )
    end

    local function run_pick_then_crop(carea, handler)
        local src = freeze_file
        if not src then close(); return end
        fact.capbar_picking = true
        pick_geom(carea, function(geom)
            if not geom then
                close()
                return
            end
            local dst = src:gsub("%.png$", "-crop.png")
            crop_from_freeze(src, geom, dst, function(ok)
                if not ok then
                    close()
                    return
                end
                handler(dst, src)
            end)
        end)
    end

    local function trigger_go()
        if fact.rec_on then
            close()
            if CAPTURE_REC_STOP then CAPTURE_REC_STOP() end
            return
        end
        local ctype = math.floor((tonumber(fact.capbar_type) or 0) + 0.5)
        local carea = math.floor((tonumber(fact.capbar_area) or 0) + 0.5)
        local src = freeze_file

        if ctype == 0 then
            -- Shot: always uses the exact frozen frame (no flicker, no moving windows or auto-hide bars).
            if carea == 1 and src then
                run_pick_then_crop(1, function(dst, orig)
                    freeze_file = nil
                    launch_snap_crop(dst, orig)
                end)
            elseif src then
                freeze_file = nil
                launch_snap_from_freeze(src, carea == 2)
            else
                close()
                if CAPTURE_SHOT then CAPTURE_SHOT(carea == 2 and 1 or 0) end
            end
        elseif ctype == 1 then
            -- Record: keep frozen frame visible while picking Region/Window, then unfreeze & start recording.
            if carea == 2 then
                close()
                after(60, function()
                    if CAPTURE_REC_START then CAPTURE_REC_START(1) end
                end)
            else
                fact.capbar_picking = true
                pick_geom(carea, function(geom)
                    close()
                    if geom and CAPTURE_REC_START then
                        CAPTURE_REC_START(0, geom)
                    end
                end)
            end
        elseif ctype == 2 then
            -- Text OCR: crop directly from the frozen frame so text never shifts or disappears.
            if carea == 2 then
                if src then
                    freeze_file = nil
                    close(true)
                    finish_ocr(src)
                else
                    close()
                end
            else
                run_pick_then_crop(carea, function(dst, orig)
                    freeze_file = nil
                    close(true)
                    finish_ocr(dst, orig)
                end)
            end
        elseif ctype == 3 then
            -- Google Lens: crop directly from the frozen frame.
            if carea == 2 then
                if src then
                    freeze_file = nil
                    close(true)
                    finish_lens(src)
                else
                    close()
                end
            else
                run_pick_then_crop(carea, function(dst, orig)
                    freeze_file = nil
                    close(true)
                    finish_lens(dst, orig)
                end)
            end
        end
    end

    local function open_frozen()
        if opening then return end
        opening = true
        freeze_seq = freeze_seq + 1
        local seq = freeze_seq
        run("sidr-capbar", { "freeze", tostring(seq) }, function(out, code)
            opening = false
            local lines = {}
            for line in (out or ""):gmatch("[^\n]+") do lines[#lines + 1] = line end
            local f = lines[1]
            if code == 0 and f and f:sub(1, 1) == "/" then
                if lines[2] then
                    local nm, mx, my, lw, lh = lines[2]:match("^(%S+) (%-?%d+) (%-?%d+) ([%d%.]+) ([%d%.]+)$")
                    if nm then
                        freeze_mon = {
                            name = nm,
                            x = tonumber(mx) or 0,
                            y = tonumber(my) or 0,
                            lw = tonumber(lw) or 1920,
                            lh = tonumber(lh) or 1080,
                        }
                    end
                end
                freeze_file = f
                text.capbar_freeze_path = f .. "?" .. seq
                fact.capbar_frozen = true
            else
                freeze_file = nil
                text.capbar_freeze_path = ""
                fact.capbar_frozen = false
            end
            fact.capbar_picking = false
            if fact.rec_on then fact.capbar_type = 1 end
            fact.capbar_open = true
        end)
    end

    on("capbar_toggle", function()
        if fact.capbar_open then
            close()
            return
        end
        local had_overlay = fact.ov_open or fact.at_open or fact.wp_picker_open or (tostring(fact.panel) ~= "none")
        fact.ov_open = false
        fact.at_open = false
        fact.wp_picker_open = false
        if tostring(fact.panel) ~= "none" then fact.panel = "none" end
        if had_overlay then
            after(180, open_frozen)
        else
            open_frozen()
        end
    end)
    on("capbar_close", function() close() end)
    on("capbar_set_type", function(i)
        fact.capbar_type = math.max(0, math.min(3, math.floor((tonumber(i) or 0) + 0.5)))
    end)
    on("capbar_set_area", function(i)
        fact.capbar_area = math.max(0, math.min(2, math.floor((tonumber(i) or 0) + 0.5)))
    end)
    on("capbar_audio", function(i)
        local k = math.floor((tonumber(i) or 0) + 0.5)
        if k == 0 then
            if CAPTURE_REC_SYS_TOGGLE then CAPTURE_REC_SYS_TOGGLE() end
        else
            if CAPTURE_REC_MIC_TOGGLE then CAPTURE_REC_MIC_TOGGLE() end
        end
    end)
    on("capbar_go", trigger_go)
end
