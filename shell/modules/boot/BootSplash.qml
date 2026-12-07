pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../../themes"

PanelWindow {
    id: bootWin

    signal finished()

    property real rootOpacity: 0.0
    property real strokeProgress: 0.0
    property real dotProgress: 0.0
    property real haloOpacity: 0.0
    property real wordmarkScale: 0.985

    readonly property string cursiveMainPath:
        "M 118 68 " +
        "C 122 38, 168 30, 174 52 " +
        "C 179 70, 148 76, 126 62 " +
        "C 104 48, 84 68, 96 92 " +
        "C 108 116, 152 114, 150 144 " +
        "C 148 172, 92 178, 76 150 " +
        "C 66 132, 86 116, 108 134 " +
        "C 132 154, 164 152, 186 126 " +
        "C 198 112, 206 96, 208 92 " +
        "C 202 116, 198 144, 212 148 " +
        "C 224 151, 238 136, 250 120 " +
        "C 262 104, 286 96, 288 112 " +
        "C 286 96, 254 96, 246 122 " +
        "C 240 144, 260 154, 278 138 " +
        "C 296 122, 314 68, 316 36 " +
        "C 318 22, 304 24, 300 48 " +
        "C 294 84, 288 128, 302 144 " +
        "C 312 154, 330 142, 342 122 " +
        "C 350 108, 356 94, 360 92 " +
        "C 368 96, 378 96, 386 92 " +
        "C 378 114, 372 138, 384 146 " +
        "C 398 156, 434 134, 472 108"

    readonly property string cursiveDotPath:
        "M 210 64 C 213 58, 221 60, 219 67 C 217 72, 208 70, 210 64"

    function restart(): void {
        bootSequence.restart();
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-boot-splash"
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    color: "transparent"

    Item {
        id: stage
        anchors.fill: parent
        opacity: bootWin.rootOpacity

        // Pure obsidian backdrop matching early Plymouth splash
        Rectangle {
            anchors.fill: parent
            color: Tokens.background
        }

        // Subtle radial sapphire ambient bloom behind the wordmark
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width * 0.72, 760)
            height: width * 0.45
            radius: width * 0.5
            opacity: bootWin.haloOpacity
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.28) }
                GradientStop { position: 0.45; color: Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.12) }
                GradientStop { position: 1.0; color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.0) }
            }
        }

        // Centered responsive cursive "Sidr" wordmark stage
        Item {
            id: wordmarkBox
            anchors.centerIn: parent
            width: 540
            height: 200
            scale: Math.min(1.18, Math.max(0.55, Math.min(stage.width / 760, stage.height / 420))) * bootWin.wordmarkScale
            transformOrigin: Item.Center

            // GPU-accelerated CurveRenderer stroke mask animated via trim
            Shape {
                id: strokeMask
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                antialiasing: true
                layer.enabled: true
                layer.smooth: true
                visible: false

                ShapePath {
                    fillColor: "transparent"
                    strokeColor: "#FFFFFF"
                    strokeWidth: 7.5
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    trim {
                        start: 0.0
                        end: bootWin.strokeProgress
                    }
                    PathSvg {
                        path: bootWin.cursiveMainPath
                    }
                }

                ShapePath {
                    fillColor: "transparent"
                    strokeColor: "#FFFFFF"
                    strokeWidth: 8.5
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    trim {
                        start: 0.0
                        end: bootWin.dotProgress
                    }
                    PathSvg {
                        path: bootWin.cursiveDotPath
                    }
                }
            }

            // Sapphire-to-ice-cyan horizontal gradient masked by the animated stroke
            Rectangle {
                id: gradientWordmark
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Tokens.accent }
                    GradientStop { position: 0.55; color: Tokens.accentHover }
                    GradientStop { position: 1.0; color: Tokens.textPrimary }
                }
                layer.enabled: true
                layer.smooth: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: strokeMask
                }
            }

            // Soft luminous bloom pass underneath/over the stroke
            MultiEffect {
                anchors.fill: gradientWordmark
                source: gradientWordmark
                blurEnabled: true
                blur: 0.78
                blurMax: 32
                opacity: 0.65
            }
        }
    }

    SequentialAnimation {
        id: bootSequence
        running: true

        ScriptAction {
            script: {
                bootWin.rootOpacity = 0.0;
                bootWin.strokeProgress = 0.0;
                bootWin.dotProgress = 0.0;
                bootWin.haloOpacity = 0.0;
                bootWin.wordmarkScale = 0.985;
            }
        }

        NumberAnimation {
            target: bootWin
            property: "rootOpacity"
            from: 0.0
            to: 1.0
            duration: 200
            easing.type: Easing.OutCubic
        }

        ParallelAnimation {
            NumberAnimation {
                target: bootWin
                property: "strokeProgress"
                from: 0.0
                to: 1.0
                duration: 1650
                easing.type: Easing.InOutCubic
            }

            NumberAnimation {
                target: bootWin
                property: "haloOpacity"
                from: 0.0
                to: 0.55
                duration: 950
                easing.type: Easing.OutQuad
            }

            NumberAnimation {
                target: bootWin
                property: "wordmarkScale"
                from: 0.985
                to: 1.0
                duration: 1650
                easing.type: Easing.OutCubic
            }

            SequentialAnimation {
                PauseAnimation { duration: 680 }
                NumberAnimation {
                    target: bootWin
                    property: "dotProgress"
                    from: 0.0
                    to: 1.0
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }
        }

        PauseAnimation { duration: 480 }

        ParallelAnimation {
            NumberAnimation {
                target: bootWin
                property: "rootOpacity"
                from: 1.0
                to: 0.0
                duration: 540
                easing.type: Easing.InOutCubic
            }

            NumberAnimation {
                target: bootWin
                property: "wordmarkScale"
                from: 1.0
                to: 1.035
                duration: 540
                easing.type: Easing.InOutCubic
            }
        }

        ScriptAction {
            script: bootWin.finished()
        }
    }
}
