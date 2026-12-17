import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

PanelWindow {
    id: osd

    property var configStore: null
    property bool showing: false
    property bool _initialized: false
    property real _lastVolume: -1
    property bool _lastMuted: false

    PwObjectTracker {
        objects: Pipewire.defaultAudioSink ? [Pipewire.defaultAudioSink] : []
    }

    readonly property bool isRicelinMode: osd.configStore ? (osd.configStore.barStyle === "ricelin") : false
    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: audioSink !== null && audioSink.ready && audioSink.audio !== null
    readonly property real currentVolume: audioReady ? (audioSink.audio.volume || 0) : 0
    readonly property bool currentMuted: audioReady ? audioSink.audio.muted : false
    readonly property int volumePercent: Math.round(Math.max(0, Math.min(1.5, currentVolume)) * 100)

    function trigger() {
        if (osd.isRicelinMode) return;
        if (osd.configStore && !osd.configStore.osdEnabled) return;
        osd.showing = true;
        hideTimer.restart();
    }

    onIsRicelinModeChanged: {
        if (osd.isRicelinMode) {
            hideTimer.stop();
            osd.showing = false;
        } else if (osd.audioReady) {
            osd._lastVolume = osd.currentVolume;
            osd._lastMuted = osd.currentMuted;
        }
    }

    onAudioReadyChanged: {
        if (osd.audioReady && !osd._initialized) {
            osd._lastVolume = osd.currentVolume;
            osd._lastMuted = osd.currentMuted;
            initGraceTimer.restart();
        }
    }

    onCurrentVolumeChanged: {
        if (!osd.audioReady || !osd._initialized) return;
        if (Math.abs(osd.currentVolume - osd._lastVolume) > 0.001) {
            osd._lastVolume = osd.currentVolume;
            osd.trigger();
        }
    }

    onCurrentMutedChanged: {
        if (!osd.audioReady || !osd._initialized) return;
        if (osd.currentMuted !== osd._lastMuted) {
            osd._lastMuted = osd.currentMuted;
            osd.trigger();
        }
    }

    Timer {
        id: initGraceTimer
        interval: 350
        repeat: false
        onTriggered: {
            osd._lastVolume = osd.currentVolume;
            osd._lastMuted = osd.currentMuted;
            osd._initialized = true;
        }
    }

    Timer {
        id: hideTimer
        interval: 1800
        repeat: false
        onTriggered: osd.showing = false
    }

    visible: osd.showing && !osd.isRicelinMode
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitWidth: 296
    implicitHeight: 68

    anchors {
        bottom: true
    }

    margins {
        bottom: 56
    }

    // Empty input region makes the OSD completely click-through
    mask: Region {}

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-volume-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    StyledRect {
        anchors.fill: parent
        variant: "popup"
        opacity: osd.showing ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Tokens.spaceMd
            spacing: Tokens.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spaceSm

                Text {
                    text: {
                        if (osd.currentMuted) return "󰖁";
                        if (osd.volumePercent >= 60) return "󰕾";
                        if (osd.volumePercent >= 25) return "󰖀";
                        return "󰕿";
                    }
                    font.family: Tokens.fontMono
                    font.pixelSize: Tokens.fontSizeLg
                    color: osd.currentMuted ? Tokens.subtext0 : Tokens.mauve
                }

                Text {
                    text: "Volume"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: Tokens.text
                }

                Rectangle {
                    visible: osd.currentMuted
                    radius: Tokens.radiusSm
                    color: Tokens.surface1
                    implicitHeight: 18
                    implicitWidth: mutedBadge.implicitWidth + Tokens.spaceSm

                    Text {
                        id: mutedBadge
                        anchors.centerIn: parent
                        text: "MUTED"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Tokens.red
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: osd.volumePercent + "%"
                    font.family: Tokens.fontMono
                    font.pixelSize: Tokens.fontSizeMd
                    font.weight: Font.Bold
                    color: osd.currentMuted ? Tokens.subtext0 : Tokens.text
                }
            }

            // Progress bar track
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 8
                radius: Tokens.radiusPill
                color: Tokens.surface0

                Rectangle {
                    height: parent.height
                    width: Math.max(0, Math.min(1.0, osd.volumePercent / 100.0)) * parent.width
                    radius: Tokens.radiusPill
                    color: osd.currentMuted ? Tokens.overlay0 : Tokens.mauve

                    Behavior on width {
                        NumberAnimation { duration: Tokens.animFast }
                    }
                }
            }
        }
    }
}
