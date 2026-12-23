-- Sidr Cursor Studio logic (`Settings > LOOK > Cursor`):
--   Wraps `bin/sidr-cursor` (clean-room Hyprcursor + XCursor generator, theme switcher,
--   idle/typing hiding, 12 effect looks, 16 cursor presets, 12 saved slots, undo, export/import)
--   and manages the lightweight click-through `cursorfx/cursorfx.plm` overlay scene.
return function()
    local ARROWS = {
        "classic", "slim", "chunky", "wedge", "dart", "kite", "needle",
        "teardrop", "leaf", "bullet", "crest", "chevron", "feather", "dot",
    }
    local SURFACES = {
        "filled", "faint", "twotone", "split", "frost", "bevel", "keycap", "metal",
        "carbon", "crt", "candy", "halftone", "holo", "comet", "damask", "velvet",
        "marble", "ledge", "band", "underglow", "spiderweb", "wood", "terrazzo",
        "crackle", "topo", "nebula", "leather", "stained", "shadow", "clear",
    }
    local LINES = {
        "none", "solid", "double", "triple", "glow", "neon", "dashed", "dotted",
        "dashdot", "stitched", "inset", "mat", "rail", "wavy", "sawtooth", "rope",
        "chain", "beads", "ladder", "sketch", "gilded", "glitch",
    }
    local ORNAMENTS = {
        "none", "studs", "rivets", "pearls", "crosses", "stars", "brackets",
        "rosettes", "diamonds", "fleurons", "filigree", "flourish", "scrolls",
        "chevrons", "fans", "deco", "crown", "laurels",
    }
    local SHADOWS = { "none", "soft", "strong", "hard", "long" }
    local FILLS = { "solid", "gradient", "glass" }
    local GRAD_TO = { "second", "lighter", "darker", "accent", "palette", "border" }
    local GRAD_DIR = { "along", "across", "diagonal", "theme" }
    local PATTERNS = { "none", "stripes", "dots", "grid" }
    local DEPTHS = { "flat", "raised", "sunken" }
    local COLOR_KEYS = { "accent", "foreground", "background", "border", "border2", "white", "black" }
    local LINE_COLOR_KEYS = { "auto", "subtle", "accent", "foreground", "background", "border", "border2", "white", "black" }
    local CAPS = { "none", "tip", "tail", "both" }
    local DETAILS = { "none", "tip", "spine", "spark" }
    local HANDS = { "hand", "arrow", "ring" }
    local BEAMS = { "beam", "slim", "caret" }
    local SPINNERS = { "ring", "dots", "orbit" }
    local SPEEDS = { "slow", "normal", "fast" }
    local HIDE_AFTER = { "keep", "0", "2", "5", "10", "20" }
    local HIDE_TYPING = { "keep", "on", "off" }
    local FX_TRAILS = { "none", "comet", "beads", "ribbon", "sparks", "echoes", "bubbles" }
    local FX_HALOS = { "none", "glow", "ring", "pulse", "spotlight", "crosshair", "target" }
    local FX_SHOW = { "always", "moving", "still" }
    local FX_COLORS = { "theme", "palette", "border", "custom", "gradient", "rainbow", "fade", "speed" }
    local FX_PRESETS = { "classic", "neon", "ember", "bubbles", "echo", "beads", "aurora", "drift", "presenter", "crosshair", "target", "minimal" }
    local CUR_PRESETS = { "sidr", "ink", "paper", "accent", "neon", "glass", "candy", "gilded", "marble", "nebula", "stitched", "dot", "sharp", "glitch", "terrazzo", "hologram" }

    local prev_seq = 0
    local themes = {}
    local cur_theme_i = 0
    local state = {}

    local function idx_of(tbl, val, fallback)
        for i, v in ipairs(tbl) do
            if v == val then return i - 1 end
        end
        return fallback or 0
    end

    local function jstr(raw, key) return raw:match('"' .. key .. '"%s*:%s*"([^"]*)"') end
    local function jnum(raw, key)
        local v = raw:match('"' .. key .. '"%s*:%s*(%-?%d+%.?%d*)')
        return v and tonumber(v) or nil
    end
    local function jbool(raw, key)
        if raw:match('"' .. key .. '"%s*:%s*true') then return true end
        if raw:match('"' .. key .. '"%s*:%s*false') then return false end
        return nil
    end

    local function sync_overlay(fx_on)
        if fx_on then
            run("pgrep", { "-f", "cursorfx/cursorfx.plm" }, function(_, code)
                if code ~= 0 then
                    exec_on_desktop('PATH="$HOME/.local/bin:$PATH" setsid -f vitreus-keep "$HOME/.config/pleamar/shells/vitreus/cursorfx/cursorfx.plm" >/dev/null 2>&1 < /dev/null')
                else
                    run("pleamar", { "--say", "cursorfx", "emit reload_cfg" }, function() end)
                end
            end)
        else
            run("pkill", { "-f", "vitreus-keep .*cursorfx/cursorfx.plm" }, function()
                run("pleamar", { "--say", "cursorfx", "quit" }, function() end)
            end)
        end
    end

    local function refresh_preview()
        prev_seq = prev_seq + 1
        local seq = prev_seq
        run("sidr-cursor", { "preview", tostring(seq) }, function(out, code)
            if code == 0 and out then
                local p = out:gsub("%s+$", "")
                if p ~= "" then text.cur_prev_path = p .. "?" .. seq end
            end
        end)
    end

    local function refresh_slots()
        run("sidr-cursor", { "slots-mask" }, function(out, code)
            if code == 0 and out then
                local m = out:gsub("%s+$", "")
                text.cur_slots_mask = m
                for i = 0, 11 do
                    fact["cur_sf." .. i] = (m:sub(i + 1, i + 1) == "1")
                end
            end
        end)
    end

    local function push_facts(raw)
        if not raw or raw == "" then return end
        local pt = jstr(raw, "pointerTheme") or ""
        state.pointerTheme = pt
        fact.cur_mode = (pt == "*sidr") and 1 or (pt == "" and 0 or 2)
        text.cur_theme_name = (pt == "*sidr") and "Made in Sidr" or (pt == "" and "As system sets it" or pt)
        fact.cur_size = jnum(raw, "pointerSize") or 24
        fact.cur_hide_i = idx_of(HIDE_AFTER, jstr(raw, "hideAfter"), 0)
        fact.cur_htype_i = idx_of(HIDE_TYPING, jstr(raw, "hideTyping"), 0)

        fact.cur_shape_i = idx_of(ARROWS, jstr(raw, "cursorShape"), 0)
        fact.cur_tilt = jnum(raw, "cursorTilt") or 0
        fact.cur_round = jnum(raw, "cursorRound") or 30
        fact.cur_surf_i = idx_of(SURFACES, jstr(raw, "cursorSurface"), 0)
        fact.cur_fill_i = idx_of(FILLS, jstr(raw, "cursorFill"), 0)
        fact.cur_gto_i = idx_of(GRAD_TO, jstr(raw, "cursorGradientTo"), 0)
        fact.cur_gdir_i = idx_of(GRAD_DIR, jstr(raw, "cursorGradientDir"), 0)
        fact.cur_pat_i = idx_of(PATTERNS, jstr(raw, "cursorPattern"), 0)
        fact.cur_depth_i = idx_of(DEPTHS, jstr(raw, "cursorDepth"), 0)
        fact.cur_opac = jnum(raw, "cursorOpacity") or 100
        fact.cur_tint = jnum(raw, "cursorTint") or 0
        fact.cur_c1_i = idx_of(COLOR_KEYS, jstr(raw, "cursorColor"), 1)
        fact.cur_c2_i = idx_of(COLOR_KEYS, jstr(raw, "cursorColor2"), 0)
        fact.cur_line_i = idx_of(LINES, jstr(raw, "cursorLine"), 1)
        fact.cur_lc_i = idx_of(LINE_COLOR_KEYS, jstr(raw, "cursorLineColor"), 0)
        fact.cur_lw = jnum(raw, "cursorLineWidth") or 2
        fact.cur_lgrad = jbool(raw, "cursorLineGradient") == true
        fact.cur_orn_i = idx_of(ORNAMENTS, jstr(raw, "cursorOrnament"), 0)
        fact.cur_ornsz = jnum(raw, "cursorOrnamentSize") or 7
        fact.cur_ornall = (jstr(raw, "cursorOrnamentsOn") == "all")
        fact.cur_cap_i = idx_of(CAPS, jstr(raw, "cursorCap"), 0)
        fact.cur_det_i = idx_of(DETAILS, jstr(raw, "cursorDetail"), 0)
        fact.cur_sh_i = idx_of(SHADOWS, jstr(raw, "cursorShadow"), 1)
        fact.cur_shc_i = (jstr(raw, "cursorShadowColor") == "accent") and 1 or 0
        fact.cur_shd_i = (jstr(raw, "cursorShadowDir") == "around") and 1 or 0
        fact.cur_shstr = jnum(raw, "cursorShadowStrength") or 60
        fact.cur_hand_i = idx_of(HANDS, jstr(raw, "cursorHand"), 0)
        fact.cur_beam_i = idx_of(BEAMS, jstr(raw, "cursorBeam"), 0)
        fact.cur_busy_i = idx_of(SPINNERS, jstr(raw, "cursorBusy"), 0)
        fact.cur_bspeed_i = idx_of(SPEEDS, jstr(raw, "cursorBusySpeed"), 1)

        text.cur_shape_lbl = ARROWS[fact.cur_shape_i + 1] or "classic"
        text.cur_surf_lbl = SURFACES[fact.cur_surf_i + 1] or "filled"
        text.cur_line_lbl = LINES[fact.cur_line_i + 1] or "solid"
        text.cur_orn_lbl = ORNAMENTS[fact.cur_orn_i + 1] or "none"

        local fx_on = jbool(raw, "fxEnabled") == true
        state.fxEnabled = fx_on
        fact.cur_fx_on = fx_on
        fact.cur_fx_trail_i = idx_of(FX_TRAILS, jstr(raw, "fxTrail"), 1)
        fact.cur_fx_life = jnum(raw, "fxTrailLife") or 45
        fact.cur_fx_tsize = jnum(raw, "fxTrailSize") or 8
        fact.cur_fx_tstr = jnum(raw, "fxTrailStrength") or 85
        fact.cur_fx_tsmooth = jnum(raw, "fxTrailSmooth") or 10
        fact.cur_fx_halo_i = idx_of(FX_HALOS, jstr(raw, "fxHalo"), 1)
        fact.cur_fx_hsize = jnum(raw, "fxHaloSize") or 64
        fact.cur_fx_hstr = jnum(raw, "fxHaloStrength") or 70
        fact.cur_fx_hshow_i = idx_of(FX_SHOW, jstr(raw, "fxHaloShow"), 0)
        fact.cur_fx_col_i = idx_of(FX_COLORS, jstr(raw, "fxColorMode"), 0)
        fact.cur_fx_shake = (jbool(raw, "fxShake") ~= false)
        fact.cur_fx_sens = jnum(raw, "fxShakeSens") or 5
        fact.cur_fx_fsz = jnum(raw, "fxFindSize") or 60
        fact.cur_fx_fs = (jstr(raw, "fxFullscreen") ~= "show")
        fact.cur_fx_fps30 = (jnum(raw, "fxFps") == 30)
        fact.cur_fx_pre = jnum(raw, "activeFx") or -1
        fact.cur_pre = jnum(raw, "activeCursor") or -1
    end

    local function load_state(and_apply)
        run("sidr-cursor", { "state-json" }, function(out, code)
            if code == 0 and out then
                push_facts(out)
                refresh_preview()
                refresh_slots()
                if and_apply then
                    sync_overlay(state.fxEnabled == true)
                end
            end
        end)
    end

    local apply_gen = 0
    local function set_key(k, v, need_apply, need_fx)
        run("sidr-cursor", { "save-set", k, tostring(v) }, function(out, code)
            if code ~= 0 or not out then return end
            push_facts(out)
            if need_apply then
                apply_gen = apply_gen + 1
                local g = apply_gen
                refresh_preview()
                after(50, function()
                    if g ~= apply_gen then return end
                    run("sidr-cursor", { "apply" }, function() end)
                end)
            end
            if need_fx then
                sync_overlay(state.fxEnabled == true)
            end
        end)
    end

    local function load_themes()
        run("sidr-cursor", { "themes" }, function(out, code)
            if code ~= 0 or not out then return end
            themes = {}
            for line in out:gmatch("[^\n]+") do
                local t = line:gsub("%s+$", "")
                if t ~= "" then themes[#themes + 1] = t end
            end
            fact.cur_themes_n = #themes
            if state.pointerTheme and state.pointerTheme ~= "" and state.pointerTheme ~= "*sidr" then
                for i, t in ipairs(themes) do if t == state.pointerTheme then cur_theme_i = i end end
            end
        end)
    end

    local function cycle_list(key, tbl, cur_i, delta, need_apply, need_fx)
        local n = #tbl
        if n == 0 then return end
        local ni = ((cur_i + delta) % n) + 1
        set_key(key, tbl[ni], need_apply, need_fx)
    end

    on("cur_refresh", function()
        load_themes()
        load_state(false)
    end)
    on("cur_mode_set", function(m)
        m = math.floor((tonumber(m) or 0) + 0.5)
        if m == 0 then set_key("pointerTheme", "", true, false)
        elseif m == 1 then set_key("pointerTheme", "*sidr", true, false)
        else
            if #themes == 0 then load_themes(); return end
            if cur_theme_i < 1 or cur_theme_i > #themes then cur_theme_i = 1 end
            set_key("pointerTheme", themes[cur_theme_i], true, false)
        end
    end)
    on("cur_theme_step", function(d)
        if #themes == 0 then load_themes(); return end
        d = (tonumber(d) or 1) >= 0 and 1 or -1
        cur_theme_i = ((cur_theme_i - 1 + d) % #themes) + 1
        set_key("pointerTheme", themes[cur_theme_i], true, false)
    end)
    on("cur_size_set", function(v) set_key("pointerSize", math.max(16, math.min(96, math.floor((tonumber(v) or 24) + 0.5))), true, false) end)
    on("cur_hide_set", function(i) set_key("hideAfter", HIDE_AFTER[math.floor(tonumber(i) or 0) + 1] or "keep", true, false) end)
    on("cur_htype_set", function(i) set_key("hideTyping", HIDE_TYPING[math.floor(tonumber(i) or 0) + 1] or "keep", true, false) end)

    on("cur_shape_step", function(d) cycle_list("cursorShape", ARROWS, fact.cur_shape_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_tilt_set", function(v) set_key("cursorTilt", math.max(-30, math.min(30, math.floor((tonumber(v) or 0) + 0.5))), true, false) end)
    on("cur_round_set", function(v) set_key("cursorRound", math.max(0, math.min(100, math.floor((tonumber(v) or 30) + 0.5))), true, false) end)
    on("cur_surf_step", function(d) cycle_list("cursorSurface", SURFACES, fact.cur_surf_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_fill_set", function(i) set_key("cursorFill", FILLS[math.floor(tonumber(i) or 0) + 1] or "solid", true, false) end)
    on("cur_gto_step", function(d) cycle_list("cursorGradientTo", GRAD_TO, fact.cur_gto_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_gdir_set", function(i) set_key("cursorGradientDir", GRAD_DIR[math.floor(tonumber(i) or 0) + 1] or "along", true, false) end)
    on("cur_pat_set", function(i) set_key("cursorPattern", PATTERNS[math.floor(tonumber(i) or 0) + 1] or "none", true, false) end)
    on("cur_depth_set", function(i) set_key("cursorDepth", DEPTHS[math.floor(tonumber(i) or 0) + 1] or "flat", true, false) end)
    on("cur_opac_set", function(v) set_key("cursorOpacity", math.max(30, math.min(100, math.floor((tonumber(v) or 100) + 0.5))), true, false) end)
    on("cur_tint_set", function(v) set_key("cursorTint", math.max(0, math.min(40, math.floor((tonumber(v) or 0) + 0.5))), true, false) end)
    on("cur_c1_step", function(d) cycle_list("cursorColor", COLOR_KEYS, fact.cur_c1_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_c2_step", function(d) cycle_list("cursorColor2", COLOR_KEYS, fact.cur_c2_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_line_step", function(d) cycle_list("cursorLine", LINES, fact.cur_line_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_lc_step", function(d) cycle_list("cursorLineColor", LINE_COLOR_KEYS, fact.cur_lc_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_lw_set", function(i) set_key("cursorLineWidth", math.max(1, math.min(4, math.floor(tonumber(i) or 1) + 1)), true, false) end)
    on("cur_lgrad_tg", function() set_key("cursorLineGradient", not fact.cur_lgrad, true, false) end)
    on("cur_orn_step", function(d) cycle_list("cursorOrnament", ORNAMENTS, fact.cur_orn_i, (tonumber(d) or 1) >= 0 and 1 or -1, true, false) end)
    on("cur_ornsz_set", function(v) set_key("cursorOrnamentSize", math.max(3, math.min(16, math.floor((tonumber(v) or 7) + 0.5))), true, false) end)
    on("cur_ornall_tg", function() set_key("cursorOrnamentsOn", fact.cur_ornall and "arrow" or "all", true, false) end)
    on("cur_cap_set", function(i) set_key("cursorCap", CAPS[math.floor(tonumber(i) or 0) + 1] or "none", true, false) end)
    on("cur_det_set", function(i) set_key("cursorDetail", DETAILS[math.floor(tonumber(i) or 0) + 1] or "none", true, false) end)
    on("cur_sh_set", function(i) set_key("cursorShadow", SHADOWS[math.floor(tonumber(i) or 0) + 1] or "soft", true, false) end)
    on("cur_shc_set", function(i) set_key("cursorShadowColor", (tonumber(i) or 0) >= 0.5 and "accent" or "dark", true, false) end)
    on("cur_shd_set", function(i) set_key("cursorShadowDir", (tonumber(i) or 0) >= 0.5 and "around" or "below", true, false) end)
    on("cur_shstr_set", function(v) set_key("cursorShadowStrength", math.max(10, math.min(100, math.floor((tonumber(v) or 60) + 0.5))), true, false) end)
    on("cur_hand_set", function(i) set_key("cursorHand", HANDS[math.floor(tonumber(i) or 0) + 1] or "hand", true, false) end)
    on("cur_beam_set", function(i) set_key("cursorBeam", BEAMS[math.floor(tonumber(i) or 0) + 1] or "beam", true, false) end)
    on("cur_busy_set", function(i) set_key("cursorBusy", SPINNERS[math.floor(tonumber(i) or 0) + 1] or "ring", true, false) end)
    on("cur_bspeed_set", function(i) set_key("cursorBusySpeed", SPEEDS[math.floor(tonumber(i) or 0) + 1] or "normal", true, false) end)

    on("cur_preset_cursor", function(i)
        local nm = CUR_PRESETS[math.floor(tonumber(i) or 0) + 1]
        if not nm then return end
        run("sidr-cursor", { "save-preset", "cursor", nm }, function(out, code)
            if code == 0 and out then
                push_facts(out)
                refresh_preview()
                run("sidr-cursor", { "apply" }, function() end)
            end
        end)
    end)
    on("cur_preset_fx", function(i)
        local nm = FX_PRESETS[math.floor(tonumber(i) or 0) + 1]
        if not nm then return end
        run("sidr-cursor", { "save-preset", "fx", nm }, function(out, code)
            if code == 0 and out then
                push_facts(out)
                sync_overlay(true)
            end
        end)
    end)
    on("cur_undo", function()
        run("sidr-cursor", { "undo" }, function(out, code)
            if code == 0 and out and out ~= "" then
                push_facts(out)
                refresh_preview()
                run("sidr-cursor", { "apply" }, function() end)
                sync_overlay(state.fxEnabled == true)
            end
        end)
    end)
    on("cur_slot_act", function(i)
        local n = math.floor(tonumber(i) or 0) + 1
        local mask = tostring(text.cur_slots_mask or "000000000000")
        local filled = (mask:sub(n, n) == "1")
        local action = filled and "load" or "save"
        run("sidr-cursor", { "slot", action, tostring(n) }, function(_, code)
            if code == 0 then
                fact.cur_slot_i = n - 1
                refresh_slots()
                if action == "load" then load_state(true); run("sidr-cursor", { "apply" }, function() end) end
            end
        end)
    end)
    on("cur_slot_save", function(i)
        local n = math.floor(tonumber(i) or 0) + 1
        run("sidr-cursor", { "slot", "save", tostring(n) }, function()
            fact.cur_slot_i = n - 1
            refresh_slots()
        end)
    end)
    on("cur_slot_clear", function(i)
        local n = math.floor(tonumber(i) or 0) + 1
        run("sidr-cursor", { "slot", "clear", tostring(n) }, function()
            if fact.cur_slot_i == n - 1 then fact.cur_slot_i = -1 end
            refresh_slots()
        end)
    end)
    on("cur_export", function()
        exec_on_desktop('sidr-cursor export | wl-copy && notify-send -a Sidr "Cursor look copied" "Paste it in another Sidr setup to import."')
    end)
    on("cur_import", function()
        exec_on_desktop('t=$(wl-paste -n 2>/dev/null || true); if sidr-cursor import "$t" 2>/dev/null; then sidr-cursor apply >/dev/null 2>&1; pleamar --say vitreus "emit cur_refresh"; notify-send -a Sidr "Cursor look imported" "Applied your pasted cursor settings."; else notify-send -a Sidr "Nothing imported" "Clipboard does not contain a Sidr cursor look."; fi')
    end)
    on("cur_find_now", function()
        run("sidr-cursor", { "find" }, function() end)
    end)

    -- Live overlay effect controls
    on("cur_fx_tg", function() set_key("fxEnabled", not fact.cur_fx_on, false, true) end)
    on("cur_fx_trail_step", function(d) cycle_list("fxTrail", FX_TRAILS, fact.cur_fx_trail_i, (tonumber(d) or 1) >= 0 and 1 or -1, false, true) end)
    on("cur_fx_trail_set", function(i) set_key("fxTrail", FX_TRAILS[math.floor(tonumber(i) or 0) + 1] or "comet", false, true) end)
    on("cur_fx_life_set", function(v) set_key("fxTrailLife", math.max(15, math.min(150, math.floor((tonumber(v) or 45) + 0.5))), false, true) end)
    on("cur_fx_tsize_set", function(v) set_key("fxTrailSize", math.max(2, math.min(30, math.floor((tonumber(v) or 8) + 0.5))), false, true) end)
    on("cur_fx_tstr_set", function(v) set_key("fxTrailStrength", math.max(10, math.min(100, math.floor((tonumber(v) or 85) + 0.5))), false, true) end)
    on("cur_fx_tsmooth_set", function(v) set_key("fxTrailSmooth", math.max(0, math.min(100, math.floor((tonumber(v) or 10) + 0.5))), false, true) end)
    on("cur_fx_halo_set", function(i) set_key("fxHalo", FX_HALOS[math.floor(tonumber(i) or 0) + 1] or "glow", false, true) end)
    on("cur_fx_hsize_set", function(v) set_key("fxHaloSize", math.max(20, math.min(240, math.floor((tonumber(v) or 64) + 0.5))), false, true) end)
    on("cur_fx_hstr_set", function(v) set_key("fxHaloStrength", math.max(10, math.min(100, math.floor((tonumber(v) or 70) + 0.5))), false, true) end)
    on("cur_fx_hshow_set", function(i) set_key("fxHaloShow", FX_SHOW[math.floor(tonumber(i) or 0) + 1] or "always", false, true) end)
    on("cur_fx_col_step", function(d) cycle_list("fxColorMode", FX_COLORS, fact.cur_fx_col_i, (tonumber(d) or 1) >= 0 and 1 or -1, false, true) end)
    on("cur_fx_shake_tg", function() set_key("fxShake", not fact.cur_fx_shake, false, true) end)
    on("cur_fx_sens_set", function(v) set_key("fxShakeSens", math.max(1, math.min(10, math.floor((tonumber(v) or 5) + 0.5))), false, true) end)
    on("cur_fx_fsz_set", function(v) set_key("fxFindSize", math.max(30, math.min(160, math.floor((tonumber(v) or 60) + 0.5))), false, true) end)
    on("cur_fx_fs_tg", function() set_key("fxFullscreen", fact.cur_fx_fs and "show" or "hide", false, true) end)
    on("cur_fx_fps_tg", function() set_key("fxFps", fact.cur_fx_fps30 and 60 or 30, false, true) end)
    on("cur_restore", function()
        run("sidr-cursor", { "restore" }, function()
            load_state(true)
        end)
    end)

    -- Initial load on shell boot (applies saved cursor + starts cursorfx only if enabled)
    after(1200, function()
        load_themes()
        load_state(true)
        if state.pointerTheme and state.pointerTheme ~= "" then
            run("sidr-cursor", { "apply" }, function() end)
        end
    end)
end
