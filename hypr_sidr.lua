-- Key binds for the Sidr shell. Loaded from hyprland.lua (`require("hypr_sidr")`) after the rest of the binds, so
-- where a key is also bound earlier, it is unbound first and bound again here.
-- Sidr is driven with `pleamar --say <scene> "<line>"`: `emit <event>` or `fact <name> <value>`.

-- SUPER + Space opens or closes the launcher (apps, files, commands, emoji, clipboard, wallpapers).
hl.unbind("SUPER + Space")
hl.bind("SUPER + Space", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit launch_toggle\""))

-- SUPER + SHIFT + Space opens or closes Settings.
hl.unbind("SUPER + I")
hl.bind("SUPER + I", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit settings_toggle\""))

-- SUPER + L locks with the Sidr lock screen (starts on demand on laptop/iGPU profiles).
hl.unbind("SUPER + L")
hl.bind("SUPER + L", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-lock"))

-- SUPER + B opens the wallpaper picker: every wallpaper as a glass hexagon.
hl.unbind("SUPER + B")
hl.bind("SUPER + B", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit wp_picker_toggle\""))

-- SUPER + D opens or closes the Desk.
hl.unbind("SUPER + D")
hl.bind("SUPER + D", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit desk_toggle\""))

-- SUPER + SHIFT + D opens or closes the dashboard, the glass that rises out of the middle of the screen.
hl.unbind("SUPER + SHIFT + D")
hl.bind("SUPER + SHIFT + D", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit dash_toggle\""))

-- SUPER + TAB opens or closes the workspace overview.
hl.unbind("SUPER + TAB")
hl.bind("SUPER + TAB", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit ov_toggle\""))

-- Windows-style ALT + TAB / ALT + SHIFT + TAB visual switcher (hold Alt to browse, release to switch).
-- Uses fresh submap names (`sidr_alttab`, `sidr_alttab_cancel`) so any legacy Quickshell submaps cannot shadow it.
do
    local at_active = false
    local at_ticks = 0
    local say = function(msg)
        hl.dispatch(hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"" .. msg .. "\""))
    end
    local function alt_held()
        if not hl.is_key_down then return false end
        return hl.is_key_down("Alt_L") or hl.is_key_down("Alt_R")
    end
    local function finish(commit)
        if not at_active then return end
        at_active = false
        say(commit and "emit at_commit" or "emit at_cancel")
        if not commit then
            hl.dispatch(hl.dsp.submap("sidr_alttab_cancel"))
        end
        hl.dispatch(hl.dsp.submap("reset"))
    end
    local function poll_release()
        if not at_active then return end
        at_ticks = at_ticks + 1
        if (not alt_held()) or at_ticks >= 600 then
            finish(true)
            return
        end
        if hl.timer then
            hl.timer(poll_release, { timeout = 25, type = "oneshot" })
        end
    end
    local function enter(reverse)
        at_active = true
        at_ticks = 0
        say(reverse and "emit at_prev" or "emit at_next")
        hl.dispatch(hl.dsp.submap("sidr_alttab"))
        if hl.timer then
            hl.timer(poll_release, { timeout = 25, type = "oneshot" })
        end
    end

    hl.unbind("ALT + Tab")
    hl.bind("ALT + Tab", function() enter(false) end)
    hl.unbind("ALT + SHIFT + Tab")
    hl.bind("ALT + SHIFT + Tab", function() enter(true) end)
    hl.unbind("ALT + SHIFT + ISO_Left_Tab")
    hl.bind("ALT + SHIFT + ISO_Left_Tab", function() enter(true) end)

    if hl.define_submap then
        hl.define_submap("sidr_alttab_cancel", function()
            hl.bind("Escape", hl.dsp.submap("reset"))
        end)
        hl.define_submap("sidr_alttab", function()
            local function on_release()
                if at_active and not alt_held() then finish(true) end
            end
            hl.bind("ALT + Tab",                  function() say("emit at_next") end)
            hl.bind("Tab",                        function() say("emit at_next") end)
            hl.bind("ALT + right",                function() say("emit at_next") end)
            hl.bind("right",                      function() say("emit at_next") end)
            hl.bind("ALT + SHIFT + Tab",          function() say("emit at_prev") end)
            hl.bind("SHIFT + Tab",                function() say("emit at_prev") end)
            hl.bind("ALT + SHIFT + ISO_Left_Tab", function() say("emit at_prev") end)
            hl.bind("SHIFT + ISO_Left_Tab",       function() say("emit at_prev") end)
            hl.bind("ALT + left",                 function() say("emit at_prev") end)
            hl.bind("left",                       function() say("emit at_prev") end)
            hl.bind("ALT + up",                   function() say("emit at_up") end)
            hl.bind("up",                         function() say("emit at_up") end)
            hl.bind("ALT + down",                 function() say("emit at_down") end)
            hl.bind("down",                       function() say("emit at_down") end)
            hl.bind("Return",                     function() finish(true) end)
            hl.bind("ALT + Return",               function() finish(true) end)
            hl.bind("Escape",                     function() finish(false) end)
            hl.bind("ALT + Escape",               function() finish(false) end)
            hl.bind("ALT + Alt_L",                on_release, { release = true })
            hl.bind("Alt_L",                      on_release, { release = true })
            hl.bind("ALT + Alt_R",                on_release, { release = true })
            hl.bind("Alt_R",                      on_release, { release = true })
        end)
    end
end

-- SUPER + F puts a letter on whatever is pressable (key hints): type it to press it, Escape ends it. They are off until
-- Settings > Bar > "Key hints" is on, and the key does nothing until then (to keep a SUPER + F of your own, remove this one in Settings > Keybinds).
hl.unbind("SUPER + F")
hl.bind("SUPER + F", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit hints_toggle\""))

-- Screenshots and recording are Sidr's Capture: a region, or the whole screen (copied, and saved in ~/Pictures/Screenshots).
-- SUPER + C opens or closes the Control Center.
hl.unbind("SUPER + C")
hl.bind("SUPER + C", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit controls_toggle\""))
hl.unbind("SUPER + SHIFT + C")
-- SUPER + A takes a screenshot of a region (Snap), SUPER + CTRL + A of the whole screen, SUPER + SHIFT + A / S record a region.
hl.unbind("SUPER + A")
hl.bind("SUPER + A", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit shot 0\""), { desc = "Sidr: Region screenshot (Snap)" })
hl.unbind("SUPER + CTRL + A")
hl.bind("SUPER + CTRL + A", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit shot 1\""), { desc = "Sidr: Full-screen screenshot (Snap)" })
hl.unbind("SUPER + SHIFT + A")
hl.bind("SUPER + SHIFT + A", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit rec_toggle\""), { desc = "Sidr: Record screen region (RecFrame)" })
-- SUPER + SHIFT + S opens the Sidr Capture Bar (Region/Snap, Full Screen, Grab Text OCR, Record, Google Lens).
hl.unbind("SUPER + SHIFT + S")
hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit capbar_toggle\""), { desc = "Sidr: Capture bar (Region, OCR, Record, Lens)" })
-- SUPER + SHIFT + R reloads Hyprland & Sidr (never falls back to waybar/swaync/mpvpaper).
hl.unbind("SUPER + SHIFT + R")
hl.bind("SUPER + SHIFT + R", hl.dsp.exec_cmd("sh -c '\"$HOME/.config/hypr/scripts/reload-shell.sh\"'"), { desc = "Sidr: Reload Hyprland & shell" })
-- Print keys: mirror Sidr Capture actions (Snap region editor, full screen, region recording with RecFrame).
hl.unbind("Print")
hl.bind("Print", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit shot 0\""), { desc = "Sidr: Region screenshot (Snap)" })
hl.unbind("CTRL + Print")
hl.bind("CTRL + Print", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit shot 1\""), { desc = "Sidr: Full-screen screenshot (Snap)" })
hl.unbind("SHIFT + Print")
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit rec_toggle\""), { desc = "Sidr: Record screen region (RecFrame)" })
-- Clear leftover Quickshell Sidr keybinds that have no handler under pleamar.
hl.unbind("SUPER + ALT + R")
hl.unbind("SUPER + CTRL + S")
hl.unbind("SUPER + ALT + A")

-- The brightness keys, again: the same brightnessctl step as hyprland.lua's, and then the new level told to the shell at once (as a share of the
-- backlight's maximum), so its pop-up follows each press; the brightness service only looks every 700 ms.
hl.unbind("XF86MonBrightnessUp")
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd([[PATH="$HOME/.local/bin:$PATH"; f=$(brightnessctl -e4 -n2 -m set 5%+ | awk -F, '{printf "%.4f", $3/$5}'); pleamar --say sidr "emit bright_key $f"]]), { locked = true, repeating = true })
hl.unbind("XF86MonBrightnessDown")
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd([[PATH="$HOME/.local/bin:$PATH"; f=$(brightnessctl -e4 -n2 -m set 5%- | awk -F, '{printf "%.4f", $3/$5}'); pleamar --say sidr "emit bright_key $f"]]), { locked = true, repeating = true })

-- SUPER + E opens the home folder in the user's file manager (sidr-files).
hl.unbind("SUPER + E")
hl.bind("SUPER + E", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-files"))

-- Files is a window of its own (app_id sidr.files), and it floats rather than tiling.
hl.window_rule({
    name  = "float-sidr-files",
    match = { class = "^sidr\\.files$" },
    float = true,
})

-- So is Vetris, the game (app_id sidr.vetris).
hl.window_rule({
    name  = "float-sidr-vetris",
    match = { class = "^sidr\\.vetris$" },
    float = true,
})

-- Caps Lock and Num Lock: Hyprland has no event for them, so these tell the shell when either is pressed (a row of the volume drawer shows the
-- new state). `non_consuming`: the key still reaches the window. Both keys are modifiers themselves (Caps Lock is CAPS, Num Lock MOD2) and a bind
-- only fires with exactly its own modifiers held (`ignore_mods` is not taken by this Hyprland), so each is bound with and without them: with only
-- the plain bind, Caps fired on the way on and not on the way off, and nothing fired at all while Num Lock was on.
for _, key in ipairs({ "Caps_Lock", "Num_Lock" }) do
    for _, mods in ipairs({ "", "CAPS + ", "MOD2 + ", "CAPS + MOD2 + " }) do
        hl.bind(mods .. key, hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit lockkeys\""), { non_consuming = true })
    end
end

-- hyprglass (an optional Hyprland plugin, ~/.local/lib/hyprglass/hyprglass.so), on trial with Files only: the compositor draws glass behind the
-- Files window (tagged below), and Files stops bending its own copy of the wallpaper while the plugin is loaded (sidr.luau, `game_fx.hg_check`),
-- so that the compositor's shows through. Nothing else: no other window, and not the shell's layer (it is one full-screen surface, and the
-- plugin glassed all of it). This does nothing until the plugin is loaded: `hyprctl plugin load ~/.local/lib/hyprglass/hyprglass.so`, then `hyprctl reload`.
if hl.plugin and hl.plugin.hyprglass then
    local hg = hl.plugin.hyprglass
    -- (its own default blur, 2.0 = 24 px in three passes, hid everything behind: this is about as frosted as pleamar's glass at 100 %)
    hg.config({ enabled = false, layers = { enabled = false }, blur_strength = 0.5, blur_iterations = 2 })
    hl.window_rule({ name = "sidr-files-hyprglass", match = { class = "^sidr\\.files$" }, tag = "+hyprglass_enabled" })
end

-- Laptop trackpad gestures (Windows/macOS multitasking; 2-finger pinch stays native for smooth app zoom).
if hl.gesture then
    hl.gesture({ fingers = 3, direction = "up",         action = function() hl.dispatch(hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --say sidr \"emit ov_toggle\"")) end })
    hl.gesture({ fingers = 3, direction = "down",       action = function() hl.dispatch(hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-show-desktop")) end })
    hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
    hl.gesture({ fingers = 4, direction = "up",         action = function() hl.dispatch(hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-fullscreen-toggle up")) end })
    hl.gesture({ fingers = 4, direction = "down",       action = function() hl.dispatch(hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-fullscreen-toggle down")) end })
end

-- SUPER + M: in Tiling mode toggle maximize on focused app; in Floating mode minimize active window.
pcall(hl.unbind, "SUPER + M")
hl.bind("SUPER + M", hl.dsp.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" sidr-fullscreen-toggle super-m"), { desc = "Maximize (tiling) / Minimize (floating)" })

-- Optional window mode override (Floating vs Tiling) managed by Sidr Settings > Hyprland (`bin/sidr-window-mode`).
pcall(require, "sidr_window_mode")

-- Optional user-created GUI keybinds managed by Sidr Settings > Keybinds (`bin/sidr-keybinds`).
pcall(require, "sidr_custom_binds")

-- What starts with the session: pleamar runs ~/.config/pleamar/autostart (the Sidr scene, lock screen and desktop widgets, and the
-- daemons the shell relies on: wallpaper, idle lock, clipboard history). Hyprland's PATH has no ~/.local/bin, hence the export.
-- The daemons are not started from here as well: the installer's lines in autostart start each one only if it is not already running,
-- and a second `hypridle` beside one from the person's own hyprland.lua ran every idle step (lock, screen off) twice.
hl.on("hyprland.start", function ()
    hl.exec_cmd("PATH=\"$HOME/.local/bin:$PATH\" pleamar --autostart")
end)
