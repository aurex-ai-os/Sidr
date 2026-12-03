pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "./config"
import "./themes"
import "./modules/panel"
import "./modules/launcher"
import "./modules/osd"
import "./modules/notifications"
import "./modules/dock"
import "./modules/quicksettings"
import "./modules/desktop"
import "./modules/widgets"
import "./modules/capture"
import "./modules/window-controls"
import "./modules/switcher"
import "./modules/snap"
import "./modules/sound"
import "./modules/lockscreen"
import "./modules/overview"

ShellRoot {
    id: root

    property int windowSyncRevision: 0
    property bool notchPinned: false
    property bool nightLightUseHyprsunset: false
    property bool nightLightProbeDone: false
    property bool _initialRuntimeRestored: false

    function applyNightLightRuntime(enabled) {
        if (!root.nightLightProbeDone) return;
        if (root.nightLightUseHyprsunset) {
            if (enabled) {
                Quickshell.execDetached(["sh", "-c", "pgrep -x hyprsunset >/dev/null 2>&1 || setsid -f hyprsunset -t 4200 >/dev/null 2>&1"]);
            } else {
                nightLightApplyProc.command = ["pkill", "-x", "hyprsunset"];
                nightLightApplyProc.running = true;
            }
        } else {
            const home = Quickshell.env("HOME") || "/home/hell";
            const shaderVal = enabled
                ? (home + "/.config/hypr/shaders/nightlight.glsl")
                : "[[EMPTY]]";
            nightLightApplyProc.command = [
                "hyprctl",
                "eval",
                "hl.config({ decoration = { screen_shader = \"" + shaderVal + "\" } })"
            ];
            nightLightApplyProc.running = true;
        }
    }

    function syncRuntimeStateAfterReload() {
        cfgStore.applyHyprDecoration();
        if (cfgStore.nightLightEnabled || root.nightLightProbeDone) {
            root.applyNightLightRuntime(cfgStore.nightLightEnabled);
        }
        if (cfgStore.wallpaperMode === "live" && cfgStore.liveWallpaperPath !== "") {
            Quickshell.execDetached([
                (Quickshell.env("HOME") || "/home/hell") + "/.config/hypr/scripts/set-wallpaper.sh",
                "--restore"
            ]);
        }
    }

    function launchSettingsApp(tabName) {
        const script = (Quickshell.env("HOME") || "") + "/projects/ai-native-shell/scripts/open-settings.sh";
        if (tabName && tabName !== "") {
            Quickshell.execDetached([script, tabName]);
        } else {
            Quickshell.execDetached([script]);
        }
    }

    ConfigStore {
        id: cfgStore
    }

    MediaService {
        id: mediaService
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

    NotificationService {
        id: notifService
        onDndEnabledChanged: {
            if (cfgStore.loadedFromFile) {
                cfgStore.setDoNotDisturb(notifService.dndEnabled);
            } else if (cfgStore.doNotDisturb !== notifService.dndEnabled) {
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
        function onLoadedFromFileChanged() {
            if (cfgStore.loadedFromFile && !root._initialRuntimeRestored) {
                root._initialRuntimeRestored = true;
                if (notifService.dndEnabled !== cfgStore.doNotDisturb) {
                    notifService.dndEnabled = cfgStore.doNotDisturb;
                }
                if (cfgStore.clipboardHistoryEnabled) {
                    Quickshell.execDetached(["sh", "-c", "\"$HOME/.config/hypr/scripts/sidr-clip-watch.sh\""]);
                }
                root.syncRuntimeStateAfterReload();
            }
        }
        function onClipboardHistoryEnabledChanged() {
            if (cfgStore.loadedFromFile && cfgStore.clipboardHistoryEnabled) {
                Quickshell.execDetached(["sh", "-c", "\"$HOME/.config/hypr/scripts/sidr-clip-watch.sh\""]);
            }
        }
        function onNightLightEnabledChanged() {
            if (cfgStore.loadedFromFile) {
                root.applyNightLightRuntime(cfgStore.nightLightEnabled);
            }
        }
        function onCaffeineEnabledChanged() {
            if (!cfgStore.caffeineEnabled) {
                caffeineCleanupProc.running = true;
            }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event && event.name === "configreloaded") {
                hyprReloadSyncTimer.restart();
            }
        }
    }

    Timer {
        id: hyprReloadSyncTimer
        interval: 180
        repeat: false
        onTriggered: root.syncRuntimeStateAfterReload()
    }

    Process {
        id: nightLightProbeProc
        command: ["sh", "-c", "command -v hyprsunset >/dev/null 2>&1 && echo 1 || echo 0"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                root.nightLightUseHyprsunset = (text || "").trim() === "1";
                root.nightLightProbeDone = true;
                if (cfgStore.loadedFromFile && cfgStore.nightLightEnabled) {
                    root.applyNightLightRuntime(true);
                }
            }
        }
    }

    Process {
        id: nightLightApplyProc
        command: ["true"]
        running: false
    }

    Process {
        id: caffeineCleanupProc
        command: ["pkill", "-f", "[s]ystemd-inhibit.*--who=ai-native-shell"]
        running: false
    }

    // Single canonical Caffeine keep-awake inhibitor across shell reloads
    Process {
        id: caffeineProc
        command: [
            "systemd-inhibit",
            "--what=idle:sleep:handle-lid-switch",
            "--mode=block",
            "--who=ai-native-shell",
            "--why=Caffeine Keep-Awake",
            "sleep",
            "infinity"
        ]
        running: cfgStore.caffeineEnabled
    }

    DesktopCanvas {
        id: desktopCanvas
        configStore: cfgStore
        onWallpaperSettingsRequested: root.launchSettingsApp("background")
        onAiSendRequested: function(promptText) {
            dock.openAiWithPrompt(promptText);
        }
        onWebAppRemoved: function(_slug) {
            launcher.refreshWebApps();
        }
    }

    DesktopWidgets {
        configStore: cfgStore
        mediaService: mediaService
    }

    Variants {
        model: Quickshell.screens

        TopPanel {
            required property var modelData
            screen: modelData
            configStore: cfgStore
            notificationService: notifService
            windowSyncRevision: root.windowSyncRevision
            forceNotchOpen: root.notchPinned
            onLauncherRequested: launcher.toggle()
            onOverviewRequested: {
                launcher.hide();
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                snapOverlay.hideAll();
                missionControl.toggle();
            }
            onNotificationsRequested: {
                quickSettings.hide();
                soundPopover.hide();
                notifCenter.toggle();
            }
            onQuickSettingsRequested: {
                notifCenter.hide();
                soundPopover.hide();
                quickSettings.toggle();
            }
            onSettingsRequested: {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                root.launchSettingsApp("");
            }
            onSettingsBackgroundRequested: {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                root.launchSettingsApp("background");
            }
            onSettingsTabRequested: function(tabId) {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                root.launchSettingsApp(tabId);
            }
            onLockRequested: {
                launcher.hide();
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                capturePanel.hide();
                windowSwitcher.cancel(false);
                lockOverlay.lock();
            }
            onWifiRequested: {
                notifCenter.hide();
                soundPopover.hide();
                quickSettings.showWifi();
            }
            onAskAiRequested: {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                launcher.showWithQuery("ai: ");
            }
            onSendNoteToAiRequested: function(noteText) {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                const cleaned = (noteText || "").trim();
                launcher.showWithQuery(cleaned !== "" ? ("ai: " + cleaned) : "ai: ");
            }
            onSnapLayoutsRequested: function(anchorX, anchorY) {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.hide();
                snapOverlay.toggleLayouts(anchorX, anchorY);
            }
            onSoundPopoverRequested: function(expandMic) {
                quickSettings.hide();
                notifCenter.hide();
                soundPopover.toggle(expandMic);
            }
        }
    }

    Dock {
        id: dock
        configStore: cfgStore
        mediaService: mediaService
        windowSyncRevision: root.windowSyncRevision
    }

    Launcher {
        id: launcher
        configStore: cfgStore
        onLockRequested: lockOverlay.lock()
        onOverviewRequested: missionControl.toggle()
        onSettingsTabRequested: function(tabId) { root.launchSettingsApp(tabId); }
        onCaptureRegionRequested: {
            capturePanel.captureType = "screenshot";
            capturePanel.show();
        }
        onOcrRequested: {
            capturePanel.captureType = "ocr";
            capturePanel.show();
        }
        onAiAskRequested: function(promptText) {
            dock.openAiWithPrompt(promptText);
        }
        onWebAppChanged: desktopCanvas.refreshDesktopMetadata()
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
            root.launchSettingsApp("");
        }
        onLockRequested: {
            quickSettings.hide();
            lockOverlay.lock();
        }
    }

    LockScreen {
        id: lockOverlay
        configStore: cfgStore
        mediaService: mediaService
        aiPendingApproval: dock.aiPendingApproval
        aiPendingApprovalCount: dock.aiPendingApprovalCount
        aiBuddyState: dock.aiBuddyState
        aiBuddyTool: dock.aiBuddyTool
    }

    SoundPopover {
        id: soundPopover
        configStore: cfgStore
    }

    TrafficLightsOverlay {
        id: trafficLights
        configStore: cfgStore
        windowSyncRevision: root.windowSyncRevision
        suppressed: quickSettings.open || notifCenter.open || launcher.open || capturePanel.open || soundPopover.open || snapOverlay.layoutsOpen || snapOverlay.assistOpen || missionControl.open || dock.aiPopupOpen
    }

    MissionControl {
        id: missionControl
        configStore: cfgStore
    }

    SnapOverlay {
        id: snapOverlay
        configStore: cfgStore
    }

    CapturePanel {
        id: capturePanel
        onScreenFrozen: {
            launcher.hide();
            quickSettings.hide();
            notifCenter.hide();
            soundPopover.hide();
        }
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
            notifCenter.toggle();
        }

        function setDoNotDisturb(enabled: bool): void {
            const val = !!enabled;
            if (cfgStore.loadedFromFile) {
                cfgStore.setDoNotDisturb(val);
            } else {
                cfgStore.doNotDisturb = val;
            }
            if (notifService.dndEnabled !== val) {
                notifService.dndEnabled = val;
            }
            if (val) {
                notifService.activePopups = [];
            }
        }

        function setNightLight(enabled: bool): void {
            const val = !!enabled;
            if (cfgStore.loadedFromFile) {
                cfgStore.setNightLightEnabled(val);
            } else {
                cfgStore.nightLightEnabled = val;
            }
        }

        function toggleQuickSettings(): void {
            notifCenter.hide();
            quickSettings.toggle();
        }

        function openSettings(): void {
            quickSettings.hide();
            notifCenter.hide();
            root.launchSettingsApp("");
        }

        function toggleDockAutoHide(): void {
            cfgStore.setDockAutoHide(!cfgStore.dockAutoHide);
        }

        function toggleWidgetEditMode(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            if (!cfgStore.showDesktopWidgets) {
                cfgStore.showDesktopWidgets = true;
                cfgStore.saveConfig();
            }
            cfgStore.widgetEditMode = !cfgStore.widgetEditMode;
            cfgStore.widgetActionName = cfgStore.widgetEditMode ? "editOn" : "editOff";
            cfgStore.widgetActionSeq = cfgStore.widgetActionSeq + 1;
        }

        function resetDesktopLayouts(): void {
            cfgStore.resetWidgetLayout();
            cfgStore.resetDesktopLayout();
        }

        function toggleMusicPopup(): void {
            dock.toggleMusicPopup();
        }

        function toggleSoundPopover(expandMic: bool): void {
            quickSettings.hide();
            notifCenter.hide();
            soundPopover.toggle(expandMic);
        }

        function toggleSnapLayouts(): void {
            quickSettings.hide();
            notifCenter.hide();
            snapOverlay.toggleLayouts();
        }

        function toggleCapture(): void {
            if (capturePanel.open) {
                capturePanel.hide();
            } else {
                capturePanel.toggle("screenshot");
            }
        }

        function openCapture(mode: string): void {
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
            launcher.hide();
            soundPopover.hide();
            dock.toggleAiPopup();
        }

        function openAiOverlayWith(noteText: string): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            soundPopover.hide();
            dock.openAiWithPrompt((noteText || "").trim());
        }

        function handleAiAgentEvent(payloadJson: string): void {
            dock.handleAiAgentEvent(payloadJson || "{}");
        }

        function altTabNext(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            windowSwitcher.openOrStep(1);
        }

        function altTabPrev(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            windowSwitcher.openOrStep(-1);
        }

        function altTabStartPrev(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            windowSwitcher.startReverse();
        }

        function altTabUp(): void {
            windowSwitcher.stepRow(-1);
        }

        function altTabDown(): void {
            windowSwitcher.stepRow(1);
        }

        function altTabConfirm(): void {
            windowSwitcher.confirm(false);
        }

        function altTabCancel(): void {
            windowSwitcher.cancel(false);
        }

        function toggleOverview(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            soundPopover.hide();
            snapOverlay.hideAll();
            capturePanel.hide();
            windowSwitcher.cancel(false);
            missionControl.toggle();
        }

        function openOverview(): void {
            quickSettings.hide();
            notifCenter.hide();
            launcher.hide();
            soundPopover.hide();
            snapOverlay.hideAll();
            capturePanel.hide();
            windowSwitcher.cancel(false);
            missionControl.show();
        }

        function closeOverview(): void {
            missionControl.hide();
        }

        function setNotchOpen(openState: bool): void {
            root.notchPinned = !!openState;
        }

        function toggleNotch(): void {
            root.notchPinned = !root.notchPinned;
        }

        function syncWindowState(): void {
            root.windowSyncRevision++;
        }

        function dockTargetFor(spec: string): string {
            return dock.targetPointForSpec(spec);
        }

        function lockScreen(): void {
            launcher.hide();
            quickSettings.hide();
            notifCenter.hide();
            soundPopover.hide();
            capturePanel.hide();
            missionControl.hide();
            windowSwitcher.cancel(false);
            lockOverlay.lock();
        }
    }
}
