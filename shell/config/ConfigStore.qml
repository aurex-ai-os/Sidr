import QtQuick
import Quickshell
import Quickshell.Io
import "../themes"
import "../themes/ThemePalette.js" as ThemePalette

Item {
    id: store
    visible: false

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string configPath: store.homeDir + "/.config/ai-native-shell/config.json"
    readonly property string qtThemeSyncScript: Tokens.repoRoot + "/services/src/ai_shell/qt_theme_sync.py"
    readonly property string wallpaperLibraryDir: store.homeDir + "/Pictures/Wallpaper"
    readonly property string defaultWallpaper: "/usr/share/wallpapers/Mokka-tree/contents/images/3840x2160.jpg"
    readonly property var defaultPinnedApps: ["kitty", "zen", "org.kde.dolphin", "btop"]

    // Validated defaults (synchronized with services/src/ai_shell/config.py)
    property bool aiEnabled: false
    property string themeName: "catppuccin-mocha-mokka"
    property string themePreset: "mokka"             // "mokka" | "ryoku-noir" | "nord-slate"
    property string themeAccentColor: "#cba6f7"
    property string appearanceMode: "auto"
    property var themePaletteOverrides: ({})
    property bool themeWallpaperSync: false
    property bool themeSyncGtkQt: false
    property bool themeSyncHyprlandBorder: false
    property string themeIconPreset: "adaptive-mono"
    property string themeIconTintMode: "theme"
    property string themeIconTintColor: "#7C83FF"
    property string themeSystemIconTheme: ""
    property var themeUserPresets: []
    property string themeFontSans: "Inter"
    property string themeFontMono: "JetBrainsMono Nerd Font"
    property bool reducedMotion: false
    property bool potatoMode: false
    property real glassOpacity: 0.62
    property int windowRounding: 13
    property int blurSize: 9
    property string wallpaperPath: store.defaultWallpaper
    property string wallpaperMode: "static"          // "static" | "live"
    property string liveWallpaperPath: ""
    property string wallpaperDir: store.wallpaperLibraryDir
    property string liveWallpaperDir: store.wallpaperLibraryDir

    property int panelHeight: 38
    property int workspaceCount: 10
    property bool showEmptyWorkspaces: false
    property string barPosition: "top"               // "top" | "bottom"
    property bool showActiveTitle: true
    property bool showDynamicNotch: true
    property bool clock24h: true
    property string clockFormat: "HH:mm"
    property string barStyle: "minimal-pills"        // "minimal-pills" | "liquid" | "ricelin"
    property bool showAiPlaceholder: true
    property bool showDesktopWidgets: true
    property string desktopClockPosition: "top-left" // "top-left" | "top-center" | "top-right"
    property bool widgetClockEnabled: true
    property bool widgetMediaEnabled: true
    property bool widgetWeatherEnabled: true
    property bool widgetScratchpadEnabled: true
    property bool widgetRingsEnabled: true
    property bool widgetMondClockEnabled: false
    property bool widgetMondMediaEnabled: false
    property bool widgetMondWeatherEnabled: false
    property bool widgetMondTrashEnabled: false
    property string widgetClockSize: "medium"
    property string widgetMediaSize: "medium"
    property string widgetWeatherSize: "medium"
    property string widgetScratchpadSize: "medium"
    property string widgetRingsSize: "medium"
    property string widgetMondClockSize: "medium"
    property string widgetMondMediaSize: "medium"
    property string widgetMondWeatherSize: "medium"
    property string widgetMondTrashSize: "medium"
    property bool mondStyleFrameless: true
    property alias mondFrameless: store.mondStyleFrameless
    property string mondAccentColor: "#e87d1e"
    property string mondTextColor: ""
    property bool mondClockStencil: true
    property bool mondClockUse12h: true
    property alias mondClock12h: store.mondClockUse12h
    property bool mondClockShowDashes: true
    property alias mondClockDashes: store.mondClockShowDashes
    property string mondWeatherUnit: "F"
    property string mondWeatherCity: ""
    property bool mondMediaShowTimes: true
    property bool mondMediaShowControls: true
    property string mondTrashLabel: "RECYCLE BIN"
    property string mondTrashAlign: "right"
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
    property var aiHybridSlots: ({})
    property var aiEffortLevels: ({})
    property bool aiLiteMode: false
    property string aiNotchStyle: "dock_pill"
    property bool aiKeepReplies: true
    property bool aiCompanionFloating: false
    property string aiCompanionSize: "default"
    property var aiCompanionPin: null
    property bool aiGameModeSidebar: false
    property real aiDaemonIdleTtlS: 300.0
    property string aiSyncDir: ""
    property bool aiAutoLearnSkills: true
    property bool safetyLocalOnly: true
    property int safetyMaxAutonomousTier: 1
    property int safetyRequireConfirmationFromTier: 2
    property bool safetyAuditLogEnabled: true
    property var safetyProtectedPaths: ["/etc", "/usr", "/boot", "/var", "/root", "/sys", "/proc", "/dev"]
    readonly property var defaultSafetyProtectedPaths: ["/etc", "/usr", "/boot", "/var", "/root", "/sys", "/proc", "/dev"]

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
    property string voiceWakeWord: "Hey Sidr"
    property bool voiceLiveMode: false
    property bool voiceSfxEnabled: true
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
    property var automationFocusDistractions: []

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
    property bool updatesRemindOnStartup: true
    property bool updatesAutoReload: true
    property bool updatesSyncConfig: false

    property bool loadedFromFile: false
    property bool _themeIntegrationsScheduled: false
    property var _lastParsedRaw: ({})
    property double _lastSelfWriteMs: 0
    property bool _savePending: false
    property string _pendingSaveLine: ""

    function normalizeAppId(appId) {
        if (!appId) return "";
        return String(appId).trim().toLowerCase().replace(/\.desktop$/, "");
    }

    function isValidTheme(preset) {
        return ["ocean-blue", "royal-purple", "emerald", "rose", "amber", "graphite",
                "arctic-white", "midnight", "sunset", "lavender-light", "mokka",
                "ryoku-noir", "nord-slate"].indexOf(preset) >= 0;
    }

    function isValidAppearanceMode(mode) {
        return mode === "auto" || mode === "light" || mode === "dark";
    }

    function isValidIconTintMode(mode) {
        return mode === "theme" || mode === "accent" || mode === "preset" || mode === "custom";
    }

    function isValidIconPreset(preset) {
        return ["adaptive-mono", "accent-glow", "cyber-cyan", "royal-violet",
                "emerald-mint", "sunset-coral", "warm-amber", "nordic-slate"].indexOf(preset) >= 0;
    }

    function sanitizePaletteOverrides(raw) {
        const clean = {};
        if (!raw || typeof raw !== "object" || Array.isArray(raw)) return clean;
        const keys = ThemePalette.semanticKeys;
        for (let i = 0; i < keys.length; i++) {
            const key = keys[i];
            if (ThemePalette.isValidHex(raw[key])) clean[key] = raw[key].toUpperCase();
        }
        return clean;
    }

    function isValidBarStyle(style) {
        return style === "minimal-pills" || style === "liquid" || style === "ricelin";
    }

    function setBarStyle(style) {
        const norm = String(style || "").trim();
        if (!store.isValidBarStyle(norm)) return false;
        if (store.barStyle !== norm) {
            store.barStyle = norm;
        }
        store.saveConfig();
        return true;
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

    function isWallpaperInLibrary(path) {
        const candidate = String(path || "");
        return candidate.startsWith(store.wallpaperLibraryDir + "/");
    }

    function isValidAiProvider(providerName) {
        return ["auto", "omniroute", "ollama", "llamacpp", "gemini", "anthropic", "openai", "openrouter", "offline"].indexOf(providerName) >= 0;
    }

    function isValidSttBackend(backend) {
        return ["auto", "parakeet", "whisper.cpp", "faster-whisper", "vosk", "cloud"].indexOf(backend) >= 0;
    }

    function isValidTtsBackend(backend) {
        return ["auto", "piper", "espeak-ng", "spd-say", "voicestudio", "cloud"].indexOf(backend) >= 0;
    }

    function isValidTimezone(tzText) {
        const cleaned = String(tzText || "").trim();
        if (cleaned === "") return false;
        const lower = cleaned.toLowerCase();
        return lower === "local" || lower === "utc" || /^[A-Za-z0-9_+-]+(?:\/[A-Za-z0-9_+-]+){1,2}$/.test(cleaned);
    }

    function resetDefaults() {
        store.aiEnabled = false;
        store.themeName = "catppuccin-mocha-mokka";
        store.themePreset = "mokka";
        store.themeAccentColor = "#cba6f7";
        store.appearanceMode = "auto";
        store.themePaletteOverrides = ({});
        store.themeWallpaperSync = false;
        store.themeSyncGtkQt = false;
        store.themeSyncHyprlandBorder = false;
        store.themeIconPreset = "adaptive-mono";
        store.themeIconTintMode = "theme";
        store.themeIconTintColor = "#7C83FF";
        store.themeSystemIconTheme = "";
        store.themeUserPresets = [];
        store.themeFontSans = "Inter";
        store.themeFontMono = "JetBrainsMono Nerd Font";
        store.reducedMotion = false;
        store.potatoMode = false;
        store.glassOpacity = 0.62;
        store.windowRounding = 13;
        store.blurSize = 9;
        store.wallpaperPath = store.defaultWallpaper;
        store.wallpaperMode = "static";
        store.liveWallpaperPath = "";
        store.wallpaperDir = store.wallpaperLibraryDir;
        store.liveWallpaperDir = store.wallpaperLibraryDir;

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
        store.widgetMondClockEnabled = false;
        store.widgetMondMediaEnabled = false;
        store.widgetMondWeatherEnabled = false;
        store.widgetMondTrashEnabled = false;
        store.widgetClockSize = "medium";
        store.widgetMediaSize = "medium";
        store.widgetWeatherSize = "medium";
        store.widgetScratchpadSize = "medium";
        store.widgetRingsSize = "medium";
        store.widgetMondClockSize = "medium";
        store.widgetMondMediaSize = "medium";
        store.widgetMondWeatherSize = "medium";
        store.widgetMondTrashSize = "medium";
        store.mondStyleFrameless = true;
        store.mondAccentColor = "#e87d1e";
        store.mondTextColor = "";
        store.mondClockStencil = true;
        store.mondClockUse12h = true;
        store.mondClockShowDashes = true;
        store.mondWeatherUnit = "F";
        store.mondWeatherCity = "";
        store.mondMediaShowTimes = true;
        store.mondMediaShowControls = true;
        store.mondTrashLabel = "RECYCLE BIN";
        store.mondTrashAlign = "right";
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
        store.safetyMaxAutonomousTier = 1;
        store.safetyRequireConfirmationFromTier = 2;
        store.safetyAuditLogEnabled = true;
        store.safetyProtectedPaths = store.defaultSafetyProtectedPaths.slice();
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
        store.voiceWakeWord = "Hey Sidr";
        store.voiceIdleUnloadS = 30.0;
        store.agentsEnabled = true;
        store.agentsMaxConcurrent = 2;
        store.agentsMaxStepsPerTask = 12;
        store.agentsRequirePlanApproval = true;
        store.aiHybridSlots = ({});
        store.aiEffortLevels = ({});
        store.aiLiteMode = false;
        store.aiNotchStyle = "dock_pill";
        store.aiKeepReplies = true;
        store.aiCompanionFloating = false;
        store.aiCompanionSize = "default";
        store.aiCompanionPin = null;
        store.aiGameModeSidebar = false;
        store.aiDaemonIdleTtlS = 300.0;
        store.aiSyncDir = "";
        store.aiAutoLearnSkills = true;
        store.voiceLiveMode = false;
        store.voiceSfxEnabled = true;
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
        store.automationFocusDistractions = [];
        store.exeDxvkEnabled = true;
        store.exeIsolateHome = true;
        store.exeAutoHealEnabled = true;
        store.exeDiskCapMb = 1024;
        store.exeDirectMsixUnpack = true;
        store.exeAutoEscalateVm = true;
        store.exeVmProfile = "auto";
        store.updatesAutoCheck = true;
        store.updatesRemindOnStartup = true;
        store.updatesAutoReload = true;
        store.updatesSyncConfig = false;
        store.loadedFromFile = false;
        store._lastParsedRaw = {};
    }

    function resetAllToDefaults() {
        const prevProfile = (store._lastParsedRaw && typeof store._lastParsedRaw.profile === "object" && store._lastParsedRaw.profile !== null)
                            ? JSON.parse(JSON.stringify(store._lastParsedRaw.profile))
                            : null;
        store.resetDefaults();
        store.loadedFromFile = true;
        if (prevProfile !== null) {
            store._lastParsedRaw = { profile: prevProfile };
        }
        store.saveConfig();
        store.applyHyprDecoration();
        if (store.wallpaperPath && store.wallpaperPath.trim() !== "") {
            wallpaperProc.command = [
                store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
                "static",
                store.wallpaperPath
            ];
            wallpaperProc.running = true;
        }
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
            store.themeName = (typeof theme.name === "string" && theme.name.trim() !== "") ? theme.name.trim() : "catppuccin-mocha-mokka";
            store.themePreset = store.isValidTheme(theme.preset) ? theme.preset : "mokka";
            store.themeAccentColor = (typeof theme.accent_color === "string" && /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(theme.accent_color)) ? theme.accent_color : "#cba6f7";
            store.appearanceMode = store.isValidAppearanceMode(theme.appearance_mode) ? theme.appearance_mode : "auto";
            store.themePaletteOverrides = store.sanitizePaletteOverrides(theme.palette_overrides);
            store.themeWallpaperSync = theme.wallpaper_sync === true;
            store.themeSyncGtkQt = theme.sync_gtk_qt === true;
            store.themeSyncHyprlandBorder = theme.sync_hyprland_border === true;
            store.themeIconPreset = store.isValidIconPreset(theme.icon_preset) ? theme.icon_preset : "adaptive-mono";
            store.themeIconTintMode = store.isValidIconTintMode(theme.icon_tint_mode) ? theme.icon_tint_mode : "theme";
            store.themeIconTintColor = ThemePalette.isValidHex(theme.icon_tint_color) ? theme.icon_tint_color : "#7C83FF";
            store.themeSystemIconTheme = (typeof theme.system_icon_theme === "string") ? theme.system_icon_theme.trim() : "";
            store.themeUserPresets = Array.isArray(theme.user_presets) ? theme.user_presets.filter(entry =>
                entry && typeof entry === "object" && typeof entry.name === "string" &&
                typeof entry.preset === "string" && store.isValidTheme(entry.preset) &&
                ThemePalette.isValidHex(entry.accent_color)
            ).slice(0, 24) : [];
            store.themeFontSans = (typeof theme.font_sans === "string" && theme.font_sans.trim() !== "") ? theme.font_sans.trim() : "Inter";
            store.themeFontMono = (typeof theme.font_mono === "string" && theme.font_mono.trim() !== "") ? theme.font_mono.trim() : "JetBrainsMono Nerd Font";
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
            // Wallpaper browsing is intentionally rooted in one library folder.
            // Ignore old user-selected scan roots without changing active wallpaper files.
            store.wallpaperDir = store.wallpaperLibraryDir;
            store.liveWallpaperDir = store.wallpaperLibraryDir;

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
            store.widgetMondClockEnabled = (typeof panel.widget_mond_clock_enabled === "boolean") ? panel.widget_mond_clock_enabled : false;
            store.widgetMondMediaEnabled = (typeof panel.widget_mond_media_enabled === "boolean") ? panel.widget_mond_media_enabled : false;
            store.widgetMondWeatherEnabled = (typeof panel.widget_mond_weather_enabled === "boolean") ? panel.widget_mond_weather_enabled : false;
            store.widgetMondTrashEnabled = (typeof panel.widget_mond_trash_enabled === "boolean") ? panel.widget_mond_trash_enabled : false;
            store.widgetClockSize = (panel.widget_clock_size === "compact" || panel.widget_clock_size === "expanded") ? panel.widget_clock_size : "medium";
            store.widgetMediaSize = (panel.widget_media_size === "compact" || panel.widget_media_size === "expanded") ? panel.widget_media_size : "medium";
            store.widgetWeatherSize = (panel.widget_weather_size === "compact" || panel.widget_weather_size === "expanded") ? panel.widget_weather_size : "medium";
            store.widgetScratchpadSize = (panel.widget_scratchpad_size === "compact" || panel.widget_scratchpad_size === "expanded") ? panel.widget_scratchpad_size : "medium";
            store.widgetRingsSize = (panel.widget_rings_size === "compact" || panel.widget_rings_size === "expanded") ? panel.widget_rings_size : "medium";
            store.widgetMondClockSize = (panel.widget_mond_clock_size === "compact" || panel.widget_mond_clock_size === "expanded") ? panel.widget_mond_clock_size : "medium";
            store.widgetMondMediaSize = (panel.widget_mond_media_size === "compact" || panel.widget_mond_media_size === "expanded") ? panel.widget_mond_media_size : "medium";
            store.widgetMondWeatherSize = (panel.widget_mond_weather_size === "compact" || panel.widget_mond_weather_size === "expanded") ? panel.widget_mond_weather_size : "medium";
            store.widgetMondTrashSize = (panel.widget_mond_trash_size === "compact" || panel.widget_mond_trash_size === "expanded") ? panel.widget_mond_trash_size : "medium";
            store.mondStyleFrameless = (typeof panel.mond_frameless === "boolean") ? panel.mond_frameless : true;
            store.mondAccentColor = ThemePalette.isValidHex(panel.mond_accent_color) ? panel.mond_accent_color : "#e87d1e";
            store.mondTextColor = (typeof panel.mond_text_color === "string" && (panel.mond_text_color === "" || ThemePalette.isValidHex(panel.mond_text_color)))
                                  ? panel.mond_text_color : "";
            store.mondClockStencil = (typeof panel.mond_clock_stencil === "boolean") ? panel.mond_clock_stencil : true;
            store.mondClockUse12h = (typeof panel.mond_clock_12h === "boolean") ? panel.mond_clock_12h : true;
            store.mondClockShowDashes = (typeof panel.mond_clock_dashes === "boolean") ? panel.mond_clock_dashes : true;
            store.mondWeatherUnit = (panel.mond_weather_unit === "C") ? "C" : "F";
            store.mondWeatherCity = (typeof panel.mond_weather_city === "string") ? panel.mond_weather_city.trim() : "";
            store.mondMediaShowTimes = (typeof panel.mond_media_show_times === "boolean") ? panel.mond_media_show_times : true;
            store.mondMediaShowControls = (typeof panel.mond_media_show_controls === "boolean") ? panel.mond_media_show_controls : true;
            store.mondTrashLabel = (typeof panel.mond_trash_label === "string" && panel.mond_trash_label.trim() !== "")
                                   ? panel.mond_trash_label.trim() : "RECYCLE BIN";
            store.mondTrashAlign = (panel.mond_trash_align === "left") ? "left" : "right";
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
            store.dockAutoHide = (typeof panel.dock_auto_hide === "boolean") ? panel.dock_auto_hide : dodge;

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
            const rawProv = typeof aiSec.provider === "string" ? aiSec.provider.trim().toLowerCase() : "auto";
            store.aiProvider = store.isValidAiProvider(rawProv) ? rawProv : "auto";
            store.aiModel = typeof aiSec.model === "string" ? aiSec.model : "";
            store.aiMemoryPaused = (typeof aiSec.memory_paused === "boolean") ? aiSec.memory_paused : false;
            store.aiApprovalStrictness = (aiSec.approval_strictness === "strict") ? "strict" : "balanced";
            if (Array.isArray(aiSec.provider_priority) && aiSec.provider_priority.length > 0) {
                const priCleaned = [];
                for (let k = 0; k < aiSec.provider_priority.length; k++) {
                    const pName = String(aiSec.provider_priority[k] || "").trim().toLowerCase();
                    if (pName !== "" && pName !== "auto" && store.isValidAiProvider(pName) && priCleaned.indexOf(pName) < 0) {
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
            store.aiHybridSlots = (typeof aiSec.hybrid_slots === "object" && aiSec.hybrid_slots !== null && !Array.isArray(aiSec.hybrid_slots))
                                  ? JSON.parse(JSON.stringify(aiSec.hybrid_slots))
                                  : ({});
            store.aiEffortLevels = (typeof aiSec.effort_levels === "object" && aiSec.effort_levels !== null && !Array.isArray(aiSec.effort_levels))
                                   ? JSON.parse(JSON.stringify(aiSec.effort_levels))
                                   : ({});
            store.aiLiteMode = (typeof aiSec.lite_mode === "boolean") ? aiSec.lite_mode : false;
            const nSty = String(aiSec.notch_style || "dock_pill").trim().toLowerCase();
            store.aiNotchStyle = (nSty === "top_drop" || nSty === "top_spread") ? nSty : "dock_pill";
            store.aiKeepReplies = (typeof aiSec.keep_replies === "boolean") ? aiSec.keep_replies : true;
            store.aiCompanionFloating = (typeof aiSec.companion_floating === "boolean") ? aiSec.companion_floating : false;
            const cSz = String(aiSec.companion_size || "default").trim().toLowerCase();
            store.aiCompanionSize = (cSz === "compact" || cSz === "cursor") ? cSz : "default";
            store.aiCompanionPin = (typeof aiSec.companion_pin === "object" && aiSec.companion_pin !== null && !Array.isArray(aiSec.companion_pin))
                                   ? JSON.parse(JSON.stringify(aiSec.companion_pin))
                                   : null;
            store.aiGameModeSidebar = (typeof aiSec.game_mode_sidebar === "boolean") ? aiSec.game_mode_sidebar : false;
            const dTtl = aiSec.daemon_idle_ttl_s;
            store.aiDaemonIdleTtlS = (typeof dTtl === "number" && (dTtl === 0 || (dTtl >= 10.0 && dTtl <= 3600.0))) ? dTtl : 300.0;
            store.aiSyncDir = (typeof aiSec.sync_dir === "string") ? aiSec.sync_dir.trim() : "";
            store.aiAutoLearnSkills = (typeof aiSec.auto_learn_skills === "boolean") ? aiSec.auto_learn_skills : true;

            const safetySec = (typeof parsed.safety === "object" && parsed.safety !== null) ? parsed.safety : {};
            store.safetyLocalOnly = (typeof safetySec.local_only === "boolean") ? safetySec.local_only : true;
            const maxAut = safetySec.max_autonomous_tier;
            store.safetyMaxAutonomousTier = (typeof maxAut === "number" && Number.isInteger(maxAut) && maxAut >= 0 && maxAut <= 2) ? maxAut : 1;
            const reqConf = safetySec.require_confirmation_from_tier;
            store.safetyRequireConfirmationFromTier = (typeof reqConf === "number" && Number.isInteger(reqConf) && reqConf > store.safetyMaxAutonomousTier && reqConf <= 3)
                                                      ? reqConf
                                                      : Math.max(2, store.safetyMaxAutonomousTier + 1);
            store.safetyAuditLogEnabled = (typeof safetySec.audit_log_enabled === "boolean") ? safetySec.audit_log_enabled : true;
            if (Array.isArray(safetySec.protected_paths)) {
                const pClean = safetySec.protected_paths.map(function(p) { return String(p || "").trim(); }).filter(function(p) { return p !== ""; });
                store.safetyProtectedPaths = pClean.length > 0 ? pClean : store.defaultSafetyProtectedPaths.slice();
            } else {
                store.safetyProtectedPaths = store.defaultSafetyProtectedPaths.slice();
            }

            const cuSec = (typeof parsed.computer_use === "object" && parsed.computer_use !== null) ? parsed.computer_use : {};
            store.computerUseEnabled = (typeof cuSec.enabled === "boolean") ? cuSec.enabled : true;
            store.computerUseAllowInputControl = (typeof cuSec.allow_input_control === "boolean") ? cuSec.allow_input_control : false;
            store.computerUseAllowCloudVision = (typeof cuSec.allow_cloud_vision === "boolean") ? cuSec.allow_cloud_vision : false;
            store.computerUseRetainScreenshots = (typeof cuSec.retain_screenshots === "boolean") ? cuSec.retain_screenshots : false;

            const vSec = (typeof parsed.voice === "object" && parsed.voice !== null) ? parsed.voice : {};
            store.voiceEnabled = (typeof vSec.enabled === "boolean") ? vSec.enabled : true;
            store.voiceMuted = (typeof vSec.muted === "boolean") ? vSec.muted : false;
            const rawStt = typeof vSec.stt_backend === "string" ? vSec.stt_backend.trim().toLowerCase() : "auto";
            store.voiceSttBackend = store.isValidSttBackend(rawStt) ? rawStt : "auto";
            const rawTts = typeof vSec.tts_backend === "string" ? vSec.tts_backend.trim().toLowerCase() : "auto";
            store.voiceTtsBackend = store.isValidTtsBackend(rawTts) ? rawTts : "auto";
            store.voiceTtsVoice = (typeof vSec.tts_voice === "string") ? vSec.tts_voice : "";
            const vSpd = vSec.tts_speed;
            store.voiceTtsSpeed = (typeof vSpd === "number" && vSpd >= 0.5 && vSpd <= 2.5) ? vSpd : 1.0;
            store.voiceInputDevice = (typeof vSec.input_device === "string" && vSec.input_device.trim() !== "") ? vSec.input_device.trim() : "default";
            store.voiceOutputDevice = (typeof vSec.output_device === "string" && vSec.output_device.trim() !== "") ? vSec.output_device.trim() : "default";
            store.voiceAllowCloudVoice = (typeof vSec.allow_cloud_voice === "boolean") ? vSec.allow_cloud_voice : false;
            store.voiceWakeWordEnabled = (typeof vSec.wake_word_enabled === "boolean") ? vSec.wake_word_enabled : false;
            const vw = (typeof vSec.wake_word === "string") ? vSec.wake_word.trim() : "Hey Sidr";
            store.voiceWakeWord = (vw.length >= 2 && vw.length <= 40) ? vw : "Hey Sidr";
            store.voiceLiveMode = (typeof vSec.live_mode === "boolean") ? vSec.live_mode : false;
            store.voiceSfxEnabled = (typeof vSec.sfx_enabled === "boolean") ? vSec.sfx_enabled : true;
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
            const rawSxUrl = (typeof resSec.searxng_url === "string") ? resSec.searxng_url.trim() : "";
            store.researchSearxngUrl = (rawSxUrl === "" || rawSxUrl.startsWith("http://") || rawSxUrl.startsWith("https://")) ? rawSxUrl : "";
            const rFetch = resSec.max_fetch_bytes;
            store.researchMaxFetchBytes = (typeof rFetch === "number" && Number.isInteger(rFetch) && rFetch >= 1024 && rFetch <= 10485760) ? rFetch : 1048576;
            store.researchExcludedPaths = Array.isArray(resSec.excluded_paths)
                                          ? resSec.excluded_paths.map(function(p) { return String(p || "").trim(); }).filter(function(p) { return p !== ""; })
                                          : [];
            const rMb = resSec.max_index_file_mb;
            store.researchMaxIndexFileMb = (typeof rMb === "number" && Number.isInteger(rMb) && rMb >= 1 && rMb <= 100) ? rMb : 20;

            const autoSec = (typeof parsed.automation === "object" && parsed.automation !== null) ? parsed.automation : {};
            store.automationEnabled = (typeof autoSec.enabled === "boolean") ? autoSec.enabled : true;
            const autoTz = (typeof autoSec.timezone === "string" && store.isValidTimezone(autoSec.timezone)) ? autoSec.timezone.trim() : "local";
            store.automationTimezone = (autoTz.toLowerCase() === "local") ? "local" : autoTz;
            const aConc = autoSec.max_concurrent_routines;
            store.automationMaxConcurrentRoutines = (typeof aConc === "number" && Number.isInteger(aConc) && aConc >= 1 && aConc <= 4) ? aConc : 1;
            store.automationSystemdUserTimer = (typeof autoSec.systemd_user_timer === "boolean") ? autoSec.systemd_user_timer : false;
            store.automationFocusDistractions = Array.isArray(autoSec.focus_distractions)
                                                ? autoSec.focus_distractions.map(function(d) { return String(d || "").trim().toLowerCase(); }).filter(function(d) { return d !== ""; })
                                                : [];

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
            store.updatesRemindOnStartup = (typeof updSec.remind_on_startup === "boolean") ? updSec.remind_on_startup : true;
            store.updatesAutoReload = (typeof updSec.auto_reload === "boolean") ? updSec.auto_reload : true;
            store.updatesSyncConfig = (typeof updSec.sync_config === "boolean") ? updSec.sync_config : false;

            store.loadedFromFile = true;
            if (store.themeSyncHyprlandBorder) store.applyThemeBorderSync();
            if (store.themeSyncGtkQt) store.scheduleThemeIntegrations();
            else {
                store.applyGtkColorScheme(false);
                store.applyQtColorScheme(false);
            }
            if (store.themeWallpaperSync) store.sampleWallpaperAccent();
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
        baseObj.theme.name = store.themeName;
        baseObj.theme.preset = store.themePreset;
        baseObj.theme.accent_color = store.themeAccentColor;
        baseObj.theme.appearance_mode = store.appearanceMode;
        baseObj.theme.palette_overrides = store.sanitizePaletteOverrides(store.themePaletteOverrides);
        baseObj.theme.wallpaper_sync = store.themeWallpaperSync;
        baseObj.theme.sync_gtk_qt = store.themeSyncGtkQt;
        baseObj.theme.sync_hyprland_border = store.themeSyncHyprlandBorder;
        baseObj.theme.icon_preset = store.themeIconPreset;
        baseObj.theme.icon_tint_mode = store.themeIconTintMode;
        baseObj.theme.icon_tint_color = store.themeIconTintColor;
        baseObj.theme.system_icon_theme = store.themeSystemIconTheme;
        baseObj.theme.user_presets = store.themeUserPresets;
        baseObj.theme.font_sans = store.themeFontSans;
        baseObj.theme.font_mono = store.themeFontMono;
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
        baseObj.panel.clock_format = (store.clockFormat && store.clockFormat.trim() !== "")
                                     ? store.clockFormat
                                     : (store.clock24h ? "HH:mm" : "hh:mm AP");
        baseObj.panel.bar_style = store.barStyle;
        baseObj.panel.show_ai_placeholder = store.showAiPlaceholder;
        baseObj.panel.show_desktop_widgets = store.showDesktopWidgets;
        baseObj.panel.desktop_clock_position = store.desktopClockPosition;
        baseObj.panel.widget_clock_enabled = store.widgetClockEnabled;
        baseObj.panel.widget_media_enabled = store.widgetMediaEnabled;
        baseObj.panel.widget_weather_enabled = store.widgetWeatherEnabled;
        baseObj.panel.widget_scratchpad_enabled = store.widgetScratchpadEnabled;
        baseObj.panel.widget_rings_enabled = store.widgetRingsEnabled;
        baseObj.panel.widget_mond_clock_enabled = store.widgetMondClockEnabled;
        baseObj.panel.widget_mond_media_enabled = store.widgetMondMediaEnabled;
        baseObj.panel.widget_mond_weather_enabled = store.widgetMondWeatherEnabled;
        baseObj.panel.widget_mond_trash_enabled = store.widgetMondTrashEnabled;
        baseObj.panel.widget_clock_size = store.widgetClockSize;
        baseObj.panel.widget_media_size = store.widgetMediaSize;
        baseObj.panel.widget_weather_size = store.widgetWeatherSize;
        baseObj.panel.widget_scratchpad_size = store.widgetScratchpadSize;
        baseObj.panel.widget_rings_size = store.widgetRingsSize;
        baseObj.panel.widget_mond_clock_size = store.widgetMondClockSize;
        baseObj.panel.widget_mond_media_size = store.widgetMondMediaSize;
        baseObj.panel.widget_mond_weather_size = store.widgetMondWeatherSize;
        baseObj.panel.widget_mond_trash_size = store.widgetMondTrashSize;
        baseObj.panel.mond_frameless = store.mondStyleFrameless;
        baseObj.panel.mond_accent_color = ThemePalette.isValidHex(store.mondAccentColor) ? store.mondAccentColor : "#e87d1e";
        baseObj.panel.mond_text_color = (store.mondTextColor === "" || ThemePalette.isValidHex(store.mondTextColor)) ? store.mondTextColor : "";
        baseObj.panel.mond_clock_stencil = store.mondClockStencil;
        baseObj.panel.mond_clock_12h = store.mondClockUse12h;
        baseObj.panel.mond_clock_dashes = store.mondClockShowDashes;
        baseObj.panel.mond_weather_unit = (store.mondWeatherUnit === "C") ? "C" : "F";
        baseObj.panel.mond_weather_city = String(store.mondWeatherCity || "").trim();
        baseObj.panel.mond_media_show_times = store.mondMediaShowTimes;
        baseObj.panel.mond_media_show_controls = store.mondMediaShowControls;
        baseObj.panel.mond_trash_label = (String(store.mondTrashLabel || "").trim() !== "") ? String(store.mondTrashLabel).trim() : "RECYCLE BIN";
        baseObj.panel.mond_trash_align = (store.mondTrashAlign === "left") ? "left" : "right";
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
        baseObj.panel.dock_auto_hide = store.dockAutoHide;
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
        baseObj.ai.provider = store.isValidAiProvider(store.aiProvider) ? store.aiProvider : "auto";
        baseObj.ai.model = store.aiModel;
        baseObj.ai.memory_paused = store.aiMemoryPaused;
        baseObj.ai.approval_strictness = store.aiApprovalStrictness;
        baseObj.ai.provider_priority = (store.aiProviderPriority || []).filter(function(p) { return p !== "auto" && store.isValidAiProvider(p); });
        if (baseObj.ai.provider_priority.length === 0) baseObj.ai.provider_priority = store.defaultAiProviderPriority.slice();
        baseObj.ai.failover_enabled = store.aiFailoverEnabled;
        baseObj.ai.max_retries_per_provider = store.aiMaxRetriesPerProvider;
        baseObj.ai.hybrid_slots = JSON.parse(JSON.stringify(store.aiHybridSlots || {}));
        baseObj.ai.effort_levels = JSON.parse(JSON.stringify(store.aiEffortLevels || {}));
        baseObj.ai.lite_mode = store.aiLiteMode;
        baseObj.ai.notch_style = store.aiNotchStyle;
        baseObj.ai.keep_replies = store.aiKeepReplies;
        baseObj.ai.companion_floating = store.aiCompanionFloating;
        baseObj.ai.companion_size = store.aiCompanionSize;
        baseObj.ai.companion_pin = store.aiCompanionPin ? JSON.parse(JSON.stringify(store.aiCompanionPin)) : null;
        baseObj.ai.game_mode_sidebar = store.aiGameModeSidebar;
        baseObj.ai.daemon_idle_ttl_s = store.aiDaemonIdleTtlS;
        baseObj.ai.sync_dir = store.aiSyncDir;
        baseObj.ai.auto_learn_skills = store.aiAutoLearnSkills;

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
        baseObj.updates.remind_on_startup = store.updatesRemindOnStartup;
        baseObj.updates.auto_reload = store.updatesAutoReload;
        baseObj.updates.sync_config = store.updatesSyncConfig;

        baseObj.safety = (typeof baseObj.safety === "object" && baseObj.safety !== null) ? baseObj.safety : {};
        baseObj.safety.local_only = store.safetyLocalOnly;
        baseObj.safety.max_autonomous_tier = store.safetyMaxAutonomousTier;
        baseObj.safety.require_confirmation_from_tier = store.safetyRequireConfirmationFromTier;
        baseObj.safety.audit_log_enabled = store.safetyAuditLogEnabled;
        baseObj.safety.protected_paths = (store.safetyProtectedPaths && store.safetyProtectedPaths.length > 0)
                                          ? store.safetyProtectedPaths.slice()
                                          : store.defaultSafetyProtectedPaths.slice();

        baseObj.computer_use = (typeof baseObj.computer_use === "object" && baseObj.computer_use !== null) ? baseObj.computer_use : {};
        baseObj.computer_use.enabled = store.computerUseEnabled;
        baseObj.computer_use.allow_input_control = store.computerUseAllowInputControl;
        baseObj.computer_use.allow_cloud_vision = store.computerUseAllowCloudVision;
        baseObj.computer_use.retain_screenshots = store.computerUseRetainScreenshots;

        baseObj.voice = (typeof baseObj.voice === "object" && baseObj.voice !== null) ? baseObj.voice : {};
        baseObj.voice.enabled = store.voiceEnabled;
        baseObj.voice.muted = store.voiceMuted;
        baseObj.voice.stt_backend = store.isValidSttBackend(store.voiceSttBackend) ? store.voiceSttBackend : "auto";
        baseObj.voice.tts_backend = store.isValidTtsBackend(store.voiceTtsBackend) ? store.voiceTtsBackend : "auto";
        baseObj.voice.tts_voice = store.voiceTtsVoice;
        baseObj.voice.tts_speed = Math.round(store.voiceTtsSpeed * 100) / 100;
        baseObj.voice.input_device = store.voiceInputDevice;
        baseObj.voice.output_device = store.voiceOutputDevice;
        baseObj.voice.allow_cloud_voice = store.voiceAllowCloudVoice;
        baseObj.voice.wake_word_enabled = store.voiceWakeWordEnabled;
        baseObj.voice.wake_word = (store.voiceWakeWord && store.voiceWakeWord.trim().length >= 2) ? store.voiceWakeWord.trim() : "Hey Sidr";
        baseObj.voice.live_mode = store.voiceLiveMode;
        baseObj.voice.sfx_enabled = store.voiceSfxEnabled;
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
        baseObj.automation.timezone = store.isValidTimezone(store.automationTimezone) ? store.automationTimezone : "local";
        baseObj.automation.max_concurrent_routines = store.automationMaxConcurrentRoutines;
        baseObj.automation.systemd_user_timer = store.automationSystemdUserTimer;
        baseObj.automation.focus_distractions = (store.automationFocusDistractions || []).slice();

        store._lastParsedRaw = baseObj;
        if (saveProc.running) {
            store._savePending = true;
            return;
        }
        store._lastSelfWriteMs = Date.now();
        store._pendingSaveLine = JSON.stringify(baseObj);
        saveProc.command = [
            "python3",
            "-c",
            "import json,os,shutil,sys; from pathlib import Path\n"
            + "p=Path(sys.argv[1]).expanduser(); p.parent.mkdir(parents=True, exist_ok=True)\n"
            + "raw=sys.stdin.readline()\n"
            + "if not raw.strip(): sys.exit(1)\n"
            + "obj=json.loads(raw)\n"
            + "if p.is_file(): shutil.copy2(p, p.with_name(p.name+'.bak'))\n"
            + "tmp=p.with_name(p.name+'.tmp')\n"
            + "tmp.write_text(json.dumps(obj, indent=2)+'\\n', encoding='utf-8')\n"
            + "os.replace(tmp, p)",
            store.configPath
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
        else if (widgetId === "mond_clock") store.widgetMondClockEnabled = val;
        else if (widgetId === "mond_media") store.widgetMondMediaEnabled = val;
        else if (widgetId === "mond_weather") store.widgetMondWeatherEnabled = val;
        else if (widgetId === "mond_trash") store.widgetMondTrashEnabled = val;
        store.scheduleSave();
    }

    function setWidgetSizePreset(widgetId, preset) {
        const p = (preset === "compact" || preset === "expanded") ? preset : "medium";
        if (widgetId === "clock") store.widgetClockSize = p;
        else if (widgetId === "media") store.widgetMediaSize = p;
        else if (widgetId === "weather") store.widgetWeatherSize = p;
        else if (widgetId === "scratchpad") store.widgetScratchpadSize = p;
        else if (widgetId === "rings") store.widgetRingsSize = p;
        else if (widgetId === "mond_clock") store.widgetMondClockSize = p;
        else if (widgetId === "mond_media") store.widgetMondMediaSize = p;
        else if (widgetId === "mond_weather") store.widgetMondWeatherSize = p;
        else if (widgetId === "mond_trash") store.widgetMondTrashSize = p;
        store.scheduleSave();
    }

    function applyMondDesktopSuite(enabled) {
        const on = !!enabled;
        if (on) store.showDesktopWidgets = true;
        store.widgetMondClockEnabled = on;
        store.widgetMondMediaEnabled = on;
        store.widgetMondWeatherEnabled = on;
        store.widgetMondTrashEnabled = on;
        store.saveConfig();
    }

    function resetWidgetLayout() {
        store.widgetClockEnabled = true;
        store.widgetMediaEnabled = true;
        store.widgetWeatherEnabled = true;
        store.widgetScratchpadEnabled = true;
        store.widgetRingsEnabled = true;
        store.widgetMondClockEnabled = false;
        store.widgetMondMediaEnabled = false;
        store.widgetMondWeatherEnabled = false;
        store.widgetMondTrashEnabled = false;
        store.widgetClockSize = "medium";
        store.widgetMediaSize = "medium";
        store.widgetWeatherSize = "medium";
        store.widgetScratchpadSize = "medium";
        store.widgetRingsSize = "medium";
        store.widgetMondClockSize = "medium";
        store.widgetMondMediaSize = "medium";
        store.widgetMondWeatherSize = "medium";
        store.widgetMondTrashSize = "medium";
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
        if (!path || path.trim() === "" || !store.isWallpaperInLibrary(path)) return;
        store.wallpaperPath = path;
        store.wallpaperMode = "static";
        store.saveConfig();
        wallpaperProc.command = [
            store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
            "static",
            path
        ];
        wallpaperProc.running = true;
        if (store.themeWallpaperSync) store.sampleWallpaperAccent();
    }

    function applyLiveWallpaper(path) {
        if (!path || path.trim() === "" || !store.isWallpaperInLibrary(path)) return;
        store.liveWallpaperPath = path;
        store.wallpaperMode = "live";
        store.saveConfig();
        wallpaperProc.command = [
            store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
            "live",
            path
        ];
        wallpaperProc.running = true;
        if (store.themeWallpaperSync) store.sampleWallpaperAccent();
    }

    function setWallpaperMode(mode) {
        if (!store.isValidWallpaperMode(mode)) return;
        store.wallpaperMode = mode;
        store.saveConfig();
        const target = mode === "live" ? store.liveWallpaperPath : store.wallpaperPath;
        if (target && target.trim() !== "" && store.isWallpaperInLibrary(target)) {
            wallpaperProc.command = [
                store.homeDir + "/.config/hypr/scripts/set-wallpaper.sh",
                mode,
                target
            ];
            wallpaperProc.running = true;
            if (store.themeWallpaperSync) store.sampleWallpaperAccent();
        }
    }

    onThemeAccentColorChanged: {
        if (store.loadedFromFile && store.themeSyncHyprlandBorder)
            store.applyThemeBorderSync();
        if (store.loadedFromFile && store.themeSyncGtkQt) store.scheduleThemeIntegrations();
    }

    onThemePresetChanged: {
        if (store.loadedFromFile && store.themeSyncGtkQt) store.scheduleThemeIntegrations();
    }

    onThemePaletteOverridesChanged: {
        if (store.loadedFromFile && store.themeSyncGtkQt) store.scheduleThemeIntegrations();
    }

    onAppearanceModeChanged: {
        if (store.loadedFromFile && store.themeSyncGtkQt) store.scheduleThemeIntegrations();
    }

    onThemeSyncHyprlandBorderChanged: {
        if (store.loadedFromFile && store.themeSyncHyprlandBorder)
            store.applyThemeBorderSync();
    }

    onThemeSyncGtkQtChanged: {
        if (store.loadedFromFile) {
            if (store.themeSyncGtkQt) store.scheduleThemeIntegrations();
            else {
                store.applyGtkColorScheme(false);
                store.applyQtColorScheme(false);
            }
        }
    }

    Connections {
        target: Tokens
        function onPaletteChanged() {
            if (store.loadedFromFile && store.themeSyncGtkQt) store.scheduleThemeIntegrations();
        }
    }

    function setWallpaperDir(dirPath) {
        store.wallpaperDir = store.wallpaperLibraryDir;
        store.saveConfig();
    }

    function setLiveWallpaperDir(dirPath) {
        store.liveWallpaperDir = store.wallpaperLibraryDir;
        store.saveConfig();
    }

    function sampleWallpaperAccent() {
        const target = store.wallpaperMode === "live" ? store.liveWallpaperPath : store.wallpaperPath;
        if (!target) return;
        wallpaperAccentProc.command = [
            "sh", "-c",
            "command -v ffmpeg >/dev/null 2>&1 || exit 2; ffmpeg -v error -i \"$1\" -vf 'scale=1:1:flags=area,format=rgb24' -frames:v 1 -f rawvideo - 2>/dev/null | od -An -t u1",
            "sh", target
        ];
        wallpaperAccentProc.running = false;
        wallpaperAccentProc.running = true;
    }

    function applyThemeBorderSync() {
        if (!store.themeSyncHyprlandBorder) return;
        const color = String(store.themeAccentColor || "#7C83FF").replace("#", "").slice(0, 6).toLowerCase();
        hyprThemeProc.command = [
            "hyprctl", "--batch",
            "keyword general:col.active_border rgba(" + color + "ff); keyword general:col.inactive_border rgba(" + color + "88)"
        ];
        hyprThemeProc.running = false;
        hyprThemeProc.running = true;
    }

    function scheduleThemeIntegrations() {
        if (store._themeIntegrationsScheduled) return;
        store._themeIntegrationsScheduled = true;
        Qt.callLater(function() {
            store._themeIntegrationsScheduled = false;
            if (!store.loadedFromFile || !store.themeSyncGtkQt) return;
            store.applyGtkColorScheme(true);
            store.applyQtColorScheme(true);
        });
    }

    function applyGtkColorScheme(enabled) {
        const dark = store.appearanceMode === "dark" || (store.appearanceMode === "auto" && Tokens.isDark);
        gtkThemeProc.command = ["python3", store.qtThemeSyncScript, "--gtk-scheme",
                                enabled ? (dark ? "dark" : "light") : "disable"];
        gtkThemeProc.running = false;
        gtkThemeProc.running = true;
    }

    function applyQtColorScheme(enabled) {
        qtThemeProc.command = [
            "python3", store.qtThemeSyncScript,
            enabled ? "--enable" : "--disable"
        ];
        if (enabled) qtThemeProc.command = qtThemeProc.command.concat(["--palette-json", JSON.stringify(Tokens.palette)]);
        qtThemeProc.running = false;
        qtThemeProc.running = true;
    }

    function applySystemIconTheme(iconThemeName) {
        const cleaned = String(iconThemeName || "").trim();
        store.themeSystemIconTheme = cleaned;
        store.saveConfig();
        if (cleaned !== "") {
            gtkThemeProc.command = ["python3", store.qtThemeSyncScript, "--icon-theme", cleaned];
            gtkThemeProc.running = false;
            gtkThemeProc.running = true;
        }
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
            return false;
        }
        store.researchSearxngUrl = cleaned;
        store.saveConfig();
        return true;
    }

    function setAutomationTimezone(tzText) {
        const cleaned = String(tzText || "").trim() || "local";
        if (!store.isValidTimezone(cleaned)) {
            return false;
        }
        store.automationTimezone = (cleaned.toLowerCase() === "local") ? "local" : cleaned;
        store.saveConfig();
        return true;
    }

    function setCompanionPin(pinObj) {
        if (pinObj && typeof pinObj === "object") {
            store.aiCompanionPin = {
                x: Math.round(Number(pinObj.x || 0)),
                y: Math.round(Number(pinObj.y || 0)),
                pinned: pinObj.pinned !== false
            };
        } else {
            store.aiCompanionPin = null;
        }
        store.scheduleSave();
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
        stdinEnabled: true
        running: false
        onRunningChanged: {
            if (saveProc.running && store._pendingSaveLine !== "") {
                const line = store._pendingSaveLine;
                store._pendingSaveLine = "";
                saveProc.write(line + "\n");
            }
        }
        onExited: function(_code) {
            store._lastSelfWriteMs = Date.now();
            if (store._savePending) {
                store._savePending = false;
                store.saveConfig();
            }
        }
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

    Process {
        id: wallpaperAccentProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (!store.themeWallpaperSync) return;
                const channels = (text || "").trim().split(/\s+/).map(Number);
                if (channels.length < 3 || channels.slice(0, 3).some(value => !Number.isFinite(value))) return;
                const hex = "#" + channels.slice(0, 3).map(value => Math.max(0, Math.min(255, value)).toString(16).padStart(2, "0")).join("").toUpperCase();
                store.themeAccentColor = hex;
                store.saveConfig();
            }
        }
    }

    Process {
        id: hyprThemeProc
        command: ["true"]
        running: false
    }

    Process {
        id: gtkThemeProc
        command: ["true"]
        running: false
    }

    Process {
        id: qtThemeProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                if ((text || "").trim() !== "") console.info("[ConfigStore] " + text.trim());
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                if ((text || "").trim() !== "") console.warn("[ConfigStore] " + text.trim());
            }
        }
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
