-- Sidr Capture Bar (`SUPER + SHIFT + S`): compact bottom-center pill bar with
--   Type: Shot (0) | Record (1) | Text OCR (2) | Lens (3)
--   Area: Region (0) | Window (1) | Full (2)
--   Audio (when Record selected): Sys (0) | Mic (1) -> synced with Sidr's `rec_sys` / `rec_mic`
--   Shutter / Stop button executes the selected combination cleanly without leaving the bar in view.
return function()
    local function close()
        fact.capbar_open = false
    end

    local function run_ocr(full)
        close()
        after(180, function()
            local grab = full
                and 'mon=$(hyprctl monitors -j | jq -r ".[] | select(.focused) | .name" | head -n1); grim -o "$mon" "$tmp"'
                or  'g=$(slurp 2>/dev/null) || { rm -f "$tmp"; exit 0; }; grim -g "$g" "$tmp"'
            exec_on_desktop(
                'if ! command -v tesseract >/dev/null 2>&1; then notify-send -a Sidr "OCR unavailable" "Install tesseract to grab text from screen."; exit 1; fi; '
                .. 'tmp=$(mktemp /tmp/sidr-ocr-XXXXXX.png); trap "rm -f \"$tmp\"" EXIT; '
                .. grab .. ' || exit 1; '
                .. 'txt=$(magick -limit thread 1 "$tmp" -colorspace Gray -resize 200% png:- 2>/dev/null | tesseract stdin stdout 2>/dev/null | sed -e "s/^[[:space:]]*//" -e "s/[[:space:]]*$//" || tesseract "$tmp" stdout 2>/dev/null); '
                .. 'if [ -n "$txt" ]; then printf "%s" "$txt" | wl-copy; prev=$(printf "%s" "$txt" | tr "\\n" " " | cut -c1-90); notify-send -a Sidr "Text copied" "$prev"; '
                .. 'else notify-send -a Sidr "No text found" "Try selecting a sharper region with readable text."; fi'
            )
        end)
    end

    local function run_lens(full)
        close()
        after(180, function()
            local grab = full
                and 'mon=$(hyprctl monitors -j | jq -r ".[] | select(.focused) | .name" | head -n1); grim -o "$mon" "$tmp"'
                or  'g=$(slurp 2>/dev/null) || { rm -f "$tmp"; exit 0; }; grim -g "$g" "$tmp"'
            exec_on_desktop(
                'tmp=$(mktemp /tmp/sidr-lens-XXXXXX.png); '
                .. grab .. ' || { rm -f "$tmp"; exit 1; }; '
                .. 'wl-copy -t image/png < "$tmp" 2>/dev/null || true; '
                .. 'notify-send -a Sidr "Google Lens" "Uploading capture for visual search…"; '
                .. 'url=$(curl -fsS -m 12 -F "reqtype=fileupload" -F "time=1h" -F "fileToUpload=@$tmp" https://litterbox.catbox.moe/resources/internals/api.php 2>/dev/null || true); '
                .. 'if ! printf "%s" "$url" | grep -q "^https://"; then url=$(curl -fsS -m 12 -F "files[]=@$tmp" https://uguu.se/upload 2>/dev/null | jq -r ".files[0].url // empty" 2>/dev/null || true); fi; '
                .. 'rm -f "$tmp"; '
                .. 'if printf "%s" "$url" | grep -q "^https://"; then '
                .. '  enc=$(python3 -c "import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=\"\"))" "$url"); '
                .. '  xdg-open "https://lens.google.com/uploadbyurl?url=$enc" >/dev/null 2>&1 & '
                .. 'else '
                .. '  xdg-open "https://lens.google.com/" >/dev/null 2>&1 & '
                .. '  notify-send -a Sidr "Google Lens" "Image copied to clipboard — press Ctrl+V on Lens."; '
                .. 'fi'
            )
        end)
    end

    local function trigger_go()
        if fact.rec_on then
            close()
            emit("rec_stop")
            return
        end
        local ctype = math.floor((tonumber(fact.capbar_type) or 0) + 0.5)
        local carea = math.floor((tonumber(fact.capbar_area) or 0) + 0.5)
        local full = (carea == 2)

        if ctype == 0 then
            -- Shot: Snap opens with window-hover suggestion (0) or full screen (1)
            close()
            emit("shot", full and 1 or 0)
        elseif ctype == 1 then
            -- Record: Sidr RecFrame region (0) or full screen (1), honoring Sys/Mic toggles
            close()
            after(140, function() emit("rec_start", full and 1 or 0) end)
        elseif ctype == 2 then
            run_ocr(full)
        elseif ctype == 3 then
            run_lens(full)
        end
    end

    on("capbar_toggle", function()
        if fact.capbar_open then
            close()
        else
            fact.ov_open = false
            fact.at_open = false
            fact.wp_picker_open = false
            if tostring(fact.panel) ~= "none" then fact.panel = "none" end
            if fact.rec_on then fact.capbar_type = 1 end
            fact.capbar_open = true
        end
    end)
    on("capbar_close", close)
    on("capbar_set_type", function(i)
        fact.capbar_type = math.max(0, math.min(3, math.floor((tonumber(i) or 0) + 0.5)))
    end)
    on("capbar_set_area", function(i)
        fact.capbar_area = math.max(0, math.min(2, math.floor((tonumber(i) or 0) + 0.5)))
    end)
    on("capbar_audio", function(i)
        local k = math.floor((tonumber(i) or 0) + 0.5)
        if k == 0 then emit("rec_sys_toggle") else emit("rec_mic_toggle") end
    end)
    on("capbar_go", trigger_go)
end
