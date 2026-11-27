pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "./config"
import "./themes"
import "./modules/panel"
import "./modules/launcher"

ShellRoot {
    id: root

    ConfigStore {
        id: cfgStore
    }

    Binding {
        target: Tokens
        property: "reducedMotion"
        value: cfgStore.reducedMotion
    }

    Variants {
        model: Quickshell.screens

        TopPanel {
            required property var modelData
            screen: modelData
            configStore: cfgStore
            onLauncherRequested: launcher.toggle()
        }
    }

    Launcher {
        id: launcher
    }

    IpcHandler {
        target: "shell"

        function toggleLauncher(): void {
            launcher.toggle();
        }

        function openLauncher(): void {
            launcher.show();
        }

        function closeLauncher(): void {
            launcher.hide();
        }
    }
}
