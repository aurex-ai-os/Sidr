pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    property var service: null
    signal closeRequested()

    readonly property bool installed: !!(root.service && root.service.installed)
    readonly property bool daemonRunning: !!(root.service && root.service.daemonRunning)
    readonly property var pairedDevices: root.service ? root.service.pairedDevices : []
    readonly property var dev: root.service ? root.service.selectedDevice : null

    spacing: 10

    // Top controls row: status summary + Refresh + Open KDE Connect
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 34
            radius: 12
            color: Tokens.surface
            border.color: Tokens.border
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 8

                Rectangle {
                    width: 8
                    height: 8
                    radius: 4
                    color: (root.dev && root.dev.reachable)
                           ? Tokens.success
                           : (root.daemonRunning ? Tokens.warning : Tokens.textSecondary)
                }

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: {
                        if (!root.installed) return "KDE Connect not installed";
                        if (!root.daemonRunning) return "Daemon stopped";
                        if (root.dev && root.dev.reachable) return root.dev.name + " · Connected";
                        if (root.dev) return root.dev.name + " · Offline";
                        return "No paired devices";
                    }
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }

                Rectangle {
                    visible: root.dev && root.dev.hasBattery
                    implicitHeight: 20
                    implicitWidth: batLabel.implicitWidth + 12
                    radius: 10
                    color: Tokens.hover

                    Text {
                        id: batLabel
                        anchors.centerIn: parent
                        text: root.dev ? ((root.dev.charging ? "⚡ " : "") + root.dev.battery + "%") : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                        color: (root.dev && root.dev.battery <= 20 && !root.dev.charging) ? Tokens.red : Tokens.textPrimary
                    }
                }
            }
        }

        Rectangle {
            implicitWidth: 34
            implicitHeight: 34
            radius: 12
            color: refreshMouse.containsMouse ? Tokens.hover : Tokens.surface
            border.color: Tokens.border
            border.width: 1

            MonoIcon {
                anchors.centerIn: parent
                name: "refresh"
                size: 14
                color: Tokens.textPrimary

                RotationAnimator on rotation {
                    running: !!(root.service && root.service.scanning) && !Tokens.reducedMotion
                    loops: Animation.Infinite
                    from: 0
                    to: 360
                    duration: 900
                }
            }

            MouseArea {
                id: refreshMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.service) root.service.refreshDevices();
                }
            }
        }

        Rectangle {
            implicitWidth: 34
            implicitHeight: 34
            radius: 12
            color: appMouse.containsMouse ? Tokens.hover : Tokens.surface
            border.color: Tokens.border
            border.width: 1

            MonoIcon {
                anchors.centerIn: parent
                name: "settings"
                size: 14
                color: Tokens.textPrimary
            }

            MouseArea {
                id: appMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (root.service) root.service.openApp();
                    root.closeRequested();
                }
            }
        }
    }

    // Device selector chips when multiple paired devices exist
    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        visible: root.pairedDevices.length > 1

        Repeater {
            model: root.pairedDevices

            delegate: Rectangle {
                id: devChip
                required property var modelData
                readonly property bool selected: !!(root.dev && root.dev.id === devChip.modelData.id)

                Layout.fillWidth: true
                implicitHeight: 28
                radius: 14
                color: devChip.selected
                       ? Tokens.accent
                       : (devChipMouse.containsMouse ? Tokens.hover : Tokens.surface)
                border.color: devChip.selected ? "transparent" : Tokens.border
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 14
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                    text: devChip.modelData.name
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: devChip.selected ? Tokens.accentForeground : Tokens.textPrimary
                }

                MouseArea {
                    id: devChipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.service) root.service.preferredDeviceId = devChip.modelData.id;
                    }
                }
            }
        }
    }

    // Daemon stopped / No paired devices / Offline card
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !root.daemonRunning || root.pairedDevices.length === 0 || (root.dev !== null && !root.dev.reachable)
        radius: 16
        color: Tokens.surface
        border.color: Tokens.border
        border.width: 1

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - 48
            spacing: 10

            MonoIcon {
                Layout.alignment: Qt.AlignHCenter
                name: "kdeconnect"
                size: 28
                color: Tokens.textPrimary
                opacity: 0.75
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: {
                    if (!root.installed) return "KDE Connect CLI was not found on this system.";
                    if (!root.daemonRunning) return "Start the KDE Connect daemon to sync with your phone.";
                    if (root.pairedDevices.length === 0) return "No paired devices yet. Open KDE Connect to pair your phone on Wi-Fi.";
                    return root.dev.name + " is currently unreachable on the local network.";
                }
                font.family: Tokens.fontSans
                font.pixelSize: 12
                color: Tokens.textSecondary
            }

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                visible: root.installed
                implicitHeight: 32
                implicitWidth: ctaTxt.implicitWidth + 28
                radius: 16
                color: ctaMouse.containsMouse ? Tokens.accentHover : Tokens.accent

                Text {
                    id: ctaTxt
                    anchors.centerIn: parent
                    text: !root.daemonRunning
                          ? "Start Daemon"
                          : (root.pairedDevices.length === 0 ? "Pair Device" : "Refresh Network")
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    color: Tokens.accentForeground
                }

                MouseArea {
                    id: ctaMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!root.service) return;
                        if (!root.daemonRunning) root.service.startDaemon();
                        else if (root.pairedDevices.length === 0) {
                            root.service.openApp();
                            root.closeRequested();
                        } else {
                            root.service.refreshDevices();
                        }
                    }
                }
            }
        }
    }

    // Connected Phone Actions Bento Grid
    GridLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.daemonRunning && root.dev !== null && !!root.dev.reachable
        columns: 2
        columnSpacing: 8
        rowSpacing: 8

        Repeater {
            model: [
                { id: "ping",      title: "Ping Device",    sub: "Send quick test notification", enabled: !!(root.dev && root.dev.supportsPing) },
                { id: "ring",      title: "Ring Phone",     sub: "Sound alarm to locate phone",  enabled: !!(root.dev && root.dev.supportsRing) },
                { id: "clipboard", title: "Send Clipboard", sub: "Push copied text to phone",    enabled: !!(root.dev && root.dev.supportsText) },
                { id: "file",      title: "Send File",      sub: "Pick files to share",          enabled: !!(root.dev && root.dev.supportsShare) },
                { id: "browse",    title: "Browse Files",   sub: "Mount phone storage via SFTP", enabled: !!(root.dev && root.dev.supportsBrowse) }
            ]

            delegate: Rectangle {
                id: actCard
                required property var modelData
                visible: actCard.modelData.enabled
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 14
                color: actMouse.containsMouse ? Tokens.hover : Tokens.surface
                border.color: actMouse.containsMouse ? Tokens.border : Tokens.border
                border.width: 1

                Behavior on color {
                    enabled: !Tokens.reducedMotion
                    ColorAnimation { duration: Tokens.animFast }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 12
                    spacing: 3

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: actCard.modelData.title
                        font.family: Tokens.fontSans
                        font.pixelSize: 13
                        font.weight: Font.Bold
                        color: Tokens.textPrimary
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: actCard.modelData.sub
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.textSecondary
                    }
                }

                MouseArea {
                    id: actMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!root.service) return;
                        const k = actCard.modelData.id;
                        if (k === "ping") root.service.ping();
                        else if (k === "ring") root.service.ring();
                        else if (k === "clipboard") root.service.shareClipboard();
                        else if (k === "file") {
                            root.closeRequested();
                            root.service.chooseAndShareFiles();
                        } else if (k === "browse") {
                            root.service.browseFiles();
                            root.closeRequested();
                        }
                    }
                }
            }
        }
    }

    Text {
        Layout.fillWidth: true
        visible: !!(root.service && root.service.statusMessage !== "")
        text: root.service ? root.service.statusMessage : ""
        font.family: Tokens.fontSans
        font.pixelSize: 11
        color: (root.service && root.service.statusIsError) ? Tokens.red : Tokens.success
        horizontalAlignment: Text.AlignHCenter
    }
}
