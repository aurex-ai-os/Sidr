-- Hyprland 0.57.2 Lua Keybindings — end4-pC (Illogical Impulse) + Quickshell IPC
-- Synced reference: ~/projects/ai-native-shell/integrations/hyprland/keybinds.lua

local home        = os.getenv("HOME") or ""
local mainMod     = "SUPER"
local terminal    = "kitty"
local fileManager = "dolphin"
local browser     = "zen-browser" -- Default browser (Zen Browser)
local scriptsDir  = home .. "/.config/hypr/scripts"
local qsShell     = home .. "/projects/ai-native-shell/shell/shell.qml"
local qsIpc       = "quickshell ipc -p " .. qsShell .. " call shell "

-- Quickshell Shell Surfaces (end4-pC conventions)
hl.bind(mainMod .. " + Super_L", hl.dsp.exec_cmd(qsIpc .. "toggleLauncher"),            { release = true, desc = "Toggle application launcher (Super tap)" })
hl.bind(mainMod .. " + Space",   hl.dsp.exec_cmd(qsIpc .. "toggleLauncher"),            { desc = "Toggle application launcher" })
hl.bind(mainMod .. " + comma",   hl.dsp.exec_cmd(qsIpc .. "toggleQuickSettings"),       { desc = "Toggle Quick Settings" })
hl.bind(mainMod .. " + I",       hl.dsp.exec_cmd(home .. "/projects/ai-native-shell/scripts/open-settings.sh"), { desc = "Open Sidr Settings app" })
hl.bind(mainMod .. " + N",       hl.dsp.exec_cmd(qsIpc .. "toggleNotifications"),       { desc = "Toggle Notification Center" })
hl.bind(mainMod .. " + slash",   hl.dsp.exec_cmd(qsIpc .. "openLauncherWith '<'"),      { desc = "Keybinds cheat sheet" })
hl.bind(mainMod .. " + V",       hl.dsp.exec_cmd(qsIpc .. "openLauncherWith ':'"),      { desc = "Clipboard history" })
hl.bind(mainMod .. " + A",       hl.dsp.exec_cmd(qsIpc .. "toggleAiOverlay"),           { desc = "Toggle AI Command Center" })
hl.bind(mainMod .. " + Tab",     hl.dsp.exec_cmd(qsIpc .. "toggleOverview"),            { desc = "Mission Control workspace overview" })

-- Core Applications
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd(terminal),               { desc = "Open terminal (Kitty)" })
hl.bind(mainMod .. " + E",      hl.dsp.exec_cmd(fileManager),            { desc = "Open file manager (Dolphin)" })
hl.bind(mainMod .. " + B",      hl.dsp.exec_cmd(browser),                { desc = "Open default browser (Zen)" })
hl.bind(mainMod .. " + T",      hl.dsp.exec_cmd(terminal .. " -e btop"), { desc = "System monitor (btop)" })

-- Window Management
hl.bind(mainMod .. " + Q",           hl.dsp.window.close(),                              { desc = "Close active window" })
hl.bind(mainMod .. " + ALT + Space", hl.dsp.window.float({ action = "toggle" }),         { desc = "Toggle floating" })
hl.bind(mainMod .. " + F",           hl.dsp.window.fullscreen({ mode = "fullscreen" }),  { desc = "Toggle fullscreen" })
hl.bind(mainMod .. " + D",           hl.dsp.exec_cmd(scriptsDir .. "/toggle-maximize.sh"), { desc = "Toggle maximize" })
hl.bind(mainMod .. " + P",           hl.dsp.window.pseudo(),                             { desc = "Toggle pseudo-tile" })
hl.bind(mainMod .. " + backslash",   hl.dsp.layout("togglesplit"),                       { desc = "Toggle split direction" })

-- macOS-style Alt+Tab / Alt+Shift+Tab Application & Window Switcher
local alttab_active = false
local alttab_ticks  = 0

local function pollAltTabRelease()
    if not alttab_active then return end
    alttab_ticks = alttab_ticks + 1
    local alt_down = (hl.is_key_down and (hl.is_key_down("Alt_L") or hl.is_key_down("Alt_R"))) or false
    -- Auto-confirm the instant Alt key is released (no minimum hold time)
    if not alt_down or alttab_ticks >= 400 then
        alttab_active = false
        hl.dispatch(hl.dsp.submap("reset"))
        return
    end
    if hl.timer then
        hl.timer(pollAltTabRelease, { timeout = 35, type = "oneshot" })
    end
end

local function enterAltTab(reverse)
    alttab_active = true
    alttab_ticks  = 0
    hl.dispatch(hl.dsp.submap("alttab"))
    if reverse then
        hl.dispatch(hl.dsp.exec_cmd(qsIpc .. "altTabStartPrev"))
    end
    if hl.timer then
        hl.timer(pollAltTabRelease, { timeout = 35, type = "oneshot" })
    end
end

hl.bind("ALT + Tab", function()
    enterAltTab(false)
end, { desc = "Switch window forward (macOS HUD)" })

hl.bind("ALT + SHIFT + Tab", function()
    enterAltTab(true)
end, { desc = "Switch window backward (macOS HUD)" })

hl.bind("ALT + SHIFT + ISO_Left_Tab", function()
    enterAltTab(true)
end, { desc = "Switch window backward (macOS HUD)" })

if hl.define_submap then
    hl.define_submap("alttab_cancel", function()
        hl.bind("Escape", hl.dsp.submap("reset"))
    end)

    hl.define_submap("alttab", function()
        hl.bind("ALT + Tab",                  hl.dsp.exec_cmd(qsIpc .. "altTabNext"))
        hl.bind("ALT + right",                hl.dsp.exec_cmd(qsIpc .. "altTabNext"))
        hl.bind("ALT + SHIFT + Tab",          hl.dsp.exec_cmd(qsIpc .. "altTabPrev"))
        hl.bind("ALT + SHIFT + ISO_Left_Tab", hl.dsp.exec_cmd(qsIpc .. "altTabPrev"))
        hl.bind("ALT + left",                 hl.dsp.exec_cmd(qsIpc .. "altTabPrev"))
        local function confirmNow()
            alttab_active = false
            hl.dispatch(hl.dsp.submap("reset"))
        end
        local function cancelNow()
            alttab_active = false
            hl.dispatch(hl.dsp.submap("alttab_cancel"))
            hl.dispatch(hl.dsp.submap("reset"))
        end
        hl.bind("Return",       confirmNow)
        hl.bind("ALT + Return", confirmNow)
        hl.bind("Escape",       cancelNow)
        hl.bind("ALT + Escape", cancelNow)
        local function releaseFastPath()
            if alttab_active then
                confirmNow()
            end
        end
        hl.bind("ALT + Alt_L", releaseFastPath, { release = true })
        hl.bind("Alt_L",       releaseFastPath, { release = true })
        hl.bind("ALT + Alt_R", releaseFastPath, { release = true })
        hl.bind("Alt_R",       releaseFastPath, { release = true })
    end)
end

-- Focus Navigation (Vim H/J/K + Arrows; Super+L reserved for Lock Screen)
hl.bind(mainMod .. " + H",     hl.dsp.focus({ direction = "left" }),  { desc = "Focus left" })
hl.bind(mainMod .. " + J",     hl.dsp.focus({ direction = "down" }),  { desc = "Focus down" })
hl.bind(mainMod .. " + K",     hl.dsp.focus({ direction = "up" }),    { desc = "Focus up" })
hl.bind(mainMod .. " + left",  hl.dsp.focus({ direction = "left" }),  { desc = "Focus left" })
hl.bind(mainMod .. " + down",  hl.dsp.focus({ direction = "down" }),  { desc = "Focus down" })
hl.bind(mainMod .. " + up",    hl.dsp.focus({ direction = "up" }),    { desc = "Focus up" })
hl.bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }), { desc = "Focus right" })

-- Swap Windows (Shift + H/J/K/L + Arrows)
hl.bind(mainMod .. " + SHIFT + H",     hl.dsp.window.swap({ direction = "left" }),  { desc = "Swap window left" })
hl.bind(mainMod .. " + SHIFT + J",     hl.dsp.window.swap({ direction = "down" }),  { desc = "Swap window down" })
hl.bind(mainMod .. " + SHIFT + K",     hl.dsp.window.swap({ direction = "up" }),    { desc = "Swap window up" })
hl.bind(mainMod .. " + SHIFT + L",     hl.dsp.window.swap({ direction = "right" }), { desc = "Swap window right" })
hl.bind(mainMod .. " + SHIFT + left",  hl.dsp.window.swap({ direction = "left" }),  { desc = "Swap window left" })
hl.bind(mainMod .. " + SHIFT + down",  hl.dsp.window.swap({ direction = "down" }),  { desc = "Swap window down" })
hl.bind(mainMod .. " + SHIFT + up",    hl.dsp.window.swap({ direction = "up" }),    { desc = "Swap window up" })
hl.bind(mainMod .. " + SHIFT + right", hl.dsp.window.swap({ direction = "right" }), { desc = "Swap window right" })

-- Clear maximized/snapped tags & lock state before an intentional resize or drag
local function clearWindowLayoutTags(win)
    if not win then return false, false, "", nil end
    local isMax = ((win.fullscreen or 0) == 1)
    local isSnapped = false
    local isCompactBar = false
    if win.tags then
        for _, t in pairs(win.tags) do
            if t == "maximized" then
                isMax = true
            elseif t == "snapped" then
                isSnapped = true
            elseif t == "compact-bar" then
                isCompactBar = true
            end
        end
    end
    local addr = tostring(win.address or "")
    if addr ~= "" and not addr:match("^0x") then
        addr = "0x" .. addr
    end
    local sel = addr ~= "" and ("address:" .. addr) or nil
    if isMax or isSnapped or isCompactBar then
        if win.fullscreen == 1 then
            hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", window = sel }))
        end
        if isMax then
            hl.dispatch(hl.dsp.window.tag({ tag = "-maximized", window = sel }))
        end
        if isSnapped then
            hl.dispatch(hl.dsp.window.tag({ tag = "-snapped", window = sel }))
        end
        if isCompactBar then
            hl.dispatch(hl.dsp.window.tag({ tag = "-compact-bar", window = sel }))
        end
        if addr ~= "" then
            local stateDir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
            os.remove(stateDir .. "/hypr-snap-lock-" .. addr .. ".json")
        end
    end
    return isMax, isSnapped, addr, sel
end

-- Resize Active Window (Ctrl + H/J/K/L + Up/Down)
local function handleSuperKeyResize(dx, dy)
    local win = hl.get_window and hl.get_window("active") or nil
    local isMax, isSnapped = clearWindowLayoutTags(win)
    hl.dispatch(hl.dsp.window.resize({ x = dx, y = dy }))
    if isMax or isSnapped then
        hl.dispatch(hl.dsp.exec_cmd(qsIpc .. "syncWindowState"))
    end
end

hl.bind(mainMod .. " + CTRL + H",    function() handleSuperKeyResize(-40, 0) end,  { repeating = true, desc = "Shrink width" })
hl.bind(mainMod .. " + CTRL + J",    function() handleSuperKeyResize(0, 40) end,   { repeating = true, desc = "Grow height" })
hl.bind(mainMod .. " + CTRL + K",    function() handleSuperKeyResize(0, -40) end,  { repeating = true, desc = "Shrink height" })
hl.bind(mainMod .. " + CTRL + L",    function() handleSuperKeyResize(40, 0) end,   { repeating = true, desc = "Grow width" })
hl.bind(mainMod .. " + CTRL + down", function() handleSuperKeyResize(0, 40) end,   { repeating = true, desc = "Grow height" })
hl.bind(mainMod .. " + CTRL + up",   function() handleSuperKeyResize(0, -40) end,  { repeating = true, desc = "Shrink height" })

-- Workspaces: Relative Prev/Next (Ctrl + Super + Left/Right) & [1..9, 0->10]
hl.bind(mainMod .. " + CTRL + left",          hl.dsp.focus({ workspace = "r-1" }),       { desc = "Previous workspace" })
hl.bind(mainMod .. " + CTRL + right",         hl.dsp.focus({ workspace = "r+1" }),       { desc = "Next workspace" })
hl.bind(mainMod .. " + CTRL + SHIFT + left",  hl.dsp.window.move({ workspace = "r-1" }), { desc = "Move window to previous workspace" })
hl.bind(mainMod .. " + CTRL + SHIFT + right", hl.dsp.window.move({ workspace = "r+1" }), { desc = "Move window to next workspace" })
for i = 1, 10 do
    local key = i % 10
    hl.bind(mainMod .. " + " .. key,         hl.dsp.focus({ workspace = i }),       { desc = "Switch to workspace " .. i })
    hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }), { desc = "Move window to workspace " .. i })
end

-- Scratchpad & Minimized Windows
hl.bind(mainMod .. " + Z",         hl.dsp.exec_cmd(qsIpc .. "toggleSnapLayouts"),               { desc = "Open Snap Layouts (Windows 11 style)" })
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special("scratch"),                 { desc = "Toggle scratchpad" })
hl.bind(mainMod .. " + SHIFT + Z", hl.dsp.window.move({ workspace = "special:scratch" }),      { desc = "Move window to scratchpad" })
hl.bind(mainMod .. " + M",         hl.dsp.exec_cmd(scriptsDir .. "/minimize-active.sh"),          { desc = "Minimize active window" })
hl.bind(mainMod .. " + CTRL + M",  hl.dsp.exec_cmd(scriptsDir .. "/restore-minimized.sh"),        { desc = "Restore last minimized window" })

-- Mouse Workspace Scroll & Window Drag/Resize
-- Dragging a maximized window restores its pre-maximize floating dimensions under the cursor and continues dragging smoothly.
local function handleSuperDrag()
    local win = hl.get_window and hl.get_window("active") or nil
    if win then
        local isMax, isSnapped, addr, sel = clearWindowLayoutTags(win)
        if isMax or isSnapped then
            local m = win.monitor or (hl.get_monitor and hl.get_monitor(0))
            local mx = m and math.floor(m.x or 0) or 0
            local my = m and math.floor(m.y or 0) or 0
            local mw = m and math.floor(m.width or 1920) or 1920
            local mh = m and math.floor(m.height or 1080) or 1080
            local barH = 34
            local hyprbarH = 28
            local cls = tostring(win.class or ""):lower()
            local isBrowser = (cls == "zen" or cls == "firefox" or cls == "chromium" or cls == "google-chrome")
            local rw = isBrowser and math.floor(mw * 0.68) or math.floor(mw * 0.60)
            local rh = isBrowser and math.floor(mh * 0.74) or math.floor(mh * 0.66)

            local stateDir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
            if addr ~= "" then
                local gf = stateDir .. "/hypr-max-" .. addr .. ".json"
                local f = io.open(gf, "r")
                if f then
                    local content = f:read("*a") or ""
                    f:close()
                    local sw = tonumber(content:match('"w"%s*:%s*(%d+)'))
                    local sh = tonumber(content:match('"h"%s*:%s*(%d+)'))
                    if sw and sh and sw < mw - 40 and sh < mh - barH - 40 then
                        rw, rh = sw, sh
                    end
                    os.remove(gf)
                end
            end

            local cp = hl.get_cursor_pos and hl.get_cursor_pos() or { x = mx + mw / 2, y = my + mh / 2 }
            local cx = math.floor(cp.x or (mx + mw / 2))
            local cy = math.floor(cp.y or (my + mh / 2))
            local rx = math.max(mx, math.min(mx + mw - rw, cx - math.floor(rw / 2)))
            local ry = math.max(my + barH + hyprbarH, math.min(my + mh - rh, cy - 12))

            hl.dispatch(hl.dsp.window.resize({ x = rw, y = rh, relative = false, window = sel }))
            hl.dispatch(hl.dsp.window.move({ x = rx, y = ry, relative = false, window = sel }))
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = sel }))
            hl.dispatch(hl.dsp.exec_cmd(qsIpc .. "syncWindowState"))
        end
    end
    hl.dispatch(hl.dsp.window.drag())
end

local function handleSuperResize()
    local win = hl.get_window and hl.get_window("active") or nil
    local isMax, isSnapped = clearWindowLayoutTags(win)
    if isMax or isSnapped then
        hl.dispatch(hl.dsp.exec_cmd(qsIpc .. "syncWindowState"))
    end
    hl.dispatch(hl.dsp.window.resize())
end

hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up",   hl.dsp.focus({ workspace = "e-1" }))
hl.bind(mainMod .. " + mouse:272",  handleSuperDrag,   { mouse = true })
hl.bind(mainMod .. " + mouse:273",  handleSuperResize, { mouse = true })

-- Screenshots, Recording, Grab Text (OCR), Google Lens & Session Safety
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd(qsIpc .. "toggleCapture"),                     { desc = "Screenshot & recording panel" })
hl.bind(mainMod .. " + SHIFT + A", hl.dsp.exec_cmd(qsIpc .. "openCapture lens"),                  { desc = "Google Lens capture panel" })
hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd(qsIpc .. "openCapture ocr"),                   { desc = "Grab Text (OCR) capture panel" })
hl.bind("Print",                   hl.dsp.exec_cmd(qsIpc .. "toggleCapture"),                     { desc = "Screenshot & recording panel" })
hl.bind("SHIFT + Print",           hl.dsp.exec_cmd(scriptsDir .. "/screenshot.sh window"),        { desc = "Active window screenshot" })
hl.bind("CTRL + Print",            hl.dsp.exec_cmd(scriptsDir .. "/screenshot.sh screen"),        { desc = "Full screen screenshot" })
hl.bind(mainMod .. " + SHIFT + V", hl.dsp.exec_cmd(qsIpc .. "startRecord region"),            { desc = "Record screen region (5s countdown)" })
hl.bind(mainMod .. " + CTRL + V",  hl.dsp.exec_cmd(qsIpc .. "startRecord screen"),            { desc = "Record full screen (5s countdown)" })
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"),                       { desc = "Color picker (copy hex)" })
local lockCmd = "sh -c '" .. qsIpc .. "lockScreen || pidof hyprlock || hyprlock'"
hl.bind(mainMod .. " + L",         hl.dsp.exec_cmd(lockCmd),                       { desc = "Lock screen (Quickshell + hyprlock fallback)" })
hl.bind(mainMod .. " + ALT + L",   hl.dsp.exec_cmd(lockCmd),                       { desc = "Lock screen (Quickshell + hyprlock fallback)" })
hl.bind("CTRL + ALT + Delete",     hl.dsp.exec_cmd(scriptsDir .. "/powermenu.sh"),         { desc = "Power menu" })
hl.bind(mainMod .. " + SHIFT + R", hl.dsp.exec_cmd(scriptsDir .. "/reload-shell.sh"),      { desc = "Reload Hyprland & shell" })
hl.bind(mainMod .. " + SHIFT + M", hl.dsp.exit(),                                          { desc = "Exit Hyprland session" })

-- Media, Volume & Brightness Keys
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),      { locked = true, repeating = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true, repeating = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"),                  { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"),                  { locked = true, repeating = true })
hl.bind("XF86AudioNext",         hl.dsp.exec_cmd("playerctl next"),                                 { locked = true })
hl.bind("XF86AudioPause",        hl.dsp.exec_cmd("playerctl play-pause"),                           { locked = true })
hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd("playerctl play-pause"),                           { locked = true })
hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd("playerctl previous"),                             { locked = true })
