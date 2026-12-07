import QtQuick
import QtTest
import "../../../shell/themes/ThemePalette.js" as ThemePalette

TestCase {
    name: "ThemePalette"
    property string currentMode: "dark"
    property string currentAccent: "#3478F6"
    readonly property var currentPalette: ThemePalette.paletteFor("midnight", currentMode, currentAccent, ({}))

    function test_every_preset_builds_complete_light_and_dark_palettes() {
        const expected = ThemePalette.semanticKeys.slice().sort().join(",")
        compare(ThemePalette.presets.length, 10)
        compare(ThemePalette.tagSwatches.length, 8)
        for (let i = 0; i < ThemePalette.presets.length; i++) {
            const preset = ThemePalette.presets[i]
            for (const mode of ["light", "dark"]) {
                const palette = ThemePalette.paletteFor(preset.id, mode, "", ({}))
                compare(Object.keys(palette).sort().join(","), expected)
                verify(ThemePalette.isValidHex(palette.accent))
                verify(ThemePalette.isValidHex(palette.background))
                verify(ThemePalette.isValidHex(palette.textPrimary))
                verify(ThemePalette.contrastRatio(palette.textPrimary, palette.background) >= 4.5)
                verify(ThemePalette.contrastRatio(palette.textSecondary, palette.background) >= 4.5)
                verify(ThemePalette.contrastRatio(ThemePalette.bestForeground(palette.success), palette.success) >= 4.5)
                verify(ThemePalette.contrastRatio(ThemePalette.bestForeground(palette.warning), palette.warning) >= 4.5)
                verify(ThemePalette.contrastRatio(ThemePalette.bestForeground(palette.danger), palette.danger) >= 4.5)
            }
        }
    }

    function test_accent_validation_and_contrast_foreground() {
        verify(ThemePalette.isValidHex("#0A5EFF"))
        verify(ThemePalette.isValidHex("#0A5EFFFF"))
        verify(!ThemePalette.isValidHex("#ABC"))
        verify(!ThemePalette.isValidHex("blue"))
        const lightAccent = ThemePalette.paletteFor("rose", "light", "#F9E547", ({}))
        const darkAccent = ThemePalette.paletteFor("rose", "dark", "#3344CC", ({}))
        compare(lightAccent.accent, "#F9E547")
        verify(ThemePalette.contrastRatio(lightAccent.accentForeground, lightAccent.accent) > 4.5)
        verify(ThemePalette.contrastRatio(darkAccent.accentForeground, darkAccent.accent) > 4.5)
        for (let channel = 0; channel <= 255; channel += 5) {
            const hex = channel.toString(16).padStart(2, "0")
            const neutralAccent = "#" + hex + hex + hex
            const palette = ThemePalette.paletteFor("graphite", "dark", neutralAccent, ({}))
            verify(ThemePalette.contrastRatio(palette.accentForeground, neutralAccent) > 4.5)
        }
    }

    function test_custom_palette_override_and_legacy_preset_migration() {
        const palette = ThemePalette.paletteFor("nord-slate", "dark", "#123456", {
            background: "#010203",
            textPrimary: "invalid",
            accent: "#234567"
        })
        compare(ThemePalette.normalizePreset("nord-slate"), "ocean-blue")
        compare(palette.background, "#010203")
        compare(palette.textPrimary, "#F0F6FF")
        compare(palette.accent, "#234567")
    }

    function test_palette_updates_with_mode_and_accent_changes() {
        currentMode = "dark"
        currentAccent = "#3478F6"
        const darkBackground = currentPalette.background
        currentMode = "light"
        verify(currentPalette.background !== darkBackground)
        currentAccent = "#EC4899"
        compare(currentPalette.accent, "#EC4899")
    }
}
