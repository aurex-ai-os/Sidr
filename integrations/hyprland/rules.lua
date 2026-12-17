-- Window & Layer Rules (synced with ~/.config/hypr/lua/rules.lua)

local home = os.getenv("HOME") or ""
local state_root = os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")
local size_state_dir = state_root .. "/hypr"
local size_state_file = size_state_dir .. "/floating-sizes.tsv"

-- Shared window-matching patterns
local browser_class_rx = "^(zen|zen-alpha|zen-browser|firefox|firefox-esr|librewolf|floorp|chromium|google-chrome|brave-browser|vivaldi-stable|microsoft-edge|falkon|opera|opera-air|opera.exe)$"
local filemgr_class_rx = "^(org\\.kde\\.dolphin|dolphin|thunar|nemo|pcmanfm|org\\.gnome\\.Nautilus|nautilus)$"
local terminal_class_rx = "^(kitty|alacritty|foot|org\\.wezfurlong\\.wezterm|wezterm|com\\.mitchellh\\.ghostty|ghostty|org\\.kde\\.konsole|konsole)$"
local utility_class_rx = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol|nm-connection-editor|qt6ct|nwg-look|org\\.kde\\.ark|kvantummanager)$"
local portal_dialog_class_rx = "^(xdg-desktop-portal.*|org\\.kde\\.kdialog|hyprpolkitagent|pinentry.*|gcr-prompter|lxqt-openssh-askpass)$"
local subdialog_title_rx = "^(Picture-in-Picture|Picture in picture|Copying|Moving|Deleting|Progress Dialog.*|File Already Exists.*|Properties for .*|Configure — .*|Library|Page Info|About .*|Extension: .*|Enter name of file.*|Save As.*|Save File.*|Open File.*|Open Folder.*|Select .*|Choose .*|Authentication Required.*)$"

local excluded_from_default_class_rx = "negative:^(|.*\\.exe|wine.*|explorer\\.exe|xdg-desktop-portal.*|org\\.kde\\.kdialog|hyprpolkitagent|pinentry.*|gcr-prompter|lxqt-openssh-askpass|org\\.pulseaudio\\.pavucontrol|pavucontrol|nm-connection-editor|qt6ct|nwg-look|org\\.kde\\.ark|kvantummanager)$"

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

-- Modal dialogs, portals, and child popups: keep natural size and center over parent via Lua
hl.window_rule({
    name  = "modal-dialog-floating",
    match = { modal = true, fullscreen = false },
    float = true,
    tag   = "+dialog-child",
})

hl.window_rule({
    name  = "portal-dialog-floating",
    match = { class = portal_dialog_class_rx, fullscreen = false },
    float = true,
    tag   = "+dialog-child",
})

hl.window_rule({
    name  = "dolphin-progress",
    match = { class = "^(org\\.kde\\.dolphin|dolphin)$", title = "^(Copying|Moving|Deleting|Progress Dialog|File Already Exists).*" },
    float = true,
    tag   = "+dialog-child",
})

hl.window_rule({
    name  = "browser-subdialog-floating",
    match = {
        class = browser_class_rx,
        title = "^(Library|Page Info|About .*|Extension: .*|Enter name of file.*|Save As.*|Save File.*|Open File.*|Open Folder.*|Select .*|Choose .*)$",
    },
    float = true,
    tag   = "+dialog-child",
})

-- Picture-in-Picture floating & pinned
hl.window_rule({
    name              = "pip-floating",
    match             = { title = "^(Picture-in-Picture|Picture in picture)$" },
    float             = true,
    pin               = true,
    size              = "640 360",
    keep_aspect_ratio = true,
})

-- Utility and settings tools (no forced center=true so multiple tools cascade naturally)
local utility_rules = {
    { name = "float-pavucontrol", class = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol)$", size = "820 560" },
    { name = "float-nm-editor",   class = "^(nm-connection-editor)$",                        size = "780 540" },
    { name = "float-qt6ct",       class = "^(qt6ct)$",                                       size = "820 600" },
    { name = "float-nwg-look",    class = "^(nwg-look)$",                                    size = "820 580" },
    { name = "float-ark",         class = "^(org\\.kde\\.ark)$",                             size = "800 540" },
    { name = "float-kvantum",     class = "^(kvantummanager)$",                              size = "860 620" },
}

for _, rule in ipairs(utility_rules) do
    hl.window_rule({
        name            = rule.name,
        match           = { class = rule.class, modal = false, fullscreen = false },
        float           = true,
        size            = rule.size,
        persistent_size = true,
    })
end

-- Windows (.exe) / Wine apps: always float centered at their exact native resolution (never stretch)
hl.window_rule({
    name   = "windows-exe-native-floating",
    match  = {
        class      = "^(.*\\.exe|wine.*|explorer\\.exe)$",
        fullscreen = false,
    },
    float  = true,
    center = true,
})

-- General application windows: float by default; Lua place_and_size_window sizes or preserves each app's native ratio
-- (Super + Alt + Space still toggles any window between floating and tiled)
hl.window_rule({
    name  = "default-medium-floating",
    match = {
        class      = excluded_from_default_class_rx,
        title      = "negative:" .. subdialog_title_rx,
        modal      = false,
        fullscreen = false,
    },
    float = true,
})

-- Terminals: float by default (Lua applies widescreen ratio only to main terminal windows)
hl.window_rule({
    name  = "terminal-floating",
    match = {
        class      = terminal_class_rx,
        title      = "negative:" .. subdialog_title_rx,
        modal      = false,
        fullscreen = false,
    },
    float = true,
})

-- File managers: float by default (Lua applies widescreen ratio only to main file manager windows)
hl.window_rule({
    name  = "filemanager-floating",
    match = {
        class      = filemgr_class_rx,
        title      = "negative:" .. subdialog_title_rx,
        modal      = false,
        fullscreen = false,
    },
    float = true,
})

-- Browsers: float by default (Lua applies widescreen ratio only to main browser windows)
hl.window_rule({
    name  = "browser-spacious-floating",
    match = {
        class      = browser_class_rx,
        title      = "negative:" .. subdialog_title_rx,
        modal      = false,
        fullscreen = false,
    },
    float = true,
})

-- Ricelin Settings standalone FloatingWindow: float and center
hl.window_rule({
    name   = "ricelin-settings-floating",
    match  = { class = "^org\\.quickshell$", title = "^Ricelin Settings$" },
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
    match        = { namespace = "^ai-native-shell-(panel|notch|dock|dock-ai|dock-ai-popup|dock-music|dock-music-popup|dock-tooltip|dock-menu|quicksettings|notification-center|notifications|bluetooth|sound|parcel|switcher|volume-osd|displaymode|lockscreen-preview|open-with|snap-layouts|snap-assist|capture)$" },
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

-- Ricelin pill layers: disable layer animation and blur (prevents full-screen shadow mask from blurring the screen)
hl.layer_rule({
    name    = "ricelin-pill-surfaces",
    match   = { namespace = "^(pill|pill-tray)$" },
    no_anim = true,
    blur    = false,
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

-- Smart macOS-style Window Placement, Parent-Centered Dialogs, & Remembered Floating Sizes
if hl.on and hl.get_windows and hl.get_monitor then
    local saved_sizes = {}
    local initial_sizes = {}
    local last_active_win = nil

    local function norm_addr(raw)
        local s = tostring(raw or "")
        if s ~= "" and not s:match("^0x") then
            s = "0x" .. s
        end
        return s
    end

    local function has_tag(win, target)
        if not win or not win.tags then return false end
        for _, t in pairs(win.tags) do
            if t == target then
                return true
            end
        end
        return false
    end

    local function norm_class(win)
        local c = win and (win.class ~= "" and win.class or win.initial_class) or ""
        return tostring(c):lower()
    end

    local function is_pip(win)
        local t = tostring((win and (win.title or win.initial_title)) or "")
        return t == "Picture-in-Picture" or t == "Picture in picture"
    end

    local function is_browser_cls(cls)
        return cls == "zen" or cls == "zen-alpha" or cls == "zen-browser"
            or cls == "firefox" or cls == "firefox-esr" or cls == "librewolf" or cls == "floorp"
            or cls == "chromium" or cls == "google-chrome" or cls == "brave-browser"
            or cls == "vivaldi-stable" or cls == "microsoft-edge" or cls == "falkon"
    end

    local function is_filemgr_cls(cls)
        return cls == "org.kde.dolphin" or cls == "dolphin" or cls == "thunar"
            or cls == "nemo" or cls == "pcmanfm" or cls == "org.gnome.nautilus" or cls == "nautilus"
    end

    local function is_terminal_cls(cls)
        return cls == "kitty" or cls == "alacritty" or cls == "foot"
            or cls == "org.wezfurlong.wezterm" or cls == "wezterm"
            or cls == "com.mitchellh.ghostty" or cls == "ghostty"
            or cls == "org.kde.konsole" or cls == "konsole"
    end

    local function is_utility_cls(cls)
        return cls == "org.pulseaudio.pavucontrol" or cls == "pavucontrol"
            or cls == "nm-connection-editor" or cls == "qt6ct" or cls == "nwg-look"
            or cls == "org.kde.ark" or cls == "kvantummanager"
    end

    local function is_portal_or_prompt_cls(cls)
        return cls:match("^xdg%-desktop%-portal") ~= nil
            or cls == "org.kde.kdialog" or cls == "hyprpolkitagent"
            or cls:match("^pinentry") ~= nil or cls == "gcr-prompter"
            or cls == "lxqt-openssh-askpass"
    end

    local function is_subdialog_title(title)
        local t = tostring(title or "")
        if t == "" then return false end
        return t:match("^Copying") ~= nil or t:match("^Moving") ~= nil
            or t:match("^Deleting") ~= nil or t:match("^Progress Dialog") ~= nil
            or t:match("^File Already Exists") ~= nil or t:match("^Properties for ") ~= nil
            or t:match("^Configure — ") ~= nil or t == "Library" or t == "Page Info"
            or t:match("^About ") ~= nil or t:match("^Extension: ") ~= nil
            or t:match("^Enter name of file") ~= nil or t:match("^Save As") ~= nil
            or t:match("^Save File") ~= nil or t:match("^Open File") ~= nil
            or t:match("^Open Folder") ~= nil or t:match("^Select ") ~= nil
            or t:match("^Choose ") ~= nil or t:match("^Authentication Required") ~= nil
    end

    local function load_saved_sizes()
        local f = io.open(size_state_file, "r")
        if not f then return end
        for line in f:lines() do
            local cls, w_s, h_s = line:match("^([^\t]+)\t(%d+)\t(%d+)$")
            if cls and w_s and h_s then
                local w, h = tonumber(w_s), tonumber(h_s)
                if w and h and w >= 480 and h >= 360 then
                    saved_sizes[cls] = { w = w, h = h }
                end
            end
        end
        f:close()
    end

    local function persist_saved_sizes()
        os.execute(string.format("mkdir -p %q", size_state_dir))
        local f = io.open(size_state_file, "w")
        if not f then return end
        for cls, sz in pairs(saved_sizes) do
            f:write(string.format("%s\t%d\t%d\n", cls, math.floor(sz.w), math.floor(sz.h)))
        end
        f:close()
    end

    load_saved_sizes()

    local function get_work_area(mon)
        local m = mon or (hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()) or hl.get_monitor(0)
        if not m then
            return 12, 88, 1896, 980, 1920, 1080
        end
        local res = m.reserved or {}
        local mx = math.floor(m.x or 0)
        local my = math.floor(m.y or 0)
        local mw = math.floor(m.width or 1920)
        local mh = math.floor(m.height or 1080)
        local res_l = math.floor(res.left or 0)
        local res_r = math.floor(res.right or 0)
        local res_t = math.floor(res.top or 0)
        local res_b = math.floor(res.bottom or 0)
        local gap = 10
        local hyprbar_h = 28
        local border_w = 2
        local work_x = mx + res_l + border_w + gap
        local work_y = my + res_t + hyprbar_h + border_w + gap
        local work_r = mx + mw - res_r - border_w - gap
        local work_b = my + mh - res_b - border_w - gap
        return work_x, work_y, math.max(320, work_r - work_x), math.max(240, work_b - work_y), mw, mh
    end

    local function fit_preserving_ratio(w, h, max_w, max_h)
        if not w or not h or w <= 0 or h <= 0 then return w, h end
        if w <= max_w and h <= max_h then return math.floor(w), math.floor(h) end
        local scale = math.min(max_w / w, max_h / h)
        return math.max(1, math.floor(w * scale)), math.max(1, math.floor(h * scale))
    end

    local function inspect_x11_hints(win)
        if not win or not win.xwayland then return nil end
        local disp = os.getenv("DISPLAY")
        if not disp or disp == "" then return nil end
        local target_pid = tonumber(win.pid or 0) or 0
        if target_pid <= 0 then return nil end

        local cmd = string.format(
            "DISPLAY=%q sh -c 'for id in $(xprop -root _NET_CLIENT_LIST 2>/dev/null | sed -n \"s/.*# //p\" | tr \",\" \" \"); do echo \"__WIN__$id\"; xprop -id \"$id\" _NET_WM_PID _NET_WM_NAME WM_NAME WM_TRANSIENT_FOR _NET_WM_WINDOW_TYPE WM_NORMAL_HINTS 2>/dev/null; done'",
            disp
        )
        local p = io.popen(cmd, "r")
        if not p then return nil end
        local raw = p:read("*a") or ""
        p:close()

        local want_title = tostring(win.title or win.initial_title or "")
        local best = nil
        local blocks = {}
        local cur = nil
        for line in raw:gmatch("[^\r\n]+") do
            if line:match("^__WIN__") then
                cur = { line }
                table.insert(blocks, cur)
            elseif cur then
                table.insert(cur, line)
            end
        end

        for _, lines in ipairs(blocks) do
            local txt = table.concat(lines, "\n")
            local pid_s = txt:match("_NET_WM_PID%(CARDINAL%)%s*=%s*(%d+)")
            if tonumber(pid_s or 0) == target_pid then
                local wtitle = txt:match('_NET_WM_NAME%(UTF8_STRING%)%s*=%s*"(.-)"')
                            or txt:match('WM_NAME%(STRING%)%s*=%s*"(.-)"')
                            or ""
                local info = {
                    title = wtitle,
                    is_transient = txt:match("WM_TRANSIENT_FOR%(WINDOW%)") ~= nil,
                    is_subwindow_type = txt:match("_NET_WM_WINDOW_TYPE_DIALOG") ~= nil
                                     or txt:match("_NET_WM_WINDOW_TYPE_SPLASH") ~= nil
                                     or txt:match("_NET_WM_WINDOW_TYPE_UTILITY") ~= nil
                                     or txt:match("_NET_WM_WINDOW_TYPE_NOTIFICATION") ~= nil
                                     or txt:match("_NET_WM_WINDOW_TYPE_POPUP_MENU") ~= nil
                                     or txt:match("_NET_WM_WINDOW_TYPE_MENU") ~= nil,
                }
                local rw, rh = txt:match("program specified size:%s*(%d+)%s+by%s+(%d+)")
                if not rw then
                    rw, rh = txt:match("user specified size:%s*(%d+)%s+by%s+(%d+)")
                end
                local minw, minh = txt:match("program specified minimum size:%s*(%d+)%s+by%s+(%d+)")
                local maxw, maxh = txt:match("program specified maximum size:%s*(%d+)%s+by%s+(%d+)")
                local min_ax, min_ay = txt:match("minimum aspect ratio:%s*(%d+)%s*/%s*(%d+)")
                local max_ax, max_ay = txt:match("maximum aspect ratio:%s*(%d+)%s*/%s*(%d+)")

                info.req_w = tonumber(rw or 0) or 0
                info.req_h = tonumber(rh or 0) or 0
                info.min_w = tonumber(minw or 0) or 0
                info.min_h = tonumber(minh or 0) or 0
                info.max_w = tonumber(maxw or 0) or 0
                info.max_h = tonumber(maxh or 0) or 0
                info.min_ax = tonumber(min_ax or 0) or 0
                info.min_ay = tonumber(min_ay or 0) or 0
                info.max_ax = tonumber(max_ax or 0) or 0
                info.max_ay = tonumber(max_ay or 0) or 0
                info.is_fixed = (info.min_w > 0 and info.max_w > 0 and info.min_w == info.max_w and info.min_h == info.max_h)
                info.has_aspect = (info.min_ax > 0 and info.min_ay > 0) or (info.max_ax > 0 and info.max_ay > 0)

                if want_title ~= "" and wtitle == want_title then
                    return info
                end
                best = info
            end
        end
        return best
    end

    local function default_size_for_class(cls, mw, mh, work_w, work_h)
        local w, h
        if is_browser_cls(cls) then
            w, h = math.floor(mw * 0.82), math.floor(mh * 0.84)
        elseif is_filemgr_cls(cls) then
            w, h = math.floor(mw * 0.72), math.floor(mh * 0.76)
        elseif is_terminal_cls(cls) then
            w, h = math.floor(mw * 0.68), math.floor(mh * 0.72)
        elseif is_utility_cls(cls) or cls:match("%.exe$") or cls:match("^wine") then
            return nil, nil
        else
            return nil, nil
        end
        return math.min(w, work_w), math.min(h, work_h)
    end

    local function record_custom_size(win)
        if not win then return end
        local addr = norm_addr(win.address)
        local init = initial_sizes[addr]
        if not init or not init.allow_persist then return end
        if not win.floating or (win.fullscreen or 0) ~= 0 then return end
        if has_tag(win, "maximized") or has_tag(win, "snapped") or has_tag(win, "dialog-child") then return end
        if is_pip(win) then return end
        if init.cls:match("%.exe$") or init.cls:match("^wine") then return end

        local sz = win.size
        if not sz then return end
        local cur_w = math.floor(sz.x or 0)
        local cur_h = math.floor(sz.y or 0)
        if cur_w < 480 or cur_h < 360 then return end

        local _, _, work_w, work_h = get_work_area(win.monitor)
        if cur_w >= work_w - 16 and cur_h >= work_h - 16 then return end

        if math.abs(cur_w - init.w) > 28 or math.abs(cur_h - init.h) > 28 then
            saved_sizes[init.cls] = { w = cur_w, h = cur_h }
            persist_saved_sizes()
        end
    end

    local function clamp_pos(x, y, win_w, win_h, work_x, work_y, work_w, work_h)
        local max_x = math.max(work_x, work_x + work_w - win_w)
        local max_y = math.max(work_y, work_y + work_h - win_h)
        return math.max(work_x, math.min(max_x, math.floor(x))),
               math.max(work_y, math.min(max_y, math.floor(y)))
    end

    local function is_dialog_window(win, cls, peers, x11)
        if has_tag(win, "dialog-child") or is_portal_or_prompt_cls(cls) then
            return true
        end
        if is_subdialog_title(win.title) or is_subdialog_title(win.initial_title) then
            return true
        end
        if x11 and (x11.is_transient or x11.is_subwindow_type or x11.is_fixed) then
            return true
        end
        local cur_w = math.floor((win.size and win.size.x) or 0)
        local cur_h = math.floor((win.size and win.size.y) or 0)
        -- Child popup / dialog spawned by an existing same-PID window
        if win.pid and win.pid > 0 and cur_w > 0 and cur_h > 0 then
            for _, p in ipairs(peers) do
                if p.pid == win.pid and not has_tag(p, "dialog-child") then
                    local pw = math.floor((p.size and p.size.x) or 0)
                    local ph = math.floor((p.size and p.size.y) or 0)
                    if (cur_w < pw * 0.90 or cur_h < ph * 0.90) and (win.initial_title ~= p.initial_title) then
                        return true
                    end
                end
            end
        end
        return false
    end

    local function find_parent_window(win, peers)
        local best_same_pid = nil
        local best_recent = nil
        for _, p in ipairs(peers) do
            if not has_tag(p, "dialog-child") and not is_pip(p) then
                local fid = tonumber(p.focus_history_id or 9999) or 9999
                if win.pid and win.pid > 0 and p.pid == win.pid then
                    if not best_same_pid or fid < (tonumber(best_same_pid.focus_history_id or 9999) or 9999) then
                        best_same_pid = p
                    end
                end
                if not best_recent or fid < (tonumber(best_recent.focus_history_id or 9999) or 9999) then
                    best_recent = p
                end
            end
        end
        return best_same_pid or best_recent
    end

    local function overlap_area(ax, ay, aw, ah, bx, by, bw, bh)
        local ox = math.max(0, math.min(ax + aw, bx + bw) - math.max(ax, bx))
        local oy = math.max(0, math.min(ay + ah, by + bh) - math.max(ay, by))
        return ox * oy
    end

    local function choose_cascade_position(win_w, win_h, work_x, work_y, work_w, work_h, peers)
        local max_x = math.max(work_x, work_x + work_w - win_w)
        local max_y = math.max(work_y, work_y + work_h - win_h)
        local center_x = math.floor(work_x + math.max(0, work_w - win_w) * 0.50)
        local center_y = math.floor(work_y + math.max(0, work_h - win_h) * 0.42)

        local floating_peers = {}
        for _, p in ipairs(peers) do
            if p.floating and (p.fullscreen or 0) == 0 and not has_tag(p, "maximized") and not is_pip(p) then
                table.insert(floating_peers, p)
            end
        end

        if #floating_peers == 0 then
            return clamp_pos(center_x, center_y, win_w, win_h, work_x, work_y, work_w, work_h)
        end

        -- Find most recently focused floating peer as cascade anchor
        local anchor = floating_peers[1]
        local best_fid = tonumber(anchor.focus_history_id or 9999) or 9999
        for i = 2, #floating_peers do
            local fid = tonumber(floating_peers[i].focus_history_id or 9999) or 9999
            if fid < best_fid then
                best_fid = fid
                anchor = floating_peers[i]
            end
        end

        local step_x, step_y = 38, 38
        local ax = math.floor((anchor.at and anchor.at.x) or center_x)
        local ay = math.floor((anchor.at and anchor.at.y) or center_y)

        local candidates = {}
        local function push_candidate(cx, cy)
            local x, y = clamp_pos(cx, cy, win_w, win_h, work_x, work_y, work_w, work_h)
            table.insert(candidates, { x = x, y = y })
        end

        -- 1. Primary macOS diagonal cascade forward from the active peer
        for k = 1, 6 do
            push_candidate(ax + k * step_x, ay + k * step_y)
        end
        -- 2. Side-by-side non-overlapping slots (great for smaller windows)
        local aw = math.floor((anchor.size and anchor.size.x) or 0)
        local ah = math.floor((anchor.size and anchor.size.y) or 0)
        if ax + aw + 16 + win_w <= work_x + work_w then
            push_candidate(ax + aw + 16, ay)
        end
        if ax - 16 - win_w >= work_x then
            push_candidate(ax - 16 - win_w, ay)
        end
        if ay + ah + 16 + win_h <= work_y + work_h then
            push_candidate(ax, ay + ah + 16)
        end
        -- 3. Alternate diagonal cascade backward/upward from active peer
        for k = 1, 4 do
            push_candidate(ax - k * step_x, ay - k * step_y)
        end
        -- 4. Clean wrapped diagonal slots across the usable work area
        for col = 0, 4 do
            for k = 0, 6 do
                push_candidate(work_x + 24 + col * 64 + k * step_x, work_y + 12 + k * step_y)
            end
        end
        -- 5. Center fallback offsets
        for k = 1, 5 do
            push_candidate(center_x + k * step_x, center_y + k * step_y)
            push_candidate(center_x - k * step_x, center_y - k * step_y)
        end

        local function eval_candidate(c)
            local collides_origin = false
            local total_overlap = 0
            for _, p in ipairs(floating_peers) do
                local px = math.floor((p.at and p.at.x) or 0)
                local py = math.floor((p.at and p.at.y) or 0)
                local pw = math.floor((p.size and p.size.x) or 0)
                local ph = math.floor((p.size and p.size.y) or 0)
                if math.abs(c.x - px) < 28 and math.abs(c.y - py) < 28 then
                    collides_origin = true
                end
                total_overlap = total_overlap + overlap_area(c.x, c.y, win_w, win_h, px, py, pw, ph)
            end
            return collides_origin, total_overlap
        end

        -- Prefer a zero-overlap non-colliding placement if one fits cleanly
        for _, c in ipairs(candidates) do
            local collides, ov = eval_candidate(c)
            if not collides and ov == 0 then
                return c.x, c.y
            end
        end

        -- Otherwise preserve clean macOS cascade order without stacking on any existing window
        local best_x, best_y = candidates[1].x, candidates[1].y
        local best_overlap = math.huge
        for _, c in ipairs(candidates) do
            local collides, ov = eval_candidate(c)
            if not collides then
                return c.x, c.y
            end
            if ov < best_overlap then
                best_overlap = ov
                best_x, best_y = c.x, c.y
            end
        end

        return best_x, best_y
    end

    local function place_and_size_window(win)
        if not win then return end
        local addr = norm_addr(win.address)
        if addr == "" then return end
        local cls = norm_class(win)
        if cls == "" and not win.accepts_input then return end
        if not win.floating or (win.fullscreen or 0) ~= 0 then return end
        if has_tag(win, "maximized") or has_tag(win, "snapped") then return end

        local sel = "address:" .. addr
        local work_x, work_y, work_w, work_h, mw, mh = get_work_area(win.monitor)

        -- Gather peer windows on the same workspace
        local ws_id = win.workspace and win.workspace.id
        local peers = {}
        for _, w in ipairs(hl.get_windows() or {}) do
            local w_addr = norm_addr(w.address)
            if w_addr ~= addr and w.mapped and not w.hidden and w.workspace and w.workspace.id == ws_id then
                table.insert(peers, w)
            end
        end

        local win_w = math.floor((win.size and win.size.x) or 0)
        local win_h = math.floor((win.size and win.size.y) or 0)
        local x11 = inspect_x11_hints(win)

        -- Picture-in-Picture: tuck neatly into bottom-right corner
        if is_pip(win) then
            local px, py = clamp_pos(work_x + work_w - win_w - 8, work_y + work_h - win_h - 8, win_w, win_h, work_x, work_y, work_w, work_h)
            hl.dispatch(hl.dsp.window.move({ x = px, y = py, relative = false, window = sel }))
            return
        end

        -- Dialogs, popups, portals, splash screens, fixed-size & child windows:
        -- strictly preserve their native requested ratio/size & center over parent or screen
        if is_dialog_window(win, cls, peers, x11) then
            local nat_w = (x11 and x11.req_w and x11.req_w > 0) and x11.req_w or win_w
            local nat_h = (x11 and x11.req_h and x11.req_h > 0) and x11.req_h or win_h
            if x11 and x11.min_w and x11.min_w > 0 then nat_w = math.max(nat_w, x11.min_w) end
            if x11 and x11.min_h and x11.min_h > 0 then nat_h = math.max(nat_h, x11.min_h) end
            if x11 and x11.max_w and x11.max_w > 0 then nat_w = math.min(nat_w, x11.max_w) end
            if x11 and x11.max_h and x11.max_h > 0 then nat_h = math.min(nat_h, x11.max_h) end
            nat_w, nat_h = fit_preserving_ratio(nat_w, nat_h, work_w, work_h)

            if nat_w > 0 and nat_h > 0 and (math.abs(win_w - nat_w) > 4 or math.abs(win_h - nat_h) > 4) then
                hl.dispatch(hl.dsp.window.resize({ x = nat_w, y = nat_h, relative = false, window = sel }))
                win_w, win_h = nat_w, nat_h
            end

            hl.dispatch(hl.dsp.window.tag({ tag = "+dialog-child", window = sel }))
            initial_sizes[addr] = { w = win_w, h = win_h, cls = cls, allow_persist = false }

            local parent = find_parent_window(win, peers)
            local nx, ny
            if parent and parent.at and parent.size then
                nx = math.floor((parent.at.x or 0) + ((parent.size.x or 0) - win_w) / 2)
                ny = math.floor((parent.at.y or 0) + ((parent.size.y or 0) - win_h) / 2)
            else
                nx = math.floor(work_x + (work_w - win_w) / 2)
                ny = math.floor(work_y + (work_h - win_h) / 2)
            end
            nx, ny = clamp_pos(nx, ny, win_w, win_h, work_x, work_y, work_w, work_h)
            hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = sel }))
            return
        end

        -- Preserve app's required natural aspect/bounds; only apply default widescreen ratio
        -- to known resizable classes (browsers/terminals/file managers) or tiny uninitialized windows
        local target_w, target_h = nil, nil
        local has_strict_constraints = x11 and (x11.is_fixed or x11.has_aspect or (x11.max_w > 0 and x11.max_w < work_w) or (x11.max_h > 0 and x11.max_h < work_h))
        local is_standard_resizable = is_browser_cls(cls) or is_filemgr_cls(cls) or is_terminal_cls(cls)
        local saved = saved_sizes[cls]

        if not has_strict_constraints and saved and saved.w <= work_w and saved.h <= work_h and saved.w >= 480 and saved.h >= 360 then
            target_w, target_h = saved.w, saved.h
        elseif not has_strict_constraints and is_standard_resizable then
            target_w, target_h = default_size_for_class(cls, mw, mh, work_w, work_h)
        elseif not has_strict_constraints and not is_utility_cls(cls) and not cls:match("%.exe$") and not cls:match("^wine") then
            -- For general apps: honor deliberate native sizes (>= 360x240) & splash/custom shapes;
            -- only apply default 70%x75% if the app failed to request any meaningful size
            if win_w > 0 and win_h > 0 and (win_w < 200 or win_h < 150) and not (x11 and x11.req_w > 0) then
                target_w, target_h = math.min(math.floor(mw * 0.70), work_w), math.min(math.floor(mh * 0.75), work_h)
            elseif win_w > work_w or win_h > work_h then
                target_w, target_h = fit_preserving_ratio(win_w, win_h, work_w, work_h)
            end
        elseif win_w > work_w or win_h > work_h then
            target_w, target_h = fit_preserving_ratio(win_w, win_h, work_w, work_h)
        end

        if target_w and target_h and x11 then
            if x11.min_w and x11.min_w > 0 then target_w = math.max(target_w, x11.min_w) end
            if x11.min_h and x11.min_h > 0 then target_h = math.max(target_h, x11.min_h) end
            if x11.max_w and x11.max_w > 0 then target_w = math.min(target_w, x11.max_w) end
            if x11.max_h and x11.max_h > 0 then target_h = math.min(target_h, x11.max_h) end
            target_w, target_h = fit_preserving_ratio(target_w, target_h, work_w, work_h)
        end

        if target_w and target_h then
            if math.abs(win_w - target_w) > 12 or math.abs(win_h - target_h) > 12 then
                hl.dispatch(hl.dsp.window.resize({ x = target_w, y = target_h, relative = false, window = sel }))
                win_w, win_h = target_w, target_h
            end
        end

        local allow_persist = not has_strict_constraints and not is_utility_cls(cls) and not cls:match("%.exe$") and not cls:match("^wine")
        initial_sizes[addr] = { w = win_w, h = win_h, cls = cls, allow_persist = allow_persist }

        local nx, ny = choose_cascade_position(win_w, win_h, work_x, work_y, work_w, work_h, peers)
        hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = sel }))

        -- Guard against browsers/terminals/file managers self-shrinking shortly after map
        if is_standard_resizable and target_w and target_h and hl.timer then
            hl.timer(function()
                local cur = hl.get_window and hl.get_window(sel)
                if not cur or not cur.mapped or not cur.floating or (cur.fullscreen or 0) ~= 0 then return end
                if has_tag(cur, "maximized") or has_tag(cur, "snapped") or has_tag(cur, "dialog-child") then return end
                local cw = math.floor((cur.size and cur.size.x) or 0)
                local ch = math.floor((cur.size and cur.size.y) or 0)
                if cw < target_w * 0.85 or ch < target_h * 0.85 then
                    hl.dispatch(hl.dsp.window.resize({ x = target_w, y = target_h, relative = false, window = sel }))
                    hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = sel }))
                    initial_sizes[addr] = { w = target_w, h = target_h, cls = cls, allow_persist = allow_persist }
                end
            end, { timeout = 140, type = "oneshot" })
        end
    end

    hl.on("window.open", place_and_size_window)

    hl.on("window.close", function(win)
        if not win then return end
        record_custom_size(win)
        initial_sizes[norm_addr(win.address)] = nil
    end)

    hl.on("window.active", function(win)
        if last_active_win then
            record_custom_size(last_active_win)
        end
        last_active_win = win or (hl.get_window and hl.get_window("active")) or nil
    end)
end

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
