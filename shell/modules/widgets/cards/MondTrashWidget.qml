pragma ComponentBehavior: Bound
import QtQuick
import "../../../themes"
import "../../../components"
import ".."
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
    readonly property string trashLabel: (card.configStore && card.configStore.mondTrashLabel && card.configStore.mondTrashLabel !== "")
                                         ? String(card.configStore.mondTrashLabel)
                                         : "RECYCLE BIN"
    readonly property string trashAlign: (card.configStore && card.configStore.mondTrashAlign === "left") ? "left" : "right"
    readonly property real scaleFactor: card.sizePreset === "compact" ? 0.84 : (card.sizePreset === "expanded" ? 1.16 : 1.0)
    readonly property int pad: card.frameless ? 6 : 16

    function openTrash() {
        trashService.openTrash();
    }

    function emptyTrash() {
        trashService.emptyTrash();
    }

    function refreshTrash() {
        trashService.refresh();
    }

    TrashService {
        id: trashService
        active: card.visible
    }

    implicitWidth: Math.max(Math.round(220 * card.scaleFactor), trashFace.implicitWidth + card.pad * 2)
    implicitHeight: trashFace.implicitHeight + card.pad * 2

    StyledRect {
        anchors.fill: parent
        variant: "popup"
        radius: 22
        visible: !card.frameless
    }

    MondTrashFace {
        id: trashFace
        anchors.fill: parent
        anchors.margins: card.pad
        alignment: card.trashAlign
        labelText: card.trashLabel
        fileCount: trashService.fileCount
        formattedCount: trashService.formattedCount
        formattedSize: trashService.formattedSize
        scaleFactor: card.scaleFactor
        textColor: card.textColor
        accentColor: card.accentColor
        shadowEnabled: card.frameless
        onOpenRequested: trashService.openTrash()
        onEmptyRequested: trashService.emptyTrash()
    }
}
