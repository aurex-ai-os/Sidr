import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: store
    visible: false

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string configPath: store.homeDir + "/.config/ai-native-shell/config.json"
    readonly property string defaultWallpaper: "/usr/share/wallpapers/Mokka-tree/contents/images/3840x2160.jpg"
    readonly property var defaultPinnedApps: ["kitty", "zen", "org.kde.dolphin", "btop"]

    // Validated defaults (synchronized with services/src/ai_shell/config.py)
    property bool aiEnabled: false
    property string themePreset: "mokka"             // "mokka" | "ryoku-noir" | "nord-slate"
    property bool reducedMotion: false
    property bool potatoMode: false
    property real glassOpacity: 0.62
    property int windowRounding: 13
    property int blurSize: 9
    property string wallpaperPath: store.defaultWallpaper
    property string wallpaperMode: "static"          // "static" | "live"
    property string liveWallpaperPath: ""
    property string wallpaperDir: ""
    property string liveWallpaperDir: ""

    property int panelHeight: 38
    property int workspaceCount: 10
    property bool showEmptyWorkspaces: false
    property string barPosition: "top"               // "top" | "bottom"
    property bool showActiveTitle: true
    property bool showDynamicNotch: true
    property bool clock24h: true
    property string clockFormat: "HH:mm"
    property string barStyle: "minimal-pills"        // "minimal-pills" | "liquid"
    property bool showAiPlaceholder: true
    property bool showDesktopWidgets: true
    property string desktopClockPosition: "top-left" // "top-left" | "top-center" | "top-right"
    property bool widgetClockEnabled: true
    property bool widgetMediaEnabled: true
    property bool widgetWeatherEnabled: true
    property bool widgetScratchpadEnabled: true
    property bool widgetRingsEnabled: true
    property string widgetClockSize: "medium"
    property string widgetMediaSize: "medium"
    property string widgetWeatherSize: "medium"
    property string widgetScratchpadSize: "medium"
    property string widgetRingsSize: "medium"
    property bool widgetEditMode: false
    property bool showDesktopIcons: true
    property int desktopIconSize: 56
    property int desktopGridSpacing: 24
    property bool desktopUseStacks: false
    property bool desktopShowItemInfo: true
    property string desktopSortBy: "none"
    property var desktopWidgetRects: []
    property int desktopActionSeq: 0
    property string desktopActionName: ""
    property string widgetActionName: ""
    property int widgetActionSeq: 0
    property string weatherLocation: "Udaipur"
    property real weatherLat: 24.5854
    property real weatherLon: 73.7125
    property bool dockEnabled: true
    property bool dockDodgeWindows: true
    property bool dockAutoHide: true
    property int dockIconSize: 32
    property int notificationTimeoutMs: 5500
    property bool notificationSoundEnabled: true
    property bool osdEnabled: true
    property bool trafficLightsOverlayEnabled: true
    property bool doNotDisturb: false
    property bool caffeineEnabled: false
    property bool nightLightEnabled: false
    property int audioMaxPercent: 100
    property bool confirmSessionActions: true
    property var pinnedApps: ["kitty", "zen", "org.kde.dolphin", "btop"]

    // Spotlight & Search configuration
    property bool spotlightAppsEnabled: true
    property bool spotlightFilesEnabled: true
    property bool spotlightClipboardEnabled: true
    property bool spotlightActionsEnabled: true
    property bool spotlightSettingsEnabled: true
    property bool spotlightBookmarksEnabled: true
    property bool spotlightWebEnabled: true
    property bool clipboardHistoryEnabled: true
    property var spotlightExcludedDirs: [".git", "node_modules", ".cache", ".ssh"]
    readonly property var defaultSpotlightExcludedDirs: [".git", "node_modules", ".cache", ".ssh"]

    // Phase 6 AI Robot Pill configuration & safety.local_only
    readonly property var defaultAiProviderPriority: ["omniroute", "ollama", "llamacpp", "gemini", "anthropic", "openai", "openrouter", "offline"]
    property bool aiDockPillEnabled: true
    property string aiProvider: "auto"
    property string aiModel: ""
    property bool aiMemoryPaused: false
    property string aiApprovalStrictness: "balanced"
    property var aiProviderPriority: ["omniroute", "ollama", "llamacpp", "gemini", "anthropic", "openai", "openrouter", "offline"]
    property bool aiFailoverEnabled: true
    property int aiMaxRetriesPerProvider: 1
    property bool safetyLocalOnly: true

    // Phase 4 Native Computer Use privacy and control flags
    property bool computerUseEnabled: true
    property bool computerUseAllowInputControl: false
    property bool computerUseAllowCloudVision: false
    property bool computerUseRetainScreenshots: false

    // Phase 5 Local-First Voice Pipeline preferences
    property bool voiceEnabled: true
    property bool voiceMuted: false
    property string voiceSttBackend: "auto"
    property string voiceTtsBackend: "auto"
    property string voiceTtsVoice: ""
    property real voiceTtsSpeed: 1.0
    property string voiceInputDevice: "default"
    property string voiceOutputDevice: "default"
    property bool voiceAllowCloudVoice: false
    property bool voiceWakeWordEnabled: false
    property real voiceIdleUnloadS: 30.0

    // Phase 6 Background Agents & Task Planner constraints
    property bool agentsEnabled: true
    property int agentsMaxConcurrent: 2
    property int agentsMaxStepsPerTask: 12
    property bool agentsRequirePlanApproval: true
    property var agentsAllowedProjectRoots: []

    // Phase 7 Declarative Skills & MCP Servers integrations
    property bool integrationsSkillsEnabled: true
    property string integrationsSkillsDir: ""
    property var integrationsDisabledSkills: []
    property var integrationsMcpServers: []
    property string integrationsMcpConfigPath: ""

    // Phase 8 Web Research & Document Intelligence settings
    property bool researchEnabled: true
    property string researchSearchProvider: "auto"
    property string researchSearxngUrl: ""
    property int researchMaxFetchBytes: 1048576
    property var researchExcludedPaths: []
    property int researchMaxIndexFileMb: 20

    // Phase 9 Routines, Reminders & Automation settings
    property bool automationEnabled: true
    property string automationTimezone: "local"
    property int automationMaxConcurrentRoutines: 1
    property bool automationSystemdUserTimer: false

    // Phase 5 Windows (.exe) compatibility layer
    property bool exeDxvkEnabled: true
    property bool exeIsolateHome: true
    property bool exeAutoHealEnabled: true
    property int exeDiskCapMb: 1024
    property bool exeDirectMsixUnpack: true
    property bool exeAutoEscalateVm: true
    property string exeVmProfile: "auto"

    // GitHub Updates preferences
    property bool updatesAutoCheck: true
    property bool updatesAutoReload: true
    property bool updatesSyncConfig: false

    property bool loadedFromFile: false
    property var _lastParsedRaw: ({})
    property double _lastSelfWriteMs: 0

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

    function isValidBarPosition(pos) {
        return pos === "top" || pos === "bottom";
    }

    function isValidClockPosition(pos) {
        return pos === "top-left" || pos === "top-center" || pos === "top-right";
    }

    function isValidWallpaperMode(mode) {
        return mode === "static" || mode === "live";
    }

    function resetDefaults() {
        store.aiEnabled = false;
        store.themePreset = "mokka";
        store.reducedMotion = false;
        store.potatoMode = false;
        store.glassOpacity = 0.62;
        store.windowRounding = 13;
        store.blurSize = 9;
        store.wallpaperPath = store.defaultWallpaper;
        store.wallpaperMode = "static";
        store.liveWallpaperPath = "";
        store.wallpaperDir = "";
        store.liveWallpaperDir = "";

        store.panelHeight = 38;
        store.workspaceCount = 10;
        store.showEmptyWorkspaces = false;
        store.barPosition = "top";
        store.showActiveTitle = true;
        store.showDynamicNotch = true;
        store.clock24h = true;
        store.clockFormat = "HH:mm";
        store.barStyle = "minimal-pills";
        store.showAiPlaceholder = true;
        store.showDesktopWidgets = true;
        store.desktopClockPosition = "top-left";
        store.widgetClockEnabled = true;
        store.widgetMediaEnabled = true;
        store.widgetWeatherEnabled = true;
        store.widgetScratchpadEnabled = true;
        store.widgetRingsEnabled = true;
        store.widgetClockSize = "medium";
        store.widgetMediaSize = "medium";
        store.widgetWeatherSize = "medium";
        store.widgetScratchpadSize = "medium";
        store.widgetRingsSize = "medium";
        store.showDesktopIcons = true;
        store.desktopIconSize = 56;
        store.desktopGridSpacing = 24;
        store.desktopUseStacks = false;
        store.desktopShowItemInfo = true;
        store.desktopSortBy = "none";
        store.weatherLocation = "Udaipur";
        store.weatherLat = 24.5854;
        store.weatherLon = 73.7125;
        store.dockEnabled = true;
        store.dockDodgeWindows = true;
        store.dockAutoHide = true;
        store.dockIconSize = 32;
        store.notificationTimeoutMs = 5500;
        store.notificationSoundEnabled = true;
        store.osdEnabled = true;
        store.trafficLightsOverlayEnabled = true;
        store.doNotDisturb = false;
        store.caffeineEnabled = false;
        store.nightLightEnabled = false;
        store.audioMaxPercent = 100;
        store.confirmSessionActions = true;
        store.pinnedApps = store.defaultPinnedApps.slice();
        store.spotlightAppsEnabled = true;
        store.spotlightFilesEnabled = true;
        store.spotlightClipboardEnabled = true;
        store.spotlightActionsEnabled = true;
        store.spotlightSettingsEnabled = true;
        store.spotlightBookmarksEnabled = true;
        store.spotlightWebEnabled = true;
        store.clipboardHistoryEnabled = true;
        store.spotlightExcludedDirs = store.defaultSpotlightExcludedDirs.slice();
        store.aiDockPillEnabled = true;
        store.aiProvider = "auto";
        store.aiModel = "";
        store.aiMemoryPaused = false;
        store.aiApprovalStrictness = "balanced";
        store.aiProviderPriority = store.defaultAiProviderPriority.slice();
        store.aiFailoverEnabled = true;
        store.aiMaxRetriesPerProvider = 1;
        store.safetyLocalOnly = true;
        store.computerUseEnabled = true;
        store.computerUseAllowInputControl = false;
        store.computerUseAllowCloudVision = false;
        store.computerUseRetainScreenshots = false;
        store.voiceEnabled = true;
        store.voiceMuted = false;
        store.voiceSttBackend = "auto";
        store.voiceTtsBackend = "auto";
        store.voiceTtsVoice = "";
        store.voiceTtsSpeed = 1.0;
        store.voiceInputDevice = "default";
        store.voiceOutputDevice = "default";
        store.voiceAllowCloudVoice = false;
        store.voiceWakeWordEnabled = false;
        store.voiceIdleUnloadS = 30.0;
        store.agentsEnabled = true;
        store.agentsMaxConcurrent = 2;
        store.agentsMaxStepsPerTask = 12;
        store.agentsRequirePlanApproval = true;
        store.agentsAllowedProjectRoots = [];
        store.integrationsSkillsEnabled = true;
        store.integrationsSkillsDir = "";
        store.integrationsDisabledSkills = [];
        store.integrationsMcpServers = [];
        store.integrationsMcpConfigPath = "";
        store.researchEnabled = true;
        store.researchSearchProvider = "auto";
        store.researchSearxngUrl = "";
        store.researchMaxFetchBytes = 1048576;
        store.researchExcludedPaths = [];
        store.researchMaxIndexFileMb = 20;
        store.automationEnabled = true;
        store.automationTimezone = "local";
        store.automationMaxConcurrentRoutines = 1;
        store.automationSystemdUserTimer = false;
        store.exeDxvkEnabled = true;
        store.exeIsolateHome = true;
        store.exeAutoHealEnabled = true;
        store.exeDiskCapMb = 1024;
        store.exeDirectMsixUnpack = true;
        store.exeAutoEscalateVm = true;
        store.exeVmProfile = "auto";
        store.updatesAutoCheck = true;
        store.updatesAutoReload = true;
        store.updatesSyncConfig = false;
        store.loadedFromFile = false;
        store._lastParsedRaw = {};
    }

    function resetAllToDefaults() {
        store.resetDefaults();
        store.saveConfig();
        store.applyHyprDecoration();
        store.applyWallpaper(store.wallpaperPath);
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
            store.potatoMode = (typeof theme.potato_mode === "boolean") ? theme.potato_mode : false;
            const gOp = theme.glass_opacity;
            store.glassOpacity = (typeof gOp === "number" && gOp >= 0.30 && gOp <= 0.95) ? gOp : 0.62;
            const wRnd = theme.window_rounding;
            store.windowRounding = (typeof wRnd === "number" && Number.isInteger(wRnd) && wRnd >= 0 && wRnd <= 24) ? wRnd : 13;
            const bSize = theme.blur_size;
            store.blurSize = (typeof bSize === "number" && Number.isInteger(bSize) && bSize >= 1 && bSize <= 20) ? bSize : 9;
            const wp = theme.wallpaper_path;
            store.wallpaperPath = (typeof wp === "string" && wp.trim() !== "") ? wp : store.defaultWallpaper;
            store.wallpaperMode = store.isValidWallpaperMode(theme.wallpaper_mode) ? theme.wallpaper_mode : "static";
            const lwp = theme.live_wallpaper_path;
            store.liveWallpaperPath = (typeof lwp === "string") ? lwp : "";
            store.wallpaperDir = (typeof theme.wallpaper_dir === "string") ? theme.wallpaper_dir : "";
            store.liveWallpaperDir = (typeof theme.live_wallpaper_dir === "string") ? theme.live_wallpaper_dir : "";

            const panel = (typeof parsed.panel === "object" && parsed.panel !== null) ? parsed.panel : {};
            const h = panel.height;
            store.panelHeight = (typeof h === "number" && Number.isInteger(h) && h >= 24 && h <= 96) ? h : 38;

            const wsCount = panel.workspace_count;
            store.workspaceCount = (typeof wsCount === "number" && Number.isInteger(wsCount) && wsCount >= 1 && wsCount <= 10)
                                   ? wsCount : 10;

            store.showEmptyWorkspaces = (typeof panel.show_empty_workspaces === "boolean") ? panel.show_empty_workspaces : false;
            store.barPosition = store.isValidBarPosition(panel.bar_position) ? panel.bar_position : "top";
            store.showActiveTitle = (typeof panel.show_active_title === "boolean") ? panel.show_active_title : true;
            store.showDynamicNotch = (typeof panel.show_dynamic_notch === "boolean") ? panel.show_dynamic_notch : true;

            const c24 = (typeof panel.clock_24h === "boolean") ? panel.clock_24h : true;
            store.clock24h = c24;
            const fmt = panel.clock_format;
            store.clockFormat = (typeof fmt === "string" && fmt.trim() !== "") ? fmt : (c24 ? "HH:mm" : "hh:mm AP");

            store.barStyle = store.isValidBarStyle(panel.bar_style) ? panel.bar_style : "minimal-pills";
            store.showAiPlaceholder = (typeof panel.show_ai_placeholder === "boolean") ? panel.show_ai_placeholder : true;
            store.showDesktopWidgets = (typeof panel.show_desktop_widgets === "boolean") ? panel.show_desktop_widgets : true;
            store.desktopClockPosition = store.isValidClockPosition(panel.desktop_clock_position)
                                         ? panel.desktop_clock_position : "top-left";
            store.widgetClockEnabled = (typeof panel.widget_clock_enabled === "boolean") ? panel.widget_clock_enabled : true;
            store.widgetMediaEnabled = (typeof panel.widget_media_enabled === "boolean") ? panel.widget_media_enabled : true;
            store.widgetWeatherEnabled = (typeof panel.widget_weather_enabled === "boolean") ? panel.widget_weather_enabled : true;
            store.widgetScratchpadEnabled = (typeof panel.widget_scratchpad_enabled === "boolean") ? panel.widget_scratchpad_enabled : true;
            store.widgetRingsEnabled = (typeof panel.widget_rings_enabled === "boolean") ? panel.widget_rings_enabled : true;
            store.widgetClockSize = (panel.widget_clock_size === "compact" || panel.widget_clock_size === "expanded") ? panel.widget_clock_size : "medium";
            store.widgetMediaSize = (panel.widget_media_size === "compact" || panel.widget_media_size === "expanded") ? panel.widget_media_size : "medium";
            store.widgetWeatherSize = (panel.widget_weather_size === "compact" || panel.widget_weather_size === "expanded") ? panel.widget_weather_size : "medium";
            store.widgetScratchpadSize = (panel.widget_scratchpad_size === "compact" || panel.widget_scratchpad_size === "expanded") ? panel.widget_scratchpad_size : "medium";
            store.widgetRingsSize = (panel.widget_rings_size === "compact" || panel.widget_rings_size === "expanded") ? panel.widget_rings_size : "medium";
            store.showDesktopIcons = (typeof panel.show_desktop_icons === "boolean") ? panel.show_desktop_icons : true;
            const dIconSz = panel.desktop_icon_size;
            store.desktopIconSize = (typeof dIconSz === "number" && dIconSz >= 36 && dIconSz <= 96) ? Math.round(dIconSz) : 56;
            const dGridSp = panel.desktop_grid_spacing;
            store.desktopGridSpacing = (typeof dGridSp === "number" && dGridSp >= 12 && dGridSp <= 64) ? Math.round(dGridSp) : 24;
            store.desktopUseStacks = (typeof panel.desktop_use_stacks === "boolean") ? panel.desktop_use_stacks : false;
            store.desktopShowItemInfo = (typeof panel.desktop_show_item_info === "boolean") ? panel.desktop_show_item_info : true;
            store.desktopSortBy = (typeof panel.desktop_sort_by === "string" && panel.desktop_sort_by !== "") ? panel.desktop_sort_by : "none";
            const wLoc = panel.weather_location;
            store.weatherLocation = (typeof wLoc === "string" && wLoc.trim() !== "") ? wLoc.trim() : "Udaipur";
            const wLat = panel.weather_lat;
            store.weatherLat = (typeof wLat === "number" && wLat >= -90.0 && wLat <= 90.0) ? wLat : 24.5854;
            const wLon = panel.weather_lon;
            store.weatherLon = (typeof wLon === "number" && wLon >= -180.0 && wLon <= 180.0) ? wLon : 73.7125;

            store.dockEnabled = (typeof panel.dock_enabled === "boolean") ? panel.dock_enabled : true;
            const dodge = (typeof panel.dock_dodge_windows === "boolean")
                          ? panel.dock_dodge_windows
                          : ((typeof panel.dock_auto_hide === "boolean") ? panel.dock_auto_hide : true);
            store.dockDodgeWindows = dodge;
            store.dockAutoHide = dodge;

            const iconSz = panel.dock_icon_size;
            store.dockIconSize = (typeof iconSz === "number" && Number.isInteger(iconSz) && iconSz >= 24 && iconSz <= 48)
                                 ? iconSz : 32;

            const notifMs = panel.notification_timeout_ms;
            store.notificationTimeoutMs = (typeof notifMs === "number" && Number.isInteger(notifMs) && notifMs >= 1500 && notifMs <= 15000)
                                          ? notifMs : 5500;
            store.notificationSoundEnabled = (typeof panel.notification_sound_enabled === "boolean")
                                             ? panel.notification_sound_enabled : true;

            store.osdEnabled = (typeof panel.osd_enabled === "boolean") ? panel.osd_enabled : true;
            store.trafficLightsOverlayEnabled = (typeof panel.traffic_lights_overlay_enabled === "boolean")
                                                ? panel.traffic_lights_overlay_enabled : true;
            store.doNotDisturb = (typeof panel.do_not_disturb === "boolean") ? panel.do_not_disturb : false;
            store.caffeineEnabled = (typeof panel.caffeine_enabled === "boolean") ? panel.caffeine_enabled : false;
            store.nightLightEnabled = (typeof panel.night_light_enabled === "boolean") ? panel.night_light_enabled : false;

            const maxAud = panel.audio_max_percent;
            store.audioMaxPercent = (typeof maxAud === "number" && Number.isInteger(maxAud) && maxAud >= 50 && maxAud <= 150)
                                    ? maxAud : 100;
            store.confirmSessionActions = (typeof panel.confirm_session_actions === "boolean")
                                          ? panel.confirm_session_actions : true;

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

            const spot = (typeof parsed.spotlight === "object" && parsed.spotlight !== null) ? parsed.spotlight : {};
            store.spotlightAppsEnabled = (typeof spot.enabled_apps === "boolean") ? spot.enabled_apps : true;
            store.spotlightFilesEnabled = (typeof spot.enabled_files === "boolean") ? spot.enabled_files : true;
            store.spotlightClipboardEnabled = (typeof spot.enabled_clipboard === "boolean") ? spot.enabled_clipboard : true;
            store.spotlightActionsEnabled = (typeof spot.enabled_actions === "boolean") ? spot.enabled_actions : true;
            store.spotlightSettingsEnabled = (typeof spot.enabled_settings === "boolean") ? spot.enabled_settings : true;
            store.spotlightBookmarksEnabled = (typeof spot.enabled_bookmarks === "boolean") ? spot.enabled_bookmarks : true;
            store.spotlightWebEnabled = (typeof spot.enabled_web === "boolean") ? spot.enabled_web : true;
            store.clipboardHistoryEnabled = (typeof spot.clipboard_history_enabled === "boolean") ? spot.clipboard_history_enabled : true;
            if (Array.isArray(spot.excluded_dirs)) {
                const exCleaned = [];
                for (let j = 0; j < spot.excluded_dirs.length; j++) {
                    const d = String(spot.excluded_dirs[j] || "").trim();
                    if (d !== "" && exCleaned.indexOf(d) < 0) exCleaned.push(d);
                }
                store.spotlightExcludedDirs = exCleaned;
            } else {
                store.spotlightExcludedDirs = store.defaultSpotlightExcludedDirs.slice();
            }

            const aiSec = (typeof parsed.ai === "object" && parsed.ai !== null) ? parsed.ai : {};
            store.aiDockPillEnabled = (typeof aiSec.dock_pill_enabled === "boolean") ? aiSec.dock_pill_enabled : true;
            store.aiProvider = typeof aiSec.provider === "string" && aiSec.provider !== "" ? aiSec.provider : "auto";
            store.aiModel = typeof aiSec.model === "string" ? aiSec.model : "";
            store.aiMemoryPaused = (typeof aiSec.memory_paused === "boolean") ? aiSec.memory_paused : false;
            store.aiApprovalStrictness = (aiSec.approval_strictness === "strict") ? "strict" : "balanced";
            if (Array.isArray(aiSec.provider_priority) && aiSec.provider_priority.length > 0) {
                const priCleaned = [];
                for (let k = 0; k < aiSec.provider_priority.length; k++) {
                    const pName = String(aiSec.provider_priority[k] || "").trim().toLowerCase();
                    if (pName !== "" && pName !== "auto" && priCleaned.indexOf(pName) < 0) {
                        priCleaned.push(pName);
                    }
                }
                store.aiProviderPriority = priCleaned.length > 0 ? priCleaned : store.defaultAiProviderPriority.slice();
            } else {
                store.aiProviderPriority = store.defaultAiProviderPriority.slice();
            }
            store.aiFailoverEnabled = (typeof aiSec.failover_enabled === "boolean") ? aiSec.failover_enabled : true;
            const maxRet = aiSec.max_retries_per_provider;
            store.aiMaxRetriesPerProvider = (typeof maxRet === "number" && Number.isInteger(maxRet) && maxRet >= 0 && maxRet <= 5) ? maxRet : 1;

            const safetySec = (typeof parsed.safety === "object" && parsed.safety !== null) ? parsed.safety : {};
            store.safetyLocalOnly = (typeof safetySec.local_only === "boolean") ? safetySec.local_only : true;

            const cuSec = (typeof parsed.computer_use === "object" && parsed.computer_use !== null) ? parsed.computer_use : {};
            store.computerUseEnabled = (typeof cuSec.enabled === "boolean") ? cuSec.enabled : true;
            store.computerUseAllowInputControl = (typeof cuSec.allow_input_control === "boolean") ? cuSec.allow_input_control : false;
            store.computerUseAllowCloudVision = (typeof cuSec.allow_cloud_vision === "boolean") ? cuSec.allow_cloud_vision : false;
            store.computerUseRetainScreenshots = (typeof cuSec.retain_screenshots === "boolean") ? cuSec.retain_screenshots : false;

            const vSec = (typeof parsed.voice === "object" && parsed.voice !== null) ? parsed.voice : {};
            store.voiceEnabled = (typeof vSec.enabled === "boolean") ? vSec.enabled : true;
            store.voiceMuted = (typeof vSec.muted === "boolean") ? vSec.muted : false;
            store.voiceSttBackend = (typeof vSec.stt_backend === "string" && vSec.stt_backend !== "") ? vSec.stt_backend : "auto";
            store.voiceTtsBackend = (typeof vSec.tts_backend === "string" && vSec.tts_backend !== "") ? vSec.tts_backend : "auto";
            store.voiceTtsVoice = (typeof vSec.tts_voice === "string") ? vSec.tts_voice : "";
            const vSpd = vSec.tts_speed;
            store.voiceTtsSpeed = (typeof vSpd === "number" && vSpd >= 0.5 && vSpd <= 2.5) ? vSpd : 1.0;
            store.voiceInputDevice = (typeof vSec.input_device === "string" && vSec.input_device.trim() !== "") ? vSec.input_device.trim() : "default";
            store.voiceOutputDevice = (typeof vSec.output_device === "string" && vSec.output_device.trim() !== "") ? vSec.output_device.trim() : "default";
            store.voiceAllowCloudVoice = (typeof vSec.allow_cloud_voice === "boolean") ? vSec.allow_cloud_voice : false;
            store.voiceWakeWordEnabled = (typeof vSec.wake_word_enabled === "boolean") ? vSec.wake_word_enabled : false;
            const vIdle = vSec.idle_unload_s;
            store.voiceIdleUnloadS = (typeof vIdle === "number" && vIdle >= 1.0 && vIdle <= 3600.0) ? vIdle : 30.0;

            const agSec = (typeof parsed.agents === "object" && parsed.agents !== null) ? parsed.agents : {};
            store.agentsEnabled = (typeof agSec.enabled === "boolean") ? agSec.enabled : true;
            const agConc = agSec.max_concurrent;
            store.agentsMaxConcurrent = (typeof agConc === "number" && Number.isInteger(agConc) && agConc >= 1 && agConc <= 8) ? agConc : 2;
            const agSteps = agSec.max_steps_per_task;
            store.agentsMaxStepsPerTask = (typeof agSteps === "number" && Number.isInteger(agSteps) && agSteps >= 1 && agSteps <= 50) ? agSteps : 12;
            store.agentsRequirePlanApproval = (typeof agSec.require_plan_approval === "boolean") ? agSec.require_plan_approval : true;
            store.agentsAllowedProjectRoots = Array.isArray(agSec.allowed_project_roots)
                                              ? agSec.allowed_project_roots.map(function(p) { return String(p || "").trim(); }).filter(function(p) { return p !== ""; })
                                              : [];

            const intSec = (typeof parsed.integrations === "object" && parsed.integrations !== null) ? parsed.integrations : {};
            store.integrationsSkillsEnabled = (typeof intSec.skills_enabled === "boolean") ? intSec.skills_enabled : true;
            store.integrationsSkillsDir = (typeof intSec.skills_dir === "string") ? intSec.skills_dir.trim() : "";
            store.integrationsMcpConfigPath = (typeof intSec.mcp_config_path === "string") ? intSec.mcp_config_path.trim() : "";
            store.integrationsDisabledSkills = Array.isArray(intSec.disabled_skills)
                                               ? intSec.disabled_skills.map(function(s) { return String(s || "").trim(); }).filter(function(s) { return s !== ""; })
                                               : [];
            store.integrationsMcpServers = Array.isArray(intSec.mcp_servers)
                                           ? JSON.parse(JSON.stringify(intSec.mcp_servers))
                                           : [];

            const resSec = (typeof parsed.research === "object" && parsed.research !== null) ? parsed.research : {};
            store.researchEnabled = (typeof resSec.enabled === "boolean") ? resSec.enabled : true;
            const rProv = String(resSec.search_provider || "auto").trim().toLowerCase();
            store.researchSearchProvider = (rProv === "auto" || rProv === "searxng" || rProv === "duckduckgo" || rProv === "brave") ? rProv : "auto";
            store.researchSearxngUrl = (typeof resSec.searxng_url === "string") ? resSec.searxng_url.trim() : "";
            const rFetch = resSec.max_fetch_bytes;
            store.researchMaxFetchBytes = (typeof rFetch === "number" && Number.isInteger(rFetch) && rFetch >= 1024 && rFetch <= 10485760) ? rFetch : 1048576;
            store.researchExcludedPaths = Array.isArray(resSec.excluded_paths)
                                          ? resSec.excluded_paths.map(function(p) { return String(p || "").trim(); }).filter(function(p) { return p !== ""; })
                                          : [];
            const rMb = resSec.max_index_file_mb;
            store.researchMaxIndexFileMb = (typeof rMb === "number" && Number.isInteger(rMb) && rMb >= 1 && rMb <= 100) ? rMb : 20;

            const autoSec = (typeof parsed.automation === "object" && parsed.automation !== null) ? parsed.automation : {};
            store.automationEnabled = (typeof autoSec.enabled === "boolean") ? autoSec.enabled : true;
            const autoTz = (typeof autoSec.timezone === "string" && autoSec.timezone.trim() !== "") ? autoSec.timezone.trim() : "local";
            store.automationTimezone = autoTz;
            const aConc = autoSec.max_concurrent_routines;
            store.automationMaxConcurrentRoutines = (typeof aConc === "number" && Number.isInteger(aConc) && aConc >= 1 && aConc <= 4) ? aConc : 1;
            store.automationSystemdUserTimer = (typeof autoSec.systemd_user_timer === "boolean") ? autoSec.systemd_user_timer : false;

            const exeSec = (typeof parsed.exe === "object" && parsed.exe !== null) ? parsed.exe : {};
            store.exeDxvkEnabled = (typeof exeSec.dxvk_enabled === "boolean") ? exeSec.dxvk_enabled : true;
            store.exeIsolateHome = (typeof exeSec.isolate_home === "boolean") ? exeSec.isolate_home : true;
            store.exeAutoHealEnabled = (typeof exeSec.auto_heal_enabled === "boolean") ? exeSec.auto_heal_enabled : true;
            const dCap = exeSec.disk_cap_mb;
            store.exeDiskCapMb = (typeof dCap === "number" && Number.isInteger(dCap) && dCap >= 128 && dCap <= 1024) ? dCap : 1024;
            store.exeDirectMsixUnpack = (typeof exeSec.direct_msix_unpack === "boolean") ? exeSec.direct_msix_unpack : true;
            store.exeAutoEscalateVm = (typeof exeSec.auto_escalate_vm === "boolean") ? exeSec.auto_escalate_vm : true;
            const vProf = (typeof exeSec.vm_profile === "string") ? exeSec.vm_profile.trim().toLowerCase() : "auto";
            store.exeVmProfile = (vProf === "nano" || vProf === "creative") ? vProf : "auto";

            const updSec = (typeof parsed.updates === "object" && parsed.updates !== null) ? parsed.updates : {};
            store.updatesAutoCheck = (typeof updSec.auto_check === "boolean") ? updSec.auto_check : true;
            store.updatesAutoReload = (typeof updSec.auto_reload === "boolean") ? updSec.auto_reload : true;
            store.updatesSyncConfig = (typeof updSec.sync_config === "boolean") ? updSec.sync_config : false;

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
        baseObj.theme.potato_mode = store.potatoMode;
        baseObj.theme.glass_opacity = Math.round(store.glassOpacity * 100) / 100;
        baseObj.theme.window_rounding = store.windowRounding;
        baseObj.theme.blur_size = store.blurSize;
        baseObj.theme.wallpaper_path = store.wallpaperPath;
        baseObj.theme.wallpaper_mode = store.wallpaperMode;
        baseObj.theme.live_wallpaper_path = store.liveWallpaperPath;
        baseObj.theme.wallpaper_dir = store.wallpaperDir;
        baseObj.theme.live_wallpaper_dir = store.liveWallpaperDir;

        baseObj.panel = (typeof baseObj.panel === "object" && baseObj.panel !== null) ? baseObj.panel : {};
        baseObj.panel.height = store.panelHeight;
        baseObj.panel.workspace_count = store.workspaceCount;
        baseObj.panel.show_empty_workspaces = store.showEmptyWorkspaces;
        baseObj.panel.bar_position = store.barPosition;
        baseObj.panel.show_active_title = store.showActiveTitle;
        baseObj.panel.show_dynamic_notch = store.showDynamicNotch;
        baseObj.panel.clock_24h = store.clock24h;
        baseObj.panel.clock_format = store.clock24h ? "HH:mm" : "hh:mm AP";
        baseObj.panel.bar_style = store.barStyle;
        baseObj.panel.show_ai_placeholder = store.showAiPlaceholder;
        baseObj.panel.show_desktop_widgets = store.showDesktopWidgets;
        baseObj.panel.desktop_clock_position = store.desktopClockPosition;
        baseObj.panel.widget_clock_enabled = store.widgetClockEnabled;
        baseObj.panel.widget_media_enabled = store.widgetMediaEnabled;
        baseObj.panel.widget_weather_enabled = store.widgetWeatherEnabled;
        baseObj.panel.widget_scratchpad_enabled = store.widgetScratchpadEnabled;
        baseObj.panel.widget_rings_enabled = store.widgetRingsEnabled;
        baseObj.panel.widget_clock_size = store.widgetClockSize;
        baseObj.panel.widget_media_size = store.widgetMediaSize;
        baseObj.panel.widget_weather_size = store.widgetWeatherSize;
        baseObj.panel.widget_scratchpad_size = store.widgetScratchpadSize;
        baseObj.panel.widget_rings_size = store.widgetRingsSize;
        baseObj.panel.show_desktop_icons = store.showDesktopIcons;
        baseObj.panel.desktop_icon_size = store.desktopIconSize;
        baseObj.panel.desktop_grid_spacing = store.desktopGridSpacing;
        baseObj.panel.desktop_use_stacks = store.desktopUseStacks;
        baseObj.panel.desktop_show_item_info = store.desktopShowItemInfo;
        baseObj.panel.desktop_sort_by = store.desktopSortBy;
        baseObj.panel.weather_location = store.weatherLocation;
        baseObj.panel.weather_lat = Math.round(store.weatherLat * 10000) / 10000;
        baseObj.panel.weather_lon = Math.round(store.weatherLon * 10000) / 10000;
        baseObj.panel.dock_enabled = store.dockEnabled;
        baseObj.panel.dock_dodge_windows = store.dockDodgeWindows;
        baseObj.panel.dock_auto_hide = store.dockDodgeWindows;
        baseObj.panel.dock_icon_size = store.dockIconSize;
        baseObj.panel.notification_timeout_ms = store.notificationTimeoutMs;
        baseObj.panel.notification_sound_enabled = store.notificationSoundEnabled;
        baseObj.panel.osd_enabled = store.osdEnabled;
        baseObj.panel.traffic_lights_overlay_enabled = store.trafficLightsOverlayEnabled;
        baseObj.panel.do_not_disturb = store.doNotDisturb;
        baseObj.panel.caffeine_enabled = store.caffeineEnabled;
        baseObj.panel.night_light_enabled = store.nightLightEnabled;
        baseObj.panel.audio_max_percent = store.audioMaxPercent;
        baseObj.panel.confirm_session_actions = store.confirmSessionActions;
        baseObj.panel.pinned_apps = store.pinnedApps.slice();

        baseObj.spotlight = (typeof baseObj.spotlight === "object" && baseObj.spotlight !== null) ? baseObj.spotlight : {};
        baseObj.spotlight.enabled_apps = store.spotlightAppsEnabled;
        baseObj.spotlight.enabled_files = store.spotlightFilesEnabled;
        baseObj.spotlight.enabled_clipboard = store.spotlightClipboardEnabled;
        baseObj.spotlight.enabled_actions = store.spotlightActionsEnabled;
        baseObj.spotlight.enabled_settings = store.spotlightSettingsEnabled;
        baseObj.spotlight.enabled_bookmarks = store.spotlightBookmarksEnabled;
        baseObj.spotlight.enabled_web = store.spotlightWebEnabled;
        baseObj.spotlight.clipboard_history_enabled = store.clipboardHistoryEnabled;
        baseObj.spotlight.excluded_dirs = store.spotlightExcludedDirs.slice();

        baseObj.ai = (typeof baseObj.ai === "object" && baseObj.ai !== null) ? baseObj.ai : {};
        baseObj.ai.dock_pill_enabled = store.aiDockPillEnabled;
        baseObj.ai.provider = store.aiProvider;
        baseObj.ai.model = store.aiModel;
        baseObj.ai.memory_paused = store.aiMemoryPaused;
        baseObj.ai.approval_strictness = store.aiApprovalStrictness;
        baseObj.ai.provider_priority = store.aiProviderPriority.slice();
        baseObj.ai.failover_enabled = store.aiFailoverEnabled;
        baseObj.ai.max_retries_per_provider = store.aiMaxRetriesPerProvider;

        baseObj.exe = (typeof baseObj.exe === "object" && baseObj.exe !== null) ? baseObj.exe : {};
        baseObj.exe.dxvk_enabled = store.exeDxvkEnabled;
        baseObj.exe.isolate_home = store.exeIsolateHome;
        baseObj.exe.auto_heal_enabled = store.exeAutoHealEnabled;
        baseObj.exe.disk_cap_mb = store.exeDiskCapMb;
        baseObj.exe.direct_msix_unpack = store.exeDirectMsixUnpack;
        baseObj.exe.auto_escalate_vm = store.exeAutoEscalateVm;
        baseObj.exe.vm_profile = store.exeVmProfile;

        baseObj.updates = (typeof baseObj.updates === "object" && baseObj.updates !== null) ? baseObj.updates : {};
        baseObj.updates.auto_check = store.updatesAutoCheck;
        baseObj.updates.auto_reload = store.updatesAutoReload;
        baseObj.updates.sync_config = store.updatesSyncConfig;

        baseObj.safety = (typeof baseObj.safety === "object" && baseObj.safety !== null) ? baseObj.safety : {
            local_only: true,
            max_autonomous_tier: 1,
            require_confirmation_from_tier: 2,
            audit_log_enabled: true
        };
        baseObj.safety.local_only = store.safetyLocalOnly;

        baseObj.computer_use = (typeof baseObj.computer_use === "object" && baseObj.computer_use !== null) ? baseObj.computer_use : {};
        baseObj.computer_use.enabled = store.computerUseEnabled;
        baseObj.computer_use.allow_input_control = store.computerUseAllowInputControl;
        baseObj.computer_use.allow_cloud_vision = store.computerUseAllowCloudVision;
        baseObj.computer_use.retain_screenshots = store.computerUseRetainScreenshots;

        baseObj.voice = (typeof baseObj.voice === "object" && baseObj.voice !== null) ? baseObj.voice : {};
        baseObj.voice.enabled = store.voiceEnabled;
        baseObj.voice.muted = store.voiceMuted;
        baseObj.voice.stt_backend = store.voiceSttBackend;
        baseObj.voice.tts_backend = store.voiceTtsBackend;
        baseObj.voice.tts_voice = store.voiceTtsVoice;
        baseObj.voice.tts_speed = Math.round(store.voiceTtsSpeed * 100) / 100;
        baseObj.voice.input_device = store.voiceInputDevice;
        baseObj.voice.output_device = store.voiceOutputDevice;
        baseObj.voice.allow_cloud_voice = store.voiceAllowCloudVoice;
        baseObj.voice.wake_word_enabled = store.voiceWakeWordEnabled;
        baseObj.voice.idle_unload_s = store.voiceIdleUnloadS;

        baseObj.agents = (typeof baseObj.agents === "object" && baseObj.agents !== null) ? baseObj.agents : {};
        baseObj.agents.enabled = store.agentsEnabled;
        baseObj.agents.max_concurrent = store.agentsMaxConcurrent;
        baseObj.agents.max_steps_per_task = store.agentsMaxStepsPerTask;
        baseObj.agents.require_plan_approval = store.agentsRequirePlanApproval;
        baseObj.agents.allowed_project_roots = store.agentsAllowedProjectRoots.slice();

        baseObj.integrations = (typeof baseObj.integrations === "object" && baseObj.integrations !== null) ? baseObj.integrations : {};
        baseObj.integrations.skills_enabled = store.integrationsSkillsEnabled;
        baseObj.integrations.skills_dir = store.integrationsSkillsDir;
        baseObj.integrations.disabled_skills = store.integrationsDisabledSkills.slice();
        baseObj.integrations.mcp_servers = JSON.parse(JSON.stringify(store.integrationsMcpServers || []));
        baseObj.integrations.mcp_config_path = store.integrationsMcpConfigPath;

        baseObj.research = (typeof baseObj.research === "object" && baseObj.research !== null) ? baseObj.research : {};
        baseObj.research.enabled = store.researchEnabled;
        baseObj.research.search_provider = store.researchSearchProvider;
        baseObj.research.searxng_url = store.researchSearxngUrl;
        baseObj.research.max_fetch_bytes = store.researchMaxFetchBytes;
        baseObj.research.excluded_paths = store.researchExcludedPaths.slice();
        baseObj.research.max_index_file_mb = store.researchMaxIndexFileMb;

        baseObj.automation = (typeof baseObj.automation === "object" && baseObj.automation !== null) ? baseObj.automation : {};
        baseObj.automation.enabled = store.automationEnabled;
        baseObj.automation.timezone = store.automationTimezone;
        baseObj.automation.max_concurrent_routines = store.automationMaxConcurrentRoutines;
        baseObj.automation.systemd_user_timer = store.automationSystemdUserTimer;

        store._lastParsedRaw = baseObj;
        store._lastSelfWriteMs = Date.now();
        const payload = JSON.stringify(baseObj, null, 2) + "\n";
        saveProc.command = [
            "sh",
            "-c",
            "mkdir -p \"$(dirname \"$1\")\" && if [ -f \"$1\" ]; then cp \"$1\" \"$1.bak\"; fi && printf '%s' \"$2\" > \"$1\"",
            "save-config",
            store.configPath,
            payload
        ];
        saveProc.running = true;
    }

    function scheduleSave() {
        saveDebounceTimer.restart();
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
        const val = !!enabled;
        store.dockAutoHide = val;
        store.dockDodgeWindows = val;
        store.saveConfig();
    }

    function setDoNotDisturb(enabled) {
        const val = !!enabled;
        if (store.doNotDisturb === val) return;
        store.doNotDisturb = val;
        store.scheduleSave();
    }

    function setCaffeineEnabled(enabled) {
        const val = !!enabled;
        if (store.caffeineEnabled === val) return;
        store.caffeineEnabled = val;
        store.scheduleSave();
    }

    function setNightLightEnabled(enabled) {
        const val = !!enabled;
        if (store.nightLightEnabled === val) return;
        store.nightLightEnabled = val;
        store.scheduleSave();
    }

    function setReducedMotion(enabled) {
        const val = !!enabled;
        if (store.reducedMotion === val) return;
        store.reducedMotion = val;
        store.scheduleSave();
    }

    function setPotatoMode(enabled) {
        const val = !!enabled;
        store.potatoMode = val;
        if (val) {
            store.reducedMotion = true;
            if (store.blurSize > 3) store.blurSize = 3;
            store.applyHyprDecoration();
        }
        store.saveConfig();
    }

    function setSpotlightExcludedDirs(dirs) {
        const cleaned = [];
        for (let i = 0; i < dirs.length; i++) {
            const d = String(dirs[i] || "").trim();
            if (d !== "" && cleaned.indexOf(d) < 0) cleaned.push(d);
        }
        store.spotlightExcludedDirs = cleaned;
        store.saveConfig();
    }

    function setShowDesktopWidgets(enabled) {
        const val = !!enabled;
        if (store.showDesktopWidgets === val) return;
        store.showDesktopWidgets = val;
        store.scheduleSave();
    }

    function setWidgetEnabled(widgetId, enabled) {
        const val = !!enabled;
        if (widgetId === "clock") store.widgetClockEnabled = val;
        else if (widgetId === "media") store.widgetMediaEnabled = val;
        else if (widgetId === "weather") store.widgetWeatherEnabled = val;
        else if (widgetId === "scratchpad") store.widgetScratchpadEnabled = val;
        else if (widgetId === "rings") store.widgetRingsEnabled = val;
        store.scheduleSave();
    }

    function setWidgetSizePreset(widgetId, preset) {
        const p = (preset === "compact" || preset === "expanded") ? preset : "medium";
        if (widgetId === "clock") store.widgetClockSize = p;
        else if (widgetId === "media") store.widgetMediaSize = p;
        else if (widgetId === "weather") store.widgetWeatherSize = p;
        else if (widgetId === "scratchpad") store.widgetScratchpadSize = p;
        else if (widgetId === "rings") store.widgetRingsSize = p;
        store.scheduleSave();
    }

    function resetWidgetLayout() {
        store.widgetClockEnabled = true;
        store.widgetMediaEnabled = true;
        store.widgetWeatherEnabled = true;
        store.widgetScratchpadEnabled = true;
        store.widgetRingsEnabled = true;
        store.widgetClockSize = "medium";
        store.widgetMediaSize = "medium";
        store.widgetWeatherSize = "medium";
        store.widgetScratchpadSize = "medium";
        store.widgetRingsSize = "medium";
        store.saveConfig();
        store.widgetActionName = "reset";
        store.widgetActionSeq++;
    }

    function resetDesktopLayout() {
        store.desktopIconSize = 56;
        store.desktopGridSpacing = 24;
        store.desktopUseStacks = false;
        store.desktopShowItemInfo = true;
        store.desktopSortBy = "none";
        store.saveConfig();
        store.desktopActionName = "reset";
        store.desktopActionSeq++;
    }

    function setClock24h(enabled) {
        store.clock24h = !!enabled;
        store.clockFormat = store.clock24h ? "HH:mm" : "hh:mm AP";
        store.scheduleSave();
    }

    function applyHyprDecoration() {
        hyprKeywordProc.command = [
            "hyprctl",
            "--batch",
            "keyword decoration:rounding " + store.windowRounding + "; keyword decoration:blur:size " + store.blurSize
        ];
        hyprKeywordProc.running = true;
    }

    function applyWallpaper(path) {
        if (!path || path.trim() === "") return;
        store.wallpaperPath = path;
        store.wallpaperMode = "static";
        store.saveConfig();
        wallpaperProc.command = [
            store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
            "static",
            path
        ];
        wallpaperProc.running = true;
    }

    function applyLiveWallpaper(path) {
        if (!path || path.trim() === "") return;
        store.liveWallpaperPath = path;
        store.wallpaperMode = "live";
        store.saveConfig();
        wallpaperProc.command = [
            store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
            "live",
            path
        ];
        wallpaperProc.running = true;
    }

    function setWallpaperMode(mode) {
        if (!store.isValidWallpaperMode(mode)) return;
        store.wallpaperMode = mode;
        store.saveConfig();
        const target = mode === "live" ? store.liveWallpaperPath : store.wallpaperPath;
        if (target && target.trim() !== "") {
            wallpaperProc.command = [
                store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
                mode,
                target
            ];
            wallpaperProc.running = true;
        }
    }

    function setWallpaperDir(dirPath) {
        store.wallpaperDir = (dirPath || "").trim();
        store.saveConfig();
    }

    function setLiveWallpaperDir(dirPath) {
        store.liveWallpaperDir = (dirPath || "").trim();
        store.saveConfig();
    }

    function setSkillEnabled(skillName, enabled) {
        const cleaned = String(skillName || "").trim();
        if (cleaned === "") return;
        const low = cleaned.toLowerCase();
        const next = [];
        const cur = store.integrationsDisabledSkills || [];
        for (let i = 0; i < cur.length; i++) {
            const item = String(cur[i] || "").trim();
            if (item !== "" && item.toLowerCase() !== low) {
                next.push(item);
            }
        }
        if (!enabled) {
            next.push(cleaned);
        }
        store.integrationsDisabledSkills = next;
        store.saveConfig();
    }

    function setMcpServerEnabled(serverName, enabled) {
        const cleaned = String(serverName || "").trim();
        if (cleaned === "") return;
        const list = JSON.parse(JSON.stringify(store.integrationsMcpServers || []));
        let updated = false;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].name || "") === cleaned) {
                list[i].enabled = !!enabled;
                updated = true;
                break;
            }
        }
        if (updated) {
            store.integrationsMcpServers = list;
            store.saveConfig();
        }
    }

    function setResearchExcludedPaths(paths) {
        const cleaned = [];
        for (let i = 0; i < (paths || []).length; i++) {
            const p = String(paths[i] || "").trim();
            if (p !== "" && cleaned.indexOf(p) < 0) cleaned.push(p);
        }
        store.researchExcludedPaths = cleaned;
        store.saveConfig();
    }

    function setResearchSearxngUrl(urlText) {
        const cleaned = String(urlText || "").trim();
        if (cleaned !== "" && !cleaned.startsWith("http://") && !cleaned.startsWith("https://")) {
            return;
        }
        store.researchSearxngUrl = cleaned;
        store.saveConfig();
    }

    function setAutomationTimezone(tzText) {
        const cleaned = String(tzText || "").trim() || "local";
        store.automationTimezone = cleaned;
        store.saveConfig();
    }

    function setWeatherLocation(name, lat, lon) {
        const cleanName = (name || "").trim();
        if (cleanName === "" || isNaN(lat) || isNaN(lon)) return;
        if (lat < -90.0 || lat > 90.0 || lon < -180.0 || lon > 180.0) return;
        store.weatherLocation = cleanName;
        store.weatherLat = Math.round(Number(lat) * 10000) / 10000;
        store.weatherLon = Math.round(Number(lon) * 10000) / 10000;
        store.saveConfig();
    }

    Timer {
        id: saveDebounceTimer
        interval: 120
        repeat: false
        onTriggered: store.saveConfig()
    }

    Process {
        id: saveProc
        command: ["true"]
        running: false
    }

    Process {
        id: hyprKeywordProc
        command: ["true"]
        running: false
    }

    Process {
        id: wallpaperProc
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
        onFileChanged: {
            if (Date.now() - store._lastSelfWriteMs > 500) {
                configFile.reload();
            }
        }
        onLoadFailed: function(error) {
            store.resetDefaults();
        }
    }
}
