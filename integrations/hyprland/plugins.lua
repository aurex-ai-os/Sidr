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

    if hl.plugin.hyprbars and hl.plugin.hyprbars.add_button then
        hl.config({
            plugin = {
                hyprbars = {
                    enabled                    = true,
                    bar_height                 = 28,
                    bar_color                  = "rgba(1b1b29d9)",
                    bar_blur                   = true,
                    ["col.text"]               = "rgba(cdd6f4cc)",
                    inactive_button_color      = "rgba(ffffff24)",
                    bar_title_enabled          = true,
                    bar_text_size              = 11,
                    bar_text_weight            = "medium",
                    bar_text_font              = "Inter",
                    bar_text_align             = "center",
                    bar_button_padding         = 8,
                    bar_padding                = 12,
                    bar_precedence_over_border = true,
                    bar_part_of_window         = true,
                    bar_buttons_alignment      = "left",
                    icon_on_hover              = true,
                    on_double_click            = "hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = \"maximized\" })'",
                },
            },
        })

        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(FF5F56)",
            fg_color = "rgb(4a0000)",
            size     = 13,
            icon     = "×",
            action   = "hyprctl dispatch 'hl.dsp.window.close()'",
        })
        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(FFBD2E)",
            fg_color = "rgb(523300)",
            size     = 13,
            icon     = "−",
            action   = "hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"unset\" })'; hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = \"fullscreen\", action = \"unset\" })'; hyprctl dispatch 'hl.dsp.window.move({ workspace = \"special:minimized\", silent = true })'",
        })
        hl.plugin.hyprbars.add_button({
            bg_color = "rgb(27C93F)",
            fg_color = "rgb(003d0c)",
            size     = 13,
            icon     = "+",
            action   = "hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = \"maximized\" })'",
        })

        -- Hide hyprbars when a window is maximized/fullscreen so TopPanel hosts the merged controls cleanly
        hl.window_rule({
            name  = "no-bar-maximized",
            match = { workspace = "f[1]" },
            ["hyprbars:no_bar"] = true,
        })
        hl.window_rule({
            name  = "no-bar-fullscreen",
            match = { fullscreen = true },
            ["hyprbars:no_bar"] = true,
        })
    end
end
