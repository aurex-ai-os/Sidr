-- Sidr CursorFX logic: polls Hyprland cursor position, tracks speed & shake gestures,
-- evaluates 8 color modes, and feeds trails/halos/find rings to cursorfx.plm.
local TRAIL_ID = { none = 0, comet = 1, beads = 2, ribbon = 3, sparks = 4, echoes = 5, bubbles = 6 }
local HALO_ID = { none = 0, glow = 1, ring = 2, pulse = 3, spotlight = 4, crosshair = 5, target = 6 }

local cfg = {
    fxEnabled = false,
    fxTrail = "comet",
    fxTrailLife = 45,
    fxTrailSize = 8,
    fxTrailStrength = 85,
    fxTrailSmooth = 10,
    fxHalo = "glow",
    fxHaloSize = 64,
    fxHaloStrength = 70,
    fxHaloShow = "always",
    fxColorMode = "theme",
    fxColor1 = "#7aa2f7",
    fxColor2 = "#f7768e",
    fxShake = true,
    fxShakeSens = 5,
    fxFindSize = 60,
    fxFullscreen = "hide",
    fxFps = 60,
}

local pal = {
    accent = { 116, 199, 236 },
    border = { 116, 199, 236 },
    border2 = { 188, 228, 246 },
    list = { { 116, 199, 236 }, { 188, 228, 246 }, { 243, 139, 168 }, { 166, 227, 161 }, { 249, 226, 175 } },
}

local pts = {}
local last_x, last_y, last_move_ms = nil, nil, 0
local speed = 0
local dir, run_dist, turns = 0, 0, {}
local find_t0 = nil
local drift_t = 0
local mon_ox, mon_oy = 0, 0
local fs_busy = false

local function parse_hex(s, fb)
    if type(s) ~= "string" then return fb end
    local h = s:match("^#?(%x%x%x%x%x%x)$")
    if not h then return fb end
    return { tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16) }
end

local function mix(a, b, t)
    t = math.max(0, math.min(1, t))
    return {
        math.floor(a[1] + (b[1] - a[1]) * t + 0.5),
        math.floor(a[2] + (b[2] - a[2]) * t + 0.5),
        math.floor(a[3] + (b[3] - a[3]) * t + 0.5),
    }
end

local function hsv(h, s, v)
    h = (h % 360) / 60
    local i = math.floor(h)
    local f = h - i
    local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
    local r, g, b
    if i == 0 then r, g, b = v, t, p
    elseif i == 1 then r, g, b = q, v, p
    elseif i == 2 then r, g, b = p, v, t
    elseif i == 3 then r, g, b = p, q, v
    elseif i == 4 then r, g, b = t, p, v
    else r, g, b = v, p, q end
    return { math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5) }
end

local function color_at(age, spd01, idx)
    local mode = cfg.fxColorMode or "theme"
    if mode == "theme" then return pal.accent end
    if mode == "palette" then
        local L = pal.list
        local pos = ((age * (#L - 1)) % #L) + 1
        local i1 = math.max(1, math.min(#L, math.floor(pos)))
        local i2 = (i1 % #L) + 1
        return mix(L[i1], L[i2], pos - math.floor(pos))
    end
    if mode == "border" then return mix(pal.border, pal.border2, age) end
    if mode == "custom" then return parse_hex(cfg.fxColor1, pal.accent) end
    if mode == "gradient" then
        return mix(parse_hex(cfg.fxColor1, pal.accent), parse_hex(cfg.fxColor2, pal.border2), age)
    end
    if mode == "rainbow" then return hsv((drift_t * 90 + age * 280 + idx * 5) % 360, 0.82, 1.0) end
    if mode == "fade" then return hsv((drift_t * 36 + age * 45) % 360, 0.72, 1.0) end
    if mode == "speed" then
        -- Cool cyan when slow -> warm gold -> hot coral when flying
        if spd01 < 0.5 then
            return mix({ 90, 200, 255 }, { 250, 205, 85 }, spd01 * 2)
        end
        return mix({ 250, 205, 85 }, { 255, 82, 118 }, (spd01 - 0.5) * 2)
    end
    return pal.accent
end

local function json_str(raw, key)
    return raw:match('"' .. key .. '"%s*:%s*"([^"]*)"')
end
local function json_num(raw, key)
    local v = raw:match('"' .. key .. '"%s*:%s*(%-?%d+%.?%d*)')
    return v and tonumber(v) or nil
end
local function json_bool(raw, key)
    if raw:match('"' .. key .. '"%s*:%s*true') then return true end
    if raw:match('"' .. key .. '"%s*:%s*false') then return false end
    return nil
end

local function apply_cfg_facts()
    fact.fx_on = cfg.fxEnabled == true
    fact.fx_fps = (tonumber(cfg.fxFps) == 30) and 30 or 60
    fact.fx_trail = TRAIL_ID[cfg.fxTrail] or 1
    fact.fx_halo = HALO_ID[cfg.fxHalo] or 1
    fact.fx_halo_sz = tonumber(cfg.fxHaloSize) or 64
    fact.fx_halo_op = math.max(0.1, math.min(1.0, (tonumber(cfg.fxHaloStrength) or 70) / 100))
    fact.fx_trail_sz = tonumber(cfg.fxTrailSize) or 8
    fact.fx_trail_op = math.max(0.1, math.min(1.0, (tonumber(cfg.fxTrailStrength) or 85) / 100))
    fact.fx_find_sz = tonumber(cfg.fxFindSize) or 60
end

local function load_palette()
    run("sidr-cursor", { "palette" }, function(out, code)
        if code ~= 0 or not out then return end
        local acc = parse_hex(json_str(out, "accent"), pal.accent)
        local b1 = parse_hex(json_str(out, "border"), acc)
        local b2 = parse_hex(json_str(out, "border2"), acc)
        pal.accent, pal.border, pal.border2 = acc, b1, b2
        local arr = out:match('"palette"%s*:%s*%[([^%]]*)%]')
        if arr then
            local list = {}
            for h in arr:gmatch("#%x%x%x%x%x%x") do list[#list + 1] = parse_hex(h, acc) end
            if #list >= 2 then pal.list = list end
        end
    end)
end

local function load_all()
    load_palette()
    run("hyprctl", { "-j", "monitors" }, function(out, code)
        if code ~= 0 or not out then return end
        local x, y = out:match('"x"%s*:%s*(%-?%d+).-"y"%s*:%s*(%-?%d+)')
        mon_ox, mon_oy = tonumber(x) or 0, tonumber(y) or 0
    end)
    run("sidr-cursor", { "state-json" }, function(out, code)
        if code ~= 0 or not out or out == "" then return end
        for _, k in ipairs({ "fxTrail", "fxHalo", "fxHaloShow", "fxColorMode", "fxColor1", "fxColor2", "fxFullscreen" }) do
            local v = json_str(out, k)
            if v then cfg[k] = v end
        end
        for _, k in ipairs({ "fxTrailLife", "fxTrailSize", "fxTrailStrength", "fxTrailSmooth", "fxHaloSize", "fxHaloStrength", "fxShakeSens", "fxFindSize", "fxFps" }) do
            local v = json_num(out, k)
            if v then cfg[k] = v end
        end
        for _, k in ipairs({ "fxEnabled", "fxShake" }) do
            local v = json_bool(out, k)
            if v ~= nil then cfg[k] = v end
        end
        apply_cfg_facts()
    end)
end

local t_start = os.time() * 1000
local tick_ms = 0

local function smooth_pts(list, amount)
    local passes = math.floor(math.max(0, math.min(100, amount or 0)) / 100 * 6 + 0.5)
    if passes == 0 or #list < 3 then return list end
    local cur = list
    for _ = 1, passes do
        local out = { cur[1] }
        for i = 2, #cur - 1 do
            local a, b, c = cur[i - 1], cur[i], cur[i + 1]
            out[i] = {
                x = (a.x + 2 * b.x + c.x) * 0.25,
                y = (a.y + 2 * b.y + c.y) * 0.25,
                t = b.t, dx = b.dx, dy = b.dy,
            }
        end
        out[#cur] = cur[#cur]
        cur = out
    end
    return cur
end

local function trigger_find()
    if last_x then
        fact.fx_find_x = last_x - mon_ox
        fact.fx_find_y = last_y - mon_oy
    end
    find_t0 = tick_ms
    fact.fx_find_on = true
    fact.fx_find_p = 0
end

local function poll_cursor()
    if not cfg.fxEnabled then return end
    tick_ms = tick_ms + 33
    drift_t = tick_ms / 1000

    run("hyprctl", { "-j", "cursorpos" }, function(out, code)
        if code ~= 0 or not out then return end
        local x, y = out:match('"x"%s*:%s*(%-?%d+).-"y"%s*:%s*(%-?%d+)')
        x, y = tonumber(x), tonumber(y)
        if not x or not y then return end
        local moved = (last_x == nil) or (x ~= last_x or y ~= last_y)
        if moved then
            local dx = last_x and (x - last_x) or 0
            local dy = last_y and (y - last_y) or 0
            local dist = math.sqrt(dx * dx + dy * dy)
            speed = math.min(8000, speed * 0.55 + (dist / 0.033) * 0.45)
            last_move_ms = tick_ms

            if cfg.fxShake and dx ~= 0 then
                local nd = dx > 0 and 1 or -1
                if nd == dir then
                    run_dist = run_dist + math.abs(dx)
                else
                    if dir ~= 0 and run_dist >= 30 then turns[#turns + 1] = tick_ms end
                    dir = nd
                    run_dist = math.abs(dx)
                    while #turns > 12 do table.remove(turns, 1) end
                end
                local sens = math.max(1, math.min(10, tonumber(cfg.fxShakeSens) or 5))
                local need = math.floor(7 - sens * 0.4 + 0.5)
                local within = 600 + sens * 40
                local recent = 0
                for _, tt in ipairs(turns) do if tick_ms - tt <= within then recent = recent + 1 end end
                if recent >= need then turns = {}; trigger_find() end
            end

            local jx = math.sin(tick_ms * 0.13)
            local jy = math.cos(tick_ms * 0.17)
            table.insert(pts, 1, { x = x - mon_ox, y = y - mon_oy, time = tick_ms, dx = jx, dy = jy })
            while #pts > 36 do table.remove(pts) end
        else
            speed = speed * 0.7
        end
        last_x, last_y = x, y
        fact.fx_px = x - mon_ox
        fact.fx_py = y - mon_oy

        local life_ms = math.max(150, math.min(1500, (tonumber(cfg.fxTrailLife) or 45) * 10))
        while #pts > 0 and tick_ms - pts[#pts].time > life_ms do table.remove(pts) end

        local still_s = (tick_ms - last_move_ms) / 1000
        local vis = 1
        if cfg.fxHaloShow == "moving" then
            vis = still_s < 0.25 and 1 or math.max(0, 1 - (still_s - 0.25) / 0.25)
        elseif cfg.fxHaloShow == "still" then
            vis = still_s > 0.35 and math.min(1, (still_s - 0.35) / 0.25) or 0
        end
        fact.fx_halo_vis = vis

        local spd01 = math.max(0, math.min(1, speed / 3000))
        local hc = color_at(0, spd01, 0)
        fact.fx_hr, fact.fx_hg, fact.fx_hb = hc[1], hc[2], hc[3]

        local sm = smooth_pts(pts, cfg.fxTrailSmooth)
        local rows = {}
        for i, p in ipairs(sm) do
            local age = math.max(0, math.min(1, (tick_ms - p.time) / life_ms))
            local col = color_at(age, spd01, i)
            rows[i] = { x = p.x, y = p.y, t = age, s = spd01, r = col[1], g = col[2], b = col[3], dx = p.dx or 0, dy = p.dy or 0 }
        end
        model.pts = rows

        if find_t0 then
            local fp = (tick_ms - find_t0) / 560
            if fp >= 1 then
                find_t0 = nil
                fact.fx_find_on = false
                fact.fx_find_p = 0
            else
                fact.fx_find_p = fp
            end
        end
    end)
end

local function poll_fullscreen()
    if cfg.fxFullscreen ~= "hide" then
        fs_busy = false
        fact.fx_hide_fs = false
        return
    end
    run("hyprctl", { "-j", "activewindow" }, function(out, code)
        if code ~= 0 or not out then return end
        local f = out:match('"fullscreen"%s*:%s*(%d+)')
        fs_busy = (tonumber(f) or 0) > 0
        fact.fx_hide_fs = fs_busy
    end)
end

on("reload_cfg", load_all)
on("find_pulse", trigger_find)

every(33, poll_cursor)
every(450, poll_fullscreen)
every(4000, load_palette)
load_all()
