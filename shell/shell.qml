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
import "./modules/display"
import "./modules/kdeconnect"
import "./modules/bluetooth"
import "./modules/parcel"
import "./modules/store"
import "./modules/companion"
import "./modules/onboarding"
import "./modules/updates"

ShellRoot {
    id: root

    property int windowSyncRevision: 0
    property bool notchPinned: false
    property int requestedNotchTab: -1
    property bool notchExpanded: false
    property int notchExpandedHeight: 0
    property bool nightLightUseHyprsunset: false
    property bool nightLightProbeDone: false
    property bool _initialRuntimeRestored: false
    property bool _updateCheckForceNotify: false
    property bool _updateCheckIsStartup: false
    property bool _startupUpdateRetried: false
    property string _sessionNotifiedUpdateKey: ""
    property bool _updateInstallBusy: false
    property string _pendingUpdateTarget: ""
    readonly property string updaterScriptPath: Tokens.repoRoot + "/scripts/sidr-updater.py"
    readonly property string reloadShellScriptPath: Tokens.repoRoot + "/integrations/hyprland/scripts/reload-shell.sh"
    readonly property string ricelinWallpaperScript: Tokens.repoRoot + "/scripts/ricelin/wallpaper.sh"
    readonly property string ricelinWallcolorsScript: Tokens.repoRoot + "/scripts/ricelin/wallcolors.py"
    readonly property bool isRicelinMode: cfgStore.barStyle === "ricelin"
    property bool _ricelinModeActive: false

    function applyNightLightRuntime(enabled) {
        brightnessService.applyNightLight(enabled);
    }

    function closeNativePanelPopovers() {
        quickSettings.hide();
        root.notchPinned = false;
        soundPopover.hide();
        bluetoothPopover.hide();
        parcelPopover.hide();
        powerPopover.hide();
        snapOverlay.hideAll();
    }

    function seedRicelinWallpaper(forceIfDiffers) {
        const curWp = (cfgStore.wallpaperMode === "live" && cfgStore.liveWallpaperPath && cfgStore.liveWallpaperPath.trim() !== "")
                      ? cfgStore.liveWallpaperPath.trim()
                      : (cfgStore.wallpaperPath || "").trim();
        const script = ""
            + "import json, os, subprocess, sys\n"
            + "from pathlib import Path\n"
            + "cur_wp, wp_sh, wc_py, force = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == '1'\n"
            + "state = Path(os.environ.get('XDG_STATE_HOME') or str(Path.home() / '.local/state'))\n"
            + "cache = Path(os.environ.get('XDG_CACHE_HOME') or str(Path.home() / '.cache'))\n"
            + "state.mkdir(parents=True, exist_ok=True)\n"
            + "wp_file = state / 'ricelin-wallpaper'\n"
            + "existing = wp_file.read_text(errors='ignore').strip() if wp_file.is_file() else ''\n"
            + "palette_mode = 'static'\n"
            + "flags_p = state / 'ricelin' / 'flags.json'\n"
            + "if flags_p.is_file():\n"
            + "    try:\n"
            + "        palette_mode = json.loads(flags_p.read_text()).get('paletteMode', 'static')\n"
            + "    except Exception:\n"
            + "        pass\n"
            + "cur_ok = bool(cur_wp) and Path(cur_wp).is_file()\n"
            + "ext_ok = bool(existing) and Path(existing).is_file()\n"
            + "should_seed = cur_ok and ((not ext_ok) or (force and existing != cur_wp))\n"
            + "if should_seed:\n"
            + "    wp_file.write_text(cur_wp + '\\n')\n"
            + "    if Path(wp_sh).is_file():\n"
            + "        subprocess.run(['bash', wp_sh, 'set', cur_wp], check=False)\n"
            + "    elif palette_mode == 'dynamic' and Path(wc_py).is_file():\n"
            + "        subprocess.run(['python3', wc_py, cur_wp], check=False)\n"
            + "elif palette_mode == 'dynamic' and Path(wc_py).is_file():\n"
            + "    target = cur_wp if (force and cur_ok) else (existing if ext_ok else (cur_wp if cur_ok else ''))\n"
            + "    if target and (force or not (cache / 'ricelin' / 'colors.json').is_file()):\n"
            + "        subprocess.run(['python3', wc_py, target], check=False)\n";
        ricelinWallpaperSyncProc.command = [
            "python3", "-c", script,
            curWp,
            root.ricelinWallpaperScript,
            root.ricelinWallcolorsScript,
            forceIfDiffers ? "1" : "0"
        ];
        ricelinWallpaperSyncProc.running = false;
        ricelinWallpaperSyncProc.running = true;
    }

    onIsRicelinModeChanged: {
        if (!cfgStore.loadedFromFile || !root._initialRuntimeRestored) return;
        if (root.isRicelinMode === root._ricelinModeActive) return;
        root._ricelinModeActive = root.isRicelinMode;
        if (root.isRicelinMode) {
            nativeRestoreTimer.stop();
            root.closeNativePanelPopovers();
            root.seedRicelinWallpaper(true);
        } else {
            nativeRestoreTimer.restart();
            Quickshell.execDetached([
                (Quickshell.env("HOME") || "/home/hell") + "/.config/hypr/scripts/set-wallpaper.sh",
                "--restore"
            ]);
        }
    }

    function syncRuntimeStateAfterReload() {
        root.applyNightLightRuntime(cfgStore.nightLightEnabled);
        if (root.isRicelinMode) {
            if (ricelinLoader.item && typeof ricelinLoader.item.applyHyprVisualAccents === "function") {
                ricelinLoader.item.applyHyprVisualAccents();
            }
            return;
        }
        cfgStore.applyHyprDecoration();
        if (cfgStore.wallpaperMode === "live" && cfgStore.liveWallpaperPath !== "") {
            Quickshell.execDetached([
                (Quickshell.env("HOME") || "/home/hell") + "/.config/hypr/scripts/set-wallpaper.sh",
                "--restore"
            ]);
        }
    }

    property string requestedStoreSection: "home"

    function openStore(section) {
        root.requestedStoreSection = (section && section !== "") ? String(section) : "home";
        storeLoader.setSource("modules/store/StoreWindow.qml", {
            configStore: cfgStore,
            activeSection: root.requestedStoreSection
        });
        storeLoader.active = true;
    }

    function toggleStore() {
        if (storeLoader.active) {
            storeLoader.active = false;
        } else {
            root.openStore("home");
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

    function checkForUpdates(forceNotify, isStartup) {
        if (updateCheckProc.running || root._updateInstallBusy) return;
        root._updateCheckForceNotify = !!forceNotify;
        root._updateCheckIsStartup = !!isStartup;
        updateCheckProc._rawOut = "";
        updateCheckProc.running = true;
    }

    function installShellUpdate(targetRef, stashDirty) {
        if (root._updateInstallBusy || updateInstallProc.running) return;
        root._updateInstallBusy = true;
        updateNotifier.installing = true;
        root._pendingUpdateTarget = String(targetRef || "");
        const args = ["python3", root.updaterScriptPath, "install"];
        if (root._pendingUpdateTarget !== "") {
            args.push("--target");
            args.push(root._pendingUpdateTarget);
        }
        if (stashDirty) {
            args.push("--stash-dirty");
        }
        if (cfgStore.updatesSyncConfig) {
            args.push("--sync-config");
        }
        updateInstallProc._rawOut = "";
        updateInstallProc.command = args;
        updateInstallProc.running = true;
    }

    function notifyUpdateFromPayload(res, forceNotify, isStartup) {
        if (!res) return;
        if (isStartup && !res.ok && !res.updateAvailable) {
            if (!root._startupUpdateRetried) {
                root._startupUpdateRetried = true;
                startupUpdateRetryTimer.restart();
            }
            return;
        }
        if (!res.ok || !res.updateAvailable) {
            if (res.ok && !res.updateAvailable) {
                updateNotifier.open = false;
                updateNotifier.payload = null;
            }
            return;
        }

        const updateKey = String(res.updateKey || res.remoteSha || "update");
        const remindOnStartup = cfgStore.updatesRemindOnStartup;
        const isNewInSession = updateKey !== root._sessionNotifiedUpdateKey;
        let shouldNotify = false;
        if (forceNotify) {
            shouldNotify = true;
        } else if (isStartup) {
            shouldNotify = remindOnStartup ? true : !!res.isNewUnnotifiedUpdate;
        } else {
            shouldNotify = isNewInSession && (remindOnStartup || !!res.isNewUnnotifiedUpdate);
        }
        if (!shouldNotify) return;

        root._sessionNotifiedUpdateKey = updateKey;
        const isDemo = !!res._demoPreview;
        const targetRef = String(res.recommendedTarget || "");
        const versionLabel = String(res.remoteVersion || (res.newerRelease && res.newerRelease.tag) || "New");
        const behind = Number(res.behindCount || 0);
        const subject = String(res.remoteSubject || (res.newerRelease && res.newerRelease.name) || "");
        const changelogLines = Array.isArray(res.changelogLines) ? res.changelogLines : [];
        let bodyText = "";
        if (changelogLines.length > 0) {
            const topLines = changelogLines.slice(0, 3);
            const headline = behind > 0
                             ? (behind + " new commit" + (behind === 1 ? "" : "s") + " on GitHub")
                             : (res.newerRelease && res.newerRelease.tag ? ("Release " + res.newerRelease.tag) : "New update ready");
            bodyText = headline + "\n• " + topLines.join("\n• ");
            if (behind > topLines.length) {
                bodyText += "\n+" + (behind - topLines.length) + " more in Update card";
            }
        } else if (behind > 0) {
            bodyText = behind + " new commit" + (behind === 1 ? "" : "s") + " on GitHub";
            if (res.whatsNewSummary) bodyText += " · " + String(res.whatsNewSummary);
            else if (subject !== "") bodyText += " · " + subject;
        } else if (res.newerRelease && res.newerRelease.tag) {
            bodyText = "New release " + res.newerRelease.tag + " is ready to install.";
        } else {
            bodyText = String(res.statusMessage || "A new Sidr update is available.");
        }

        if (!isDemo && res.updateKey && res.updateKey !== "") {
            updateMarkNotifiedProc.command = [
                "python3",
                root.updaterScriptPath,
                "mark-notified",
                "--key",
                String(res.updateKey)
            ];
            updateMarkNotifiedProc.running = false;
            updateMarkNotifiedProc.running = true;
        }

        updateNotifier.payload = res;
        updateNotifier.installing = root._updateInstallBusy;
        updateNotifier.open = true;

        notifService.pushInternalNotification({
            appName: "Sidr Updater",
            appIcon: "sidr",
            summary: "Sidr Update Available (" + versionLabel + ")",
            body: bodyText,
            timeoutMs: 12000,
            actions: [
                {
                    identifier: "install",
                    text: "Install Update",
                    invoke: function() {
                        if (isDemo) {
                            root.launchSettingsApp("updates");
                        } else {
                            root.installShellUpdate(targetRef, false);
                        }
                    }
                },
                {
                    identifier: "details",
                    text: "View in Settings",
                    invoke: function() { root.launchSettingsApp("updates"); }
                }
            ]
        });
    }

    ConfigStore {
        id: cfgStore
    }

    MediaService {
        id: mediaService
    }

    KdeConnectService {
        id: kdeConnectService
    }

    BluetoothService {
        id: bluetoothService
    }

    ParcelService {
        id: parcelService
    }

    BrightnessService {
        id: brightnessService
        nightLightEnabled: cfgStore.nightLightEnabled
    }

    PowerService {
        id: powerService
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
        property: "appearanceMode"
        value: cfgStore.appearanceMode
    }

    Binding {
        target: Tokens
        property: "accentColor"
        value: cfgStore.themeAccentColor
    }

    Binding {
        target: Tokens
        property: "paletteOverrides"
        value: cfgStore.themePaletteOverrides
    }

    Binding {
        target: Tokens
        property: "wallpaperColorSync"
        value: cfgStore.themeWallpaperSync
    }

    Binding {
        target: Tokens
        property: "iconPreset"
        value: cfgStore.themeIconPreset
    }

    Binding {
        target: Tokens
        property: "iconTintMode"
        value: cfgStore.themeIconTintMode
    }

    Binding {
        target: Tokens
        property: "iconTintColor"
        value: cfgStore.themeIconTintColor
    }

    Binding {
        target: Tokens
        property: "glassOpacity"
        value: cfgStore.glassOpacity
    }

    NotificationService {
        id: notifService
        configStore: cfgStore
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
                root._ricelinModeActive = root.isRicelinMode;
                if (notifService.dndEnabled !== cfgStore.doNotDisturb) {
                    notifService.dndEnabled = cfgStore.doNotDisturb;
                }
                if (cfgStore.clipboardHistoryEnabled) {
                    Quickshell.execDetached(["sh", "-c", "\"$HOME/.config/hypr/scripts/sidr-clip-watch.sh\""]);
                }
                if (root.isRicelinMode) {
                    root.seedRicelinWallpaper(false);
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
        onTriggered: {
            root.syncRuntimeStateAfterReload();
            if (!singleBarEnforceProc.running) {
                singleBarEnforceProc.running = true;
            }
        }
    }

    // Enforce strictly one visible Sidr bar/shell instance and prune conflicting bars/tabs
    Process {
        id: singleBarEnforceProc
        command: [
            "sh", "-c",
            "pkill -x waybar 2>/dev/null || true; "
            + "pkill -x swaync 2>/dev/null || true; "
            + "pkill -x swaync-client 2>/dev/null || true; "
            + "pids=$(pgrep -a -x quickshell 2>/dev/null | awk '/shell\\.qml/ {print $1}' | sort -n || true); "
            + "cnt=$(printf '%s\\n' \"$pids\" | grep -c . || true); "
            + "if [ \"$cnt\" -gt 1 ]; then "
            + "  keep=$(printf '%s\\n' \"$pids\" | grep . | tail -n1); "
            + "  for p in $pids; do [ -n \"$p\" ] && [ \"$p\" != \"$keep\" ] && kill -TERM \"$p\" 2>/dev/null || true; done; "
            + "  sleep 0.25; "
            + "  for p in $pids; do [ -n \"$p\" ] && [ \"$p\" != \"$keep\" ] && kill -0 \"$p\" 2>/dev/null && kill -KILL \"$p\" 2>/dev/null || true; done; "
            + "fi"
        ]
        running: true
    }

    Timer {
        id: singleBarWatchdogTimer
        interval: 6000
        repeat: false
        running: true
        onTriggered: {
            if (!singleBarEnforceProc.running) {
                singleBarEnforceProc.running = true;
            }
        }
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

    Timer {
        id: nativeRestoreTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (!root.isRicelinMode) {
                cfgStore.applyHyprDecoration();
                cfgStore.applyThemeBorderSync();
            }
        }
    }

    Process {
        id: ricelinWallpaperSyncProc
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

    // Background GitHub Update Checker & Every-Startup Notifier
    Timer {
        id: startupUpdateTimer
        interval: 12000
        repeat: false
        running: cfgStore.loadedFromFile && cfgStore.updatesAutoCheck
        onTriggered: root.checkForUpdates(false, true)
    }

    Timer {
        id: startupUpdateRetryTimer
        interval: 30000
        repeat: false
        onTriggered: root.checkForUpdates(false, true)
    }

    Timer {
        id: periodicUpdateTimer
        interval: 7200000
        repeat: true
        running: cfgStore.loadedFromFile && cfgStore.updatesAutoCheck
        onTriggered: root.checkForUpdates(false, false)
    }

    Timer {
        id: updateReloadTimer
        interval: 1200
        repeat: false
        onTriggered: Quickshell.execDetached([
            "sh", "-c", "setsid -f \"$1\" >/dev/null 2>&1", "reload-shell", root.reloadShellScriptPath
        ])
    }

    Process {
        id: updateCheckProc
        property string _rawOut: ""
        command: ["python3", root.updaterScriptPath, "check"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: updateCheckProc._rawOut = (text || "").trim()
        }
        onExited: function(_code) {
            const raw = updateCheckProc._rawOut;
            updateCheckProc._rawOut = "";
            const force = root._updateCheckForceNotify;
            const isStartup = root._updateCheckIsStartup;
            root._updateCheckForceNotify = false;
            root._updateCheckIsStartup = false;
            if (raw === "") return;
            try {
                const res = JSON.parse(raw);
                root.notifyUpdateFromPayload(res, force, isStartup);
            } catch (_e) {}
        }
    }

    Process {
        id: updateMarkNotifiedProc
        command: ["true"]
        running: false
    }

    Process {
        id: updateInstallProc
        property string _rawOut: ""
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: updateInstallProc._rawOut = (text || "").trim()
        }
        onExited: function(_code) {
            root._updateInstallBusy = false;
            updateNotifier.installing = false;
            const targetRef = root._pendingUpdateTarget;
            root._pendingUpdateTarget = "";
            let res = null;
            try {
                res = JSON.parse(updateInstallProc._rawOut || "{}");
            } catch (_e) {
                res = null;
            }
            updateInstallProc._rawOut = "";

            if (res && res.ok) {
                updateNotifier.open = false;
                updateNotifier.payload = null;
                const autoReload = cfgStore.updatesAutoReload;
                notifService.pushInternalNotification({
                    appName: "Sidr Updater",
                    appIcon: "sidr",
                    summary: "Sidr Update Installed",
                    body: String(res.message || "Update installed cleanly.")
                          + (autoReload ? " Reloading shell…" : ""),
                    timeoutMs: 8000,
                    actions: autoReload ? [] : [
                        {
                            identifier: "reload",
                            text: "Reload Shell",
                            invoke: function() {
                                Quickshell.execDetached([
                                    "sh", "-c", "setsid -f \"$1\" >/dev/null 2>&1",
                                    "reload-shell", root.reloadShellScriptPath
                                ]);
                            }
                        }
                    ]
                });
                if (autoReload) {
                    updateReloadTimer.restart();
                }
            } else if (res && res.needsStash) {
                notifService.pushInternalNotification({
                    appName: "Sidr Updater",
                    appIcon: "sidr",
                    summary: "Local Changes Detected",
                    body: "Working tree has " + String(res.dirtyCount || "local")
                          + " uncommitted change(s). Stash them and install?",
                    timeoutMs: 14000,
                    actions: [
                        {
                            identifier: "stash_install",
                            text: "Stash & Install",
                            invoke: function() { root.installShellUpdate(targetRef, true); }
                        },
                        {
                            identifier: "open_updates",
                            text: "Open Updates",
                            invoke: function() { root.launchSettingsApp("updates"); }
                        }
                    ]
                });
            } else {
                notifService.pushInternalNotification({
                    appName: "Sidr Updater",
                    appIcon: "sidr",
                    summary: "Sidr Update Failed",
                    body: String((res && res.message) ? res.message : "Could not apply update."),
                    critical: true,
                    timeoutMs: 12000,
                    actions: [
                        {
                            identifier: "open_updates",
                            text: "Open Updates",
                            invoke: function() { root.launchSettingsApp("updates"); }
                        }
                    ]
                });
            }
        }
    }

    DesktopCanvas {
        id: desktopCanvas
        configStore: cfgStore
        onWallpaperSettingsRequested: root.launchSettingsApp("background")
        onAiSendRequested: function(promptText) {
            if (dockLoader.item) dockLoader.item.openAiWithPrompt(promptText);
        }
        onWebAppRemoved: function(_slug) {
            launcher.refreshWebApps();
        }
    }

    DesktopWidgets {
        configStore: cfgStore
        mediaService: mediaService
    }

    Loader {
        id: topPanelLoader
        active: !root.isRicelinMode
        onActiveChanged: {
            if (!active) {
                root.notchPinned = false;
                root.notchExpanded = false;
                root.notchExpandedHeight = 0;
            }
        }
        sourceComponent: Component {
            Variants {
                model: Quickshell.screens

                TopPanel {
                    required property var modelData
                    screen: modelData
                    configStore: cfgStore
                    notificationService: notifService
                    kdeConnectService: kdeConnectService
                    bluetoothService: bluetoothService
                    parcelService: parcelService
                    brightnessService: brightnessService
                    powerService: powerService
                    windowSyncRevision: root.windowSyncRevision
                    forceNotchOpen: root.notchPinned
                    requestedNotchTab: root.requestedNotchTab
                    onNotchStateChanged: function(expanded, expandedHeight) {
                        root.notchExpanded = expanded;
                        root.notchExpandedHeight = expandedHeight;
                    }
                    onPinnedStateChanged: function(pinned) {
                        root.notchPinned = pinned;
                    }
                    onLauncherRequested: launcher.toggle()
                    onOverviewRequested: {
                        launcher.hide();
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.hide();
                        displayModeSwitcher.close();
                        snapOverlay.hideAll();
                        missionControl.toggle();
                    }
                    onNotificationsRequested: {
                        quickSettings.hide();
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.hide();
                        root.notchPinned = !root.notchPinned;
                        if (root.notchPinned) {
                            notifService.markAllRead();
                        }
                    }
                    onQuickSettingsRequested: {
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.hide();
                        quickSettings.toggle();
                    }
                    onSettingsRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        root.launchSettingsApp("");
                    }
                    onSettingsBackgroundRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        root.launchSettingsApp("background");
                    }
                    onSettingsTabRequested: function(tabId) {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        root.launchSettingsApp(tabId);
                    }
                    onLockRequested: {
                        launcher.hide();
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.hide();
                        displayModeSwitcher.close();
                        capturePanel.hide();
                        windowSwitcher.cancel(false);
                        lockOverlay.lock();
                    }
                    onWifiRequested: {
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        powerPopover.hide();
                        quickSettings.showWifi();
                    }
                    onBluetoothRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        bluetoothPopover.toggle();
                    }
                    onAskAiRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        launcher.showWithQuery("ai: ");
                    }
                    onSendNoteToAiRequested: function(noteText) {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        const cleaned = (noteText || "").trim();
                        launcher.showWithQuery(cleaned !== "" ? ("ai: " + cleaned) : "ai: ");
                    }
                    onSnapLayoutsRequested: function(anchorX, anchorY) {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        powerPopover.hide();
                        snapOverlay.toggleLayouts(anchorX, anchorY);
                    }
                    onSoundPopoverRequested: function(expandMic) {
                        quickSettings.hide();
                        root.notchPinned = false;
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.hide();
                        soundPopover.toggle(expandMic);
                    }
                    onParcelRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        powerPopover.hide();
                        parcelPopover.toggle();
                    }
                    onPowerRequested: {
                        quickSettings.hide();
                        root.notchPinned = false;
                        soundPopover.hide();
                        bluetoothPopover.hide();
                        parcelPopover.hide();
                        powerPopover.toggle();
                    }
                }
            }
        }
    }

    Loader {
        id: dockLoader
        active: true
        sourceComponent: Component {
            Dock {
                configStore: cfgStore
                mediaService: mediaService
                windowSyncRevision: root.windowSyncRevision
                onAiScreenAnnotationRequested: function(payload) {
                    screenAnnotationOverlay.handleEvent(payload);
                }
            }
        }
    }

    Loader {
        id: ricelinLoader
        active: root.isRicelinMode
        source: "ricelin/RicelinRoot.qml"
        onLoaded: {
            if (!item) return;
            item.configStore = cfgStore;
            item.notifService = notifService;
        }
    }

    Connections {
        target: ricelinLoader.item
        ignoreUnknownSignals: true
        function onRequestBarStyle(style) {
            if (cfgStore.isValidBarStyle(style)) {
                cfgStore.setBarStyle(style);
            }
        }
        function onRequestOpenNativeSettings() {
            root.launchSettingsApp("");
        }
    }

    ScreenAnnotationOverlay {
        id: screenAnnotationOverlay
        configStore: cfgStore
        onPenRegionCaptured: function(geom) {
            cursorAskBar.open = true;
            Quickshell.execDetached([
                Tokens.repoRoot + "/scripts/sidr",
                "desktop",
                "ocr",
                "--geometry",
                geom
            ]);
        }
    }

    SidrCompanionStage {
        id: companionStage
        configStore: cfgStore
        buddyState: dockLoader.item ? dockLoader.item.aiBuddyState : "idle"
        toolName: dockLoader.item ? dockLoader.item.aiBuddyTool : ""
        sidebarOpen: cfgStore.aiGameModeSidebar
        onToggleAskRequested: cursorAskBar.open = !cursorAskBar.open
        onTogglePanelRequested: companionPanel.open = !companionPanel.open
        onQuickVoiceRequested: Quickshell.execDetached([
            Tokens.repoRoot + "/scripts/sidr",
            "voice",
            "ptt"
        ])
        onQuickScreenRequested: screenAnnotationOverlay.penMode = true
    }

    SidrCompanionPanel {
        id: companionPanel
        configStore: cfgStore
        onRequestAskBar: cursorAskBar.open = true
        onRequestSidebar: companionStage.sidebarOpen = !companionStage.sidebarOpen
        onRequestPenLasso: screenAnnotationOverlay.penMode = true
        onRequestOnboarding: onboardingWizard.open = true
    }

    CursorAskBar {
        id: cursorAskBar
        configStore: cfgStore
        onRequestPenLasso: screenAnnotationOverlay.penMode = true
        onScreenAnnotationRequested: function(payload) {
            screenAnnotationOverlay.handleEvent(payload);
        }
        onOpenInDockRequested: function(promptText) {
            cursorAskBar.open = false;
            if (dockLoader.item) dockLoader.item.openAiWithPrompt(promptText);
        }
    }

    AgentCornerOverlay {
        id: agentCornerOverlay
    }

    RemindersOverlay {
        id: remindersOverlay
    }

    UpdateNotifierOverlay {
        id: updateNotifier
        configStore: cfgStore
        onInstallRequested: function(targetRef) {
            if (updateNotifier.payload && updateNotifier.payload._demoPreview) {
                updateNotifier.open = false;
                root.launchSettingsApp("updates");
            } else {
                root.installShellUpdate(targetRef, false);
            }
        }
        onViewSettingsRequested: {
            updateNotifier.open = false;
            root.launchSettingsApp("updates");
        }
        onDismissRequested: {
            updateNotifier.open = false;
        }
    }

    OnboardingWizard {
        id: onboardingWizard
        configStore: cfgStore
    }

    Launcher {
        id: launcher
        configStore: cfgStore
        onLockRequested: lockOverlay.lock()
        onOverviewRequested: missionControl.toggle()
        onDisplayModeRequested: displayModeSwitcher.toggle()
        onKdeConnectRequested: {
            quickSettings.hide();
            soundPopover.hide();
            bluetoothPopover.hide();
            parcelPopover.hide();
            root.requestedNotchTab = -1;
            root.requestedNotchTab = 4;
            root.notchPinned = true;
        }
        onBluetoothRequested: bluetoothPopover.toggle()
        onParcelRequested: parcelPopover.toggle()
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
            if (dockLoader.item) dockLoader.item.openAiWithPrompt(promptText);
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
        notchExpanded: root.notchExpanded
        notchExpandedHeight: root.notchExpandedHeight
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
        aiPendingApproval: dockLoader.item ? dockLoader.item.aiPendingApproval : false
        aiPendingApprovalCount: dockLoader.item ? dockLoader.item.aiPendingApprovalCount : 0
        aiBuddyState: dockLoader.item ? dockLoader.item.aiBuddyState : "idle"
        aiBuddyTool: dockLoader.item ? dockLoader.item.aiBuddyTool : ""
    }

    SoundPopover {
        id: soundPopover
        configStore: cfgStore
    }

    TrafficLightsOverlay {
        id: trafficLights
        configStore: cfgStore
        windowSyncRevision: root.windowSyncRevision
        suppressed: quickSettings.open || root.notchExpanded || launcher.open || capturePanel.open || soundPopover.open || powerPopover.open || bluetoothPopover.open || parcelPopover.open || snapOverlay.layoutsOpen || snapOverlay.assistOpen || missionControl.open || (dockLoader.item ? dockLoader.item.aiPopupOpen : false) || storeLoader.active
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
            root.notchPinned = false;
            soundPopover.hide();
        }
    }

    WindowSwitcher {
        id: windowSwitcher
        configStore: cfgStore
    }

    DisplayModeSwitcher {
        id: displayModeSwitcher
        locked: lockOverlay.locked
    }

    BluetoothPopover {
        id: bluetoothPopover
        service: bluetoothService
    }

    ParcelPopover {
        id: parcelPopover
        service: parcelService
    }

    PowerPopover {
        id: powerPopover
        configStore: cfgStore
        powerService: powerService
        brightnessService: brightnessService
        bluetoothService: bluetoothService
    }

    DragOverlay {
        id: dragOverlay
    }

    Loader {
        id: storeLoader
        active: false
    }

    Connections {
        target: storeLoader.item
        ignoreUnknownSignals: true
        function onClosedRequested() {
            storeLoader.active = false;
        }
    }

    Loader {
        id: bootLoader
        active: false
    }

    Connections {
        target: bootLoader.item
        ignoreUnknownSignals: true
        function onFinished() {
            bootLoader.active = false;
        }
    }

    function playBootAnimation(): void {
        if (bootLoader.active) {
            bootLoader.active = false;
        }
        bootLoader.setSource("modules/boot/BootSplash.qml");
        bootLoader.active = true;
    }

    // Play the cursive "Sidr" startup reveal once per Hyprland session startup, then unload (0 MB idle RAM)
    Process {
        id: bootStartupGateProc
        command: [
            "sh", "-c",
            "rt=\"${XDG_RUNTIME_DIR:-/tmp}\"; "
            + "sig=\"${HYPRLAND_INSTANCE_SIGNATURE:-default}\"; "
            + "mark=\"$rt/sidr-boot-${sig}.done\"; "
            + "if [ ! -f \"$mark\" ]; then : > \"$mark\"; echo 1; else echo 0; fi"
        ]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                if ((text || "").trim() === "1") {
                    root.playBootAnimation();
                }
            }
        }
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

        function toggleClipboard(): void {
            launcher.toggleMode("clipboard");
        }

        function openClipboard(): void {
            launcher.showInMode("clipboard");
        }

        function toggleEmoji(): void {
            launcher.toggleMode("emoji");
        }

        function openEmoji(): void {
            launcher.showInMode("emoji");
        }

        function closeLauncher(): void {
            launcher.hide();
        }

        function setBarStyle(style: string): void {
            const norm = String(style || "").trim();
            if (!cfgStore.isValidBarStyle(norm)) return;
            cfgStore.setBarStyle(norm);
        }

        function cycleBarStyle(): void {
            const styles = ["minimal-pills", "liquid", "ricelin"];
            const idx = styles.indexOf(cfgStore.barStyle);
            const next = styles[(idx + 1) % styles.length];
            cfgStore.setBarStyle(next);
        }

        function showVolumeOsd(): void {
            if (root.isRicelinMode) return;
            volumeOsd.trigger();
        }

        function toggleNotifications(): void {
            quickSettings.hide();
            soundPopover.hide();
            if (root.isRicelinMode) {
                if (ricelinLoader.item && typeof ricelinLoader.item.toggleSurface === "function") {
                    ricelinLoader.item.toggleSurface("", "link");
                }
                return;
            }
            root.notchPinned = !root.notchPinned;
            if (root.notchPinned) {
                notifService.markAllRead();
            }
        }

        function toggleDisplayMode(): void {
            quickSettings.hide();
            soundPopover.hide();
            displayModeSwitcher.toggle();
        }

        function toggleKdeConnect(): void {
            quickSettings.hide();
            soundPopover.hide();
            bluetoothPopover.hide();
            parcelPopover.hide();
            if (root.notchPinned && root.requestedNotchTab === 4) {
                root.notchPinned = false;
            } else {
                root.requestedNotchTab = -1;
                root.requestedNotchTab = 4;
                root.notchPinned = true;
            }
        }

        function toggleBluetoothPopover(): void {
            quickSettings.hide();
            soundPopover.hide();
            parcelPopover.hide();
            bluetoothPopover.toggle();
        }

        function toggleParcel(): void {
            quickSettings.hide();
            soundPopover.hide();
            bluetoothPopover.hide();
            powerPopover.hide();
            parcelPopover.toggle();
        }

        function togglePowerPopover(): void {
            quickSettings.hide();
            soundPopover.hide();
            bluetoothPopover.hide();
            parcelPopover.hide();
            powerPopover.toggle();
        }

        function cyclePowerProfile(): void {
            powerService.cyclePowerProfile();
        }

        function setBrightness(percent: int): void {
            brightnessService.setBrightness(percent);
        }

        function stepBrightness(delta: int): void {
            brightnessService.stepBrightness(delta);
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
            root.notchPinned = false;
            quickSettings.toggle();
        }

        function openSettings(): void {
            quickSettings.hide();
            root.notchPinned = false;
            root.launchSettingsApp("");
        }

        function toggleStore(): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            root.toggleStore();
        }

        function openStore(): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            root.openStore("home");
        }

        function openStoreSection(section: string): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            root.openStore(section || "home");
        }

        function toggleDockAutoHide(): void {
            cfgStore.setDockAutoHide(!cfgStore.dockAutoHide);
        }

        function toggleWidgetEditMode(): void {
            quickSettings.hide();
            root.notchPinned = false;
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
            if (dockLoader.item) dockLoader.item.toggleMusicPopup();
        }

        function toggleSoundPopover(expandMic: bool): void {
            quickSettings.hide();
            root.notchPinned = false;
            soundPopover.toggle(expandMic);
        }

        function toggleSnapLayouts(): void {
            quickSettings.hide();
            root.notchPinned = false;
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
            root.notchPinned = false;
            capturePanel.startRecordFlow(area || "region", capturePanel.destMode);
        }

        function toggleAiOverlay(): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            soundPopover.hide();
            if (dockLoader.item) dockLoader.item.toggleAiPopup();
        }

        function openAiOverlayWith(noteText: string): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            soundPopover.hide();
            if (dockLoader.item) dockLoader.item.openAiWithPrompt((noteText || "").trim());
        }

        function handleAiAgentEvent(payloadJson: string): void {
            const raw = payloadJson || "{}";
            try {
                const parsed = JSON.parse(raw);
                screenAnnotationOverlay.handleEvent(parsed);
                const tName = String(parsed.tool || "");
                const st = String(parsed.state || "");
                if (tName === "desktop_input_action" || tName === "act_in_app") {
                    agentCornerOverlay.runningAction = (st === "tool" || st === "thinking");
                    agentCornerOverlay.toolLabel = tName;
                    agentCornerOverlay.statusNote = String(parsed.summary || "");
                } else if (st === "idle" || st === "done" || st === "error") {
                    agentCornerOverlay.runningAction = false;
                }
                if (parsed.type === "focus.nudge") {
                    remindersOverlay.pushReminder({
                        id: "focus-" + Date.now(),
                        title: "Focus Guard · " + String(parsed.goal || "Focus"),
                        detail: String(parsed.message || "Distraction window detected."),
                        kind: "focus"
                    });
                } else if (parsed.type === "automation.triggered") {
                    const rKind = String(parsed.kind || "reminder");
                    const rName = String(parsed.name || parsed.routine || "Routine");
                    const rSummary = String(parsed.summary || parsed.message || "");
                    if (rKind === "reminder" || parsed.notify !== false) {
                        remindersOverlay.pushReminder({
                            id: "rtn-" + Date.now(),
                            title: (rKind === "reminder" ? "Reminder · " : "Routine · ") + rName,
                            detail: rSummary,
                            kind: "reminder"
                        });
                    }
                }
            } catch (e) {}
            if (dockLoader.item) dockLoader.item.handleAiAgentEvent(raw);
        }

        function toggleCompanionBar(): void {
            cursorAskBar.open = !cursorAskBar.open;
        }

        function toggleCompanionPanel(): void {
            companionPanel.open = !companionPanel.open;
        }

        function openCompanionPanel(tabName: string): void {
            if (tabName && tabName !== "") companionPanel.activeTab = tabName;
            companionPanel.open = true;
        }

        function toggleCompanionSidebar(): void {
            companionStage.sidebarOpen = !companionStage.sidebarOpen;
        }

        function openOnboarding(): void {
            onboardingWizard.stepIndex = 0;
            onboardingWizard.open = true;
        }

        function startPenLasso(): void {
            screenAnnotationOverlay.penMode = true;
        }

        function screenAnnotate(payloadJson: string): void {
            try {
                screenAnnotationOverlay.handleEvent(JSON.parse(payloadJson || "{}"));
            } catch (e) {}
        }

        function clearScreenAnnotations(targetId: string): void {
            screenAnnotationOverlay.clear(targetId || "");
        }

        function altTabNext(): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            windowSwitcher.openOrStep(1);
        }

        function altTabPrev(): void {
            quickSettings.hide();
            root.notchPinned = false;
            launcher.hide();
            windowSwitcher.openOrStep(-1);
        }

        function altTabStartPrev(): void {
            quickSettings.hide();
            root.notchPinned = false;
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
            root.notchPinned = false;
            launcher.hide();
            soundPopover.hide();
            snapOverlay.hideAll();
            capturePanel.hide();
            windowSwitcher.cancel(false);
            missionControl.toggle();
        }

        function openOverview(): void {
            quickSettings.hide();
            root.notchPinned = false;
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
            return dockLoader.item ? dockLoader.item.targetPointForSpec(spec) : "";
        }

        function lockScreen(): void {
            launcher.hide();
            quickSettings.hide();
            root.notchPinned = false;
            soundPopover.hide();
            capturePanel.hide();
            missionControl.hide();
            windowSwitcher.cancel(false);
            lockOverlay.lock();
        }

        function playBootAnimation(): void {
            root.playBootAnimation();
        }

        function checkForUpdates(forceNotify: bool): void {
            root.checkForUpdates(!!forceNotify, false);
        }

        function previewUpdateNotifier(payloadJson: string): void {
            let parsed = null;
            const raw = String(payloadJson || "").trim();
            if (raw !== "" && raw !== "demo") {
                try {
                    parsed = JSON.parse(raw);
                } catch (_e) {
                    parsed = null;
                }
            }
            if (!parsed) {
                parsed = {
                    ok: true,
                    updateAvailable: true,
                    startupRemindEligible: true,
                    isNewUnnotifiedUpdate: true,
                    _demoPreview: true,
                    updateKey: "demo-preview",
                    localVersion: "r120 (local01)",
                    remoteVersion: "r123 (demo003)",
                    behindCount: 3,
                    diffStat: "4 files changed, 82 insertions(+)",
                    whatsNewSummary: "Startup Update Notifier card · Rich GitHub changelog · Ricelin & Sidr parity",
                    changelogLines: [
                        "demo003 — Add Startup Update Notifier card with What's New list",
                        "demo002 — Ensure startup reminders fire on every boot until updated",
                        "demo001 — Sync Ricelin and Sidr notification actions"
                    ],
                    whatsNew: [
                        { shortSha: "demo003", subject: "Add Startup Update Notifier card with What's New list", author: "Sidr", date: "10 minutes ago" },
                        { shortSha: "demo002", subject: "Ensure startup reminders fire on every boot until updated", author: "Sidr", date: "1 hour ago" },
                        { shortSha: "demo001", subject: "Sync Ricelin and Sidr notification actions", author: "Sidr", date: "2 hours ago" }
                    ]
                };
            }
            root.notifyUpdateFromPayload(parsed, true, false);
        }

        function dismissUpdateNotifier(): void {
            updateNotifier.open = false;
        }

        function installShellUpdate(targetRef: string): void {
            root.installShellUpdate(targetRef || "", false);
        }
    }
}
