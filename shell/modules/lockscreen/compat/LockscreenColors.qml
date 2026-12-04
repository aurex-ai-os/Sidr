pragma Singleton
import QtQuick
import "../../../themes"

QtObject {
    id: root

    readonly property color background: Tokens.base
    readonly property color surface: Tokens.mantle
    readonly property color surfaceBright: Tokens.surface2
    readonly property color surfaceContainer: Tokens.base
    readonly property color surfaceContainerLow: Tokens.mantle
    readonly property color surfaceContainerHigh: Tokens.surface0
    readonly property color surfaceContainerHighest: Tokens.surface1

    readonly property color primary: Tokens.accentMauve
    readonly property color primaryContainer: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.24)
    readonly property color primaryFixed: Tokens.accentMauve
    readonly property color primaryFixedDim: Tokens.accentLavender
    readonly property color secondaryContainer: Tokens.surface1

    readonly property color overBackground: Tokens.text
    readonly property color overSurface: Tokens.text
    readonly property color overSurfaceVariant: Tokens.subtext0
    readonly property color overPrimary: Tokens.accentText
    readonly property color overPrimaryContainer: Tokens.text
    readonly property color overSecondaryContainer: Tokens.text

    readonly property color outline: Tokens.overlay0
    readonly property color outlineVariant: Tokens.rimHighlight

    readonly property color red: Tokens.red
    readonly property color lightRed: Qt.lighter(Tokens.red, 1.15)
    readonly property color error: Tokens.red
    readonly property color overRed: Tokens.crust
    readonly property color shadow: Tokens.crust
    readonly property color surfaceDim: Tokens.crust
    readonly property color surfaceContainerLowest: Tokens.crust
    readonly property color secondary: Tokens.accentLavender
    readonly property color tertiary: Tokens.accentBlue
    readonly property color green: Tokens.green
    readonly property color lightGreen: Qt.lighter(Tokens.green, 1.15)
    readonly property color blue: Tokens.blue
    readonly property color lightBlue: Qt.lighter(Tokens.blue, 1.15)
    readonly property color yellow: Tokens.yellow
    readonly property color lightYellow: Qt.lighter(Tokens.yellow, 1.15)
    readonly property color cyan: Tokens.teal
    readonly property color lightCyan: Qt.lighter(Tokens.teal, 1.15)
    readonly property color magenta: Tokens.mauve
    readonly property color lightMagenta: Qt.lighter(Tokens.mauve, 1.15)

    readonly property var availableColorNames: [
        "background", "surface", "surfaceBright", "surfaceContainer",
        "surfaceContainerLow", "surfaceContainerHigh", "surfaceContainerHighest",
        "primary", "primaryContainer", "primaryFixed", "primaryFixedDim",
        "secondaryContainer", "overBackground", "overSurface",
        "overSurfaceVariant", "overPrimary", "overPrimaryContainer",
        "overSecondaryContainer", "outline", "outlineVariant",
        "red", "error", "overRed"
    ]
}
