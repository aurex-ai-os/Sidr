-- Window & Layer Rules (synced with ~/.config/hypr/lua/rules.lua)

-- Ignore maximize requests from apps (prevents unexpected fullscreen/maximize hijacking)
hl.window_rule({
    name           = "suppress-maximize-events",
    match          = { class = ".*" },
    suppress_event = "maximize",
})

-- Fix XWayland drag/popup focus glitches
hl.window_rule({
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },
    no_focus = true,
})

-- Windows (.exe) / Wine apps: float centered at native requested resolution (never stretch fixed UIs)
hl.window_rule({
    name   = "windows-exe-native-floating",
    match  = {
        class      = "^(.*\\.exe|wine.*|explorer\\.exe)$",
        fullscreen = false,
    },
    float  = true,
    center = true,
})

-- Open standard application windows as medium centered floating windows by default
-- (Super + Alt + Space still toggles any window between floating and tiled)
hl.window_rule({
    name   = "default-medium-floating",
    match  = { class = "negative:^(|.*\\.exe|wine.*|explorer\\.exe)$", float = false, fullscreen = false },
    float  = true,
    size   = "68% 74%",
    center = true,
})

-- Spacious floating geometry for browsers so they stack cleanly in the floating layer
hl.window_rule({
    name   = "browser-spacious-floating",
    match  = { class = "^(zen|firefox|chromium|google-chrome)$", float = false, fullscreen = false },
    float  = true,
    size   = "86% 88%",
    center = true,
})

-- Float utility and settings dialogs cleanly
local floating_classes = {
    { name = "float-pavucontrol",   class = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol)$", size = "820 560" },
    { name = "float-nm-editor",     class = "^(nm-connection-editor)$",                        size = "780 540" },
    { name = "float-qt6ct",         class = "^(qt6ct)$",                                       size = "820 600" },
    { name = "float-nwg-look",      class = "^(nwg-look)$",                                    size = "820 580" },
    { name = "float-ark",           class = "^(org\\.kde\\.ark)$",                             size = "800 540" },
    { name = "float-kdialog",       class = "^(org\\.kde\\.kdialog)$",                         size = nil },
    { name = "float-kvantum",       class = "^(kvantummanager)$",                              size = "860 620" },
    { name = "float-polkit-hypr",   class = "^(hyprpolkitagent)$",                             size = nil },
}

for _, rule in ipairs(floating_classes) do
    hl.window_rule({
        name   = rule.name,
        match  = { class = rule.class },
        float  = true,
        center = true,
        size   = rule.size,
    })
end

-- Picture-in-Picture floating & pinned
hl.window_rule({
    name         = "pip-floating",
    match        = { title = "^(Picture-in-Picture|Picture in picture)$" },
    float        = true,
    pin          = true,
    size         = "640 360",
    keep_aspect_ratio = true,
})

-- Dolphin file operation dialogs
hl.window_rule({
    name   = "dolphin-progress",
    match  = { class = "^(org\\.kde\\.dolphin)$", title = "^(Copying|Moving|Deleting|Progress Dialog).*" },
    float  = true,
    center = true,
})

-- Layer rules for shell surfaces
hl.layer_rule({
    name         = "blur-waybar",
    match        = { namespace = "^waybar$" },
    blur         = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name         = "blur-rofi",
    match        = { namespace = "^rofi$" },
    blur         = true,
    ignore_alpha = 0.2,
    dim_around   = true,
})

hl.layer_rule({
    name         = "blur-swaync",
    match        = { namespace = "^swaync-(control-center|notification-window)$" },
    blur         = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name         = "blur-quickshell",
    match        = { namespace = "^(quickshell|ai-native-shell.*)$" },
    blur         = true,
    ignore_alpha = 0.2,
    xray         = false,
    no_anim      = true,
})

hl.layer_rule({
    name         = "blur-sidr-overview",
    match        = { namespace = "^ai-native-shell-overview$" },
    blur         = true,
    ignore_alpha = 0.15,
    xray         = false,
    no_anim      = true,
})

hl.layer_rule({
    name         = "blur-sidr-launcher",
    match        = { namespace = "^ai-native-shell-launcher$" },
    blur         = true,
    ignore_alpha = 0.25,
    xray         = false,
    no_anim      = true,
})

hl.layer_rule({
    name            = "hide-recording-indicator-from-recording",
    match           = { namespace = "^ai-native-shell-recording-indicator$" },
    no_screen_share = true,
})

-- Edge-to-edge seamless fill when a window is maximized (fullscreen 1): zero gaps, zero rounding
hl.workspace_rule({
    workspace = "f[1]",
    gaps_out  = 0,
    gaps_in   = 0,
})

hl.window_rule({
    name        = "no-gaps-maximized",
    match       = { fullscreen = true },
    border_size = 0,
    rounding    = 0,
})

hl.window_rule({
    name        = "no-gaps-maximized-tag",
    match       = { tag = "maximized" },
    border_size = 0,
    rounding    = 0,
    no_shadow   = true,
})

-- Lock border hover/drag resizing whenever the active window is maximized or snapped
if hl.on and hl.get_window then
    local last_border_resize = nil

    local function sync_border_resize_lock()
        local win = hl.get_window("active")
        local locked = false
        if win then
            if (win.fullscreen or 0) ~= 0 then
                locked = true
            elseif win.tags then
                for _, t in pairs(win.tags) do
                    if t == "maximized" or t == "snapped" then
                        locked = true
                        break
                    end
                end
            end
        end
        local desired = not locked
        if desired ~= last_border_resize then
            last_border_resize = desired
            hl.config({
                general = {
                    resize_on_border     = desired,
                    hover_icon_on_border = desired,
                },
            })
        end
    end

    hl.on("window.active",       sync_border_resize_lock)
    hl.on("window.update_state", sync_border_resize_lock)
    hl.on("window.update_rules", sync_border_resize_lock)
    hl.on("window.fullscreen",   sync_border_resize_lock)
    hl.on("window.close",        sync_border_resize_lock)
end

-- Always bring newly activated floating windows to the top of the Z-stack (macOS stacking)
if hl.on then
    hl.on("window.active", function()
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top" }))
    end)
end
