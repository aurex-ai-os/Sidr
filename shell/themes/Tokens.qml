pragma Singleton
import QtQuick
import Quickshell
import "ThemePalette.js" as ThemePalette

QtObject {
    id: tokens

    readonly property string shellDir: String(Quickshell.shellDir || "").replace(/^file:\/\//, "").replace(/\/+$/, "")
    readonly property string repoRoot: tokens.shellDir !== ""
                                       ? tokens.shellDir.replace(/\/[^\/]+$/, "")
                                       : ((Quickshell.env("HOME") || "") + "/projects/ai-native-shell")

    // Reactive appearance state. Both shell entry points bind these to ConfigStore.
    property string themePreset: "midnight"
    property string appearanceMode: "auto" // auto | light | dark
    property string accentColor: "#7C83FF"
    property var paletteOverrides: ({})
    property bool wallpaperColorSync: false
    property string iconPreset: "adaptive-mono"
    property string iconTintMode: "theme" // "theme" | "accent" | "preset" | "custom"
    property string iconTintColor: "#7C83FF"
    property bool reducedMotion: false
    property real glassOpacity: 0.62
    property bool systemIsDark: Application.styleHints.colorScheme !== Qt.Light

    readonly property string resolvedAppearance: appearanceMode === "auto"
                                                   ? (systemIsDark ? "dark" : "light")
                                                   : appearanceMode
    readonly property bool isDark: resolvedAppearance === "dark"
    readonly property string themeDisplayName: ThemePalette.presetById(themePreset).name
    readonly property var palette: ThemePalette.paletteFor(themePreset, resolvedAppearance, accentColor, paletteOverrides)
    readonly property var availablePresets: ThemePalette.presets
    readonly property var accentSwatches: ThemePalette.accentSwatches
    readonly property var tagSwatches: ThemePalette.tagSwatches

    // Global semantic palette.
    readonly property color background: palette.background
    readonly property color surface: palette.surface
    readonly property color surfaceElevated: palette.surfaceElevated
    readonly property color textPrimary: palette.textPrimary
    readonly property color textSecondary: palette.textSecondary
    readonly property color accent: palette.accent
    readonly property color accentHover: palette.accentHover
    readonly property color accentForeground: palette.accentForeground
    readonly property color successForeground: ThemePalette.bestForeground(palette.success)
    readonly property color warningForeground: ThemePalette.bestForeground(palette.warning)
    readonly property color dangerForeground: ThemePalette.bestForeground(palette.danger)
    readonly property color accentSubtle: Qt.rgba(accent.r, accent.g, accent.b, 0.04)
    readonly property color accentBorder: Qt.rgba(accent.r, accent.g, accent.b, 0.35)
    readonly property color border: palette.border
    readonly property var iconPalette: ThemePalette.iconColorsFor(iconPreset, iconTintMode, iconTintColor, palette, resolvedAppearance)
    readonly property color iconPrimary: iconPalette.primary
    readonly property color iconSecondary: iconPalette.secondary
    readonly property color success: palette.success
    readonly property color warning: palette.warning
    readonly property color danger: palette.danger
    readonly property color selection: palette.selection
    readonly property color hover: palette.hover

    // Compatibility aliases retained while shared surfaces migrate to semantics.
    readonly property color crust: background
    readonly property color mantle: surface
    readonly property color base: background
    readonly property color surface0: surfaceElevated
    readonly property color surface1: hover
    readonly property color surface2: border
    readonly property color text: textPrimary
    readonly property color subtext1: textSecondary
    readonly property color subtext0: Qt.darker(textSecondary, isDark ? 1.0 : 1.15)
    readonly property color overlay0: Qt.rgba(textSecondary.r, textSecondary.g, textSecondary.b, isDark ? 0.72 : 0.78)
    readonly property color mauve: accent
    readonly property color lavender: accentHover
    readonly property color blue: accent
    readonly property color teal: success
    readonly property color green: success
    readonly property color yellow: warning
    readonly property color peach: warning
    readonly property color red: danger
    readonly property color rosewater: textSecondary

    readonly property color _glassTintBase: background
    readonly property color _glassTintElev: surfaceElevated
    readonly property color glassBase: Qt.rgba(_glassTintBase.r, _glassTintBase.g, _glassTintBase.b, Math.max(0.25, Math.min(0.95, tokens.glassOpacity)))
    readonly property color glassElevated: Qt.rgba(_glassTintElev.r, _glassTintElev.g, _glassTintElev.b, Math.max(0.32, Math.min(0.97, tokens.glassOpacity + 0.08)))
    readonly property color glassRecessed: Qt.rgba(surfaceElevated.r, surfaceElevated.g, surfaceElevated.b, isDark ? 0.55 : 0.8)
    readonly property color rimSubtle: Qt.rgba(border.r, border.g, border.b, 0.6)
    readonly property color rimHighlight: Qt.rgba(textPrimary.r, textPrimary.g, textPrimary.b, isDark ? 0.09 : 0.13)
    readonly property color rimSpecularTop: Qt.rgba(textPrimary.r, textPrimary.g, textPrimary.b, isDark ? 0.06 : 0.35)
    readonly property color shadowColor: isDark ? "#8C000000" : "#260D1B2A"
    readonly property color accentMauve: accent
    readonly property color accentLavender: accentHover
    readonly property color accentBlue: accent
    readonly property color panelBg: glassBase
    readonly property color pillBg: glassRecessed
    readonly property color pillHover: hover
    readonly property color borderSubtle: rimSubtle
    readonly property color borderActive: selection
    readonly property color accentText: accentForeground

    // Spacing scale (px)
    readonly property int spaceXxs: 2
    readonly property int spaceXs: 4
    readonly property int spaceSm: 8
    readonly property int spaceMd: 12
    readonly property int spaceLg: 16
    readonly property int spaceXl: 24

    // Radii (px)
    readonly property int radiusSm: 6
    readonly property int radiusMd: 8
    readonly property int radiusLg: 14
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

    readonly property int animFast: reducedMotion ? 0 : 140
    readonly property int animNormal: reducedMotion ? 0 : 220
    readonly property int animTheme: reducedMotion ? 0 : 260
}
