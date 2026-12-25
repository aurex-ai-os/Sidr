-- The About page of the settings (System): the build this shell runs from, and how to update it. Sidr is a git
-- checkout in its config folder, so its build is that commit plus pleamar's version. Checking is a `git fetch`,
-- updating is `git reset --hard` to the remote's tip (edits to tracked files are first saved as a patch in .git), and after it the shell is started again
-- the way the Bar page does it: a command left running on its own (`setsid`) that asks this one to quit and opens the
-- scene afresh (after the pull, `install.sh --refresh` sets up what the new version needs). ssh is told not to ask for anything, so a fetch that needs a passphrase fails instead of hanging.
return function(key, with_dirs)
    local A = { busy = false, dir = nil, src = nil, shell_behind = 0, pl_behind = 0 }
    -- A reload of this logic (an update rewrites it) leaves the scene's facts as they were: a check cut off in the middle would stay "Checking…" for good.
    fact.about_busy = false
    -- The count too: kept from before the reload, with busy cleared, it lit Update & restart with nothing left to fetch (the reload an update's
    -- own reset sets off did that). Not known until the next check.
    fact.about_behind = -1
    text.about_msg = ""
    -- pleamar's source folders that matter to this shell: pleamar itself, and pleamar-wm when it is installed (a pleamar-alone install has no pleamar-wm, and nothing to tell about it). (The
    -- installer, `pleamar-update`, also keeps Marea's source, another shell: nothing of Sidr's to be told about.)
    -- Release counter disabled by default in Sidr Design (see README.md).
    -- disabled in this Sidr fork so updates never ping upstream Sidr telemetry.
    local COUNT_URL = ""
    local RESTART = [[
P="$1"; L="$2"
export PATH="$HOME/.local/bin:$PATH"
pleamar --say sidr quit >/dev/null 2>&1
i=0
while pgrep -f "^([^ ]*/)?pleamar --scene $P" >/dev/null && [ $i -lt 15 ]; do sleep 0.2; i=$((i+1)); done
pkill -f "^([^ ]*/)?pleamar --scene $P"
pkill -f "^([^ ]*/)?pleamar --scene .*/sidr/desktop"  # restarts all desktop* widgets (clock, sysmon, sun, cards/trash, notes, edit, desktopweather, desktopmedia)
# and the add-ons that are running, the shell's own and the person's: an update has just rewritten their files under them, and a scene read
# again in place keeps the surfaces it was started with (one that went from a copy per monitor to a single panel kept all its copies, #62)
pkill -f "^([^ ]*/)?pleamar --scene .*/sidr/addons/"
pkill -f "^([^ ]*/)?pleamar --scene .*/pleamar/sidr-addons/"
sleep 0.3
[ "$(stat -c %s "$L" 2>/dev/null || echo 0)" -gt 1048576 ] && mv -f "$L" "$L.1"
# under its keeper when there is one (bin/sidr-keep): a keeper already looking after it starts it again itself
command -v sidr-keep >/dev/null 2>&1 && exec sidr-keep "$P" "$L"
exec pleamar --scene "$P" --no-hud >>"$L" 2>&1
]]
    local SSH = "core.sshCommand=ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=5 -o ServerAliveCountMax=3"

    local function push_xfer(row)
        local act = row and {
            shell_updates = true,
            fn = function()
                fact.set_page = "pg_updates"
                fact.panel = "settings"
                run("pleamar", { "--say", "sidr", "fact set_page pg_updates", "fact panel settings" }, function() end)
            end,
        } or nil
        SHELL_UPD_ROW = row
        SHELL_UPD_ACT = act
        if XFER_SHELL_UPDATE then XFER_SHELL_UPDATE(row, act) end
    end

    local function busy(b, msg, patience)
        A.busy = b
        fact.about_busy = b
        if msg then text.about_msg = msg end
        -- A network command that hangs (a connection that stalls instead of failing, on a flaky network) must not leave the page
        -- busy for good, so after a while it lets go of it: the page is usable again, and a late answer only fills in its text.
        A.gen = (A.gen or 0) + 1
        if b then
            local mine = A.gen
            after(patience or 45000, function()
                if A.gen == mine and A.busy then
                    A.busy = false
                    fact.about_busy = false
                    text.about_msg = tr("That took too long and was given up on. Check the network and try again.")
                end
            end)
        end
    end

    local function git(args, cb)
        local full = { "-C", A.dir, "-c", SSH }
        for _, a in ipairs(args) do full[#full + 1] = a end
        run("git", full, cb)
    end

    -- The same, in one of pleamar's source folders (the ones `pleamar-update` keeps).
    local function git_in(repo, args, cb)
        local full = { "-C", A.src .. "/" .. repo, "-c", SSH }
        for _, a in ipairs(args) do full[#full + 1] = a end
        run("git", full, cb)
    end

    -- Is version a ("0.3.11") newer than b ("0.3.9")? Numbers, part by part: as text, 0.3.9 would come out ahead.
    local function newer(a, b)
        local x, y = {}, {}
        for n in a:gmatch("%d+") do x[#x + 1] = tonumber(n) end
        for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
        for i = 1, math.max(#x, #y) do
            local p, q = x[i] or 0, y[i] or 0
            if p ~= q then return p > q end
        end
        return false
    end

    local function lines(out)
        local t = {}
        for l in (out or ""):gmatch("[^\n]+") do t[#t + 1] = l end
        return t
    end

    -- Populate model.upd_log with incoming remote commits (is_new=true) followed by past installed commits (is_new=false).
    local function read_changelog()
        if not A.dir then return end
        local fmt = "--format=%h%x1f%cd%x1f%s"
        local date_fmt = "--date=format:%b %d, %Y"
        local function parse_rows(out, is_new)
            local rows = {}
            for _, ln in ipairs(lines(out)) do
                local h, d, s = ln:match("^([^\x1f]*)\x1f([^\x1f]*)\x1f(.*)$")
                if h and s then
                    rows[#rows + 1] = { title = s, meta = h .. (d ~= "" and (" · " .. d) or ""), is_new = is_new }
                end
            end
            return rows
        end
        git({ "log", "-n", "15", "--no-merges", fmt, date_fmt, "HEAD..@{u}" }, function(new_out, nc)
            local new_rows = (nc == 0) and parse_rows(new_out, true) or {}
            local past_lim = tostring(math.max(15, 30 - #new_rows))
            git({ "log", "-n", past_lim, "--no-merges", fmt, date_fmt, "HEAD" }, function(past_out, pc)
                local past_rows = (pc == 0) and parse_rows(past_out, false) or {}
                local all = {}
                for _, r in ipairs(new_rows) do all[#all + 1] = r end
                for _, r in ipairs(past_rows) do
                    if #all >= 30 then break end
                    all[#all + 1] = r
                end
                model.upd_log = all
                if #new_rows > 0 then
                    text.upd_summary = #new_rows .. " new · " .. #past_rows .. " past"
                else
                    text.upd_summary = tr("Up to date") .. " · " .. #past_rows .. " " .. tr("past")
                end
            end)
        end)
    end

    local function esc(t) return (t:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
    local function notify_update(force)
        if not A.dir then return end
        git({ "rev-parse", "@{u}" }, function(head, c0)
            local tip = lines(head)[1]
            if c0 ~= 0 or not tip or not tip:match("^%x+$") then return end
            if not force then
                local ok, saved = pcall(sys.ask, "files.read", "update-notified.json", "json")
                if ok and type(saved) == "table" and saved.tip == tip then return end
            end
            local function tell(subs)
                if #subs == 0 then return end
                local body, shown = {}, math.min(#subs, 6)
                for i = 1, shown do body[i] = "• " .. esc(subs[i]) end
                if #subs > shown then body[#body + 1] = "…and " .. (#subs - shown) .. " more" end
                body[#body + 1] = ""
                body[#body + 1] = tr("Open Settings › Updates to review the changelog and install it.")
                pcall(sys.call, "files.write", "update-notified.json", { tip = tip })
                run("notify-send", { "-u", "critical", "-a", "Sidr", tr("New Sidr update available — install it"), table.concat(body, "\n") }, function() end)
            end
            git({ "log", "--no-merges", "--format=%s", "HEAD..@{u}" }, function(out, c1)
                if c1 ~= 0 then return end
                local subs = lines(out)
                if #subs > 0 then return tell(subs) end
                git({ "log", "--format=%s", "HEAD..@{u}" }, function(out2, c2)
                    if c2 == 0 then tell(lines(out2)) end
                end)
            end)
        end)
    end

    -- This shell's commit, its branch, whether there is anything of yours not committed, and pleamar's version.
    local function read_build()
        git({ "log", "-1", "--format=%h%n%cd%n%s", "--date=format:" .. tr("%b %d, %Y") }, function(out, code)
            local l = lines(out)
            if code ~= 0 or #l < 3 then
                text.about_commit = tr("not a git checkout")
                text.about_date = ""
                text.about_sub = ""
                return
            end
            text.about_date = l[2]
            text.about_sub = l[3]
            git({ "rev-parse", "--abbrev-ref", "HEAD" }, function(b)
                local branch = lines(b)[1] or ""
                git({ "status", "--porcelain", "--untracked-files=no" }, function(st)
                    local dirty = #lines(st) > 0
                    text.about_commit = l[1] .. (branch ~= "" and (" · " .. branch) or "") .. (dirty and (" · " .. tr("local changes")) or "")
                end)
            end)
        end)
        run("pleamar", { "--version" }, function(out)
            text.about_pl = lines(out)[1] or tr("unknown")
        end)
    end

    local function check(after)
        if A.busy then return end
        busy(true, tr("Checking…"))
        git({ "fetch", "--quiet" }, function(_, code)
            if code ~= 0 then
                fact.about_behind = -1
                return busy(false, tr("Couldn't reach the remote. Is there a network, and an ssh key that needs no passphrase?"))
            end
            git({ "rev-list", "--count", "HEAD..@{u}" }, function(behind, c1)
                git({ "rev-list", "--count", "@{u}..HEAD" }, function(ahead, c2)
                    local n = tonumber(lines(behind)[1] or "")
                    local m = tonumber(lines(ahead)[1] or "") or 0
                    if c1 ~= 0 or n == nil then
                        fact.about_behind = -1
                        return busy(false, tr("This branch doesn't follow a remote one, so there is nothing to check."))
                    end
                    A.shell_behind = n
                    local msg
                    if n == 0 then msg = nil
                    else msg = n == 1 and "1 shell update available." or (n .. " shell updates available.") end
                    -- Then pleamar itself: its source folders, fetched and counted the same way.
                    A.pl_behind = 0
                    local repos = { "pleamar" }
                    local pl_unreachable = false
                    local function repo(i)
                        local r = repos[i]
                        if not r then
                            -- The source folder being current says nothing about the program that runs: that one only changes when
                            -- `pleamar-update` builds it. So the version it reports is also compared with the one the source holds.
                            run("pleamar", { "--version" }, function(vout)
                                run("grep", { "-m1", "^version", A.src .. "/pleamar/Cargo.toml" }, function(gout)
                                    local have = (vout or ""):match("pleamar (%d[%d%.]*)")
                                    local src = (gout or ""):match('"(%d[%d%.]*)"')
                                    local unbuilt = have ~= nil and src ~= nil and newer(src, have)
                                    local waiting = A.pl_behind
                                    if unbuilt and waiting == 0 then waiting = 1 end
                                    -- The bundled add-ons live in their own repositories: a newer release of one counts as an update too.
                                    run("sidr-sync-addons", { "newer" }, function(aout)
                                    local newer_addons = lines(aout)
                                    A.addons_behind = #newer_addons
                                    fact.about_behind = A.shell_behind + waiting + A.addons_behind
                                    A.pl_behind = waiting
                                    local parts = {}
                                    if msg then parts[#parts + 1] = msg end
                                    for _, l in ipairs(newer_addons) do
                                        if l:match("^[%w%-]+: [%w%.]+ %-> [%w%.]+$") then parts[#parts + 1] = "Add-on " .. l .. "." end
                                    end
                                    if unbuilt then
                                        parts[#parts + 1] = "pleamar " .. src .. " is downloaded but not installed (you have " .. have .. ")."
                                    elseif waiting > 0 then
                                        parts[#parts + 1] = "pleamar has " .. waiting .. " update" .. (waiting == 1 and "" or "s") .. "."
                                    end
                                    if A.shell_behind > 0 and waiting > 0 then
                                        parts[#parts + 1] = tr("Both have updates: press Update & restart twice (pleamar first, then the shell).")
                                    end
                                    if pl_unreachable then parts[#parts + 1] = tr("Couldn't reach pleamar's source to look for newer ones.") end
                                    busy(false, #parts > 0 and table.concat(parts, " ") or tr("Up to date."))
                                    read_changelog()
                                    if A.shell_behind > 0 then
                                        notify_update(false)
                                        git({ "log", "-1", "--no-merges", "--format=%s", "HEAD..@{u}" }, function(sout)
                                            local latest = lines(sout)[1] or "Review changelog in Settings › Updates"
                                            local label = A.shell_behind == 1 and "Sidr update available" or (A.shell_behind .. " Sidr updates available")
                                            push_xfer({ a = label, b = latest, c = "Install", src = "Click to open Updates", p = -1, st = 1, k = 1 })
                                        end)
                                    elseif A.pl_behind > 0 or (A.addons_behind or 0) > 0 then
                                        push_xfer({ a = "Sidr update available", b = table.concat(parts, " "), c = "Install", src = "Click to open Updates", p = -1, st = 1, k = 1 })
                                    else
                                        push_xfer(nil)
                                    end
                                    if after then after() end
                                    end)
                                end)
                            end)
                            return
                        end
                        run("test", { "-d", A.src .. "/" .. r .. "/.git" }, function(_, has_git)
                            if has_git ~= 0 then return repo(i + 1) end
                            git_in(r, { "fetch", "--quiet" }, function(_, fc)
                                if fc ~= 0 then
                                    if r == "pleamar" then pl_unreachable = true end
                                    return repo(i + 1)
                                end
                                git_in(r, { "rev-list", "--count", "HEAD..@{u}" }, function(o, rc)
                                    local k = tonumber(lines(o)[1] or "")
                                    if rc == 0 and k then A.pl_behind = A.pl_behind + k end
                                    repo(i + 1)
                                end)
                            end)
                        end)
                    end
                    run("which", { "pleamar-wm" }, function(_, c)
                        if c == 0 then repos[#repos + 1] = "pleamar-wm" end
                        repo(1)
                    end)
                end)
            end)
        end)
    end

    local function restart()
        with_dirs(function(d)
            text.about_msg = tr("Restarting…")
            fact.about_busy = true
            run("setsid", { "-f", "sh", "-c", RESTART, "sh", d.conf .. "/sidr.plm", d.data .. "/sidr.log" }, function() end)
        end)
    end

    on("about_check", function() check() end)
    -- Restart does not wait for a check or an update to finish (or to hang): it is the way out of one, and it only guards
    -- against being pressed twice.
    on("about_restart", function()
        if A.restarting then return end
        A.restarting = true
        fact.about_restarting = true
        restart()
    end)
    -- `resume`: the second half of an update that pleamar's own restart cut in two. pleamar is built by then, so only the
    -- Sidr step is left, and it must not depend on the "pleamar has updates" count (which is 0 by now).
    local function do_update(resume)
        if resume then A.pl_behind = 0 end
        if A.busy or (not resume and (fact.about_behind or 0) <= 0) then return end
        -- pleamar first, then Sidr (`pleamar-update` pulls its source and builds it, which takes minutes): the newest
        -- Sidr files may need the newest pleamar, so they are only pulled once it is in place, and the shell is
        -- only started again after both. If pleamar fails, Sidr is left as it was.
        local update_shell
        local function pleamar_first()
            if A.pl_behind <= 0 then return update_shell() end
            busy(true, tr("Updating pleamar: building it, this takes a few minutes…"), 1800000)
            push_xfer({ a = "Updating pleamar", b = "Building engine from source…", c = "20%", src = "Sidr update", p = 0.2, st = 0, k = 1 })
            -- Installing the new pleamar makes the running one start again by itself (it watches its own binary), which ends this
            -- logic before the Sidr step below. So the step is left written down, and the shell that starts again carries it out.
            pcall(sys.call, "files.write", "update-pending.json", { pending = true })
            -- Every build of pleamar-wm rewrites its Cargo.lock (it records pleamar's version, which upstream commits only now
            -- and then). `pleamar-update` takes a repo with changes as "yours" and does not pull it, so the same updates
            -- would be offered for ever. That file is a build artifact: put it back first.
            local function clean_lock(i)
                local r = ({ "pleamar", "pleamar-wm" })[i]
                if not r then
                    return run("pleamar-update", {}, function(_, code)
                        -- Not cleared here: pleamar's own restart may land any moment now and cut this chain, and the shell that
                        -- starts again must still find the Sidr step written down. It is cleared once that step is past.
                        if code ~= 0 then
                            pcall(sys.call, "files.write", "update-pending.json", { pending = false })
                            return busy(false, tr("Couldn't update pleamar. Try `pleamar-update` in a terminal to see why."))
                        end
                        A.pl_behind = 0
                        update_shell()
                    end)
                end
                git_in(r, { "checkout", "--", "Cargo.lock" }, function() clean_lock(i + 1) end)
            end
            clean_lock(1)
        end
        update_shell = function()
        busy(true, tr("Updating…"))
        push_xfer({ a = "Updating Sidr", b = "Saving local edits & fetching…", c = "35%", src = "Sidr update", p = 0.35, st = 0, k = 1 })
        if A.shell_behind <= 0 then
            pcall(sys.call, "files.write", "update-pending.json", { pending = false })
            if (A.addons_behind or 0) <= 0 then return restart() end
            -- Only add-ons are behind: no pull, but install.sh --refresh fetches their newest releases.
            return run("setsid", { "-w", "sh", A.dir .. "/install.sh", "--refresh" }, function() restart() end)
        end
        -- Which monitors show the bar and the lock screen is kept in the `screens:` line of each scene (the Bar and Lock
        -- screen pages write it, and the choice itself is in bar.json / the lock screen's settings). A line changed that way
        -- is a change of the working tree, and git will not pull over a file it finds changed. So the stock lines are put
        -- back for the pull and the chosen ones written again after it, which is what install.sh does too.
        local BAR_FILE, LOCK_FILE = "/sidr.plm", "/lockscreen/lockscreen.plm"
        local function screens_in(src, which)
            for line in (src or ""):gmatch("[^\n]+") do
                if which == "bar" then
                    if line:match("^    surface {") then return line:match("screens:%s*([^;]*);") end
                else
                    local v = line:match("^        screens:%s*(.-)%s*$")
                    if v then return v end
                end
            end
        end
        local function plausible(v) return type(v) == "string" and v ~= "" and v:match('^[%w%._%-", ]+$') ~= nil end
        local function write_screens(bar, lock, cb)
            local steps = {}
            if plausible(bar) then
                steps[#steps + 1] = { "-i", "-E", "/^    surface \\{/s/screens: [^;]*;/screens: " .. bar .. ";/", A.dir .. BAR_FILE }
            end
            if plausible(lock) then
                steps[#steps + 1] = { "-i", "-E", "/^        screens: /s/screens: .*/screens: " .. lock .. "/", A.dir .. LOCK_FILE }
            end
            local function nxt(i)
                if not steps[i] then return cb() end
                run("sed", steps[i], function() nxt(i + 1) end)
            end
            nxt(1)
        end
        local function read_file(rel, cb) run("grep", { "-s", "", A.dir .. rel }, function(out) cb(out or "") end) end
        read_file(BAR_FILE, function(bar_now)
            read_file(LOCK_FILE, function(lock_now)
                git({ "show", "HEAD:sidr.plm" }, function(bar_head)
                    git({ "show", "HEAD:lockscreen/lockscreen.plm" }, function(lock_head)
                        local bar_mine, lock_mine = screens_in(bar_now, "bar"), screens_in(lock_now, "lock")
                        local bar_stock, lock_stock = screens_in(bar_head, "bar"), screens_in(lock_head, "lock")
                        -- The bar's line is not kept: the scene is always one copy per monitor (`screens: each`, the choice is in bar.json), and an old line
                        -- that names one monitor, put into the new file, leaves out `$screen` and the scene does not load.
                        local bar_changed = false
                        local lock_changed = lock_mine ~= nil and lock_stock ~= nil and lock_mine ~= lock_stock
                        write_screens(bar_changed and bar_stock or nil, lock_changed and lock_stock or nil, function()
                            -- Update means the folder becomes exactly what main is: whatever was changed or committed here is
                            -- overwritten, on purpose (only the screens choice is kept, put into the new files before they replace the old ones).
                            git({ "fetch", "--quiet" }, function(_, fcode)
                            -- Count my updates (About): one download of an empty file on the latest GitHub release, whose public download count is
                            -- then how many update. Nothing is sent with it. Left running on its own (`setsid -f`) so the restart does not cut it off.
                            if COUNT_URL ~= "" and fcode == 0 and (fact.about_count == true or fact.about_count == 1) then
                                run("setsid", { "-f", "curl", "-fsSL", "-o", "/dev/null", "-m", "15", COUNT_URL }, function() end)
                            end
                            -- The scene reloads itself the moment its file is saved, so the stock `screens:` line must never be on disk,
                            -- not even for the moment between the reset and writing the chosen one: the new files with the chosen lines are
                            -- made first (in .git) and moved over the reset ones in the same command.
                            local keep = [[
cd "$1" || exit 1
g=$(git rev-parse --git-dir) || exit 1
data="${XDG_DATA_HOME:-$HOME/.local/share}/pleamar/sidr"
state="${XDG_STATE_HOME:-$HOME/.local/state}/hypr"
conf="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
# Snapshot user settings & optimizations before updating (keeps newest 5 backups; never touches or resets them).
bdir="$data/backups/update-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$bdir/sidr" "$bdir/hypr-state" "$bdir/hypr-conf" 2>/dev/null || true
cp -a "$data"/*.json "$data/super-tap" "$bdir/sidr/" 2>/dev/null || true
[ -d "$state" ] && cp -a "$state/." "$bdir/hypr-state/" 2>/dev/null || true
cp -a "$conf"/sidr_*.lua "$bdir/hypr-conf/" 2>/dev/null || true
ls -1dt "$data"/backups/update-* 2>/dev/null | tail -n +6 | xargs -r rm -rf -- 2>/dev/null || true
# The reset below throws away edits to tracked files: keep them as a patch first (git apply it to get them back).
saved_patch=""
if ! git diff --quiet HEAD 2>/dev/null; then
    saved_patch="$g/sidr-local-changes-$(date +%Y%m%d-%H%M%S).patch"
    git diff HEAD > "$saved_patch" 2>/dev/null || saved_patch=""
fi
if [ -n "$2" ]; then git show @{u}:sidr.plm | sed -E "/^    surface \{/s/screens: [^;]*;/screens: $2;/" > "$g/keep-bar" || exit 1; fi
if [ -n "$3" ]; then git show @{u}:lockscreen/lockscreen.plm | sed -E "/^        screens: /s/screens: .*/screens: $3/" > "$g/keep-lock" || exit 1; fi
git reset --hard --quiet @{u} || exit 1
[ -n "$2" ] && mv "$g/keep-bar" sidr.plm
[ -n "$3" ] && mv "$g/keep-lock" lockscreen/lockscreen.plm
# Re-sync generated Hyprland Lua files from the user's untouched saved choices (window-mode, custom-keybinds, super-tap).
[ -x "$1/bin/sidr-window-mode" ] && "$1/bin/sidr-window-mode" sync >/dev/null 2>&1 || true
[ -x "$1/bin/sidr-keybinds" ] && "$1/bin/sidr-keybinds" sync >/dev/null 2>&1 || true
[ -n "$saved_patch" ] && [ -s "$saved_patch" ] && notify-send -a Sidr "Local repo edits backed up" "Saved to $saved_patch (user settings & optimizations untouched)" >/dev/null 2>&1 || true
# The rest is left to a command of its own: the reset has just rewritten this logic, and the scene reads it again at once, which ends
# whatever it was waiting for. Waiting here for the refresh and then restarting from here left the shell running unrestarted.
setsid -f sh -c "$4" sh "$1" "$5" "$6" "$7" </dev/null >/dev/null 2>&1
exit 0]]
                            -- After the pull: what this version needs besides it (new helpers, autostart lines, binds) is what install.sh does
                            -- without questions or sudo (--refresh); it also says which packages are missing, and the shell tells you once it is
                            -- back, since only you can install those. Then the restart.
                            local after_pull = [[
out=$(sh "$1/install.sh" --refresh 2>/dev/null)
[ -x "$1/bin/sidr-window-mode" ] && "$1/bin/sidr-window-mode" sync >/dev/null 2>&1 || true
[ -x "$1/bin/sidr-keybinds" ] && "$1/bin/sidr-keybinds" sync >/dev/null 2>&1 || true
m=$(printf '%s\n' "$out" | sed -n 's/^.*sidr-missing: *//p' | head -n 1)
case "$m" in
  ""|*[!A-Za-z0-9._+\ -]*) ;;
  *) setsid -f sh -c 'o=$(busctl --user status org.freedesktop.Notifications 2>/dev/null | sed -n "s/^PID=//p"); i=0
     while [ $i -lt 120 ]; do sleep 1; i=$((i+1)); n=$(busctl --user status org.freedesktop.Notifications 2>/dev/null | sed -n "s/^PID=//p"); [ -n "$n" ] && [ "$n" != "$o" ] && break; done
     sleep 3; notify-send -a Sidr "Sidr updated" "Some features need packages: sudo pacman -S $1"' sh "$m" </dev/null >/dev/null 2>&1 ;;
esac
exec sh -c "$2" sh "$3" "$4"]]
                            -- Cleared before the reset, not after: the reload the reset sets off ends this logic, and a mark left behind
                            -- would have every start after it carry out the "rest of the update" again, a restart each time.
                            pcall(sys.call, "files.write", "update-pending.json", { pending = false })
                            run("setsid", { "-w", "sh", "-c", keep, "sh", A.dir, (bar_changed and plausible(bar_mine)) and bar_mine or "", (lock_changed and plausible(lock_mine)) and lock_mine or "",
                                after_pull, RESTART, A.dir .. "/sidr.plm", A.data .. "/sidr.log" }, function(_, rcode)
                                if rcode ~= 0 then
                                    push_xfer({ a = "Sidr update failed", b = "Couldn't reach the remote", c = "Failed", src = "Settings › Updates", p = 0, st = 3, k = 1 })
                                    return busy(false, tr("Couldn't update: couldn't reach the remote. Check the network and try again."))
                                end
                                push_xfer({ a = "Updating Sidr", b = "Refreshing helpers & restarting…", c = "85%", src = "Sidr update", p = 0.85, st = 0, k = 1 })
                                -- (usually not reached: the reset has reloaded this logic by now. Ten minutes: the refresh fetches the add-ons'
                                -- releases too, and Update must not come back while it runs)
                                busy(true, tr("Updating…"), 600000)
                            end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
        end
        pleamar_first()
    end
    -- Count my updates (About): off by default in Sidr (never pings upstream Sidr); kept in count-updates.json.
    do
        local ok, saved = pcall(sys.ask, "files.read", "count-updates.json", "json")
        fact.about_count = ok and type(saved) == "table" and saved.on == true
    end
    on("about_count_toggle", function()
        local on_now = not (fact.about_count == true or fact.about_count == 1)
        fact.about_count = on_now
        pcall(sys.call, "files.write", "count-updates.json", { on = on_now })
    end)
    on("about_update", function() do_update() end)
    -- The dashboard's SHELL chip (pages/systab.plm): the first press arms it, a second within four seconds is About's Update & restart.
    fact.about_armed = false
    on("about_badge", function()
        if A.busy then return end
        if fact.about_armed == true or fact.about_armed == 1 then
            fact.about_armed = false
            return do_update()
        end
        fact.about_armed = true
        A.arm = (A.arm or 0) + 1
        local mine = A.arm
        after(4000, function() if A.arm == mine then fact.about_armed = false end end)
    end)

    -- A quiet check in the background (20 s after the shell starts, then every two hours): when the remote has commits this
    -- checkout does not, ONE critical warning notification says so, lists what is new, and tells you to install it. It is sent once
    -- for each new tip of the remote (kept in update-notified.json), so waiting does not repeat it. Nothing is said when the network is down.
    local function announce()
        if A.busy or not A.dir then return end
        git({ "fetch", "--quiet" }, function(_, code)
            if code ~= 0 then return end
            read_changelog()
            notify_update(false)
            git({ "rev-list", "--count", "HEAD..@{u}" }, function(b, c1)
                local n = tonumber(lines(b)[1] or "") or 0
                if c1 == 0 and n > 0 then
                    A.shell_behind = n
                    fact.about_behind = n + (A.pl_behind or 0) + (A.addons_behind or 0)
                    git({ "log", "-1", "--no-merges", "--format=%s", "HEAD..@{u}" }, function(sout)
                        local latest = lines(sout)[1] or "Review changelog in Settings › Updates"
                        local label = n == 1 and "Sidr update available" or (n .. " Sidr updates available")
                        push_xfer({ a = label, b = latest, c = "Install", src = "Click to open Updates", p = -1, st = 1, k = 1 })
                    end)
                end
            end)
        end)
    end
    after(20000, announce)
    every(2 * 3600 * 1000, announce)

    on("fact:set_page", function(v)
        if v == "pg_updates" then read_changelog() end
    end)

    with_dirs(function(d)
        A.dir = d.conf
        A.data = d.data
        A.src = (d.data:gsub("/sidr$", "/src"))
        read_build()
        read_changelog()
        -- The count the dashboard's SHELL chip shows comes from a check: one quietly 20 s after start, then every two hours.
        after(20000, function() if not A.busy then check() end end)
        every(2 * 3600 * 1000, function() if not A.busy then check() end end)
        -- An update that was cut short by pleamar starting again (see do_update): the Sidr half is done now, then the restart.
        local ok, saved = pcall(sys.ask, "files.read", "update-pending.json", "json")
        if ok and type(saved) == "table" and saved.pending == true then
            pcall(sys.call, "files.write", "update-pending.json", { pending = false })
            pcall(sys.call, "files.write", "update-trace.json", { step = "resumed", behind = "checking" })
            check(function()
                pcall(sys.call, "files.write", "update-trace.json", { step = "checked", shell_behind = A.shell_behind, busy = A.busy })
                do_update(true)
            end)
        end
    end)
end
