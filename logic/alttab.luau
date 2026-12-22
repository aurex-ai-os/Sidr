-- Windows-style Alt+Tab / Alt+Shift+Tab visual switcher for Sidr (`pages/alttab.plm`).
-- Uses live compositor thumbnails (`wthumbs` forwarded via `alttab_fx.thumbs`) and falls back to app icons
-- for minimized or unseen windows. Includes background and `sidr-minimized` windows in MRU order.
return function(apps_by_class, focus_window)
    local MAX_CARDS = 12
    local MAX_TH = 45
    local TH = {}
    local items = {}            -- ordered cards: { addr, cls, title, app, ws, active, minimized, icon, th }
    local open = false
    local loading = false
    local pending_dir = 0       -- queued step while initial hyprctl clients is in flight
    local pending_commit = false
    local pending_cancel = false
    local sel = 0               -- 0-based index into items

    alttab_fx = alttab_fx or {}

    local function has_min_tag(cl)
        if type(cl.tags) ~= "table" then return false end
        for _, tg in ipairs(cl.tags) do
            if type(tg) == "string" and tg:match("^sidr%-minimized") then return true end
        end
        return false
    end

    local function norm_addr(a)
        local s = tostring(a or ""):lower()
        return (s:gsub("^0x", ""))
    end

    local function release_thumbs()
        if fact.ov_open ~= true and not (tpx and tpx.open) then
            THUMB_UNTIL = os.time() + 4
            sys.call("thumbnails.live")
        end
    end

    local function match_thumbs()
        local taken = {}
        local map_rows = {}
        for slot = 1, MAX_TH do
            map_rows[slot] = { pos = -1, used = false, snap = false }
        end
        local function find_th(item, strict)
            local cls = (item.cls or ""):lower()
            local title = item.title or ""
            for t, e in ipairs(TH) do
                if not taken[t] and (e.app or ""):lower() == cls and (not strict or (e.title or "") == title) then
                    return t
                end
            end
            return nil
        end
        for i, item in ipairs(items) do
            local t = nil
            if not item.minimized then
                t = find_th(item, true) or find_th(item, false)
            end
            if t then
                taken[t] = true
                local has_pic = (TH[t] and (TH[t].picture or "") ~= "")
                item.snap = has_pic
                map_rows[t] = { pos = i - 1, used = true, snap = has_pic }
            else
                item.snap = false
            end
        end
        return map_rows
    end

    local function push_models()
        local map_rows = match_thumbs()
        local rows = {}
        for i = 1, MAX_CARDS do
            local it = items[i]
            if it then
                rows[i] = {
                    title = it.title,
                    app = it.app,
                    icon = it.icon,
                    ws = it.ws,
                    active = it.active,
                    minimized = it.minimized,
                    snap = it.snap == true,
                }
            else
                rows[i] = { title = "", app = "", icon = "application-x-executable", ws = 0, active = false, minimized = false, snap = false }
            end
        end
        model.at_map = map_rows
        model.at_items = rows
        fact.at_count = #items
        if #items > 0 then
            sel = math.max(0, math.min(sel, #items - 1))
        else
            sel = 0
        end
        fact.at_sel = sel
    end

    local function close_ui()
        open = false
        pending_commit = false
        pending_cancel = false
        pending_dir = 0
        fact.at_open = false
        release_thumbs()
    end

    local function activate_item(it)
        if not it or not it.addr or not it.addr:match("^%x+$") then return end
        local full = "0x" .. it.addr
        if it.minimized then
            exec_on_desktop('r="$HOME/.config/pleamar/shells/vitreus/bin/restore-minimized.sh"; [ -x "$r" ] || r="$HOME/.local/bin/restore-minimized.sh"; [ -x "$r" ] || r="$HOME/.config/hypr/scripts/restore-minimized.sh"; "$r" "address:' .. full .. '"')
            return
        end
        focus_window(it.addr, function()
            run("hyprctl", { "dispatch", 'hl.dsp.window.alter_zorder({ mode = "top", window = "address:' .. full .. '" })' }, function() end)
        end)
    end

    local function commit()
        if loading then
            pending_commit = true
            return
        end
        if not open then return end
        local target = items[sel + 1]
        close_ui()
        if target then activate_item(target) end
    end

    local function cancel()
        if loading then
            pending_cancel = true
            pending_commit = false
            return
        end
        if not open then return end
        close_ui()
    end

    local function step(dir)
        if #items == 0 then return end
        if #items == 1 then
            sel = 0
        else
            sel = (sel + dir) % #items
        end
        fact.at_sel = sel
    end

    local function cols_for(n)
        local c = math.max(1, math.min(n, MAX_CARDS))
        if c <= 5 then return c end
        if c == 6 then return 6 end
        return math.ceil(c / 2)
    end

    local function move_row(delta)
        local n = #items
        if n <= 6 then return end
        local cols = cols_for(n)
        local r = math.floor(sel / cols)
        local col = sel % cols
        local target = (r + delta) * cols + col
        if delta > 0 and r == 0 then
            if target >= n then target = n - 1 end
            sel = target
        elseif delta < 0 and r == 1 then
            if target < 0 then target = 0 end
            sel = target
        end
        fact.at_sel = sel
    end

    local function load_and_open(initial_dir)
        loading = true
        pending_dir = initial_dir
        pending_commit = false
        pending_cancel = false
        -- Close competing overlays cleanly
        fact.ov_open = false
        fact.wp_picker_open = false
        fact.dash_open = false
        if tostring(fact.panel) ~= "none" then fact.panel = "none" end

        run("hyprctl", { "-j", "clients" }, function(out, code)
            loading = false
            if pending_cancel then
                pending_cancel = false
                pending_dir = 0
                return
            end
            if code ~= 0 or not out or out == "" then
                pending_commit = false
                return
            end
            local ok, clients = pcall(json.decode, out)
            if not ok or type(clients) ~= "table" then
                pending_commit = false
                return
            end
            local active_ws = tonumber(fact["ws.active"]) or 1
            fact.at_ws = active_ws
            local list = {}
            for _, cl in ipairs(clients) do
                if type(cl) == "table" and cl.mapped ~= false then
                    local ws_obj = cl.workspace or {}
                    local ws_id = tonumber(ws_obj.id) or 0
                    local ws_name = tostring(ws_obj.name or "")
                    local is_min = has_min_tag(cl) or ws_name == "special:minimized"
                    if (not cl.hidden or is_min) and (ws_id > 0 or is_min) then
                        local cls = tostring(cl.class or cl.initialClass or "")
                        local addr = norm_addr(cl.address)
                        if addr:match("^%x+$") then
                            local title = tostring(cl.title or "")
                            if title == "" then title = cls ~= "" and cls or "Window" end
                            local fhid = tonumber(cl.focusHistoryID)
                            if fhid == nil or fhid < 0 then fhid = 9999 end
                            local ic = (dock_fx and dock_fx.icon_for and dock_fx.icon_for(cls)) or apps_by_class[cls:lower()] or cls:lower()
                            if ic == "" then ic = "application-x-executable" end
                            list[#list + 1] = {
                                addr = addr,
                                cls = cls,
                                app = cls ~= "" and cls or "Application",
                                title = title,
                                ws = ws_id > 0 and ws_id or active_ws,
                                active = (not is_min) and fhid == 0,
                                minimized = is_min,
                                fhid = fhid,
                                icon = ic,
                                snap = false,
                            }
                        end
                    end
                end
            end
            -- Current workspace first (MRU order), then other workspaces (workspace id, then MRU)
            table.sort(list, function(a, b)
                local aa = (a.ws == active_ws) and 0 or 1
                local bb = (b.ws == active_ws) and 0 or 1
                if aa ~= bb then return aa < bb end
                if aa == 1 and a.ws ~= b.ws then return a.ws < b.ws end
                if a.fhid ~= b.fhid then return a.fhid < b.fhid end
                return a.addr < b.addr
            end)
            while #list > MAX_CARDS do table.remove(list) end
            items = list
            if #items == 0 then
                pending_commit = false
                pending_dir = 0
                return
            end
            -- Select previous window on initial Alt+Tab, or wrap to last on Alt+Shift+Tab
            if #items == 1 then
                sel = 0
            elseif pending_dir < 0 then
                sel = (#items + pending_dir) % #items
            else
                sel = pending_dir % #items
            end
            pending_dir = 0

            if pending_commit then
                local target = items[sel + 1]
                pending_commit = false
                if target then activate_item(target) end
                return
            end

            open = true
            THUMB_UNTIL = os.time() + 86400
            sys.call("thumbnails.live", "all")
            push_models()
            fact.at_open = true
        end)
    end

    function alttab_fx.thumbs(list)
        TH = type(list) == "table" and list or {}
        if open and #items > 0 then
            push_models()
        end
    end

    on("at_next", function()
        if loading then pending_dir = pending_dir + 1; return end
        if not open then load_and_open(1); return end
        step(1)
    end)
    on("at_prev", function()
        if loading then pending_dir = pending_dir - 1; return end
        if not open then load_and_open(-1); return end
        step(-1)
    end)
    on("at_up", function() if open then move_row(-1) end end)
    on("at_down", function() if open then move_row(1) end end)
    on("at_commit", function() commit() end)
    on("at_cancel", function() cancel() end)
    on("at_pick", function(i)
        if not open then return end
        local idx = math.floor((tonumber(i) or -1) + 0.5)
        if idx >= 0 and idx < #items then
            sel = idx
            fact.at_sel = sel
            commit()
        end
    end)
    on("fact:at_open", function(v)
        if (v == false or v == 0) and open then
            open = false
            release_thumbs()
        end
    end)
end
