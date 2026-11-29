pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "./config"
import "./themes"
import "./modules/settings"

ShellRoot {
    id: appRoot

    readonly property string tabTriggerPath: (Quickshell.env("HOME") || "/home/hell")
                                             + "/.cache/ai-native-shell/settings-tab.txt"

    ConfigStore {
        id: cfgStore
    }

    Binding {
        target: Tokens
        property: "reducedMotion"
        value: cfgStore.reducedMotion || cfgStore.potatoMode
    }

    Binding {
        target: Tokens
        property: "themePreset"
        value: cfgStore.themePreset
    }

    Binding {
        target: Tokens
        property: "glassOpacity"
        value: cfgStore.glassOpacity
    }

    FileView {
        id: tabTriggerFile
        path: appRoot.tabTriggerPath
        watchChanges: true
        printErrors: false
        onFileChanged: tabTriggerFile.reload()
        onLoaded: {
            const req = (tabTriggerFile.text() || "").trim();
            if (req !== "" && settingsWin.open) {
                settingsWin.showTab(req);
            }
        }
    }

    SettingsWindow {
        id: settingsWin
        configStore: cfgStore
        standaloneApp: true
        onWifiRequested: {
            Quickshell.execDetached([
                "quickshell",
                "ipc",
                "-p",
                (Quickshell.env("HOME") || "/home/hell") + "/projects/ai-native-shell/shell/shell.qml",
                "call",
                "shell",
                "toggleQuickSettings"
            ]);
        }
        onClosedRequested: Qt.quit()
    }

    Component.onCompleted: {
        const reqTab = (Quickshell.env("AI_SHELL_SETTINGS_TAB") || "").trim();
        if (reqTab !== "") {
            settingsWin.showTab(reqTab);
        } else {
            settingsWin.show();
        }
    }
}
