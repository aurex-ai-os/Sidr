-- Hyprland Plugins (synced with ~/.config/hypr/lua/plugins.lua)
-- Guarded so missing hyprpm/hyprbars never breaks startup or --verify-config.
local home = os.getenv("HOME") or ""
local candidates = {
    home .. "/.local/share/hyprpm/hyprbars/hyprbars.so",
    "/usr/lib/hyprland/plugins/hyprbars.so",
}

local hyprbars_path = nil
for _, path in ipairs(candidates) do
    local f = io.open(path, "r")
    if f then
        f:close()
        hyprbars_path = path
        break
    end
end

if hyprbars_path and hl.plugin and hl.plugin.load then
    hl.plugin.load(hyprbars_path)
    hl.config({
        plugin = {
            hyprbars = {
                bar_height                 = 28,
                bar_color                  = "rgba(1b1b29d9)",
                ["col.text"]               = "rgba(cdd6f4ff)",
                bar_text_size              = 11,
                bar_text_font              = "Inter",
                bar_button_padding         = 8,
                bar_padding                = 10,
                bar_precedence_over_border = true,
                bar_part_of_window         = true,
                bar_buttons_alignment      = "left",
                ["hyprbars-button"]        = {
                    "rgb(FF5F56), 13, , hyprctl dispatch 'hl.dsp.window.close()'",
                    "rgb(FFBD2E), 13, , hyprctl dispatch 'hl.dsp.window.move({ workspace = \"special:minimized\", silent = true })'",
                    "rgb(27C93F), 13, , hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = 1 })'",
                },
            },
        },
    })
end
