pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../../../themes"
import "../lockscreen_defaults.js" as Defaults

Item {
    id: root
    visible: false

    property var sidrConfigStore: null

    readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || ((Quickshell.env("HOME") || "/home/hell") + "/.config")) + "/ai-native-shell"
    readonly property string lockscreenPath: root.configDir + "/lockscreen-customizer.json"

    readonly property int animDuration: Tokens.reducedMotion ? 0 : Tokens.animNormal
    readonly property int roundness: (root.sidrConfigStore && root.sidrConfigStore.windowRounding !== undefined)
                                     ? Number(root.sidrConfigStore.windowRounding)
                                     : 13

    readonly property var theme: QtObject {
        readonly property string font: Tokens.fontSans
        readonly property int fontSize: Tokens.fontSizeSm
        readonly property var srPrimary: QtObject {
            readonly property var gradient: [
                [Tokens.accentMauve, 0.0],
                [Tokens.accentLavender, 1.0]
            ]
        }
    }

    readonly property var bar: QtObject {
        readonly property bool use12hFormat: Boolean(root.sidrConfigStore
                                             && root.sidrConfigStore.clockFormat
                                             && String(root.sidrConfigStore.clockFormat).indexOf("AP") >= 0)
    }

    property var customLockscreenData: null
    readonly property var customLockscreen: root.customLockscreenData !== null
                                          ? root.customLockscreenData
                                          : Object.assign({}, Defaults.data)
    property var _pendingWrite: null

    function resolveColor(c) {
        if (!c) return "transparent";
        if (typeof c === "string") {
            if (c.startsWith("#")) return Qt.color(c);
            if (LockscreenColors.availableColorNames.indexOf(c) >= 0) return LockscreenColors[c];
        }
        return c;
    }

    function _sanitize(raw) {
        const out = {};
        const keys = Object.keys(Defaults.data);
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const defVal = Defaults.data[k];
            const val = (raw && raw[k] !== undefined && raw[k] !== null) ? raw[k] : defVal;
            if (Array.isArray(defVal)) {
                out[k] = Array.isArray(val) ? val.slice() : [];
            } else if (typeof defVal === "boolean") {
                out[k] = Boolean(val);
            } else if (typeof defVal === "number") {
                const n = Number(val);
                out[k] = Number.isFinite(n) ? n : defVal;
            } else {
                out[k] = String(val);
            }
        }
        return out;
    }

    function saveCustomLockscreen(changes) {
        if (root._pendingWrite !== null) return false;
        const next = {};
        const keys = Object.keys(Defaults.data);
        const cur = root.customLockscreen;
        for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const v = (changes && changes[k] !== undefined) ? changes[k] : cur[k];
            next[k] = Array.isArray(Defaults.data[k]) ? Array.from(v || []) : v;
        }
        const validated = root._sanitize(next);
        root._pendingWrite = validated;
        root.customLockscreenData = validated;
        ensureDirProc.pendingText = JSON.stringify(validated, null, 2) + "\n";
        if (ensureDirProc.dirReady) {
            lockscreenFile.setText(ensureDirProc.pendingText);
        } else {
            ensureDirProc.running = true;
        }
        return true;
    }

    Process {
        id: ensureDirProc
        property bool dirReady: false
        property string pendingText: ""
        command: ["mkdir", "-p", root.configDir]
        running: false
        onExited: {
            ensureDirProc.dirReady = true;
            if (ensureDirProc.pendingText !== "") {
                lockscreenFile.setText(ensureDirProc.pendingText);
            } else {
                lockscreenFile.reload();
            }
        }
    }

    FileView {
        id: lockscreenFile
        path: root.lockscreenPath
        watchChanges: true
        atomicWrites: true
        printErrors: false

        onFileChanged: {
            if (root._pendingWrite === null) {
                lockscreenFile.reload();
            }
        }

        onLoaded: {
            try {
                const txt = lockscreenFile.text();
                if (txt && txt.trim() !== "") {
                    root.customLockscreenData = root._sanitize(JSON.parse(txt));
                }
            } catch (e) {
                console.warn("LockscreenConfig: parse error:", e);
            }
        }

        onLoadFailed: {
            if (root.customLockscreenData === null) {
                root.customLockscreenData = root._sanitize({});
            }
        }

        onSaved: {
            root._pendingWrite = null;
        }

        onSaveFailed: {
            root._pendingWrite = null;
        }
    }

    Component.onCompleted: {
        ensureDirProc.running = true;
    }
}
