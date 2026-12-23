-- Sidr Capture Bar (`SUPER + SHIFT + S`): compact bottom-center pill bar with
--   Type: Shot (0) | Record (1) | Text OCR (2) | Lens (3)
--   Area: Region (0) | Window (1) | Full (2)
--   Audio (when Record selected): Sys (0) | Mic (1) -> synced with Sidr's `rec_sys` / `rec_mic`
--   Shutter / Stop button executes the selected combination cleanly without leaving the bar in view.
-- Note: pleamar Luau modules cannot hear each other's `emit(...)` events, so we call the global
-- helpers exported by `logic/capture_power.luau` (`CAPTURE_SHOT`, `CAPTURE_REC_*`, `CAPTURE_SNAP_FILE`).
return function()
    local function close()
        fact.capbar_open = false
    end

    -- Feeds visible window rects on active workspaces to slurp so hovering suggests each window cleanly.
    local WINDOW_PICK = 'ws=$(hyprctl monitors -j 2>/dev/null | jq -r ".[].activeWorkspace.id" | paste -sd, -); '
        .. 'rects=$(hyprctl clients -j 2>/dev/null | jq -r --arg ws ",$ws," ".[] | (.workspace.id | tostring) as \\$wid | select(.mapped and (.hidden|not) and (\\$ws | contains(\\",\\" + \\$wid + \\",\\"))) | \\"\\(.at[0]),\\(.at[1]) \\(.size[0])x\\(.size[1])\\""); '
        .. 'if [ -n "$rects" ]; then g=$(printf "%s\\n" "$rects" | slurp 2>/dev/null); else g=$(slurp 2>/dev/null); fi'

    local function grab_cmd(carea)
        if carea == 2 then
            return 'mon=$(hyprctl monitors -j | jq -r ".[] | select(.focused) | .name" | head -n1); grim -o "$mon" "$tmp"'
        elseif carea == 1 then
            return WINDOW_PICK .. ' && [ -n "$g" ] || { rm -f "$tmp"; exit 0; }; grim -g "$g" "$tmp"'
        end
        return 'g=$(slurp 2>/dev/null) || { rm -f "$tmp"; exit 0; }; grim -g "$g" "$tmp"'
    end

    local function run_window_shot()
        close()
        after(180, function()
            exec_on_desktop(
                'tmp=$(mktemp /tmp/sidr-shot-XXXXXX.png); '
                .. grab_cmd(1) .. ' || { rm -f "$tmp"; exit 1; }; '
                .. 'p="$HOME/.config/pleamar/shells/vitreus/snap/snap.plm"; '
                .. 'fc=$("$HOME/.config/pleamar/shells/vitreus/bin/vitreus-fonts" "${XDG_DATA_HOME:-$HOME/.local/share}/pleamar/vitreus" 2>/dev/null) && [ -n "$fc" ] && export FONTCONFIG_FILE="$fc"; '
                .. 'o=$(hyprctl -j monitors 2>/dev/null | jq -r ".[] | select(.focused) | .name" 2>/dev/null | head -n 1); '
                .. 'SNAP_FILE="$tmp" SNAP_FULL=1 SNAP_OUTPUT="$o" pleamar --scene "$p" --no-hud ${o:+--screen "$o"}; '
                .. 'rm -f "$tmp"'
            )
        end)
    end

    local function run_window_record()
        close()
        after(180, function()
            run("sh", { "-c", WINDOW_PICK .. '; printf "%s" "$g"' }, function(out, code)
                if code ~= 0 then return end
                local geom = (out or ""):gsub("%s+$", "")
                if geom:match("^%d+,%d+ %d+x%d+$") and CAPTURE_REC_START then
                    CAPTURE_REC_START(0, geom)
                end
            end)
        end)
    end

    local function run_ocr(carea)
        close()
        after(180, function()
            exec_on_desktop(
                'if ! command -v tesseract >/dev/null 2>&1; then notify-send -a Sidr "OCR unavailable" "Install tesseract to grab text from screen."; exit 1; fi; '
                .. 'tmp=$(mktemp /tmp/sidr-ocr-XXXXXX.png); trap "rm -f \"$tmp\"" EXIT; '
                .. grab_cmd(carea) .. ' || exit 1; '
                .. 'txt=$(magick -limit thread 1 "$tmp" -colorspace Gray -resize 200% png:- 2>/dev/null | tesseract stdin stdout 2>/dev/null | sed -e "s/^[[:space:]]*//" -e "s/[[:space:]]*$//" || tesseract "$tmp" stdout 2>/dev/null); '
                .. 'if [ -n "$txt" ]; then printf "%s" "$txt" | wl-copy; prev=$(printf "%s" "$txt" | tr "\\n" " " | cut -c1-90); notify-send -a Sidr "Text copied" "$prev"; '
                .. 'else notify-send -a Sidr "No text found" "Try selecting a sharper region with readable text."; fi'
            )
        end)
    end

    local function run_lens(carea)
        close()
        after(180, function()
            exec_on_desktop(
                'tmp=$(mktemp /tmp/sidr-lens-XXXXXX.png); '
                .. grab_cmd(carea) .. ' || { rm -f "$tmp"; exit 1; }; '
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
            if CAPTURE_REC_STOP then CAPTURE_REC_STOP() end
            return
        end
        local ctype = math.floor((tonumber(fact.capbar_type) or 0) + 0.5)
        local carea = math.floor((tonumber(fact.capbar_area) or 0) + 0.5)

        if ctype == 0 then
            if carea == 1 then
                run_window_shot()
            else
                close()
                if CAPTURE_SHOT then CAPTURE_SHOT(carea == 2 and 1 or 0) end
            end
        elseif ctype == 1 then
            if carea == 1 then
                run_window_record()
            else
                close()
                after(140, function()
                    if CAPTURE_REC_START then CAPTURE_REC_START(carea == 2 and 1 or 0) end
                end)
            end
        elseif ctype == 2 then
            run_ocr(carea)
        elseif ctype == 3 then
            run_lens(carea)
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
        if k == 0 then
            if CAPTURE_REC_SYS_TOGGLE then CAPTURE_REC_SYS_TOGGLE() end
        else
            if CAPTURE_REC_MIC_TOGGLE then CAPTURE_REC_MIC_TOGGLE() end
        end
    end)
    on("capbar_go", trigger_go)
end
