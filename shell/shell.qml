pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "./config"
import "./themes"
import "./modules/panel"
import "./modules/launcher"
import "./modules/osd"
import "./modules/notifications"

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

    NotificationService {
        id: notifService
    }

    Variants {
        model: Quickshell.screens

        TopPanel {
            required property var modelData
            screen: modelData
            configStore: cfgStore
            notificationService: notifService
            onLauncherRequested: launcher.toggle()
            onNotificationsRequested: notifCenter.toggle()
        }
    }

    Launcher {
        id: launcher
    }

    VolumeOsd {
        id: volumeOsd
    }

    NotificationPopups {
        service: notifService
    }

    NotificationCenter {
        id: notifCenter
        service: notifService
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

        function showVolumeOsd(): void {
            volumeOsd.trigger();
        }

        function toggleNotifications(): void {
            notifCenter.toggle();
        }
    }
}
