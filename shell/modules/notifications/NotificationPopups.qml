pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: popups

    required property NotificationService service
    property var configStore: null
    property bool notchExpanded: false
    property int notchExpandedHeight: 0

    readonly property bool isRicelinMode: popups.configStore ? (popups.configStore.barStyle === "ricelin") : false
    readonly property var items: popups.service ? popups.service.activePopups : []
    readonly property bool hasPopups: !popups.isRicelinMode && popups.service && !popups.service.dndEnabled && !popups.notchExpanded && popups.items.length > 0
    readonly property bool isBottom: popups.configStore && popups.configStore.barPosition === "bottom"

    visible: popups.hasPopups
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 468
    implicitHeight: 340

    anchors {
        top: !popups.isBottom
        bottom: popups.isBottom
    }

    margins {
        top: popups.isBottom
             ? 0
             : (Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
                + (popups.notchExpanded ? (popups.notchExpandedHeight + Tokens.spaceXs) : 0))
        bottom: popups.isBottom
                ? (Tokens.panelMarginTop + Tokens.panelHeight + Tokens.spaceXs
                   + (popups.notchExpanded ? (popups.notchExpandedHeight + Tokens.spaceXs) : 0))
                : 0
    }

    Behavior on margins.top {
        enabled: !Tokens.reducedMotion
        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
    }

    Behavior on margins.bottom {
        enabled: !Tokens.reducedMotion
        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
    }

    mask: Region {
        item: popupCard
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-notifications"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    StyledRect {
        id: popupCard
        anchors.top: popups.isBottom ? undefined : parent.top
        anchors.bottom: popups.isBottom ? parent.bottom : undefined
        anchors.horizontalCenter: parent.horizontalCenter
        variant: "popup"
        radius: 20

        property bool popupHovered: false

        width: Math.round(popupHovered || popupView.isNavigating ? 420 + 32 : 320 + 32)
        height: popups.hasPopups ? Math.round(popupView.implicitHeight + 32) : 0
        visible: height > 0
        clip: false

        opacity: popups.hasPopups ? 1.0 : 0.0
        scale: popups.hasPopups ? 1.0 : 0.96
        transformOrigin: popups.isBottom ? Item.Bottom : Item.Top

        Behavior on width {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Tokens.animNormal
                easing.type: Easing.OutBack
                easing.overshoot: 1.2
            }
        }

        Behavior on height {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Tokens.animNormal
                easing.type: Easing.OutQuart
            }
        }

        Behavior on opacity {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Math.round(Tokens.animNormal / 2)
                easing.type: Easing.OutCubic
            }
        }

        Behavior on scale {
            enabled: !Tokens.reducedMotion
            NumberAnimation {
                duration: Tokens.animNormal
                easing.type: Easing.OutCubic
            }
        }

        HoverHandler {
            id: popupHoverHandler
            enabled: popups.hasPopups
            onHoveredChanged: {
                popupCard.popupHovered = hovered;
            }
        }

        NotchNotificationView {
            id: popupView
            anchors.fill: parent
            anchors.margins: 16
            service: popups.service
            visible: popups.hasPopups
            notchHovered: popupCard.popupHovered
        }
    }
}
