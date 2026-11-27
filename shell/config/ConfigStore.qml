import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: store
    visible: false

    readonly property string configPath: (Quickshell.env("HOME") || "") + "/.config/ai-native-shell/config.json"
    readonly property var defaultPinnedApps: ["kitty", "zen", "org.kde.dolphin", "btop"]

    // Validated defaults (synchronized with services/src/ai_shell/config.py)
    property bool aiEnabled: false
    property string themePreset: "mokka"       // "mokka" | "ryoku-noir" | "nord-slate"
    property bool reducedMotion: false
    property int panelHeight: 38
    property int workspaceCount: 10
    property string clockFormat: "HH:mm"
    property string barStyle: "minimal-pills"  // "minimal-pills" | "liquid"
    property bool showAiPlaceholder: true
    property bool showDesktopWidgets: true
    property bool dockAutoHide: true
    property var pinnedApps: ["kitty", "zen", "org.kde.dolphin", "btop"]
    property bool loadedFromFile: false
    property var _lastParsedRaw: ({})

    function normalizeAppId(appId) {
        if (!appId) return "";
        return String(appId).trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function isValidTheme(preset) {
        return preset === "mokka" || preset === "ryoku-noir" || preset === "nord-slate";
    }

    function isValidBarStyle(style) {
        return style === "minimal-pills" || style === "liquid";
    }

    function resetDefaults() {
        store.aiEnabled = false;
        store.themePreset = "mokka";
        store.reducedMotion = false;
        store.panelHeight = 38;
        store.workspaceCount = 10;
        store.clockFormat = "HH:mm";
        store.barStyle = "minimal-pills";
        store.showAiPlaceholder = true;
        store.showDesktopWidgets = true;
        store.dockAutoHide = true;
        store.pinnedApps = store.defaultPinnedApps.slice();
        store.loadedFromFile = false;
        store._lastParsedRaw = {};
    }

    function applyJsonText(rawText) {
        if (!rawText || rawText.trim() === "") {
            store.resetDefaults();
            return;
        }

        try {
            const parsed = JSON.parse(rawText);
            if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
                console.warn("[ConfigStore] Root config is not an object; using defaults.");
                store.resetDefaults();
                return;
            }
            if (parsed.schema_version !== undefined && parsed.schema_version !== 1) {
                console.warn("[ConfigStore] Unsupported schema_version; using defaults.");
                store.resetDefaults();
                return;
            }

            store._lastParsedRaw = parsed;
            store.aiEnabled = (typeof parsed.ai_enabled === "boolean") ? parsed.ai_enabled : false;

            const theme = (typeof parsed.theme === "object" && parsed.theme !== null) ? parsed.theme : {};
            store.themePreset = store.isValidTheme(theme.preset) ? theme.preset : "mokka";
            store.reducedMotion = (typeof theme.reduced_motion === "boolean") ? theme.reduced_motion : false;

            const panel = (typeof parsed.panel === "object" && parsed.panel !== null) ? parsed.panel : {};
            const h = panel.height;
            store.panelHeight = (typeof h === "number" && Number.isInteger(h) && h >= 24 && h <= 96) ? h : 38;

            const wsCount = panel.workspace_count;
            store.workspaceCount = (typeof wsCount === "number" && Number.isInteger(wsCount) && wsCount >= 1 && wsCount <= 10)
                                   ? wsCount : 10;

            const fmt = panel.clock_format;
            store.clockFormat = (typeof fmt === "string" && fmt.trim() !== "") ? fmt : "HH:mm";

            store.barStyle = store.isValidBarStyle(panel.bar_style) ? panel.bar_style : "minimal-pills";

            store.showAiPlaceholder = (typeof panel.show_ai_placeholder === "boolean")
                                      ? panel.show_ai_placeholder : true;
            store.showDesktopWidgets = (typeof panel.show_desktop_widgets === "boolean")
                                       ? panel.show_desktop_widgets : true;
            store.dockAutoHide = (typeof panel.dock_auto_hide === "boolean")
                                 ? panel.dock_auto_hide : true;

            if (Array.isArray(panel.pinned_apps)) {
                const cleaned = [];
                for (let i = 0; i < panel.pinned_apps.length; i++) {
                    const norm = store.normalizeAppId(panel.pinned_apps[i]);
                    if (norm !== "" && cleaned.indexOf(norm) < 0) {
                        cleaned.push(norm);
                    }
                }
                store.pinnedApps = cleaned;
            } else {
                store.pinnedApps = store.defaultPinnedApps.slice();
            }

            store.loadedFromFile = true;
        } catch (err) {
            console.warn("[ConfigStore] Malformed config.json (" + err + "); falling back to defaults.");
            store.resetDefaults();
        }
    }

    function saveConfig() {
        const baseObj = (typeof store._lastParsedRaw === "object" && store._lastParsedRaw !== null)
                        ? JSON.parse(JSON.stringify(store._lastParsedRaw))
                        : {};
        baseObj.schema_version = 1;
        baseObj.ai_enabled = store.aiEnabled;

        baseObj.theme = (typeof baseObj.theme === "object" && baseObj.theme !== null) ? baseObj.theme : {};
        baseObj.theme.preset = store.themePreset;
        baseObj.theme.reduced_motion = store.reducedMotion;

        baseObj.panel = (typeof baseObj.panel === "object" && baseObj.panel !== null) ? baseObj.panel : {};
        baseObj.panel.height = store.panelHeight;
        baseObj.panel.workspace_count = store.workspaceCount;
        baseObj.panel.clock_format = store.clockFormat;
        baseObj.panel.bar_style = store.barStyle;
        baseObj.panel.show_ai_placeholder = store.showAiPlaceholder;
        baseObj.panel.show_desktop_widgets = store.showDesktopWidgets;
        baseObj.panel.dock_auto_hide = store.dockAutoHide;
        baseObj.panel.pinned_apps = store.pinnedApps.slice();

        baseObj.safety = (typeof baseObj.safety === "object" && baseObj.safety !== null) ? baseObj.safety : {
            local_only: true,
            max_autonomous_tier: 1,
            require_confirmation_from_tier: 2,
            audit_log_enabled: true
        };

        const payload = JSON.stringify(baseObj, null, 2) + "\n";
        saveProc.command = [
            "sh",
            "-c",
            "mkdir -p \"$(dirname \"$1\")\" && printf '%s' \"$2\" > \"$1\"",
            "save-config",
            store.configPath,
            payload
        ];
        saveProc.running = true;
    }

    function setPinnedApps(nextApps) {
        const cleaned = [];
        for (let i = 0; i < nextApps.length; i++) {
            const norm = store.normalizeAppId(nextApps[i]);
            if (norm !== "" && cleaned.indexOf(norm) < 0) {
                cleaned.push(norm);
            }
        }
        store.pinnedApps = cleaned;
        store.saveConfig();
    }

    function setDockAutoHide(enabled) {
        store.dockAutoHide = !!enabled;
        store.saveConfig();
    }

    Process {
        id: saveProc
        command: ["true"]
        running: false
    }

    FileView {
        id: configFile
        path: store.configPath
        preload: true
        watchChanges: true
        printErrors: false

        onLoaded: store.applyJsonText(configFile.text())
        onFileChanged: configFile.reload()
        onLoadFailed: function(error) {
            store.resetDefaults();
        }
    }
}
