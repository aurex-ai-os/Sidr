pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import "../../themes"
import "../../components"
import "./notification_utils.js" as NotificationUtils

Item {
    id: root

    property var appIcon: ""
    property string appName: ""
    property var summary: ""
    property var urgency: NotificationUrgency.Normal
    property var image: ""
    property real iconScale: 1
    property real size: 48 * iconScale
    property real smallAppIconScale: 0.4
    property real smallAppIconSize: size * smallAppIconScale
    property real radius: Tokens.radiusMd
    property bool usingAppIconFallback: false

    readonly property string resolvedImage: NotificationUtils.resolveIconSource(root.image)
    readonly property string resolvedAppIcon: NotificationUtils.resolveIconSource(root.appIcon)
    readonly property bool useSidrBrandIcon: root.urgency !== NotificationUrgency.Critical
                                          && root.appName !== "Pomodoro"
                                          && root.appName !== "Focus"

    implicitWidth: size
    implicitHeight: size

    ClippingRectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"

        Rectangle {
            id: fallbackBg
            anchors.fill: parent
            color: root.urgency === NotificationUrgency.Critical
                   ? Tokens.crust
                   : (root.useSidrBrandIcon ? "transparent" : Tokens.surface0)
            border.width: root.urgency === NotificationUrgency.Critical ? 2 : 0
            border.color: root.urgency === NotificationUrgency.Critical ? Tokens.red : "transparent"
            radius: root.radius
            visible: (root.resolvedImage === "" && root.resolvedAppIcon === "")
                     || (root.resolvedImage === "" && appIconLoader.item && appIconLoader.item.status === Image.Error)
                     || (root.resolvedImage !== "" && notifImageLoader.item && notifImageLoader.item.failedBoth)

            Image {
                anchors.fill: parent
                visible: root.useSidrBrandIcon
                source: "../../assets/icons/sidr.svg"
                sourceSize.width: Math.max(32, root.size * 2)
                sourceSize.height: Math.max(32, root.size * 2)
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
            }

            MonoIcon {
                anchors.centerIn: parent
                visible: !root.useSidrBrandIcon
                name: {
                    if (root.urgency === NotificationUrgency.Critical) return "info";
                    if (root.appName === "Pomodoro" || root.appName === "Focus") return "timer";
                    return "bell";
                }
                size: Math.max(14, Math.round(root.size * 0.48))
                color: root.urgency === NotificationUrgency.Critical ? Tokens.red : Tokens.text

                SequentialAnimation on opacity {
                    running: root.urgency === NotificationUrgency.Critical && !Tokens.reducedMotion
                    loops: Animation.Infinite
                    NumberAnimation {
                        from: 1.0
                        to: 0.45
                        duration: 800
                        easing.type: Easing.InOutSine
                    }
                    NumberAnimation {
                        from: 0.45
                        to: 1.0
                        duration: 800
                        easing.type: Easing.InOutSine
                    }
                }
            }
        }

        Loader {
            id: appIconLoader
            active: root.resolvedImage === "" && root.resolvedAppIcon !== ""
            anchors.fill: parent
            visible: item && item.status !== Image.Error
            sourceComponent: Image {
                anchors.fill: parent
                source: root.resolvedAppIcon
                sourceSize.width: Math.max(32, root.size * 2)
                sourceSize.height: Math.max(32, root.size * 2)
                fillMode: Image.PreserveAspectCrop
                smooth: true
                mipmap: true
            }
        }

        Loader {
            id: notifImageLoader
            active: root.resolvedImage !== ""
            anchors.fill: parent
            sourceComponent: Item {
                id: imgWrap
                anchors.fill: parent
                property bool failedBoth: false

                Image {
                    id: notifImage
                    anchors.fill: parent
                    source: root.resolvedImage
                    sourceSize.width: Math.max(48, root.size * 2)
                    sourceSize.height: Math.max(48, root.size * 2)
                    fillMode: Image.PreserveAspectCrop
                    smooth: true
                    mipmap: true
                    onStatusChanged: {
                        if (status === Image.Error) {
                            if (!root.usingAppIconFallback && root.resolvedAppIcon !== "" && source !== root.resolvedAppIcon) {
                                root.usingAppIconFallback = true;
                                source = root.resolvedAppIcon;
                            } else {
                                imgWrap.failedBoth = true;
                            }
                        }
                    }
                }
            }
        }
    }

    Loader {
        id: notifImageAppIconLoader
        active: root.resolvedImage !== "" && root.resolvedAppIcon !== "" && !root.usingAppIconFallback
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: root.smallAppIconSize
        height: root.smallAppIconSize
        sourceComponent: Image {
            anchors.fill: parent
            source: root.resolvedAppIcon
            sourceSize.width: Math.max(16, root.smallAppIconSize * 2)
            sourceSize.height: Math.max(16, root.smallAppIconSize * 2)
            fillMode: Image.PreserveAspectCrop
            smooth: true
            mipmap: true
        }
    }
}
