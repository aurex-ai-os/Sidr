pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../../components"

/**
 * Dismissible startup & background update summary card showing incoming GitHub commits/changelog,
 * styled cleanly for both native Sidr mode and Ricelin mode.
 */
PanelWindow {
    id: overlay

    property var configStore: null
    property var payload: null
    property bool open: false
    property bool installing: false

    signal installRequested(string targetRef)
    signal viewSettingsRequested()
    signal dismissRequested()

    readonly property bool isRicelinMode: overlay.configStore ? (overlay.configStore.barStyle === "ricelin") : false
    readonly property bool isBottomBar: overlay.configStore ? (overlay.configStore.barPosition === "bottom") : false
    readonly property bool hasPayload: overlay.payload !== null && overlay.payload !== undefined

    // Mode-aware surface & text colors so the card feels native in both Sidr and Ricelin modes
    readonly property color cardSurfaceColor: overlay.isRicelinMode ? "#F2261C16" : Tokens.glassElevated
    readonly property color cardInnerBg: overlay.isRicelinMode ? "#2E231B" : Tokens.glassRecessed
    readonly property color cardBorderColor: overlay.isRicelinMode ? "#4A362A" : Tokens.rimHighlight
    readonly property color accentTone: overlay.isRicelinMode ? "#E0563B" : Tokens.accent
    readonly property color accentFgTone: overlay.isRicelinMode ? "#FFF6F0" : Tokens.accentForeground
    readonly property color accentSoftBg: overlay.isRicelinMode
                                          ? Qt.rgba(0.878, 0.337, 0.231, 0.16)
                                          : Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.16)
    readonly property color accentSoftBorder: overlay.isRicelinMode
                                              ? Qt.rgba(0.878, 0.337, 0.231, 0.44)
                                              : Tokens.accentBorder
    readonly property color primaryText: overlay.isRicelinMode ? "#FFF6F0" : Tokens.textPrimary
    readonly property color secondaryText: overlay.isRicelinMode ? "#B9A99E" : Tokens.textSecondary
    readonly property color mutedText: overlay.isRicelinMode ? "#9A8C82" : Tokens.subtext0
    readonly property color subtleBg: overlay.isRicelinMode ? Qt.rgba(0.902, 0.839, 0.796, 0.09) : Tokens.hover
    readonly property color subtleHoverBg: overlay.isRicelinMode ? Qt.rgba(0.902, 0.839, 0.796, 0.16) : Tokens.selection

    readonly property int behindCount: overlay.hasPayload ? Number(overlay.payload.behindCount || 0) : 0
    readonly property string targetRef: overlay.hasPayload ? String(overlay.payload.recommendedTarget || "") : ""
    readonly property string localVersion: overlay.hasPayload ? String(overlay.payload.localVersion || "") : ""
    readonly property string remoteVersion: {
        if (!overlay.hasPayload) return "";
        if (overlay.payload.remoteVersion) return String(overlay.payload.remoteVersion);
        if (overlay.payload.newerRelease && overlay.payload.newerRelease.tag) return String(overlay.payload.newerRelease.tag);
        if (overlay.payload.remoteShortSha) return String(overlay.payload.remoteShortSha);
        return "New";
    }
    readonly property string countBadgeText: {
        if (overlay.behindCount > 0) {
            return overlay.behindCount + " commit" + (overlay.behindCount === 1 ? "" : "s");
        }
        if (overlay.hasPayload && overlay.payload.newerRelease && overlay.payload.newerRelease.tag) {
            return String(overlay.payload.newerRelease.tag);
        }
        return overlay.remoteVersion;
    }
    readonly property string summaryLine: {
        if (!overlay.hasPayload) return "";
        if (overlay.payload.whatsNewSummary) return String(overlay.payload.whatsNewSummary);
        if (overlay.payload.statusMessage) return String(overlay.payload.statusMessage);
        return "A newer version of Sidr is ready on GitHub.";
    }
    readonly property string diffStatLine: overlay.hasPayload ? String(overlay.payload.diffStat || "") : ""
    readonly property var changeItems: {
        if (!overlay.hasPayload) return [];
        const src = Array.isArray(overlay.payload.whatsNew) && overlay.payload.whatsNew.length > 0
                    ? overlay.payload.whatsNew
                    : (Array.isArray(overlay.payload.commits) ? overlay.payload.commits : []);
        return src.slice(0, 8);
    }
    readonly property int extraCommitCount: Math.max(0, overlay.behindCount - overlay.changeItems.length)

    visible: overlay.open && overlay.hasPayload
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        right: true
    }
    margins.top: overlay.isRicelinMode
                 ? 64
                 : (overlay.isBottomBar ? 18 : (Tokens.panelMarginTop + Tokens.panelHeight + 12))
    margins.right: 18

    implicitWidth: 404
    implicitHeight: Math.max(140, Math.min(540, cardFrame.implicitHeight + 16))

    mask: Region {
        item: cardFrame
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-update-notifier"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    StyledRect {
        id: cardFrame
        anchors.top: parent.top
        anchors.right: parent.right
        width: 392
        implicitHeight: cardCol.implicitHeight + 28
        height: implicitHeight
        variant: "popup"
        radius: overlay.isRicelinMode ? 16 : 18
        color: overlay.cardSurfaceColor
        border.width: 1
        border.color: overlay.cardBorderColor

        opacity: overlay.open ? 1.0 : 0.0
        scale: overlay.open ? 1.0 : 0.96
        transformOrigin: Item.TopRight

        Behavior on opacity {
            enabled: !Tokens.reducedMotion
            NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            enabled: !Tokens.reducedMotion
            NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
        }

        ColumnLayout {
            id: cardCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 10

            // Header row: Icon + Title + Version pill + Close button
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
                    radius: 10
                    color: overlay.accentSoftBg
                    border.width: 1
                    border.color: overlay.accentSoftBorder

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "refresh"
                        size: 16
                        color: overlay.accentTone
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: "Sidr Update Available"
                            font.family: Tokens.fontSans
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            color: overlay.primaryText
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            visible: overlay.countBadgeText !== ""
                            implicitWidth: badgeText.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: overlay.accentSoftBg
                            border.width: 1
                            border.color: overlay.accentSoftBorder

                            Text {
                                id: badgeText
                                anchors.centerIn: parent
                                text: overlay.countBadgeText
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                color: overlay.accentTone
                            }
                        }
                    }

                    Text {
                        text: {
                            const verPart = (overlay.localVersion && overlay.remoteVersion && overlay.localVersion !== overlay.remoteVersion)
                                            ? (overlay.localVersion + " → " + overlay.remoteVersion)
                                            : overlay.remoteVersion;
                            if (verPart && overlay.diffStatLine) return verPart + " · " + overlay.diffStatLine;
                            return verPart || "GitHub update ready";
                        }
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: overlay.mutedText
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 24
                    radius: 7
                    color: closeMouse.containsMouse ? overlay.subtleHoverBg : "transparent"

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "close"
                        size: 12
                        color: closeMouse.containsMouse ? overlay.primaryText : overlay.secondaryText
                    }

                    MouseArea {
                        id: closeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: overlay.dismissRequested()
                    }
                }
            }

            // Concise summary of changes
            Text {
                visible: overlay.summaryLine !== ""
                Layout.fillWidth: true
                text: overlay.summaryLine
                font.family: Tokens.fontSans
                font.pixelSize: 11
                color: overlay.secondaryText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            // "What's new" commit / changelog list
            Rectangle {
                visible: overlay.changeItems.length > 0
                Layout.fillWidth: true
                implicitHeight: Math.min(210, changesCol.implicitHeight + 16)
                radius: 11
                color: overlay.cardInnerBg
                border.width: 1
                border.color: overlay.cardBorderColor
                clip: true

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 8
                    contentWidth: width
                    contentHeight: changesCol.implicitHeight
                    clip: true
                    interactive: contentHeight > height

                    ColumnLayout {
                        id: changesCol
                        width: parent.width
                        spacing: 6

                        Text {
                            text: "WHAT'S NEW"
                            font.family: Tokens.fontSans
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: overlay.mutedText
                        }

                        Repeater {
                            model: overlay.changeItems

                            delegate: RowLayout {
                                id: changeRow
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                spacing: 7

                                Rectangle {
                                    visible: String(changeRow.modelData.shortSha || "") !== ""
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 1
                                    implicitWidth: shaChipTxt.implicitWidth + 8
                                    implicitHeight: 16
                                    radius: 4
                                    color: overlay.accentSoftBg

                                    Text {
                                        id: shaChipTxt
                                        anchors.centerIn: parent
                                        text: String(changeRow.modelData.shortSha || "")
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 9
                                        color: overlay.accentTone
                                    }
                                }

                                Rectangle {
                                    visible: String(changeRow.modelData.shortSha || "") === ""
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 5
                                    Layout.preferredWidth: 5
                                    Layout.preferredHeight: 5
                                    radius: 3
                                    color: overlay.accentTone
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: String(changeRow.modelData.subject || "")
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: overlay.primaryText
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: String(changeRow.modelData.author || "") !== "" || String(changeRow.modelData.date || "") !== ""
                                        Layout.fillWidth: true
                                        text: {
                                            const a = String(changeRow.modelData.author || "");
                                            const d = String(changeRow.modelData.date || "");
                                            if (a && d) return a + " · " + d;
                                            return a || d;
                                        }
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 9
                                        color: overlay.mutedText
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }

                        Text {
                            visible: overlay.extraCommitCount > 0
                            Layout.fillWidth: true
                            text: "+ " + overlay.extraCommitCount + " earlier commit" + (overlay.extraCommitCount === 1 ? "" : "s") + " — view full list in Settings"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: overlay.mutedText
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Action Buttons: Install Update | View in Settings | Dismiss (Remind Next Boot)
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    radius: 9
                    opacity: overlay.installing ? 0.65 : 1.0
                    color: installMouse.containsMouse && !overlay.installing
                           ? Qt.lighter(overlay.accentTone, 1.08)
                           : overlay.accentTone

                    Text {
                        anchors.centerIn: parent
                        text: overlay.installing ? "Installing..." : "Install Update"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: overlay.accentFgTone
                    }

                    MouseArea {
                        id: installMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !overlay.installing
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: overlay.installRequested(overlay.targetRef)
                    }
                }

                Rectangle {
                    implicitWidth: viewTxt.implicitWidth + 18
                    implicitHeight: 32
                    radius: 9
                    color: viewMouse.containsMouse ? overlay.subtleHoverBg : overlay.subtleBg
                    border.width: 1
                    border.color: overlay.cardBorderColor

                    Text {
                        id: viewTxt
                        anchors.centerIn: parent
                        text: "View in Settings"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: overlay.primaryText
                    }

                    MouseArea {
                        id: viewMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: overlay.viewSettingsRequested()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 8
                color: dismissMouse.containsMouse ? overlay.subtleHoverBg : "transparent"
                border.width: 1
                border.color: dismissMouse.containsMouse ? overlay.cardBorderColor : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "Dismiss (Remind Next Boot)"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.Medium
                    color: dismissMouse.containsMouse ? overlay.primaryText : overlay.secondaryText
                }

                MouseArea {
                    id: dismissMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.dismissRequested()
                }
            }
        }
    }
}
