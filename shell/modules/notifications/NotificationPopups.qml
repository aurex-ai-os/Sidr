pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../../themes"
import "../../components"

PanelWindow {
    id: popups

    required property NotificationService service
    property var configStore: null

    readonly property var items: popups.service ? popups.service.activePopups : []

    visible: !popups.service.dndEnabled && popups.items.length > 0
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 380
    implicitHeight: Math.max(1, popupCol.implicitHeight)

    anchors {
        top: true
        right: true
    }

    margins {
        top: Tokens.panelHeight + Tokens.panelMarginTop + Tokens.spaceSm
        right: Tokens.panelMarginSide
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-notifications"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    ColumnLayout {
        id: popupCol
        width: popups.implicitWidth
        spacing: Tokens.spaceSm

        Repeater {
            model: popups.items

            delegate: StyledRect {
                id: card
                required property var modelData

                readonly property bool isCritical: card.modelData.urgency === NotificationUrgency.Critical

                Layout.fillWidth: true
                implicitHeight: cardBody.implicitHeight + Tokens.spaceMd * 2
                variant: "popup"
                border.color: card.isCritical ? Tokens.red : Tokens.rimHighlight

                Timer {
                    interval: (popups.configStore && popups.configStore.notificationTimeoutMs)
                              ? popups.configStore.notificationTimeoutMs
                              : (card.modelData.timeoutMs || 5500)
                    running: true
                    repeat: false
                    onTriggered: popups.service.dismissPopup(card.modelData.notifId)
                }

                RowLayout {
                    id: cardBody
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceMd
                    spacing: Tokens.spaceSm

                    // Urgency / accent bar (non-color-only status cue)
                    Rectangle {
                        Layout.preferredWidth: 3
                        Layout.fillHeight: true
                        radius: 2
                        color: card.isCritical ? Tokens.red : Tokens.mauve
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSm

                            Text {
                                text: card.modelData.appName
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Bold
                                color: card.isCritical ? Tokens.red : Tokens.mauve
                            }

                            Text {
                                text: card.modelData.timestamp
                                font.family: Tokens.fontMono
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.overlay0
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: 22
                                implicitHeight: 22
                                radius: Tokens.radiusSm
                                color: dismissMouse.containsMouse ? Tokens.surface1 : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "✕"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }

                                MouseArea {
                                    id: dismissMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: popups.service.dismissPopup(card.modelData.notifId)
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            visible: text !== ""
                            text: card.modelData.summary
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeMd
                            font.weight: Font.Bold
                            color: Tokens.text
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 4
                            elide: Text.ElideRight
                            visible: text !== ""
                            text: card.modelData.body
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            color: Tokens.subtext1
                        }

                        // Action buttons
                        Flow {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceXs
                            visible: card.modelData.actions && card.modelData.actions.length > 0

                            Repeater {
                                model: card.modelData.actions || []

                                delegate: Rectangle {
                                    id: actBtn
                                    required property var modelData
                                    implicitHeight: 26
                                    implicitWidth: actText.implicitWidth + Tokens.spaceMd
                                    radius: Tokens.radiusSm
                                    color: actMouse.containsMouse ? Tokens.mauve : Tokens.surface0

                                    Text {
                                        id: actText
                                        anchors.centerIn: parent
                                        text: actBtn.modelData ? actBtn.modelData.text : ""
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.DemiBold
                                        color: actMouse.containsMouse ? Tokens.crust : Tokens.text
                                    }

                                    MouseArea {
                                        id: actMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: popups.service.invokeAction(
                                            card.modelData.notifId,
                                            actBtn.modelData
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
