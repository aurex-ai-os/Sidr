pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../themes"

Item {
    id: root

    property bool playing: false
    property int barsPerSide: 16
    property color barColor: Tokens.accentMauve
    property int bandsPerChannel: 96
    property var bands: []

    readonly property real spacing: width / Math.max(1, 2 * barsPerSide)

    function receiveFrame(line) {
        if (!/^(?:\d+;)*\d+$/.test(line)) return;
        const values = line.split(";");
        if (values.length !== 2 * root.bandsPerChannel) return;

        const peaks = [];
        for (let i = 0; i < root.bandsPerChannel; i++) {
            const left = Number(values[root.bandsPerChannel - 1 - i]);
            const right = Number(values[root.bandsPerChannel + i]);
            peaks.push(Math.min(1, Math.max(left, right) / 1000));
        }
        if (peaks.some(function(level) { return level > 0; })) {
            root.bands = peaks;
        } else if (root.bands.length > 0) {
            root.bands = [];
        }
    }

    function bandPeak(index) {
        if (!root.playing || !root.bands || root.bands.length === 0) return 0;
        const bandsPerBar = Math.floor(root.bandsPerChannel / Math.max(1, root.barsPerSide));
        const start = index * bandsPerBar;
        let peak = 0;
        for (let b = start; b < start + bandsPerBar; b++) {
            peak = Math.max(peak, root.bands[b] || 0);
        }
        return peak;
    }

    Process {
        id: analyzer
        running: root.visible && root.playing && !Tokens.reducedMotion
        command: [
            "python3",
            (Quickshell.env("HOME") || "/home/hell") + "/projects/ai-native-shell/scripts/sidr-spectrum.py"
        ]
        stdout: SplitParser {
            onRead: function(line) { root.receiveFrame(line); }
        }
        onExited: root.bands = []
    }

    Repeater {
        model: 2 * root.barsPerSide

        Rectangle {
            required property int index
            readonly property int band: index < root.barsPerSide
                                      ? (root.barsPerSide - 1 - index)
                                      : (index - root.barsPerSide)
            readonly property real level: root.bandPeak(band)

            x: (index + 0.5) * root.spacing - width / 2
            y: (root.height - height) / 2
            width: Math.min(3, Math.max(1.5, root.spacing * 0.55))
            height: Math.max(width, level * root.height)
            radius: width / 2
            color: root.barColor
            opacity: 0.40 + 0.60 * level
        }
    }
}
