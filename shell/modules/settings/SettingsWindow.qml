pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../../themes"
import "../../themes/ThemePalette.js" as ThemePalette
import "../../components"
import "./components"
import "../lockscreen/compat" as LockscreenCompat

FloatingWindow {
    id: win

    property var configStore: null
    property bool standaloneApp: false
    property bool open: false
    property string activeTab: "quick"
    property string personalisationSubTab: "theming" // "theming" | "wallpaper" | "lockscreen"
    property string searchQuery: ""
    property string themePresetNameDraft: ""
    property string themeRenameDraft: ""
    property int themeRenameIndex: -1
    property string themeImportStatus: ""
    readonly property string wallpaperLibraryPath: (Quickshell.env("HOME") || "/home/hell") + "/Pictures/Wallpaper"
    property var wallpapers: []
    property var videoWallpapers: []
    property var gifWallpapers: []
    property bool showAllWallpaperItems: false
    readonly property var allWallpaperItems: {
        const still = win.wallpapers.map(item => Object.assign({}, item, { kind: "static" }));
        const videos = win.videoWallpapers.map(item => Object.assign({}, item, { kind: "live" }));
        const gifs = win.gifWallpapers.map(item => Object.assign({}, item, { kind: "live" }));
        return still.concat(videos, gifs).sort((a, b) => a.name.localeCompare(b.name));
    }
    property var citySearchResults: []
    property bool citySearching: false
    property string browseKind: "" // "avatar"
    property bool mpvpaperInstalled: true
    property bool hyprbarsLoaded: true
    property bool resetConfirmPending: false
    property var lockscreenDraft: ({})

    // AI Secrets & Probe state (loaded lazily on Services & AI tab)
    property bool showAiSecrets: false
    property int _aiSecretsLoadedRev: 0
    property string aiKeyGemini: ""
    property string aiKeyAnthropic: ""
    property string aiKeyOpenAI: ""
    property string aiKeyOpenRouter: ""
    property string aiOllamaHost: "http://127.0.0.1:11434"
    property string aiLlamaCppUrl: ""
    property string aiOmnirouteUrl: "http://127.0.0.1:20128/v1"
    property string aiKeyOmniroute: ""
    property bool omnirouteInstalled: false
    property bool omnirouteRunning: false
    property string omnirouteVersion: ""
    property bool omnirouteBusy: false
    property string aiProbeSummary: "Not probed yet (click Save & Test)"
    property var aiMemories: []
    property string aiMemoryQuery: ""
    property string aiMemoryStatus: "Not loaded yet"
    property bool aiMemoryBusy: false
    property string aiNewMemoryText: ""
    property string aiNewMemoryCategory: "preference"
    property var aiSkillsList: []
    property string aiSkillsStatus: "Not loaded yet"
    property var aiMcpServersList: []
    property string aiMcpStatus: "Not loaded yet"
    property bool aiIntegrationsBusy: false
    property var aiRoutinesList: []
    property string aiRoutinesStatus: "Not loaded yet"
    property bool aiRoutinesBusy: false
    property string aiResearchUrlStatus: ""
    property string aiAutomationTzStatus: ""
    readonly property string reloadShellScriptPath: Tokens.repoRoot + "/integrations/hyprland/scripts/reload-shell.sh"
    readonly property string hybridRunPath: Tokens.repoRoot + "/bin/hybrid-run"
    readonly property string shellQmlPath: Tokens.shellDir + "/shell.qml"
    readonly property string doctorScriptPath: Tokens.repoRoot + "/scripts/doctor.sh"
    readonly property string setupBinfmtPath: Tokens.repoRoot + "/scripts/setup-binfmt.sh"
    readonly property string setupVmPath: Tokens.repoRoot + "/scripts/setup-winapps-vm.sh"
    readonly property string syncSddmScriptPath: Tokens.repoRoot + "/scripts/sync-sddm-avatar.sh"
    readonly property string syncSddmWallpaperScriptPath: Tokens.repoRoot + "/scripts/sync-sddm-wallpaper.sh"
    readonly property string sddmThemePath: Tokens.repoRoot + "/integrations/sddm/sidr"

    // SDDM Wallpaper state
    property string sddmWallpaperMode: "static" // "static" | "live"
    property string sddmWallpaperSourcePath: ""
    property string sddmWallpaperCurrentBg: "assets/wallpaper.jpg"
    property string sddmWallpaperCurrentLive: ""
    property int sddmWallpaperBlur: 24
    property int sddmWallpaperDim: 18
    property bool sddmThemeInstalled: true
    property bool sddmWallpaperBusy: false
    property string sddmWallpaperStatus: ""

    // Profile state (loaded lazily on Profile tab)
    property int _profileLoadedRev: 0
    property string profileDisplayName: ""
    property string profileUsername: ""
    property string profileBio: ""
    property string profileAvatarPath: ""   // path to ~/.face or custom
    property string profileAvatarUrl: ""    // "file://" + path, "" if not set
    property string _savedProfileAvatarPath: ""
    property string profileSaveStatus: ""   // feedback text after save
    property bool profileSaving: false
    property int _avatarUrlRev: 0

    // Windows Apps (.exe) layer state (loaded lazily on Windows (.exe) tab)
    property var exeStatus: ({
        total_mb: 0,
        limit_mb: 1024,
        base_mb: 0,
        base_exists: false,
        wine_installed: false,
        wine_bin: "",
        vulkan_available: false,
        dxvk_available: false,
        backend: "wined3d",
        binfmt_registered: false,
        binfmt_conf_exists: false,
        direct_msix_unpack: true,
        auto_escalate_vm: true,
        vm_profile: "auto",
        prefixes: [],
        vm: ({
            configured: false,
            state: "not_configured",
            status_label: "Not Configured",
            ram_mb: 0,
            profile: "nano",
            kvm_available: false,
            freerdp_installed: false,
            vm_apps_count: 0,
            recommended_profile: ({ name: "nano", ram_mb: 512, max_ram_mb: 1024, vcpus: 1, gfx_mode: "rfx", potato_mode: false })
        })
    })
    property bool exeBusy: false
    property string exeStatusMsg: ""

    signal wifiRequested()
    signal closedRequested()

    readonly property var categories: [
        { header: true, label: "FAVORITES" },
        { id: "quick", label: "Home", icon: "sparkles" },
        { header: true, label: "PERSONAL" },
        { id: "profile", label: "Profile", icon: "user" },
        { id: "fingerprint", label: "Fingerprint", icon: "fingerprint" },
        { id: "personalisation", label: "Appearance", icon: "palette" },
        { id: "background", label: "Desktop & Widgets", icon: "image" },
        { id: "interface", label: "Dock & Interface", icon: "sliders" },
        { header: true, label: "SYSTEM" },
        { id: "general", label: "General", icon: "settings" },
        { id: "bar", label: "Menu Bar", icon: "fullscreen" },
        { id: "shortcuts", label: "Keyboard", icon: "keyboard" },
        { id: "gestures", label: "Touchpad & Gestures", icon: "touchpad" },
        { id: "controllers", label: "Controllers", icon: "gamepad" },
        { id: "updates", label: "Software Updates", icon: "refresh" },
        { header: true, label: "APPS & SERVICES" },
        { id: "spotlight", label: "Search & Scout", icon: "search" },
        { id: "ai", label: "AI & Services", icon: "cpu" },
        { id: "exe", label: "Windows Apps", icon: "window" },
        { header: true, label: "OTHER" },
        { id: "advanced", label: "Advanced", icon: "lock" },
        { id: "about", label: "About Sidr", icon: "info" }
    ]

    readonly property bool searching: win.searchQuery.trim() !== ""

    function matchesSearch(tabId, keywords, subTab) {
        const q = win.searchQuery.trim().toLowerCase();
        if (q === "") {
            if (win.activeTab !== tabId) return false;
            if (tabId === "personalisation" && subTab && subTab !== "") {
                return win.personalisationSubTab === subTab;
            }
            return true;
        }
        return keywords.toLowerCase().indexOf(q) >= 0;
    }

    function selectThemePreset(presetId) {
        if (!win.configStore) return;
        const preset = ThemePalette.presetById(presetId);
        win.configStore.themePreset = preset.id;
        win.configStore.themeName = preset.name;
        win.configStore.themeAccentColor = preset.accent;
        win.configStore.themePaletteOverrides = ({});
        win.configStore.saveConfig();
    }

    function setThemeAccent(colorText) {
        const cleaned = String(colorText || "").trim().toUpperCase();
        if (!win.configStore || !ThemePalette.isValidHex(cleaned)) return false;
        win.configStore.themeAccentColor = cleaned;
        win.configStore.saveConfig();
        return true;
    }

    function localPathFromUrl(url) {
        return decodeURIComponent(String(url || "").replace(/^file:\/\//, ""));
    }

    function saveCurrentThemePreset() {
        if (!win.configStore) return;
        const name = win.themePresetNameDraft.trim();
        if (name === "") return;
        let saved = Array.from(win.configStore.themeUserPresets || []);
        const entry = {
            name: name,
            preset: ThemePalette.normalizePreset(win.configStore.themePreset),
            appearance_mode: win.configStore.appearanceMode,
            accent_color: win.configStore.themeAccentColor,
            palette_overrides: win.configStore.sanitizePaletteOverrides(win.configStore.themePaletteOverrides)
        };
        const existing = saved.findIndex(item => String(item.name).toLowerCase() === name.toLowerCase());
        if (existing >= 0) saved[existing] = entry;
        else saved.push(entry);
        win.configStore.themeUserPresets = saved.slice(-24);
        win.configStore.themeName = name;
        win.configStore.saveConfig();
        win.themePresetNameDraft = "";
    }

    function applySavedThemePreset(preset) {
        if (!win.configStore || !preset) return;
        win.configStore.themePreset = preset.preset;
        win.configStore.themeName = preset.name;
        win.configStore.appearanceMode = win.configStore.isValidAppearanceMode(preset.appearance_mode)
            ? preset.appearance_mode : "auto";
        win.configStore.themeAccentColor = ThemePalette.isValidHex(preset.accent_color)
            ? preset.accent_color : ThemePalette.presetById(preset.preset).accent;
        win.configStore.themePaletteOverrides = win.configStore.sanitizePaletteOverrides(preset.palette_overrides);
        win.configStore.saveConfig();
    }

    function renameSavedThemePreset(index, nextName) {
        if (!win.configStore || index < 0 || index >= win.configStore.themeUserPresets.length) return false;
        const cleanName = String(nextName || "").trim().slice(0, 48);
        if (cleanName === "") return false;
        const next = Array.from(win.configStore.themeUserPresets);
        if (next.some((entry, i) => i !== index && String(entry.name).toLowerCase() === cleanName.toLowerCase())) {
            win.themeImportStatus = "A saved theme already uses that name";
            return false;
        }
        next[index] = Object.assign({}, next[index], { name: cleanName });
        win.configStore.themeUserPresets = next;
        win.configStore.saveConfig();
        win.themeImportStatus = "Saved theme renamed";
        return true;
    }

    function resetAppearance() {
        if (!win.configStore) return;
        const preset = ThemePalette.presetById("midnight");
        win.configStore.appearanceMode = "auto";
        win.configStore.themePreset = preset.id;
        win.configStore.themeName = preset.name;
        win.configStore.themeAccentColor = preset.accent;
        win.configStore.themePaletteOverrides = ({});
        win.configStore.themeWallpaperSync = false;
        win.configStore.saveConfig();
    }

    function scanWallpapers() {
        wpScanProc.command = [
            "sh",
            "-c",
            "mkdir -p \"$1\"; find \"$1\" -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' -o -iname '*.bmp' -o -iname '*.tif' -o -iname '*.tiff' \\) -print 2>/dev/null | sort",
            "sh",
            win.wallpaperLibraryPath
        ];
        wpScanProc.running = true;
    }

    function scanVideoWallpapers() {
        videoScanProc.command = [
            "sh",
            "-c",
            "thumb_dir=\"$HOME/.cache/ai-native-shell/wp-thumbs\"; mkdir -p \"$thumb_dir\"; "
            + "mkdir -p \"$1\"; find \"$1\" -type f \\( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.avi' -o -iname '*.ogv' -o -iname '*.gif' -o -iname '*.apng' \\) 2>/dev/null | sort | "
            + "while IFS= read -r f; do "
            + "  h=$(printf '%s' \"$f\" | md5sum | awk '{print $1}'); "
            + "  t=\"$thumb_dir/$h.jpg\"; "
            + "  if [ ! -f \"$t\" ] && command -v ffmpeg >/dev/null 2>&1; then "
            + "    ffmpeg -nostdin -loglevel error -y -ss 00:00:01 -i \"$f\" -vframes 1 -vf \"scale=240:140:force_original_aspect_ratio=increase,crop=240:140\" -q:v 5 \"$t\" 2>/dev/null "
            + "    || ffmpeg -nostdin -loglevel error -y -ss 00:00:00 -i \"$f\" -vframes 1 -vf \"scale=240:140:force_original_aspect_ratio=increase,crop=240:140\" -q:v 5 \"$t\" 2>/dev/null || true; "
            + "  fi; "
            + "  [ -f \"$t\" ] || t=\"\"; "
            + "  printf '%s|%s|%s\\n' \"$f\" \"$(basename \"$f\")\" \"$t\"; "
            + "done",
            "sh",
            win.wallpaperLibraryPath
        ];
        videoScanProc.running = true;
    }

    function searchCity(queryStr) {
        const q = (queryStr || "").trim();
        if (q === "" || citySearchProc.running) return;
        win.citySearching = true;
        citySearchProc.command = [
            "python3",
            "-c",
            "import json,sys,urllib.parse,urllib.request; q=urllib.parse.quote(sys.argv[1]); url=f'https://geocoding-api.open-meteo.com/v1/search?name={q}&count=5&language=en&format=json'; r=json.loads(urllib.request.urlopen(url, timeout=8).read().decode()); print(json.dumps([{'name':x.get('name',''),'admin':x.get('admin1',''),'country':x.get('country',''),'lat':x.get('latitude',0),'lon':x.get('longitude',0)} for x in r.get('results',[])]))",
            q
        ];
        citySearchProc.running = true;
    }

    function show() {
        win.resetConfirmPending = false;
        win.open = true;
        if (!wpScanProc.running && win.wallpapers.length === 0) {
            win.scanWallpapers();
        }
        if (!videoScanProc.running && win.videoWallpapers.length === 0) {
            win.scanVideoWallpapers();
        }
        if (!mpvpaperCheckProc.running) {
            mpvpaperCheckProc.running = true;
        }
        if (!pluginCheckProc.running) {
            pluginCheckProc.running = true;
        }
        if (win.activeTab === "exe") {
            win.loadExeStatus();
        }
        if (win.activeTab === "ai") {
            win.loadAiSecretsAndProbe();
        }
        if (win.activeTab === "controllers") {
            controllersTab.loadStatus();
        }
        if (win.activeTab === "gestures") {
            gesturesTab.loadStatus();
        }
        if (win.activeTab === "fingerprint") {
            fingerprintTab.loadStatus();
        }
        if (win.activeTab === "personalisation" || win.activeTab === "quick") {
            win.loadSddmWallpaperStatus();
        }
        if (win.activeTab === "updates") {
            updatesTab.onTabActivated();
        }
        if (shortcutsTab.shortcuts.length === 0) {
            shortcutsTab.loadShortcuts();
        }
        if (win.profileUsername === "" || win.profileAvatarUrl === "") {
            win.loadProfileData();
        }
        Qt.callLater(function() {
            searchInput.forceActiveFocus();
        });
    }

    function scrollNavToActive() {
        for (let i = 0; i < win.categories.length; i++) {
            if (win.categories[i].id === win.activeTab) {
                categoryNavList.positionViewAtIndex(i, ListView.Contain);
                return;
            }
        }
    }

    function activePageTitle() {
        if (win.searching) return "Search Results";
        for (let i = 0; i < win.categories.length; i++) {
            const item = win.categories[i];
            if (item.id === win.activeTab) return item.label;
        }
        return "Settings";
    }

    function activePageDescription() {
        if (win.searching) return "Matching settings from across Sidr";
        const descriptions = {
            quick: "Your most-used controls in one place.",
            profile: "Your name, avatar, and desktop identity.",
            personalisation: "Choose the look and feel of Sidr.",
            background: "Arrange the desktop, wallpaper, and widgets.",
            interface: "Customize the dock, window controls, and feedback.",
            general: "Core preferences for your Sidr session.",
            bar: "Configure the menu bar, workspaces, and panel behavior.",
            shortcuts: "View and change keyboard shortcuts.",
            controllers: "Configure connected game controllers.",
            updates: "Check for Sidr updates and review releases.",
            spotlight: "Choose what appears in search and Scout.",
            ai: "Manage AI providers, integrations, and automation.",
            exe: "Configure Windows app compatibility.",
            advanced: "Accessibility, maintenance, and system actions.",
            about: "System details and Sidr component versions."
        };
        return descriptions[win.activeTab] || "Configure Sidr to suit the way you work.";
    }

    function showTab(tabId) {
        if (tabId && tabId !== "") {
            win.searchQuery = "";
            if (tabId === "themes" || tabId === "theming") {
                win.activeTab = "personalisation";
                win.personalisationSubTab = "theming";
            } else if (tabId === "wallpaper") {
                win.activeTab = "personalisation";
                win.personalisationSubTab = "wallpaper";
            } else if (tabId === "lockscreen") {
                win.activeTab = "personalisation";
                win.personalisationSubTab = "lockscreen";
            } else {
                win.activeTab = tabId;
            }
        }
        win.show();
        Qt.callLater(win.scrollNavToActive);
    }

    function hide() {
        win.open = false;
        win.resetConfirmPending = false;
        if (win.standaloneApp) {
            win.closedRequested();
        }
    }

    function toggle() {
        if (win.open) win.hide(); else win.show();
    }

    Process {
        id: wpScanProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const list = [];
                for (let i = 0; i < lines.length; i++) {
                    const p = lines[i].trim();
                    if (p !== "") {
                        const slash = p.lastIndexOf("/");
                        const base = slash >= 0 ? p.slice(slash + 1) : p;
                        list.push({ path: p, name: base });
                    }
                }
                win.wallpapers = list;
            }
        }
    }

    Process {
        id: pluginCheckProc
        command: ["hyprctl", "plugins", "list"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                win.hyprbarsLoaded = text.toLowerCase().indexOf("hyprbars") >= 0;
            }
        }
    }

    Process {
        id: videoScanProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").trim().split("\n");
                const videos = [];
                const gifs = [];
                for (let i = 0; i < lines.length; i++) {
                    const row = lines[i].trim();
                    if (row === "") continue;
                    const parts = row.split("|");
                    const p = parts[0] || "";
                    const base = parts[1] || "";
                    const thumb = parts[2] || "";
                    if (p !== "") {
                        const entry = { path: p, name: base, thumb: thumb };
                        if (p.toLowerCase().endsWith(".gif") || p.toLowerCase().endsWith(".apng"))
                            gifs.push(entry);
                        else
                            videos.push(entry);
                    }
                }
                win.videoWallpapers = videos;
                win.gifWallpapers = gifs;
            }
        }
    }

    Process {
        id: browseProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const chosen = (text || "").trim();
                if (chosen === "" || !win.configStore) return;
                if (win.browseKind === "avatar") {
                    win.profileAvatarPath = chosen;
                    win._avatarUrlRev += 1;
                    win.profileAvatarUrl = "file://" + chosen + "?rev=" + win._avatarUrlRev;
                } else if (win.browseKind === "sddm_wallpaper") {
                    win.sddmWallpaperSourcePath = chosen;
                    const low = chosen.toLowerCase();
                    const isLiveExt = low.endsWith(".mp4") || low.endsWith(".webm") || low.endsWith(".mkv")
                                      || low.endsWith(".mov") || low.endsWith(".m4v") || low.endsWith(".avi")
                                      || low.endsWith(".ogv") || low.endsWith(".gif") || low.endsWith(".apng");
                    win.sddmWallpaperMode = isLiveExt ? "live" : "static";
                }
            }
        }
    }

    Process {
        id: citySearchProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                win.citySearching = false;
                try {
                    const arr = JSON.parse((text || "").trim() || "[]");
                    win.citySearchResults = Array.isArray(arr) ? arr : [];
                } catch (e) {
                    win.citySearchResults = [];
                }
            }
        }

        onExited: win.citySearching = false
    }

    readonly property string sidrScriptPath: Tokens.repoRoot + "/scripts/sidr"

    Process {
        id: aiSecretsLoadProc
        command: [win.sidrScriptPath, "secrets", "get-json"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    win.aiKeyGemini = obj.GEMINI_API_KEY || obj.GOOGLE_API_KEY || "";
                    win.aiKeyAnthropic = obj.ANTHROPIC_API_KEY || "";
                    win.aiKeyOpenAI = obj.OPENAI_API_KEY || "";
                    win.aiKeyOpenRouter = obj.OPENROUTER_API_KEY || "";
                    win.aiOllamaHost = obj.OLLAMA_HOST || "http://127.0.0.1:11434";
                    win.aiLlamaCppUrl = obj.LLAMACPP_URL || "";
                    win.aiOmnirouteUrl = obj.OMNIROUTE_URL || "http://127.0.0.1:20128/v1";
                    win.aiKeyOmniroute = obj.OMNIROUTE_API_KEY || "";
                    win._aiSecretsLoadedRev += 1;
                } catch (e) {}
            }
        }
    }

    Process {
        id: aiSecretsSaveProc
        property string pendingPayload: ""
        command: [win.sidrScriptPath, "secrets", "set-batch", "--stdin"]
        stdinEnabled: true
        running: false
        onRunningChanged: {
            if (aiSecretsSaveProc.running && aiSecretsSaveProc.pendingPayload !== "") {
                const body = aiSecretsSaveProc.pendingPayload;
                aiSecretsSaveProc.pendingPayload = "";
                aiSecretsSaveProc.write(body + "\n");
            }
        }
        onExited: {
            aiProbeProc.running = false;
            aiProbeProc.running = true;
        }
    }

    Process {
        id: aiProbeProc
        property string _rawOut: ""
        command: [win.sidrScriptPath, "providers"]
        running: false
        onRunningChanged: {
            if (aiProbeProc.running) {
                aiProbeProc._rawOut = "";
            }
        }

        stdout: StdioCollector {
            onStreamFinished: aiProbeProc._rawOut = (text || "").trim()
        }

        onExited: function(code) {
            const raw = aiProbeProc._rawOut;
            aiProbeProc._rawOut = "";
            if (raw === "") {
                win.aiProbeSummary = "Probe failed (exit " + code + ")";
                return;
            }
            try {
                const obj = JSON.parse(raw);
                if (!obj || typeof obj !== "object" || (code !== 0 && !obj.providers)) {
                    win.aiProbeSummary = "Probe failed (exit " + code + ")";
                    return;
                }
                win.omnirouteInstalled = !!obj.omniroute_installed;
                win.omnirouteRunning = !!obj.omniroute_running;
                win.omnirouteVersion = obj.omniroute_version || "";
                const parts = [];
                const omniBlocked = !!(obj.providers && obj.providers.omniroute && obj.providers.omniroute.blocked_by_local_only);
                parts.push(obj.omniroute_running
                           ? ("OmniRoute: Online"
                              + (win.omnirouteVersion ? (" (" + win.omnirouteVersion + ")") : "")
                              + (omniBlocked ? " [Blocked by Local-Only]" : ""))
                           : (obj.omniroute_installed ? "OmniRoute: Stopped" : "OmniRoute: Not installed"));
                parts.push(obj.ollama_running
                           ? ("Ollama: Ready (" + (obj.ollama_models || []).length + ")")
                           : "Ollama: Offline");
                const clouds = [];
                if (obj.cloud) {
                    if (obj.cloud.gemini) clouds.push("Gemini");
                    if (obj.cloud.anthropic) clouds.push("Claude");
                    if (obj.cloud.openai) clouds.push("OpenAI");
                    if (obj.cloud.openrouter) clouds.push("OpenRouter");
                }
                parts.push("Cloud: " + (clouds.length > 0 ? clouds.join(", ") : "None"));
                if (obj.llamacpp_configured) parts.push("llama.cpp: Configured");
                win.aiProbeSummary = parts.join(" · ");
            } catch (e) {
                win.aiProbeSummary = "Probe failed (check Python/sidr CLI)";
            }
        }
    }

    Process {
        id: omniActionProc
        command: ["true"]
        running: false
        onExited: {
            win.omnirouteBusy = false;
            aiProbeProc.running = false;
            aiProbeProc.running = true;
            aiSecretsLoadProc.running = false;
            aiSecretsLoadProc.running = true;
        }
    }

    function runOmnirouteAction(subcmd) {
        if (win.omnirouteBusy) return;
        win.omnirouteBusy = true;
        omniActionProc.command = [win.sidrScriptPath, "omniroute", String(subcmd)];
        omniActionProc.running = false;
        omniActionProc.running = true;
    }

    Process {
        id: aiMemoryListProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiMemoryBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.results)) {
                        const list = [];
                        for (let i = 0; i < obj.results.length; i++) {
                            list.push(obj.results[i]);
                        }
                        win.aiMemories = list;
                        win.aiMemoryStatus = list.length + " matching memory item(s)";
                    } else if (Array.isArray(obj.memories)) {
                        win.aiMemories = obj.memories;
                        const tot = obj.stats && obj.stats.total !== undefined ? obj.stats.total : obj.memories.length;
                        const pausedTxt = obj.paused ? " (paused)" : "";
                        win.aiMemoryStatus = tot + " stored in memory.db" + pausedTxt;
                    }
                } catch (e) {
                    win.aiMemoryStatus = "Could not load memory.db";
                }
            }
        }
        onExited: win.aiMemoryBusy = false
    }

    Process {
        id: aiMemoryActionProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiMemoryBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj.action === "rejected_secret") {
                        win.aiMemoryStatus = "Blocked: secret/token cannot be stored";
                    } else if (obj.action === "contradiction") {
                        win.aiMemoryStatus = "Saved with conflict flag (" + (obj.warning || "review") + ")";
                    } else if (obj.output !== undefined) {
                        win.aiMemoryStatus = "Exported Markdown: " + (obj.output || "memory.md");
                    } else if (obj.added !== undefined) {
                        win.aiMemoryStatus = "Imported +" + obj.added + " (merged " + (obj.merged || 0) + ", blocked " + (obj.rejected_secrets || 0) + ")";
                    } else if (obj.deleted !== undefined) {
                        win.aiMemoryStatus = "Deleted " + obj.deleted + " item(s)";
                    } else if (obj.ok) {
                        win.aiMemoryStatus = "Memory updated (" + (obj.action || "ok") + ")";
                    } else {
                        win.aiMemoryStatus = obj.reason || obj.error || "Memory action failed";
                    }
                } catch (e) {
                    win.aiMemoryStatus = "Memory update complete";
                }
                win.loadAiMemories();
            }
        }
        onExited: win.aiMemoryBusy = false
    }

    Process {
        id: aiMemoryFileProc
        property string mode: ""
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const chosen = (text || "").trim();
                if (chosen === "") return;
                win.aiMemoryBusy = true;
                if (aiMemoryFileProc.mode === "export") {
                    aiMemoryActionProc.command = [win.sidrScriptPath, "memory", "export", "--output", chosen];
                } else {
                    aiMemoryActionProc.command = [win.sidrScriptPath, "memory", "import", "--input", chosen];
                }
                aiMemoryActionProc.running = false;
                aiMemoryActionProc.running = true;
            }
        }
    }

    function loadAiMemories() {
        const q = win.aiMemoryQuery.trim();
        win.aiMemoryBusy = true;
        if (q !== "") {
            aiMemoryListProc.command = [win.sidrScriptPath, "memory", "search", "--query", q, "--limit", "20"];
        } else {
            aiMemoryListProc.command = [win.sidrScriptPath, "memory", "list", "--limit", "25"];
        }
        aiMemoryListProc.running = false;
        aiMemoryListProc.running = true;
    }

    function addAiMemory() {
        const txt = win.aiNewMemoryText.trim();
        if (txt === "" || win.aiMemoryBusy) return;
        win.aiMemoryBusy = true;
        aiMemoryActionProc.command = [
            win.sidrScriptPath, "memory", "add",
            "--content", txt,
            "--category", win.aiNewMemoryCategory || "preference"
        ];
        win.aiNewMemoryText = "";
        memAddInput.text = "";
        aiMemoryActionProc.running = false;
        aiMemoryActionProc.running = true;
    }

    function deleteAiMemory(memId) {
        if (!memId || win.aiMemoryBusy) return;
        win.aiMemoryBusy = true;
        aiMemoryActionProc.command = [win.sidrScriptPath, "memory", "delete", "--id", String(memId)];
        aiMemoryActionProc.running = false;
        aiMemoryActionProc.running = true;
    }

    function clearAiMemories() {
        if (win.aiMemoryBusy) return;
        win.aiMemoryBusy = true;
        aiMemoryActionProc.command = [win.sidrScriptPath, "memory", "delete", "--all"];
        aiMemoryActionProc.running = false;
        aiMemoryActionProc.running = true;
    }

    function exportAiMemories() {
        if (aiMemoryFileProc.running) return;
        aiMemoryFileProc.mode = "export";
        aiMemoryFileProc.command = [
            "kdialog", "--title", "Export Sidr Memory Markdown",
            "--getsavefilename", Quickshell.env("HOME") + "/sidr-memory.md",
            "Markdown (*.md)"
        ];
        aiMemoryFileProc.running = true;
    }

    function importAiMemories() {
        if (aiMemoryFileProc.running) return;
        aiMemoryFileProc.mode = "import";
        aiMemoryFileProc.command = [
            "kdialog", "--title", "Import Sidr Memory Markdown",
            "--getopenfilename", Quickshell.env("HOME"),
            "Markdown (*.md)"
        ];
        aiMemoryFileProc.running = true;
    }

    Process {
        id: aiSkillsListProc
        command: [win.sidrScriptPath, "skills", "list", "--all"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiIntegrationsBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.skills)) {
                        win.aiSkillsList = obj.skills;
                        const activeCount = obj.skills.filter(function(s) { return s && s.enabled; }).length;
                        win.aiSkillsStatus = activeCount + "/" + obj.skills.length + " active skill(s)";
                    }
                } catch (e) {
                    win.aiSkillsStatus = "Could not load skills";
                }
            }
        }
        onExited: win.aiIntegrationsBusy = false
    }

    Process {
        id: aiMcpListProc
        command: [win.sidrScriptPath, "mcp", "list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiIntegrationsBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.servers)) {
                        win.aiMcpServersList = obj.servers;
                        const enCount = obj.servers.filter(function(s) { return s && s.enabled; }).length;
                        const modeStr = obj.local_only ? "local_only" : "remote_ok";
                        win.aiMcpStatus = enCount + "/" + obj.servers.length + " enabled (" + modeStr + ")";
                    }
                } catch (e) {
                    win.aiMcpStatus = "Could not load MCP servers";
                }
            }
        }
        onExited: win.aiIntegrationsBusy = false
    }

    Process {
        id: aiMcpActionProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiIntegrationsBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.handshake) {
                        const toolCnt = Array.isArray(obj.tools) ? obj.tools.length : 0;
                        win.aiMcpStatus = String(obj.server || "MCP") + ": OK (" + toolCnt + " tool(s))";
                    } else if (obj && obj.error) {
                        win.aiMcpStatus = String(obj.error);
                    }
                } catch (e) {}
                win.loadAiIntegrations();
            }
        }
        onExited: win.aiIntegrationsBusy = false
    }

    Process {
        id: aiIntegrationToggleProc
        property string targetKind: ""
        property string _rawOut: ""
        command: ["true"]
        running: false
        onRunningChanged: {
            if (aiIntegrationToggleProc.running) {
                aiIntegrationToggleProc._rawOut = "";
            }
        }
        stdout: StdioCollector {
            onStreamFinished: aiIntegrationToggleProc._rawOut = (text || "").trim()
        }
        onExited: function(code) {
            win.aiIntegrationsBusy = false;
            const raw = aiIntegrationToggleProc._rawOut;
            aiIntegrationToggleProc._rawOut = "";
            try {
                const obj = JSON.parse(raw || "{}");
                if (obj && (obj.error || obj.ok === false)) {
                    const errStr = String(obj.error || obj.reason || "Integration update failed");
                    if (aiIntegrationToggleProc.targetKind === "skill") {
                        win.aiSkillsStatus = errStr;
                    } else {
                        win.aiMcpStatus = errStr;
                    }
                }
            } catch (e) {
                if (code !== 0) {
                    const msg = "Integration update failed (exit " + code + ")";
                    if (aiIntegrationToggleProc.targetKind === "skill") {
                        win.aiSkillsStatus = msg;
                    } else {
                        win.aiMcpStatus = msg;
                    }
                }
            }
            win.loadAiIntegrations();
        }
    }

    function loadAiIntegrations() {
        win.aiIntegrationsBusy = true;
        aiSkillsListProc.running = false;
        aiSkillsListProc.running = true;
        aiMcpListProc.running = false;
        aiMcpListProc.running = true;
    }

    function toggleSkillEnabled(skillName, currentlyEnabled) {
        if (!skillName || win.aiIntegrationsBusy) return;
        const nextEnabled = !currentlyEnabled;
        win.aiIntegrationsBusy = true;
        aiIntegrationToggleProc.targetKind = "skill";
        aiIntegrationToggleProc.command = [
            win.sidrScriptPath,
            "skills",
            nextEnabled ? "enable" : "disable",
            String(skillName)
        ];
        aiIntegrationToggleProc.running = false;
        aiIntegrationToggleProc.running = true;
    }

    function toggleMcpServerEnabled(serverName, currentlyEnabled) {
        if (!serverName || win.aiIntegrationsBusy) return;
        const nextEnabled = !currentlyEnabled;
        win.aiIntegrationsBusy = true;
        aiIntegrationToggleProc.targetKind = "mcp";
        aiIntegrationToggleProc.command = [
            win.sidrScriptPath,
            "mcp",
            nextEnabled ? "enable" : "disable",
            String(serverName)
        ];
        aiIntegrationToggleProc.running = false;
        aiIntegrationToggleProc.running = true;
    }

    function testMcpServer(serverName) {
        if (!serverName || win.aiIntegrationsBusy) return;
        win.aiIntegrationsBusy = true;
        win.aiMcpStatus = "Testing " + serverName + "...";
        aiMcpActionProc.command = [win.sidrScriptPath, "mcp", "test", String(serverName)];
        aiMcpActionProc.running = false;
        aiMcpActionProc.running = true;
    }

    function loadAiSecretsAndProbe() {
        aiSecretsLoadProc.running = false;
        aiSecretsLoadProc.running = true;
        aiProbeProc.running = false;
        aiProbeProc.running = true;
        win.loadAiMemories();
        win.loadAiIntegrations();
        win.loadAiRoutines();
    }

    Process {
        id: aiRoutinesListProc
        command: [win.sidrScriptPath, "routines", "list", "--all"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.aiRoutinesBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.routines)) {
                        win.aiRoutinesList = obj.routines;
                        const activeCnt = obj.routines.filter(function(r) { return r && r.enabled; }).length;
                        win.aiRoutinesStatus = activeCnt + " active / " + obj.routines.length + " total";
                    }
                } catch (e) {
                    win.aiRoutinesStatus = "Could not load routines";
                }
            }
        }
        onExited: win.aiRoutinesBusy = false
    }

    Process {
        id: aiRoutinesActionProc
        property string _rawOut: ""
        command: ["true"]
        running: false
        onRunningChanged: {
            if (aiRoutinesActionProc.running) {
                aiRoutinesActionProc._rawOut = "";
            }
        }
        stdout: StdioCollector {
            onStreamFinished: aiRoutinesActionProc._rawOut = (text || "").trim()
        }
        onExited: function(code) {
            win.aiRoutinesBusy = false;
            const raw = aiRoutinesActionProc._rawOut;
            aiRoutinesActionProc._rawOut = "";
            if (raw !== "") {
                try {
                    const obj = JSON.parse(raw);
                    if (obj && (obj.error || obj.ok === false)) {
                        win.aiRoutinesStatus = String(obj.error || obj.reason || "Routine action failed");
                    } else if (obj && obj.summary) {
                        win.aiRoutinesStatus = String(obj.summary);
                    } else if (obj && obj.message) {
                        win.aiRoutinesStatus = String(obj.message);
                    } else {
                        win.aiRoutinesStatus = "Routine action complete";
                    }
                } catch (e) {
                    win.aiRoutinesStatus = code === 0 ? raw.slice(0, 120) : ("Routine action failed (exit " + code + ")");
                }
            } else if (code !== 0) {
                win.aiRoutinesStatus = "Routine action failed (exit " + code + ")";
            }
            win.loadAiRoutines();
        }
    }

    function loadAiRoutines() {
        win.aiRoutinesBusy = true;
        aiRoutinesListProc.running = false;
        aiRoutinesListProc.running = true;
    }

    function toggleRoutineEnabled(routineName, currentlyEnabled) {
        if (!routineName || win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        const subCmd = currentlyEnabled ? "disable" : "enable";
        aiRoutinesActionProc.command = [win.sidrScriptPath, "routines", subCmd, String(routineName)];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    function removeRoutine(routineName) {
        if (!routineName || win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        aiRoutinesActionProc.command = [win.sidrScriptPath, "routines", "remove", String(routineName)];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    function runRoutineNow(routineName) {
        if (!routineName || win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        win.aiRoutinesStatus = "Running " + routineName + "...";
        aiRoutinesActionProc.command = [
            win.sidrScriptPath,
            "routines",
            "run",
            String(routineName),
            "--no-notify"
        ];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    function addQuickReminder(msgText, atExpr) {
        const cleanMsg = String(msgText || "").trim();
        if (cleanMsg === "" || win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        aiRoutinesActionProc.command = [
            win.sidrScriptPath, "routines", "remind",
            "--message", cleanMsg,
            "--at", String(atExpr || "+15m").trim() || "+15m"
        ];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    function setupMorningBriefing() {
        if (win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        win.aiRoutinesStatus = "Configuring Morning Briefing...";
        const alreadyExists = (win.aiRoutinesList || []).some(function(r) {
            return r && String(r.name || "") === "morning-briefing";
        });
        const cmdScript = alreadyExists
            ? "sync_out=$(\"$1\" routines systemd-sync --enable 2>&1) || { printf '%s\\n' \"$sync_out\"; exit 1; }; "
              + "notify-send \"Sidr AI\" \"Configured 0-RAM Morning Briefing & sidr-automation.timer\" >/dev/null 2>&1 || true; "
              + "printf '%s\\n' \"$sync_out\""
            : "add_out=$(\"$1\" routines add morning-briefing --kind morning_briefing --schedule-type daily --schedule 08:00 --prompt \"Daily Sidr briefing\" 2>&1) || { printf '%s\\n' \"$add_out\"; exit 1; }; "
              + "sync_out=$(\"$1\" routines systemd-sync --enable 2>&1) || { printf '%s\\n' \"$sync_out\"; exit 1; }; "
              + "notify-send \"Sidr AI\" \"Configured 0-RAM Morning Briefing & sidr-automation.timer\" >/dev/null 2>&1 || true; "
              + "printf '%s\\n' \"$sync_out\"";
        aiRoutinesActionProc.command = [
            "sh", "-c",
            cmdScript,
            "sidr-brief-setup",
            win.sidrScriptPath
        ];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    function syncAutomationTimer(enableFlag) {
        if (win.aiRoutinesBusy) return;
        win.aiRoutinesBusy = true;
        aiRoutinesActionProc.command = [
            win.sidrScriptPath, "routines", "systemd-sync",
            enableFlag ? "--enable" : "--disable"
        ];
        aiRoutinesActionProc.running = false;
        aiRoutinesActionProc.running = true;
    }

    Process {
        id: exeStatusProc
        command: [win.hybridRunPath, "--status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.ok) win.exeStatus = obj;
                } catch (e) {}
            }
        }
    }

    Process {
        id: exePruneProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.exeBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.ok) {
                        if (Array.isArray(obj.refreshed)) {
                            win.exeStatusMsg = "Refreshed " + obj.refreshed.length + " prefix(es) (" + (obj.theme || "dark") + " · " + (obj.dpi || 96) + " DPI)";
                        } else {
                            win.exeStatusMsg = "Reclaimed " + Number(obj.reclaimed_mb || 0).toFixed(1) + " MB (" + (obj.removed ? obj.removed.length : 0) + " prefix(es))";
                        }
                    }
                } catch (e) {}
                win.loadExeStatus();
            }
        }
        onExited: win.exeBusy = false
    }

    function loadExeStatus() {
        exeStatusProc.running = false;
        exeStatusProc.running = true;
    }

    function refreshExePrefixes(targetId) {
        if (win.exeBusy) return;
        win.exeBusy = true;
        win.exeStatusMsg = "Refreshing theme & links…";
        if (targetId && targetId !== "") {
            exePruneProc.command = [win.hybridRunPath, "--refresh", String(targetId)];
        } else {
            exePruneProc.command = [win.hybridRunPath, "--refresh"];
        }
        exePruneProc.running = false;
        exePruneProc.running = true;
    }

    function pruneExePrefixes(targetId) {
        if (win.exeBusy) return;
        win.exeBusy = true;
        win.exeStatusMsg = "Pruning...";
        if (targetId && targetId !== "") {
            exePruneProc.command = [win.hybridRunPath, "--prune", String(targetId)];
        } else {
            exePruneProc.command = [win.hybridRunPath, "--prune"];
        }
        exePruneProc.running = false;
        exePruneProc.running = true;
    }

    Process {
        id: exeVmActionProc
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                win.exeBusy = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj) {
                        if (typeof obj.count === "number") {
                            win.exeStatusMsg = "Scanned " + obj.count + " VM app(s) into Sidr Spotlight";
                        } else if (obj.ok && obj.state === "running") {
                            win.exeStatusMsg = "Tier-2 VM active (" + Number(obj.ram_mb || 0) + " MB · " + String(obj.profile || "nano") + ")";
                        } else if (obj.ok) {
                            win.exeStatusMsg = "Tier-2 VM torn down · 0 MB idle RAM";
                        } else if (obj.error) {
                            win.exeStatusMsg = String(obj.error);
                        }
                    }
                } catch (e) {}
                win.loadExeStatus();
            }
        }
        onExited: win.exeBusy = false
    }

    function toggleVmPower() {
        if (win.exeBusy) return;
        const vmObj = win.exeStatus.vm || ({});
        const isRunning = String(vmObj.state || "") === "running";
        win.exeBusy = true;
        win.exeStatusMsg = isRunning ? "Tearing down Tier-2 VM (0 MB RAM)…" : "Waking Tier-2 VM from hot snapshot…";
        exeVmActionProc.command = [
            win.hybridRunPath,
            isRunning ? "--vm-teardown" : "--vm-wake"
        ];
        exeVmActionProc.running = false;
        exeVmActionProc.running = true;
    }

    function scanVmApps() {
        if (win.exeBusy) return;
        win.exeBusy = true;
        win.exeStatusMsg = "Scanning VM Start Menu apps…";
        exeVmActionProc.command = [win.hybridRunPath, "--vm-scan"];
        exeVmActionProc.running = false;
        exeVmActionProc.running = true;
    }

    function saveAiSecretsAndProbe() {
        const payload = JSON.stringify({
            GEMINI_API_KEY: win.aiKeyGemini.trim(),
            ANTHROPIC_API_KEY: win.aiKeyAnthropic.trim(),
            OPENAI_API_KEY: win.aiKeyOpenAI.trim(),
            OPENROUTER_API_KEY: win.aiKeyOpenRouter.trim(),
            OMNIROUTE_URL: win.aiOmnirouteUrl.trim(),
            OMNIROUTE_API_KEY: win.aiKeyOmniroute.trim(),
            OLLAMA_HOST: win.aiOllamaHost.trim(),
            LLAMACPP_URL: win.aiLlamaCppUrl.trim()
        });
        aiSecretsSaveProc.pendingPayload = payload;
        aiSecretsSaveProc.running = false;
        aiSecretsSaveProc.running = true;
    }

    // Profile data management
    Process {
        id: profileLoadProc
        command: [
            "python3", "-c",
            "import json,os; from pathlib import Path\n"
            + "cfg=Path.home()/'.config'/'ai-native-shell'/'config.json'\n"
            + "user=os.environ.get('USER',''); disp=user.capitalize() if user else 'User'\n"
            + "face=''; bio=''\n"
            + "for f in [Path.home()/'.face', Path.home()/'.face.icon']:\n"
            + "  if f.is_file(): face=str(f); break\n"
            + "if cfg.is_file():\n"
            + "  try:\n"
            + "    d=json.loads(cfg.read_text())\n"
            + "    disp=d.get('profile',{}).get('displayName',disp)\n"
            + "    bio=d.get('profile',{}).get('bio','')\n"
            + "    custom_face=d.get('profile',{}).get('avatarPath','')\n"
            + "    if custom_face and Path(custom_face).is_file(): face=custom_face\n"
            + "  except: pass\n"
            + "print(json.dumps({'username':user,'displayName':disp,'bio':bio,'avatarPath':face}))"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    win.profileUsername = obj.username || "";
                    win.profileDisplayName = obj.displayName || "";
                    win.profileBio = obj.bio || "";
                    win.profileAvatarPath = obj.avatarPath || "";
                    win._savedProfileAvatarPath = win.profileAvatarPath;
                    win.profileAvatarUrl = win.profileAvatarPath !== "" ? ("file://" + win.profileAvatarPath + "?rev=" + win._avatarUrlRev) : "";
                    win._profileLoadedRev += 1;
                } catch (e) {
                    console.error("Profile load parse error:", e);
                }
            }
        }
    }

    Process {
        id: profileSaveProc
        command: ["true"]
        running: false
        onExited: function(exitCode, exitStatus) {
            win.profileSaving = false;
            if (exitCode === 0) {
                const avatarChanged = win.profileAvatarPath.trim() !== "" && win.profileAvatarPath.trim() !== win._savedProfileAvatarPath;
                win._savedProfileAvatarPath = win.profileAvatarPath.trim();
                win._avatarUrlRev += 1;
                if (win.profileAvatarPath.trim() !== "") {
                    win.profileAvatarUrl = "file://" + win.profileAvatarPath.trim() + "?rev=" + win._avatarUrlRev;
                }
                if (avatarChanged) {
                    win.syncAvatarToSddm(true);
                } else {
                    win.profileSaveStatus = "✓ Profile saved";
                    profileSaveStatusTimer.restart();
                }
            } else {
                win.profileSaveStatus = "✗ Save failed";
                profileSaveStatusTimer.restart();
            }
        }
    }

    Process {
        id: sddmAvatarSyncProc
        command: ["true"]
        running: false
        onExited: function(exitCode, exitStatus) {
            win.profileSaving = false;
            if (exitCode === 0) {
                win.profileSaveStatus = "✓ Profile & SDDM avatar updated";
            } else {
                win.profileSaveStatus = "✓ Saved locally (SDDM requires authentication)";
            }
            profileSaveStatusTimer.restart();
        }
    }

    Timer {
        id: profileSaveStatusTimer
        interval: 3000
        repeat: false
        onTriggered: win.profileSaveStatus = ""
    }

    function loadProfileData() {
        profileLoadProc.running = false;
        profileLoadProc.running = true;
    }

    function saveProfileData() {
        if (win.profileSaving || !win.configStore) return;
        win.profileSaving = true;
        win.profileSaveStatus = "Saving...";
        
        // Save to config.json via ConfigStore
        const payload = JSON.stringify({
            displayName: win.profileDisplayName.trim(),
            bio: win.profileBio.trim(),
            avatarPath: win.profileAvatarPath.trim()
        });
        
        profileSaveProc.command = [
            "python3", "-c",
            "import json,sys,os,shutil; from pathlib import Path\n"
            + "cfg=Path.home()/'.config'/'ai-native-shell'/'config.json'\n"
            + "profile=json.loads(sys.argv[1])\n"
            + "cfg.parent.mkdir(parents=True,exist_ok=True)\n"
            + "data=json.loads(cfg.read_text()) if cfg.is_file() else {}\n"
            + "data['profile']=profile\n"
            + "av=profile.get('avatarPath','')\n"
            + "if av and Path(av).is_file():\n"
            + "  for fn in ('.face', '.face.icon'):\n"
            + "    t=Path.home()/fn\n"
            + "    if str(t)!=av:\n"
            + "      shutil.copy2(av,t)\n"
            + "    os.chmod(t,0o644)\n"
            + "tmp=cfg.with_suffix('.tmp')\n"
            + "tmp.write_text(json.dumps(data,indent=2)+'\\n')\n"
            + "os.replace(tmp,cfg)",
            payload
        ];
        profileSaveProc.running = false;
        profileSaveProc.running = true;
    }

    function syncAvatarToSddm(fromSave) {
        const av = win.profileAvatarPath.trim();
        if (av === "") {
            win.profileSaveStatus = "Choose an avatar image first";
            profileSaveStatusTimer.restart();
            return;
        }
        win.profileSaving = true;
        win.profileSaveStatus = fromSave ? "Saved · Syncing SDDM avatar..." : "Syncing SDDM avatar...";
        sddmAvatarSyncProc.command = [
            "sh", "-c",
            "SCRIPT=\"$2\"; THEME=\"$3\"; "
            + "if command -v pkexec >/dev/null 2>&1; then "
            + "pkexec \"$SCRIPT\" \"$USER\" \"$1\" \"$THEME\"; "
            + "elif sudo -n true 2>/dev/null; then "
            + "sudo -n \"$SCRIPT\" \"$USER\" \"$1\" \"$THEME\"; "
            + "else exit 1; fi",
            "_", av, win.syncSddmScriptPath, win.sddmThemePath
        ];
        sddmAvatarSyncProc.running = false;
        sddmAvatarSyncProc.running = true;
    }

    function loadSddmWallpaperStatus() {
        if (sddmWallpaperStatusProc.running) return;
        sddmWallpaperStatusProc._rawOut = "";
        sddmWallpaperStatusProc.running = true;
    }

    function applySddmWallpaper(modeOverride, pathOverride) {
        if (win.sddmWallpaperBusy) return;
        const mode = (modeOverride && modeOverride !== "") ? modeOverride : win.sddmWallpaperMode;
        const path = (pathOverride && pathOverride !== "") ? pathOverride : win.sddmWallpaperSourcePath;
        if (!path || path.trim() === "") {
            win.sddmWallpaperStatus = "Choose a wallpaper file first (or click Use Desktop Wallpaper)";
            return;
        }
        win.sddmWallpaperMode = mode;
        win.sddmWallpaperSourcePath = path;
        win.sddmWallpaperBusy = true;
        win.sddmWallpaperStatus = "Applying " + mode + " wallpaper to SDDM…";
        sddmWallpaperApplyProc._rawOut = "";
        sddmWallpaperApplyProc.command = [
            "sh", "-c",
            "SCRIPT=\"$1\"; MODE=\"$2\"; FILE=\"$3\"; BLUR=\"$4\"; DIM=\"$5\"; THEME=\"$6\"; "
            + "if command -v pkexec >/dev/null 2>&1; then "
            + "  pkexec \"$SCRIPT\" --mode \"$MODE\" --path \"$FILE\" --blur \"$BLUR\" --dim \"$DIM\" --theme-src \"$THEME\"; "
            + "elif sudo -n true 2>/dev/null; then "
            + "  sudo -n \"$SCRIPT\" --mode \"$MODE\" --path \"$FILE\" --blur \"$BLUR\" --dim \"$DIM\" --theme-src \"$THEME\"; "
            + "else exit 1; fi",
            "_",
            win.syncSddmWallpaperScriptPath,
            mode,
            path,
            String(win.sddmWallpaperBlur),
            String(win.sddmWallpaperDim),
            win.sddmThemePath
        ];
        sddmWallpaperApplyProc.running = false;
        sddmWallpaperApplyProc.running = true;
    }

    function syncDesktopWallpaperToSddm() {
        if (!win.configStore) return;
        const mode = win.configStore.wallpaperMode === "live" ? "live" : "static";
        const path = mode === "live" ? win.configStore.liveWallpaperPath : win.configStore.wallpaperPath;
        if (!path || path.trim() === "") {
            win.sddmWallpaperStatus = "No active desktop wallpaper path configured";
            return;
        }
        win.applySddmWallpaper(mode, path);
    }

    function browseSddmWallpaper() {
        if (browseProc.running) return;
        win.browseKind = "sddm_wallpaper";
        browseProc.command = [
            "kdialog", "--title", "Choose SDDM Wallpaper (Static Image or Live Video/GIF)",
            "--getopenfilename", win.wallpaperLibraryPath,
            "Wallpapers (*.png *.jpg *.jpeg *.webp *.bmp *.mp4 *.webm *.mkv *.mov *.m4v *.gif *.apng)"
        ];
        browseProc.running = true;
    }

    function browseAvatar() {
        if (browseProc.running) return;
        win.browseKind = "avatar";
        browseProc.command = [
            "kdialog", "--title", "Choose Profile Picture",
            "--getopenfilename", Quickshell.env("HOME") + "/Pictures",
            "Images (*.png *.jpg *.jpeg *.webp *.gif)"
        ];
        browseProc.running = true;
    }

    onActiveTabChanged: {
        if (activeTab === "ai") win.loadAiSecretsAndProbe();
        if (activeTab === "profile") win.loadProfileData();
        if (activeTab === "exe") win.loadExeStatus();
        if (activeTab === "shortcuts") shortcutsTab.loadShortcuts();
        if (activeTab === "gestures") gesturesTab.loadStatus();
        if (activeTab === "fingerprint") fingerprintTab.loadStatus();
        if (activeTab === "controllers") controllersTab.loadStatus();
        if (activeTab === "personalisation" || activeTab === "quick") win.loadSddmWallpaperStatus();
        if (activeTab === "updates") updatesTab.onTabActivated();
        win.scrollNavToActive();
    }

    Process {
        id: mpvpaperCheckProc
        command: ["sh", "-c", "command -v mpvpaper >/dev/null 2>&1 && echo 1 || echo 0"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                win.mpvpaperInstalled = text.trim() === "1";
            }
        }
    }

    Process {
        id: sddmWallpaperStatusProc
        property string _rawOut: ""
        command: [win.syncSddmWallpaperScriptPath, "--status"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: sddmWallpaperStatusProc._rawOut = (text || "").trim()
        }
        onExited: function(_code) {
            try {
                const obj = JSON.parse(sddmWallpaperStatusProc._rawOut || "{}");
                if (obj && obj.ok) {
                    win.sddmThemeInstalled = !!obj.themeInstalled;
                    win.sddmWallpaperMode = (obj.mode === "live") ? "live" : "static";
                    win.sddmWallpaperCurrentBg = obj.background || "assets/wallpaper.jpg";
                    win.sddmWallpaperCurrentLive = obj.liveBackground || "";
                    if (obj.blur !== undefined) win.sddmWallpaperBlur = Number(obj.blur);
                    if (obj.dim !== undefined) win.sddmWallpaperDim = Number(obj.dim);
                }
            } catch (_e) {}
        }
    }

    Process {
        id: sddmWallpaperApplyProc
        property string _rawOut: ""
        command: ["true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: sddmWallpaperApplyProc._rawOut = (text || "").trim()
        }
        onExited: function(code) {
            win.sddmWallpaperBusy = false;
            if (code === 0) {
                win.sddmWallpaperStatus = "✓ Updated SDDM " + win.sddmWallpaperMode + " wallpaper";
                win.loadSddmWallpaperStatus();
            } else {
                win.sddmWallpaperStatus = "SDDM update cancelled or failed (exit " + code + ")";
            }
        }
    }

    FileDialog {
        id: themeExportDialog
        title: "Export Sidr Theme"
        fileMode: FileDialog.SaveFile
        nameFilters: ["Sidr theme (*.sidrtheme *.json)", "JSON files (*.json)"]
        onAccepted: {
            if (!win.configStore) return;
            const theme = {
                name: win.configStore.themeName,
                preset: win.configStore.themePreset,
                appearance_mode: win.configStore.appearanceMode,
                accent_color: win.configStore.themeAccentColor,
                palette_overrides: win.configStore.sanitizePaletteOverrides(win.configStore.themePaletteOverrides)
            };
            themeExportProc.command = [
                "python3", "-c",
                "import json,pathlib,sys; pathlib.Path(sys.argv[1]).write_text(json.dumps({'version':1,'theme':json.loads(sys.argv[2])},indent=2)+'\\n',encoding='utf-8')",
                win.localPathFromUrl(themeExportDialog.selectedFile), JSON.stringify(theme)
            ];
            themeExportProc.running = false;
            themeExportProc.running = true;
        }
    }

    ColorDialog {
        id: themeColorDialog
        title: "Choose Sidr Accent Color"
        onAccepted: win.setThemeAccent(selectedColor.toString())
    }

    Dialog {
        id: themeRenameDialog
        title: "Rename Saved Theme"
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: win.renameSavedThemePreset(win.themeRenameIndex, themeRenameField.text)

        contentItem: TextField {
            id: themeRenameField
            text: win.themeRenameDraft
            placeholderText: "Theme name"
            color: Tokens.textPrimary
            placeholderTextColor: Tokens.textSecondary
            background: Rectangle { radius: Tokens.radiusMd; color: Tokens.surface; border.color: Tokens.border; border.width: 1 }
            onTextEdited: win.themeRenameDraft = text
        }
    }

    FileDialog {
        id: themeImportDialog
        title: "Import Sidr Theme"
        fileMode: FileDialog.OpenFile
        nameFilters: ["Sidr theme (*.sidrtheme *.json)", "JSON files (*.json)"]
        onAccepted: {
            themeImportProc.command = [
                "python3", "-c",
                "import json,sys; raw=json.load(open(sys.argv[1],encoding='utf-8')); print(json.dumps(raw.get('theme',raw)))",
                win.localPathFromUrl(themeImportDialog.selectedFile)
            ];
            themeImportProc.running = false;
            themeImportProc.running = true;
        }
    }

    Process {
        id: themeExportProc
        command: ["true"]
        running: false
    }

    Process {
        id: themeImportProc
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                if (!win.configStore) return;
                try {
                    const theme = JSON.parse((text || "").trim());
                    if (!win.configStore.isValidTheme(theme.preset)
                            || !ThemePalette.isValidHex(theme.accent_color))
                        throw new Error("Theme preset or accent color is invalid");
                    win.configStore.themeName = String(theme.name || ThemePalette.presetById(theme.preset).name).slice(0, 48);
                    win.configStore.themePreset = ThemePalette.normalizePreset(theme.preset);
                    win.configStore.appearanceMode = win.configStore.isValidAppearanceMode(theme.appearance_mode)
                        ? theme.appearance_mode : "auto";
                    win.configStore.themeAccentColor = theme.accent_color.toUpperCase();
                    win.configStore.themePaletteOverrides = win.configStore.sanitizePaletteOverrides(theme.palette_overrides);
                    win.configStore.saveConfig();
                    win.themeImportStatus = "Theme imported";
                } catch (err) {
                    win.themeImportStatus = "Could not import theme: " + err;
                }
            }
        }
    }

    title: "Sidr Settings"
    visible: win.open
    width: 1020
    height: 700
    minimumSize: Qt.size(800, 560)
    color: Tokens.background

    Behavior on color { ColorAnimation { duration: Tokens.animTheme } }

    onConfigStoreChanged: {
        LockscreenCompat.Config.sidrConfigStore = win.configStore;
        LockscreenCompat.GlobalStates.sidrConfigStore = win.configStore;
    }

    onVisibleChanged: {
        if (visible) {
            LockscreenCompat.Config.sidrConfigStore = win.configStore;
            LockscreenCompat.GlobalStates.sidrConfigStore = win.configStore;
        } else if (!visible && win.open) {
            win.hide();
        }
    }

    Component.onCompleted: win.loadProfileData()

    Item {
        id: rootFocus
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            if (shortcutEditorModal.open) {
                if (shortcutEditorModal.recording) {
                    shortcutEditorModal.recording = false;
                } else if (!shortcutEditorModal.busy) {
                    shortcutEditorModal.closeModal();
                }
                return;
            }
            if (win.searchQuery !== "") {
                win.searchQuery = "";
            }
        }

        Rectangle {
            id: windowCard
            anchors.fill: parent
            color: Tokens.background

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                // Top Header + Search Bar (unified single-line titlebar)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceMd

                    MouseArea {
                        Layout.preferredWidth: win.hyprbarsLoaded ? 0 : 62
                        Layout.preferredHeight: 28
                        visible: !win.hyprbarsLoaded
                        onPressed: win.startSystemMove()
                    }

                    RowLayout {
                        spacing: Tokens.spaceSm

                        Image {
                            Layout.preferredWidth: 20
                            Layout.preferredHeight: 20
                            sourceSize.width: 40
                            sourceSize.height: 40
                            source: "../../assets/icons/sidr-settings.svg"
                            cache: false
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                        }

                        Text {
                            text: "Sidr Settings"
                            font.family: Tokens.fontSans
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: Tokens.textPrimary
                        }

                        MouseArea {
                            Layout.fillHeight: true
                            Layout.preferredWidth: 14
                            onPressed: win.startSystemMove()
                        }
                    }

                    // Clean Obsidian Search Filter Input
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 340
                        implicitHeight: 32
                        color: Tokens.surface
                        radius: 16
                        border.width: 1
                        border.color: searchInput.activeFocus ? Tokens.border : Tokens.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceXs

                            MonoIcon {
                                name: "search"
                                size: 13
                                color: Tokens.textSecondary
                            }

                            TextField {
                                id: searchInput
                                Layout.fillWidth: true
                                placeholderText: "Search settings..."
                                text: win.searchQuery
                                onTextChanged: win.searchQuery = text
                                color: Tokens.textPrimary
                                placeholderTextColor: Tokens.textSecondary
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                background: Item {}
                                selectByMouse: true
                            }

                            Rectangle {
                                visible: win.searchQuery !== ""
                                Layout.preferredWidth: 20
                                Layout.preferredHeight: 20
                                radius: 10
                                color: clrSearchMouse.containsMouse ? Tokens.hover : "transparent"

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 11
                                    color: Tokens.textPrimary
                                }

                                MouseArea {
                                    id: clrSearchMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.searchQuery = ""
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28

                        MouseArea {
                            anchors.fill: parent
                            onPressed: win.startSystemMove()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Tokens.hover
                }

                // Two-Pane Body: Left Rail (200px Obsidian) + Right Content Pane
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 14

                    // Left Navigation Rail
                    Rectangle {
                        Layout.preferredWidth: 200
                        Layout.fillHeight: true
                        color: Tokens.surface
                        border.color: Tokens.border
                        border.width: 1
                        radius: 16

                        ListView {
                            id: categoryNavList
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 3
                            clip: true
                            model: win.categories

                            delegate: Rectangle {
                                id: navItem
                                required property var modelData
                                readonly property bool isGroupHeader: Boolean(navItem.modelData.header)
                                readonly property bool selected: !navItem.isGroupHeader && !win.searching && win.activeTab === navItem.modelData.id
                                width: ListView.view.width
                                height: navItem.isGroupHeader ? 25 : 35
                                radius: navItem.isGroupHeader ? 0 : 10
                                color: navItem.selected
                                       ? Tokens.hover
                                       : (!navItem.isGroupHeader && navMouse.containsMouse ? Tokens.hover : "transparent")
                                border.color: navItem.selected ? Tokens.border : "transparent"
                                border.width: 1

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: Tokens.spaceSm
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 2
                                    visible: navItem.isGroupHeader
                                    text: navItem.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1.1
                                    color: Tokens.textSecondary
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceSm
                                    anchors.rightMargin: Tokens.spaceSm
                                    spacing: Tokens.spaceSm
                                    visible: !navItem.isGroupHeader

                                    Rectangle {
                                        Layout.preferredWidth: 3
                                        Layout.preferredHeight: 14
                                        radius: 1.5
                                        visible: navItem.selected
                                        color: Tokens.textPrimary
                                    }

                                    ClippingRectangle {
                                        Layout.preferredWidth: 20
                                        Layout.preferredHeight: 20
                                        radius: 10
                                        visible: navItem.modelData.id === "profile" && win.profileAvatarUrl !== ""
                                        color: Tokens.glassElevated
                                        border.width: 1
                                        border.color: navItem.selected ? Tokens.accentMauve : Tokens.border

                                        Image {
                                            anchors.fill: parent
                                            source: win.profileAvatarUrl
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            cache: false
                                        }
                                    }

                                    MonoIcon {
                                        visible: !(navItem.modelData.id === "profile" && win.profileAvatarUrl !== "")
                                        name: navItem.modelData.icon
                                        size: 15
                                        color: navItem.selected ? Tokens.textPrimary : Tokens.textSecondary
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: navItem.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: navItem.selected ? Font.DemiBold : Font.Medium
                                        color: navItem.selected ? Tokens.textPrimary : Tokens.textSecondary
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: navMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    enabled: !navItem.isGroupHeader
                                    onClicked: {
                                        win.searchQuery = "";
                                        win.activeTab = navItem.modelData.id;
                                    }
                                }
                            }
                        }
                    }

                    // Right Scrollable Settings Pane
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: Tokens.spaceSm

                    ScrollView {
                        id: rightScrollView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: availableWidth
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        ColumnLayout {
                            width: rightScrollView.availableWidth
                            spacing: Tokens.spaceMd

                            ColumnLayout {
                                visible: !win.searching
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    text: win.activePageTitle()
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 23
                                    font.weight: Font.Bold
                                    color: Tokens.textPrimary
                                }

                                Text {
                                    text: win.activePageDescription()
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    color: Tokens.textSecondary
                                    wrapMode: Text.WordWrap
                                    Layout.fillWidth: true
                                }
                            }

                            Text {
                                visible: win.searching
                                text: win.activePageTitle()
                                font.family: Tokens.fontSans
                                font.pixelSize: 23
                                font.weight: Font.Bold
                                color: Tokens.textPrimary
                            }

                            // PERSONALISATION SUB-TABS BAR (Theming | Wallpaper | Lock Screen)
                            StyledRect {
                                id: personalisationBar
                                visible: win.activeTab === "personalisation" && !win.searching
                                Layout.fillWidth: true
                                implicitHeight: 42
                                variant: "internal"
                                radius: 12

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    spacing: 4

                                    Repeater {
                                        model: [
                                            { id: "theming",    label: "Theming",     icon: "palette" },
                                            { id: "wallpaper",  label: "Wallpaper",   icon: "image" },
                                            { id: "lockscreen", label: "Lock Screen", icon: "lock" }
                                        ]

                                        delegate: Rectangle {
                                            id: subTabBtn
                                            required property var modelData
                                            readonly property bool active: win.personalisationSubTab === subTabBtn.modelData.id
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 9
                                            color: subTabBtn.active
                                                   ? Tokens.accentMauve
                                                   : (subTabMouse.containsMouse ? Tokens.pillHover : "transparent")

                                            Behavior on color {
                                                enabled: !Tokens.reducedMotion
                                                ColorAnimation { duration: Tokens.animFast }
                                            }

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 6

                                                MonoIcon {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    name: subTabBtn.modelData.icon
                                                    size: 13
                                                    color: subTabBtn.active ? Tokens.accentText : Tokens.text
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: subTabBtn.modelData.label
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    font.weight: Font.DemiBold
                                                    color: subTabBtn.active ? Tokens.accentText : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                id: subTabMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.personalisationSubTab = subTabBtn.modelData.id
                                            }
                                        }
                                    }
                                }
                            }

                            // 0. PROFILE TAB
                            SettingsCard {
                                visible: win.matchesSearch("profile", "profile user name avatar picture bio display username identity account")
                                title: "User Profile"
                                subtitle: "Your display name, avatar, and bio for the Sidr desktop"

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceMd

                                    // Profile avatar preview + change button
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Tokens.spaceMd

                                        ClippingRectangle {
                                            Layout.preferredWidth: 80
                                            Layout.preferredHeight: 80
                                            radius: 40
                                            color: Tokens.glassElevated
                                            border.width: 2
                                            border.color: Tokens.accentMauve

                                            Image {
                                                anchors.fill: parent
                                                source: win.profileAvatarUrl
                                                fillMode: Image.PreserveAspectCrop
                                                visible: win.profileAvatarUrl !== ""
                                                asynchronous: true
                                                cache: false
                                            }

                                            Rectangle {
                                                anchors.fill: parent
                                                visible: win.profileAvatarUrl === ""
                                                gradient: Gradient {
                                                    GradientStop { position: 0.0; color: Tokens.accentMauve }
                                                    GradientStop { position: 1.0; color: Tokens.accentBlue }
                                                }

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: win.profileDisplayName.length > 0 ? win.profileDisplayName.charAt(0).toUpperCase() : "U"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 32
                                                    font.weight: Font.Bold
                                                    color: Tokens.accentText
                                                }
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: win.profileDisplayName !== "" ? win.profileDisplayName : "No name set"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 16
                                                font.weight: Font.Bold
                                                color: Tokens.text
                                            }

                                            Text {
                                                text: "@" + (win.profileUsername !== "" ? win.profileUsername : "unknown")
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                color: Tokens.subtext1
                                            }

                                            Rectangle {
                                                implicitHeight: 30
                                                implicitWidth: avatarBtnLbl.implicitWidth + 20
                                                radius: 8
                                                color: avatarBtnMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                                                Text {
                                                    id: avatarBtnLbl
                                                    anchors.centerIn: parent
                                                    text: "Change Avatar"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    font.weight: Font.DemiBold
                                                    color: Tokens.accentText
                                                }

                                                MouseArea {
                                                    id: avatarBtnMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.browseAvatar()
                                                }
                                            }
                                        }
                                    }

                                    // Display Name field
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Text {
                                            text: "Display Name"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: Tokens.subtext0
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: 36
                                            radius: 10
                                            color: Tokens.base
                                            border.color: displayNameInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                                            border.width: 1

                                            TextInput {
                                                id: displayNameInput
                                                anchors.fill: parent
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 12
                                                verticalAlignment: Text.AlignVCenter
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                color: Tokens.text
                                                clip: true
                                                selectByMouse: true

                                                function syncFromLoad() {
                                                    text = win.profileDisplayName;
                                                }

                                                Connections {
                                                    target: win
                                                    function on_ProfileLoadedRevChanged() {
                                                        displayNameInput.syncFromLoad();
                                                    }
                                                }

                                                Component.onCompleted: syncFromLoad()

                                                onTextChanged: {
                                                    win.profileDisplayName = text;
                                                }

                                                Text {
                                                    anchors.fill: parent
                                                    verticalAlignment: Text.AlignVCenter
                                                    visible: displayNameInput.text === ""
                                                    text: "Your name as shown in the shell"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    color: Tokens.overlay0
                                                }
                                            }
                                        }
                                    }

                                    // Bio field
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Text {
                                            text: "Bio"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: Tokens.subtext0
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: 72
                                            radius: 10
                                            color: Tokens.base
                                            border.color: bioInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                                            border.width: 1

                                            ScrollView {
                                                anchors.fill: parent
                                                anchors.margins: 12
                                                clip: true
                                                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                                                TextArea {
                                                    id: bioInput
                                                    width: parent.width
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    color: Tokens.text
                                                    wrapMode: TextArea.Wrap
                                                    selectByMouse: true
                                                    background: Item {}

                                                    function syncFromLoad() {
                                                        text = win.profileBio;
                                                    }

                                                    Connections {
                                                        target: win
                                                        function on_ProfileLoadedRevChanged() {
                                                            bioInput.syncFromLoad();
                                                        }
                                                    }

                                                    Component.onCompleted: syncFromLoad()

                                                    onTextChanged: {
                                                        win.profileBio = text;
                                                    }

                                                    Text {
                                                        anchors.top: parent.top
                                                        anchors.left: parent.left
                                                        visible: bioInput.text === ""
                                                        text: "A short description about yourself (optional)"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeSm
                                                        color: Tokens.overlay0
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Save button + status
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Tokens.spaceSm

                                        Rectangle {
                                            implicitHeight: 36
                                            implicitWidth: saveProfileLbl.implicitWidth + 24
                                            radius: 10
                                            color: saveProfileMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve
                                            opacity: win.profileSaving ? 0.5 : 1.0

                                            Text {
                                                id: saveProfileLbl
                                                anchors.centerIn: parent
                                                text: win.profileSaving ? "Saving..." : "Save Profile"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                font.weight: Font.DemiBold
                                                color: Tokens.accentText
                                            }

                                            MouseArea {
                                                id: saveProfileMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                enabled: !win.profileSaving
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.saveProfileData()
                                            }
                                        }

                                        Rectangle {
                                            visible: win.profileAvatarUrl !== ""
                                            implicitHeight: 36
                                            implicitWidth: syncSddmLbl.implicitWidth + 20
                                            radius: 10
                                            color: syncSddmMouse.containsMouse ? Qt.rgba(0.533, 0.753, 0.816, 0.24) : Qt.rgba(0.533, 0.753, 0.816, 0.14)
                                            border.color: Qt.rgba(0.533, 0.753, 0.816, 0.34)
                                            border.width: 1
                                            opacity: win.profileSaving ? 0.5 : 1.0

                                            Text {
                                                id: syncSddmLbl
                                                anchors.centerIn: parent
                                                text: "Sync Avatar to SDDM"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                font.weight: Font.DemiBold
                                                color: Tokens.accentBlue
                                            }

                                            MouseArea {
                                                id: syncSddmMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                enabled: !win.profileSaving
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.syncAvatarToSddm(false)
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: win.profileSaveStatus
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: win.profileSaveStatus.indexOf("✓") >= 0 ? Tokens.green : Tokens.red
                                            visible: win.profileSaveStatus !== ""
                                        }
                                    }

                                    // Info note
                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: infoNote.implicitHeight + Tokens.spaceSm
                                        radius: 10
                                        color: Tokens.glassRecessed

                                        Text {
                                            id: infoNote
                                            anchors.fill: parent
                                            anchors.margins: Tokens.spaceSm
                                            text: "Your profile data is stored locally in ~/.config/ai-native-shell/config.json. Avatar is copied to ~/.face for SDDM/system integration."
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: Tokens.subtext0
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }
                            }

                            // 1. QUICK TAB
                            SettingsCard {
                                visible: win.matchesSearch("quick", "quick wallpaper theme preset bar style ai assistant")
                                title: "Quick Controls"
                                subtitle: "Instant visual and AI preferences"

                                SettingsSegmentedRow {
                                    label: "Theme Preset"
                                    currentValue: win.configStore ? win.configStore.themePreset : Tokens.themePreset
                                    options: [
                                        { value: "mokka", label: "Mokka Mauve" },
                                        { value: "ryoku-noir", label: "Ryoku Noir" },
                                        { value: "nord-slate", label: "Nord Slate" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.themePreset = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Top Bar Style"
                                    currentValue: win.configStore ? win.configStore.barStyle : "minimal-pills"
                                    options: [
                                        { value: "minimal-pills", label: "Minimal Pills" },
                                        { value: "liquid", label: "Liquid Bar" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barStyle = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "AI Assistant"
                                    description: "Enable local-first AI Command Center integration"
                                    iconName: "sparkles"
                                    checked: win.configStore ? win.configStore.aiEnabled : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("quick", "quick wallpaper background gallery folder still static image live video gif animated")
                                         || win.matchesSearch("personalisation", "personalisation wallpaper hyprpaper image video gif animated", "wallpaper")
                                title: "Wallpaper Gallery"
                                subtitle: "Browse and choose from every wallpaper in your library."

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceXs

                                    StyledRect {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        variant: "internal"
                                        radius: 9

                                        Text {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideMiddle
                                            text: win.wallpaperLibraryPath
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.subtext1
                                        }
                                    }

                                    StyledRect {
                                        variant: "pill"
                                        hovered: openWallpaperFolderBtn.containsMouse
                                        implicitWidth: openWallpaperFolderText.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: openWallpaperFolderText
                                            anchors.centerIn: parent
                                            text: "Open Folder"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: openWallpaperFolderBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached(["xdg-open", win.wallpaperLibraryPath])
                                        }
                                    }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: refreshWallpaperBtn.containsMouse
                                        implicitWidth: refreshWallpaperText.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: refreshWallpaperText
                                            anchors.centerIn: parent
                                            text: "Refresh"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentText
                                        }

                                        MouseArea {
                                            id: refreshWallpaperBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.scanWallpapers();
                                                win.scanVideoWallpapers();
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Text {
                                        Layout.fillWidth: true
                                        text: "ALL WALLPAPERS"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                        font.letterSpacing: 1
                                        color: Tokens.subtext0
                                    }

                                    Text {
                                        visible: win.allWallpaperItems.length > 4
                                        text: win.showAllWallpaperItems ? "Show Less" : "Show All (" + win.allWallpaperItems.length + ")"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.Medium
                                        color: wallpaperShowAllMouse.containsMouse ? Tokens.accentMauve : Tokens.text

                                        MouseArea {
                                            id: wallpaperShowAllMouse
                                            anchors.fill: parent
                                            anchors.margins: -6
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.showAllWallpaperItems = !win.showAllWallpaperItems
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: !win.mpvpaperInstalled && (win.videoWallpapers.length + win.gifWallpapers.length) > 0
                                    Layout.fillWidth: true
                                    implicitHeight: mpvpaperNotice.implicitHeight + 16
                                    radius: 10
                                    color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.14)
                                    border.width: 1
                                    border.color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.45)

                                    Text {
                                        id: mpvpaperNotice
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        text: "Live wallpapers need mpvpaper. Still images are ready to use."
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.yellow
                                        wrapMode: Text.WordWrap
                                    }
                                }

                                Text {
                                    visible: win.allWallpaperItems.length === 0
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: "No wallpapers found. Add still images, videos, or GIFs to Pictures/Wallpaper, then refresh."
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: Math.max(1, Math.floor(width / 180))
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: win.showAllWallpaperItems ? win.allWallpaperItems : win.allWallpaperItems.slice(0, 4)

                                        delegate: Rectangle {
                                            id: wpTile
                                            required property var modelData
                                            readonly property bool isStatic: wpTile.modelData.kind === "static"
                                            readonly property bool isGif: wpTile.modelData.path.toLowerCase().endsWith(".gif")
                                            readonly property bool isCurrent: win.configStore && (wpTile.isStatic
                                                ? win.configStore.wallpaperPath === wpTile.modelData.path
                                                : win.configStore.liveWallpaperPath === wpTile.modelData.path)

                                            Layout.preferredWidth: 168
                                            implicitHeight: 104
                                            radius: 13
                                            color: Tokens.surface0
                                            border.width: wpTile.isCurrent ? 2 : 1
                                            border.color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.rimHighlight
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                anchors.margins: wpTile.isCurrent ? 2 : 0
                                                source: wpTile.isStatic
                                                    ? "file://" + wpTile.modelData.path
                                                    : (wpTile.modelData.thumb ? "file://" + wpTile.modelData.thumb : "")
                                                fillMode: Image.PreserveAspectCrop
                                                visible: wpTile.isStatic || Boolean(wpTile.modelData.thumb)
                                                asynchronous: true
                                                sourceSize.width: 400
                                                sourceSize.height: 240
                                            }

                                            AnimatedImage {
                                                anchors.fill: parent
                                                anchors.margins: wpTile.isCurrent ? 2 : 0
                                                source: wpTile.isGif ? "file://" + wpTile.modelData.path : ""
                                                fillMode: Image.PreserveAspectCrop
                                                playing: wallpaperTileMouse.containsMouse
                                                visible: wpTile.isGif && wallpaperTileMouse.containsMouse
                                                asynchronous: true
                                                cache: false
                                            }

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: "video"
                                                size: 24
                                                color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.subtext0
                                                visible: !wpTile.isStatic && !wpTile.modelData.thumb
                                            }

                                            Rectangle {
                                                anchors.top: parent.top
                                                anchors.right: parent.right
                                                anchors.margins: 5
                                                radius: 6
                                                color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.8)
                                                border.width: 1
                                                border.color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.border
                                                implicitWidth: wallpaperTypeText.implicitWidth + 12
                                                implicitHeight: 18

                                                Text {
                                                    id: wallpaperTypeText
                                                    anchors.centerIn: parent
                                                    text: wpTile.isStatic ? "STATIC" : "LIVE"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 8
                                                    font.weight: Font.Bold
                                                    color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 28
                                                color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.67)

                                                Text {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 6
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: wpTile.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 10
                                                    font.weight: wpTile.isCurrent ? Font.DemiBold : Font.Normal
                                                    color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                id: wallpaperTileMouse
                                                anchors.fill: parent
                                                enabled: wpTile.isStatic || win.mpvpaperInstalled
                                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        if (wpTile.isStatic)
                                                            win.configStore.applyWallpaper(wpTile.modelData.path);
                                                        else
                                                            win.configStore.applyLiveWallpaper(wpTile.modelData.path);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 1B. SDDM LOGIN WALLPAPER CARD (STATIC & LIVE)
                            SettingsCard {
                                visible: win.matchesSearch("personalisation", "personalisation wallpaper sddm login greeter static image live video gif blur dim", "wallpaper")
                                         || (win.searching && "sddm login greeter wallpaper static live video gif".indexOf(win.searchQuery.trim().toLowerCase()) >= 0)
                                title: "SDDM Login Screen Wallpaper"
                                subtitle: "Set a static image or live video/GIF background for the Sidr SDDM login screen"

                                SettingsSegmentedRow {
                                    label: "SDDM Wallpaper Mode"
                                    description: "Static renders a high-res image; Live loops a silent video or animated GIF in SDDM"
                                    currentValue: win.sddmWallpaperMode
                                    options: [
                                        { value: "static", label: "Static Image" },
                                        { value: "live", label: "Live Video / GIF" }
                                    ]
                                    onSelected: function(v) { win.sddmWallpaperMode = v; }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: sddmInfoCol.implicitHeight + 14
                                    radius: 10
                                    color: Tokens.glassRecessed
                                    border.width: 1
                                    border.color: Tokens.border

                                    ColumnLayout {
                                        id: sddmInfoCol
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: win.sddmThemeInstalled
                                                  ? ("Current SDDM: " + (win.sddmWallpaperCurrentLive !== "" ? ("LIVE · " + win.sddmWallpaperCurrentLive) : ("STATIC · " + win.sddmWallpaperCurrentBg)))
                                                  : "Sidr SDDM theme not installed in /usr/share/sddm/themes/sidr"
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.textPrimary
                                            elide: Text.ElideMiddle
                                        }

                                        Text {
                                            visible: win.sddmWallpaperSourcePath !== ""
                                            Layout.fillWidth: true
                                            text: "Selected: " + win.sddmWallpaperSourcePath
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.accent
                                            elide: Text.ElideMiddle
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceXs

                                    StyledRect {
                                        variant: "pill"
                                        hovered: sddmSyncDesktopMouse.containsMouse
                                        opacity: (win.sddmThemeInstalled && !win.sddmWallpaperBusy) ? 1.0 : 0.45
                                        implicitHeight: 34
                                        implicitWidth: sddmSyncDesktopTxt.implicitWidth + 18
                                        radius: 10

                                        Text {
                                            id: sddmSyncDesktopTxt
                                            anchors.centerIn: parent
                                            text: "Use Current Desktop Wallpaper"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: sddmSyncDesktopMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: win.sddmThemeInstalled && !win.sddmWallpaperBusy
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.syncDesktopWallpaperToSddm()
                                        }
                                    }

                                    StyledRect {
                                        variant: "pill"
                                        hovered: sddmBrowseMouse.containsMouse
                                        opacity: !win.sddmWallpaperBusy ? 1.0 : 0.45
                                        implicitHeight: 34
                                        implicitWidth: sddmBrowseTxt.implicitWidth + 18
                                        radius: 10

                                        Text {
                                            id: sddmBrowseTxt
                                            anchors.centerIn: parent
                                            text: "Browse File…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: sddmBrowseMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: !win.sddmWallpaperBusy
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.browseSddmWallpaper()
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: sddmApplyMouse.containsMouse
                                        opacity: (win.sddmThemeInstalled && win.sddmWallpaperSourcePath !== "" && !win.sddmWallpaperBusy) ? 1.0 : 0.45
                                        implicitHeight: 34
                                        implicitWidth: sddmApplyTxt.implicitWidth + 22
                                        radius: 10

                                        Text {
                                            id: sddmApplyTxt
                                            anchors.centerIn: parent
                                            text: win.sddmWallpaperBusy ? "Applying…" : "Apply to SDDM"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentForeground
                                        }

                                        MouseArea {
                                            id: sddmApplyMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: win.sddmThemeInstalled && win.sddmWallpaperSourcePath !== "" && !win.sddmWallpaperBusy
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.applySddmWallpaper("", "")
                                        }
                                    }
                                }

                                Text {
                                    visible: win.allWallpaperItems.length > 0
                                    Layout.fillWidth: true
                                    text: "QUICK PICK FROM LIBRARY (" + (win.sddmWallpaperMode === "live" ? "LIVE" : "STATIC") + ")"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.8
                                    color: Tokens.subtext0
                                }

                                GridLayout {
                                    visible: win.allWallpaperItems.length > 0
                                    Layout.fillWidth: true
                                    columns: Math.max(1, Math.floor(width / 165))
                                    columnSpacing: Tokens.spaceXs
                                    rowSpacing: Tokens.spaceXs

                                    Repeater {
                                        model: win.allWallpaperItems.filter(function(item) { return item.kind === win.sddmWallpaperMode; }).slice(0, 8)

                                        delegate: Rectangle {
                                            id: sddmTile
                                            required property var modelData
                                            readonly property bool isSelected: win.sddmWallpaperSourcePath === sddmTile.modelData.path
                                            Layout.preferredWidth: 156
                                            implicitHeight: 88
                                            radius: 10
                                            color: Tokens.surface0
                                            border.width: sddmTile.isSelected ? 2 : 1
                                            border.color: sddmTile.isSelected ? Tokens.accent : Tokens.rimHighlight
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                source: sddmTile.modelData.kind === "static"
                                                        ? ("file://" + sddmTile.modelData.path)
                                                        : (sddmTile.modelData.thumb ? ("file://" + sddmTile.modelData.thumb) : "")
                                                fillMode: Image.PreserveAspectCrop
                                                visible: sddmTile.modelData.kind === "static" || Boolean(sddmTile.modelData.thumb)
                                                asynchronous: true
                                                sourceSize.width: 320
                                                sourceSize.height: 180
                                            }

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: "video"
                                                size: 20
                                                color: sddmTile.isSelected ? Tokens.accent : Tokens.subtext0
                                                visible: sddmTile.modelData.kind === "live" && !sddmTile.modelData.thumb
                                            }

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 22
                                                color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.72)

                                                Text {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 6
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: sddmTile.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 9
                                                    color: sddmTile.isSelected ? Tokens.accent : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.sddmWallpaperSourcePath = sddmTile.modelData.path
                                            }
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "SDDM Background Blur"
                                    description: "Frosted glass blur strength on the login screen"
                                    from: 0
                                    to: 100
                                    stepSize: 2
                                    suffix: "%"
                                    value: win.sddmWallpaperBlur
                                    onValueEdited: function(v) { win.sddmWallpaperBlur = Math.round(v); }
                                }

                                SettingsSliderRow {
                                    label: "SDDM Background Dim"
                                    description: "Dark scrim over SDDM wallpaper for legible glass text"
                                    from: 0
                                    to: 80
                                    stepSize: 2
                                    suffix: "%"
                                    value: win.sddmWallpaperDim
                                    onValueEdited: function(v) { win.sddmWallpaperDim = Math.round(v); }
                                }

                                Text {
                                    visible: win.sddmWallpaperStatus !== ""
                                    Layout.fillWidth: true
                                    text: win.sddmWallpaperStatus
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: win.sddmWallpaperStatus.indexOf("✓") >= 0 ? Tokens.success : Tokens.warning
                                    wrapMode: Text.WordWrap
                                }
                            }

                            // 2. GENERAL TAB
                            SettingsCard {
                                visible: win.matchesSearch("general", "general time clock 24h 24-hour audio volume cap confirm destructive session")
                                title: "Time, Audio & Safety"
                                subtitle: "General shell preferences persisted to config.json"

                                SettingsToggleRow {
                                    label: "24-Hour Clock"
                                    description: "Use 24-hour time format across top notch and desktop clock"
                                    checked: win.configStore ? win.configStore.clock24h : true
                                    onToggled: function(val) {
                                        if (win.configStore) win.configStore.setClock24h(val);
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Audio Volume Cap"
                                    description: "Maximum volume ceiling for scroll & quick controls"
                                    from: 50
                                    to: 150
                                    stepSize: 5
                                    suffix: "%"
                                    value: win.configStore ? win.configStore.audioMaxPercent : 100
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.audioMaxPercent = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Confirm Destructive Actions"
                                    description: "Require confirmation before resetting config or session exit"
                                    checked: win.configStore ? win.configStore.confirmSessionActions : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.confirmSessionActions = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            // 3. BAR TAB
                            SettingsCard {
                                visible: win.matchesSearch("bar", "bar panel top bottom style minimal liquid workspaces empty active title dynamic notch clock mpris")
                                title: "Top Bar & Workspaces"
                                subtitle: "Configure bar geometry, workspace visibility, and center notch"

                                SettingsSegmentedRow {
                                    label: "Bar Layout Style"
                                    currentValue: win.configStore ? win.configStore.barStyle : "minimal-pills"
                                    options: [
                                        { value: "minimal-pills", label: "Minimal Pills" },
                                        { value: "liquid", label: "Liquid Full Bar" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barStyle = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Bar Position"
                                    currentValue: win.configStore ? win.configStore.barPosition : "top"
                                    options: [
                                        { value: "top", label: "Top" },
                                        { value: "bottom", label: "Bottom" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.barPosition = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Workspace Count"
                                    description: "Maximum workspaces tracked in panel"
                                    from: 1
                                    to: 10
                                    stepSize: 1
                                    value: win.configStore ? win.configStore.workspaceCount : 10
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.workspaceCount = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Show Empty Workspaces"
                                    description: "Display all workspace numbers instead of only active/occupied"
                                    checked: win.configStore ? win.configStore.showEmptyWorkspaces : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showEmptyWorkspaces = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Active Window Title"
                                    description: "Show focused app title beside workspace pills"
                                    checked: win.configStore ? win.configStore.showActiveTitle : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showActiveTitle = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Dynamic Center Notch"
                                    description: "Interactive clock & MPRIS mini-hub in bar center"
                                    checked: win.configStore ? win.configStore.showDynamicNotch : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showDynamicNotch = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("background", "weather location city udaipur jaipur lat lon forecast")
                                title: "Weather Location"
                                subtitle: win.configStore
                                          ? ("Active: " + win.configStore.weatherLocation + " (" + win.configStore.weatherLat.toFixed(4) + ", " + win.configStore.weatherLon.toFixed(4) + ")")
                                          : "Active: Udaipur (24.5854, 73.7125)"

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    StyledRect {
                                        Layout.fillWidth: true
                                        implicitHeight: 36
                                        variant: "internal"
                                        radius: 10

                                        TextField {
                                            id: citySearchField
                                            anchors.fill: parent
                                            leftPadding: 10
                                            rightPadding: 10
                                            text: win.configStore ? win.configStore.weatherLocation : "Udaipur"
                                            placeholderText: "Search city (e.g. Udaipur, Mumbai, Tokyo)…"
                                            placeholderTextColor: Tokens.overlay0
                                            color: Tokens.text
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeSm
                                            background: Item {}
                                            onAccepted: win.searchCity(citySearchField.text)
                                            Connections {
                                                target: win.configStore
                                                function onWeatherLocationChanged() {
                                                    if (!citySearchField.activeFocus && win.configStore) {
                                                        citySearchField.text = win.configStore.weatherLocation;
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: findCityMouse.containsMouse
                                        implicitWidth: findCityTxt.implicitWidth + 20
                                        implicitHeight: 36
                                        radius: 10

                                        Text {
                                            id: findCityTxt
                                            anchors.centerIn: parent
                                            text: win.citySearching ? "Searching…" : "Find City"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentText
                                        }

                                        MouseArea {
                                            id: findCityMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.searchCity(citySearchField.text)
                                        }
                                    }
                                }

                                Flow {
                                    visible: win.citySearchResults.length > 0
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Repeater {
                                        model: win.citySearchResults

                                        delegate: StyledRect {
                                            id: cityChip
                                            required property var modelData
                                            variant: "pill"
                                            hovered: cityChipMouse.containsMouse
                                            implicitWidth: cityChipTxt.implicitWidth + 18
                                            implicitHeight: 28
                                            radius: 9

                                            Text {
                                                id: cityChipTxt
                                                anchors.centerIn: parent
                                                text: cityChip.modelData.name
                                                      + (cityChip.modelData.admin !== "" ? (", " + cityChip.modelData.admin) : "")
                                                      + (cityChip.modelData.country !== "" ? (" · " + cityChip.modelData.country) : "")
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 11
                                                color: Tokens.text
                                            }

                                            MouseArea {
                                                id: cityChipMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.setWeatherLocation(
                                                            cityChip.modelData.name,
                                                            Number(cityChip.modelData.lat),
                                                            Number(cityChip.modelData.lon)
                                                        );
                                                        citySearchField.text = cityChip.modelData.name;
                                                        win.citySearchResults = [];
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("background", "background desktop icons stacks size widgets edit layout clock position wallpaper brush media weather scratchpad rings")
                                title: "Desktop & Widgets"
                                subtitle: "Configure interactive desktop icons, stacks, and relocatable Liquid Glass widgets"

                                SettingsToggleRow {
                                    label: "Show Desktop Icons"
                                    description: "Display files, folders, stacks, and .desktop/.exe shortcuts on desktop"
                                    checked: win.configStore ? win.configStore.showDesktopIcons : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showDesktopIcons = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Desktop Icon Size"
                                    description: "Scale desktop icons from compact 36 px tiles to 96 px thumbnails"
                                    from: 36
                                    to: 96
                                    stepSize: 4
                                    suffix: " px"
                                    value: win.configStore ? win.configStore.desktopIconSize : 56
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.desktopIconSize = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Use Category Stacks"
                                    description: "Group desktop files into collapsible Images, Docs, Apps, and Archives stacks"
                                    checked: win.configStore ? win.configStore.desktopUseStacks : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.desktopUseStacks = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Show Item Info"
                                    description: "Display file size or folder item count beneath desktop labels"
                                    checked: win.configStore ? win.configStore.desktopShowItemInfo : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.desktopShowItemInfo = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Show Desktop Widgets"
                                    description: "Master toggle for relocatable frosted-glass desktop widgets (0 MB when off)"
                                    checked: win.configStore ? win.configStore.showDesktopWidgets : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.showDesktopWidgets = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: editWidgetsMouse.containsMouse ? Qt.rgba(0.231, 0.510, 0.965, 0.24) : Qt.rgba(0.231, 0.510, 0.965, 0.14)
                                        border.color: Qt.rgba(0.231, 0.510, 0.965, 0.34)
                                        border.width: 1

                                        Behavior on color {
                                            enabled: !(Tokens.reducedMotion || (win.configStore ? win.configStore.potatoMode : false))
                                            ColorAnimation { duration: 130 }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Edit Widgets (Super + Shift + E)"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentBlue
                                        }

                                        MouseArea {
                                            id: editWidgetsMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (win.configStore && !win.configStore.showDesktopWidgets) {
                                                    win.configStore.showDesktopWidgets = true;
                                                    win.configStore.saveConfig();
                                                }
                                                if (win.configStore) {
                                                    win.configStore.widgetEditMode = !win.configStore.widgetEditMode;
                                                }
                                                Quickshell.execDetached([
                                                    "quickshell", "ipc", "-p", win.shellQmlPath,
                                                    "call", "shell", "toggleWidgetEditMode"
                                                ]);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: 132
                                        implicitHeight: 34
                                        radius: 10
                                        color: resetDesktopMouse.containsMouse ? Tokens.hover : Tokens.hover
                                        border.color: Tokens.border
                                        border.width: 1

                                        Behavior on color {
                                            enabled: !(Tokens.reducedMotion || (win.configStore ? win.configStore.potatoMode : false))
                                            ColorAnimation { duration: 130 }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reset Layout"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: resetDesktopMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (win.configStore) {
                                                    win.configStore.resetWidgetLayout();
                                                    win.configStore.resetDesktopLayout();
                                                }
                                                Quickshell.execDetached([
                                                    "quickshell", "ipc", "-p", win.shellQmlPath,
                                                    "call", "shell", "resetDesktopLayouts"
                                                ]);
                                            }
                                        }
                                    }
                                }

                                Repeater {
                                    model: [
                                        { key: "clock", label: "Editorial Clock", desc: "Translucent date & clock card", enabledKey: "widgetClockEnabled", sizeKey: "widgetClockSize" },
                                        { key: "media", label: "Brush Media Card", desc: "Music player with album & particle effects", enabledKey: "widgetMediaEnabled", sizeKey: "widgetMediaSize" },
                                        { key: "weather", label: "Weather", desc: "Current temperature, hi/low, wind & humidity", enabledKey: "widgetWeatherEnabled", sizeKey: "widgetWeatherSize" },
                                        { key: "scratchpad", label: "Scratchpad", desc: "Focus notes synced with scratchpad.md", enabledKey: "widgetScratchpadEnabled", sizeKey: "widgetScratchpadSize" },
                                        { key: "rings", label: "System Monitor", desc: "CPU, RAM, and RTX GPU telemetry gauges", enabledKey: "widgetRingsEnabled", sizeKey: "widgetRingsSize" }
                                    ]

                                    delegate: ColumnLayout {
                                        id: widgetPrefItem
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 4

                                        readonly property bool widgetEnabled: win.configStore ? Boolean(win.configStore[modelData.enabledKey]) : true
                                        readonly property string sizePreset: win.configStore ? String(win.configStore[modelData.sizeKey] || "medium") : "medium"

                                        SettingsToggleRow {
                                            label: widgetPrefItem.modelData.label
                                            description: widgetPrefItem.modelData.desc
                                            checked: widgetPrefItem.widgetEnabled
                                            onToggled: function(val) {
                                                if (win.configStore) {
                                                    win.configStore.setWidgetEnabled(widgetPrefItem.modelData.key, val);
                                                }
                                            }
                                        }

                                        SettingsSegmentedRow {
                                            visible: widgetPrefItem.widgetEnabled
                                            label: widgetPrefItem.modelData.label + " Size"
                                            currentValue: widgetPrefItem.sizePreset
                                            options: [
                                                { value: "compact", label: "Compact" },
                                                { value: "medium", label: "Medium" },
                                                { value: "expanded", label: "Expanded" }
                                            ]
                                            onSelected: function(v) {
                                                if (win.configStore) {
                                                    win.configStore.setWidgetSizePreset(widgetPrefItem.modelData.key, v);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Appearance theme controls
                            SettingsCard {
                                visible: win.matchesSearch("personalisation", "appearance theme light dark automatic system accent color preset custom hex picker wallpaper synchronization gtk qt hyprland border import export save reset", "theming")
                                title: "Appearance"
                                subtitle: "Set Sidr’s color scheme, accent, and saved theme presets. Changes apply live."

                                SettingsSegmentedRow {
                                    label: "Appearance Mode"
                                    description: "Automatic follows the desktop’s system color scheme."
                                    currentValue: win.configStore ? win.configStore.appearanceMode : "auto"
                                    options: [
                                        { value: "auto", label: "Automatic" },
                                        { value: "light", label: "Light" },
                                        { value: "dark", label: "Dark" }
                                    ]
                                    onSelected: function(value) {
                                        if (!win.configStore) return;
                                        win.configStore.appearanceMode = value;
                                        win.configStore.saveConfig();
                                    }
                                }

                                Text {
                                    text: "ACCENT COLOR"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1
                                    color: Tokens.textSecondary
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: Math.max(2, Math.floor(width / 140))
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: Tokens.accentSwatches

                                        delegate: Rectangle {
                                            id: accentSwatch
                                            required property var modelData
                                            readonly property bool selected: win.configStore
                                                && win.configStore.themeAccentColor.toUpperCase() === accentSwatch.modelData.color
                                            Layout.fillWidth: true
                                            implicitHeight: 38
                                            radius: Tokens.radiusMd
                                            color: selected ? Tokens.hover : Tokens.surface
                                            border.width: selected ? 2 : 1
                                            border.color: selected ? Tokens.accent : Tokens.border

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: Tokens.spaceSm
                                                anchors.rightMargin: Tokens.spaceSm
                                                spacing: Tokens.spaceSm

                                                Rectangle {
                                                    Layout.preferredWidth: 18
                                                    Layout.preferredHeight: 18
                                                    radius: 9
                                                    color: accentSwatch.modelData.color
                                                    border.width: 1
                                                    border.color: Qt.rgba(Tokens.textPrimary.r, Tokens.textPrimary.g, Tokens.textPrimary.b, 0.18)
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: accentSwatch.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: Tokens.textPrimary
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.setThemeAccent(accentSwatch.modelData.color)
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    TextField {
                                        id: themeHexInput
                                        Layout.preferredWidth: 150
                                        text: win.configStore ? win.configStore.themeAccentColor : "#7C83FF"
                                        placeholderText: "#RRGGBB"
                                        color: Tokens.textPrimary
                                        placeholderTextColor: Tokens.textSecondary
                                        font.family: Tokens.fontMono
                                        font.pixelSize: Tokens.fontSizeSm
                                        selectByMouse: true
                                        background: Rectangle {
                                            radius: Tokens.radiusMd
                                            color: Tokens.surface
                                            border.width: 1
                                            border.color: themeHexInput.activeFocus ? Tokens.accent : Tokens.border
                                        }
                                        onAccepted: {
                                            if (win.setThemeAccent(text)) win.themeImportStatus = "Accent updated";
                                            else win.themeImportStatus = "Enter a valid #RRGGBB or #RRGGBBAA color";
                                        }
                                        Connections {
                                            target: win.configStore
                                            function onThemeAccentColorChanged() {
                                                if (!themeHexInput.activeFocus && win.configStore)
                                                    themeHexInput.text = win.configStore.themeAccentColor;
                                            }
                                        }
                                    }

                                    Button {
                                        text: "Apply HEX"
                                        onClicked: {
                                            if (win.setThemeAccent(themeHexInput.text)) win.themeImportStatus = "Accent updated";
                                            else win.themeImportStatus = "Enter a valid #RRGGBB or #RRGGBBAA color";
                                        }
                                    }

                                    Button {
                                        text: "Color Picker…"
                                        onClicked: {
                                            themeColorDialog.selectedColor = Qt.color(win.configStore ? win.configStore.themeAccentColor : Tokens.accent)
                                            themeColorDialog.open();
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: win.themeImportStatus
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: win.themeImportStatus.indexOf("valid") >= 0 || win.themeImportStatus.indexOf("Could not") >= 0
                                            ? Tokens.danger : Tokens.textSecondary
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    text: "PRESET THEMES"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1
                                    color: Tokens.textSecondary
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: Math.max(1, Math.floor(width / 190))
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: ThemePalette.presets

                                        delegate: Rectangle {
                                            id: themePresetCard
                                            required property var modelData
                                            readonly property bool selected: ThemePalette.normalizePreset(Tokens.themePreset) === themePresetCard.modelData.id
                                            Layout.fillWidth: true
                                            implicitHeight: 64
                                            radius: Tokens.radiusLg
                                            color: selected ? Tokens.hover : Tokens.surface
                                            border.width: selected ? 2 : 1
                                            border.color: selected ? Tokens.accent : Tokens.border

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: Tokens.spaceSm
                                                spacing: Tokens.spaceSm

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 2
                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: themePresetCard.modelData.name
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeSm
                                                        font.weight: themePresetCard.selected ? Font.DemiBold : Font.Medium
                                                        color: Tokens.textPrimary
                                                        elide: Text.ElideRight
                                                    }
                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: themePresetCard.modelData.id
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 9
                                                        color: Tokens.textSecondary
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Column {
                                                    spacing: 4
                                                    Rectangle { width: 30; height: 13; radius: 5; color: ThemePalette.paletteFor(themePresetCard.modelData.id, "light", themePresetCard.modelData.accent, ({})).background }
                                                    Rectangle { width: 30; height: 13; radius: 5; color: ThemePalette.paletteFor(themePresetCard.modelData.id, "dark", themePresetCard.modelData.accent, ({})).background }
                                                }

                                                Rectangle {
                                                    Layout.preferredWidth: 22
                                                    Layout.preferredHeight: 22
                                                    radius: 11
                                                    color: themePresetCard.modelData.accent
                                                    border.width: 2
                                                    border.color: themePresetCard.selected ? Tokens.accentForeground : Tokens.border
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.selectThemePreset(themePresetCard.modelData.id)
                                            }
                                        }
                                    }
                                }

                                Text {
                                    text: "LIVE PREVIEW"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1
                                    color: Tokens.textSecondary
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 88
                                    radius: Tokens.radiusLg
                                    color: Tokens.surface
                                    border.width: 1
                                    border.color: Tokens.border

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceMd
                                        spacing: Tokens.spaceMd

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 4
                                            Text {
                                                text: "Sidr appearance"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeMd
                                                font.weight: Font.DemiBold
                                                color: Tokens.textPrimary
                                            }
                                            Text {
                                                text: Tokens.themeDisplayName + " · " + Tokens.resolvedAppearance + " · " + Tokens.accent.toString()
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                color: Tokens.textSecondary
                                            }
                                        }

                                        Rectangle {
                                            implicitWidth: 92
                                            implicitHeight: 34
                                            radius: Tokens.radiusMd
                                            color: Tokens.accent
                                            Text {
                                                anchors.centerIn: parent
                                                text: "Preview"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                font.weight: Font.DemiBold
                                                color: Tokens.accentForeground
                                            }
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Sync Accent from Wallpaper"
                                    description: "Use the average color of the selected wallpaper as the accent."
                                    checked: win.configStore ? win.configStore.themeWallpaperSync : false
                                    onToggled: function(enabled) {
                                        if (!win.configStore) return;
                                        win.configStore.themeWallpaperSync = enabled;
                                        win.configStore.saveConfig();
                                        if (enabled) win.configStore.sampleWallpaperAccent();
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Sync Hyprland Border Color"
                                    description: "Apply the accent to active window borders for this session."
                                    checked: win.configStore ? win.configStore.themeSyncHyprlandBorder : false
                                    onToggled: function(enabled) {
                                        if (!win.configStore) return;
                                        win.configStore.themeSyncHyprlandBorder = enabled;
                                        win.configStore.saveConfig();
                                        win.configStore.applyThemeBorderSync();
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Sync GTK and Qt Scheme"
                                    description: "Updates GTK and an existing qt6ct palette. Sidr restores prior schemes when disabled; restart other Qt apps to load their palette."
                                    checked: win.configStore ? win.configStore.themeSyncGtkQt : false
                                    onToggled: function(enabled) {
                                        if (!win.configStore) return;
                                        win.configStore.themeSyncGtkQt = enabled;
                                        win.configStore.saveConfig();
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    TextField {
                                        Layout.fillWidth: true
                                        placeholderText: "Name this theme…"
                                        text: win.themePresetNameDraft
                                        onTextEdited: win.themePresetNameDraft = text
                                        color: Tokens.textPrimary
                                        placeholderTextColor: Tokens.textSecondary
                                        background: Rectangle { radius: Tokens.radiusMd; color: Tokens.surface; border.color: Tokens.border; border.width: 1 }
                                    }

                                    Button { text: "Save Preset"; enabled: win.themePresetNameDraft.trim() !== ""; onClicked: win.saveCurrentThemePreset() }
                                    Button { text: "Import…"; onClicked: themeImportDialog.open() }
                                    Button { text: "Export…"; onClicked: themeExportDialog.open() }
                                    Button { text: "Reset"; onClicked: win.resetAppearance() }
                                }

                                Repeater {
                                    model: win.configStore ? win.configStore.themeUserPresets : []
                                    delegate: RowLayout {
                                        id: savedThemeRow
                                        required property var modelData
                                        required property int index
                                        Layout.fillWidth: true
                                        Text {
                                            Layout.fillWidth: true
                                            text: savedThemeRow.modelData.name
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeSm
                                            color: Tokens.textPrimary
                                        }
                                        Button { text: "Apply"; onClicked: win.applySavedThemePreset(savedThemeRow.modelData) }
                                        Button {
                                            text: "Rename"
                                            onClicked: {
                                                win.themeRenameIndex = savedThemeRow.index;
                                                win.themeRenameDraft = String(savedThemeRow.modelData.name || "");
                                                themeRenameDialog.open();
                                            }
                                        }
                                        Button {
                                            text: "Remove"
                                            onClicked: {
                                                const next = Array.from(win.configStore.themeUserPresets);
                                                next.splice(savedThemeRow.index, 1);
                                                win.configStore.themeUserPresets = next;
                                                win.configStore.saveConfig();
                                            }
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Glass Opacity"
                                    description: "Surface translucency before Hyprland backdrop blur"
                                    from: 0.30
                                    to: 0.95
                                    stepSize: 0.02
                                    decimals: 2
                                    value: win.configStore ? win.configStore.glassOpacity : 0.62
                                    onValueEdited: function(value) {
                                        if (win.configStore) {
                                            win.configStore.glassOpacity = value;
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Window Corner Rounding"
                                    description: "Live Hyprland decoration rounding"
                                    from: 0
                                    to: 24
                                    stepSize: 1
                                    suffix: "px"
                                    value: win.configStore ? win.configStore.windowRounding : 13
                                    onValueEdited: function(value) {
                                        if (win.configStore) {
                                            win.configStore.windowRounding = Math.round(value);
                                            win.configStore.applyHyprDecoration();
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Compositor Blur Radius"
                                    description: "Live Hyprland decoration blur size"
                                    from: 1
                                    to: 20
                                    stepSize: 1
                                    value: win.configStore ? win.configStore.blurSize : 9
                                    onValueEdited: function(value) {
                                        if (win.configStore) {
                                            win.configStore.blurSize = Math.round(value);
                                            win.configStore.applyHyprDecoration();
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }
                            }

                            // 5B. PERSONALISATION -> LOCK SCREEN CUSTOMIZER SUB-TAB
                            SettingsCard {
                                visible: win.matchesSearch("personalisation", "personalisation lockscreen lock screen clock wallpaper slideshow video blur tint media login visualizer presets layout", "lockscreen")
                                title: "Lock Screen Customization"
                                subtitle: "Full widget layout editor, clock presets, media & login styles, visualizer, and video/slideshow wallpapers"

                                LockscreenPanel {
                                    id: lockscreenCustomPanel
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(540, lockscreenCustomPanel.embeddedContentHeight)
                                    embeddedInParentScroll: true
                                    draftStore: win
                                    maxContentWidth: 720
                                }
                            }

                            // 6. INTERFACE TAB
                            SettingsCard {
                                visible: win.matchesSearch("interface", "interface traffic lights macos close minimize maximize dock auto-hide dodge icon size notifications timeout sound chime osd volume pipewire wifi network")
                                title: "Window Controls, Dock & Feedback"
                                subtitle: "Traffic-light chrome, dock geometry, and OSD timeouts"

                                SettingsToggleRow {
                                    label: "Floating Window Traffic-Light Controls"
                                    description: "Show macOS close / minimize / maximize pill on active floating windows"
                                    checked: win.configStore ? win.configStore.trafficLightsOverlayEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.trafficLightsOverlayEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Enable Bottom Dock"
                                    description: "Show floating application & window switcher dock"
                                    checked: win.configStore ? win.configStore.dockEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.dockEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Smart Window Dodge"
                                    description: "Auto-hide dock only when active workspace windows overlap it"
                                    checked: win.configStore ? win.configStore.dockDodgeWindows : true
                                    onToggled: function(val) {
                                        if (win.configStore) win.configStore.setDockAutoHide(val);
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Dock Icon Size"
                                    from: 24
                                    to: 48
                                    stepSize: 2
                                    suffix: "px"
                                    value: win.configStore ? win.configStore.dockIconSize : 32
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.dockIconSize = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Notification Toast Timeout"
                                    from: 1500
                                    to: 15000
                                    stepSize: 500
                                    suffix: "ms"
                                    value: win.configStore ? win.configStore.notificationTimeoutMs : 5500
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.notificationTimeoutMs = Math.round(v);
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Notification Sound"
                                    description: "Play a PipeWire notification chime when incoming alerts arrive (paused during DND)"
                                    checked: win.configStore ? win.configStore.notificationSoundEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.notificationSoundEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Volume OSD"
                                    description: "Show floating PipeWire volume toast on volume or mute change"
                                    checked: win.configStore ? win.configStore.osdEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.osdEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    radius: 10
                                    color: wifiQuickMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 6
                                        MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "wifi"; size: 14; color: Tokens.text }
                                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Manage Wi-Fi..."; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                    }

                                    MouseArea {
                                        id: wifiQuickMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: win.wifiRequested()
                                    }
                                }
                            }

                            // 6B. SCOUT & SEARCH TAB
                            SettingsCard {
                                visible: win.matchesSearch("spotlight", "scout spotlight search launcher apps files actions settings bookmarks web suggestions excluded folders clipboard history")
                                title: "Scout & Search"
                                subtitle: "Control result categories, privacy exclusions, and Wayland clipboard indexing"

                                SettingsToggleRow {
                                    label: "Apps & Web Apps"
                                    description: "Include frequency-ranked desktop applications in unified Scout search"
                                    checked: win.configStore ? win.configStore.spotlightAppsEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightAppsEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Local Files & Content Search"
                                    description: "Search files, /pdf /img filters, and text via rg/fd/baloo/tracker3"
                                    checked: win.configStore ? win.configStore.spotlightFilesEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightFilesEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Quick Actions Library"
                                    description: "Include lock, color picker, screenshot, OCR & clipboard transforms"
                                    checked: win.configStore ? win.configStore.spotlightActionsEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightActionsEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Settings Pages"
                                    description: "Jump straight to Sidr Settings categories from Scout"
                                    checked: win.configStore ? win.configStore.spotlightSettingsEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightSettingsEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Browser Bookmarks"
                                    description: "Surface local Chromium/Firefox/Zen bookmarks when searching"
                                    checked: win.configStore ? win.configStore.spotlightBookmarksEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightBookmarksEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Web Search Suggestions"
                                    description: "Offer direct URL launch & web search fallback rows"
                                    checked: win.configStore ? win.configStore.spotlightWebEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightWebEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Clipboard History & Searchable Store"
                                    description: "Show clipboard items in Scout (Ctrl+4) and record copies while skipping passwords"
                                    checked: win.configStore ? win.configStore.clipboardHistoryEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.spotlightClipboardEnabled = val;
                                            win.configStore.clipboardHistoryEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                        if (val) {
                                            Quickshell.execDetached(["sh", "-c", "\"$HOME/.config/hypr/scripts/sidr-clip-watch.sh\""]);
                                        }
                                    }
                                }

                                // Excluded Directories Manager
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: "Excluded Folders"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: Font.Medium
                                        color: Tokens.text
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Repeater {
                                            model: win.configStore ? win.configStore.spotlightExcludedDirs : [".git", "node_modules", ".cache", ".ssh"]

                                            delegate: Rectangle {
                                                id: exChip
                                                required property string modelData
                                                implicitHeight: 24
                                                implicitWidth: exChipRow.implicitWidth + 14
                                                radius: 8
                                                color: Tokens.glassRecessed
                                                border.color: Tokens.borderSubtle
                                                border.width: 1

                                                Row {
                                                    id: exChipRow
                                                    anchors.centerIn: parent
                                                    spacing: 6

                                                    Text {
                                                        text: exChip.modelData
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 11
                                                        color: Tokens.text
                                                    }

                                                    Text {
                                                        text: "×"
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 12
                                                        color: Tokens.red

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                if (!win.configStore) return;
                                                                const cur = (win.configStore.spotlightExcludedDirs || []).slice();
                                                                const next = cur.filter(function(item) { return item !== exChip.modelData; });
                                                                win.configStore.setSpotlightExcludedDirs(next);
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Tokens.spaceXs

                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: 32
                                            radius: 8
                                            color: Tokens.base
                                            border.color: Tokens.borderSubtle
                                            border.width: 1

                                            TextInput {
                                                id: excludeDirInput
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 10
                                                verticalAlignment: Text.AlignVCenter
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 11
                                                color: Tokens.text
                                                clip: true

                                                Text {
                                                    anchors.fill: parent
                                                    verticalAlignment: Text.AlignVCenter
                                                    visible: excludeDirInput.text === ""
                                                    text: "Add folder name (e.g. dist, target, .venv)"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    color: Tokens.overlay0
                                                }

                                                Keys.onReturnPressed: excludeAddBtn.triggerAdd()
                                                Keys.onEnterPressed: excludeAddBtn.triggerAdd()
                                            }
                                        }

                                        Rectangle {
                                            id: excludeAddBtn
                                            implicitHeight: 32
                                            implicitWidth: 64
                                            radius: 8
                                            color: addExMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                            function triggerAdd() {
                                                if (!win.configStore) return;
                                                const v = excludeDirInput.text.trim();
                                                if (v === "") return;
                                                const cur = (win.configStore.spotlightExcludedDirs || []).slice();
                                                if (cur.indexOf(v) === -1) cur.push(v);
                                                win.configStore.setSpotlightExcludedDirs(cur);
                                                excludeDirInput.text = "";
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "Add"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 11
                                                font.weight: Font.Medium
                                                color: Tokens.text
                                            }

                                            MouseArea {
                                                id: addExMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: excludeAddBtn.triggerAdd()
                                            }
                                        }

                                        Rectangle {
                                            implicitHeight: 32
                                            implicitWidth: 96
                                            radius: 8
                                            color: resetExMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                            Text {
                                                anchors.centerIn: parent
                                                text: "Reset Defaults"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 11
                                                color: Tokens.subtext1
                                            }

                                            MouseArea {
                                                id: resetExMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore)
                                                        win.configStore.setSpotlightExcludedDirs([".git", "node_modules", ".cache", ".ssh"]);
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    radius: 10
                                    color: spotClipClearMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 6
                                        MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "clipboard"; size: 14; color: Tokens.text }
                                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Clear Scout & Wayland Clipboard History"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                    }

                                    MouseArea {
                                        id: spotClipClearMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Quickshell.execDetached(["sh", "-c", "python3 \"$HOME/.config/hypr/scripts/sidr-clipboard.py\" --clear; cliphist wipe && wl-copy -c && rm -rf \"$HOME/.cache/ai-native-shell/clip-videos\" \"$HOME/.cache/ai-native-shell/clip-thumbs\""])
                                    }
                                }
                            }

                            // 6b. KEYBOARD SHORTCUTS TAB
                            ShortcutsTab {
                                id: shortcutsTab
                                Layout.fillWidth: true
                                visible: win.matchesSearch("shortcuts", "shortcuts keybinds hotkeys keys keyboard rebind edit delete add super shortcut")
                                         || (win.searching && shortcutsTab.filteredShortcuts.length > 0)
                                externalSearchQuery: win.searchQuery
                                onVisibleChanged: {
                                    if (visible && !win.searching && shortcutsTab.shortcuts.length === 0) {
                                        shortcutsTab.loadShortcuts();
                                    }
                                }
                                onAddRequested: {
                                    shortcutEditorModal.existingShortcuts = shortcutsTab.shortcuts;
                                    shortcutEditorModal.openForAdd();
                                }
                                onEditRequested: function(shortcut) {
                                    shortcutEditorModal.existingShortcuts = shortcutsTab.shortcuts;
                                    shortcutEditorModal.openForEdit(shortcut);
                                }
                                onMutationCompleted: function(ok, errMsg) {
                                    if (shortcutEditorModal.open) {
                                        if (ok) {
                                            shortcutEditorModal.open = false;
                                        } else {
                                            shortcutEditorModal.errorText = errMsg || "Failed to update shortcut";
                                        }
                                    }
                                }
                            }

                            // 6c. CONTROLLERS & GAMEPAD AUTO-SYNC TAB
                            ControllersTab {
                                id: controllersTab
                                Layout.fillWidth: true
                                visible: win.matchesSearch("controllers", "controller controllers gamepad joystick xbox ps5 ps4 dualsense switch nintendo cheap generic auto sync keys remap deadzone trigger competitive esports gta minecraft")
                                tabVisible: win.open && visible
                            }

                            // 6d. TOUCHPAD & WINDOWS GESTURES TAB
                            GesturesTab {
                                id: gesturesTab
                                Layout.fillWidth: true
                                visible: win.matchesSearch("gestures", "touchpad trackpad gestures windows precision swipe 3-finger 4-finger tap pinch natural scroll sensitivity overview show desktop switch apps virtual desktop")
                                tabVisible: win.open && visible
                            }

                            // 6e. FINGERPRINT & BIOMETRICS TAB
                            FingerprintTab {
                                id: fingerprintTab
                                Layout.fillWidth: true
                                visible: win.matchesSearch("fingerprint", "fingerprint biometrics touch id sensor fprintd enroll verify pam lockscreen sddm sudo")
                                tabVisible: win.open && visible
                            }

                            // 7. SERVICES & AI TAB
                            SettingsCard {
                                visible: win.matchesSearch("ai", "services ai robot assistant mochi companion floating notch dock pill voice sfx live mode stt tts whisper piper computer use ocr screenshot input omniroute ollama llamacpp gemini anthropic openai openrouter provider model failover hooks strictness approval local-only privacy")
                                title: "AI Robot, Voice & Companion"
                                subtitle: "Zero-idle-RAM Pydantic AI V2 Dock Pill, voice, companion, routing & 4-tier approvals"

                                SettingsToggleRow {
                                    label: "Right-Dock AI Robot Pill"
                                    description: "Show Liquid Glass AI Robot Pill symmetrically to the right of the center Dock"
                                    iconName: "robot"
                                    checked: win.configStore ? win.configStore.aiDockPillEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiDockPillEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Floating Desktop Mochi Companion"
                                    description: "Show single floating Mochi avatar with click-through desktop mask & Cursor Ask Bar"
                                    iconName: "robot"
                                    checked: win.configStore ? win.configStore.aiCompanionFloating : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiCompanionFloating = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Mochi Companion Size"
                                    description: "Scale of the single Mochi mascot on the floating stage"
                                    options: [
                                        { label: "Default", value: "default" },
                                        { label: "Compact", value: "compact" },
                                        { label: "Cursor", value: "cursor" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.aiCompanionSize : "default"
                                    onSelected: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiCompanionSize = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "AI Island Presentation Style"
                                    description: "Choose Dock Pill bottom card or top-notch drop/spread alignment"
                                    options: [
                                        { label: "Dock Pill", value: "dock_pill" },
                                        { label: "Top Drop", value: "top_drop" },
                                        { label: "Top Spread", value: "top_spread" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.aiNotchStyle : "dock_pill"
                                    onSelected: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiNotchStyle = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Lite Mode (12k Context Budget)"
                                    description: "Cap assembled prompt context to 12,000 tokens for faster lightweight responses"
                                    iconName: "zap"
                                    checked: win.configStore ? win.configStore.aiLiteMode : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiLiteMode = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Voice Chime SFX"
                                    description: "Enable procedural WAV voice chimes cleanly on listen/done states"
                                    iconName: "volume"
                                    checked: win.configStore ? win.configStore.voiceSfxEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceSfxEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Voice Live Mode"
                                    description: "Keep continuous hands-free voice session active while listening"
                                    iconName: "mic"
                                    checked: win.configStore ? win.configStore.voiceLiveMode : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceLiveMode = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Pause AI Persistent Memory"
                                    description: "Pause reading/writing Sidr SQLite memory (memory.db) & legacy Markdown cleanly"
                                    iconName: "lock"
                                    checked: win.configStore ? win.configStore.aiMemoryPaused : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiMemoryPaused = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Local-Only AI Mode"
                                    description: "Block cloud providers & cloud OmniRoute combos; keep prompts strictly local"
                                    iconName: "lock"
                                    checked: win.configStore ? win.configStore.safetyLocalOnly : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.safetyLocalOnly = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Automatic Provider Failover"
                                    description: "Automatically fail over across eligible providers on 429/timeout/5xx errors"
                                    iconName: "robot"
                                    checked: win.configStore ? win.configStore.aiFailoverEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiFailoverEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Enable Computer Use (Screen & Window)"
                                    description: "Allow Sidr to inspect Wayland/Hyprland windows, capture regions, and run local OCR"
                                    iconName: "monitor"
                                    checked: win.configStore ? win.configStore.computerUseEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.computerUseEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Allow Desktop Input Control"
                                    description: "Permit Tier-2 approval-gated pointer clicks, scrolls, and keyboard injection"
                                    iconName: "keyboard"
                                    checked: win.configStore ? win.configStore.computerUseAllowInputControl : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.computerUseAllowInputControl = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Allow Cloud Vision Upload"
                                    description: "Permit Tier-2 approved screenshots to vision-capable cloud models when Local-Only is off"
                                    iconName: "cloud"
                                    checked: win.configStore ? win.configStore.computerUseAllowCloudVision : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.computerUseAllowCloudVision = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Retain Screenshot History"
                                    description: "Keep screenshots on disk instead of deleting ephemeral /tmp captures immediately"
                                    iconName: "save"
                                    checked: win.configStore ? win.configStore.computerUseRetainScreenshots : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.computerUseRetainScreenshots = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Enable Voice Pipeline"
                                    description: "On-demand PipeWire capture, CPU VAD, local STT/TTS & push-to-talk (0 idle RAM)"
                                    iconName: "microphone"
                                    checked: win.configStore ? win.configStore.voiceEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Mute Microphone (Privacy Lock)"
                                    description: "Block all microphone capture across CLI and Dock push-to-talk"
                                    iconName: "lock"
                                    checked: win.configStore ? win.configStore.voiceMuted : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceMuted = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Allow Cloud Voice STT/TTS"
                                    description: "Permit hosted STT/TTS backends when Local-Only Mode is disabled"
                                    iconName: "cloud"
                                    checked: win.configStore ? win.configStore.voiceAllowCloudVoice : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceAllowCloudVoice = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Wake-Word Detection"
                                    description: "Require 'Sidr' / 'Hey Sidr' wake phrase before routing voice transcripts"
                                    iconName: "robot"
                                    checked: win.configStore ? win.configStore.voiceWakeWordEnabled : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.voiceWakeWordEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "STT Backend"
                                    description: "Local speech-to-text runtime priority"
                                    options: [
                                        { value: "auto",           label: "Auto" },
                                        { value: "whisper.cpp",    label: "whisper.cpp" },
                                        { value: "faster-whisper", label: "faster-whisper" },
                                        { value: "vosk",           label: "Vosk" },
                                        { value: "cloud",          label: "Cloud" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.voiceSttBackend : "auto"
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.voiceSttBackend = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "TTS Backend"
                                    description: "Local text-to-speech synthesizer with immediate barge-in stop"
                                    options: [
                                        { value: "auto",      label: "Auto" },
                                        { value: "piper",     label: "Piper" },
                                        { value: "espeak-ng", label: "eSpeak-NG" },
                                        { value: "spd-say",   label: "SpeechD" },
                                        { value: "cloud",     label: "Cloud" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.voiceTtsBackend : "auto"
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.voiceTtsBackend = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "TTS Speech Speed"
                                    description: "Playback rate multiplier for voice responses"
                                    from: 50
                                    to: 250
                                    stepSize: 10
                                    suffix: "%"
                                    value: win.configStore ? Math.round(win.configStore.voiceTtsSpeed * 100) : 100
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.voiceTtsSpeed = Math.round(v) / 100.0;
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            text: "Provider Priority Order (click chip to promote)"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.subtext1
                                            Layout.fillWidth: true
                                        }
                                        Rectangle {
                                            implicitHeight: 22
                                            implicitWidth: resetPriLbl.implicitWidth + 14
                                            radius: 7
                                            color: resetPriMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                            Text {
                                                id: resetPriLbl
                                                anchors.centerIn: parent
                                                text: "Reset Order"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 10
                                                color: Tokens.subtext0
                                            }
                                            MouseArea {
                                                id: resetPriMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.aiProviderPriority = win.configStore.defaultAiProviderPriority.slice();
                                                        win.configStore.saveConfig();
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Repeater {
                                            model: win.configStore ? win.configStore.aiProviderPriority : []
                                            delegate: Rectangle {
                                                id: priChip
                                                required property string modelData
                                                required property int index
                                                implicitHeight: 24
                                                implicitWidth: priTxt.implicitWidth + 16
                                                radius: 8
                                                color: priChipMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                                border.color: priChip.index === 0 ? Tokens.accentMauve : Tokens.borderSubtle
                                                border.width: 1

                                                Text {
                                                    id: priTxt
                                                    anchors.centerIn: parent
                                                    text: (priChip.index + 1) + ". " + priChip.modelData
                                                    font.family: Tokens.fontMono
                                                    font.pixelSize: 10
                                                    color: priChip.index === 0 ? Tokens.accentMauve : Tokens.text
                                                }

                                                MouseArea {
                                                    id: priChipMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (win.configStore && priChip.index > 0) {
                                                            const next = win.configStore.aiProviderPriority.slice();
                                                            const tmp = next[priChip.index - 1];
                                                            next[priChip.index - 1] = next[priChip.index];
                                                            next[priChip.index] = tmp;
                                                            win.configStore.aiProviderPriority = next;
                                                            win.configStore.saveConfig();
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Default AI Provider"
                                    description: "Auto probes OmniRoute (port 20128) -> Ollama -> secrets.env keys -> Offline Diagnostics"
                                    options: [
                                        { value: "auto",       label: "Auto" },
                                        { value: "omniroute",  label: "OmniRoute" },
                                        { value: "ollama",     label: "Ollama" },
                                        { value: "llamacpp",   label: "llama.cpp" },
                                        { value: "gemini",     label: "Gemini" },
                                        { value: "anthropic",  label: "Claude" },
                                        { value: "openai",     label: "OpenAI" },
                                        { value: "openrouter", label: "OpenRouter" },
                                        { value: "offline",    label: "Offline" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.aiProvider : "auto"
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.aiProvider = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Text {
                                        text: "Model Override"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: Font.Medium
                                        color: Tokens.text
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 8
                                        color: Tokens.base
                                        border.color: Tokens.borderSubtle
                                        border.width: 1

                                        TextInput {
                                            id: aiModelInput
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            verticalAlignment: Text.AlignVCenter
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            color: Tokens.text
                                            text: win.configStore ? win.configStore.aiModel : ""
                                            clip: true
                                            function commitModel() {
                                                if (win.configStore) {
                                                    win.configStore.aiModel = aiModelInput.text.trim();
                                                    win.configStore.saveConfig();
                                                }
                                            }
                                            onEditingFinished: commitModel()
                                            Keys.onReturnPressed: commitModel()
                                            Keys.onEnterPressed: commitModel()
                                            Connections {
                                                target: win.configStore
                                                function onAiModelChanged() {
                                                    if (!aiModelInput.activeFocus && win.configStore) {
                                                        aiModelInput.text = win.configStore.aiModel;
                                                    }
                                                }
                                            }

                                            Text {
                                                anchors.fill: parent
                                                verticalAlignment: Text.AlignVCenter
                                                visible: aiModelInput.text === ""
                                                text: "Optional model id (e.g. qwen2.5:7b, gemini-2.5-flash)"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 11
                                                color: Tokens.overlay0
                                            }
                                        }
                                    }
                                }

                                SettingsSegmentedRow {
                                    label: "Safety Approval Strictness"
                                    description: "Balanced pauses on Tier 2 file/shell mutations; Strict pauses on Tier 1+ actions"
                                    options: [
                                        { value: "balanced", label: "Balanced (Tier 2+)" },
                                        { value: "strict",   label: "Strict (Tier 1+)" }
                                    ]
                                    currentValue: win.configStore ? win.configStore.aiApprovalStrictness : "balanced"
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.aiApprovalStrictness = v;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: tierCol.implicitHeight + Tokens.spaceMd
                                    radius: 10
                                    color: Tokens.glassRecessed

                                    ColumnLayout {
                                        id: tierCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        spacing: 3

                                        Text {
                                            text: "4-Tier Policy: Tier 0 Read · Tier 1 Reversible · Tier 2 Deferred Approval + Snapshot · Tier 3 Blocked"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                            wrapMode: Text.WordWrap
                                            Layout.fillWidth: true
                                        }
                                        Text {
                                            text: "Audit trail: ~/.local/share/sidr/audit.jsonl · Cloud keys: ~/.config/sidr/secrets.env"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: Tokens.subtext0
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: hooksInstallMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "robot"; size: 14; color: Tokens.accentBlue }
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Install CLI Agent Hooks"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: hooksInstallMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "sh", "-c",
                                                "\"$1\" hooks install >/dev/null && notify-send \"Sidr AI\" \"Installed Claude Code, Gemini CLI, OpenCode & Shell hooks\"",
                                                "sidr-hooks",
                                                win.sidrScriptPath
                                            ])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: schedMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "timer"; size: 14; color: Tokens.accentMauve }
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Enable Morning Briefing (0-RAM)"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: schedMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (win.configStore) {
                                                    win.configStore.automationSystemdUserTimer = true;
                                                    win.configStore.scheduleSave();
                                                }
                                                win.setupMorningBriefing();
                                            }
                                        }
                                    }
                                }

                                // OmniRoute Local AI Gateway Manager (Install / Start / Dashboard)
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: omniCol.implicitHeight + Tokens.spaceMd * 2
                                    radius: 12
                                    color: Tokens.hover
                                    border.color: win.omnirouteRunning ? Qt.rgba(0.204, 0.831, 0.600, 0.35) : Tokens.border
                                    border.width: 1

                                    ColumnLayout {
                                        id: omniCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceMd
                                        spacing: Tokens.spaceXs + 2

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredWidth: 8
                                                Layout.preferredHeight: 8
                                                radius: 4
                                                color: win.omnirouteRunning ? Tokens.success : (win.omnirouteInstalled ? Tokens.warning : Tokens.textSecondary)
                                            }

                                            Text {
                                                text: "OmniRoute Gateway (localhost:20128)"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                font.weight: Font.DemiBold
                                                color: Tokens.textPrimary
                                                Layout.fillWidth: true
                                            }

                                            Text {
                                                text: win.omnirouteBusy
                                                      ? "Working…"
                                                      : (win.omnirouteRunning
                                                         ? ("Running" + (win.omnirouteVersion ? (" · v" + win.omnirouteVersion) : ""))
                                                         : (win.omnirouteInstalled
                                                            ? ("Installed" + (win.omnirouteVersion ? (" · v" + win.omnirouteVersion) : "") + " (Stopped)")
                                                            : "Not Installed"))
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 10
                                                color: win.omnirouteRunning ? Tokens.success : Tokens.textSecondary
                                            }
                                        }

                                        Text {
                                            text: "Unified multi-provider OpenAI gateway & dashboard at http://127.0.0.1:20128/v1"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: Tokens.textSecondary
                                            Layout.fillWidth: true
                                            wrapMode: Text.WordWrap
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredHeight: 28
                                                Layout.preferredWidth: omniInstLbl.implicitWidth + 20
                                                radius: 14
                                                color: win.omnirouteInstalled
                                                       ? (omniInstMouse.containsMouse ? Tokens.hover : Tokens.hover)
                                                       : (omniInstMouse.containsMouse ? Tokens.textPrimary : Tokens.textPrimary)

                                                Text {
                                                    id: omniInstLbl
                                                    anchors.centerIn: parent
                                                    text: win.omnirouteInstalled ? "Re-Setup / Update" : "Install & Set Up OmniRoute"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.DemiBold
                                                    color: win.omnirouteInstalled ? Tokens.textPrimary : Tokens.background
                                                }

                                                MouseArea {
                                                    id: omniInstMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.runOmnirouteAction("install")
                                                }
                                            }

                                            Rectangle {
                                                visible: win.omnirouteInstalled
                                                Layout.preferredHeight: 28
                                                Layout.preferredWidth: omniSvcLbl.implicitWidth + 20
                                                radius: 14
                                                color: win.omnirouteRunning
                                                       ? (omniSvcMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.25) : Qt.rgba(0.957, 0.314, 0.369, 0.15))
                                                       : (omniSvcMouse.containsMouse ? Tokens.textPrimary : Tokens.textPrimary)

                                                Text {
                                                    id: omniSvcLbl
                                                    anchors.centerIn: parent
                                                    text: win.omnirouteRunning ? "Stop Service" : "Start Service"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.DemiBold
                                                    color: win.omnirouteRunning ? Tokens.danger : Tokens.background
                                                }

                                                MouseArea {
                                                    id: omniSvcMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.runOmnirouteAction(win.omnirouteRunning ? "stop" : "start")
                                                }
                                            }

                                            Rectangle {
                                                visible: win.omnirouteRunning
                                                Layout.preferredHeight: 28
                                                Layout.preferredWidth: omniDashLbl.implicitWidth + 18
                                                radius: 14
                                                color: omniDashMouse.containsMouse ? Tokens.hover : Tokens.hover

                                                Text {
                                                    id: omniDashLbl
                                                    anchors.centerIn: parent
                                                    text: "Open Dashboard ↗"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    color: Tokens.textPrimary
                                                }

                                                MouseArea {
                                                    id: omniDashMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: Quickshell.execDetached(["xdg-open", "http://127.0.0.1:20128"])
                                                }
                                            }

                                            Item { Layout.fillWidth: true }
                                        }
                                    }
                                }

                                // Provider API Keys & Local Endpoints (~/.config/sidr/secrets.env, chmod 600)
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: secretsCol.implicitHeight + Tokens.spaceMd * 2
                                    radius: 12
                                    color: Tokens.glassRecessed

                                    ColumnLayout {
                                        id: secretsCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceMd
                                        spacing: Tokens.spaceSm

                                        RowLayout {
                                            Layout.fillWidth: true

                                            Text {
                                                text: "API Keys & Local Endpoints (~/.config/sidr/secrets.env)"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                font.weight: Font.DemiBold
                                                color: Tokens.text
                                                Layout.fillWidth: true
                                            }

                                            Rectangle {
                                                implicitHeight: 24
                                                implicitWidth: showKeyLbl.implicitWidth + 16
                                                radius: 8
                                                color: showKeyMouse.containsMouse ? Tokens.pillHover : Tokens.base

                                                Text {
                                                    id: showKeyLbl
                                                    anchors.centerIn: parent
                                                    text: win.showAiSecrets ? "Hide Keys" : "Show Keys"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: Tokens.subtext1
                                                }

                                                MouseArea {
                                                    id: showKeyMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.showAiSecrets = !win.showAiSecrets
                                                }
                                            }
                                        }

                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 2
                                            rowSpacing: 6
                                            columnSpacing: 10

                                            Repeater {
                                                model: [
                                                    { key: "gemini",        label: "Gemini API Key",       secret: true,  ph: "AIza..." },
                                                    { key: "anthropic",     label: "Anthropic API Key",    secret: true,  ph: "sk-ant-..." },
                                                    { key: "openai",        label: "OpenAI API Key",       secret: true,  ph: "sk-..." },
                                                    { key: "openrouter",    label: "OpenRouter API Key",   secret: true,  ph: "sk-or-..." },
                                                    { key: "omniroute_url", label: "OmniRoute Base URL",   secret: false, ph: "http://127.0.0.1:20128/v1" },
                                                    { key: "omniroute_key", label: "OmniRoute API Key",    secret: true,  ph: "auto or token" },
                                                    { key: "ollama",        label: "Ollama Host URL",      secret: false, ph: "http://127.0.0.1:11434" },
                                                    { key: "llamacpp",      label: "llama.cpp Server URL", secret: false, ph: "http://127.0.0.1:8080/v1" }
                                                ]

                                                delegate: ColumnLayout {
                                                    id: secretFieldItem
                                                    required property var modelData
                                                    Layout.fillWidth: true
                                                    spacing: 3

                                                    Text {
                                                        text: secretFieldItem.modelData.label
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 11
                                                        color: Tokens.subtext0
                                                    }

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: secretInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: secretInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: Text.AlignVCenter
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            clip: true
                                                            echoMode: (secretFieldItem.modelData.secret && !win.showAiSecrets)
                                                                      ? TextInput.Password
                                                                      : TextInput.Normal

                                                            function syncFromLoad() {
                                                                const k = secretFieldItem.modelData.key;
                                                                if (k === "gemini") text = win.aiKeyGemini;
                                                                else if (k === "anthropic") text = win.aiKeyAnthropic;
                                                                else if (k === "openai") text = win.aiKeyOpenAI;
                                                                else if (k === "openrouter") text = win.aiKeyOpenRouter;
                                                                else if (k === "omniroute_url") text = win.aiOmnirouteUrl;
                                                                else if (k === "omniroute_key") text = win.aiKeyOmniroute;
                                                                else if (k === "ollama") text = win.aiOllamaHost;
                                                                else if (k === "llamacpp") text = win.aiLlamaCppUrl;
                                                            }

                                                            Connections {
                                                                target: win
                                                                function on_AiSecretsLoadedRevChanged() {
                                                                    secretInput.syncFromLoad();
                                                                }
                                                            }

                                                            Component.onCompleted: syncFromLoad()

                                                            onTextChanged: {
                                                                const k = secretFieldItem.modelData.key;
                                                                if (k === "gemini") win.aiKeyGemini = text;
                                                                else if (k === "anthropic") win.aiKeyAnthropic = text;
                                                                else if (k === "openai") win.aiKeyOpenAI = text;
                                                                else if (k === "openrouter") win.aiKeyOpenRouter = text;
                                                                else if (k === "omniroute_url") win.aiOmnirouteUrl = text;
                                                                else if (k === "omniroute_key") win.aiKeyOmniroute = text;
                                                                else if (k === "ollama") win.aiOllamaHost = text;
                                                                else if (k === "llamacpp") win.aiLlamaCppUrl = text;
                                                            }

                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: secretInput.text === ""
                                                                text: secretFieldItem.modelData.ph
                                                                font.family: Tokens.fontMono
                                                                font.pixelSize: 10
                                                                color: Tokens.overlay0
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: Tokens.spaceSm

                                            Rectangle {
                                                implicitHeight: 30
                                                implicitWidth: saveKeysLbl.implicitWidth + 20
                                                radius: 8
                                                color: saveKeysMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                                                Text {
                                                    id: saveKeysLbl
                                                    anchors.centerIn: parent
                                                    text: "Save Keys & Test Providers"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    font.weight: Font.DemiBold
                                                    color: Tokens.accentText
                                                }

                                                MouseArea {
                                                    id: saveKeysMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.saveAiSecretsAndProbe()
                                                }
                                            }

                                            Rectangle {
                                                implicitHeight: 30
                                                implicitWidth: clearMemLbl.implicitWidth + 16
                                                radius: 8
                                                color: clearMemMouse.containsMouse ? Tokens.pillHover : Tokens.base

                                                Text {
                                                    id: clearMemLbl
                                                    anchors.centerIn: parent
                                                    text: "Clear Memory"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: Tokens.red
                                                }

                                                MouseArea {
                                                    id: clearMemMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.clearAiMemories()
                                                }
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: win.aiProbeSummary
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 10
                                                color: Tokens.subtext1
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("ai", "ai persistent memory sqlite memory.db preference project decision profile task export import markdown")
                                title: "Persistent Memory"
                                subtitle: "Structured SQLite memory (memory.db) with conflict detection and Markdown export/import"

                                ColumnLayout {
                                    id: memPanelCol
                                    Layout.fillWidth: true
                                    spacing: 8

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        text: "Persistent Memory (memory.db)"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeSm
                                                        font.weight: Font.DemiBold
                                                        color: Tokens.text
                                                        Layout.fillWidth: true
                                                    }

                                                    Text {
                                                        text: win.aiMemoryStatus
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 10
                                                        color: Tokens.subtext0
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 28
                                                        radius: 7
                                                        color: Tokens.base
                                                        border.color: memSearchInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: memSearchInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: Text.AlignVCenter
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: Tokens.fontSizeXs
                                                            color: Tokens.text
                                                            clip: true
                                                            onTextChanged: win.aiMemoryQuery = text
                                                            Keys.onReturnPressed: win.loadAiMemories()

                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: memSearchInput.text === ""
                                                                text: "Search memories (BM25 + TF-IDF)..."
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: Tokens.fontSizeXs
                                                                color: Tokens.overlay0
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 28
                                                        implicitWidth: memSearchBtnLbl.implicitWidth + 14
                                                        radius: 7
                                                        color: memSearchBtnMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: memSearchBtnLbl
                                                            anchors.centerIn: parent
                                                            text: "Search"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: memSearchBtnMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.loadAiMemories()
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 28
                                                        implicitWidth: memExportBtnLbl.implicitWidth + 14
                                                        radius: 7
                                                        color: memExportBtnMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: memExportBtnLbl
                                                            anchors.centerIn: parent
                                                            text: "Export MD"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: memExportBtnMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.exportAiMemories()
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 28
                                                        implicitWidth: memImportBtnLbl.implicitWidth + 14
                                                        radius: 7
                                                        color: memImportBtnMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: memImportBtnLbl
                                                            anchors.centerIn: parent
                                                            text: "Import MD"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: memImportBtnMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.importAiMemories()
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 28
                                                        radius: 7
                                                        color: Tokens.base
                                                        border.color: memAddInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: memAddInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: Text.AlignVCenter
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: Tokens.fontSizeXs
                                                            color: Tokens.text
                                                            clip: true
                                                            text: win.aiNewMemoryText
                                                            onTextChanged: {
                                                                if (win.aiNewMemoryText !== text) {
                                                                    win.aiNewMemoryText = text;
                                                                }
                                                            }
                                                            Keys.onReturnPressed: win.addAiMemory()

                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: memAddInput.text === ""
                                                                text: "Add preference, profile, project, or decision note..."
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: Tokens.fontSizeXs
                                                                color: Tokens.overlay0
                                                            }
                                                        }
                                                    }

                                                    Repeater {
                                                        model: ["preference", "project", "decision", "profile", "task"]
                                                        delegate: Rectangle {
                                                            id: catChip
                                                            required property string modelData
                                                            implicitHeight: 24
                                                            implicitWidth: catChipLbl.implicitWidth + 12
                                                            radius: 6
                                                            color: win.aiNewMemoryCategory === catChip.modelData ? Tokens.accentMauve : Tokens.base
                                                            Text {
                                                                id: catChipLbl
                                                                anchors.centerIn: parent
                                                                text: catChip.modelData
                                                                font.family: Tokens.fontMono
                                                                font.pixelSize: 10
                                                                color: win.aiNewMemoryCategory === catChip.modelData ? Tokens.accentText : Tokens.subtext1
                                                            }
                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: win.aiNewMemoryCategory = catChip.modelData
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 28
                                                        implicitWidth: memAddBtnLbl.implicitWidth + 14
                                                        radius: 7
                                                        color: memAddBtnMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve
                                                        Text {
                                                            id: memAddBtnLbl
                                                            anchors.centerIn: parent
                                                            text: "Save"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            font.weight: Font.DemiBold
                                                            color: Tokens.accentText
                                                        }
                                                        MouseArea {
                                                            id: memAddBtnMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.addAiMemory()
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: win.aiMemories.length === 0
                                                    text: "No memories stored yet."
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    color: Tokens.overlay0
                                                }

                                                Repeater {
                                                    model: win.aiMemories
                                                    delegate: Rectangle {
                                                        id: memRow
                                                        required property var modelData
                                                        Layout.fillWidth: true
                                                        implicitHeight: memRowLayout.implicitHeight + 10
                                                        radius: 7
                                                        color: Tokens.base
                                                        border.color: memRow.modelData.contradicts_id ? Tokens.red : Tokens.borderSubtle
                                                        border.width: 1

                                                        RowLayout {
                                                            id: memRowLayout
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.top: parent.top
                                                            anchors.margins: 6
                                                            spacing: 6

                                                            Text {
                                                                text: "[" + String(memRow.modelData.category || "memory") + "]"
                                                                      + (memRow.modelData.project_scope ? (" (" + String(memRow.modelData.project_scope) + ")") : "")
                                                                      + (memRow.modelData.contradicts_id ? " [conflict]" : "")
                                                                font.family: Tokens.fontMono
                                                                font.pixelSize: 10
                                                                color: memRow.modelData.contradicts_id ? Tokens.red : Tokens.accentMauve
                                                            }

                                                            Text {
                                                                Layout.fillWidth: true
                                                                text: String(memRow.modelData.content || "")
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: 11
                                                                color: Tokens.text
                                                                wrapMode: Text.Wrap
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: delMemLbl.implicitWidth + 10
                                                                radius: 6
                                                                color: delMemMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                                                Text {
                                                                    id: delMemLbl
                                                                    anchors.centerIn: parent
                                                                    text: "Delete"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: Tokens.red
                                                                }
                                                                MouseArea {
                                                                    id: delMemMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.deleteAiMemory(memRow.modelData.id)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                }

                            SettingsCard {
                                visible: win.matchesSearch("ai", "ai skills mcp integrations model context protocol servers tools")
                                title: "Skills & MCP Integrations"
                                subtitle: "Declarative SKILL.md instruction packs and Model Context Protocol (MCP) tool servers"

                                ColumnLayout {
                                    id: intPanelCol
                                    Layout.fillWidth: true
                                    spacing: 8

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        text: "Skills & MCP Integrations"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeSm
                                                        font.weight: Font.DemiBold
                                                        color: Tokens.text
                                                        Layout.fillWidth: true
                                                    }

                                                    Text {
                                                        text: win.aiSkillsStatus + " · " + win.aiMcpStatus
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 10
                                                        color: Tokens.subtext0
                                                        elide: Text.ElideRight
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 24
                                                        implicitWidth: intRefreshLbl.implicitWidth + 14
                                                        radius: 6
                                                        color: intRefreshMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: intRefreshLbl
                                                            anchors.centerIn: parent
                                                            text: "Refresh"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 10
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: intRefreshMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.loadAiIntegrations()
                                                        }
                                                    }
                                                }

                                                SettingsToggleRow {
                                                    label: "Enable Declarative Skills"
                                                    description: "Skills provide progressive SKILL.md guidance without escalating SafetyBroker permissions"
                                                    iconName: "sparkles"
                                                    checked: win.configStore ? win.configStore.integrationsSkillsEnabled : true
                                                    onToggled: function(val) {
                                                        if (win.configStore) {
                                                            win.configStore.integrationsSkillsEnabled = val;
                                                            win.configStore.saveConfig();
                                                        }
                                                    }
                                                }

                                                Text {
                                                    text: "Installed & Built-in Skills (" + win.aiSkillsList.length + ")"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    color: Tokens.subtext1
                                                }

                                                Repeater {
                                                    model: win.aiSkillsList
                                                    delegate: Rectangle {
                                                        id: skillRow
                                                        required property var modelData
                                                        Layout.fillWidth: true
                                                        implicitHeight: skillRowLayout.implicitHeight + 10
                                                        radius: 7
                                                        color: Tokens.base
                                                        border.color: skillRow.modelData.valid === false ? Tokens.red : Tokens.borderSubtle
                                                        border.width: 1

                                                        RowLayout {
                                                            id: skillRowLayout
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.top: parent.top
                                                            anchors.margins: 6
                                                            spacing: 6

                                                            ColumnLayout {
                                                                Layout.fillWidth: true
                                                                spacing: 2

                                                                Text {
                                                                    text: String(skillRow.modelData.name || "skill")
                                                                          + " v" + String(skillRow.modelData.version || "1.0.0")
                                                                          + " (" + String(skillRow.modelData.source || "local") + ")"
                                                                          + (skillRow.modelData.valid === false ? " [invalid]" : "")
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 10
                                                                    color: skillRow.modelData.valid === false ? Tokens.red : Tokens.accentMauve
                                                                }

                                                                Text {
                                                                    Layout.fillWidth: true
                                                                    text: String(skillRow.modelData.description || "")
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 11
                                                                    color: Tokens.subtext0
                                                                    wrapMode: Text.Wrap
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: skillTogLbl.implicitWidth + 12
                                                                radius: 6
                                                                color: skillRow.modelData.enabled ? Tokens.accentMauve : Tokens.glassRecessed
                                                                Text {
                                                                    id: skillTogLbl
                                                                    anchors.centerIn: parent
                                                                    text: skillRow.modelData.enabled ? "Enabled" : "Disabled"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: skillRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                                                                }
                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.toggleSkillEnabled(skillRow.modelData.name, !!skillRow.modelData.enabled)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Text {
                                                    text: "Configured MCP Servers (" + win.aiMcpServersList.length + ")"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    color: Tokens.subtext1
                                                }

                                                Text {
                                                    visible: win.aiMcpServersList.length === 0
                                                    text: "No MCP servers configured (add entries in integrations.mcp_servers or ~/.config/sidr/mcp.json)."
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    color: Tokens.overlay0
                                                    wrapMode: Text.Wrap
                                                    Layout.fillWidth: true
                                                }

                                                Repeater {
                                                    model: win.aiMcpServersList
                                                    delegate: Rectangle {
                                                        id: mcpRow
                                                        required property var modelData
                                                        Layout.fillWidth: true
                                                        implicitHeight: mcpRowLayout.implicitHeight + 10
                                                        radius: 7
                                                        color: Tokens.base
                                                        border.color: mcpRow.modelData.blocked_reason ? Tokens.red : Tokens.borderSubtle
                                                        border.width: 1

                                                        RowLayout {
                                                            id: mcpRowLayout
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.top: parent.top
                                                            anchors.margins: 6
                                                            spacing: 6

                                                            ColumnLayout {
                                                                Layout.fillWidth: true
                                                                spacing: 2

                                                                Text {
                                                                    text: String(mcpRow.modelData.name || "mcp")
                                                                          + " [" + String(mcpRow.modelData.transport || "stdio")
                                                                          + " · Tier " + String(mcpRow.modelData.default_tier !== undefined ? mcpRow.modelData.default_tier : 2) + "]"
                                                                          + (mcpRow.modelData.blocked_reason ? (" · " + String(mcpRow.modelData.blocked_reason)) : "")
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 10
                                                                    color: mcpRow.modelData.blocked_reason ? Tokens.red : Tokens.accentBlue
                                                                }

                                                                Text {
                                                                    Layout.fillWidth: true
                                                                    text: mcpRow.modelData.url
                                                                          ? String(mcpRow.modelData.url)
                                                                          : (String(mcpRow.modelData.command || "") + " " + (Array.isArray(mcpRow.modelData.args) ? mcpRow.modelData.args.join(" ") : "")).trim()
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 10
                                                                    color: Tokens.subtext0
                                                                    elide: Text.ElideRight
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: mcpTestLbl.implicitWidth + 10
                                                                radius: 6
                                                                color: mcpTestMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                                                Text {
                                                                    id: mcpTestLbl
                                                                    anchors.centerIn: parent
                                                                    text: "Test"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: Tokens.text
                                                                }
                                                                MouseArea {
                                                                    id: mcpTestMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.testMcpServer(mcpRow.modelData.name)
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: mcpTogLbl.implicitWidth + 12
                                                                radius: 6
                                                                color: mcpRow.modelData.enabled ? Tokens.accentMauve : Tokens.glassRecessed
                                                                Text {
                                                                    id: mcpTogLbl
                                                                    anchors.centerIn: parent
                                                                    text: mcpRow.modelData.enabled ? "Enabled" : "Disabled"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: mcpRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                                                                }
                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.toggleMcpServerEnabled(mcpRow.modelData.name, !!mcpRow.modelData.enabled)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                }

                            SettingsCard {
                                visible: win.matchesSearch("ai", "ai research web search documents fts5 searxng duckduckgo brave excluded paths indexing")
                                title: "Web Research & Document Intelligence"
                                subtitle: "SSRF-safe web search/fetch providers and local SQLite FTS5 document indexing"

                                ColumnLayout {
                                    id: researchPanelCol
                                    Layout.fillWidth: true
                                    spacing: 8

                                                Text {
                                                    text: "Web Research & Document Intelligence"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeSm
                                                    font.weight: Font.DemiBold
                                                    color: Tokens.text
                                                }

                                                SettingsToggleRow {
                                                    label: "Enable Research & Document Index"
                                                    description: "Allow SSRF-safe web search (blocked externally when Local-Only is on) & local FTS5 indexing"
                                                    iconName: "search"
                                                    checked: win.configStore ? win.configStore.researchEnabled : true
                                                    onToggled: function(val) {
                                                        if (win.configStore) {
                                                            win.configStore.researchEnabled = val;
                                                            win.configStore.saveConfig();
                                                        }
                                                    }
                                                }

                                                SettingsSegmentedRow {
                                                    label: "Web Search Provider"
                                                    description: "Loopback SearXNG stays permitted in Local-Only mode; DuckDuckGo/Brave require Local-Only off"
                                                    options: [
                                                        { value: "auto",       label: "Auto" },
                                                        { value: "searxng",    label: "SearXNG" },
                                                        { value: "duckduckgo", label: "DuckDuckGo" },
                                                        { value: "brave",      label: "Brave" }
                                                    ]
                                                    currentValue: win.configStore ? win.configStore.researchSearchProvider : "auto"
                                                    onSelected: function(v) {
                                                        if (win.configStore) {
                                                            win.configStore.researchSearchProvider = v;
                                                            win.configStore.saveConfig();
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: searxUrlInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: Text.AlignVCenter
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            clip: true
                                                            text: win.configStore ? win.configStore.researchSearxngUrl : ""
                                                            function commitSearxUrl() {
                                                                if (!win.configStore) return;
                                                                if (win.configStore.setResearchSearxngUrl(searxUrlInput.text)) {
                                                                    win.aiResearchUrlStatus = searxUrlInput.text.trim() === "" ? "Cleared SearXNG URL" : "Saved SearXNG URL";
                                                                } else {
                                                                    win.aiResearchUrlStatus = "Invalid URL: must start with http:// or https://";
                                                                }
                                                            }
                                                            Keys.onReturnPressed: commitSearxUrl()
                                                            Keys.onEnterPressed: commitSearxUrl()
                                                            Connections {
                                                                target: win.configStore
                                                                function onResearchSearxngUrlChanged() {
                                                                    if (!searxUrlInput.activeFocus && win.configStore) {
                                                                        searxUrlInput.text = win.configStore.researchSearxngUrl;
                                                                    }
                                                                }
                                                            }

                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: searxUrlInput.text === ""
                                                                text: "Loopback SearXNG URL (e.g. http://127.0.0.1:8080)"
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: 11
                                                                color: Tokens.overlay0
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 30
                                                        implicitWidth: saveSearxLbl.implicitWidth + 16
                                                        radius: 8
                                                        color: saveSearxMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: saveSearxLbl
                                                            anchors.centerIn: parent
                                                            text: "Save URL"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 10
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: saveSearxMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: searxUrlInput.commitSearxUrl()
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: win.aiResearchUrlStatus !== ""
                                                    text: win.aiResearchUrlStatus
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 10
                                                    color: win.aiResearchUrlStatus.indexOf("Invalid") === 0 ? Tokens.red : Tokens.subtext1
                                                }

                                                Text {
                                                    text: "Excluded Document Indexing Paths & Globs"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    color: Tokens.subtext1
                                                }

                                                Flow {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Repeater {
                                                        model: win.configStore ? win.configStore.researchExcludedPaths : []
                                                        delegate: Rectangle {
                                                            id: docExChip
                                                            required property string modelData
                                                            implicitHeight: 24
                                                            implicitWidth: docExRow.implicitWidth + 14
                                                            radius: 8
                                                            color: Tokens.base
                                                            border.color: Tokens.borderSubtle
                                                            border.width: 1

                                                            Row {
                                                                id: docExRow
                                                                anchors.centerIn: parent
                                                                spacing: 6

                                                                Text {
                                                                    text: docExChip.modelData
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 10
                                                                    color: Tokens.text
                                                                }

                                                                Text {
                                                                    text: "×"
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 12
                                                                    color: Tokens.red
                                                                    MouseArea {
                                                                        anchors.fill: parent
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: {
                                                                            if (!win.configStore) return;
                                                                            const cur = (win.configStore.researchExcludedPaths || []).slice();
                                                                            const next = cur.filter(function(item) { return item !== docExChip.modelData; });
                                                                            win.configStore.setResearchExcludedPaths(next);
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: researchExcludeInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: Text.AlignVCenter
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            clip: true

                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: researchExcludeInput.text === ""
                                                                text: "Add excluded path or glob (e.g. private, *.bak)"
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: 11
                                                                color: Tokens.overlay0
                                                            }

                                                            Keys.onReturnPressed: researchExcludeAddBtn.triggerAdd()
                                                            Keys.onEnterPressed: researchExcludeAddBtn.triggerAdd()
                                                        }
                                                    }

                                                    Rectangle {
                                                        id: researchExcludeAddBtn
                                                        implicitHeight: 30
                                                        implicitWidth: 60
                                                        radius: 8
                                                        color: researchAddMouse.containsMouse ? Tokens.pillHover : Tokens.base

                                                        function triggerAdd() {
                                                            if (!win.configStore) return;
                                                            const v = researchExcludeInput.text.trim();
                                                            if (v === "") return;
                                                            const cur = (win.configStore.researchExcludedPaths || []).slice();
                                                            if (cur.indexOf(v) === -1) cur.push(v);
                                                            win.configStore.setResearchExcludedPaths(cur);
                                                            researchExcludeInput.text = "";
                                                        }

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "Add"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }

                                                        MouseArea {
                                                            id: researchAddMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: researchExcludeAddBtn.triggerAdd()
                                                        }
                                                    }
                                                }
                                            }
                                }

                            SettingsCard {
                                visible: win.matchesSearch("ai", "ai automation routines reminders briefing timer systemd schedule timezone")
                                title: "Routines, Reminders & Automation"
                                subtitle: "Zero-idle-RAM scheduled routines, reminders, and systemd user timer sync"

                                ColumnLayout {
                                    id: automationPanelCol
                                    Layout.fillWidth: true
                                    spacing: 8

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 2
                                                        Text {
                                                            text: "Routines, Reminders & Automation"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: Tokens.fontSizeSm
                                                            font.weight: Font.DemiBold
                                                            color: Tokens.text
                                                        }
                                                        Text {
                                                            text: win.aiRoutinesStatus
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 10
                                                            color: Tokens.subtext0
                                                            elide: Text.ElideRight
                                                            Layout.fillWidth: true
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 26
                                                        implicitWidth: rtnRefreshLbl.implicitWidth + 16
                                                        radius: 8
                                                        color: rtnRefreshMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: rtnRefreshLbl
                                                            anchors.centerIn: parent
                                                            text: win.aiRoutinesBusy ? "Syncing..." : "Refresh"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: rtnRefreshMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.loadAiRoutines()
                                                        }
                                                    }
                                                }

                                                SettingsToggleRow {
                                                    Layout.fillWidth: true
                                                    label: "Enable Automation Scheduler"
                                                    description: "SQLite automation.db authoritative; policies & SafetyBroker re-checked on every run"
                                                    iconName: "timer"
                                                    checked: win.configStore ? win.configStore.automationEnabled : true
                                                    onToggled: function(val) {
                                                        if (win.configStore) {
                                                            win.configStore.automationEnabled = val;
                                                            win.configStore.scheduleSave();
                                                        }
                                                    }
                                                }

                                                SettingsToggleRow {
                                                    Layout.fillWidth: true
                                                    label: "systemd --user Background Timer"
                                                    description: "Run zero-idle-RAM `sidr routines tick` every minute via sidr-automation.timer"
                                                    iconName: "timer"
                                                    checked: win.configStore ? win.configStore.automationSystemdUserTimer : false
                                                    onToggled: function(val) {
                                                        if (win.configStore) {
                                                            win.configStore.automationSystemdUserTimer = val;
                                                            win.configStore.scheduleSave();
                                                        }
                                                        win.syncAutomationTimer(val);
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: autoTzInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: TextInput.AlignVCenter
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            text: win.configStore ? win.configStore.automationTimezone : "local"
                                                            clip: true
                                                            function commitTimezone() {
                                                                if (!win.configStore) return;
                                                                if (win.configStore.setAutomationTimezone(autoTzInput.text)) {
                                                                    win.aiAutomationTzStatus = "Saved timezone: " + win.configStore.automationTimezone;
                                                                } else {
                                                                    win.aiAutomationTzStatus = "Invalid timezone (use 'local', 'UTC', or Area/City)";
                                                                }
                                                            }
                                                            Keys.onReturnPressed: commitTimezone()
                                                            Keys.onEnterPressed: commitTimezone()
                                                            Connections {
                                                                target: win.configStore
                                                                function onAutomationTimezoneChanged() {
                                                                    if (!autoTzInput.activeFocus && win.configStore) {
                                                                        autoTzInput.text = win.configStore.automationTimezone;
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 30
                                                        implicitWidth: tzSaveLbl.implicitWidth + 16
                                                        radius: 8
                                                        color: tzSaveMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            id: tzSaveLbl
                                                            anchors.centerIn: parent
                                                            text: "Set TZ"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: tzSaveMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: autoTzInput.commitTimezone()
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: win.aiAutomationTzStatus !== ""
                                                    text: win.aiAutomationTzStatus
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 10
                                                    color: win.aiAutomationTzStatus.indexOf("Invalid") === 0 ? Tokens.red : Tokens.subtext1
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: quickReminderMsgInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 8
                                                            anchors.rightMargin: 8
                                                            verticalAlignment: TextInput.AlignVCenter
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            clip: true
                                                            Text {
                                                                anchors.fill: parent
                                                                verticalAlignment: Text.AlignVCenter
                                                                visible: quickReminderMsgInput.text === ""
                                                                text: "New reminder (e.g. Check builds)..."
                                                                font.family: Tokens.fontSans
                                                                font.pixelSize: 11
                                                                color: Tokens.overlay0
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitWidth: 68
                                                        implicitHeight: 30
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        TextInput {
                                                            id: quickReminderAtInput
                                                            anchors.fill: parent
                                                            anchors.leftMargin: 6
                                                            anchors.rightMargin: 6
                                                            verticalAlignment: TextInput.AlignVCenter
                                                            font.family: Tokens.fontMono
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                            text: "+15m"
                                                            clip: true
                                                        }
                                                    }

                                                    Rectangle {
                                                        implicitHeight: 30
                                                        implicitWidth: 56
                                                        radius: 8
                                                        color: remAddMouse.containsMouse ? Tokens.pillHover : Tokens.base
                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "Remind"
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 11
                                                            color: Tokens.text
                                                        }
                                                        MouseArea {
                                                            id: remAddMouse
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                win.addQuickReminder(quickReminderMsgInput.text, quickReminderAtInput.text);
                                                                quickReminderMsgInput.text = "";
                                                            }
                                                        }
                                                    }
                                                }

                                                Repeater {
                                                    model: win.aiRoutinesList
                                                    delegate: Rectangle {
                                                        id: rtnRow
                                                        required property var modelData
                                                        Layout.fillWidth: true
                                                        implicitHeight: rtnInner.implicitHeight + 10
                                                        radius: 8
                                                        color: Tokens.base
                                                        border.color: Tokens.borderSubtle
                                                        border.width: 1

                                                        RowLayout {
                                                            id: rtnInner
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.top: parent.top
                                                            anchors.margins: 6
                                                            spacing: 6

                                                            ColumnLayout {
                                                                Layout.fillWidth: true
                                                                spacing: 1
                                                                Text {
                                                                    text: String(rtnRow.modelData.name || "routine") + " [" + String(rtnRow.modelData.kind || "") + "]"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 11
                                                                    font.weight: Font.Medium
                                                                    color: Tokens.text
                                                                    elide: Text.ElideRight
                                                                    Layout.fillWidth: true
                                                                }
                                                                Text {
                                                                    text: String(rtnRow.modelData.schedule_type || "") + " " + String(rtnRow.modelData.schedule_expr || "") + " · " + String(rtnRow.modelData.last_status || "IDLE")
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 9
                                                                    color: Tokens.subtext0
                                                                    elide: Text.ElideRight
                                                                    Layout.fillWidth: true
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: 36
                                                                radius: 6
                                                                color: rtnRunMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                                                Text {
                                                                    anchors.centerIn: parent
                                                                    text: "Run"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: Tokens.text
                                                                }
                                                                MouseArea {
                                                                    id: rtnRunMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.runRoutineNow(rtnRow.modelData.name)
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: rtnTogTxt.implicitWidth + 10
                                                                radius: 6
                                                                color: rtnRow.modelData.enabled ? Tokens.accentMauve : Tokens.glassRecessed
                                                                Text {
                                                                    id: rtnTogTxt
                                                                    anchors.centerIn: parent
                                                                    text: rtnRow.modelData.enabled ? "On" : "Off"
                                                                    font.family: Tokens.fontSans
                                                                    font.pixelSize: 10
                                                                    color: rtnRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                                                                }
                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.toggleRoutineEnabled(rtnRow.modelData.name, !!rtnRow.modelData.enabled)
                                                                }
                                                            }

                                                            Rectangle {
                                                                implicitHeight: 22
                                                                implicitWidth: 22
                                                                radius: 6
                                                                color: rtnDelMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                                                Text {
                                                                    anchors.centerIn: parent
                                                                    text: "×"
                                                                    font.family: Tokens.fontMono
                                                                    font.pixelSize: 12
                                                                    color: Tokens.red
                                                                }
                                                                MouseArea {
                                                                    id: rtnDelMouse
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: win.removeRoutine(rtnRow.modelData.name)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                            }

                            // 7.5 WINDOWS APPS (.EXE) TAB
                            SettingsCard {
                                visible: win.matchesSearch("exe", "windows apps exe wine dxvk wined3d binfmt prefix prune hybrid-run 1024 mb isolate")
                                title: "Windows Apps (.exe)"
                                subtitle: "Zero-idle-RAM Wine + CoW prefixes capped at 1024 MB with Z:\\ isolation & AI auto-heal"

                                // Live MB / 1024 MB storage ceiling bar
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: quotaCol.implicitHeight + Tokens.spaceSm * 2
                                    radius: 12
                                    color: Tokens.glassRecessed
                                    border.color: Tokens.border
                                    border.width: 1

                                    ColumnLayout {
                                        id: quotaCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        spacing: 6

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Text {
                                                Layout.fillWidth: true
                                                text: "Prefix Storage Quota (Base: " + Number(win.exeStatus.base_mb || 0).toFixed(1) + " MB)"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                font.weight: Font.Medium
                                                color: Tokens.text
                                            }
                                            Text {
                                                readonly property real usedMb: Number(win.exeStatus.total_mb || 0)
                                                readonly property int capMb: Number(win.exeStatus.limit_mb || 1024)
                                                text: usedMb.toFixed(1) + " MB / " + capMb + " MB"
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                color: (usedMb / Math.max(1, capMb)) > 0.9
                                                       ? Tokens.red
                                                       : ((usedMb / Math.max(1, capMb)) > 0.75 ? Tokens.peach : Tokens.teal)
                                            }
                                        }

                                        Rectangle {
                                            id: quotaTrack
                                            Layout.fillWidth: true
                                            implicitHeight: 8
                                            radius: 4
                                            color: Tokens.surface0

                                            Rectangle {
                                                readonly property real ratio: Math.max(0, Math.min(1, Number(win.exeStatus.total_mb || 0) / Math.max(1, Number(win.exeStatus.limit_mb || 1024))))
                                                height: parent.height
                                                width: Math.round(quotaTrack.width * ratio)
                                                radius: 4
                                                color: ratio > 0.9 ? Tokens.red : (ratio > 0.75 ? Tokens.peach : Tokens.teal)

                                                Behavior on width {
                                                    enabled: !(win.configStore && (win.configStore.reducedMotion || win.configStore.potatoMode)) && !Tokens.reducedMotion
                                                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                                }
                                            }
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: Tokens.spaceSm

                                            Text {
                                                Layout.fillWidth: true
                                                text: "Wine: " + (win.exeStatus.wine_installed ? (win.exeStatus.wine_bin || "Ready") : "Not installed")
                                                      + "  ·  Backend: " + String(win.exeStatus.backend || "wined3d").toUpperCase()
                                                      + "  ·  binfmt_misc: " + (win.exeStatus.binfmt_registered ? "Active (MZ)" : "Inactive")
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 10
                                                color: Tokens.subtext1
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Prefer DXVK (Vulkan)"
                                    description: "Use DXVK when Vulkan & DXVK DLLs are detected; otherwise fall back to wined3d"
                                    iconName: "gpu"
                                    checked: win.configStore ? win.configStore.exeDxvkEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.exeDxvkEnabled = val;
                                            win.configStore.saveConfig();
                                            win.loadExeStatus();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Isolate Home & Z:\\ Drive"
                                    description: "Block Z:\\ root access and symlinked ~/Desktop, Documents, Downloads in Wine prefixes"
                                    iconName: "lock"
                                    checked: win.configStore ? win.configStore.exeIsolateHome : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.exeIsolateHome = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "AI Auto-Heal Diagnostics"
                                    description: "Send missing-DLL & crash fix proposals to the Right-Dock AI Buddy Pill"
                                    iconName: "sparkles"
                                    checked: win.configStore ? win.configStore.exeAutoHealEnabled : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.exeAutoHealEnabled = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: exeRefreshMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Refresh Status"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: exeRefreshMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.loadExeStatus()
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: exeBinfmtMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: win.exeStatus.binfmt_registered ? "binfmt_misc Active" : "Register MZ binfmt"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: win.exeStatus.binfmt_registered ? Tokens.green : Tokens.accentBlue
                                        }

                                        MouseArea {
                                            id: exeBinfmtMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "kitty", "--title", "Sidr binfmt_misc Setup", "-e", "bash", "-c",
                                                "bash \"$1\"; echo; read -n 1 -s -r -p 'Press any key to close...'",
                                                "sidr-binfmt",
                                                win.setupBinfmtPath
                                            ])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: exeRefreshPrefixesMouse.containsMouse ? Qt.rgba(0.231, 0.510, 0.965, 0.24) : Qt.rgba(0.231, 0.510, 0.965, 0.14)
                                        border.color: Qt.rgba(0.231, 0.510, 0.965, 0.28)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: win.exeBusy ? "Working…" : "Refresh Theme & Links"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentBlue
                                        }

                                        MouseArea {
                                            id: exeRefreshPrefixesMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.refreshExePrefixes("")
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: exePruneAllMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.24) : Qt.rgba(0.957, 0.314, 0.369, 0.14)
                                        border.color: Qt.rgba(0.957, 0.314, 0.369, 0.28)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: win.exeBusy ? "Pruning…" : "Prune Prefixes"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.danger
                                        }

                                        MouseArea {
                                            id: exePruneAllMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.pruneExePrefixes("")
                                        }
                                    }
                                }

                                Text {
                                    visible: win.exeStatusMsg !== ""
                                    text: win.exeStatusMsg
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: Tokens.teal
                                }

                                // Provisioned Per-App Prefixes List
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: "Provisioned App Prefixes (" + (Array.isArray(win.exeStatus.prefixes) ? win.exeStatus.prefixes.length : 0) + ")"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.DemiBold
                                        color: Tokens.subtext1
                                    }

                                    Text {
                                        visible: !Array.isArray(win.exeStatus.prefixes) || win.exeStatus.prefixes.length === 0
                                        text: "No per-app prefixes provisioned yet. Launch any .exe from Scout (/exe) or hybrid-run."
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.overlay0
                                        wrapMode: Text.WordWrap
                                        Layout.fillWidth: true
                                    }

                                    Repeater {
                                        model: Array.isArray(win.exeStatus.prefixes) ? win.exeStatus.prefixes : []

                                        delegate: Rectangle {
                                            id: prefixRow
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: 40
                                            radius: 10
                                            color: Tokens.glassRecessed
                                            border.color: Tokens.border
                                            border.width: 1

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 8
                                                spacing: 8

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 1

                                                    Text {
                                                        text: String(prefixRow.modelData.name || prefixRow.modelData.id || "app")
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: Tokens.fontSizeXs
                                                        font.weight: Font.Medium
                                                        color: Tokens.text
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }

                                                    Text {
                                                        text: (prefixRow.modelData.dxvk ? "DXVK" : "wined3d")
                                                              + "  ·  " + Number(prefixRow.modelData.unique_mb || 0).toFixed(1) + " MB unique"
                                                              + "  ·  " + (prefixRow.modelData.isolated_home ? "Z:\\ isolated" : "Home exposed")
                                                        font.family: Tokens.fontMono
                                                        font.pixelSize: 10
                                                        color: Tokens.subtext0
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                }

                                                Rectangle {
                                                    implicitWidth: 54
                                                    implicitHeight: 24
                                                    radius: 6
                                                    color: prefixDelMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.25) : Tokens.surface0

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: "Remove"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 10
                                                        color: Tokens.danger
                                                    }

                                                    MouseArea {
                                                        id: prefixDelMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: win.pruneExePrefixes(String(prefixRow.modelData.id || ""))
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("exe", "tier 2 seamless windows vm msix nano creative kvm virtiofs freerdp hot snapshot wake teardown scan")
                                title: "Tier 2: Seamless Windows Engine"
                                subtitle: "Tier-1.5 Zero-VM MSIX unpacker + hot-snapshot Nano-VM (0 MB idle RAM)"

                                Rectangle {
                                    id: vmBannerCard
                                    readonly property var vmObj: (win.exeStatus && win.exeStatus.vm) ? win.exeStatus.vm : ({})
                                    readonly property var recProf: vmObj.recommended_profile ? vmObj.recommended_profile : ({})
                                    readonly property string vmState: String(vmObj.state || "not_configured")
                                    readonly property string vmLabel: String(vmObj.status_label || "Not Configured")
                                    readonly property string activeProf: String(vmObj.profile || recProf.name || "nano")
                                    Layout.fillWidth: true
                                    implicitHeight: vmBannerCol.implicitHeight + Tokens.spaceSm * 2
                                    radius: 12
                                    color: Tokens.glassRecessed
                                    border.color: Tokens.border
                                    border.width: 1

                                    ColumnLayout {
                                        id: vmBannerCol
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        spacing: 6

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Rectangle {
                                                implicitWidth: 8
                                                implicitHeight: 8
                                                radius: 4
                                                color: vmBannerCard.vmState === "running"
                                                       ? Tokens.green
                                                       : (vmBannerCard.vmState === "hibernated" ? Tokens.teal : Tokens.overlay0)
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: vmBannerCard.vmLabel
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                font.weight: Font.DemiBold
                                                color: Tokens.text
                                            }

                                            Text {
                                                text: "Profile: "
                                                      + (vmBannerCard.activeProf === "creative"
                                                         ? "Creative (" + Number(vmBannerCard.recProf.ram_mb || 6144) + " MB · VirGL)"
                                                         : "Nano (" + Number(vmBannerCard.recProf.ram_mb || 512) + " MB · RFX)")
                                                font.family: Tokens.fontMono
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                                color: vmBannerCard.activeProf === "creative" ? Tokens.peach : Tokens.teal
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: "KVM: " + (vmBannerCard.vmObj.kvm_available ? "Ready" : "Unavailable")
                                                  + "  ·  FreeRDP: " + (vmBannerCard.vmObj.freerdp_installed ? "Ready" : "Missing")
                                                  + "  ·  Spotlight VM Apps: " + Number(vmBannerCard.vmObj.vm_apps_count || 0)
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.subtext1
                                            elide: Text.ElideRight
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: "Scaling Mode:"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                color: Tokens.subtext1
                                            }

                                            Repeater {
                                                model: [
                                                    { id: "auto", label: "Auto" },
                                                    { id: "nano", label: "Nano (512-768 MB)" },
                                                    { id: "creative", label: "Creative (6-8 GB)" }
                                                ]

                                                delegate: Rectangle {
                                                    id: profPill
                                                    required property var modelData
                                                    readonly property bool selected: (win.configStore ? win.configStore.exeVmProfile : "auto") === modelData.id
                                                    implicitWidth: profLabel.implicitWidth + 16
                                                    implicitHeight: 24
                                                    radius: 8
                                                    color: selected ? Qt.rgba(0.231, 0.510, 0.965, 0.22) : Tokens.surface0
                                                    border.color: selected ? Tokens.accentBlue : Tokens.border
                                                    border.width: 1

                                                    Text {
                                                        id: profLabel
                                                        anchors.centerIn: parent
                                                        text: profPill.modelData.label
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 10
                                                        font.weight: profPill.selected ? Font.DemiBold : Font.Normal
                                                        color: profPill.selected ? Tokens.accentBlue : Tokens.subtext1
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            if (win.configStore) {
                                                                win.configStore.exeVmProfile = String(profPill.modelData.id);
                                                                win.configStore.saveConfig();
                                                                win.loadExeStatus();
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Direct MSIX Unpack (Tier 1.5)"
                                    description: "Extract x64 .msix/.appx/.msixbundle archives into Tier-1 CoW prefixes without booting a VM"
                                    iconName: "package"
                                    checked: win.configStore ? win.configStore.exeDirectMsixUnpack : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.exeDirectMsixUnpack = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Auto-Escalate to Tier 2 VM"
                                    description: "Escalate Store/UWP or DirectX 12 creative apps automatically when Tier-1.5 is insufficient"
                                    iconName: "cpu"
                                    checked: win.configStore ? win.configStore.exeAutoEscalateVm : true
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.exeAutoEscalateVm = val;
                                            win.configStore.saveConfig();
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        id: vmPowerBtn
                                        readonly property bool isRunning: Boolean(win.exeStatus && win.exeStatus.vm && win.exeStatus.vm.state === "running")
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: vmWakeMouse.containsMouse
                                               ? (isRunning ? Qt.rgba(0.957, 0.314, 0.369, 0.24) : Qt.rgba(0.231, 0.510, 0.965, 0.24))
                                               : (isRunning ? Qt.rgba(0.957, 0.314, 0.369, 0.14) : Qt.rgba(0.231, 0.510, 0.965, 0.14))
                                        border.color: isRunning ? Qt.rgba(0.957, 0.314, 0.369, 0.28) : Qt.rgba(0.231, 0.510, 0.965, 0.28)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: vmPowerBtn.isRunning ? "Tear Down Now" : "Wake Now"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: vmPowerBtn.isRunning ? Tokens.danger : Tokens.accentBlue
                                        }

                                        MouseArea {
                                            id: vmWakeMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.toggleVmPower()
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: vmScanMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Scan Installed Apps"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: vmScanMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.scanVmApps()
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: vmSetupMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Setup Nano-VM"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.teal
                                        }

                                        MouseArea {
                                            id: vmSetupMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "kitty", "--title", "Sidr Tier-2 Nano-VM Setup", "-e", "bash", "-c",
                                                "bash \"$1\" --install; echo; read -n 1 -s -r -p 'Press any key to close...'",
                                                "sidr-vm-setup",
                                                win.setupVmPath
                                            ])
                                        }
                                    }
                                }
                            }

                            // 8. ADVANCED TAB
                            SettingsCard {
                                visible: win.matchesSearch("advanced", "advanced accessibility animations potato reduced motion reload quickshell hyprland reset defaults backup")
                                title: "Accessibility & System Actions"
                                subtitle: "Motion accessibility, low-spec performance, live reloads, and safe config reset"

                                SettingsToggleRow {
                                    label: "Reduced Motion"
                                    description: "Collapse QML animations and ambient MultiEffect shadows"
                                    checked: win.configStore ? win.configStore.reducedMotion : Tokens.reducedMotion
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.reducedMotion = val;
                                            win.configStore.saveConfig();
                                        } else {
                                            Tokens.reducedMotion = val;
                                        }
                                    }
                                }

                                SettingsToggleRow {
                                    label: "Potato-PC Mode"
                                    description: "Force zero animations and zero-overhead rendering across Sidr"
                                    checked: win.configStore ? win.configStore.potatoMode : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.setPotatoMode(val);
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: reloadQsMouse.containsMouse ? Tokens.hover : Tokens.hover
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Quickshell"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: reloadQsMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Quickshell.execDetached([
                                                    "sh",
                                                    "-c",
                                                    "setsid -f \"$1\" >/dev/null 2>&1",
                                                    "reload-shell",
                                                    win.reloadShellScriptPath
                                                ]);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: reloadHyprMouse.containsMouse ? Tokens.hover : Tokens.hover
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Hyprland"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: reloadHyprMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached(["hyprctl", "reload"])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: win.resetConfirmPending
                                               ? Qt.rgba(0.957, 0.314, 0.369, 0.34)
                                               : (resetMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.24) : Qt.rgba(0.957, 0.314, 0.369, 0.14))
                                        border.color: Qt.rgba(0.957, 0.314, 0.369, 0.28)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: win.resetConfirmPending ? "Click Again to Confirm" : "Reset Config (.bak)"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.danger
                                        }

                                        MouseArea {
                                            id: resetMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const needConfirm = win.configStore ? win.configStore.confirmSessionActions : true;
                                                if (needConfirm && !win.resetConfirmPending) {
                                                    win.resetConfirmPending = true;
                                                    return;
                                                }
                                                win.resetConfirmPending = false;
                                                if (win.configStore) {
                                                    win.configStore.resetAllToDefaults();
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("advanced", "advanced doctor cache preview thumbnails maintenance paths logs config audit")
                                title: "Maintenance, Cache & Config Paths"
                                subtitle: "Clear cached wallpaper thumbnails and inspect configuration locations"

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text { text: "Shell Config: ~/.config/ai-native-shell/config.json"; font.family: Tokens.fontMono; font.pixelSize: 11; color: Tokens.textSecondary }
                                    Text { text: "AI Audit Log: ~/.local/share/sidr/audit.jsonl"; font.family: Tokens.fontMono; font.pixelSize: 11; color: Tokens.textSecondary }
                                    Text { text: "Secrets File: ~/.config/sidr/secrets.env (chmod 600)"; font.family: Tokens.fontMono; font.pixelSize: 11; color: Tokens.textSecondary }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: doctorMouse.containsMouse ? Tokens.hover : Tokens.hover
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Run Doctor Check"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: doctorMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "kitty", "--title", "Sidr Doctor", "-e", "bash", "-c",
                                                "bash \"$1\"; echo; read -n 1 -s -r -p 'Press any key to close...'",
                                                "sidr-doctor",
                                                win.doctorScriptPath
                                            ])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: cacheClrMouse.containsMouse ? Tokens.hover : Tokens.hover
                                        border.color: Tokens.border
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Clear Preview Cache"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: Tokens.textPrimary
                                        }

                                        MouseArea {
                                            id: cacheClrMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "sh", "-c",
                                                "rm -rf \"$HOME/.cache/ai-native-shell/wp-thumbs\" \"$HOME/.cache/ai-native-shell/thumbnails\" && notify-send \"Sidr\" \"Cleared preview caches\""
                                            ])
                                        }
                                    }
                                }
                            }

                            // 8b. UPDATES TAB (GitHub Updater)
                            UpdatesTab {
                                id: updatesTab
                                Layout.fillWidth: true
                                configStore: win.configStore
                                visible: win.matchesSearch("updates", "update updates github release version tag upgrade pull install sync rollback changelog")
                                tabVisible: win.open && visible
                            }

                            // 9. ABOUT TAB
                            SettingsCard {
                                visible: win.matchesSearch("about", "about hardware software hyprland quickshell qt hyprpm hyprbars")
                                title: "System & Compositor Stack"
                                subtitle: "Verified Garuda Linux Mokka workstation specification"

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.bottomMargin: 6
                                        spacing: Tokens.spaceSm

                                        Image {
                                            Layout.preferredWidth: 32
                                            Layout.preferredHeight: 32
                                            sourceSize.width: 64
                                            sourceSize.height: 64
                                            source: "../../assets/icons/sidr.svg"
                                            fillMode: Image.PreserveAspectFit
                                            smooth: true
                                            mipmap: true
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                text: "Sidr Desktop Shell"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                font.weight: Font.Bold
                                                color: Tokens.text
                                            }
                                            Text {
                                                text: "AI-Native Wayland Liquid Glass Shell"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeXs
                                                color: Tokens.subtext0
                                            }
                                        }
                                    }

                                    Text { text: "OS / Kernel: Garuda Linux (7.3.6-3-garuda)"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.text }
                                    Text { text: "CPU / RAM: Intel Core i7-12700F (20 threads) · 31 GiB RAM"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text { text: "GPU / Display: NVIDIA GeForce RTX 3050 8GB · HDMI-A-1 (1920x1080@60)"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text { text: "Stack: Hyprland 0.57.2-2 · Quickshell 0.3.2-1 · Qt 6.12.1"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; color: Tokens.subtext1 }
                                    Text {
                                        text: win.hyprbarsLoaded
                                              ? "Native hyprbars plugin: Active (Quickshell Traffic-Light Overlay auto-yielded)"
                                              : "Native hyprbars plugin: Not loaded (Quickshell Traffic-Light Overlay active)"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        font.weight: Font.DemiBold
                                        color: win.hyprbarsLoaded ? Tokens.green : Tokens.accentMauve
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: hyprpmHint.implicitHeight + Tokens.spaceMd
                                    radius: 10
                                    color: Tokens.glassRecessed

                                    Text {
                                        id: hyprpmHint
                                        anchors.fill: parent
                                        anchors.margins: Tokens.spaceSm
                                        text: "Optional server-side hyprbars titlebars: sudo pacman -S hyprpm && hyprpm update && hyprpm add https://github.com/hyprwm/hyprland-plugins && hyprpm enable hyprbars && hyprctl reload"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeXs
                                        color: Tokens.subtext0
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: lockscreenStickySaveBar
                        visible: lockscreenCustomPanel.dirty
                                 && win.matchesSearch("personalisation", "personalisation lockscreen lock screen clock wallpaper slideshow video blur tint media login visualizer presets layout", "lockscreen")
                        Layout.fillWidth: true
                        implicitHeight: 46
                        radius: 12
                        color: Tokens.surfaceElevated
                        border.color: lockscreenCustomPanel.saveFailed ? Tokens.red : Tokens.accentMauve
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 10
                            spacing: Tokens.spaceSm

                            Text {
                                Layout.fillWidth: true
                                text: lockscreenCustomPanel.saveFailed
                                      ? "Could not save lock screen changes. Try again."
                                      : "Unsaved lock screen customizations"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.Medium
                                color: lockscreenCustomPanel.saveFailed ? Tokens.danger : Tokens.textPrimary
                            }

                            Rectangle {
                                implicitWidth: discardLsLbl.implicitWidth + 20
                                implicitHeight: 30
                                radius: 8
                                color: discardLsMouse.containsMouse ? Tokens.hover : Tokens.hover
                                border.color: Tokens.border
                                border.width: 1

                                Text {
                                    id: discardLsLbl
                                    anchors.centerIn: parent
                                    text: "Discard"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.textPrimary
                                }

                                MouseArea {
                                    id: discardLsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: lockscreenCustomPanel.discardChanges()
                                }
                            }

                            Rectangle {
                                implicitWidth: saveLsLbl.implicitWidth + 24
                                implicitHeight: 30
                                radius: 8
                                color: saveLsMouse.containsMouse ? Qt.lighter(Tokens.accentMauve, 1.1) : Tokens.accentMauve

                                Text {
                                    id: saveLsLbl
                                    anchors.centerIn: parent
                                    text: "Save Changes"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.DemiBold
                                    color: Tokens.accentText
                                }

                                MouseArea {
                                    id: saveLsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: lockscreenCustomPanel.saveChanges()
                                }
                            }
                        }
                    }
                    }
                }
            }

            ShortcutEditorModal {
                id: shortcutEditorModal
                busy: shortcutsTab.busy
                onSaveRequested: function(payload) {
                    shortcutsTab.saveFromModal(payload);
                }
            }
        }
    }
}
