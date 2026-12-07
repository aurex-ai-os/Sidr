pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: tokens

    readonly property string shellDir: String(Quickshell.shellDir || "").replace(/^file:\/\//, "").replace(/\/+$/, "")
    readonly property string repoRoot: tokens.shellDir !== ""
                                       ? tokens.shellDir.replace(/\/[^\/]+$/, "")
                                       : ((Quickshell.env("HOME") || "") + "/projects/ai-native-shell")

    // Live theme & accessibility state
    property string themePreset: "mokka" // "mokka" | "ryoku-noir" | "nord-slate"
    property bool reducedMotion: false
    property real glassOpacity: 0.62

    readonly property string themeDisplayName: {
        if (tokens.themePreset === "ryoku-noir") return "Ryoku Noir";
        if (tokens.themePreset === "nord-slate") return "Nord Slate";
        return "Mokka Mauve";
    }

    // Static Catppuccin / semantic status colors
    readonly property color crust:      "#11111b"
    readonly property color mantle:     tokens.themePreset === "ryoku-noir" ? "#0e0e10" : (tokens.themePreset === "nord-slate" ? "#1b202a" : "#181825")
    readonly property color base:       tokens.themePreset === "ryoku-noir" ? "#141416" : (tokens.themePreset === "nord-slate" ? "#222834" : "#1e1e2e")
    readonly property color surface0:   tokens.themePreset === "ryoku-noir" ? "#242428" : (tokens.themePreset === "nord-slate" ? "#2e3440" : "#313244")
    readonly property color surface1:   tokens.themePreset === "ryoku-noir" ? "#34343a" : (tokens.themePreset === "nord-slate" ? "#3b4252" : "#45475a")
    readonly property color surface2:   tokens.themePreset === "ryoku-noir" ? "#45454d" : (tokens.themePreset === "nord-slate" ? "#4c566a" : "#585b70")

    readonly property color text:       tokens.themePreset === "ryoku-noir" ? "#f4f4f5" : (tokens.themePreset === "nord-slate" ? "#eceff4" : "#cdd6f4")
    readonly property color subtext1:   tokens.themePreset === "ryoku-noir" ? "#d4d4d8" : (tokens.themePreset === "nord-slate" ? "#d8dee9" : "#bac2de")
    readonly property color subtext0:   tokens.themePreset === "ryoku-noir" ? "#a1a1aa" : (tokens.themePreset === "nord-slate" ? "#a5b1c2" : "#a6adc8")
    readonly property color overlay0:   tokens.themePreset === "ryoku-noir" ? "#71717a" : (tokens.themePreset === "nord-slate" ? "#6d7a8d" : "#6c7086")

    readonly property color mauve:      tokens.themePreset === "ryoku-noir" ? "#f25623" : (tokens.themePreset === "nord-slate" ? "#88c0d0" : "#cba6f7")
    readonly property color lavender:   tokens.themePreset === "ryoku-noir" ? "#ff7849" : (tokens.themePreset === "nord-slate" ? "#81a1c1" : "#b4befe")
    readonly property color blue:       tokens.themePreset === "nord-slate" ? "#88c0d0" : "#89b4fa"
    readonly property color teal:       "#94e2d5"
    readonly property color green:      "#a6e3a1"
    readonly property color yellow:     "#f9e2af"
    readonly property color peach:      "#fab387"
    readonly property color red:        "#f38ba8"
    readonly property color rosewater:  tokens.themePreset === "ryoku-noir" ? "#ffd8cc" : (tokens.themePreset === "nord-slate" ? "#e5e9f0" : "#f5e0dc")

    // Frosted-glass surface & specular rim tokens (tuned for Hyprland layer blur)
    readonly property color _glassTintBase:  tokens.themePreset === "ryoku-noir" ? "#121215" : (tokens.themePreset === "nord-slate" ? "#1d232e" : "#1b1b29")
    readonly property color _glassTintElev:  tokens.themePreset === "ryoku-noir" ? "#101013" : (tokens.themePreset === "nord-slate" ? "#181d27" : "#171724")
    readonly property color glassBase:       Qt.rgba(_glassTintBase.r, _glassTintBase.g, _glassTintBase.b, Math.max(0.25, Math.min(0.95, tokens.glassOpacity)))
    readonly property color glassElevated:   Qt.rgba(_glassTintElev.r, _glassTintElev.g, _glassTintElev.b, Math.max(0.32, Math.min(0.97, tokens.glassOpacity + 0.08)))
    readonly property color glassRecessed:   tokens.themePreset === "ryoku-noir" ? "#3d242428" : (tokens.themePreset === "nord-slate" ? "#3d2e3440" : "#3d313244")
    readonly property color rimSubtle:       "#14ffffff"
    readonly property color rimHighlight:    "#14ffffff"
    readonly property color rimSpecularTop:  "#10ffffff"
    readonly property color shadowColor:     "#8c07070d"
    readonly property color accentMauve:     mauve
    readonly property color accentLavender:  lavender
    readonly property color accentBlue:      blue

    // Semantic aliases
    readonly property color panelBg:       glassBase
    readonly property color pillBg:        glassRecessed
    readonly property color pillHover:     tokens.themePreset === "ryoku-noir" ? "#26ffffff" : (tokens.themePreset === "nord-slate" ? "#24ffffff" : "#22ffffff")
    readonly property color borderSubtle:  rimSubtle
    readonly property color borderActive:  "#29ffffff"
    readonly property color accent:        accentMauve
    readonly property color accentText:    crust

    // Spacing scale (px)
    readonly property int spaceXxs: 2
    readonly property int spaceXs:  4
    readonly property int spaceSm:  8
    readonly property int spaceMd:  12
    readonly property int spaceLg:  16
    readonly property int spaceXl:  24

    // Radii (px)
    readonly property int radiusSm:   6
    readonly property int radiusMd:   8
    readonly property int radiusLg:   14
    readonly property int radiusPill: 999

    // Panel geometry
    readonly property int panelHeight: 38
    readonly property int panelMarginTop: 10
    readonly property int panelMarginSide: 14

    // Typography
    readonly property string fontSans: "Inter"
    readonly property string fontMono: "JetBrainsMono Nerd Font"
    property FontLoader _brushFontLoader: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/Caveat.ttf")
    }
    readonly property string fontBrushScript: _brushFontLoader.status === FontLoader.Ready
                                              ? _brushFontLoader.name
                                              : "cursive"
    readonly property int fontSizeXs: 11
    readonly property int fontSizeSm: 12
    readonly property int fontSizeMd: 13
    readonly property int fontSizeLg: 15
    readonly property int fontSizeXl: 22

    // Animation durations (ms) — collapse to 0 when reducedMotion is enabled
    readonly property int animFast:   reducedMotion ? 0 : 140
    readonly property int animNormal: reducedMotion ? 0 : 220
}
