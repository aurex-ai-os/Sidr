-- Sidr Desktop Files — clean-room native Luau backend for desktopfiles/desktopfiles.plm.
-- Config & persistent positions: ~/.local/share/pleamar/desktopfiles/desktopfiles.json
-- Safe thumbnails (ffmpeg for WebP/GIF, magick 1-thread for static images): ~/.cache/pleamar/desktopfiles/thumbs/

local MAX_ITEMS = 48
local CW, CH = 98, 108
local home = ""
local cache_dir = ""

local cfg = {
    shown = true,
    sort = "name",       -- "name" | "kind" | "date" | "size"
    show_hidden = false,
    positions = {},      -- filename -> { col = n, row = n }
}

local SORT_INDEX = { name = 0, kind = 1, date = 2, size = 3 }

do
    local ok, saved = pcall(sys.ask, "files.read", "desktopfiles.json", "json")
    if ok and type(saved) == "table" then
        if type(saved.shown) == "boolean" then cfg.shown = saved.shown end
        if type(saved.sort) == "string" and SORT_INDEX[saved.sort] then cfg.sort = saved.sort end
        if type(saved.show_hidden) == "boolean" then cfg.show_hidden = saved.show_hidden end
        if type(saved.positions) == "table" then cfg.positions = saved.positions end
    elseif ok and saved == nil then
        pcall(sys.call, "files.write", "desktopfiles.json", cfg)
    end
end

local function save()
    pcall(sys.call, "files.write", "desktopfiles.json", cfg)
end

-- Runtime state
local desk_dir = ""
local entries = {}      -- sorted array of items displayed in df_items
local selected = {}     -- path -> true
local cells = {}        -- name -> { col = c, row = r }
local thumbs = {}       -- "path|mtime" -> cached png path (or false)
local thumb_busy = {}   -- path -> true
local menu_acts = {}    -- 0-based row -> function()
local grid_c, grid_r, screen_w, screen_h = 18, 9, 1920, 1080
local function recompute_grid()
    local rl = tonumber(fact.room_l) or 0
    local rr = tonumber(fact.room_r) or 0
    local rt = math.max(tonumber(fact.room_t) or 0, 12)
    local rb = tonumber(fact.room_b) or 0
    grid_c = math.max(1, math.floor((screen_w - 32 - rl - rr) / CW))
    grid_r = math.max(1, math.floor((screen_h - 32 - rt - rb) / CH))
    fact.grid_cols = grid_c
    fact.grid_rows = grid_r
end
local function refresh_monitor_size(cb)
    run("hyprctl", { "monitors", "-j" }, function(out, code)
        if code == 0 and out and out ~= "" then
            local ok, mons = pcall(json.decode, out)
            if ok and type(mons) == "table" and mons[1] then
                local m = mons[1]
                for _, cand in ipairs(mons) do
                    if cand.focused then m = cand; break end
                end
                local sc = tonumber(m.scale) or 1
                if sc <= 0 then sc = 1 end
                screen_w = math.max(640, math.floor((tonumber(m.width) or 1920) / sc))
                screen_h = math.max(480, math.floor((tonumber(m.height) or 1080) / sc))
            end
        end
        recompute_grid()
        if cb then cb() end
    end)
end
local last_sig = ""
local dbl_idx = -1
local dbl_gen = 0
local info_idx = -1
local scanning = false
local scan_again = false

fact.shown = cfg.shown
fact.sort_mode = SORT_INDEX[cfg.sort] or 0
fact.show_hidden = cfg.show_hidden

-- Inline Python scanner: safe, zero shell escaping hazards, parses .desktop Name=/Icon=/Exec= and os.lstat metadata.
local SCAN_PY = [=[
import json, os, stat, sys, datetime
d = sys.argv[1]
show_hidden = sys.argv[2] == "1"
out = []
try:
    names = os.listdir(d)
except Exception:
    print("[]")
    sys.exit(0)

def parse_desktop(p):
    name, icon, exec_cmd = "", "", ""
    try:
        in_main = False
        with open(p, "r", encoding="utf-8", errors="replace") as fh:
            for raw in fh:
                ln = raw.strip()
                if not ln or ln.startswith("#"):
                    continue
                if ln.startswith("["):
                    in_main = (ln == "[Desktop Entry]")
                    continue
                if not in_main:
                    continue
                if ln.startswith("Name=") and not name:
                    name = ln[5:].strip()
                elif ln.startswith("Icon=") and not icon:
                    icon = ln[5:].strip()
                elif ln.startswith("Exec=") and not exec_cmd:
                    exec_cmd = ln[5:].strip()
    except Exception:
        pass
    return name, icon, exec_cmd

for nm in names:
    if not show_hidden and nm.startswith("."):
        continue
    full = os.path.join(d, nm)
    try:
        lst = os.lstat(full)
        is_link = stat.S_ISLNK(lst.st_mode)
        st = os.stat(full) if is_link else lst
    except Exception:
        continue
    is_dir = stat.S_ISDIR(st.st_mode)
    is_app = (not is_dir) and nm.endswith(".desktop")
    ext = ""
    if not is_dir and "." in nm and not nm.startswith("."):
        ext = nm.rsplit(".", 1)[-1].lower()[:5]
    label, icon, exec_cmd = nm, "", ""
    if is_app:
        dn, icon, exec_cmd = parse_desktop(full)
        label = dn if dn else nm[:-8]
    dt = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%d %b %Y, %H:%M")
    perm = stat.filemode(st.st_mode)
    out.append({
        "name": nm,
        "label": label,
        "path": full,
        "is_dir": is_dir,
        "is_link": is_link,
        "is_app": is_app,
        "ext": "APP" if is_app else (ext.upper() if ext else ("DIR" if is_dir else "FILE")),
        "icon": icon,
        "size": 0 if is_dir else int(st.st_size),
        "mtime": int(st.st_mtime),
        "mod_txt": dt,
        "perm": perm,
    })
print(json.dumps(out))
]=]

local function fmt_size(b)
    b = tonumber(b) or 0
    if b < 1024 then return b .. " B" end
    local units = { "KB", "MB", "GB", "TB" }
    local v = b / 1024
    local i = 1
    while v >= 1024 and i < #units do v = v / 1024; i = i + 1 end
    return (v < 10 and string.format("%.1f %s", v, units[i]) or string.format("%d %s", math.floor(v + 0.5), units[i]))
end

local function is_image_ext(ext)
    local e = (ext or ""):lower()
    return e == "png" or e == "jpg" or e == "jpeg" or e == "webp" or e == "gif" or e == "bmp"
end

local function kind_info(it)
    if it.is_dir then return 0, "Folder" end
    if it.is_app then return 8, "Application" end
    local e = (it.ext or ""):lower()
    if is_image_ext(e) or e == "svg" then return 1, (e:upper() .. " Image") end
    if e == "pdf" then return 7, "PDF Document" end
    if e == "mp3" or e == "flac" or e == "wav" or e == "ogg" or e == "m4a" or e == "opus" then return 4, (e:upper() .. " Audio") end
    if e == "mp4" or e == "mkv" or e == "webm" or e == "mov" or e == "avi" then return 5, (e:upper() .. " Video") end
    if e == "zip" or e == "tar" or e == "gz" or e == "xz" or e == "zst" or e == "7z" or e == "rar" then return 6, (e:upper() .. " Archive") end
    if e == "lua" or e == "luau" or e == "py" or e == "js" or e == "ts" or e == "rs" or e == "sh" or e == "json" or e == "toml" or e == "yaml" or e == "yml" or e == "plm" or e == "c" or e == "cpp" or e == "go" or e == "html" or e == "css" then
        return 3, (e:upper() .. " Source")
    end
    if e == "txt" or e == "md" or e == "doc" or e == "docx" or e == "odt" or e == "rtf" or e == "csv" then return 2, (e:upper() .. " Document") end
    return 9, (e ~= "" and (e:upper() .. " File") or "File")
end

local function sort_entries(list)
    local mode = cfg.sort
    table.sort(list, function(a, b)
        if a.is_dir ~= b.is_dir then return a.is_dir end
        if mode == "date" then
            if a.mtime ~= b.mtime then return a.mtime > b.mtime end
        elseif mode == "size" then
            if a.size ~= b.size then return a.size > b.size end
        elseif mode == "kind" then
            if a.kind_id ~= b.kind_id then return a.kind_id < b.kind_id end
        end
        return a.label:lower() < b.label:lower()
    end)
end

local function assign_cells(list)
    local taken = {}
    local out = {}
    local max_c = math.max(1, grid_c)
    local max_r = math.max(1, grid_r)

    -- 1. Place items with valid saved positions
    for _, it in ipairs(list) do
        local p = cfg.positions[it.name]
        if type(p) == "table" then
            local c = math.floor(tonumber(p.col) or -1)
            local r = math.floor(tonumber(p.row) or -1)
            if c >= 0 and c < max_c and r >= 0 and r < max_r then
                local k = c .. "," .. r
                if not taken[k] then
                    taken[k] = true
                    out[it.name] = { col = c, row = r }
                end
            end
        end
    end
    -- 2. Fill remaining items top-to-bottom along right-most columns
    local overflow_k = 0
    for _, it in ipairs(list) do
        if not out[it.name] then
            local placed = false
            for c = 0, max_c - 1 do
                for r = 0, max_r - 1 do
                    local k = c .. "," .. r
                    if not taken[k] then
                        taken[k] = true
                        out[it.name] = { col = c, row = r }
                        placed = true
                        break
                    end
                end
                if placed then break end
            end
            if not placed then
                out[it.name] = { col = math.floor(overflow_k / max_r), row = overflow_k % max_r }
                overflow_k = overflow_k + 1
            end
        end
    end
    cells = out
end

local function sh_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function ensure_thumb(it)
    local key = it.path .. "|" .. tostring(it.mtime)
    if thumbs[key] ~= nil then return thumbs[key] or nil end
    if thumb_busy[it.path] then return nil end

    local is_img = (not it.is_dir) and is_image_ext(it.ext)
    if is_img then
        thumb_busy[it.path] = true
        local safe = (it.name:gsub("[^%w._-]", "_")) .. "_" .. tostring(it.mtime) .. ".png"
        local out_path = cache_dir .. "/" .. safe
        local ext = (it.ext or ""):lower()
        local cmd
        if ext == "webp" or ext == "gif" then
            -- Never feed animated WebP/GIF to ImageMagick (prevents multi-GB frame decoding spikes)
            cmd = string.format(
                'mkdir -p %s && ([ -s %s ] || ffmpeg -loglevel error -y -i %s -frames:v 1 -vf "scale=112:112:force_original_aspect_ratio=increase,crop=112:112" %s)',
                sh_quote(cache_dir), sh_quote(out_path), sh_quote(it.path), sh_quote(out_path)
            )
        else
            cmd = string.format(
                'mkdir -p %s && ([ -s %s ] || magick -limit thread 1 %s -auto-orient -thumbnail "112x112^" -gravity center -extent 112x112 -strip %s)',
                sh_quote(cache_dir), sh_quote(out_path), sh_quote(it.path), sh_quote(out_path)
            )
        end
        run("sh", { "-c", cmd }, function(_, code)
            thumb_busy[it.path] = nil
            thumbs[key] = (code == 0) and out_path or false
            if code == 0 then last_sig = ""; end
        end)
        return nil
    end

    if it.is_app and it.icon and it.icon ~= "" then
        if it.icon:sub(1, 1) == "/" then
            thumbs[key] = it.icon
            return it.icon
        end
        thumb_busy[it.path] = true
        local py = [[
import os, sys, glob
name = sys.argv[1]
roots = [
    os.path.expanduser("~/.local/share/icons"),
    os.path.expanduser("~/.icons"),
    "/usr/share/icons",
    "/usr/share/pixmaps",
]
for r in roots:
    if not os.path.isdir(r): continue
    for pat in (f"{name}.png", f"{name}.svg", f"**/{name}.png", f"**/{name}.svg"):
        hits = glob.glob(os.path.join(r, pat), recursive=True)
        for h in hits:
            if "symbolic" not in h:
                print(h); sys.exit(0)
]]
        run("python3", { "-c", py, it.icon }, function(out, code)
            thumb_busy[it.path] = nil
            local p = (code == 0 and out) and out:match("^([^\n]+)") or nil
            thumbs[key] = p or false
            if p then last_sig = "" end
        end)
    end
    return nil
end

local function render()
    local rows = {}
    local sel_n = 0
    for i = 1, MAX_ITEMS do
        local it = entries[i]
        if it then
            local c = cells[it.name] or { col = 0, row = 0 }
            local is_sel = selected[it.path] == true
            if is_sel then sel_n = sel_n + 1 end
            local th = ensure_thumb(it)
            rows[i] = {
                name = it.name,
                label = it.label,
                ext = it.ext,
                thumb = th or "",
                has_img = (th ~= nil and th ~= ""),
                is_dir = it.is_dir,
                is_link = it.is_link,
                col = c.col,
                row = c.row,
                sel = is_sel,
                used = true,
                kind_id = it.kind_id,
            }
        else
            rows[i] = {
                name = "", label = "", ext = "", thumb = "", has_img = false,
                is_dir = false, is_link = false, col = 0, row = 0, sel = false, used = false, kind_id = 9,
            }
        end
    end
    model.df_items = rows
    fact.count = #entries
    fact.sel_count = sel_n
end

local function scan(force)
    if not cfg.shown then return end
    if scanning then scan_again = true; return end
    scanning = true
    run("python3", { "-c", SCAN_PY, desk_dir, cfg.show_hidden and "1" or "0" }, function(out, code)
        scanning = false
        if code == 0 and out and out ~= "" then
            local ok, list = pcall(json.decode, out)
            if ok and type(list) == "table" then
                for _, it in ipairs(list) do
                    local kid, klabel = kind_info(it)
                    it.kind_id = kid
                    it.kind = klabel
                end
                sort_entries(list)
                while #list > MAX_ITEMS do table.remove(list) end
                local parts = {}
                local alive = {}
                for _, it in ipairs(list) do
                    alive[it.path] = true
                    local key = it.path .. "|" .. tostring(it.mtime)
                    parts[#parts + 1] = it.name .. "|" .. it.label .. "|" .. tostring(it.mtime) .. "|" .. tostring(it.size) .. "|" .. tostring(thumbs[key] or "")
                end
                for p in pairs(selected) do
                    if not alive[p] then selected[p] = nil end
                end
                local sig = cfg.sort .. "#" .. (cfg.show_hidden and "1" or "0") .. "#" .. grid_c .. "x" .. grid_r .. "#" .. table.concat(parts, ";")
                if force or sig ~= last_sig then
                    last_sig = sig
                    entries = list
                    assign_cells(entries)
                    render()
                end
            end
        end
        if scan_again then
            scan_again = false
            scan(false)
        end
    end)
end

-- Helper: list selected items (or fallback single item)
local function targets(idx)
    if idx and idx >= 1 and entries[idx] and not selected[entries[idx].path] then
        return { entries[idx] }
    end
    local out = {}
    for _, it in ipairs(entries) do
        if selected[it.path] then out[#out + 1] = it end
    end
    if #out == 0 and idx and entries[idx] then out[1] = entries[idx] end
    return out
end

local function open_item(it)
    if not it then return end
    if it.is_app then
        run("gio", { "launch", it.path }, function(_, code)
            if code ~= 0 then run("xdg-open", { it.path }, function() end) end
        end)
        return
    end
    if it.is_dir then
        run("vitreus-files", { it.path }, function(_, code)
            if code ~= 0 then run("xdg-open", { it.path }, function() end) end
        end)
        return
    end
    run("xdg-open", { it.path }, function() end)
end

local function open_menu(rows)
    local out = {}
    menu_acts = {}
    for i = 1, 14 do
        local r = rows[i]
        if r then
            out[i] = {
                label = r.label or "",
                right_txt = r.right or "",
                checked = r.checked == true,
                sep = r.sep == true,
                danger = r.danger == true,
                used = true,
            }
            if r.fn then menu_acts[i - 1] = r.fn end
        else
            out[i] = { label = "", right_txt = "", checked = false, sep = false, danger = false, used = false }
        end
    end
    model.df_menu = out
    fact.menu_count = #rows
    fact.menu_open = true
end

local function close_menu()
    fact.menu_open = false
    menu_acts = {}
end

local function set_sort(mode)
    cfg.sort = mode
    fact.sort_mode = SORT_INDEX[mode] or 0
    cfg.positions = {}
    save()
    last_sig = ""
    scan(true)
end

local function start_rename(i)
    if i < 1 or not entries[i] then return end
    local c = cells[entries[i].name] or { col = 0, row = 0 }
    fact.rename_i = i - 1
    fact.rename_col = c.col
    fact.rename_row = c.row
    text.df_ren = entries[i].name
    fact.renaming = true
end

local function open_info(it)
    if not it then return end
    text.info_title = it.label
    text.info_kind = it.kind
    text.info_size = it.is_dir and "Folder" or fmt_size(it.size)
    text.info_mod = it.mod_txt
    text.info_perm = it.perm
    text.info_path = it.path
    text.info_ext = it.ext
    fact.info_kind_id = it.kind_id
    fact.info_open = true
end

local function show_desktop_menu()
    local rows = {
        { label = "New Folder", fn = function()
            local cmd = string.format('d=%s/"New Folder"; n=2; while [ -e "$d" ]; do d=%s/"New Folder $n"; n=$((n+1)); done; mkdir -- "$d"', sh_quote(desk_dir), sh_quote(desk_dir))
            run("sh", { "-c", cmd }, function() last_sig = ""; scan(true) end)
        end },
        { label = "New File", fn = function()
            local cmd = string.format('d=%s/"Untitled.txt"; n=2; while [ -e "$d" ]; do d=%s/"Untitled $n.txt"; n=$((n+1)); done; : > "$d"', sh_quote(desk_dir), sh_quote(desk_dir))
            run("sh", { "-c", cmd }, function() last_sig = ""; scan(true) end)
        end },
        { label = "Change Wallpaper…", fn = function()
            run("pleamar", { "--say", "vitreus", "emit wp_picker_toggle" }, function() end)
        end },
        { sep = true },
        { label = "Sort: Name", checked = cfg.sort == "name", fn = function() set_sort("name") end },
        { label = "Sort: Kind", checked = cfg.sort == "kind", fn = function() set_sort("kind") end },
        { label = "Sort: Date Modified", checked = cfg.sort == "date", fn = function() set_sort("date") end },
        { label = "Sort: Size", checked = cfg.sort == "size", fn = function() set_sort("size") end },
        { sep = true },
        { label = "Clean Up Grid", fn = function() cfg.positions = {}; save(); last_sig = ""; scan(true) end },
        { label = "Show Hidden Files", checked = cfg.show_hidden, fn = function()
            cfg.show_hidden = not cfg.show_hidden
            fact.show_hidden = cfg.show_hidden
            save()
            last_sig = ""
            scan(true)
        end },
        { label = "Edit Desktop…", fn = function()
            local open_cmd = 'if ! pleamar --say desktopedit "fact emon -1" "fact open true" >/dev/null 2>&1; then '
                .. 'setsid -f env PATH="$HOME/.local/bin:$PATH" vitreus-keep "${XDG_CONFIG_HOME:-$HOME/.config}/pleamar/shells/vitreus/desktopedit/desktopedit.plm" >/dev/null 2>&1 < /dev/null; '
                .. 'for _ in $(seq 1 20); do sleep 0.15; pleamar --say desktopedit "fact emon -1" "fact open true" >/dev/null 2>&1 && break; done; '
                .. 'fi'
            run("sh", { "-c", open_cmd }, function() end)
        end },
        { label = "Hide Desktop Files", fn = function()
            cfg.shown = false
            fact.shown = false
            save()
        end },
    }
    open_menu(rows)
end

local function show_file_menu(idx)
    local list = targets(idx)
    if #list == 0 then return end
    local single = (#list == 1) and list[1] or nil
    local rows = {
        { label = "Open", right = "Enter", fn = function()
            for _, it in ipairs(list) do open_item(it) end
        end },
    }
    if single then
        rows[#rows + 1] = { label = "Show in File Manager", fn = function()
            run("vitreus-files", { desk_dir }, function(_, code)
                if code ~= 0 then run("xdg-open", { desk_dir }, function() end) end
            end)
        end }
        rows[#rows + 1] = { sep = true }
        rows[#rows + 1] = { label = "Rename", right = "F2", fn = function() start_rename(idx) end }
    end
    rows[#rows + 1] = { label = "Duplicate", fn = function()
        for _, it in ipairs(list) do
            local cmd = string.format('d=%s" copy"; n=2; while [ -e "$d" ]; do d=%s" copy $n"; n=$((n+1)); done; cp -a -- %s "$d"', sh_quote(it.path), sh_quote(it.path), sh_quote(it.path))
            run("sh", { "-c", cmd }, function() last_sig = ""; scan(true) end)
        end
    end }
    rows[#rows + 1] = { label = "Compress (.tar.gz)", fn = function()
        for _, it in ipairs(list) do
            run("tar", { "-czf", it.path .. ".tar.gz", "-C", desk_dir, it.name }, function() last_sig = ""; scan(true) end)
        end
    end }
    if single then
        rows[#rows + 1] = { label = "Get Info", fn = function() info_idx = idx; open_info(single) end }
    end
    rows[#rows + 1] = { label = (#list > 1) and "Copy Paths" or "Copy Path", fn = function()
        local paths = {}
        for _, it in ipairs(list) do paths[#paths + 1] = it.path end
        run("wl-copy", { table.concat(paths, "\n") }, function() end)
    end }
    rows[#rows + 1] = { sep = true }
    rows[#rows + 1] = { label = (#list > 1) and ("Move " .. #list .. " Items to Trash") or "Move to Trash", right = "Del", danger = true, fn = function()
        for _, it in ipairs(list) do
            run("gio", { "trash", "--", it.path }, function() last_sig = ""; scan(true) end)
        end
    end }
    open_menu(rows)
end

-- Displace-aware grid drop solver
local function nearest_free(blocked, c0, r0)
    local best_c, best_r, best_d = c0, r0, 1e9
    for c = 0, math.max(0, grid_c - 1) do
        for r = 0, math.max(0, grid_r - 1) do
            if not blocked[c .. "," .. r] then
                local d = (c - c0) * (c - c0) + (r - r0) * (r - r0)
                if d < best_d then best_c, best_r, best_d = c, r, d end
            end
        end
    end
    return best_c, best_r
end

local function handle_drop(idx)
    local it = entries[idx]
    if not it then return end
    local origin = cells[it.name] or { col = 0, row = 0 }
    local sw = screen_w
    local pad_r = 16 + (tonumber(fact.room_r) or 0)
    local pad_t = 16 + math.max(tonumber(fact.room_t) or 0, 12)
    local tc = math.max(0, math.min(grid_c - 1, math.floor((sw - pad_r - (tonumber(fact.drag_px) or 0)) / CW)))
    local tr = math.max(0, math.min(grid_r - 1, math.floor(((tonumber(fact.drag_py) or 0) - pad_t) / CH)))

    local group = targets(idx)
    local in_group = {}
    for _, g in ipairs(group) do in_group[g.name] = true end

    local occupant = {}
    for nm, cell in pairs(cells) do
        if not in_group[nm] then occupant[cell.col .. "," .. cell.row] = nm end
    end

    local claimed = {}
    local next_pos = {}
    local displaced = {}
    -- Lead item first so group moves stay tight
    local ordered = { it }
    for _, g in ipairs(group) do
        if g.name ~= it.name then ordered[#ordered + 1] = g end
    end
    for _, g in ipairs(ordered) do
        local from = cells[g.name] or origin
        local want_c = (g.name == it.name) and tc or math.max(0, math.min(grid_c - 1, from.col + tc - origin.col))
        local want_r = (g.name == it.name) and tr or math.max(0, math.min(grid_r - 1, from.row + tr - origin.row))
        local sc, sr = want_c, want_r
        if claimed[sc .. "," .. sr] then sc, sr = nearest_free(claimed, sc, sr) end
        local k = sc .. "," .. sr
        claimed[k] = true
        next_pos[g.name] = { col = sc, row = sr }
        if occupant[k] then
            displaced[#displaced + 1] = { name = occupant[k], prefer = from }
            occupant[k] = nil
        end
    end

    local blocked = {}
    for k in pairs(claimed) do blocked[k] = true end
    for k in pairs(occupant) do blocked[k] = true end
    for _, d in ipairs(displaced) do
        local home = cells[d.name] or d.prefer
        local sc, sr = d.prefer.col, d.prefer.row
        if blocked[sc .. "," .. sr] then sc, sr = nearest_free(blocked, home.col, home.row) end
        blocked[sc .. "," .. sr] = true
        next_pos[d.name] = { col = sc, row = sr }
    end

    for _, item in ipairs(entries) do
        local np = next_pos[item.name] or cells[item.name]
        if np then
            cells[item.name] = np
            cfg.positions[item.name] = { col = np.col, row = np.row }
        end
    end
    save()
    render()
end

-- Event handlers
on("df_grid", function()
    refresh_monitor_size(function()
        assign_cells(entries)
        render()
    end)
end)

on("df_clear_sel", function()
    if next(selected) ~= nil then
        selected = {}
        render()
    end
end)

on("df_click", function(i)
    local idx = math.floor((tonumber(i) or -1) + 0.5) + 1
    local it = entries[idx]
    if not it then return end
    if dbl_idx == idx then
        dbl_idx = -1
        open_item(it)
        return
    end
    dbl_idx = idx
    dbl_gen = dbl_gen + 1
    local g = dbl_gen
    after(450, function() if dbl_gen == g then dbl_idx = -1 end end)
    selected = { [it.path] = true }
    render()
end)

on("df_drop", function(i)
    local idx = math.floor((tonumber(i) or -1) + 0.5) + 1
    handle_drop(idx)
end)

on("df_band_end", function()
    local x1 = math.min(tonumber(fact.band_x0) or 0, tonumber(fact.band_x1) or 0)
    local x2 = math.max(tonumber(fact.band_x0) or 0, tonumber(fact.band_x1) or 0)
    local y1 = math.min(tonumber(fact.band_y0) or 0, tonumber(fact.band_y1) or 0)
    local y2 = math.max(tonumber(fact.band_y0) or 0, tonumber(fact.band_y1) or 0)
    local sw = screen_w
    local pad_r = 16 + (tonumber(fact.room_r) or 0)
    local pad_t = 16 + math.max(tonumber(fact.room_t) or 0, 12)
    local picked = {}
    for _, it in ipairs(entries) do
        local c = cells[it.name]
        if c then
            local left = sw - pad_r - (c.col + 1) * CW
            local top = pad_t + c.row * CH
            if left < x2 and left + CW > x1 and top < y2 and top + CH > y1 then
                picked[it.path] = true
            end
        end
    end
    selected = picked
    render()
end)

on("df_bg_menu", function()
    selected = {}
    render()
    show_desktop_menu()
end)

on("df_file_menu", function(i)
    local idx = math.floor((tonumber(i) or -1) + 0.5) + 1
    local it = entries[idx]
    if not it then return end
    if not selected[it.path] then
        selected = { [it.path] = true }
        render()
    end
    show_file_menu(idx)
end)

on("df_menu_pick", function(m)
    local idx = math.floor((tonumber(m) or -1) + 0.5)
    local fn = menu_acts[idx]
    close_menu()
    if fn then fn() end
end)

on("df_menu_close", function() close_menu() end)

on("df_rename_start", function()
    for i, it in ipairs(entries) do
        if selected[it.path] then start_rename(i); return end
    end
end)

on("df_rename_go", function()
    local idx = math.floor((tonumber(fact.rename_i) or -1) + 0.5) + 1
    local it = entries[idx]
    local raw = tostring(text.df_ren or ""):gsub("^%s+", ""):gsub("%s+$", "")
    fact.renaming = false
    fact.rename_i = -1
    if not it or raw == "" or raw:find("/") or raw == it.name then return end
    local dest = desk_dir .. "/" .. raw
    if cfg.positions[it.name] then
        cfg.positions[raw] = cfg.positions[it.name]
        cfg.positions[it.name] = nil
        save()
    end
    run("mv", { "-n", "--", it.path, dest }, function()
        selected = { [dest] = true }
        last_sig = ""
        scan(true)
    end)
end)

on("df_rename_cancel", function()
    fact.renaming = false
    fact.rename_i = -1
end)

on("df_open_sel", function()
    for _, it in ipairs(targets(info_idx > 0 and info_idx or nil)) do open_item(it) end
end)

on("df_trash_sel", function()
    for _, it in ipairs(targets(nil)) do
        run("gio", { "trash", "--", it.path }, function() last_sig = ""; scan(true) end)
    end
end)

on("df_info_copy", function()
    local p = tostring(text.info_path or "")
    if p ~= "" then run("wl-copy", { p }, function() end) end
end)

on("df_info_close", function() fact.info_open = false; info_idx = -1 end)
on("df_refresh", function() last_sig = ""; scan(true) end)

on("fact:shown", function(v)
    local on = (v == true or v == 1)
    if on ~= cfg.shown then
        cfg.shown = on
        save()
    end
    if on then last_sig = ""; scan(true) end
end)

-- Resolve HOME, XDG_CACHE_HOME, and XDG Desktop directory cleanly (no os.getenv in sandboxed Luau)
run("sh", { "-c", 'printf "%s\\n%s\\n%s\\n" "$HOME" "${XDG_CACHE_HOME:-$HOME/.cache}" "$(xdg-user-dir DESKTOP 2>/dev/null || true)"' }, function(out, code)
    if code == 0 and out then
        local lines = {}
        for ln in (out .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = ln:gsub("\r$", "") end
        home = (lines[1] and lines[1] ~= "") and lines[1] or ""
        cache_dir = ((lines[2] and lines[2] ~= "") and lines[2] or (home .. "/.cache")) .. "/pleamar/desktopfiles/thumbs"
        local d = lines[3] or ""
        desk_dir = (d ~= "" and d ~= home) and d or (home .. "/Desktop")
    end
    refresh_monitor_size(function()
        if desk_dir ~= "" then scan(true) end
    end)
end)
every(2500, function() if desk_dir ~= "" and cfg.shown and not fact.renaming and not fact.drag_on then scan(false) end end)
