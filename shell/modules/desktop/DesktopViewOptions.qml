pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../../themes"
import "../../components"

StyledRect {
    id: panel

    property var configStore: null
    signal closeRequested()
    signal snapToGridRequested()

    variant: "popup"
    radius: 18
    width: 288
    height: optsCol.implicitHeight + 28
    z: 95

    ColumnLayout {
        id: optsCol
        anchors.fill: parent
        anchors.margins: 14
        spacing: 12

        RowLayout {
            Layout.fillWidth: true

            MonoIcon {
                name: "sliders"
                size: 15
                color: Tokens.accentBlue
            }

            Text {
                Layout.fillWidth: true
                text: "Desktop View Options"
                font.family: Tokens.fontSans
                font.pixelSize: 14
                font.weight: Font.DemiBold
                color: Tokens.text
            }

            Rectangle {
                implicitWidth: 24
                implicitHeight: 24
                radius: 12
                color: clsM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    font.pixelSize: 14
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: clsM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.closeRequested()
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: "Icon Size"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.subtext1
                }
                Text {
                    text: (panel.configStore ? panel.configStore.desktopIconSize : 56) + " px"
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    color: Tokens.accentBlue
                }
            }

            Slider {
                Layout.fillWidth: true
                from: 36
                to: 96
                stepSize: 4
                value: panel.configStore ? panel.configStore.desktopIconSize : 56
                onMoved: {
                    if (panel.configStore) {
                        panel.configStore.desktopIconSize = Math.round(value);
                        panel.configStore.scheduleSave();
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: "Grid Spacing"
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.subtext1
                }
                Text {
                    text: (panel.configStore ? panel.configStore.desktopGridSpacing : 24) + " px"
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    color: Tokens.accentMauve
                }
            }

            Slider {
                Layout.fillWidth: true
                from: 12
                to: 64
                stepSize: 4
                value: panel.configStore ? panel.configStore.desktopGridSpacing : 24
                onMoved: {
                    if (panel.configStore) {
                        panel.configStore.desktopGridSpacing = Math.round(value);
                        panel.configStore.scheduleSave();
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: "Show Item Info (size/count)"
                font.family: Tokens.fontSans
                font.pixelSize: 12
                color: Tokens.text
            }
            Switch {
                checked: panel.configStore ? panel.configStore.desktopShowItemInfo : true
                onToggled: {
                    if (panel.configStore) {
                        panel.configStore.desktopShowItemInfo = checked;
                        panel.configStore.scheduleSave();
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: "Use Stacks by Category"
                font.family: Tokens.fontSans
                font.pixelSize: 12
                color: Tokens.text
            }
            Switch {
                checked: panel.configStore ? panel.configStore.desktopUseStacks : false
                onToggled: {
                    if (panel.configStore) {
                        panel.configStore.desktopUseStacks = checked;
                        panel.configStore.scheduleSave();
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 30
            radius: 10
            color: snapBtnM.containsMouse ? Qt.rgba(0.231, 0.510, 0.965, 0.25) : Qt.rgba(0.231, 0.510, 0.965, 0.14)
            border.width: 1
            border.color: Qt.rgba(0.231, 0.510, 0.965, 0.35)

            Text {
                anchors.centerIn: parent
                text: "Snap All Icons to Grid"
                font.family: Tokens.fontSans
                font.pixelSize: 12
                font.weight: Font.Medium
                color: Tokens.accentBlue
            }

            MouseArea {
                id: snapBtnM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: panel.snapToGridRequested()
            }
        }
    }
}
