pragma ComponentBehavior: Bound
import QtQuick
import "../../../themes"
import "../../../components"
import "../mond"

Item {
    id: card

    property var configStore: null
    property string sizePreset: "medium"

    readonly property bool frameless: (card.configStore && card.configStore.mondStyleFrameless !== undefined)
                                      ? Boolean(card.configStore.mondStyleFrameless)
                                      : true
    readonly property color accentColor: (card.configStore && card.configStore.mondAccentColor && card.configStore.mondAccentColor !== "")
                                         ? card.configStore.mondAccentColor
                                         : "#e87d1e"
    readonly property color textColor: (card.configStore && card.configStore.mondTextColor && card.configStore.mondTextColor !== "")
                                       ? card.configStore.mondTextColor
                                       : (card.frameless ? "#ffffff" : Tokens.text)
    readonly property string clockFontStyle: (card.configStore && card.configStore.mondClockStencil === false) ? "sans" : "stencil"
    readonly property bool clockUse12h: (card.configStore && card.configStore.mondClockUse12h !== undefined)
                                        ? Boolean(card.configStore.mondClockUse12h)
                                        : true
    readonly property bool clockShowDashes: (card.configStore && card.configStore.mondClockShowDashes !== undefined)
                                            ? Boolean(card.configStore.mondClockShowDashes)
                                            : true
    readonly property real scaleFactor: card.sizePreset === "compact" ? 0.82 : (card.sizePreset === "expanded" ? 1.16 : 1.0)
    readonly property int pad: card.frameless ? 6 : 16

    implicitWidth: Math.max(Math.round(320 * card.scaleFactor), clockFace.implicitWidth + card.pad * 2)
    implicitHeight: clockFace.implicitHeight + card.pad * 2

    StyledRect {
        anchors.fill: parent
        variant: "popup"
        radius: 22
        visible: !card.frameless
    }

    MondClockFace {
        id: clockFace
        anchors.fill: parent
        anchors.margins: card.pad
        fontStyle: card.clockFontStyle
        use12h: card.clockUse12h
        showDashes: card.clockShowDashes
        scaleFactor: card.scaleFactor
        textColor: card.textColor
        accentColor: card.accentColor
        shadowEnabled: card.frameless
    }
}
