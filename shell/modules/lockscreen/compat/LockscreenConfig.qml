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
    readonly property int roundness: {
        const store = root.sidrConfigStore;
        return (store && store.windowRounding !== undefined) ? Number(store.windowRounding) : 13;
    }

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
        readonly property bool use12hFormat: {
            const store = root.sidrConfigStore;
            const fmt = store ? store.clockFormat : undefined;
            return Boolean(fmt && String(fmt).indexOf("AP") >= 0);
        }
    }

    property var customLockscreenData: null
    readonly property var customLockscreen: root.customLockscreenData !== null
                                          ? root.customLockscreenData
                                          : Object.assign({}, Defaults.data)
    property var _pendingWrite: null

    function resolveColor(c, fallback) {
        if (!c) return fallback !== undefined ? fallback : "transparent";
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
        const mondKeys = ["mondClock", "mondMedia", "mondWeather", "mondTrash"];
        for (let i = 0; i < mondKeys.length; i++) {
            const mk = mondKeys[i];
            out[mk + "Scale"] = Math.max(50, Math.min(200, Math.round(out[mk + "Scale"])));
            out[mk + "X"] = out[mk + "X"] < 0 ? -1.0 : Math.max(0, Math.min(1, out[mk + "X"]));
            out[mk + "Y"] = out[mk + "Y"] < 0 ? -1.0 : Math.max(0, Math.min(1, out[mk + "Y"]));
            if (String(out[mk + "TextColor"]).trim() === "") out[mk + "TextColor"] = Defaults.data[mk + "TextColor"];
            if (String(out[mk + "AccentColor"]).trim() === "") out[mk + "AccentColor"] = Defaults.data[mk + "AccentColor"];
        }
        if (out.mondClockFontStyle !== "stencil" && out.mondClockFontStyle !== "sans") {
            out.mondClockFontStyle = "stencil";
        }
        if (out.mondWeatherUnit !== "F" && out.mondWeatherUnit !== "C") {
            out.mondWeatherUnit = "F";
        }
        if (out.mondTrashAlign !== "left" && out.mondTrashAlign !== "right") {
            out.mondTrashAlign = "right";
        }
        if (String(out.mondTrashLabel).trim() === "") {
            out.mondTrashLabel = Defaults.data.mondTrashLabel;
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
