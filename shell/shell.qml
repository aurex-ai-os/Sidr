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
import "./modules/dock"
import "./modules/quicksettings"
import "./modules/widgets"
import "./modules/capture"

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

    Binding {
        target: Tokens
        property: "themePreset"
        value: cfgStore.themePreset
    }

    NotificationService {
        id: notifService
    }

    DesktopWidgets {
        configStore: cfgStore
    }

    Variants {
        model: Quickshell.screens

        TopPanel {
            required property var modelData
            screen: modelData
            configStore: cfgStore
            notificationService: notifService
            onLauncherRequested: launcher.toggle()
            onNotificationsRequested: {
                quickSettings.hide();
                notifCenter.toggle();
            }
            onQuickSettingsRequested: {
                notifCenter.hide();
                quickSettings.toggle();
            }
            onWifiRequested: {
                notifCenter.hide();
                quickSettings.showWifi();
            }
            onAskAiRequested: {
                quickSettings.hide();
                notifCenter.hide();
                launcher.showWithQuery("ai: ");
            }
        }
    }

    Dock {
        id: dock
        configStore: cfgStore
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

    QuickSettings {
        id: quickSettings
        configStore: cfgStore
        notificationService: notifService
        onCaptureRequested: {
            quickSettings.hide();
            capturePanel.show();
        }
    }

    CapturePanel {
        id: capturePanel
    }

    IpcHandler {
        target: "shell"

        function toggleLauncher(): void {
            launcher.toggle();
        }

        function openLauncher(): void {
            launcher.show();
        }

        function openLauncherWith(prefix: string): void {
            launcher.showWithQuery(prefix || "");
        }

        function closeLauncher(): void {
            launcher.hide();
        }

        function showVolumeOsd(): void {
            volumeOsd.trigger();
        }

        function toggleNotifications(): void {
            quickSettings.hide();
            notifCenter.toggle();
        }

        function toggleQuickSettings(): void {
            notifCenter.hide();
            quickSettings.toggle();
        }

        function toggleDockAutoHide(): void {
            cfgStore.setDockAutoHide(!cfgStore.dockAutoHide);
        }

        function toggleCapture(): void {
            quickSettings.hide();
            notifCenter.hide();
            capturePanel.toggle();
        }

        function startRecord(area: string): void {
            quickSettings.hide();
            notifCenter.hide();
            capturePanel.startRecordFlow(area || "region", capturePanel.destMode);
        }

        function toggleAiOverlay(): void {
            quickSettings.hide();
            notifCenter.hide();
            if (launcher.open && launcher.activeMode === "ai") {
                launcher.hide();
            } else {
                launcher.showWithQuery("ai: ");
            }
        }
    }
}
