pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"

StyledRect {
    id: drawer

    property var item: null
    property bool busy: false
    property int progressPercent: 0
    property string progressText: ""

    signal closeRequested()
    signal installRequested(var item)
    signal uninstallRequested(var item)
    signal launchRequested(var item)

    readonly property bool isOpen: drawer.item !== null
    readonly property bool isInstalled: Boolean(drawer.item && drawer.item.installed)
    readonly property string engineBadge: String((drawer.item && drawer.item.engine_badge) || "Native Linux")
    readonly property string engineId: String((drawer.item && drawer.item.engine) || "native_linux")

    visible: drawer.isOpen
    variant: "popup"
    radius: Tokens.radiusLg
    implicitWidth: 340

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceLg
        spacing: Tokens.spaceMd

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: String((drawer.item && drawer.item.name) || "App Details")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeLg
                    font.weight: Font.Bold
                    color: Tokens.text
                    elide: Text.ElideRight
                }

                Text {
                    text: drawer.engineBadge + "  ·  " + String((drawer.item && drawer.item.source) || "")
                    font.family: Tokens.fontMono
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.accentBlue
                }
            }

            Rectangle {
                implicitWidth: 28
                implicitHeight: 28
                radius: 8
                color: closeDrawerMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                MonoIcon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 13
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: closeDrawerMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: drawer.closeRequested()
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Tokens.rimSubtle
        }

        Text {
            Layout.fillWidth: true
            text: String((drawer.item && (drawer.item.description || drawer.item.summary)) || "")
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeSm
            color: Tokens.subtext1
            wrapMode: Text.WordWrap
        }

        Text {
            Layout.fillWidth: true
            visible: Boolean(drawer.item && drawer.item.recommendations && drawer.item.recommendations.length)
            text: "Similar apps: " + ((drawer.item && drawer.item.recommendations) || []).map(function(app) { return String(app.name || ""); }).join(" · ")
            font.family: Tokens.fontSans
            font.pixelSize: Tokens.fontSizeXs
            color: Tokens.accentBlue
            wrapMode: Text.WordWrap
        }

        // Footprint & metadata box
        StyledRect {
            variant: "internal"
            Layout.fillWidth: true
            implicitHeight: metaCol.implicitHeight + Tokens.spaceMd * 2
            radius: 12

            ColumnLayout {
                id: metaCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "Package / Target"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.subtext0
                    }
                    Text {
                        Layout.maximumWidth: 190
                        text: String((drawer.item && (drawer.item.package_id || drawer.item.id)) || "")
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.text
                        elide: Text.ElideMiddle
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "Disk Footprint"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.subtext0
                    }
                    Text {
                        readonly property real mb: Number((drawer.item && drawer.item.disk_mb) || 0)
                        text: mb > 0 ? (mb >= 1024 ? (mb / 1024).toFixed(1) + " GB" : Math.round(mb) + " MB") : "System Managed"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.teal
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "Idle Memory"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.subtext0
                    }
                    Text {
                        text: "0 MB idle RAM"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.green
                    }
                }
            }
        }

        // Streaming progress indicator
        ColumnLayout {
            Layout.fillWidth: true
            visible: drawer.busy || drawer.progressText !== ""
            spacing: 6

            Rectangle {
                id: progTrack
                Layout.fillWidth: true
                implicitHeight: 6
                radius: 3
                color: Tokens.surface0

                Rectangle {
                    height: parent.height
                    width: Math.round(progTrack.width * Math.max(0, Math.min(100, drawer.progressPercent)) / 100)
                    radius: 3
                    color: Tokens.accentBlue
                }
            }

            Text {
                Layout.fillWidth: true
                text: drawer.progressText
                font.family: Tokens.fontMono
                font.pixelSize: 10
                color: Tokens.subtext1
                wrapMode: Text.WordWrap
            }
        }

        Item {
            Layout.fillHeight: true
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 36
                radius: 10
                color: primaryBtnMouse.containsMouse
                       ? (drawer.isInstalled ? Qt.rgba(0.580, 0.886, 0.835, 0.28) : Qt.rgba(0.537, 0.706, 0.980, 0.30))
                       : (drawer.isInstalled ? Qt.rgba(0.580, 0.886, 0.835, 0.18) : Qt.rgba(0.537, 0.706, 0.980, 0.20))
                border.color: drawer.isInstalled ? Tokens.teal : Tokens.accentBlue
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: drawer.busy ? "Working…" : (drawer.isInstalled ? "Open App" : "Install")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: drawer.isInstalled ? Tokens.teal : Tokens.accentBlue
                }

                MouseArea {
                    id: primaryBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: !drawer.busy
                    onClicked: {
                        if (drawer.isInstalled) {
                            drawer.launchRequested(drawer.item);
                        } else {
                            drawer.installRequested(drawer.item);
                        }
                    }
                }
            }

            Rectangle {
                visible: drawer.isInstalled
                implicitWidth: 92
                implicitHeight: 36
                radius: 10
                color: uninstMouse.containsMouse ? Qt.rgba(0.953, 0.545, 0.659, 0.26) : Qt.rgba(0.953, 0.545, 0.659, 0.14)
                border.color: Tokens.red
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "Uninstall"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: Tokens.red
                }

                MouseArea {
                    id: uninstMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: !drawer.busy
                    onClicked: drawer.uninstallRequested(drawer.item)
                }
            }
        }
    }
}
