pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../../themes"

PanelWindow {
    id: widgets

    property var configStore: null

    readonly property string pos: widgets.configStore ? widgets.configStore.desktopClockPosition : "top-left"
    readonly property string timeFmt: widgets.configStore ? widgets.configStore.clockFormat : "HH:mm"

    visible: widgets.configStore ? widgets.configStore.showDesktopWidgets : true
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 320
    implicitHeight: Math.max(1, clockBox.implicitHeight + 16)

    anchors {
        top: true
        left: widgets.pos === "top-left"
        right: widgets.pos === "top-right"
    }

    margins {
        top: 66
        left: widgets.pos === "top-left" ? 32 : 0
        right: widgets.pos === "top-right" ? 32 : 0
    }

    mask: Region {}

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "ai-native-shell-desktop-widgets"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    SystemClock {
        id: wallClock
        precision: SystemClock.Minutes
    }

    // Serene borderless macOS-style desktop clock & date over wallpaper
    Item {
        id: clockBox
        width: widgets.implicitWidth
        implicitHeight: clockCol.implicitHeight

        MultiEffect {
            anchors.fill: clockCol
            source: clockCol
            visible: !Tokens.reducedMotion
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowColor: "#b8000000"
            shadowOpacity: 0.45
            shadowBlur: 0.45
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 3
        }

        ColumnLayout {
            id: clockCol
            width: parent.width
            spacing: 2
            visible: Tokens.reducedMotion

            Text {
                Layout.alignment: widgets.pos === "top-right"
                                  ? Qt.AlignRight
                                  : (widgets.pos === "top-center" ? Qt.AlignHCenter : Qt.AlignLeft)
                text: Qt.formatDateTime(wallClock.date, widgets.timeFmt)
                font.family: Tokens.fontSans
                font.pixelSize: 56
                font.weight: Font.Light
                font.letterSpacing: -1.8
                font.features: ({ "tnum": 1 })
                color: Tokens.text
                opacity: 0.94
            }

            Text {
                Layout.alignment: widgets.pos === "top-right"
                                  ? Qt.AlignRight
                                  : (widgets.pos === "top-center" ? Qt.AlignHCenter : Qt.AlignLeft)
                text: Qt.formatDateTime(wallClock.date, "dddd, d MMMM")
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeMd
                font.weight: Font.Medium
                color: Tokens.subtext1
                opacity: 0.88
            }
        }
    }
}
