pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../dock"

// Clean-room 4-step Onboarding Wizard in Sidr Tokens frosted glass with single Mochi avatar
PanelWindow {
    id: obWin

    property var configStore: null
    property bool open: false
    property int stepIndex: 0
    property string sidrBin: "sidr"
    property string statusMsg: ""

    visible: open
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-onboarding-wizard"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.58)
        MouseArea {
            anchors.fill: parent
            onClicked: obWin.open = false
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(540, parent.width - 40)
        height: 410
        radius: 22
        color: Tokens.glassElevated
        border.width: 1
        border.color: Tokens.accentMauve

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 22
            spacing: 14

            RowLayout {
                Layout.fillWidth: true
                spacing: 14

                AiBuddyAvatar {
                    buddySize: 56
                    companionSize: "compact"
                    stateName: obWin.stepIndex === 3 ? "done" : "idle"
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "Welcome to Sidr AI"
                        font.family: Tokens.fontSans
                        font.pixelSize: 18
                        font.weight: Font.Bold
                        color: Tokens.text
                    }
                    Text {
                        text: "Step " + (obWin.stepIndex + 1) + " of 4 · Private, local-first Wayland assistant"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.subtext0
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Tokens.rimSubtle }

            // Step content deck
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 14
                color: Tokens.glassRecessed
                border.color: Tokens.rimSubtle
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: obWin.stepIndex === 0 ? "1. Meet Mochi — Zero-Idle-RAM Desktop Companion"
                            : (obWin.stepIndex === 1 ? "2. Connect Providers & Local Safety"
                            : (obWin.stepIndex === 2 ? "3. Local Voice & Floating Stage"
                            : "4. Essential Shortcuts & Ready!"))
                        font.family: Tokens.fontSans
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Tokens.mauve
                    }

                    Text {
                        Layout.fillWidth: true
                        text: obWin.stepIndex === 0
                              ? "Sidr keeps idle RAM at zero and spawns on demand via the Dock Pill, Top Notch, Cursor Ask Bar, or floating companion."
                              : (obWin.stepIndex === 1
                                 ? "Store provider keys securely in GNOME Keyring or chmod 0600 ~/.config/sidr/secrets.env. Local Ollama/llama.cpp models always work offline."
                                 : (obWin.stepIndex === 2
                                    ? "Use Parakeet ONNX local speech-to-text, adaptive noise floor VAD, and clean Piper/espeak-ng TTS with automatic SFX chimes."
                                    : "• Super + Space: Scout Launcher\n• Super + Shift + A: Cursor Ask Bar\n• Super + Shift + G: 420px Game Sidebar\n• Esc / Stop button: Instant Emergency Latch"))
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: Tokens.text
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        visible: obWin.stepIndex === 2
                        implicitWidth: dlTxt.implicitWidth + 20
                        Layout.preferredHeight: 32
                        radius: 8
                        color: Tokens.surface0
                        border.color: Tokens.teal
                        border.width: 1
                        Text {
                            id: dlTxt
                            anchors.centerIn: parent
                            text: "Download Parakeet TDT ONNX Model (~250MB)"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.teal
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                obWin.statusMsg = "Downloading Parakeet TDT ONNX model in background...";
                                Quickshell.execDetached([obWin.sidrBin, "voice", "download-model"]);
                            }
                        }
                    }

                    Text {
                        visible: obWin.statusMsg !== ""
                        Layout.fillWidth: true
                        text: obWin.statusMsg
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.green
                        wrapMode: Text.WordWrap
                    }

                    Item { Layout.fillHeight: true }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Rectangle {
                    visible: obWin.stepIndex > 0
                    implicitWidth: 78
                    Layout.preferredHeight: 34
                    radius: 10
                    color: Tokens.surface0
                    border.color: Tokens.rimSubtle
                    border.width: 1
                    Text { anchors.centerIn: parent; text: "Back"; font.family: Tokens.fontSans; font.pixelSize: 12; color: Tokens.text }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: obWin.stepIndex = Math.max(0, obWin.stepIndex - 1)
                    }
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    implicitWidth: 110
                    Layout.preferredHeight: 34
                    radius: 10
                    color: Tokens.mauve
                    Text {
                        anchors.centerIn: parent
                        text: obWin.stepIndex < 3 ? "Next" : "Finish Setup"
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        font.weight: Font.Bold
                        color: Tokens.crust
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (obWin.stepIndex < 3) {
                                obWin.stepIndex += 1;
                            } else {
                                obWin.open = false;
                            }
                        }
                    }
                }
            }
        }
    }
}
