pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Pipewire
import "../../themes"
import "../../components"

// macOS-inspired Menu Bar Sound Popover with dynamic wave slider, Output/Input switchers, and PipeWire Apps streams.
PanelWindow {
    id: soundWin

    property var configStore: null
    property bool open: false
    property bool inputExpanded: false
    property bool appsExpanded: true
    property int _nodeTick: 0

    readonly property bool isBottomBar: soundWin.configStore && soundWin.configStore.barPosition === "bottom"
    readonly property int panelHeight: (soundWin.configStore && soundWin.configStore.panelHeight) ? soundWin.configStore.panelHeight : Tokens.panelHeight
    readonly property real maxVolFrac: (soundWin.configStore && soundWin.configStore.audioMaxPercent)
                                       ? Math.max(1.0, soundWin.configStore.audioMaxPercent / 100.0)
                                       : 1.0

    readonly property var outputSinks: {
        const nodes = Pipewire.nodes ? Pipewire.nodes.values : [];
        const out = [];
        for (let i = 0; i < nodes.length; i++) {
            const n = nodes[i];
            if (!n) continue;
            if (n.isSink && !n.isStream && n.audio !== null) {
                out.push(n);
            }
        }
        return out;
    }

    readonly property var inputSources: {
        const nodes = Pipewire.nodes ? Pipewire.nodes.values : [];
        const src = [];
        for (let i = 0; i < nodes.length; i++) {
            const n = nodes[i];
            if (!n) continue;
            if (!n.isSink && !n.isStream && n.audio !== null) {
                const nm = String(n.name || "");
                const props = n.properties || ({});
                const mclass = String(props["media.class"] || "");
                if (nm.endsWith(".monitor") || mclass.indexOf("Video") >= 0) continue;
                if (mclass !== "" && mclass.indexOf("Audio/Source") < 0) continue;
                src.push(n);
            }
        }
        return src;
    }

    readonly property var appStreams: {
        void(soundWin._nodeTick);
        const nodes = Pipewire.nodes ? Pipewire.nodes.values : [];
        const apps = [];
        for (let i = 0; i < nodes.length; i++) {
            const n = nodes[i];
            if (!n) continue;
            if (n.isStream && n.audio !== null) {
                const props = n.properties || ({});
                const mclass = String(props["media.class"] || "");
                if (mclass.indexOf("Input") >= 0 || mclass.indexOf("Video") >= 0) continue;
                if (mclass !== "" && mclass.indexOf("Audio") < 0) continue;
                const appName = String(props["application.name"] || n.description || n.nickname || n.name || "");
                if (appName.toLowerCase() === "quickshell") continue;
                apps.push(n);
            }
        }
        return apps;
    }

    // Track all PipeWire audio nodes directly so non-default sinks, sources, and active app streams bind .audio/.ready
    PwObjectTracker {
        objects: Pipewire.nodes ? Pipewire.nodes.values : []
    }

    readonly property var defaultSink: Pipewire.defaultAudioSink
    readonly property bool sinkReady: soundWin.defaultSink !== null && soundWin.defaultSink.ready && soundWin.defaultSink.audio !== null
    readonly property real sinkVol: soundWin.sinkReady ? Math.max(0, Math.min(soundWin.maxVolFrac, soundWin.defaultSink.audio.volume || 0)) : 0
    readonly property bool sinkMuted: soundWin.sinkReady ? !!soundWin.defaultSink.audio.muted : false
    readonly property int sinkPercent: Math.round(soundWin.sinkVol * 100)

    readonly property var defaultSource: Pipewire.defaultAudioSource
    readonly property bool sourceReady: soundWin.defaultSource !== null && soundWin.defaultSource.ready && soundWin.defaultSource.audio !== null
    readonly property real sourceVol: soundWin.sourceReady ? Math.max(0, Math.min(1.0, soundWin.defaultSource.audio.volume || 0)) : 0
    readonly property bool sourceMuted: soundWin.sourceReady ? !!soundWin.defaultSource.audio.muted : false
    readonly property int sourcePercent: Math.round(soundWin.sourceVol * 100)

    function show(expandMic) {
        if (expandMic === true) {
            soundWin.inputExpanded = true;
        }
        soundWin._nodeTick++;
        soundWin.open = true;
        Qt.callLater(function() { soundRoot.forceActiveFocus(); });
    }

    function hide() {
        soundWin.open = false;
    }

    function toggle(expandMic) {
        if (soundWin.open) {
            if (expandMic === true && !soundWin.inputExpanded) {
                soundWin.inputExpanded = true;
            } else {
                soundWin.hide();
            }
        } else {
            soundWin.show(expandMic === true);
        }
    }

    function deviceLabel(node) {
        if (!node) return "Audio Device";
        const props = node.properties || ({});
        const raw = String(node.description || props["node.description"] || node.nickname || node.name || "Audio Device");
        return raw
            .replace(/High Definition Audio Controller\s*/gi, "")
            .replace(/Digital Stereo\s*/gi, "")
            .replace(/\s+/g, " ")
            .trim();
    }

    function outputDeviceIcon(node) {
        if (!node) return "speaker";
        const props = node.properties || ({});
        const hay = (String(node.name || "") + " " + String(node.description || "") + " " + String(props["device.icon-name"] || "") + " " + String(props["device.form-factor"] || "")).toLowerCase();
        if (hay.indexOf("headphone") >= 0 || hay.indexOf("headset") >= 0 || hay.indexOf("airpod") >= 0 || hay.indexOf("earbud") >= 0 || hay.indexOf("bluez") >= 0) {
            return "headphones";
        }
        if (hay.indexOf("hdmi") >= 0 || hay.indexOf("displayport") >= 0 || hay.indexOf("monitor") >= 0 || hay.indexOf("benq") >= 0 || hay.indexOf("dell") >= 0 || hay.indexOf("lg ") >= 0) {
            return "monitor";
        }
        return "speaker";
    }

    function streamAppName(node) {
        if (!node) return "App";
        const props = node.properties || ({});
        return String(props["application.name"] || node.description || node.nickname || node.name || "App");
    }

    function streamMediaName(node) {
        if (!node) return "";
        const props = node.properties || ({});
        const app = soundWin.streamAppName(node).toLowerCase();
        const media = String(props["media.name"] || "").trim();
        if (media === "" || media.toLowerCase() === app) return "";
        return media;
    }

    function streamAppIcon(node) {
        if (!node) return "audio-x-generic";
        const props = node.properties || ({});
        const bin = String(props["application.icon-name"] || props["application.process.binary"] || soundWin.streamAppName(node)).toLowerCase();
        const entry = DesktopEntries.byId(bin) || DesktopEntries.heuristicLookup(bin);
        if (entry && entry.icon) {
            return Quickshell.iconPath(entry.icon, "audio-x-generic");
        }
        return Quickshell.iconPath(bin, "audio-x-generic");
    }

    function switchDefaultSink(node) {
        if (!node) return;
        Pipewire.preferredDefaultAudioSink = node;
        if (node.id !== undefined) {
            Quickshell.execDetached(["wpctl", "set-default", String(node.id)]);
        }
    }

    function switchDefaultSource(node) {
        if (!node) return;
        Pipewire.preferredDefaultAudioSource = node;
        if (node.id !== undefined) {
            Quickshell.execDetached(["wpctl", "set-default", String(node.id)]);
        }
    }

    visible: soundWin.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-sound"
    WlrLayershell.keyboardFocus: soundWin.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: soundRoot
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            soundWin.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: soundWin.hide()
        }

        StyledRect {
            id: popoverCard
            width: 320
            implicitHeight: Math.min(parent.height - 96, mainCol.implicitHeight + Tokens.spaceLg * 2)
            variant: "popup"
            radius: 18
            anchors.right: parent.right
            anchors.rightMargin: Tokens.panelMarginSide + 6
            anchors.top: soundWin.isBottomBar ? undefined : parent.top
            anchors.topMargin: soundWin.isBottomBar ? 0 : (Tokens.panelMarginTop + soundWin.panelHeight + 8)
            anchors.bottom: soundWin.isBottomBar ? parent.bottom : undefined
            anchors.bottomMargin: soundWin.isBottomBar ? (Tokens.panelMarginTop + soundWin.panelHeight + 8) : 0
            opacity: soundWin.open ? 1.0 : 0.0
            scale: soundWin.open ? 1.0 : 0.96
            transformOrigin: soundWin.isBottomBar ? Item.BottomRight : Item.TopRight

            Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            Flickable {
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                contentWidth: width
                contentHeight: mainCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: mainCol
                    width: parent.width
                    spacing: Tokens.spaceMd

                    // 1. Output Volume Header & Horizontal Pill Slider
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        RowLayout {
                            Layout.fillWidth: true

                            Text {
                                text: "Sound"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeMd
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Item { Layout.fillWidth: true }

                            Text {
                                text: soundWin.sinkMuted ? "Muted" : (soundWin.sinkPercent + "%")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                                color: soundWin.sinkMuted ? Tokens.overlay0 : Tokens.subtext1
                            }
                        }

                        // macOS Control Center style horizontal pill slider with integrated dynamic wave speaker icon
                        Item {
                            id: masterPill
                            Layout.fillWidth: true
                            implicitHeight: 28

                            property bool dragging: false
                            readonly property real displayFrac: soundWin.sinkMuted
                                                                ? 0
                                                                : Math.max(0, Math.min(1, soundWin.sinkVol / soundWin.maxVolFrac))

                            Rectangle {
                                id: pillTrack
                                anchors.fill: parent
                                radius: 14
                                color: Tokens.glassRecessed
                                border.width: 1
                                border.color: Tokens.rimHighlight
                                clip: true

                                // Active bright fill pill (minimum 28px circle on left edge so speaker icon is always backed cleanly)
                                Rectangle {
                                    height: parent.height
                                    width: soundWin.sinkMuted
                                           ? 28
                                           : Math.max(28, 28 + masterPill.displayFrac * Math.max(0, pillTrack.width - 28))
                                    radius: 14
                                    color: soundWin.sinkMuted ? Tokens.surface1 : Tokens.text

                                    Behavior on width {
                                        enabled: !masterPill.dragging
                                        NumberAnimation { duration: 75; easing.type: Easing.OutQuad }
                                    }
                                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                    // Dynamic Speaker + Wave Canvas Icon inside left capsule
                                    Canvas {
                                        id: speakerWaveCanvas
                                        width: 18
                                        height: 18
                                        anchors.left: parent.left
                                        anchors.leftMargin: 6
                                        anchors.verticalCenter: parent.verticalCenter

                                        readonly property bool muted: soundWin.sinkMuted
                                        readonly property real level: soundWin.sinkVol

                                        onMutedChanged: requestPaint()
                                        onLevelChanged: requestPaint()
                                        Component.onCompleted: requestPaint()

                                        onPaint: {
                                            const ctx = getContext("2d");
                                            ctx.clearRect(0, 0, width, height);
                                            const strokeCol = muted ? String(Tokens.subtext1) : String(Tokens.crust);
                                            ctx.strokeStyle = strokeCol;
                                            ctx.fillStyle = strokeCol;
                                            ctx.lineWidth = 1.65;
                                            ctx.lineCap = "round";
                                            ctx.lineJoin = "round";

                                            // Speaker cone
                                            ctx.beginPath();
                                            ctx.moveTo(2.5, 6.8);
                                            ctx.lineTo(5.2, 6.8);
                                            ctx.lineTo(9.0, 3.8);
                                            ctx.lineTo(9.0, 14.2);
                                            ctx.lineTo(5.2, 11.2);
                                            ctx.lineTo(2.5, 11.2);
                                            ctx.closePath();
                                            ctx.fill();

                                            if (muted) {
                                                // Mute cross lines
                                                ctx.beginPath();
                                                ctx.moveTo(11.8, 6.8);
                                                ctx.lineTo(15.6, 11.2);
                                                ctx.moveTo(15.6, 6.8);
                                                ctx.lineTo(11.8, 11.2);
                                                ctx.stroke();
                                                return;
                                            }

                                            // Sound wave arcs scale dynamically with volume level
                                            if (level > 0.01) {
                                                ctx.beginPath();
                                                ctx.arc(9.4, 9.0, 2.8, -0.78, 0.78);
                                                ctx.stroke();
                                            }
                                            if (level >= 0.35) {
                                                ctx.beginPath();
                                                ctx.arc(9.4, 9.0, 5.0, -0.82, 0.82);
                                                ctx.stroke();
                                            }
                                            if (level >= 0.70) {
                                                ctx.beginPath();
                                                ctx.arc(9.4, 9.0, 7.2, -0.85, 0.85);
                                                ctx.stroke();
                                            }
                                        }
                                    }
                                }
                            }

                            // Click left 28px speaker badge to mute/unmute; drag anywhere across rest to adjust volume
                            MouseArea {
                                id: masterMuteArea
                                x: 0
                                y: 0
                                width: 30
                                height: parent.height
                                cursorShape: Qt.PointingHandCursor
                                z: 2
                                onClicked: {
                                    if (soundWin.sinkReady) {
                                        soundWin.defaultSink.audio.muted = !soundWin.defaultSink.audio.muted;
                                    }
                                }
                            }

                            MouseArea {
                                id: masterDragArea
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                z: 1

                                function applyX(mx) {
                                    if (!soundWin.sinkReady) return;
                                    const usableW = Math.max(1, masterPill.width - 28);
                                    const frac = Math.max(0, Math.min(1, (mx - 22) / usableW));
                                    if (soundWin.defaultSink.audio.muted && frac > 0) {
                                        soundWin.defaultSink.audio.muted = false;
                                    }
                                    soundWin.defaultSink.audio.volume = frac * soundWin.maxVolFrac;
                                }

                                onPressed: function(mouse) {
                                    masterPill.dragging = true;
                                    applyX(mouse.x);
                                }
                                onPositionChanged: function(mouse) {
                                    if (pressed) applyX(mouse.x);
                                }
                                onReleased: masterPill.dragging = false
                                onCanceled: masterPill.dragging = false
                                onWheel: function(wheel) {
                                    if (!soundWin.sinkReady) return;
                                    const step = wheel.angleDelta.y > 0 ? 0.05 : (wheel.angleDelta.y < 0 ? -0.05 : 0);
                                    if (step === 0) return;
                                    if (soundWin.defaultSink.audio.muted && step > 0) {
                                        soundWin.defaultSink.audio.muted = false;
                                    }
                                    soundWin.defaultSink.audio.volume = Math.max(0, Math.min(soundWin.maxVolFrac, soundWin.sinkVol + step));
                                    wheel.accepted = true;
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: Tokens.rimHighlight
                    }

                    // 2. Output Device List ("Output")
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Text {
                            text: "Output"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.DemiBold
                            color: Tokens.subtext0
                        }

                        Repeater {
                            model: soundWin.outputSinks

                            delegate: Rectangle {
                                id: sinkRow
                                required property var modelData
                                readonly property bool isActive: soundWin.defaultSink && sinkRow.modelData.id === soundWin.defaultSink.id

                                Layout.fillWidth: true
                                implicitHeight: 36
                                radius: 10
                                color: sinkRowMouse.containsMouse ? Tokens.pillHover : "transparent"

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 4
                                    anchors.rightMargin: 6
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.preferredWidth: 26
                                        Layout.preferredHeight: 26
                                        radius: 13
                                        color: sinkRow.isActive ? Tokens.accentBlue : Tokens.glassRecessed

                                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                        MonoIcon {
                                            anchors.centerIn: parent
                                            name: soundWin.outputDeviceIcon(sinkRow.modelData)
                                            size: 13
                                            color: sinkRow.isActive ? Tokens.crust : Tokens.subtext1
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: soundWin.deviceLabel(sinkRow.modelData)
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: sinkRow.isActive ? Font.DemiBold : Font.Normal
                                        color: sinkRow.isActive ? Tokens.text : Tokens.subtext1
                                    }
                                }

                                MouseArea {
                                    id: sinkRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: soundWin.switchDefaultSink(sinkRow.modelData)
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: Tokens.rimHighlight
                    }

                    // 3. Collapsible Input / Mic Section (Expanded on Option/Alt-click or clicking header)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 26
                            radius: 8
                            color: inputHeaderMouse.containsMouse ? Tokens.pillHover : "transparent"

                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 4
                                anchors.rightMargin: 6
                                spacing: Tokens.spaceSm

                                Text {
                                    text: "Input"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.DemiBold
                                    color: Tokens.subtext0
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignRight
                                    visible: !soundWin.inputExpanded
                                    text: soundWin.sourceReady
                                          ? ((soundWin.sourceMuted ? "Muted · " : "") + soundWin.deviceLabel(soundWin.defaultSource))
                                          : "No Mic"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: soundWin.sourceMuted ? Tokens.red : Tokens.overlay0
                                }

                                Item {
                                    Layout.fillWidth: true
                                    visible: soundWin.inputExpanded
                                }

                                Text {
                                    text: soundWin.inputExpanded ? "▾" : "▸"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: Tokens.subtext0
                                }
                            }

                            MouseArea {
                                id: inputHeaderMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: soundWin.inputExpanded = !soundWin.inputExpanded
                            }
                        }

                        // Compact Mic Level/Mute Pill + Input Device Switcher
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: soundWin.inputExpanded
                            spacing: 6

                            // Mic Level Pill Slider
                            Item {
                                id: micPill
                                Layout.fillWidth: true
                                implicitHeight: 24
                                visible: soundWin.sourceReady

                                property bool dragging: false
                                readonly property real displayFrac: soundWin.sourceMuted ? 0 : soundWin.sourceVol

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 12
                                    color: Tokens.glassRecessed
                                    border.width: 1
                                    border.color: Tokens.rimHighlight
                                    clip: true

                                    Rectangle {
                                        height: parent.height
                                        width: soundWin.sourceMuted
                                               ? 24
                                               : Math.max(24, 24 + micPill.displayFrac * Math.max(0, micPill.width - 24))
                                        radius: 12
                                        color: soundWin.sourceMuted ? Tokens.surface1 : Tokens.accentBlue

                                        Behavior on width {
                                            enabled: !micPill.dragging
                                            NumberAnimation { duration: 75; easing.type: Easing.OutQuad }
                                        }

                                        MonoIcon {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 5
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: soundWin.sourceMuted ? "mic-off" : "mic"
                                            size: 13
                                            color: soundWin.sourceMuted ? Tokens.red : Tokens.crust
                                        }
                                    }

                                    Text {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: soundWin.sourceMuted ? "Muted" : (soundWin.sourcePercent + "%")
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        font.features: ({ "tnum": 1 })
                                        color: soundWin.sourceVol > 0.85 && !soundWin.sourceMuted ? Tokens.crust : Tokens.subtext1
                                    }
                                }

                                MouseArea {
                                    x: 0; y: 0; width: 26; height: parent.height; z: 2
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (soundWin.sourceReady) {
                                            soundWin.defaultSource.audio.muted = !soundWin.defaultSource.audio.muted;
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent; z: 1
                                    cursorShape: Qt.PointingHandCursor
                                    function applyMicX(mx) {
                                        if (!soundWin.sourceReady) return;
                                        const usableW = Math.max(1, micPill.width - 24);
                                        const frac = Math.max(0, Math.min(1, (mx - 18) / usableW));
                                        if (soundWin.defaultSource.audio.muted && frac > 0) {
                                            soundWin.defaultSource.audio.muted = false;
                                        }
                                        soundWin.defaultSource.audio.volume = frac;
                                    }
                                    onPressed: function(mouse) { micPill.dragging = true; applyMicX(mouse.x); }
                                    onPositionChanged: function(mouse) { if (pressed) applyMicX(mouse.x); }
                                    onReleased: micPill.dragging = false
                                    onCanceled: micPill.dragging = false
                                    onWheel: function(wheel) {
                                        if (!soundWin.sourceReady) return;
                                        const step = wheel.angleDelta.y > 0 ? 0.05 : (wheel.angleDelta.y < 0 ? -0.05 : 0);
                                        if (step === 0) return;
                                        if (soundWin.defaultSource.audio.muted && step > 0) {
                                            soundWin.defaultSource.audio.muted = false;
                                        }
                                        soundWin.defaultSource.audio.volume = Math.max(0, Math.min(1.0, soundWin.sourceVol + step));
                                        wheel.accepted = true;
                                    }
                                }
                            }

                            Repeater {
                                model: soundWin.inputSources

                                delegate: Rectangle {
                                    id: srcRow
                                    required property var modelData
                                    readonly property bool isActive: soundWin.defaultSource && srcRow.modelData.id === soundWin.defaultSource.id

                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    radius: 10
                                    color: srcMouse.containsMouse ? Tokens.pillHover : "transparent"

                                    Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 4
                                        anchors.rightMargin: 6
                                        spacing: Tokens.spaceSm

                                        Rectangle {
                                            Layout.preferredWidth: 24
                                            Layout.preferredHeight: 24
                                            radius: 12
                                            color: srcRow.isActive ? Tokens.accentBlue : Tokens.glassRecessed

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: (srcRow.isActive && soundWin.sourceMuted) ? "mic-off" : "mic"
                                                size: 12
                                                color: srcRow.isActive ? Tokens.crust : Tokens.subtext1
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: soundWin.deviceLabel(srcRow.modelData)
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeSm
                                            font.weight: srcRow.isActive ? Font.DemiBold : Font.Normal
                                            color: srcRow.isActive ? Tokens.text : Tokens.subtext1
                                        }
                                    }

                                    MouseArea {
                                        id: srcMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: soundWin.switchDefaultSource(srcRow.modelData)
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: Tokens.rimHighlight
                    }

                    // 4. Collapsible Per-App PipeWire Volume Sliders ("Apps")
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 26
                            radius: 8
                            color: appsHeaderMouse.containsMouse ? Tokens.pillHover : "transparent"

                            Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 4
                                anchors.rightMargin: 6
                                spacing: Tokens.spaceSm

                                Text {
                                    text: "Apps"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.DemiBold
                                    color: Tokens.subtext0
                                }

                                Rectangle {
                                    radius: 6
                                    implicitHeight: 15
                                    implicitWidth: appsCntTxt.implicitWidth + 8
                                    color: Tokens.glassRecessed

                                    Text {
                                        id: appsCntTxt
                                        anchors.centerIn: parent
                                        text: String(soundWin.appStreams.length)
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                        color: Tokens.subtext1
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: soundWin.appsExpanded ? "▾" : "▸"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: Tokens.subtext0
                                }
                            }

                            MouseArea {
                                id: appsHeaderMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: soundWin.appsExpanded = !soundWin.appsExpanded
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: soundWin.appsExpanded
                            spacing: 8

                            Text {
                                visible: soundWin.appStreams.length === 0
                                Layout.fillWidth: true
                                Layout.leftMargin: 4
                                text: "No active audio streams"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.overlay0
                            }

                            Repeater {
                                model: soundWin.appStreams

                                delegate: ColumnLayout {
                                    id: appRow
                                    required property var modelData
                                    readonly property bool appMuted: appRow.modelData.audio ? !!appRow.modelData.audio.muted : false
                                    readonly property real appVol: appRow.modelData.audio ? Math.max(0, Math.min(1.0, appRow.modelData.audio.volume || 0)) : 0
                                    readonly property int appPct: Math.round(appVol * 100)

                                    Layout.fillWidth: true
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 4
                                        Layout.rightMargin: 4
                                        spacing: 6

                                        IconImage {
                                            implicitSize: 16
                                            asynchronous: false
                                            source: soundWin.streamAppIcon(appRow.modelData)
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: {
                                                const m = soundWin.streamMediaName(appRow.modelData);
                                                return m !== "" ? (soundWin.streamAppName(appRow.modelData) + " · " + m) : soundWin.streamAppName(appRow.modelData);
                                            }
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.text
                                        }

                                        Text {
                                            text: appRow.appMuted ? "Muted" : (appRow.appPct + "%")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            font.features: ({ "tnum": 1 })
                                            color: appRow.appMuted ? Tokens.red : Tokens.subtext0
                                        }
                                    }

                                    Item {
                                        id: appPill
                                        Layout.fillWidth: true
                                        implicitHeight: 20

                                        property bool dragging: false
                                        readonly property real displayFrac: appRow.appMuted ? 0 : appRow.appVol

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 10
                                            color: Tokens.glassRecessed
                                            border.width: 1
                                            border.color: Tokens.rimHighlight
                                            clip: true

                                            Rectangle {
                                                height: parent.height
                                                width: appRow.appMuted
                                                       ? 20
                                                       : Math.max(20, 20 + appPill.displayFrac * Math.max(0, appPill.width - 20))
                                                radius: 10
                                                color: appRow.appMuted ? Tokens.surface1 : Tokens.accentMauve

                                                Behavior on width {
                                                    enabled: !appPill.dragging
                                                    NumberAnimation { duration: 75; easing.type: Easing.OutQuad }
                                                }

                                                MonoIcon {
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: 4
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    name: appRow.appMuted ? "volume-mute" : "volume-high"
                                                    size: 11
                                                    color: appRow.appMuted ? Tokens.red : Tokens.crust
                                                }
                                            }
                                        }

                                        MouseArea {
                                            x: 0; y: 0; width: 22; height: parent.height; z: 2
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (appRow.modelData.audio) {
                                                    appRow.modelData.audio.muted = !appRow.modelData.audio.muted;
                                                }
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent; z: 1
                                            cursorShape: Qt.PointingHandCursor
                                            function applyAppX(mx) {
                                                if (!appRow.modelData.audio) return;
                                                const usableW = Math.max(1, appPill.width - 20);
                                                const frac = Math.max(0, Math.min(1, (mx - 14) / usableW));
                                                if (appRow.modelData.audio.muted && frac > 0) {
                                                    appRow.modelData.audio.muted = false;
                                                }
                                                appRow.modelData.audio.volume = frac;
                                            }
                                            onPressed: function(mouse) { appPill.dragging = true; applyAppX(mouse.x); }
                                            onPositionChanged: function(mouse) { if (pressed) applyAppX(mouse.x); }
                                            onReleased: appPill.dragging = false
                                            onCanceled: appPill.dragging = false
                                            onWheel: function(wheel) {
                                                if (!appRow.modelData.audio) return;
                                                const step = wheel.angleDelta.y > 0 ? 0.05 : (wheel.angleDelta.y < 0 ? -0.05 : 0);
                                                if (step === 0) return;
                                                if (appRow.modelData.audio.muted && step > 0) {
                                                    appRow.modelData.audio.muted = false;
                                                }
                                                appRow.modelData.audio.volume = Math.max(0, Math.min(1.0, appRow.appVol + step));
                                                wheel.accepted = true;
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
    }
}
