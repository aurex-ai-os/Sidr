pragma Singleton
import QtQuick

QtObject {
    id: tokens

    // Accessibility / Motion preference
    property bool reducedMotion: false

    // Catppuccin Mocha / Garuda Mokka color palette
    readonly property color crust:      "#11111b"
    readonly property color mantle:     "#181825"
    readonly property color base:       "#1e1e2e"
    readonly property color surface0:   "#313244"
    readonly property color surface1:   "#45475a"
    readonly property color surface2:   "#585b70"

    readonly property color text:       "#cdd6f4"
    readonly property color subtext1:   "#bac2de"
    readonly property color subtext0:   "#a6adc8"
    readonly property color overlay0:   "#6c7086"

    readonly property color mauve:      "#cba6f7"
    readonly property color lavender:   "#b4befe"
    readonly property color blue:       "#89b4fa"
    readonly property color teal:       "#94e2d5"
    readonly property color green:      "#a6e3a1"
    readonly property color yellow:     "#f9e2af"
    readonly property color peach:      "#fab387"
    readonly property color red:        "#f38ba8"
    readonly property color rosewater:  "#f5e0dc"

    // Semantic aliases
    readonly property color panelBg:       "#e01e1e2e"
    readonly property color pillBg:        "#99313244"
    readonly property color pillHover:     "#cc45475a"
    readonly property color borderSubtle:  "#40cba6f7"
    readonly property color borderActive:  "#cba6f7"
    readonly property color accent:        mauve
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
    readonly property int radiusLg:   12
    readonly property int radiusPill: 999

    // Panel geometry
    readonly property int panelHeight: 38
    readonly property int panelMarginTop: 6
    readonly property int panelMarginSide: 10

    // Typography
    readonly property string fontSans: "Inter"
    readonly property string fontMono: "JetBrainsMono Nerd Font"
    readonly property int fontSizeXs: 11
    readonly property int fontSizeSm: 12
    readonly property int fontSizeMd: 13
    readonly property int fontSizeLg: 15

    // Animation durations (ms) — collapse to 0 when reducedMotion is enabled
    readonly property int animFast:   reducedMotion ? 0 : 120
    readonly property int animNormal: reducedMotion ? 0 : 200
}
