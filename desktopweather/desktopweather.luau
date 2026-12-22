-- Sidr desktop weather widget logic (Open-Meteo JSON API via curl, cached locally).
-- Settings: ~/.local/share/pleamar/desktopweather/desktopweather.json
--   shown     whether the widget is visible
--   style     0 Weather (Sidr glass card), 1 Mond Weather (frameless typographic)
--   clarity   0 clear, 1 soft, 2 full
--   unit_f    false = Celsius, true = Fahrenheit
--   city      display label
--   lat, lon  Open-Meteo coordinates
local POSITIONS = { top_left = true, top = true, top_right = true, left = true, center = true, right = true, bottom_left = true, bottom = true, bottom_right = true }
local cfg = {
    shown = false, style = 0, clarity = 1, unit_f = false,
    city = "Udaipur", lat = 24.5854, lon = 73.7125,
    position = "top_right", gx = -1, gy = -1, monitor = "", grid = 2,
}
local function clampi(v, lo, hi) return math.max(lo, math.min(hi, math.floor(v + 0.5))) end
do
    local ok, saved = pcall(sys.ask, "files.read", "desktopweather.json", "json")
    if ok and type(saved) == "table" then
        for k, v in pairs(cfg) do
            if type(saved[k]) == type(v) then cfg[k] = saved[k] end
        end
        cfg.style = clampi(cfg.style, 0, 1)
        cfg.clarity = clampi(cfg.clarity, 0, 2)
        cfg.lat = math.max(-90, math.min(90, tonumber(cfg.lat) or 24.5854))
        cfg.lon = math.max(-180, math.min(180, tonumber(cfg.lon) or 73.7125))
        if not POSITIONS[cfg.position] then cfg.position = "top_right" end
    elseif ok and saved == nil then
        pcall(sys.call, "files.write", "desktopweather.json", cfg)
    end
end
local function save() pcall(sys.call, "files.write", "desktopweather.json", cfg) end

fact.shown = cfg.shown
fact.sty = cfg.style
fact.cli = cfg.clarity
fact.unit_f = cfg.unit_f
fact.lat = cfg.lat
fact.lon = cfg.lon
fact.where = cfg.position
fact.gx = cfg.gx
fact.gy = cfg.gy
text.city = cfg.city

local hooks = {}
require("widget_place")({
    scene = "desktopweather", cfg = cfg, save = save,
    moved = function(gx, gy) cfg.gx = gx; cfg.gy = gy end,
    placed = function() if hooks.hole then hooks.hole() end end,
})

local function wmo_info(code)
    code = tonumber(code) or -1
    if code == 0 then return 0, "Clear" end
    if code == 1 or code == 2 then return 1, "Partly cloudy" end
    if code == 3 then return 2, "Overcast" end
    if code == 45 or code == 48 then return 3, "Foggy" end
    if (code >= 51 and code <= 67) or (code >= 80 and code <= 82) then return 4, "Rain" end
    if (code >= 71 and code <= 77) or code == 85 or code == 86 then return 5, "Snow" end
    if code >= 95 and code <= 99 then return 6, "Storm" end
    return 2, "Cloudy"
end

local function fmt_temp(c)
    if type(c) ~= "number" then return "--°" end
    local v = cfg.unit_f and (c * 9 / 5 + 32) or c
    return string.format("%d°%s", math.floor(v + 0.5), cfg.unit_f and "F" or "C")
end

local function apply_payload(data)
    if type(data) ~= "table" then return false end
    local cur = type(data.current) == "table" and data.current or nil
    if not cur then return false end
    local kind, cond = wmo_info(cur.weather_code)
    fact.wx_kind = kind
    text.wx_cond = cond
    text.wx_temp = fmt_temp(tonumber(cur.temperature_2m))

    local daily = type(data.daily) == "table" and data.daily or nil
    local hi = daily and type(daily.temperature_2m_max) == "table" and tonumber(daily.temperature_2m_max[1]) or nil
    local lo = daily and type(daily.temperature_2m_min) == "table" and tonumber(daily.temperature_2m_min[1]) or nil
    if hi and lo then
        text.wx_hl = "H:" .. fmt_temp(hi) .. "  L:" .. fmt_temp(lo)
    else
        text.wx_hl = "H:--°  L:--°"
    end
    local wind = tonumber(cur.wind_speed_10m)
    local hum = tonumber(cur.relative_humidity_2m)
    text.wx_meta = string.format("%s · %s", wind and (math.floor(wind + 0.5) .. " km/h") or "-- km/h", hum and (math.floor(hum + 0.5) .. "%") or "--%")
    fact.wx_ok = true
    return true
end

local cached_data = nil
do
    local ok, cached = pcall(sys.ask, "files.read", "desktopweather-cache.json", "json")
    if ok and type(cached) == "table" then
        cached_data = cached
        apply_payload(cached)
    end
end

local fetching = false
local function fetch_weather()
    if fetching or not fact.shown then return end
    fetching = true
    fact.wx_loading = true
    local url = string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=1",
        cfg.lat, cfg.lon
    )
    run("curl", { "-fsS", "--max-time", "8", url }, function(out, code)
        fetching = false
        fact.wx_loading = false
        if code ~= 0 or not out or out == "" then return end
        local ok, data = pcall(json.decode, out)
        if not ok or type(data) ~= "table" then return end
        cached_data = data
        if apply_payload(data) then
            pcall(sys.call, "files.write", "desktopweather-cache.json", data)
        end
    end)
end

after(800, fetch_weather)
every(900000, fetch_weather)

on("wx_refresh", function() fetch_weather() end)
on("fact:shown", function(v)
    cfg.shown = v and true or false
    save()
    if cfg.shown then fetch_weather() end
end)
on("fact:sty", function(v) if type(v) == "number" then cfg.style = clampi(v, 0, 1); save() end end)
on("fact:cli", function(v) if type(v) == "number" then cfg.clarity = clampi(v, 0, 2); save() end end)
on("fact:unit_f", function(v)
    cfg.unit_f = v and true or false
    save()
    if cached_data then apply_payload(cached_data) end
end)
on("fact:lat", function(v) if type(v) == "number" then cfg.lat = math.max(-90, math.min(90, v)); save(); fetch_weather() end end)
on("fact:lon", function(v) if type(v) == "number" then cfg.lon = math.max(-180, math.min(180, v)); save(); fetch_weather() end end)
on("text:city", function(t)
    if type(t) == "string" and t ~= "" then cfg.city = t; save() end
end)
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
        run("pleamar", { "--say", "vitreus", "text hole_wx " .. line }, function() end)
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
