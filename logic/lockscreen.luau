-- Settings > Lock screen. The lock screen is a scene of its own and keeps its settings in its own lockscreen.json: this page asks it for
-- them when it opens (`pleamar --say lockscreen "get ..."`) and tells it each change (`fact` / `text`), and it saves them. `lk_ok` is false
-- when it does not answer, which is when it is not running.
return function(key, with_dirs)
    local BLUR = { 18, 36, 60 }
    local DATES = { "long", "standard", "dayFirst", "iso" }
    local DATE_FACT = { long = "lkd_long", standard = "lkd_std", dayFirst = "lkd_day", iso = "lkd_iso" }
    local DATE_NAME = { "lkd_long", "lkd_std", "lkd_day", "lkd_iso" }
    -- the lock screen's names for the mask style and the palette, and this scene's
    local MASK_LOCK = { "msk_shapes", "msk_dots", "msk_stars", "msk_special" }
    local MASK_HERE = { "lkm_shapes", "lkm_dots", "lkm_stars", "lkm_special" }
    local PAL_LOCK = { "mp_vibrant", "mp_accent", "mp_neon", "mp_pastel", "mp_mono" }
    local PAL_HERE = { "lkc_vibrant", "lkc_accent", "lkc_neon", "lkc_pastel", "lkc_mono" }
    local MASK_BACK, PAL_BACK = {}, {}
    for i, n in ipairs(MASK_LOCK) do MASK_BACK[n] = MASK_HERE[i] end
    for i, n in ipairs(PAL_LOCK) do PAL_BACK[n] = PAL_HERE[i] end
    local function say(cmd, fn) run("pleamar", { "--say", "lockscreen", cmd }, fn or function() end) end
    local function trim(s) return ((s or ""):gsub("%s+$", "")) end

    -- Which monitor has the clock and the password bar: its name is the lock screen's `cfg_monitor` ("all" for every one), and the chips are
    -- the monitors Hyprland has plugged in now. A name that is not plugged in shows as "All", which is what the lock screen does then too.
    local lk_names, lk_pref = {}, "all"
    local function show_mons()
        local at = 0
        for i = 0, 3 do
            local n = lk_names[i + 1]
            fact["lk_m." .. i .. ".on"] = n ~= nil
            text["lk_m." .. i .. ".name"] = n or ""
            if n and n == lk_pref then at = i + 1 end
        end
        fact.lk_mon = at
    end
    local function read_mons()
        hypr_monitors(2, function(out, code)
            if code ~= 0 or not out then return end
            local ok, list = pcall(json.decode, out)
            if not ok or type(list) ~= "table" then return end
            lk_names = {}
            for _, m in ipairs(list) do lk_names[#lk_names + 1] = m.name end
            show_mons()
        end)
    end
    -- Make the lock screen's `screens:` line name `pref` ("all", or a monitor), if it does not already.
    local function lock_screens(pref)
        with_dirs(function(d)
            local plm = d.conf .. "/lockscreen/lockscreen.plm"
            local value = pref == "all" and "all" or ('"' .. pref .. '"')
            run("grep", { "-m1", "-E", "^        screens: ", plm }, function(out)
                if (out or ""):match("screens:%s*(.-)%s*$") == value then return end
                -- never while it is locked: the write reloads the scene
                say("get locked", function(l)
                    if trim(l) == "false" then
                        run("sed", { "-i", "-E", "/^        screens: /s/screens: .*/screens: " .. value .. "/", plm }, function() end)
                    end
                end)
            end)
        end)
    end
    on("lk_mon_set", function(i)
        local k = math.floor(i + 0.5)
        lk_pref = (k >= 1 and lk_names[k]) or "all"
        show_mons()
        say("text cfg_monitor " .. lk_pref, function() lock_screens(lk_pref) end)
    end)
    -- The lock screen's own file says which monitors show it (`screens:`), and an update can put the stock `all` back: so once
    -- the lock screen answers, its file is made to say what it has saved. Only when they differ, since a write reloads the lock scene.
    after(8000, function()
        say("get cfg_monitor", function(o, code)
            local pref = trim(o):match("^[%w%._%-]+$")
            if code == 0 and pref then lock_screens(pref) end
        end)
    end)

    local function refresh()
        read_mons()
        say_many("lockscreen", { "get cfg_monitor", "get cfg_blur", "get cfg_12h", "get cfg_ampm", "get cfg_media", "get cfg_date",
            "get clock_px", "get cfg_secs", "get show_power", "get mask_style", "get mask_pal" }, function(r)
            if not r then fact.lk_ok = false return end
            lk_pref = trim(r[1]):match("^[%w%._%-]+$") and trim(r[1]) or "all"; show_mons()
            fact.lk_ok = true
            local n = tonumber(trim(r[2]))
            if n then fact.lk_blur = n end
            fact.lk_12h = trim(r[3]):match("true") ~= nil
            fact.lk_ampm = trim(r[4]):match("true") ~= nil
            fact.lk_media = trim(r[5]):match("true") ~= nil
            fact.lk_date = DATE_FACT[trim(r[6])] or "lkd_long"
            local px = tonumber(trim(r[7])); if px then fact.lk_px = px end
            fact.lk_secs = trim(r[8]):match("true") ~= nil
            fact.lk_power = trim(r[9]):match("true") ~= nil
            fact.lk_mask = MASK_BACK[trim(r[10])] or "lkm_shapes"
            fact.lk_pal = PAL_BACK[trim(r[11])] or "lkc_accent"
        end)
    end
    local function fp_refresh()
        run("sidr-fprint", { "status" }, function(out, code)
            if code ~= 0 or not out then fact.fp_state = 0 return end
            local st = out:match('"state"%s*:%s*"([^"]*)"') or "no_hardware"
            local n = tonumber(out:match('"enrolledCount"%s*:%s*(%d+)')) or 0
            local pam = out:match('"pamEnabled"%s*:%s*true') ~= nil
            local hint = (out:match('"hint"%s*:%s*"([^"]*)"') or ""):gsub('\\"', '"')
            local prod = (out:match('"product"%s*:%s*"([^"]*)"') or ""):gsub('\\"', '"')
            fact.fp_enr = n
            fact.fp_pam = pam
            if st == "ready" then
                fact.fp_state = 2
                text.fp_title = "Fingerprint  ·  Ready"
                text.fp_hint = hint
            elseif st == "driver_missing" then
                fact.fp_state = 1
                text.fp_title = "Fingerprint  ·  Driver / service missing"
                text.fp_hint = hint ~= "" and hint or (prod .. " detected, fprintd driver missing")
            else
                fact.fp_state = 0
                text.fp_title = "Password & Fingerprint"
                text.fp_hint = hint ~= "" and hint or "No fingerprint sensor detected on USB or SPI buses."
            end
        end)
    end
    on("fp_refresh", fp_refresh)
    text.fp_title = "Password & Fingerprint"
    text.fp_hint = "Change your account password or add a fingerprint for unlock."
    local FINGERS = { "right-index-finger", "right-thumb", "left-index-finger", "left-thumb" }
    local fp_proc = nil
    local function json_esc(s)
        return (tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t"))
    end
    local function stop_fp()
        if fp_proc then kill(fp_proc, "term"); fp_proc = nil end
        fact.lk_fp_scanning = false
    end
    local function clear_pw()
        text.lk_pw_cur = ""
        text.lk_pw_new = ""
        text.lk_pw_cfm = ""
    end
    local function open_fp_modal()
        stop_fp()
        fact.lk_sec_ok = false
        fact.lk_sec_err = false
        fact.lk_sec_busy = false
        fact.lk_fp_step = 0
        fact.lk_fp_prog_t = 0
        fact.lk_sec_mode = 2
        if fact.fp_state == 2 then
            text.lk_sec_sub = "Choose a finger and press Start scan"
            text.lk_sec_msg = "Ready to enroll on your fingerprint sensor."
        elseif fact.fp_state == 1 then
            text.lk_sec_sub = "Driver or service setup needed"
            text.lk_sec_msg = text.fp_hint ~= "" and text.fp_hint or "Sensor found, but fprintd driver is missing."
        else
            text.lk_sec_sub = "Hardware check"
            text.lk_sec_msg = "No fingerprint sensor detected on USB or SPI buses."
        end
        fp_refresh()
    end
    on("lk_sec_close", function()
        stop_fp()
        clear_pw()
        fact.lk_sec_busy = false
        fact.lk_sec_ok = false
        fact.lk_sec_err = false
        text.lk_sec_msg = ""
        fact.lk_sec_mode = 0
    end)
    on("lk_passwd", function()
        stop_fp()
        clear_pw()
        fact.lk_sec_busy = false
        fact.lk_sec_ok = false
        fact.lk_sec_err = false
        text.lk_sec_msg = ""
        fact.lk_sec_mode = 1
    end)
    on("lk_pw_submit", function()
        if fact.lk_sec_busy then return end
        local cur = text.lk_pw_cur or ""
        local nw = text.lk_pw_new or ""
        local cf = text.lk_pw_cfm or ""
        fact.lk_sec_ok = false
        fact.lk_sec_err = false
        if cur == "" then
            fact.lk_sec_err = true
            text.lk_sec_msg = "Please enter your current password."
            return
        end
        if #nw < 4 then
            fact.lk_sec_err = true
            text.lk_sec_msg = "New password must be at least 4 characters."
            return
        end
        if nw ~= cf then
            fact.lk_sec_err = true
            text.lk_sec_msg = "New passwords do not match."
            return
        end
        fact.lk_sec_busy = true
        text.lk_sec_msg = "Updating password…"
        local payload = '{"current":"' .. json_esc(cur) .. '","new":"' .. json_esc(nw) .. '"}'
        local last = nil
        spawn("sidr-fprint", { "passwd-gui" },
            function(line)
                if line and line:match("{") then last = line end
            end,
            function(code)
                fact.lk_sec_busy = false
                local ok = (last and last:match('"ok"%s*:%s*true') ~= nil) or (code == 0 and not last)
                local msg = last and (last:match('"msg"%s*:%s*"([^"]*)"') or ""):gsub('\\"', '"') or ""
                if ok then
                    clear_pw()
                    fact.lk_sec_ok = true
                    fact.lk_sec_err = false
                    text.lk_sec_msg = msg ~= "" and msg or "Password updated successfully."
                    text.fp_msg = "Password updated"
                    after(1600, function()
                        if fact.lk_sec_mode == 1 and fact.lk_sec_ok then
                            fact.lk_sec_mode = 0
                            fact.lk_sec_ok = false
                            text.lk_sec_msg = ""
                        end
                    end)
                else
                    text.lk_pw_cur = ""
                    fact.lk_sec_err = true
                    text.lk_sec_msg = msg ~= "" and msg or "Could not update password."
                end
            end,
            { input = payload })
    end)
    on("fp_enroll", open_fp_modal)
    on("lk_fp_finger_set", function(i)
        local idx = tonumber(i) or 0
        if idx >= 0 and idx <= 3 then fact.lk_fp_finger_i = idx end
    end)
    on("lk_fp_start", function()
        if fact.lk_fp_scanning then return end
        if fact.fp_state ~= 2 then
            text.lk_sec_msg = "Checking USB, SPI, and fprintd…"
            fact.lk_sec_err = false
            fp_refresh()
            after(900, function()
                if fact.lk_sec_mode == 2 then
                    if fact.fp_state == 2 then
                        text.lk_sec_sub = "Choose a finger and press Start scan"
                        text.lk_sec_msg = "Sensor ready! Press Start scan."
                    elseif fact.fp_state == 1 then
                        text.lk_sec_sub = "Driver or service setup needed"
                        text.lk_sec_msg = text.fp_hint ~= "" and text.fp_hint or "Sensor found, but fprintd driver is missing."
                    else
                        text.lk_sec_sub = "Hardware check"
                        text.lk_sec_msg = "No fingerprint sensor detected on USB or SPI buses."
                    end
                end
            end)
            return
        end
        if fact.lk_sec_ok then
            fact.lk_sec_mode = 0
            fact.lk_sec_ok = false
            return
        end
        stop_fp()
        fact.lk_sec_ok = false
        fact.lk_sec_err = false
        fact.lk_fp_step = 0
        fact.lk_fp_prog_t = 0.08
        fact.lk_fp_scanning = true
        local fi = (tonumber(fact.lk_fp_finger_i) or 0) + 1
        local finger = FINGERS[fi] or "right-index-finger"
        text.lk_sec_sub = "Enrolling " .. finger:gsub("%-", " ")
        text.lk_sec_msg = "Place your finger gently on the sensor…"
        local mine
        mine = spawn("sidr-fprint", { "enroll-gui", finger },
            function(line)
                if fp_proc ~= mine or not line then return end
                local st = line:match('"stage"%s*:%s*"([^"]*)"')
                local pct = tonumber(line:match('"progress"%s*:%s*(%d+)'))
                local step = tonumber(line:match('"step"%s*:%s*(%d+)'))
                local msg = (line:match('"msg"%s*:%s*"([^"]*)"') or ""):gsub('\\"', '"')
                if pct then fact.lk_fp_prog_t = math.min(1, math.max(0, pct / 100)) end
                if step then fact.lk_fp_step = step end
                if msg ~= "" then text.lk_sec_msg = msg end
                if st == "done" then
                    fact.lk_sec_ok = true
                    fact.lk_sec_err = false
                    fact.lk_fp_prog_t = 1
                    fact.lk_fp_scanning = false
                    text.fp_msg = "Fingerprint enrolled"
                    fp_refresh()
                elseif st == "error" then
                    fact.lk_sec_err = true
                    fact.lk_fp_scanning = false
                end
            end,
            function()
                if fp_proc == mine then
                    fp_proc = nil
                    fact.lk_fp_scanning = false
                end
            end)
        fp_proc = mine
    end)
    on("fp_pam_apply", function()
        text.fp_msg = "Waiting for authentication…"
        run("sidr-fprint", { "pam-apply" }, function(_, code)
            text.fp_msg = (code == 0) and "Enabled safe pam_fprintd fallback for sudo/polkit" or "Could not update PAM (enroll a finger first)"
            fp_refresh()
        end)
    end)
    on("lk_refresh", function() refresh(); fp_refresh() end)
    after(5000, fp_refresh)

    on("lk_blur_set", function(i)
        local v = BLUR[math.floor(i + 0.5) + 1]
        if v then fact.lk_blur = v; say("fact cfg_blur " .. v) end
    end)
    on("lk_12h_set", function(i)
        local b = i >= 0.5
        fact.lk_12h = b
        say("fact cfg_12h " .. tostring(b))
    end)
    on("lk_ampm_toggle", function()
        local b = not fact.lk_ampm
        fact.lk_ampm = b
        say("fact cfg_ampm " .. tostring(b))
    end)
    on("lk_media_toggle", function()
        local b = not fact.lk_media
        fact.lk_media = b
        say("fact cfg_media " .. tostring(b))
    end)
    local SIZES = { 100, 150, 200 }
    on("lk_size_set", function(i)
        local v = SIZES[math.floor(i + 0.5) + 1]
        if v then fact.lk_px = v; say("fact clock_px " .. v) end
    end)
    on("lk_secs_toggle", function()
        local b = not fact.lk_secs
        fact.lk_secs = b
        say("fact cfg_secs " .. tostring(b))
    end)
    on("lk_power_toggle", function()
        local b = not fact.lk_power
        fact.lk_power = b
        say("fact show_power " .. tostring(b))
    end)
    -- Test lock: the lock screen in its safe mode (Esc on an empty bar, or a minute without a key, opens it), which it leaves again once
    -- it is open. The window goes first, so it is not what the lock looks at.
    on("lk_test", function()
        fact.panel = "none"
        after(350, function()
            say("fact safe true", function() say("fact locked true") end)
        end)
    end)
    on("lk_mask_set", function(i)
        local k = math.floor(i + 0.5) + 1
        if MASK_LOCK[k] then fact.lk_mask = MASK_HERE[k]; say("fact mask_style " .. MASK_LOCK[k]) end
    end)
    on("lk_pal_set", function(i)
        local k = math.floor(i + 0.5) + 1
        if PAL_LOCK[k] then fact.lk_pal = PAL_HERE[k]; say("fact mask_pal " .. PAL_LOCK[k]) end
    end)
    on("lk_date_set", function(i)
        local k = math.floor(i + 0.5) + 1
        if DATES[k] then fact.lk_date = DATE_NAME[k]; say("text cfg_date " .. DATES[k]) end
    end)

    -- ── The example bar (Settings > Lock screen). What is typed becomes glyphs, as it does on the lock screen: a random shape, a colour
    -- index and a symbol for each character, kept only here and only while the page is up. Enter pretends the password was right (the
    -- glyphs turn green), then it clears.
    local ROT = { 0, 45, 90, 135, 180, 225, 270, 315 }
    local SYMBOLS = { "!", "@", "#", "$", "%", "^", "&", "*", "~", "?", "§", "+", "=", "<", ">", "/" }
    local list = {}
    local function show_list()
        local shown = list
        if #list > 16 then
            shown = {}
            for i = #list - 15, #list do shown[#shown + 1] = list[i] end
        end
        model.lb = shown
    end
    local function clear_bar()
        list = {}
        model.lb = {}
        fact.lb_ok = false
        text.lb_pw = ""
    end
    on("text:lb_pw", function(t)
        if fact.lb_ok then return end
        local n = utf8.len(t) or #t
        if n == #list then return end
        if n == 0 then list = {}
        elseif n > #list then
            for _ = #list + 1, n do
                list[#list + 1] = { idx = math.random(0, 15), rot = ROT[math.random(1, #ROT)], outline = math.random() < 0.22,
                                    ci = math.random(0, 59), sym = SYMBOLS[math.random(1, #SYMBOLS)] }
            end
        else
            while #list > n do list[#list] = nil end
        end
        show_list()
    end)
    on("lb_submit", function()
        if #list == 0 or fact.lb_ok then return end
        fact.lb_ok = true
        after(900, clear_bar)
    end)
    on("lk_leave", function() clear_bar() end)
end
