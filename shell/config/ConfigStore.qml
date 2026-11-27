import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: store
    visible: false

    readonly property string configPath: (Quickshell.env("HOME") || "") + "/.config/ai-native-shell/config.json"

    // Validated defaults (synchronized with services/src/ai_shell/config.py)
    property bool aiEnabled: false
    property bool reducedMotion: false
    property int panelHeight: 40
    property int workspaceCount: 10
    property string clockFormat: "ddd dd MMM  HH:mm"
    property bool showAiPlaceholder: true
    property bool showDesktopWidgets: true
    property bool loadedFromFile: false

    function resetDefaults() {
        store.aiEnabled = false;
        store.reducedMotion = false;
        store.panelHeight = 40;
        store.workspaceCount = 10;
        store.clockFormat = "ddd dd MMM  HH:mm";
        store.showAiPlaceholder = true;
        store.showDesktopWidgets = true;
        store.loadedFromFile = false;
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

            store.aiEnabled = (typeof parsed.ai_enabled === "boolean") ? parsed.ai_enabled : false;

            const theme = (typeof parsed.theme === "object" && parsed.theme !== null) ? parsed.theme : {};
            store.reducedMotion = (typeof theme.reduced_motion === "boolean") ? theme.reduced_motion : false;

            const panel = (typeof parsed.panel === "object" && parsed.panel !== null) ? parsed.panel : {};
            const h = panel.height;
            store.panelHeight = (typeof h === "number" && Number.isInteger(h) && h >= 24 && h <= 96) ? h : 40;

            const wsCount = panel.workspace_count;
            store.workspaceCount = (typeof wsCount === "number" && Number.isInteger(wsCount) && wsCount >= 1 && wsCount <= 10)
                                   ? wsCount : 10;

            const fmt = panel.clock_format;
            store.clockFormat = (typeof fmt === "string" && fmt.trim() !== "") ? fmt : "ddd dd MMM  HH:mm";

            store.showAiPlaceholder = (typeof panel.show_ai_placeholder === "boolean")
                                      ? panel.show_ai_placeholder : true;
            store.showDesktopWidgets = (typeof panel.show_desktop_widgets === "boolean")
                                       ? panel.show_desktop_widgets : true;
            store.loadedFromFile = true;
        } catch (err) {
            console.warn("[ConfigStore] Malformed config.json (" + err + "); falling back to defaults.");
            store.resetDefaults();
        }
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
