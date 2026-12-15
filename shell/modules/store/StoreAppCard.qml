pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "../../themes"
import "../../components"

StyledRect {
    id: card

    property var item: ({})
    property bool busy: false
    property bool selected: false

    signal clicked(var item)
    signal actionRequested(var item)

    readonly property string engineId: String(card.item.engine || "native_linux")
    readonly property string engineBadge: String(card.item.engine_badge || "Native Linux")
    readonly property bool isInstalled: Boolean(card.item.installed)
    readonly property color badgeColor: {
        if (card.engineId === "webapp") return Tokens.mauve;
        if (card.engineId === "windows_tier1") return Tokens.teal;
        if (card.engineId === "windows_msix") return Tokens.green;
        if (card.engineId === "windows_vm") return Tokens.peach;
        return Tokens.accentBlue;
    }
    readonly property string diskLabel: {
        const d = Number(card.item.disk_mb || 0);
        if (d <= 0) return "Native";
        if (d >= 1024) return (d / 1024).toFixed(1) + " GB";
        return Math.round(d) + " MB";
    }
    readonly property string ramLabel: {
        const r = Number(card.item.ram_mb || 0);
        if (r <= 0) return "0 MB idle";
        if (r >= 1024) return (r / 1024).toFixed(1) + " GB RAM";
        return r + " MB RAM";
    }

    variant: "internal"
    hovered: cardMouse.containsMouse || card.selected
    radius: Tokens.radiusLg
    implicitHeight: 158
    border.width: card.selected ? 1.5 : 1
    border.color: card.selected ? Tokens.accentBlue : Tokens.border

    MouseArea {
        id: cardMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: card.clicked(card.item)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceSm

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            // Monogram / cached icon badge
            Rectangle {
                id: iconBox
                implicitWidth: 40
                implicitHeight: 40
                radius: 10
                color: Qt.rgba(card.badgeColor.r, card.badgeColor.g, card.badgeColor.b, 0.16)
                border.color: Qt.rgba(card.badgeColor.r, card.badgeColor.g, card.badgeColor.b, 0.35)
                border.width: 1

                readonly property string rawIcon: String(card.item.icon || "")
                readonly property bool isFileIcon: rawIcon.indexOf("/") === 0 || rawIcon.indexOf("file://") === 0

                IconImage {
                    id: appImg
                    anchors.fill: parent
                    anchors.margins: 5
                    visible: source !== ""
                    source: {
                        if (!iconBox.rawIcon) return "";
                        if (iconBox.isFileIcon) return iconBox.rawIcon.indexOf("file://") === 0 ? iconBox.rawIcon : ("file://" + iconBox.rawIcon);
                        return Quickshell.iconPath(iconBox.rawIcon, "application-x-executable");
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: !appImg.visible
                    text: String(card.item.name || "A").slice(0, 1).toUpperCase()
                    font.family: Tokens.fontSans
                    font.pixelSize: 18
                    font.weight: Font.Bold
                    color: card.badgeColor
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: String(card.item.name || "App")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeMd
                    font.weight: Font.DemiBold
                    color: Tokens.text
                    elide: Text.ElideRight
                }

                Rectangle {
                    implicitWidth: badgeText.implicitWidth + 12
                    implicitHeight: 18
                    radius: 6
                    color: Qt.rgba(card.badgeColor.r, card.badgeColor.g, card.badgeColor.b, 0.16)

                    Text {
                        id: badgeText
                        anchors.centerIn: parent
                        text: card.engineBadge
                        font.family: Tokens.fontMono
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        color: card.badgeColor
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.fillHeight: true
            text: String(card.item.summary || "")
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: Tokens.subtext1
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                Layout.fillWidth: true
                text: card.diskLabel + "  ·  " + card.ramLabel
                font.family: Tokens.fontMono
                font.pixelSize: 10
                color: Tokens.subtext0
                elide: Text.ElideRight
            }

            Rectangle {
                id: actBtn
                implicitWidth: actLabel.implicitWidth + 18
                implicitHeight: 26
                radius: 8
                color: actMouse.containsMouse
                       ? (card.isInstalled ? Qt.rgba(0.580, 0.886, 0.835, 0.28) : Qt.rgba(0.537, 0.706, 0.980, 0.30))
                       : (card.isInstalled ? Qt.rgba(0.580, 0.886, 0.835, 0.16) : Qt.rgba(0.537, 0.706, 0.980, 0.18))
                border.color: card.isInstalled ? Tokens.teal : Tokens.accentBlue
                border.width: 1

                Text {
                    id: actLabel
                    anchors.centerIn: parent
                    text: card.busy ? "…" : (card.isInstalled ? "Open" : "Install")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: card.isInstalled ? Tokens.teal : Tokens.accentBlue
                }

                MouseArea {
                    id: actMouse
                    anchors.fill: parent
                    z: 2
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: !card.busy
                    onClicked: card.actionRequested(card.item)
                }
            }
        }
    }
}
