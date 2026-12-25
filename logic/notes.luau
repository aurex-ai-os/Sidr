-- The Desk's Notes (pages/desk_notes.plm): up to sixteen notes of ten lines each, the first line a note's title, kept in desk-notes.json,
-- in their own order (a new one comes first; Home's Notes widget moves them, `note_move`). One is open while `note_sel` is its place; its lines are the inputs `nl.0` .. `nl.9`, kept as they are typed.
-- Home's Notes widget shows them (the `notes` model). Other modules keep a note with the global `desk_note_add(title, lines)` (an answer in Ask, a Clip entry).
return function()
    local trf = require("logic/i18n")()
    local MAX, LINES = 16, 10
    local notes = {}                                      -- { lines = { ... }, t = when it was last changed }
    local sel = -1                                        -- the open one, as a place in `notes` (0-based), or -1
    local loading = false                                 -- the inputs are being filled from a note: their changes are not typing
    local function trim(s) return ((s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
    local function save()
        local out = {}
        for i, n in ipairs(notes) do out[i] = { lines = n.lines, t = n.t, c = n.c } end
        pcall(sys.call, "files.write", "desk-notes.json", { notes = out })
    end
    local function load()
        notes = {}
        local fresh = false                               -- a note saved before notes had a look of their own: it is given one, and kept
        local ok, s = pcall(sys.ask, "files.read", "desk-notes.json", "json")
        if ok and type(s) == "table" and type(s.notes) == "table" then
            for _, n in ipairs(s.notes) do
                if type(n) == "table" and type(n.lines) == "table" and #notes < MAX then
                    local ls = {}
                    for k = 1, LINES do ls[k] = type(n.lines[k]) == "string" and n.lines[k] or "" end
                    if tonumber(n.c) == nil then fresh = true end
                    notes[#notes + 1] = { lines = ls, t = tonumber(n.t) or 0, c = tonumber(n.c) or math.random(0, 19) }
                end
            end
        end
        if fresh then save() end
    end
    local function title_of(n)
        for _, l in ipairs(n.lines) do if trim(l) ~= "" then return trim(l) end end
        return tr("Untitled")
    end
    local function body_of(n, skip)                       -- the lines after the title that say something
        local out, past = {}, false
        for _, l in ipairs(n.lines) do
            local t = trim(l)
            if t ~= "" then
                if past or not skip then out[#out + 1] = t end
                past = true
            end
        end
        return out
    end
    -- the time of day as the shell writes it everywhere (`clock_text`, sidr.luau): 24-hour by the bar's switch or the session's locale
    local function when(t)
        if t <= 0 then return "" end
        local now = os.time()
        if os.date("%Y%m%d", t) == os.date("%Y%m%d", now) then
            return clock_text(tonumber(os.date("%H", t)), tonumber(os.date("%M", t)))
        end
        if now - t < 6 * 86400 then return os.date("%a", t) end
        return (os.date("%b %d", t):gsub(" 0", " "))
    end
    local function empty(n) return #body_of(n, false) == 0 end
    local function new_look()
        local prev = notes[1] and notes[1].c
        local c
        repeat c = math.random(0, 19) until not prev or c % 5 ~= prev % 5
        return c
    end
    local function render()
        local rows = {}
        for i, n in ipairs(notes) do
            local b = body_of(n, true)
            rows[i] = { title = title_of(n), sub = b[1] or "", body = table.concat(b, "\n"), when = when(n.t), c = n.c or 0 }
        end
        model.notes = rows
        fact.note_n = #notes
        fact.note_sel = sel
    end
    local function fill(n)
        loading = true
        for k = 0, LINES - 1 do text["nl." .. k] = n and n.lines[k + 1] or "" end
        after(50, function() loading = false end)
    end
    local function close_open()
        -- leaving a note: an empty one is not kept
        local n = sel >= 0 and notes[sel + 1]
        if n and empty(n) then table.remove(notes, sel + 1) end
        sel = -1
        fill(nil)
        save()
    end
    load()
    render()
    --  What this module writes itself is translated with tr(), and written again when the language changes (logic/language.luau runs these).
    table.insert(lang_hooks, render)

    -- The list is full: say so and keep them all. (A new note used to push the oldest one out without a word.)
    local function full()
        text.desk_ai_msg = trf("Notes are full ({n}): delete one first", { n = MAX })
        pcall(run, "notify-send", { "-a", "Sidr", tr("Notes are full"), trf("There is room for {n}. Delete one to keep another.", { n = MAX }) }, function() end)
    end

    -- (false when there was no room for it, and nothing was kept)
    function desk_note_add(title, lines)
        if sel >= 0 then close_open() end
        if #notes >= MAX then full(); render(); return false end
        local ls = { tostring(title or "") }
        for _, l in ipairs(lines or {}) do
            if #ls >= LINES then break end
            ls[#ls + 1] = tostring(l)
        end
        for k = #ls + 1, LINES do ls[k] = "" end
        table.insert(notes, 1, { lines = ls, t = os.time(), c = new_look() })
        save()
        render()
        return true
    end

    on("note_new", function()
        if sel >= 0 then close_open() end
        if #notes >= MAX then full(); render(); return end
        local ls = {}
        for k = 1, LINES do ls[k] = "" end
        table.insert(notes, 1, { lines = ls, t = os.time(), c = new_look() })
        sel = 0
        fill(notes[1])
        text.desk_ai_msg = ""
        render()
    end)
    on("note_open", function(i)
        i = tonumber(i) or -1
        if sel >= 0 and sel ~= i then close_open() end
        if not notes[i + 1] then render(); return end
        sel = i
        fill(notes[i + 1])
        text.desk_ai_msg = ""
        render()
    end)
    on("note_back", function() close_open(); render() end)
    -- Home's board: a note carried to another place (from * 100 + to, both places in the list). The open one keeps being the open one.
    on("note_move", function(v)
        v = tonumber(v) or -1
        local from, to = math.floor(v / 100), v % 100
        if from == to or not notes[from + 1] or not notes[to + 1] then return end
        local open = sel >= 0 and notes[sel + 1] or nil
        local n = table.remove(notes, from + 1)
        table.insert(notes, to + 1, n)
        if open then for i, x in ipairs(notes) do if x == open then sel = i - 1 end end end
        save()
        render()
    end)
    on("note_del", function(i)
        i = tonumber(i) or -1
        if not notes[i + 1] then return end
        table.remove(notes, i + 1)
        if sel == i then sel = -1; fill(nil) elseif sel > i then sel = sel - 1 end
        save()
        render()
    end)
    local pending = false
    for k = 0, LINES - 1 do
        on("text:nl." .. k, function(v)
            if loading or sel < 0 or not notes[sel + 1] then return end
            local n = notes[sel + 1]
            n.lines[k + 1] = tostring(v or "")
            n.t = os.time()
            if not pending then
                pending = true
                after(600, function() pending = false; save(); render() end)
            end
        end)
    end
    -- What another tool added, and the file read again while no note is open (pages/desk_decl.plm: `desk_shown`).
    on("desk_shown", function() text.desk_ai_msg = ""; if sel < 0 then load(); render() end end)

    -- ── with the note open ──
    local function note_text(n) return table.concat(body_of(n, false), "\n") end
    on("note_sticky", function()
        local n = sel >= 0 and notes[sel + 1]
        if not n or not desk_sticky_new then return end
        desk_sticky_new(note_text(n))
        text.desk_ai_msg = tr("Copied to the desktop")
    end)
    on("note_ai", function(k)
        local n = sel >= 0 and notes[sel + 1]
        if not n then return end
        local mine = sel
        local ask = ({
            [0] = "Tidy this note: fix spelling and punctuation, keep its meaning and its lines. First line is the title. At most ten lines.",
            [1] = "Make this note shorter: keep the title as the first line and the important points, at most six lines.",
            [2] = "Continue this note with a few more lines in the same voice. Reply with only the new lines, at most four.",
        })[tonumber(k) or -1]
        if not ask then return end
        desk_llm_ask(ask .. "\n\n" .. note_text(n), function(t)
            if not t or sel ~= mine then return end
            local got = {}
            for line in (t .. "\n"):gmatch("([^\n]*)\n") do got[#got + 1] = line end
            if tonumber(k) == 2 then
                local last = 0
                for i, l in ipairs(n.lines) do if trim(l) ~= "" then last = i end end
                for _, l in ipairs(got) do
                    if trim(l) ~= "" and last < LINES then last = last + 1; n.lines[last] = trim(l) end
                end
            else
                local ls, i = {}, 0
                for _, l in ipairs(got) do if trim(l) ~= "" and i < LINES then i = i + 1; ls[i] = trim(l) end end
                if i == 0 then return end
                for j = i + 1, LINES do ls[j] = "" end
                n.lines = ls
            end
            n.t = os.time()
            fill(n)
            save()
            render()
        end)
    end)

    -- ── Notes > Files: save, pin, and store shortcuts to ANY file type (or folder/link) in desk-files.json ──
    local FMAX = 40
    local files = {}                                      -- { path, name, tag, pinned, t }
    local home_dir = ""
    run("printenv", { "HOME" }, function(out, c) if c == 0 and out then home_dir = trim(out) end end)

    local function f_unescape(u) return (u:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
    local function f_msg(s)
        text.ntf_msg = s or ""
        if s and s ~= "" then
            local mine = s
            after(3200, function() if text.ntf_msg == mine then text.ntf_msg = "" end end)
        end
    end
    local function f_save()
        local out = {}
        for i, it in ipairs(files) do
            out[i] = { path = it.path, name = it.name, tag = it.tag, pinned = it.pinned == true, t = it.t or 0 }
        end
        pcall(sys.call, "files.write", "desk-files.json", { files = out })
    end
    local function f_sort()
        table.sort(files, function(a, b)
            if (a.pinned == true) ~= (b.pinned == true) then return a.pinned == true end
            return (a.t or 0) > (b.t or 0)
        end)
    end
    local function f_sub(path)
        if path:match("^https?://") then return tr("Web link") end
        local dir = path:match("^(.*)/[^/]+/*$") or "/"
        if home_dir ~= "" and dir == home_dir then return "~" end
        if home_dir ~= "" and dir:sub(1, #home_dir + 1) == home_dir .. "/" then return "~" .. dir:sub(#home_dir + 1) end
        return dir
    end
    local function f_render()
        f_sort()
        local rows = {}
        for i, it in ipairs(files) do
            rows[i] = {
                name = it.name or it.path,
                sub = f_sub(it.path or ""),
                path = it.path or "",
                tag = it.tag or "FILE",
                pinned = it.pinned == true,
            }
        end
        model.nt_files = rows
        fact.ntf_n = #files
    end
    local function f_load()
        files = {}
        local ok, s = pcall(sys.ask, "files.read", "desk-files.json", "json")
        if ok and type(s) == "table" and type(s.files) == "table" then
            for _, it in ipairs(s.files) do
                if type(it) == "table" and type(it.path) == "string" and it.path ~= "" and #files < FMAX then
                    files[#files + 1] = {
                        path = it.path,
                        name = type(it.name) == "string" and it.name ~= "" and it.name or (it.path:match("([^/]+)/*$") or it.path),
                        tag = type(it.tag) == "string" and it.tag ~= "" and it.tag or "FILE",
                        pinned = it.pinned == true,
                        t = tonumber(it.t) or 0,
                    }
                end
            end
        end
        f_render()
    end
    local function f_norm(raw)
        local p = trim(tostring(raw or ""))
        if p == "" then return nil end
        if (p:sub(1, 1) == '"' and p:sub(-1) == '"') or (p:sub(1, 1) == "'" and p:sub(-1) == "'") then
            p = p:sub(2, -2)
        end
        if p:match("^file://") then p = f_unescape(p:gsub("^file://localhost", ""):gsub("^file://", "")) end
        if p:sub(1, 2) == "~/" and home_dir ~= "" then p = home_dir .. p:sub(2) end
        if p == "~" and home_dir ~= "" then p = home_dir end
        return p ~= "" and p or nil
    end
    local function f_insert(p, tag)
        for i, x in ipairs(files) do
            if x.path == p then
                x.t = os.time()
                f_save()
                f_render()
                f_msg(tr("Already saved — moved to top"))
                return true
            end
        end
        if #files >= FMAX then
            f_msg(trf("Shortcut list is full ({n}): remove one first", { n = FMAX }))
            return false
        end
        local name = p:match("([^/]+)/*$") or p
        if p:match("^https?://") then name = (p:gsub("^https?://", "")):sub(1, 44) end
        table.insert(files, 1, { path = p, name = name, tag = tag, pinned = false, t = os.time() })
        f_save()
        f_render()
        f_msg(tr("Saved shortcut"))
        return true
    end
    function desk_note_file_add(raw)
        local p = f_norm(raw)
        if not p then return end
        if p:match("^https?://") then f_insert(p, "URL") return end
        run("test", { "-d", p }, function(_, dc)
            if dc == 0 then f_insert(p, "DIR") return end
            run("test", { "-e", p }, function(_, ec)
                if ec ~= 0 then
                    f_msg(tr("File not found — check the path"))
                    return
                end
                local name = p:match("([^/]+)/*$") or p
                local ext = name:match("%.(%w+)$")
                f_insert(p, ext and ext:sub(1, 4):upper() or "FILE")
            end)
        end)
    end

    f_load()
    table.insert(lang_hooks, f_render)
    on("desk_shown", function() f_load() end)
    on("ntf_add", function()
        local raw = text.ntf_in or ""
        if trim(raw) == "" then return end
        desk_note_file_add(raw)
        text.ntf_in = ""
    end)
    on("ntf_pick", function()
        run("sidr-pick-file", {}, function(out, code)
            if code == 3 then
                f_msg(tr("Install kdialog or zenity, or paste a path above"))
                return
            end
            if code ~= 0 or not out then return end
            for line in out:gmatch("[^\r\n]+") do
                if trim(line) ~= "" then desk_note_file_add(line) end
            end
        end)
    end)
    on("ntf_open", function(i)
        local it = files[(tonumber(i) or -1) + 1]
        if not it or not it.path then return end
        run("gio", { "open", it.path }, function(_, code)
            if code ~= 0 then f_msg(tr("Could not open shortcut (file moved?)")) end
        end)
    end)
    on("ntf_pin", function(i)
        local it = files[(tonumber(i) or -1) + 1]
        if not it then return end
        it.pinned = not (it.pinned == true)
        it.t = os.time()
        f_save()
        f_render()
        f_msg(it.pinned and tr("Pinned to top") or tr("Unpinned"))
    end)
    on("ntf_reveal", function(i)
        local it = files[(tonumber(i) or -1) + 1]
        if not it or not it.path or it.path:match("^https?://") then return end
        exec_on_desktop('PATH="$HOME/.local/bin:$PATH" sidr-files --reveal ' .. "'" .. it.path:gsub("'", "'\\''") .. "'")
    end)
    on("ntf_del", function(i)
        local idx = (tonumber(i) or -1) + 1
        if not files[idx] then return end
        table.remove(files, idx)
        f_save()
        f_render()
        f_msg(tr("Removed shortcut"))
    end)
end
