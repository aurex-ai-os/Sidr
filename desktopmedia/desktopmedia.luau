-- Sidr desktop media widget logic (native MPRIS via service media + optional cava spectrum).
-- Settings: ~/.local/share/pleamar/desktopmedia/desktopmedia.json
--   shown    whether the widget is visible
--   style    0 BrushMedia (Sidr glass card), 1 Mond Media (frameless)
--   clarity  0 clear, 1 soft, 2 full
--   viz_on   optional 8-bar cava visualizer (runs only while shown & playing)
local POSITIONS = { top_left = true, top = true, top_right = true, left = true, center = true, right = true, bottom_left = true, bottom = true, bottom_right = true }
local cfg = {
    shown = false, style = 0, clarity = 1, viz_on = true,
    position = "bottom_left", gx = -1, gy = -1, monitor = "", grid = 2,
}
local function clampi(v, lo, hi) return math.max(lo, math.min(hi, math.floor(v + 0.5))) end
do
    local ok, saved = pcall(sys.ask, "files.read", "desktopmedia.json", "json")
    if ok and type(saved) == "table" then
        for k, v in pairs(cfg) do
            if type(saved[k]) == type(v) then cfg[k] = saved[k] end
        end
        cfg.style = clampi(cfg.style, 0, 1)
        cfg.clarity = clampi(cfg.clarity, 0, 2)
        if not POSITIONS[cfg.position] then cfg.position = "bottom_left" end
    elseif ok and saved == nil then
        pcall(sys.call, "files.write", "desktopmedia.json", cfg)
    end
end
local function save() pcall(sys.call, "files.write", "desktopmedia.json", cfg) end

fact.shown = cfg.shown
fact.sty = cfg.style
fact.cli = cfg.clarity
fact.viz_on = cfg.viz_on
fact.where = cfg.position
fact.gx = cfg.gx
fact.gy = cfg.gy

local hooks = {}
require("widget_place")({
    scene = "desktopmedia", cfg = cfg, save = save,
    moved = function(gx, gy) cfg.gx = gx; cfg.gy = gy end,
    placed = function() if hooks.hole then hooks.hole() end end,
})

local CAVA_CONF = table.concat({
    "[general]", "bars = 8", "framerate = 30",
    "[input]", "method = pipewire",
    "[smoothing]", "noise_reduction = 30",
    "[output]", "method = raw", "raw_target = /dev/stdout", "data_format = ascii",
    "ascii_max_range = 1000", "bar_delimiter = 59", "frame_delimiter = 10",
}, "\n") .. "\n"
local cava_conf = nil
local cava_proc = nil
local want_cava = false
local last_bars = {}

local function clear_bars()
    for i = 0, 7 do
        last_bars[i + 1] = 0
        fact["b" .. i] = 0
    end
end

local function start_cava()
    if cava_proc or not cava_conf then return end
    local mine
    mine = spawn("cava", { "-p", cava_conf }, function(line)
        if cava_proc ~= mine then return end
        local idx = 1
        for v in string.gmatch(line, "(%d+);") do
            if idx > 8 then break end
            local nv = math.min(1, (tonumber(v) or 0) / 1000)
            if math.abs(nv - (last_bars[idx] or 0)) > 0.025 then
                last_bars[idx] = nv
                fact["b" .. (idx - 1)] = nv
            end
            idx = idx + 1
        end
    end, function()
        if cava_proc == mine then cava_proc = nil end
    end, { env = { PIPEWIRE_LATENCY = "8192/48000" } })
    cava_proc = mine
end

local function sync_cava()
    want_cava = (fact.shown == true) and (fact.is_playing == true) and (fact.viz_on == true) and (cfg.style == 0)
    if want_cava then
        start_cava()
    else
        if cava_proc then
            kill(cava_proc, "term")
            cava_proc = nil
        end
        clear_bars()
    end
end

pcall(sys.call, "files.write", "cava.conf", CAVA_CONF)
run("printenv", { "XDG_DATA_HOME" }, function(out, code)
    local base = (code == 0 and out) and out:gsub("%s+$", "") or ""
    if base ~= "" then
        cava_conf = base .. "/pleamar/desktopmedia/cava.conf"
        sync_cava()
        return
    end
    run("printenv", { "HOME" }, function(home)
        local h = (home or ""):gsub("%s+$", "")
        if h ~= "" then
            cava_conf = h .. "/.local/share/pleamar/desktopmedia/cava.conf"
            sync_cava()
        end
    end)
end)

local function apply_media(m)
    if not m or (m.player or "") == "" then
        fact.has_player = false
        fact.is_playing = false
        text.track_title = "Quiet Desk"
        text.track_artist = "Nothing playing right now"
        sync_cava()
        return
    end
    fact.has_player = true
    fact.is_playing = m.playing == true
    local title = tostring(m.title or "")
    local artist = tostring(m.artist or "")
    text.track_title = (title ~= "") and title or tostring(m.player or "Playing Media")
    text.track_artist = (artist ~= "") and artist or tostring(m.player or "Media")
    sync_cava()
end

sys.watch("media", apply_media)

on("media_prev", function() sys.call("media.previous") end)
on("media_toggle", function() sys.call("media.toggle") end)
on("media_next", function() sys.call("media.next") end)

on("fact:shown", function(v) cfg.shown = v and true or false; save(); sync_cava() end)
on("fact:sty", function(v) if type(v) == "number" then cfg.style = clampi(v, 0, 1); save(); sync_cava() end end)
on("fact:cli", function(v) if type(v) == "number" then cfg.clarity = clampi(v, 0, 2); save() end end)
on("fact:viz_on", function(v) cfg.viz_on = v and true or false; save(); sync_cava() end)
on("fact:where", function(v) if POSITIONS[v] then cfg.position = v; save() end end)
on("fact:gx", function(v) if type(v) == "number" then cfg.gx = v; save() end end)
on("fact:gy", function(v) if type(v) == "number" then cfg.gy = v; save() end end)

local function ask_obs()
    run("pleamar", { "--say", "vitreus", "get glass_obs" }, function(out, code)
        if code == 0 and out then fact.obs = out:match("true") ~= nil end
    end)
end
local function ask_look()
    run("pleamar", { "--say", "vitreus", "get look_w" }, function(out, code)
        if code ~= 0 or not out then return end
        local v = tonumber(out:match("%-?%d+"))
        if v and v >= 0 then fact.look = v end
    end)
end
ask_obs()
ask_look()
after(4000, function() ask_obs(); ask_look() end)
run("pleamar", { "--say", "vitreus", "emit pal_push" }, function() end)

do
    local sent, waiting = nil, false
    local function tell()
        local line = ""
        local w, h = tonumber(fact.hl_w) or 0, tonumber(fact.hl_h) or 0
        local name = text.mon_name
        if fact.shown and name and name ~= "" and w > 1 and h > 1 then
            line = string.format("%s|%d,%d,%d,%d", name, math.floor(fact.hl_x + 0.5), math.floor(fact.hl_y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5))
        end
        if sent == line then return end
        sent = line
        run("pleamar", { "--say", "vitreus", "text hole_med " .. line }, function() end)
    end
    local function soon()
        if waiting then return end
        waiting = true
        after(300, function() waiting = false; tell() end)
    end
    hooks.hole = soon
    for _, v in ipairs({ "hl_x", "hl_y", "hl_w", "hl_h", "shown" }) do on("fact:" .. v, soon) end
    on("text:mon_name", soon)
    after(2500, tell)
end
