pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../../themes"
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
    property var wallpapers: []
    property var videoWallpapers: []
    property var citySearchResults: []
    property bool citySearching: false
    property string browseKind: "" // "staticDir" | "staticFile" | "liveDir" | "liveFile"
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
        prefixes: []
    })
    property bool exeBusy: false
    property string exeStatusMsg: ""

    signal wifiRequested()
    signal closedRequested()

    readonly property var categories: [
        { id: "profile",    label: "Profile",        icon: "user" },
        { id: "quick",      label: "Quick",         icon: "sparkles" },
        { id: "general",    label: "General",       icon: "settings" },
        { id: "bar",             label: "Bar",             icon: "fullscreen" },
        { id: "personalisation", label: "Personalisation", icon: "palette" },
        { id: "background",      label: "Desktop",         icon: "image" },
        { id: "interface",       label: "Interface",       icon: "sliders" },
        { id: "shortcuts",   label: "Shortcuts",     icon: "keyboard" },
        { id: "controllers", label: "Controllers",   icon: "gamepad" },
        { id: "spotlight",  label: "Scout",         icon: "search" },
        { id: "ai",         label: "Services & AI", icon: "cpu" },
        { id: "exe",        label: "Windows (.exe)", icon: "window" },
        { id: "advanced",   label: "Advanced",      icon: "lock" },
        { id: "updates",    label: "Updates",       icon: "refresh" },
        { id: "about",      label: "About",         icon: "info" }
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

    function scanWallpapers() {
        const customDir = (win.configStore && win.configStore.wallpaperDir) ? win.configStore.wallpaperDir.trim() : "";
        wpScanProc.command = [
            "sh",
            "-c",
            customDir !== ""
                ? "find \"$1\" -maxdepth 5 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | grep -v '/screenshot' | head -n 36"
                : "find /usr/share/wallpapers \"$HOME/Pictures\" -maxdepth 5 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | grep -v '/screenshot' | head -n 36",
            "sh",
            customDir
        ];
        wpScanProc.running = true;
    }

    function scanVideoWallpapers() {
        const customDir = (win.configStore && win.configStore.liveWallpaperDir) ? win.configStore.liveWallpaperDir.trim() : "";
        videoScanProc.command = [
            "sh",
            "-c",
            "thumb_dir=\"$HOME/.cache/ai-native-shell/wp-thumbs\"; mkdir -p \"$thumb_dir\"; "
            + "if [ -n \"$1\" ]; then find \"$1\" -maxdepth 5 -type f \\( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.gif' \\) 2>/dev/null | head -n 24; "
            + "else find \"$HOME/Videos\" \"$HOME/Pictures/Wallpapers\" /usr/share/wallpapers -maxdepth 5 -type f \\( -iname '*.mp4' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.gif' \\) 2>/dev/null | head -n 24; fi | "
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
            customDir
        ];
        videoScanProc.running = true;
    }

    function openBrowseDialog(kind) {
        if (browseProc.running) return;
        win.browseKind = kind;
        const startStatic = (win.configStore && win.configStore.wallpaperDir !== "") ? win.configStore.wallpaperDir : (Quickshell.env("HOME") + "/Pictures");
        const startLive = (win.configStore && win.configStore.liveWallpaperDir !== "") ? win.configStore.liveWallpaperDir : (Quickshell.env("HOME") + "/Videos");
        if (kind === "staticDir") {
            browseProc.command = ["kdialog", "--title", "Select Static Wallpaper Folder", "--getexistingdirectory", startStatic];
        } else if (kind === "liveDir") {
            browseProc.command = ["kdialog", "--title", "Select Live Wallpaper Folder", "--getexistingdirectory", startLive];
        } else if (kind === "staticFile") {
            browseProc.command = ["kdialog", "--title", "Choose Static Wallpaper Image", "--getopenfilename", startStatic, "Images (*.png *.jpg *.jpeg *.webp)"];
        } else if (kind === "liveFile") {
            browseProc.command = ["kdialog", "--title", "Choose Live Wallpaper Video", "--getopenfilename", startLive, "Videos (*.mp4 *.webm *.mkv *.gif)"];
        } else {
            return;
        }
        browseProc.running = true;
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
        if (win.activeTab === "shortcuts") {
            shortcutsTab.loadShortcuts();
        }
        if (win.activeTab === "controllers") {
            controllersTab.loadStatus();
        }
        if (win.activeTab === "updates") {
            updatesTab.onTabActivated();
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
        command: [
            "sh",
            "-c",
            "find /usr/share/wallpapers \"$HOME/Pictures\" -maxdepth 5 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | grep -v '/screenshot' | head -n 24"
        ]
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
                const list = [];
                for (let i = 0; i < lines.length; i++) {
                    const row = lines[i].trim();
                    if (row === "") continue;
                    const parts = row.split("|");
                    const p = parts[0] || "";
                    const base = parts[1] || "";
                    const thumb = parts[2] || "";
                    if (p !== "") {
                        list.push({ path: p, name: base, thumb: thumb });
                    }
                }
                win.videoWallpapers = list;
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
                if (win.browseKind === "staticDir") {
                    win.configStore.setWallpaperDir(chosen);
                    win.scanWallpapers();
                } else if (win.browseKind === "liveDir") {
                    win.configStore.setLiveWallpaperDir(chosen);
                    win.scanVideoWallpapers();
                } else if (win.browseKind === "staticFile") {
                    win.configStore.applyWallpaper(chosen);
                } else if (win.browseKind === "liveFile") {
                    win.configStore.applyLiveWallpaper(chosen);
                } else if (win.browseKind === "avatar") {
                    win.profileAvatarPath = chosen;
                    win._avatarUrlRev += 1;
                    win.profileAvatarUrl = "file://" + chosen;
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

    Process {
        id: aiSecretsLoadProc
        command: [
            "python3", "-c",
            "import json,os; from pathlib import Path\n"
            + "p=Path.home()/'.config'/'sidr'/'secrets.env'; d={}\n"
            + "if p.is_file():\n"
            + "  for l in p.read_text(errors='ignore').splitlines():\n"
            + "    s=l.strip()\n"
            + "    if s and not s.startswith('#') and '=' in s:\n"
            + "      k,v=s.split('=',1); d[k.strip()]=v.strip().strip('\"\\'')\n"
            + "print(json.dumps(d))"
        ]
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
        command: ["true"]
        running: false
        onExited: {
            aiProbeProc.running = false;
            aiProbeProc.running = true;
        }
    }

    Process {
        id: aiProbeProc
        command: ["sh", "-c", "\"$HOME/projects/ai-native-shell/scripts/sidr\" providers"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    win.omnirouteInstalled = !!obj.omniroute_installed;
                    win.omnirouteRunning = !!obj.omniroute_running;
                    win.omnirouteVersion = obj.omniroute_version || "";
                    const parts = [];
                    parts.push(obj.omniroute_running
                               ? ("OmniRoute: Online" + (obj.omniroute_version ? (" (" + obj.omniroute_version + ")") : ""))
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
        omniActionProc.command = ["sh", "-c", "\"$HOME/projects/ai-native-shell/scripts/sidr\" omniroute " + subcmd];
        omniActionProc.running = false;
        omniActionProc.running = true;
    }

    function loadAiSecretsAndProbe() {
        aiSecretsLoadProc.running = false;
        aiSecretsLoadProc.running = true;
        aiProbeProc.running = false;
        aiProbeProc.running = true;
    }

    Process {
        id: exeStatusProc
        command: ["sh", "-c", "\"$HOME/projects/ai-native-shell/bin/hybrid-run\" --status"]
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
            exePruneProc.command = [
                "sh", "-c",
                "\"$HOME/projects/ai-native-shell/bin/hybrid-run\" --refresh \"$1\"",
                "sidr-refresh",
                String(targetId)
            ];
        } else {
            exePruneProc.command = ["sh", "-c", "\"$HOME/projects/ai-native-shell/bin/hybrid-run\" --refresh"];
        }
        exePruneProc.running = false;
        exePruneProc.running = true;
    }

    function pruneExePrefixes(targetId) {
        if (win.exeBusy) return;
        win.exeBusy = true;
        win.exeStatusMsg = "Pruning...";
        if (targetId && targetId !== "") {
            exePruneProc.command = [
                "sh", "-c",
                "\"$HOME/projects/ai-native-shell/bin/hybrid-run\" --prune \"$1\"",
                "sidr-prune",
                String(targetId)
            ];
        } else {
            exePruneProc.command = ["sh", "-c", "\"$HOME/projects/ai-native-shell/bin/hybrid-run\" --prune"];
        }
        exePruneProc.running = false;
        exePruneProc.running = true;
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
        aiSecretsSaveProc.command = [
            "python3", "-c",
            "import json,os,sys; from pathlib import Path\n"
            + "data=json.loads(sys.argv[1]); p=Path.home()/'.config'/'sidr'/'secrets.env'\n"
            + "p.parent.mkdir(parents=True, exist_ok=True)\n"
            + "lines=['# Sidr AI Provider Secrets & Local Endpoints (chmod 600)']\n"
            + "for k,v in data.items():\n"
            + "  if v: lines.append(f'{k}={json.dumps(v)}')\n"
            + "tmp=p.with_suffix('.tmp'); tmp.write_text('\\n'.join(lines)+'\\n', encoding='utf-8')\n"
            + "os.chmod(tmp, 0o600); os.replace(tmp, p)",
            payload
        ];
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
                    win.profileAvatarUrl = win.profileAvatarPath !== "" ? ("file://" + win.profileAvatarPath) : "";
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
            "SCRIPT=\"$HOME/projects/ai-native-shell/scripts/sync-sddm-avatar.sh\"; "
            + "THEME=\"$HOME/projects/ai-native-shell/integrations/sddm/sidr\"; "
            + "if command -v pkexec >/dev/null 2>&1; then "
            + "pkexec \"$SCRIPT\" \"$USER\" \"$1\" \"$THEME\"; "
            + "elif sudo -n true 2>/dev/null; then "
            + "sudo -n \"$SCRIPT\" \"$USER\" \"$1\" \"$THEME\"; "
            + "else exit 1; fi",
            "_", av
        ];
        sddmAvatarSyncProc.running = false;
        sddmAvatarSyncProc.running = true;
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
        if (activeTab === "controllers") controllersTab.loadStatus();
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

    title: "Sidr Settings"
    visible: win.open
    implicitWidth: 880
    implicitHeight: 580
    minimumSize: Qt.size(720, 480)
    color: "#0A0B0E"

    onConfigStoreChanged: {
        LockscreenCompat.Config.sidrConfigStore = win.configStore;
        LockscreenCompat.GlobalStates.sidrConfigStore = win.configStore;
    }

    onVisibleChanged: {
        if (visible) {
            LockscreenCompat.Config.sidrConfigStore = win.configStore;
            LockscreenCompat.GlobalStates.sidrConfigStore = win.configStore;
            win.loadProfileData();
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
            color: "#0A0B0E"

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
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                        }

                        Text {
                            text: "Sidr Settings"
                            font.family: Tokens.fontSans
                            font.pixelSize: 15
                            font.weight: Font.Bold
                            color: "#F5F6F8"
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
                        color: "#141518"
                        radius: 16
                        border.width: 1
                        border.color: searchInput.activeFocus ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.08)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceSm
                            anchors.rightMargin: Tokens.spaceSm
                            spacing: Tokens.spaceXs

                            MonoIcon {
                                name: "search"
                                size: 13
                                color: "#8E939C"
                            }

                            TextField {
                                id: searchInput
                                Layout.fillWidth: true
                                placeholderText: "Search settings..."
                                text: win.searchQuery
                                onTextChanged: win.searchQuery = text
                                color: "#F5F6F8"
                                placeholderTextColor: "#6B7079"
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
                                color: clrSearchMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"

                                MonoIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 11
                                    color: "#D0D4DC"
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
                    color: Qt.rgba(1, 1, 1, 0.065)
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
                        color: "#121318"
                        border.color: Qt.rgba(1, 1, 1, 0.06)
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
                                readonly property bool selected: !win.searching && win.activeTab === navItem.modelData.id
                                width: ListView.view.width
                                height: 35
                                radius: 10
                                color: navItem.selected
                                       ? "#20232C"
                                       : (navMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.06) : "transparent")
                                border.color: navItem.selected ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                                border.width: 1

                                Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceSm
                                    anchors.rightMargin: Tokens.spaceSm
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.preferredWidth: 3
                                        Layout.preferredHeight: 14
                                        radius: 1.5
                                        visible: navItem.selected
                                        color: "#F5F6F8"
                                    }

                                    ClippingRectangle {
                                        Layout.preferredWidth: 20
                                        Layout.preferredHeight: 20
                                        radius: 10
                                        visible: navItem.modelData.id === "profile" && win.profileAvatarUrl !== ""
                                        color: Tokens.glassElevated
                                        border.width: 1
                                        border.color: navItem.selected ? Tokens.accentMauve : Qt.rgba(1, 1, 1, 0.24)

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
                                        color: navItem.selected ? "#F5F6F8" : "#8E939C"
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: navItem.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: navItem.selected ? Font.DemiBold : Font.Medium
                                        color: navItem.selected ? "#F5F6F8" : "#B4B9C4"
                                        elide: Text.ElideRight
                                    }
                                }

                                MouseArea {
                                    id: navMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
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
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        ColumnLayout {
                            width: Math.max(200, parent.width - Tokens.spaceSm)
                            spacing: Tokens.spaceMd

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
                                visible: win.matchesSearch("quick", "quick wallpaper background gallery folder")
                                         || win.matchesSearch("personalisation", "personalisation wallpaper hyprpaper image folder", "wallpaper")
                                title: "Wallpapers"
                                subtitle: "Choose default folder, pick any image file, or click a preview tile"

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
                                            text: (win.configStore && win.configStore.wallpaperDir !== "")
                                                  ? ("Folder: " + win.configStore.wallpaperDir)
                                                  : "Folder: Default (~/Pictures & /usr/share/wallpapers)"
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.subtext1
                                        }
                                    }

                                    StyledRect {
                                        variant: "pill"
                                        hovered: staticDirBtn.containsMouse
                                        implicitWidth: staticDirTxt.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: staticDirTxt
                                            anchors.centerIn: parent
                                            text: "Folder…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: staticDirBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.openBrowseDialog("staticDir")
                                        }
                                    }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: staticFileBtn.containsMouse
                                        implicitWidth: staticFileTxt.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: staticFileTxt
                                            anchors.centerIn: parent
                                            text: "Pick Image…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentText
                                        }

                                        MouseArea {
                                            id: staticFileBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.openBrowseDialog("staticFile")
                                        }
                                    }

                                    StyledRect {
                                        visible: win.configStore && win.configStore.wallpaperDir !== ""
                                        variant: "internal"
                                        hovered: resetStaticDirBtn.containsMouse
                                        implicitWidth: resetStaticDirTxt.implicitWidth + 14
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: resetStaticDirTxt
                                            anchors.centerIn: parent
                                            text: "Default"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: Tokens.subtext0
                                        }

                                        MouseArea {
                                            id: resetStaticDirBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (win.configStore) {
                                                    win.configStore.setWallpaperDir("");
                                                    win.scanWallpapers();
                                                }
                                            }
                                        }
                                    }
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 3
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: win.wallpapers

                                        delegate: Rectangle {
                                            id: wpTile
                                            required property var modelData
                                            readonly property bool isCurrent: win.configStore
                                                                             && win.configStore.wallpaperPath === wpTile.modelData.path

                                            Layout.fillWidth: true
                                            implicitHeight: 88
                                            radius: 10
                                            color: Tokens.surface0
                                            border.width: wpTile.isCurrent ? 2 : 1
                                            border.color: wpTile.isCurrent ? Tokens.accentMauve : Tokens.rimHighlight
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                anchors.margins: wpTile.isCurrent ? 2 : 0
                                                source: "file://" + wpTile.modelData.path
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                sourceSize.width: 240
                                                sourceSize.height: 140
                                            }

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 22
                                                color: "#aa11111b"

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
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.applyWallpaper(wpTile.modelData.path);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 2. GENERAL TAB
                            SettingsCard {
                                visible: win.matchesSearch("general", "general time clock 24h audio volume cap confirm session")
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
                                visible: win.matchesSearch("bar", "bar top bottom style minimal liquid workspaces empty active title dynamic notch")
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

                            // 4. PERSONALISATION -> WALLPAPER SUB-TAB
                            SettingsCard {
                                visible: win.matchesSearch("personalisation", "personalisation wallpaper mode live video mpvpaper mp4 webm mkv static hyprpaper", "wallpaper")
                                title: "Wallpaper Mode & Live Video"
                                subtitle: "Switch between static hyprpaper images and looping mpvpaper video backgrounds"

                                SettingsSegmentedRow {
                                    label: "Wallpaper Mode"
                                    currentValue: win.configStore ? win.configStore.wallpaperMode : "static"
                                    options: [
                                        { value: "static", label: "Static Image" },
                                        { value: "live", label: "Live Video" }
                                    ]
                                    onSelected: function(v) {
                                        if (win.configStore) {
                                            win.configStore.setWallpaperMode(v);
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: !win.mpvpaperInstalled
                                    Layout.fillWidth: true
                                    implicitHeight: noticeCol.implicitHeight + 16
                                    radius: 10
                                    color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.14)
                                    border.width: 1
                                    border.color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.45)

                                    ColumnLayout {
                                        id: noticeCol
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: "mpvpaper is not installed on this system"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.yellow
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            wrapMode: Text.WordWrap
                                            text: "Install with: yay -S mpvpaper (static wallpapers remain active until installed)."
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            color: Tokens.subtext1
                                        }
                                    }
                                }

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
                                            text: (win.configStore && win.configStore.liveWallpaperDir !== "")
                                                  ? ("Video Folder: " + win.configStore.liveWallpaperDir)
                                                  : "Video Folder: Default (~/Videos & ~/Pictures/Wallpapers)"
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.subtext1
                                        }
                                    }

                                    StyledRect {
                                        variant: "pill"
                                        hovered: liveDirBtn.containsMouse
                                        implicitWidth: liveDirTxt.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: liveDirTxt
                                            anchors.centerIn: parent
                                            text: "Folder…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.text
                                        }

                                        MouseArea {
                                            id: liveDirBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.openBrowseDialog("liveDir")
                                        }
                                    }

                                    StyledRect {
                                        variant: "focus"
                                        hovered: liveFileBtn.containsMouse
                                        implicitWidth: liveFileTxt.implicitWidth + 18
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: liveFileTxt
                                            anchors.centerIn: parent
                                            text: "Pick Video…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.accentText
                                        }

                                        MouseArea {
                                            id: liveFileBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.openBrowseDialog("liveFile")
                                        }
                                    }

                                    StyledRect {
                                        visible: win.configStore && win.configStore.liveWallpaperDir !== ""
                                        variant: "internal"
                                        hovered: resetLiveDirBtn.containsMouse
                                        implicitWidth: resetLiveDirTxt.implicitWidth + 14
                                        implicitHeight: 32
                                        radius: 9

                                        Text {
                                            id: resetLiveDirTxt
                                            anchors.centerIn: parent
                                            text: "Default"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: Tokens.subtext0
                                        }

                                        MouseArea {
                                            id: resetLiveDirBtn
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (win.configStore) {
                                                    win.configStore.setLiveWallpaperDir("");
                                                    win.scanVideoWallpapers();
                                                }
                                            }
                                        }
                                    }
                                }

                                Text {
                                    visible: win.videoWallpapers.length === 0
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    text: "No .mp4, .webm, or .mkv video loops found in the selected folder. Pick a folder or video file above."
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.subtext0
                                }

                                GridLayout {
                                    visible: win.videoWallpapers.length > 0
                                    Layout.fillWidth: true
                                    columns: 3
                                    columnSpacing: Tokens.spaceSm
                                    rowSpacing: Tokens.spaceSm

                                    Repeater {
                                        model: win.videoWallpapers

                                        delegate: Rectangle {
                                            id: vidTile
                                            required property var modelData
                                            readonly property bool isCurrent: win.configStore
                                                                             && win.configStore.liveWallpaperPath === vidTile.modelData.path
                                            Layout.fillWidth: true
                                            implicitHeight: 88
                                            radius: 10
                                            color: Tokens.surface0
                                            border.width: vidTile.isCurrent ? 2 : 1
                                            border.color: vidTile.isCurrent ? Tokens.accentMauve : Tokens.rimHighlight
                                            clip: true

                                            Image {
                                                anchors.fill: parent
                                                anchors.margins: vidTile.isCurrent ? 2 : 0
                                                source: vidTile.modelData.thumb !== "" ? ("file://" + vidTile.modelData.thumb) : ""
                                                fillMode: Image.PreserveAspectCrop
                                                visible: vidTile.modelData.thumb !== ""
                                                asynchronous: true
                                                sourceSize.width: 240
                                                sourceSize.height: 140
                                            }

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: "video"
                                                size: 24
                                                color: vidTile.isCurrent ? Tokens.accentMauve : Tokens.subtext0
                                                visible: vidTile.modelData.thumb === ""
                                            }

                                            // LIVE badge
                                            Rectangle {
                                                anchors.top: parent.top
                                                anchors.right: parent.right
                                                anchors.margins: 5
                                                implicitWidth: liveBadgeTxt.implicitWidth + 10
                                                implicitHeight: 16
                                                radius: 6
                                                color: "#cc11111b"
                                                border.width: 1
                                                border.color: vidTile.isCurrent ? Tokens.accentMauve : "#33ffffff"

                                                Text {
                                                    id: liveBadgeTxt
                                                    anchors.centerIn: parent
                                                    text: "LIVE"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 8
                                                    font.weight: Font.Bold
                                                    color: vidTile.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                height: 22
                                                color: "#aa11111b"

                                                Text {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 6
                                                    anchors.rightMargin: 6
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: vidTile.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 10
                                                    font.weight: vidTile.isCurrent ? Font.DemiBold : Font.Normal
                                                    color: vidTile.isCurrent ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    livePathField.text = vidTile.modelData.path;
                                                    if (win.configStore) {
                                                        win.configStore.applyLiveWallpaper(vidTile.modelData.path);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    StyledRect {
                                        Layout.fillWidth: true
                                        implicitHeight: 36
                                        variant: "internal"
                                        radius: 10

                                        TextField {
                                            id: livePathField
                                            anchors.fill: parent
                                            leftPadding: 10
                                            rightPadding: 10
                                            text: win.configStore ? win.configStore.liveWallpaperPath : ""
                                            placeholderText: "/home/hell/Videos/wallpaper.mp4"
                                            placeholderTextColor: Tokens.overlay0
                                            color: Tokens.text
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 11
                                            background: Item {}
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: applyLiveLabel.implicitWidth + 24
                                        implicitHeight: 36
                                        radius: 10
                                        color: applyLiveMouse.containsMouse ? Tokens.accentMauve : Tokens.accentBlue
                                        opacity: livePathField.text.trim() !== "" ? 1.0 : 0.5

                                        Text {
                                            id: applyLiveLabel
                                            anchors.centerIn: parent
                                            text: "Apply Live Wallpaper"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.DemiBold
                                            color: Tokens.base
                                        }

                                        MouseArea {
                                            id: applyLiveMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const p = livePathField.text.trim();
                                                if (p !== "" && win.configStore) {
                                                    win.configStore.applyLiveWallpaper(p);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsCard {
                                visible: win.matchesSearch("background", "weather location city udaipur jaipur lat lon forecast")
                                         || win.matchesSearch("general", "weather location city udaipur forecast")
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
                                                    "sh", "-c",
                                                    "quickshell ipc -p \"$HOME/projects/ai-native-shell/shell/shell.qml\" call shell toggleWidgetEditMode"
                                                ]);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: 132
                                        implicitHeight: 34
                                        radius: 10
                                        color: resetDesktopMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07)
                                        border.color: Qt.rgba(1, 1, 1, 0.18)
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
                                                    "sh", "-c",
                                                    "quickshell ipc -p \"$HOME/projects/ai-native-shell/shell/shell.qml\" call shell resetDesktopLayouts"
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

                            // 5. PERSONALISATION -> THEMING SUB-TAB
                            SettingsCard {
                                visible: win.matchesSearch("personalisation", "personalisation theming themes mokka ryoku nord glass opacity rounding blur hyprland", "theming")
                                title: "Theme Presets & Surface Optics"
                                subtitle: "Live frosted-glass opacity and compositor blur/rounding"

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Repeater {
                                        model: [
                                            { id: "mokka",      name: "Mokka Mauve", accent: "#cba6f7", bg: "#1e1e2e", sub: "#b4befe" },
                                            { id: "ryoku-noir", name: "Ryoku Noir",  accent: "#f25623", bg: "#141416", sub: "#ff7849" },
                                            { id: "nord-slate", name: "Nord Slate",  accent: "#88c0d0", bg: "#222834", sub: "#81a1c1" }
                                        ]

                                        delegate: Rectangle {
                                            id: swatchCard
                                            required property var modelData
                                            readonly property bool selected: Tokens.themePreset === swatchCard.modelData.id
                                            Layout.fillWidth: true
                                            implicitHeight: 74
                                            radius: 12
                                            color: swatchCard.selected ? Tokens.pillHover : Tokens.glassRecessed
                                            border.width: swatchCard.selected ? 1.5 : 1
                                            border.color: swatchCard.selected ? Tokens.accentMauve : Tokens.rimHighlight

                                            ColumnLayout {
                                                anchors.fill: parent
                                                anchors.margins: Tokens.spaceSm
                                                spacing: 6

                                                Row {
                                                    spacing: 5
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.bg; border.width: 1; border.color: "#44ffffff" }
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.accent }
                                                    Rectangle { width: 16; height: 16; radius: 8; color: swatchCard.modelData.sub }
                                                }

                                                Text {
                                                    text: swatchCard.modelData.name
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    font.weight: swatchCard.selected ? Font.Bold : Font.Medium
                                                    color: swatchCard.selected ? Tokens.accentMauve : Tokens.text
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (win.configStore) {
                                                        win.configStore.themePreset = swatchCard.modelData.id;
                                                        win.configStore.saveConfig();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Glass Opacity"
                                    description: "Translucent surface tint before Hyprland backdrop blur"
                                    from: 0.30
                                    to: 0.95
                                    stepSize: 0.02
                                    decimals: 2
                                    value: win.configStore ? win.configStore.glassOpacity : 0.62
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.glassOpacity = v;
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Window Corner Rounding"
                                    description: "Live Hyprland decoration:rounding"
                                    from: 0
                                    to: 24
                                    stepSize: 1
                                    suffix: "px"
                                    value: win.configStore ? win.configStore.windowRounding : 13
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.windowRounding = Math.round(v);
                                            win.configStore.applyHyprDecoration();
                                            win.configStore.scheduleSave();
                                        }
                                    }
                                }

                                SettingsSliderRow {
                                    label: "Compositor Blur Radius"
                                    description: "Live Hyprland decoration:blur:size"
                                    from: 1
                                    to: 20
                                    stepSize: 1
                                    value: win.configStore ? win.configStore.blurSize : 9
                                    onValueEdited: function(v) {
                                        if (win.configStore) {
                                            win.configStore.blurSize = Math.round(v);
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
                                visible: win.matchesSearch("interface", "interface traffic lights close minimize maximize dock dodge icon size notifications timeout sound chime osd")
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
                                externalSearchQuery: win.searchQuery
                                onVisibleChanged: {
                                    if (visible && shortcutsTab.shortcuts.length === 0) {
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

                            // 7. SERVICES & AI TAB
                            SettingsCard {
                                visible: win.matchesSearch("ai", "services ai robot assistant ollama gemini anthropic openai memory privacy strictness approval schedule dock pill")
                                title: "AI Robot & System Services"
                                subtitle: "Zero-idle-RAM Pydantic AI V2 Dock Pill, provider routing, privacy & 4-tier approvals"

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
                                    label: "Pause AI Persistent Memory"
                                    description: "Stop reading/writing ~/.local/share/sidr/USER.md & MEMORY.md cleanly"
                                    iconName: "lock"
                                    checked: win.configStore ? win.configStore.aiMemoryPaused : false
                                    onToggled: function(val) {
                                        if (win.configStore) {
                                            win.configStore.aiMemoryPaused = val;
                                            win.configStore.saveConfig();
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
                                            onEditingFinished: {
                                                if (win.configStore) {
                                                    win.configStore.aiModel = text.trim();
                                                    win.configStore.saveConfig();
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
                                                "\"$HOME/projects/ai-native-shell/scripts/sidr\" hooks install >/dev/null && notify-send \"Sidr AI\" \"Installed Claude Code, Gemini CLI, OpenCode & Shell hooks\""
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
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Generate 0-RAM Daily Timer"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: schedMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "sh", "-c",
                                                "\"$HOME/projects/ai-native-shell/scripts/sidr\" schedule-template --name daily-brief --calendar daily --prompt \"system status\" --enable >/dev/null && notify-send \"Sidr AI\" \"Enabled sidr-ai-daily-brief.timer via systemd --user\""
                                            ])
                                        }
                                    }
                                }

                                // OmniRoute Local AI Gateway Manager (Install / Start / Dashboard)
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: omniCol.implicitHeight + Tokens.spaceMd * 2
                                    radius: 12
                                    color: Qt.rgba(1, 1, 1, 0.04)
                                    border.color: win.omnirouteRunning ? Qt.rgba(0.204, 0.831, 0.600, 0.35) : Qt.rgba(1, 1, 1, 0.06)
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
                                                color: win.omnirouteRunning ? "#34D399" : (win.omnirouteInstalled ? "#F5A524" : "#6B7079")
                                            }

                                            Text {
                                                text: "OmniRoute Gateway (localhost:20128)"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: Tokens.fontSizeSm
                                                font.weight: Font.DemiBold
                                                color: "#F5F6F8"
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
                                                color: win.omnirouteRunning ? "#34D399" : "#9EA4AE"
                                            }
                                        }

                                        Text {
                                            text: "Unified multi-provider OpenAI gateway & dashboard at http://127.0.0.1:20128/v1"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: "#8E939C"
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
                                                       ? (omniInstMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.07))
                                                       : (omniInstMouse.containsMouse ? "#FFFFFF" : "#F5F6F8")

                                                Text {
                                                    id: omniInstLbl
                                                    anchors.centerIn: parent
                                                    text: win.omnirouteInstalled ? "Re-Setup / Update" : "Install & Set Up OmniRoute"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.DemiBold
                                                    color: win.omnirouteInstalled ? "#F5F6F8" : "#0B0C0E"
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
                                                       : (omniSvcMouse.containsMouse ? "#FFFFFF" : "#F5F6F8")

                                                Text {
                                                    id: omniSvcLbl
                                                    anchors.centerIn: parent
                                                    text: win.omnirouteRunning ? "Stop Service" : "Start Service"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.DemiBold
                                                    color: win.omnirouteRunning ? "#FCA5A5" : "#0B0C0E"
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
                                                color: omniDashMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.07)

                                                Text {
                                                    id: omniDashLbl
                                                    anchors.centerIn: parent
                                                    text: "Open Dashboard ↗"
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    color: "#F5F6F8"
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
                                                    onClicked: Quickshell.execDetached([
                                                        "sh", "-c",
                                                        "rm -f \"$HOME/.local/share/sidr/MEMORY.md\" && notify-send \"Sidr AI\" \"Cleared ~/.local/share/sidr/MEMORY.md\""
                                                    ])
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

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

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
                                            onClicked: {
                                                win.hide();
                                                win.wifiRequested();
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: clipClearMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "clipboard"; size: 14; color: Tokens.text }
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Clear Clipboard History"; font.family: Tokens.fontSans; font.pixelSize: Tokens.fontSizeXs; font.weight: Font.Medium; color: Tokens.text }
                                        }

                                        MouseArea {
                                            id: clipClearMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached(["sh", "-c", "python3 \"$HOME/.config/hypr/scripts/sidr-clipboard.py\" --clear; cliphist wipe && wl-copy -c && rm -rf \"$HOME/.cache/ai-native-shell/clip-videos\" \"$HOME/.cache/ai-native-shell/clip-thumbs\""])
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
                                    border.color: Qt.rgba(1, 1, 1, 0.06)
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
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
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
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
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
                                                "bash \"$HOME/projects/ai-native-shell/scripts/setup-binfmt.sh\"; echo; read -n 1 -s -r -p 'Press any key to close...'"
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
                                            color: "#FCA5A5"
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
                                            border.color: Qt.rgba(1, 1, 1, 0.05)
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
                                                        color: "#FCA5A5"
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

                            // 8. ADVANCED TAB
                            SettingsCard {
                                visible: win.matchesSearch("advanced", "advanced potato reduced motion reload quickshell hyprland reset defaults backup")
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
                                        color: reloadQsMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06)
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Quickshell"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: "#F5F6F8"
                                        }

                                        MouseArea {
                                            id: reloadQsMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.hide();
                                                Quickshell.reload(false);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: reloadHyprMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06)
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Reload Hyprland"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: "#F5F6F8"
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
                                            color: "#FCA5A5"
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
                                visible: win.matchesSearch("advanced", "advanced doctor cache maintenance paths logs config audit")
                                title: "Maintenance, Cache & Config Paths"
                                subtitle: "Clear cached wallpaper thumbnails and inspect configuration locations"

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text { text: "Shell Config: ~/.config/ai-native-shell/config.json"; font.family: Tokens.fontMono; font.pixelSize: 11; color: "#9EA4AE" }
                                    Text { text: "AI Audit Log: ~/.local/share/sidr/audit.jsonl"; font.family: Tokens.fontMono; font.pixelSize: 11; color: "#9EA4AE" }
                                    Text { text: "Secrets File: ~/.config/sidr/secrets.env (chmod 600)"; font.family: Tokens.fontMono; font.pixelSize: 11; color: "#9EA4AE" }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: doctorMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06)
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Run Doctor Check"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: "#F5F6F8"
                                        }

                                        MouseArea {
                                            id: doctorMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "kitty", "--title", "Sidr Doctor", "-e", "bash", "-c",
                                                "bash \"$HOME/projects/ai-native-shell/scripts/doctor.sh\"; echo; read -n 1 -s -r -p 'Press any key to close...'"
                                            ])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 10
                                        color: cacheClrMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06)
                                        border.color: Qt.rgba(1, 1, 1, 0.06)
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Clear Preview Cache"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            font.weight: Font.Medium
                                            color: "#F5F6F8"
                                        }

                                        MouseArea {
                                            id: cacheClrMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Quickshell.execDetached([
                                                "sh", "-c",
                                                "rm -rf \"$HOME/.cache/ai-native-shell/video-thumbs\" \"$HOME/.cache/ai-native-shell/spotlight-thumbs\" && notify-send \"Sidr\" \"Cleared preview caches\""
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
                        color: "#1B1E28"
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
                                color: lockscreenCustomPanel.saveFailed ? "#FCA5A5" : "#F5F6F8"
                            }

                            Rectangle {
                                implicitWidth: discardLsLbl.implicitWidth + 20
                                implicitHeight: 30
                                radius: 8
                                color: discardLsMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                                border.color: Qt.rgba(1, 1, 1, 0.10)
                                border.width: 1

                                Text {
                                    id: discardLsLbl
                                    anchors.centerIn: parent
                                    text: "Discard"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: "#D1D5DB"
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
