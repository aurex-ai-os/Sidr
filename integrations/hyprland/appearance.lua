-- Appearance, Layout, NVIDIA & Ecosystem Configuration
-- Palette: Garuda Mokka / Catppuccin Mocha (synced with ~/.config/hypr/lua/appearance.lua)

hl.config({
    general = {
        gaps_in                 = 5,
        gaps_out                = 10,
        border_size             = 2,
        resize_on_border        = true,
        extend_border_grab_area = 8,
        hover_icon_on_border    = true,
        allow_tearing           = false,
        layout                  = "dwindle",

        col = {
            active_border   = "rgba(255, 255, 255, 0.09)",
            inactive_border = "rgba(255, 255, 255, 0.04)",
        },
    },

    decoration = {
        rounding         = 13,
        rounding_power   = 2,
        active_opacity   = 1.0,
        inactive_opacity = 0.96,

        shadow = {
            enabled      = true,
            range        = 28,
            render_power = 3,
            color        = "rgba(0, 0, 0, 0.48)",
            offset       = { 0, 8 },
        },

        blur = {
            enabled           = true,
            size              = 9,
            passes            = 3,
            new_optimizations = true,
            vibrancy          = 0.28,
            vibrancy_darkness = 0.25,
            noise             = 0.015,
            contrast          = 0.95,
            brightness        = 0.92,
            popups            = true,
            popups_ignorealpha = 0.2,
        },
    },

    dwindle = {
        preserve_split = true,
        smart_split    = false,
    },

    master = {
        new_status = "master",
    },

    misc = {
        disable_hyprland_logo        = true,
        disable_splash_rendering     = true,
        force_default_wallpaper      = 0,
        focus_on_activate            = true,
        mouse_move_enables_dpms      = true,
        key_press_enables_dpms       = true,
        background_color             = "rgb(1e1e2e)",
        allow_session_lock_restore   = true,
        middle_click_paste           = true,
    },

    opengl = {
        nvidia_anti_flicker = true,
    },

    cursor = {
        enable_hyprcursor   = true,
        no_hardware_cursors = 2,
        inactive_timeout    = 5,
        no_warps            = true,
    },

    binds = {
        workspace_back_and_forth = true,
    },

    layers = {
        allow_new_top_layers_over_existing_fullscreen = true,
    },

    ecosystem = {
        no_update_news  = true,
        no_donation_nag = true,
    },
})
