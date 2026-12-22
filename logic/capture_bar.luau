-- Sidr Capture Bar (`SUPER + SHIFT + S`): unified quick launcher for
--   0: Region / Window Select (opens Snap with hovered window suggestion & annotations)
--   1: Full Screen (opens Snap with whole screen)
--   2: Grab Text (OCR region via slurp + grim + 2x grayscale magick + tesseract -> clipboard)
--   3: Screen Record / Stop (delegates to Sidr RecFrame `rec_toggle`)
--   4: Google Lens (select region -> grim + clipboard + temporary upload -> lens.google.com)
return function()
    local function close()
        fact.capbar_open = false
    end

    local function run_ocr_region()
        close()
        after(180, function()
            exec_on_desktop(
                'g=$(slurp 2>/dev/null) || exit 0; '
                .. 'if ! command -v tesseract >/dev/null 2>&1; then notify-send -a Sidr "OCR unavailable" "Install tesseract to grab text from screen."; exit 1; fi; '
                .. 'tmp=$(mktemp /tmp/sidr-ocr-XXXXXX.png); trap "rm -f \"$tmp\"" EXIT; '
                .. 'grim -g "$g" "$tmp" || exit 1; '
                .. 'txt=$(magick -limit thread 1 "$tmp" -colorspace Gray -resize 200% png:- 2>/dev/null | tesseract stdin stdout 2>/dev/null | sed -e "s/^[[:space:]]*//" -e "s/[[:space:]]*$//" || tesseract "$tmp" stdout 2>/dev/null); '
                .. 'if [ -n "$txt" ]; then printf "%s" "$txt" | wl-copy; prev=$(printf "%s" "$txt" | tr "\\n" " " | cut -c1-90); notify-send -a Sidr "Text copied" "$prev"; '
                .. 'else notify-send -a Sidr "No text found" "Try selecting a sharper region with readable text."; fi'
            )
        end)
    end

    local function run_lens_region()
        close()
        after(180, function()
            exec_on_desktop(
                'g=$(slurp 2>/dev/null) || exit 0; '
                .. 'tmp=$(mktemp /tmp/sidr-lens-XXXXXX.png); '
                .. 'grim -g "$g" "$tmp" || { rm -f "$tmp"; exit 1; }; '
                .. 'wl-copy -t image/png < "$tmp" 2>/dev/null || true; '
                .. 'notify-send -a Sidr "Google Lens" "Uploading selected region for visual search…"; '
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

    local function pick(idx)
        local i = math.floor((tonumber(idx) or -1) + 0.5)
        if i == 0 then
            close()
            emit("shot", 0)
        elseif i == 1 then
            close()
            emit("shot", 1)
        elseif i == 2 then
            run_ocr_region()
        elseif i == 3 then
            close()
            after(140, function() emit("rec_toggle") end)
        elseif i == 4 then
            run_lens_region()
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
            fact.capbar_open = true
        end
    end)
    on("capbar_close", close)
    on("capbar_pick", pick)
end
