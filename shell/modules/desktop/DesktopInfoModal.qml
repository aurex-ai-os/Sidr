pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"

StyledRect {
    id: infoBox

    property var itemData: null
    signal openRequested(var itemData)
    signal openWithRequested(var itemData)
    signal copyPathRequested(string path)
    signal closeRequested()

    variant: "popup"
    radius: 18
    width: 340
    height: infoCol.implicitHeight + 28
    z: 96

    ColumnLayout {
        id: infoCol
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            MonoIcon {
                name: infoBox.itemData && infoBox.itemData.isDir ? "folder" : "info"
                size: 20
                color: Tokens.accentBlue
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.displayName || infoBox.itemData.name || "Item") : "Get Info"
                    font.family: Tokens.fontSans
                    font.pixelSize: 14
                    font.weight: Font.Bold
                    color: Tokens.text
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.kindLabel || "File") : ""
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.subtext0
                }
            }

            Rectangle {
                implicitWidth: 24
                implicitHeight: 24
                radius: 12
                color: clsInfoM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    font.pixelSize: 14
                    color: Tokens.subtext1
                }
                MouseArea {
                    id: clsInfoM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: infoBox.closeRequested()
                }
            }
        }

        StyledRect {
            variant: "recessed"
            radius: 12
            Layout.fillWidth: true
            implicitHeight: metaGrid.implicitHeight + 16

            GridLayout {
                id: metaGrid
                anchors.fill: parent
                anchors.margins: 8
                columns: 2
                columnSpacing: 12
                rowSpacing: 6

                Text { text: "Kind"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.subtext0 }
                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.kindLabel || "File") : ""
                    font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.text
                    elide: Text.ElideRight
                }

                Text { text: "Size"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.subtext0 }
                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.sizeStr || "--") : "--"
                    font.family: Tokens.fontMono; font.pixelSize: 11; color: Tokens.text
                }

                Text { text: "Modified"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.subtext0 }
                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.mtimeStr || "--") : "--"
                    font.family: Tokens.fontMono; font.pixelSize: 11; color: Tokens.text
                }

                Text { text: "Where"; font.family: Tokens.fontSans; font.pixelSize: 11; color: Tokens.subtext0 }
                Text {
                    Layout.fillWidth: true
                    text: infoBox.itemData ? (infoBox.itemData.path || "") : ""
                    font.family: Tokens.fontMono; font.pixelSize: 10; color: Tokens.subtext1
                    wrapMode: Text.WrapAnywhere
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 10
                color: Qt.rgba(0.231, 0.510, 0.965, 0.22)
                border.width: 1
                border.color: Qt.rgba(0.231, 0.510, 0.965, 0.42)
                Text {
                    anchors.centerIn: parent
                    text: "Open"
                    font.family: Tokens.fontSans; font.pixelSize: 12; font.weight: Font.DemiBold; color: Tokens.accentBlue
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        infoBox.openRequested(infoBox.itemData);
                        infoBox.closeRequested();
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 10
                color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1
                border.color: Tokens.rimHighlight
                Text {
                    anchors.centerIn: parent
                    text: "Open With…"
                    font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const target = infoBox.itemData;
                        infoBox.closeRequested();
                        if (target) infoBox.openWithRequested(target);
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 10
                color: Qt.rgba(1, 1, 1, 0.08)
                border.width: 1
                border.color: Tokens.rimHighlight
                Text {
                    anchors.centerIn: parent
                    text: "Copy Path"
                    font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (infoBox.itemData && infoBox.itemData.path) infoBox.copyPathRequested(infoBox.itemData.path);
                    }
                }
            }
        }
    }
}
