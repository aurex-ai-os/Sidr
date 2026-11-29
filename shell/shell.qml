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
import "./modules/settings"
import "./modules/window-controls"
import "./modules/switcher"
import "./modules/snap"
import "./modules/sound"
import "./modules/lockscreen"

ShellRoot {
    id: root

    property int windowSyncRevision: 0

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

    Binding {
        target: Tokens
        property: "glassOpacity"
        value: cfgStore.glassOpacity
    }

    NotificationService {
        id: notifService
        onDndEnabledChanged: {
            if (cfgStore.doNotDisturb !== notifService.dndEnabled) {
                cfgStore.doNotDisturb = notifService.dndEnabled;
            }
        }
    }

    Connections {
        target: cfgStore
        function onDoNotDisturbChanged() {
            if (notifService.dndEnabled !== cfgStore.doNotDisturb) {
                notifService.dndEnabled = cfgStore.doNotDisturb;
                if (notifService.dndEnabled) {
                    notifService.activePopups = [];
                }
            }
        }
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
            windowSyncRevision: root.windowSyncRevision
            onLauncherRequested: launcher.toggle()
            onNotificationsRequested: {
                quickSettings.hide();
                settingsWin.hide();
                soundPopover.hide();
                notifCenter.toggle();
            }
            onQuickSettingsRequested: {
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                quickSettings.toggle();
            }
            onSettingsRequested: {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                settingsWin.toggle();
            }
            onSettingsBackgroundRequested: {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                settingsWin.showTab("background");
            }
            onLockRequested: {
                launcher.hide();
                quickSettings.hide();
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                capturePanel.hide();
                windowSwitcher.cancel(false);
                lockOverlay.lock();
            }
            onWifiRequested: {
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                quickSettings.showWifi();
            }
            onAskAiRequested: {
                quickSettings.hide();
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                launcher.showWithQuery("ai: ");
            }
            onSendNoteToAiRequested: function(noteText) {
                quickSettings.hide();
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                const cleaned = (noteText || "").trim();
                launcher.showWithQuery(cleaned !== "" ? ("ai: " + cleaned) : "ai: ");
            }
            onSnapLayoutsRequested: function(anchorX, anchorY) {
                quickSettings.hide();
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.hide();
                snapOverlay.toggleLayouts(anchorX, anchorY);
            }
            onSoundPopoverRequested: function(expandMic) {
                quickSettings.hide();
                notifCenter.hide();
                settingsWin.hide();
                soundPopover.toggle(expandMic);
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
        configStore: cfgStore
    }

    NotificationPopups {
        service: notifService
        configStore: cfgStore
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
        onSettingsRequested: {
            quickSettings.hide();
            settingsWin.show();
        }
        onLockRequested: {
            quickSettings.hide();
            lockOverlay.lock();
        }
    }

    LockScreen {
        id: lockOverlay
        configStore: cfgStore
    }

    SettingsWindow {
        id: settingsWin
        configStore: cfgStore
        onWifiRequested: quickSettings.showWifi()
    }

    SoundPopover {
        id: soundPopover
        configStore: cfgStore
    }

    TrafficLightsOverlay {
        id: trafficLights
        configStore: cfgStore
        windowSyncRevision: root.windowSyncRevision
        suppressed: settingsWin.open || quickSettings.open || notifCenter.open || launcher.open || capturePanel.open || soundPopover.open || snapOverlay.layoutsOpen || snapOverlay.assistOpen
    }

    SnapOverlay {
        id: snapOverlay
        configStore: cfgStore
    }

    CapturePanel {
        id: capturePanel
    }

    WindowSwitcher {
        id: windowSwitcher
        configStore: cfgStore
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
            settingsWin.hide();
            notifCenter.toggle();
        }

        function toggleQuickSettings(): void {
            notifCenter.hide();
            settingsWin.hide();
            quickSettings.toggle();
        }

        function toggleSettings(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.toggle();
        }

        function openSettings(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.show();
        }

        function closeSettings(): void {
            settingsWin.hide();
        }

        function toggleDockAutoHide(): void {
            cfgStore.setDockAutoHide(!cfgStore.dockAutoHide);
        }

        function toggleMusicPopup(): void {
            dock.toggleMusicPopup();
        }

        function toggleSoundPopover(expandMic: bool): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            soundPopover.toggle(expandMic);
        }

        function toggleSnapLayouts(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            snapOverlay.toggleLayouts();
        }

        function toggleCapture(): void {
            quickSettings.hide();
            notifCenter.hide();
            capturePanel.toggle("screenshot");
        }

        function openCapture(mode: string): void {
            quickSettings.hide();
            notifCenter.hide();
            capturePanel.toggle(mode || "screenshot");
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

        function openAiOverlayWith(noteText: string): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            soundPopover.hide();
            const cleaned = (noteText || "").trim();
            launcher.showWithQuery(cleaned !== "" ? ("ai: " + cleaned) : "ai: ");
        }

        function altTabNext(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            launcher.hide();
            windowSwitcher.openOrStep(1);
        }

        function altTabPrev(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            launcher.hide();
            windowSwitcher.openOrStep(-1);
        }

        function altTabStartPrev(): void {
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            launcher.hide();
            windowSwitcher.startReverse();
        }

        function altTabConfirm(): void {
            windowSwitcher.confirm(false);
        }

        function altTabCancel(): void {
            windowSwitcher.cancel(false);
        }

        function syncWindowState(): void {
            root.windowSyncRevision++;
        }

        function lockScreen(): void {
            launcher.hide();
            quickSettings.hide();
            notifCenter.hide();
            settingsWin.hide();
            soundPopover.hide();
            capturePanel.hide();
            windowSwitcher.cancel(false);
            lockOverlay.lock();
        }
    }
}
