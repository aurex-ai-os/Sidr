-- The corner dock: the pinned apps in one row, in one of the two corners of the edge opposite the bar (see `cdk.*` in vitreus.plm). A pin keeps what it needs to be
-- drawn and started (`id`, `name`, `icon`, `exec`) so it shows before the apps list has arrived. Kept in dock-pins.json: `pins` in order, `corner` (0 or 1, the
-- scene's `cdk_corner`: where it was left) and `on` (the dock switched on). Pin from the launcher with a right click on an app's row (and again to let it go); in
-- the dock a click starts the app, a right click unpins it, and pulling it takes the dock to the other corner.
return function(with_dirs)
    local MAX = 8
    local MAX_OPEN = 8
    local pins = {}
    local slots = {}                  -- rendered items (pinned, optional separator, unpinned running windows)
    local running_by_pin = {}         -- pin index -> { addr, active }
    local open_apps = {}              -- unique unpinned running apps: { key, cls, addr, active, app, icon }
    local active_addr = ""
    local last_sig = ""
    local refresh_open
    local shown = true
    local mid_on = false               -- Settings > Bar: on the Island, the app dock and the add-on pill are one dock in the middle of the bottom edge (`dock_mid`)
    local ahc_on = false               -- Settings > Bar: with auto-hide, the clock stays at the top edge while the bar is away (`bar_ah_clock`)
    local ahc_scale = 1                -- Settings > Bar: how big the kept clock is, 1 to 2.5 (100 to 250 %; `bar_ah_clock_scale`, saved as `ahcs`)
    local ahc_side = 1                 -- Edit Desktop: the edge the kept clock docked to (1 top, 2 bottom, 3 left, 4 right; `bar_ah_clock_side`, saved as `ahcd`)
    local ahc_px, ahc_py = 0.5, 0.5    -- and its place along that edge, a fraction of the travel between the two ends (`bar_ah_clock_x`/`bar_ah_clock_y`, 0 and 1 flush; saved as `ahcx`/`ahcy`)
    local ah_on = false                -- Settings > Bar: the bar and the docks hide until the pointer is pushed against their edge (`bar_ah`; only written to `dock_fx.ah`, as `room_on`)
    local room_on = true               -- Settings > Bar: windows keep clear of the docks (kept here and only written to `dock_fx`: a handler reads that table as it was when it was made)
    local known = {}                  -- id -> the app as the apps service reports it, to keep the icons right
    local tiles = false               -- Settings > Bar: the apps as single-colour marks (`cdk_tiles`); each pin keeps its mark in `logo` once found

    local function save()
        pcall(sys.call, "files.write", "dock-pins.json", { pins = pins, corner = (fact.cdk_corner == 1 or fact.cdk_corner == true) and 1 or 0, on = shown, room = room_on, mid = mid_on, ah = ah_on, ahc = ahc_on, ahcs = ahc_scale, ahcd = ahc_side, ahcx = ahc_px, ahcy = ahc_py, tiles = tiles })
    end
    local was = 0                 -- whether the dock was out at the last `render`, for the room the windows keep clear of it (`dock_fx`, vitreus.luau)
    local function norm(s)
        return (tostring(s or ""):lower():gsub("%.desktop$", ""):gsub("[^%w]", ""))
    end
    local function match_pin_cls(p, cls)
        local c = norm(cls)
        if c == "" then return false end
        local id = norm(p.id)
        local nm = norm(p.name)
        local ex = norm((p.exec or ""):match("([^/%s]+)") or "")
        return (id ~= "" and (id == c or id:find(c, 1, true) or c:find(id, 1, true)))
            or (nm ~= "" and (nm == c or nm:find(c, 1, true)))
            or (ex ~= "" and (ex == c or ex:find(c, 1, true) or c:find(ex, 1, true)))
    end
    local function find_app_for_class(cls)
        local c = norm(cls)
        if c == "" then return nil end
        local partial
        for id, a in pairs(known) do
            local nid = norm(id)
            local nnm = norm(a.name)
            local nex = norm((a.exec or ""):match("([^/%s]+)") or "")
            if nid == c or nex == c or nnm == c then return a end
            if not partial and ((#c >= 3 and (nid:find(c, 1, true) or nnm:find(c, 1, true) or nex:find(c, 1, true)))
                or (#nid >= 3 and c:find(nid, 1, true))) then
                partial = a
            end
        end
        return partial
    end
    dock_fx = dock_fx or {}
    function dock_fx.icon_for(cls)
        local a = find_app_for_class(cls)
        if a and a.icon and a.icon ~= "" then return a.icon end
        return nil
    end
    local function render()
        local rows = {}
        slots = {}
        for i, p in ipairs(pins) do
            local st = running_by_pin[i]
            rows[#rows + 1] = {
                icon = p.icon or "",
                logo = p.logo or "",
                mono = (p.logo or "") ~= "",
                running = st ~= nil,
                active = st ~= nil and st.active == true,
                sep = false,
            }
            slots[#slots + 1] = { kind = "pin", pin_i = i, addr = st and st.addr or nil, minimized = st and st.minimized == true }
        end
        if #pins > 0 and #open_apps > 0 then
            rows[#rows + 1] = { icon = "", logo = "", mono = false, running = false, active = false, sep = true }
            slots[#slots + 1] = { kind = "sep" }
        end
        for _, o in ipairs(open_apps) do
            rows[#rows + 1] = {
                icon = o.icon or "",
                logo = "",
                mono = false,
                running = true,
                active = o.active == true,
                sep = false,
            }
            slots[#slots + 1] = { kind = "open", addr = o.addr, app = o.app, cls = o.cls, minimized = o.minimized == true }
        end
        model.cdk_pins = rows
        fact.cdk_on = shown
        fact.cdk_tiles = tiles
        local out = shown and #rows or 0
        if out ~= was then was = out; dock_fx.nc = out; dock_fx.c = out > 0; dock_fx.changed() end
    end
    local function clean_exec(e)
        e = (e or ""):gsub("%%%%", "\1"):gsub("%%[fFuUdDnNickvm]", ""):gsub("\1", "%%")
        return (e:gsub("^%s+", ""):gsub("%s+$", ""))
    end
    local function take(list)
        for _, p in ipairs(type(list) == "table" and list or {}) do
            if type(p) == "table" and type(p.exec) == "string" and #pins < MAX then pins[#pins + 1] = p end
        end
    end

    local ok, saved = pcall(sys.ask, "files.read", "dock-pins.json", "json")
    if ok and type(saved) == "table" then
        take(saved.pins)
        take(saved.a)                 -- an earlier file had one list for each corner
        take(saved.b)
        if saved.on == false then shown = false end
        if saved.room == false then room_on = false; dock_fx.enabled = false end
        if saved.mid == true then mid_on = true; dock_fx.mid = true end
        if saved.ah == true then ah_on = true; dock_fx.ah = true end
        if saved.ahc == true then ahc_on = true end
        if type(saved.ahcs) == "number" then ahc_scale = math.max(1, math.min(2.5, saved.ahcs)) end
        if type(saved.ahcx) == "number" then ahc_px = math.max(0, math.min(1, saved.ahcx)) end
        if type(saved.ahcy) == "number" then ahc_py = math.max(0, math.min(1, saved.ahcy)) end
        if type(saved.ahcd) == "number" then ahc_side = math.max(1, math.min(4, math.floor(saved.ahcd + 0.5))) end
        if saved.tiles == true then tiles = true end
        fact.cdk_corner = saved.corner == 1 and 1 or 0
    end
    fact.bar_ah_clock_x = ahc_px
    fact.bar_ah_clock_y = ahc_py
    fact.bar_ah_clock_side = ahc_side
    render()

    -- The marks: a brand's logo from Simple Icons (simpleicons.org, CC0), fetched once into the data folder (dock-logos/), by the names its slugs are
    -- likely to be (the app's name squeezed, the last part of its id); else the icon theme's own `-symbolic` drawing of the app. A pin keeps what was
    -- found (`logo`, "" for nothing) and `looked`, so nothing is asked twice. Only while that look is on. A logo is fetched beside its place (`.part`)
    -- and moved there once whole, and one already there counts only when it has its closing tag: a download cut off by the time limit left half a
    -- drawing that was then taken for the logo ever after.
    local ALIAS = { ["google-chrome"] = "googlechrome", ["google-chrome-stable"] = "googlechrome", ["firefox"] = "firefoxbrowser", ["org.mozilla.firefox"] = "firefoxbrowser",
        ["signal-desktop"] = "signal", ["org.signal.Signal"] = "signal", ["com.discordapp.Discord"] = "discord", ["com.spotify.Client"] = "spotify",
        ["org.telegram.desktop"] = "telegram", ["steam"] = "steam", ["com.valvesoftware.Steam"] = "steam", ["obsidian"] = "obsidian", ["md.obsidian.Obsidian"] = "obsidian" }
    local function slugs(p)
        local out, seen = {}, {}
        local function add(v)
            v = (v or ""):lower():gsub("%+", "plus"):gsub("&", "and"):gsub("[^%w]", "")
            if #v > 1 and not seen[v] then seen[v] = true; out[#out + 1] = v end
        end
        local id = (p.id or ""):gsub("%.desktop$", "")
        add(ALIAS[id])
        add(p.name)
        local last = id:match("([^%.]+)$") or id
        add(last)
        add((last:gsub("%-stable$", ""):gsub("%-desktop$", ""):gsub("%-browser$", "")))
        add((p.name or ""):match("^(%S+)"))
        return out
    end
    local function brand(dir, list, k, done)
        if k > #list then return done(nil) end
        local f = dir .. "/" .. list[k] .. ".svg"
        run("grep", { "-q", "</svg>", f }, function(_, c)
            if c == 0 then return done(f) end
            run("curl", { "-fsSL", "--max-time", "8", "-o", f .. ".part", "https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/" .. list[k] .. ".svg" }, function(_, c2)
                if c2 ~= 0 then return brand(dir, list, k + 1, done) end
                run("mv", { "-f", f .. ".part", f }, function(_, c3)
                    if c3 == 0 then done(f) else brand(dir, list, k + 1, done) end
                end)
            end)
        end)
    end
    local function symbolic(d, p, done)
        local base = (p.icon or ""):match("([^/]+)$") or ""
        base = base:gsub("%.svg$", ""):gsub("%.png$", ""):gsub("%.xpm$", "")      -- (an icon's name has dots of its own: org.remmina.Remmina)
        if base == "" then return done(nil) end
        run("find", { "/usr/share/icons", d.home .. "/.local/share/icons", "-name", base .. "-symbolic.svg", "-print", "-quit" }, function(out, c)
            local f = c == 0 and (out or ""):match("^([^\n]+)") or nil
            done(f)
        end)
    end
    local looking = false
    local function find_logos()
        if not tiles or looking then return end
        local p
        for _, q in ipairs(pins) do if not q.looked then p = q; break end end
        if not p then return end
        looking = true
        with_dirs(function(d)
            local dir = d.data .. "/dock-logos"
            run("mkdir", { "-p", dir }, function()
                brand(dir, slugs(p), 1, function(f)
                    local function took(g)
                        p.logo = g or ""; p.looked = true; looking = false
                        save(); render()
                        find_logos()
                    end
                    if f then took(f) else symbolic(d, p, took) end
                end)
            end)
        end)
    end
    for _, q in ipairs(pins) do if q.looked and (q.logo or "") == "" then q.looked = nil end end   -- nothing found last time: looked for again once a start
    -- A mark kept from before whose file has gone since (the data folder cleared, an icon theme removed) would leave its tile empty, the app's own
    -- icon being drawn only for a pin with no mark: it is forgotten and looked for again.
    for _, q in ipairs(pins) do
        if (q.logo or "") ~= "" then
            run("test", { "-s", q.logo }, function(_, c)
                if c == 0 then return end
                q.logo = ""; q.looked = nil
                save(); render()
                find_logos()
            end)
        end
    end
    find_logos()
    on("cdk_tiles_toggle", function()
        tiles = not tiles
        save(); render()
        find_logos()
    end)

    local function find(a)
        local id = a.id or a.name or ""
        for i, p in ipairs(pins) do if p.id == id then return i end end
    end
    -- Called by the launcher (vitreus.luau) with the app a row stands for.
    function cdk_pinned(a) return type(a) == "table" and find(a) ~= nil end
    -- A right click on an app's row: pin it, or let it go. True when pinned, false when unpinned, nil when nothing could be done.
    function cdk_toggle(a)
        if type(a) ~= "table" or not a.exec then return nil end
        local i = find(a)
        if i then
            table.remove(pins, i)
            save(); render(); last_sig = ""; if refresh_open then refresh_open() end
            return false
        end
        if #pins >= MAX then return nil end
        local id = a.id or a.name or ""
        pins[#pins + 1] = { id = id, name = a.name or id, icon = a.icon or "", exec = a.exec, terminal = a.terminal == true or nil }
        save(); render(); last_sig = ""; if refresh_open then refresh_open() end
        find_logos()
        return true
    end

    local function has_min_tag(cl)
        if type(cl.tags) ~= "table" then return false end
        for _, tg in ipairs(cl.tags) do
            if type(tg) == "string" and tg:match("^sidr%-minimized") then return true end
        end
        return false
    end
    local function focus_addr(addr, minimized)
        if type(addr) == "string" and addr:match("^0x%x+$") then
            if minimized then
                exec_on_desktop('r="$HOME/.config/pleamar/shells/vitreus/bin/restore-minimized.sh"; [ -x "$r" ] || r="$HOME/.config/hypr/scripts/restore-minimized.sh"; "$r" "address:' .. addr .. '"')
                return true
            end
            run("hyprctl", { "dispatch", 'hl.dsp.focus({ window = "address:' .. addr .. '" })' }, function() end)
            return true
        end
        return false
    end
    on("cdk_go", function(i)
        local s = slots[math.floor(i + 0.5) + 1]
        if not s or s.kind == "sep" then return end
        if s.kind == "open" then
            focus_addr(s.addr, s.minimized)
            return
        end
        local p = pins[s.pin_i]
        if not p then return end
        if s.addr and focus_addr(s.addr, s.minimized) then return end
        exec_on_desktop(p.terminal and in_terminal(clean_exec(p.exec)) or clean_exec(p.exec))
    end)
    on("cdk_unpin", function(i)
        local s = slots[math.floor(i + 0.5) + 1]
        if not s or s.kind == "sep" then return end
        if s.kind == "open" then
            -- Right-click an open unpinned app to pin it directly to the dock.
            if s.app then cdk_toggle(s.app) end
            return
        end
        if not pins[s.pin_i] then return end
        table.remove(pins, s.pin_i)
        save(); render(); last_sig = ""; if refresh_open then refresh_open() end
    end)
    on("fact:cdk_corner", function() save() end)
    fact.bar_dockroom = room_on
    fact.dock_mid = mid_on
    fact.bar_ah = ah_on
    fact.bar_ah_clock = ahc_on
    local function show_ahc_size()
        fact.bar_ah_clock_scale = ahc_scale
        text.bar_ah_clock_text = string.format("%d%%", math.floor(ahc_scale * 100 + 0.5))
    end
    show_ahc_size()
    on("bar_ah_clock_toggle", function()       -- Settings > Bar: keep the clock at the top edge while the bar is auto-hidden
        ahc_on = not ahc_on
        fact.bar_ah_clock = ahc_on
        save()
    end)
    local ahc_pending = 0
    on("bar_ah_clock_size", function(t)        -- Settings > Bar: how big the kept clock is (the slider's 0..1, 100 % to 250 % in 5 % steps)
        local v = math.max(0, math.min(1, tonumber(t) or 0))
        ahc_scale = math.floor((1 + 1.5 * v) * 20 + 0.5) / 20
        show_ahc_size()
        ahc_pending = ahc_pending + 1
        local mine = ahc_pending
        after(400, function()
            if mine ~= ahc_pending then return end
            save()
        end)
    end)
    on("bar_ah_clock_place", function(p)       -- Edit Desktop: the kept clock was let go (the edge it docked to and its place along it, a fraction of the travel between the ends)
        ahc_side = math.max(1, math.min(4, math.floor(((p and p.side) or 1) + 0.5)))
        ahc_px = math.max(0, math.min(1, (p and p.x) or 0.5))
        ahc_py = math.max(0, math.min(1, (p and p.y) or 0.5))
        fact.bar_ah_clock_side = ahc_side
        fact.bar_ah_clock_x = ahc_px
        fact.bar_ah_clock_y = ahc_py
        save()
    end)
    on("bar_ah_toggle", function()             -- Settings > Bar: auto-hide the bar and the docks (the windows take their room while it is on)
        ah_on = not ah_on
        dock_fx.ah = ah_on
        fact.bar_ah = ah_on
        save()
        dock_fx.changed()
        after(120, function()
            exec_on_desktop('t="$HOME/.config/pleamar/shells/vitreus/bin/toggle-maximize.sh"; [ -x "$t" ] || t="$HOME/.local/bin/toggle-maximize.sh"; [ -x "$t" ] || t="$HOME/.config/hypr/scripts/toggle-maximize.sh"; [ -x "$t" ] && "$t" --snap-all')
        end)
    end)
    on("dock_mid_toggle", function()
        mid_on = not mid_on
        dock_fx.mid = mid_on
        fact.dock_mid = mid_on
        save()
        dock_fx.changed()          -- (the room the windows keep clear of it follows its height)
    end)
    on("bar_dockroom_toggle", function()       -- Settings > Bar: windows keep clear of the docks, or go under them
        room_on = not room_on
        dock_fx.enabled = room_on
        fact.bar_dockroom = room_on
        save()
        dock_fx.changed()
    end)
    on("cdk_show_toggle", function() shown = not shown; save(); render() end)
    on("fact:cdk_on", function(v) local b = v == true or v == 1; if b ~= shown then shown = b; save(); render() end end)

    -- Track opened windows (pinned & unpinned) on Hyprland so the dock shows running dots + unpinned apps after a divider.
    refresh_open = function()
        if not shown then return end
        run("hyprctl", { "-j", "clients" }, function(out, code)
            if code ~= 0 or not out then return end
            local okc, clients = pcall(json.decode, out)
            if not okc or type(clients) ~= "table" then return end
            local new_pin_run = {}
            local new_open = {}
            local seen_open = {}
            for _, cl in ipairs(clients) do
                local is_min = type(cl) == "table" and has_min_tag(cl)
                if type(cl) == "table" and cl.mapped ~= false and (not cl.hidden or is_min) then
                    local cls = tostring(cl.class or cl.initialClass or "")
                    local addr = tostring(cl.address or "")
                    local is_act = (not is_min) and active_addr ~= "" and addr == active_addr
                    if cls ~= "" and addr:match("^0x%x+$") then
                        local matched_pin = nil
                        for i, p in ipairs(pins) do
                            if match_pin_cls(p, cls) then matched_pin = i; break end
                        end
                        if matched_pin then
                            local cur = new_pin_run[matched_pin]
                            if not cur or is_act then new_pin_run[matched_pin] = { addr = addr, active = is_act, minimized = is_min } end
                        else
                            local key = norm(cls)
                            local cur = seen_open[key]
                            if not cur then
                                if #new_open < MAX_OPEN then
                                    local a = find_app_for_class(cls)
                                    local icon = (a and a.icon and a.icon ~= "") and a.icon or cls:lower()
                                    local entry = { key = key, cls = cls, addr = addr, active = is_act, minimized = is_min, app = a, icon = icon }
                                    seen_open[key] = entry
                                    new_open[#new_open + 1] = entry
                                end
                            elseif is_act then
                                cur.addr = addr
                                cur.active = true
                                cur.minimized = false
                            end
                        end
                    end
                end
            end
            local sig_parts = {}
            for i = 1, #pins do
                local st = new_pin_run[i]
                sig_parts[#sig_parts + 1] = "P" .. i .. ":" .. (st and (st.addr .. (st.active and "*" or "")) or "-")
            end
            for _, o in ipairs(new_open) do
                sig_parts[#sig_parts + 1] = "O" .. o.key .. ":" .. o.addr .. (o.active and "*" or "") .. ":" .. o.icon
            end
            local sig = table.concat(sig_parts, "|")
            if sig ~= last_sig then
                last_sig = sig
                running_by_pin = new_pin_run
                open_apps = new_open
                render()
            end
        end)
    end

    -- An icon theme change or an app that came later: refresh the pins' icons from what the apps service says.
    sys.watch("apps", function(list)
        local changed = false
        for _, a in ipairs(list or {}) do known[a.id or a.name or ""] = a end
        for _, p in ipairs(pins) do
            local a = known[p.id]
            if a and a.icon and a.icon ~= p.icon then p.icon = a.icon; changed = true end
        end
        if changed then render() end
        last_sig = ""
        refresh_open()
    end)
    sys.watch("window", function(w)
        active_addr = (type(w) == "table" and tostring(w.address or w.id or "")) or ""
        refresh_open()
    end)
    sys.watch("workspaces", function() refresh_open() end)
    after(1200, refresh_open)
    every(2500, refresh_open)
end
