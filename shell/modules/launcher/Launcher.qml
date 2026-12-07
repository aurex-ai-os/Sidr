pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../../themes"
import "../../components"
import "../dock"
import "SpotlightEngine.js" as Spotlight
import "EmojiData.js" as EmojiCatalog

PanelWindow {
    id: launcher

    property var configStore: null

    property bool open: false
    property int selectedIndex: 0
    property string query: ""
    property string browseMode: ""       // "" (collapsed pill) | "apps" | "files" | "actions" | "clipboard"
    property string activeScope: ""      // "" | "files" | "settings" | "bookmarks" | "clipboard" | "ai"
    property string appCategory: "All"   // "All" | "Productivity" | "Dev" | "Media" | "Web" | "System"
    property string fileSortBy: "relevance" // "relevance" | "modified" | "name" | "size"
    property string clipCategory: "All"  // "All" | "Text" | "Images"
    property string emojiCategory: "All" // "All" | "Recent" | "Smileys" | ...
    property bool quickLookOpen: false
    property bool listNavigated: false
    property bool ctrlHeld: false
    property string toastText: ""
    property bool _typingPulse: false
    property real _pointerLookX: 0.0
    property real _pointerLookY: 0.0
    property bool _pointerTracked: false

    // Web App installer state (0 MB idle RAM; fetched on demand)
    property var installedWebApps: []
    property var installedWebAppsMap: ({})
    property var removedWebAppSlugs: ({})
    property string webAppCustomName: ""
    property bool webAppEditingName: false
    property bool webAppBusy: false

    // Persistent frequency, routine & query history (~/.local/share/sidr/launcher-state.json)
    property var appFrequency: ({})
    property var routineFreq: ({})
    property var customQuickKeys: ({})
    property var recentQueries: []
    property var recentEmojis: []
    property int historyCursor: -1

    // Async backend results (populated only while expanded / active)
    property var fileResults: []
    property bool filesLoading: false
    property string filesBackend: ""
    property var webResults: []
    property bool webLoading: false
    property string webResultsQuery: ""
    property var clipboardItems: []
    property var bookmarkItems: []
    property var keybindItems: []
    property var quickLookData: null
    property bool quickLookLoading: false
    property var dictResult: null
    property bool dictLoading: false
    property var fxRates: ({ "USD": 1.0, "INR": 84.5, "EUR": 0.92, "GBP": 0.79, "JPY": 152.0, "CAD": 1.39, "AUD": 1.53, "CHF": 0.88, "CNY": 7.24, "SGD": 1.34, "AED": 3.6725, "KRW": 1390.0, "BRL": 5.8, "MXN": 20.3 })
    property string fxSource: "Offline defaults"
    property real fxFetchedAt: 0

    signal lockRequested()
    signal overviewRequested()
    signal displayModeRequested()
    signal kdeConnectRequested()
    signal bluetoothRequested()
    signal parcelRequested()
    signal settingsTabRequested(string tabId)
    signal captureRegionRequested()
    signal ocrRequested()
    signal aiAskRequested(string promptText)
    signal webAppChanged()

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string scriptsDir: homeDir + "/.config/hypr/scripts"
    readonly property string hybridRunBin: homeDir + "/projects/ai-native-shell/bin/hybrid-run"
    readonly property string sidrWebappBin: homeDir + "/projects/ai-native-shell/bin/sidr-webapp"
    readonly property string sidrLaunchWebappBin: homeDir + "/projects/ai-native-shell/bin/sidr-launch-webapp"
    readonly property string statePath: homeDir + "/.local/share/sidr/launcher-state.json"

    // Config flags with safe defaults
    readonly property bool cfgAppsEnabled: configStore ? configStore.spotlightAppsEnabled : true
    readonly property bool cfgFilesEnabled: configStore ? configStore.spotlightFilesEnabled : true
    readonly property bool cfgClipboardEnabled: configStore ? configStore.spotlightClipboardEnabled : true
    readonly property bool cfgActionsEnabled: configStore ? configStore.spotlightActionsEnabled : true
    readonly property bool cfgSettingsEnabled: configStore ? configStore.spotlightSettingsEnabled : true
    readonly property bool cfgBookmarksEnabled: configStore ? configStore.spotlightBookmarksEnabled : true
    readonly property bool cfgWebEnabled: configStore ? configStore.spotlightWebEnabled : true
    readonly property bool cfgClipHistoryEnabled: configStore ? configStore.clipboardHistoryEnabled : true
    readonly property var cfgExcludedDirs: configStore && configStore.spotlightExcludedDirs ? configStore.spotlightExcludedDirs : [".git", "node_modules", ".cache", ".ssh"]

    readonly property string trimmedQuery: launcher.query.trim()
    readonly property var parsedMeta: Spotlight.parseQueryMeta(launcher.query)
    readonly property string legacyPrefixMode: {
        if (launcher.activeScope !== "") return "";
        const q = launcher.query.replace(/^\s+/, "");
        const ql = q.toLowerCase();
        if (ql.startsWith("@") || ql.startsWith("ai:") || ql.startsWith("/ai")) return "ai";
        if (q.startsWith(">")) return "shell";
        if (q.startsWith(":")) return "clipboard";
        if (q.startsWith("<")) return "keybinds";
        return "";
    }

    readonly property string effectiveMode: {
        if (launcher.legacyPrefixMode !== "") return launcher.legacyPrefixMode;
        if (launcher.activeScope !== "") return launcher.activeScope;
        if (launcher.parsedMeta.shortcutMode !== "") return launcher.parsedMeta.shortcutMode;
        if (launcher.parsedMeta.needsFiles && launcher.browseMode === "") return "files";
        if (launcher.parsedMeta.kindFilter === "app" || launcher.parsedMeta.kindFilter === "application") return "apps";
        return launcher.browseMode;
    }

    readonly property string activeMode: launcher.effectiveMode

    // Sidr Scout Buddy animation state reactive to every search type & launcher action
    readonly property string buddyState: {
        const mode = launcher.effectiveMode;
        const asyncBusy = launcher.filesLoading || launcher.webLoading || launcher.dictLoading;
        if (mode === "ai") return "thinking";
        if (mode === "shell") return "tool";
        if (asyncBusy || launcher._typingPulse) return "searching";
        if (launcher.instantHero !== null || (launcher.dictLookupWord !== "" && launcher.dictResult && launcher.dictResult.found)) return "done";
        if (launcher.expanded
            && launcher.displayedResults.length === 0
            && !asyncBusy
            && launcher.trimmedQuery.length >= 2) {
            return "error";
        }
        if (mode === "settings" || mode === "keybinds" || mode === "actions") return "question";
        if (mode === "files" || mode === "web" || mode === "webapp" || mode === "clipboard" || mode === "bookmarks") return "tool";
        if (mode === "emoji" || (launcher.trimmedQuery !== "" && launcher.displayedResults.length > 0)) return "done";
        return "idle";
    }

    readonly property string buddyToolName: {
        const mode = launcher.effectiveMode;
        if (mode === "shell") return "run_shell";
        if (mode === "files" || launcher.filesLoading) return "search";
        if (mode === "web" || mode === "webapp" || mode === "bookmarks" || launcher.webLoading) return "web";
        if (mode === "clipboard" || mode === "emoji") return "edit";
        if (launcher.dictLoading) return "search";
        return "";
    }

    readonly property real buddyBusyLevel: (launcher.filesLoading || launcher.webLoading || launcher.dictLoading || launcher.effectiveMode === "ai") ? 0.85 : 0.0

    // Core macOS Tahoe expansion trigger: stays compact floating pill until query, browse mode, scope, or chip is active
    readonly property bool expanded: launcher.trimmedQuery !== ""
        || launcher.browseMode !== ""
        || launcher.activeScope !== ""
        || launcher.parsedMeta.chips.length > 0

    readonly property var scopeDescriptor: {
        const map = {
            "files":     { label: "Files",     color: Tokens.accentBlue,     icon: "folder" },
            "settings":  { label: "Settings",  color: Tokens.teal,           icon: "settings" },
            "bookmarks": { label: "Bookmarks", color: Tokens.yellow,         icon: "lens" },
            "clipboard": { label: "Clipboard", color: Tokens.accentMauve,    icon: "clipboard" },
            "emoji":     { label: "Emoji",     color: Tokens.yellow,         icon: "emoji" },
            "ai":        { label: "Ask AI",    color: Tokens.accentLavender, icon: "sparkles" }
        };
        return map[launcher.activeScope] || null;
    }

    readonly property string scopeAutocompleteHint: {
        if (launcher.activeScope !== "") return "";
        const t = launcher.trimmedQuery.toLowerCase();
        if (t === "files" || t === "file") return "Tab ⇥ Files";
        if (t === "settings" || t === "setting") return "Tab ⇥ Settings";
        if (t === "bookmarks" || t === "bookmark") return "Tab ⇥ Bookmarks";
        if (t === "clipboard" || t === "clip") return "Tab ⇥ Clipboard";
        if (t === "emoji" || t === "emojis") return "Tab ⇥ Emoji";
        if (t === "ask ai" || t === "ai") return "Tab ⇥ Ask AI";
        return "";
    }

    // Instant Calculator & Unit/Currency Evaluation (< 1ms)
    readonly property var instantHero: {
        if (launcher.effectiveMode === "clipboard" || launcher.effectiveMode === "emoji" || launcher.effectiveMode === "keybinds" || launcher.effectiveMode === "shell" || launcher.effectiveMode === "ai")
            return null;
        const q = launcher.parsedMeta.freeText;
        if (!q || q.length < 2) return null;
        const conv = Spotlight.evaluateConversion(q, launcher.fxRates, launcher.fxSource);
        if (conv) return conv;
        return Spotlight.evaluateMath(q);
    }

    readonly property string dictLookupWord: {
        if (launcher.effectiveMode === "clipboard" || launcher.effectiveMode === "keybinds" || launcher.effectiveMode === "shell" || launcher.effectiveMode === "ai")
            return "";
        const m = launcher.trimmedQuery.match(/^(?:define|definition|def)\s+([a-zA-Z-]{2,32})$/i);
        return m ? m[1].toLowerCase() : "";
    }

    readonly property var webAppCandidate: {
        if (launcher.instantHero) return null;
        const mode = launcher.effectiveMode;
        if (mode === "clipboard" || mode === "keybinds" || mode === "shell" || mode === "ai" || mode === "settings" || mode === "bookmarks")
            return null;
        return Spotlight.looksLikeWebAppQuery(launcher.query, launcher.parsedMeta);
    }

    // Settings Index Items
    readonly property var settingsIndex: [
        { title: "Quick Settings",          subtitle: "Dashboard overview, quick toggles & layout", tabId: "quick",      keywords: "quick dashboard overview toggles" },
        { title: "General Preferences",     subtitle: "Shell startup, defaults & behavior",         tabId: "general",    keywords: "general startup clock format" },
        { title: "Top Panel & Bar",         subtitle: "Menu bar height, widgets & Dynamic Notch",   tabId: "bar",        keywords: "panel bar notch clock battery" },
        { title: "Personalisation: Theming",     subtitle: "Palettes, glass opacity, blur & motion",     tabId: "themes",      keywords: "personalisation theme dark glass accent color blur reduced motion" },
        { title: "Personalisation: Wallpaper",   subtitle: "Static & live mpvpaper wallpapers",         tabId: "wallpaper",   keywords: "personalisation wallpaper background video image" },
        { title: "Personalisation: Lock Screen", subtitle: "Clock, layout editor, visualizer & lock wallpaper", tabId: "lockscreen", keywords: "personalisation lockscreen lock screen clock visualizer wallpaper" },
        { title: "Desktop & Widgets",            subtitle: "Desktop icons, stacks, widgets & weather",  tabId: "background",  keywords: "desktop icons stacks widgets weather background" },
        { title: "Interface & Dock",        subtitle: "Traffic lights, dock dodge, icon size & OSD", tabId: "interface", keywords: "dock traffic lights osd notifications" },
        { title: "Keyboard Shortcuts",      subtitle: "List, edit, add & delete desktop shortcuts",  tabId: "shortcuts",   keywords: "shortcuts keybinds hotkeys keys keyboard edit delete" },
        { title: "Controllers & Gamepad",   subtitle: "Auto-sync Xbox, PS5, Switch & generic pads", tabId: "controllers", keywords: "controller gamepad joystick xbox ps5 dualsense switch gta minecraft deadzone remap" },
        { title: "Scout & Search",          subtitle: "Categories, excluded folders & clipboard",   tabId: "spotlight",  keywords: "scout spotlight search launcher excluded clipboard" },
        { title: "Services & AI",           subtitle: "Audio, Bluetooth, AI & clipboard wipe",      tabId: "ai",         keywords: "services ai audio bluetooth cliphist" },
        { title: "Advanced & Performance",  subtitle: "Potato-PC mode, reduced motion & reset",     tabId: "advanced",   keywords: "advanced potato performance motion lock" },
        { title: "Updates & GitHub Sync",   subtitle: "Check GitHub releases, commits & install updates", tabId: "updates", keywords: "update updates github release upgrade version sync" },
        { title: "About Sidr",              subtitle: "Build info & desktop stack",                 tabId: "about",      keywords: "about version sidr" }
    ]

    // Built-in Quick Actions Library with macOS Tahoe 2-letter Quick Keys
    readonly property var quickActionsCatalog: [
        { id: "lock",        qk: "lk", title: "Lock Screen",                subtitle: "Engage Liquid Glass PAM lock screen",          category: "System",      iconName: "lock",      keywords: "lock sleep suspend security" },
        { id: "overview",    qk: "mc", title: "Mission Control",            subtitle: "Open workspace & window overview",             category: "System",      iconName: "window",    keywords: "mission control expose workspaces windows" },
        { id: "displaymode", qk: "dm", title: "Display Projection Mode",    subtitle: "Switch Primary, Mirror, Extend or External",   category: "Display",     iconName: "monitor",   keywords: "display monitor mirror extend external projection super p" },
        { id: "kdeconnect",  qk: "kc", title: "KDE Connect Phone",          subtitle: "Ping, ring, battery & share files with phone", category: "System",      iconName: "kdeconnect", keywords: "kde connect phone android ping ring share battery" },
        { id: "bluetooth",   qk: "bt", title: "Bluetooth Devices",          subtitle: "Pair, connect & check device battery levels",  category: "System",      iconName: "bluetooth", keywords: "bluetooth headphones speaker battery pair connect" },
        { id: "parcel",      qk: "pk", title: "Parcel Package Manager",     subtitle: "Check Arch updates, search & install packages", category: "System",     iconName: "sliders",   keywords: "parcel pacman aur updates packages install remove arch" },
        { id: "nightlight",  qk: "nl", title: "Toggle Night Light",         subtitle: (launcher.configStore && launcher.configStore.nightLightEnabled) ? "Currently On (4200K) — Click to disable" : "Warm 4200K evening display filter", category: "Display", iconName: "moon", keywords: "night light blue light hyprsunset redshift" },
        { id: "potato",      qk: "pp", title: "Toggle Potato-PC Mode",      subtitle: (launcher.configStore && launcher.configStore.potatoMode) ? "Currently On (Zero-cost FX) — Disable" : "Disable heavy blur & animations cleanly", category: "Performance", iconName: "sliders", keywords: "potato performance reduced motion fx low spec" },
        { id: "reload",      qk: "rs", title: "Reload Shell",               subtitle: "Restart Quickshell daemon seamlessly",         category: "Shell",       iconName: "sidr",      keywords: "reload restart quickshell sidr refresh" },
        { id: "colorpicker", qk: "cp", title: "Pick Screen Color",          subtitle: "Sample pixel hex color via hyprpicker",        category: "Capture",     iconName: "palette",   keywords: "color picker eyedropper hex hyprpicker" },
        { id: "screenshot",  qk: "ss", title: "Screenshot Region",          subtitle: "Capture screen region with annotation",        category: "Capture",     iconName: "region",    keywords: "screenshot snip capture grim slurp" },
        { id: "ocr",         qk: "oc", title: "OCR Screen Text",            subtitle: "Extract text from screen region to clipboard", category: "Capture",     iconName: "scan-text", keywords: "ocr extract text tesseract lens" },
        { id: "trash",       qk: "et", title: "Empty Trash",                subtitle: "Permanently remove files from XDG Trash",      category: "System",      iconName: "close",     keywords: "empty trash bin clean" },
        { id: "tr_upper",    qk: "up", title: "Clipboard -> UPPERCASE",     subtitle: "Convert clipboard text to uppercase",          category: "Transform",   iconName: "clipboard", keywords: "uppercase caps text transform clipboard" },
        { id: "tr_lower",    qk: "lo", title: "Clipboard -> lowercase",     subtitle: "Convert clipboard text to lowercase",          category: "Transform",   iconName: "clipboard", keywords: "lowercase small text transform clipboard" },
        { id: "tr_title",    qk: "ti", title: "Clipboard -> Title Case",    subtitle: "Capitalize each word in clipboard",            category: "Transform",   iconName: "clipboard", keywords: "title case capitalize text transform" },
        { id: "tr_b64enc",   qk: "be", title: "Clipboard -> Base64 Encode", subtitle: "Encode current clipboard text to Base64",      category: "Transform",   iconName: "clipboard", keywords: "base64 encode clipboard" },
        { id: "tr_b64dec",   qk: "bd", title: "Clipboard -> Base64 Decode", subtitle: "Decode Base64 text in clipboard",            category: "Transform",   iconName: "clipboard", keywords: "base64 decode clipboard" },
        { id: "tr_urlenc",   qk: "ue", title: "Clipboard -> URL Encode",    subtitle: "Percent-encode clipboard text for URLs",       category: "Transform",   iconName: "clipboard", keywords: "url encode percent escape" },
        { id: "tr_urldec",   qk: "ud", title: "Clipboard -> URL Decode",    subtitle: "Decode URL-encoded clipboard text",            category: "Transform",   iconName: "clipboard", keywords: "url decode unescape" },
        { id: "tr_wc",       qk: "wc", title: "Clipboard Word Count",       subtitle: "Count words, lines & characters in clipboard", category: "Transform",   iconName: "info",      keywords: "word count character line length wc" }
    ]

    function rgbaTint(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }

    function actionQuickKey(actionObj) {
        if (!actionObj) return "";
        if (launcher.customQuickKeys && launcher.customQuickKeys[actionObj.id])
            return String(launcher.customQuickKeys[actionObj.id]).toLowerCase();
        return (actionObj.qk || "").toLowerCase();
    }

    function isSidrApp(entry) {
        if (!entry) return false;
        const id = (entry.id || "").toLowerCase();
        const name = (entry.name || "").toLowerCase();
        return id === "sidr-settings" || id === "sidr-settings.desktop" || name === "sidr settings"
               || id === "sidr-store" || id === "sidr-store.desktop" || name === "sidr store";
    }

    function appCategoryMatches(entry, wantedCat) {
        if (!wantedCat || wantedCat === "All") return true;
        const cats = Array.isArray(entry.categories) ? entry.categories.join(" ").toLowerCase() : "";
        if (wantedCat === "Dev") return /development|ide|debugger|revisioncontrol/.test(cats);
        if (wantedCat === "Media") return /audiovideo|audio|video|music|graphics|photography/.test(cats);
        if (wantedCat === "Web") return /network|webbrowser|email|chat/.test(cats);
        if (wantedCat === "Productivity") return /office|utility|texteditor|education/.test(cats);
        if (wantedCat === "System") return /system|settings|monitor|package/.test(cats);
        return true;
    }

    function appDisplayCategory(entry) {
        const cats = Array.isArray(entry.categories) ? entry.categories.join(" ").toLowerCase() : "";
        if (/network|webbrowser/.test(cats)) return "Web";
        if (/development|ide/.test(cats)) return "Dev";
        if (/audiovideo|audio|video|graphics/.test(cats)) return "Media";
        if (/office|texteditor/.test(cats)) return "Productivity";
        if (/system|settings/.test(cats)) return "System";
        return "App";
    }

    function matchApps(meta, limit, catFilter) {
        const raw = DesktopEntries.applications ? DesktopEntries.applications.values : [];
        const q = (meta.freeText || "").toLowerCase();
        const bucket = Spotlight.currentRoutineBucket();
        const routineMap = (launcher.routineFreq && launcher.routineFreq[bucket]) ? launcher.routineFreq[bucket] : {};
        const scored = [];
        const seenIds = {};

        for (let i = 0; i < raw.length; i++) {
            const entry = raw[i];
            if (!entry || entry.noDisplay) continue;
            if (!launcher.appCategoryMatches(entry, catFilter)) continue;

            const id = entry.id || entry.name || "";
            const cleanId = String(id).replace(/\.desktop$/i, "");
            if (cleanId.startsWith("sidr-webapp-")) {
                const slugPart = cleanId.slice("sidr-webapp-".length);
                if (launcher.removedWebAppSlugs && launcher.removedWebAppSlugs[slugPart]) continue;
            }
            seenIds[cleanId] = true;

            const wa = (launcher.installedWebAppsMap && launcher.installedWebAppsMap[cleanId]) ? launcher.installedWebAppsMap[cleanId] : null;
            const name = entry.name || "Unknown";
            const generic = entry.genericName || "";
            const comment = entry.comment || "";
            const keywords = Array.isArray(entry.keywords) ? entry.keywords.join(" ") : "";
            const cats = Array.isArray(entry.categories) ? entry.categories.join(" ") : "";
            const hay = name + " " + generic + " " + comment + " " + keywords + " " + id + " " + cats + (wa ? (" webapp " + wa.url + " " + wa.slug) : "");

            if (!Spotlight.matchesBooleanHaystack(hay, meta)) continue;

            const freq = Number((launcher.appFrequency && launcher.appFrequency[id]) || 0);
            const rFreq = Number(routineMap[id] || 0);
            let sc = Spotlight.computeItemScore(name, hay, q, freq, rFreq, false);
            if (q.length >= 2 && launcher.isSidrApp(entry)) sc -= 60;

            scored.push({ entry: entry, score: sc, freq: freq, id: id, wa: wa });
        }

        // Include newly installed Web Apps immediately before DesktopEntries refreshes
        if (!catFilter || catFilter === "All" || catFilter === "Web") {
            const waList = launcher.installedWebApps || [];
            for (let k = 0; k < waList.length; k++) {
                const wa = waList[k];
                const expectedId = "sidr-webapp-" + wa.slug;
                if (seenIds[expectedId]) continue;
                if (launcher.removedWebAppSlugs && launcher.removedWebAppSlugs[wa.slug]) continue;
                const hay = wa.name + " " + wa.url + " " + wa.slug + " webapp";
                if (!Spotlight.matchesBooleanHaystack(hay, meta)) continue;
                const sc = Spotlight.computeItemScore(wa.name, hay, q, 0, 0, false);
                scored.push({ entry: null, score: sc, freq: 0, id: expectedId, wa: wa });
            }
        }

        scored.sort(function(a, b) {
            const aName = a.entry ? (a.entry.name || "") : (a.wa ? a.wa.name : "");
            const bName = b.entry ? (b.entry.name || "") : (b.wa ? b.wa.name : "");
            if (launcher.browseMode === "apps" && meta.freeText === "" && a.freq === 0 && b.freq === 0)
                return aName.toLowerCase().localeCompare(bName.toLowerCase());
            if (Math.abs(a.score - b.score) > 0.1) return a.score - b.score;
            return aName.toLowerCase().localeCompare(bName.toLowerCase());
        });

        const out = [];
        const lim = Math.min(limit, scored.length);
        for (let j = 0; j < lim; j++) {
            const row = scored[j];
            const e = row.entry;
            const wa = row.wa;
            if (!e && wa) {
                out.push({
                    kind: "webapp_installed",
                    score: row.score,
                    title: wa.name,
                    subtitle: wa.url,
                    detail: "Sidr Web App (" + wa.url + ")\nDesktop ID: sidr-webapp-" + wa.slug,
                    iconName: "sidr",
                    iconSource: wa.icon || "",
                    desktopEntry: null,
                    isWebApp: true,
                    webAppSlug: wa.slug,
                    webAppUrl: wa.url,
                    badge: "Web App",
                    badgeColor: Tokens.accentBlue,
                    copyValue: wa.url,
                    path: wa.desktop_entry || ""
                });
                continue;
            }
            const catBadge = launcher.appDisplayCategory(e);
            const isWa = !!wa;
            const badgeText = isWa
                ? (row.freq > 0 ? ("Web App · " + row.freq + "×") : "Web App")
                : (row.freq > 0 ? (catBadge + " · " + row.freq + "×") : catBadge);
            out.push({
                kind: "app",
                score: row.score,
                title: e.name || "Unknown",
                subtitle: isWa ? wa.url : ((e.genericName && e.genericName !== "") ? e.genericName : (e.comment || e.id || "")),
                detail: (e.comment || "") + (e.id ? ("\nDesktop ID: " + e.id) : ""),
                iconName: "sidr",
                iconSource: e.icon || "",
                desktopEntry: e,
                isWebApp: isWa,
                webAppSlug: isWa ? wa.slug : "",
                webAppUrl: isWa ? wa.url : "",
                badge: badgeText,
                badgeColor: (isWa || catBadge === "Web") ? Tokens.accentBlue : Tokens.accentMauve,
                copyValue: e.name || "",
                path: isWa ? (wa.desktop_entry || "") : ""
            });
        }
        return out;
    }

    function buildWebAppInstallItem() {
        const cand = launcher.webAppCandidate;
        if (!cand) return null;
        const custom = launcher.webAppCustomName.trim();
        const titleName = custom !== "" ? custom : cand.defaultTitle;
        return {
            kind: "webapp_install",
            isHero: true,
            score: -280,
            title: "Install " + titleName + " as Desktop App",
            subtitle: cand.url + "  ·  Enter to install  ·  F2 to rename",
            detail: "Install " + titleName + " (" + cand.url + ") to ~/Desktop and Applications",
            defaultTitle: cand.defaultTitle,
            customTitle: titleName,
            targetArg: cand.target,
            url: cand.url,
            iconName: "sidr",
            iconSource: "",
            badge: launcher.webAppBusy ? "Installing…" : "Web App",
            badgeColor: Tokens.accentBlue,
            copyValue: cand.url,
            path: ""
        };
    }

    function matchInstalledWebApps(meta, limit) {
        const list = launcher.installedWebApps || [];
        const q = (meta.freeText || "").toLowerCase();
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const wa = list[i];
            if (launcher.removedWebAppSlugs && launcher.removedWebAppSlugs[wa.slug]) continue;
            const hay = wa.name + " " + wa.url + " " + wa.slug;
            if (q !== "" && !Spotlight.matchesBooleanHaystack(hay, meta)) continue;
            out.push({
                kind: "webapp_installed",
                score: Spotlight.computeItemScore(wa.name, hay, q, 0, 0, false),
                title: wa.name,
                subtitle: wa.url,
                detail: "Sidr Web App (" + wa.url + ")\nDesktop ID: sidr-webapp-" + wa.slug,
                iconName: "sidr",
                iconSource: wa.icon || "",
                isWebApp: true,
                webAppSlug: wa.slug,
                webAppUrl: wa.url,
                badge: "Web App",
                badgeColor: Tokens.accentBlue,
                copyValue: wa.url,
                path: wa.desktop_entry || ""
            });
            if (out.length >= limit) break;
        }
        return out;
    }

    function matchSettings(meta, limit) {
        const q = (meta.freeText || "").toLowerCase();
        const out = [];
        for (let i = 0; i < launcher.settingsIndex.length; i++) {
            const s = launcher.settingsIndex[i];
            const hay = s.title + " " + s.subtitle + " " + s.keywords + " " + s.tabId;
            if (Spotlight.matchesBooleanHaystack(hay, meta)) {
                out.push({
                    kind: "setting",
                    score: Spotlight.computeItemScore(s.title, hay, q, 0, 0, false) + 25,
                    title: s.title,
                    subtitle: s.subtitle,
                    detail: "Opens Sidr Settings -> " + s.title,
                    iconName: "settings",
                    iconSource: "",
                    tabId: s.tabId,
                    badge: "Settings",
                    badgeColor: Tokens.teal,
                    copyValue: s.title,
                    path: ""
                });
                if (out.length >= limit) break;
            }
        }
        return out;
    }

    function matchActions(meta, limit) {
        const q = (meta.freeText || "").toLowerCase();
        const scored = [];
        for (let i = 0; i < launcher.quickActionsCatalog.length; i++) {
            const a = launcher.quickActionsCatalog[i];
            const qk = launcher.actionQuickKey(a);
            const isQkExact = q !== "" && q === qk;
            const hay = a.title + " " + a.subtitle + " " + a.category + " " + a.keywords + " " + qk;
            if (!isQkExact && !Spotlight.matchesBooleanHaystack(hay, meta)) continue;
            scored.push({
                kind: "action",
                actionId: a.id,
                quickKey: qk,
                score: Spotlight.computeItemScore(a.title, hay, q, 0, 0, isQkExact),
                title: a.title,
                subtitle: a.subtitle,
                detail: a.category + " Action" + (qk ? ("  ·  Quick Key: " + qk.toUpperCase()) : "") + "\n" + a.subtitle,
                iconName: a.iconName || "sparkles",
                iconSource: "",
                badge: qk !== "" ? qk.toUpperCase() : a.category,
                badgeColor: isQkExact ? Tokens.green : (a.category === "Transform" ? Tokens.peach : Tokens.accentBlue),
                isQuickKeyBadge: qk !== "",
                copyValue: a.title,
                path: ""
            });
        }
        scored.sort(function(a, b) { return a.score - b.score; });
        return scored.slice(0, limit);
    }

    function matchFiles(limit) {
        const out = [];
        const lim = Math.min(limit, launcher.fileResults.length);
        for (let i = 0; i < lim; i++) {
            const f = launcher.fileResults[i];
            const extLow = (f.ext || "").toLowerCase();
            const isImg = ["png", "jpg", "jpeg", "webp", "gif", "svg"].indexOf(extLow) !== -1;
            const isExe = extLow === "exe";
            const isContent = f.matchKind === "content" && f.snippet && f.snippet !== "";
            const isWinApp = !!f.isApp;
            const badge = f.badge && f.badge !== ""
                ? f.badge
                : (f.isDir ? "Folder" : (isExe ? "EXE · hybrid-run" : (isContent ? ("Match · " + (f.ext || "FILE").toUpperCase()) : (f.ext ? f.ext.toUpperCase() : "File"))));
            const sub = isContent
                ? ((f.relDir || "") + "  ·  " + f.snippet)
                : ((f.relDir || "") + (f.sizeStr && !f.isDir ? ("  ·  " + f.sizeStr) : "") + (f.mtimeStr ? ("  ·  " + f.mtimeStr) : ""));
            out.push({
                kind: "file",
                score: (Number(f.score) || 0) * 100 + 30,
                title: f.displayName || f.name || "",
                subtitle: sub,
                detail: (f.path || "") + (f.snippet ? ("\n" + f.snippet) : ""),
                iconName: f.isDir ? "folder" : (isExe ? "window" : (isImg ? "image" : "search")),
                iconSource: f.iconPath || "",
                path: f.path || "",
                isDir: !!f.isDir,
                isWinApp: isWinApp,
                prefixId: f.prefixId || "",
                desktopExec: f.execCmd || "",
                ext: f.ext || "",
                badge: badge,
                badgeColor: isWinApp ? Tokens.green : ((f.isDir || isExe) ? Tokens.accentBlue : (isContent ? Tokens.teal : (f.ext === "pdf" ? Tokens.peach : Tokens.subtext1))),
                copyValue: f.path || ""
            });
        }
        return out;
    }

    function matchBookmarks(meta, limit) {
        const q = (meta.freeText || "").toLowerCase();
        const out = [];
        for (let i = 0; i < launcher.bookmarkItems.length; i++) {
            const b = launcher.bookmarkItems[i];
            const hay = (b.title || "") + " " + (b.url || "");
            if (Spotlight.matchesBooleanHaystack(hay, meta)) {
                out.push({
                    kind: "bookmark",
                    score: Spotlight.computeItemScore(b.title || "", hay, q, 0, 0, false) + 45,
                    title: b.title || b.url,
                    subtitle: (b.source ? (b.source + " · ") : "") + (b.url || ""),
                    detail: b.url || "",
                    iconName: "lens",
                    iconSource: "",
                    url: b.url || "",
                    badge: b.source || "Bookmark",
                    badgeColor: Tokens.yellow,
                    copyValue: b.url || "",
                    path: b.url || ""
                });
                if (out.length >= limit) break;
            }
        }
        return out;
    }

    function matchClipboard(meta, limit) {
        const effectiveMeta = launcher.legacyPrefixMode === "clipboard"
            ? Spotlight.parseQueryMeta(launcher.query.replace(/^\s*:\s*/, ""))
            : meta;
        const cat = launcher.effectiveMode === "clipboard" ? launcher.clipCategory : "All";
        const out = [];
        for (let i = 0; i < launcher.clipboardItems.length; i++) {
            const c = launcher.clipboardItems[i];
            const isVideo = c.kind === "video" || c.kind === "file-video";
            const isImg = c.kind === "image" || c.kind === "file-image";
            if (cat === "Text" && (isImg || isVideo)) continue;
            if (cat === "Images" && !(isImg || isVideo)) continue;
            const hay = (c.preview || "") + " " + (c.text || "") + " " + (c.mimeType || "") + " " + (c.meta || "") + " " + (c.searchText || "");
            if (Spotlight.matchesBooleanHaystack(hay, effectiveMeta)) {
                out.push({
                    kind: "clipboard",
                    score: 55,
                    clipId: c.id || "",
                    clipKind: c.kind || "text",
                    raw: c.raw || "",
                    videoPath: c.videoPath || "",
                    mimeType: c.mimeType || "text/plain",
                    thumbPath: c.thumbPath || "",
                    text: c.text || c.preview || "",
                    title: c.preview || "(Clipboard Item)",
                    subtitle: (c.meta || "") + (c.mimeType ? ("  ·  " + c.mimeType) : ""),
                    detail: c.text || c.preview || "",
                    iconName: isVideo ? "video" : (isImg ? "image" : "clipboard"),
                    iconSource: "",
                    badge: isVideo ? "Video" : (isImg ? "Image" : "Clip"),
                    badgeColor: isImg || isVideo ? Tokens.accentMauve : Tokens.teal,
                    copyValue: c.text || c.preview || "",
                    path: c.videoPath || c.thumbPath || ""
                });
                if (out.length >= limit) break;
            }
        }
        return out;
    }

    function matchEmojis(qText, limit) {
        const list = EmojiCatalog.searchEmojis(qText || "", launcher.emojiCategory, launcher.recentEmojis, limit || 216);
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            out.push({
                kind: "emoji",
                score: 40 + i,
                emoji: it.e,
                title: it.n || it.e,
                subtitle: it.c || "Emoji",
                detail: it.e + "  " + (it.n || ""),
                iconName: "emoji",
                iconSource: "",
                badge: it.c || "Emoji",
                badgeColor: Tokens.yellow,
                copyValue: it.e,
                path: ""
            });
        }
        return out;
    }

    function buildWebSuggestions(rawQ, maxLive) {
        const q = rawQ.trim();
        if (q === "" || q.length < 2) return [];
        const enc = encodeURIComponent(q);
        const list = [];
        if (/^https?:\/\//i.test(q) || /^[a-z0-9-]+\.(com|org|net|io|dev|ai|in|co|edu|gov)(\/.*)?$/i.test(q)) {
            const targetUrl = /^https?:\/\//i.test(q) ? q : ("https://" + q);
            list.push({
                kind: "web",
                score: 20,
                title: "Open URL: " + targetUrl,
                subtitle: "Launch directly in default browser",
                detail: targetUrl,
                url: targetUrl,
                iconName: "lens",
                iconSource: "",
                badge: "URL",
                badgeColor: Tokens.accentBlue,
                copyValue: targetUrl,
                path: targetUrl
            });
        }
        // Live clickable web results when fetched for this query
        if (launcher.webResultsQuery.toLowerCase() === q.toLowerCase() && launcher.webResults.length > 0) {
            const lim = Math.min(maxLive || 8, launcher.webResults.length);
            for (let i = 0; i < lim; i++) {
                const wr = launcher.webResults[i];
                const urlText = wr.url || "";
                const snip = wr.snippet ? (wr.snippet + "  ·  " + urlText) : urlText;
                list.push({
                    kind: "web",
                    score: 50 + i,
                    title: wr.title || urlText,
                    subtitle: snip,
                    detail: (wr.snippet ? (wr.snippet + "\n\n") : "") + urlText,
                    url: urlText,
                    iconName: "lens",
                    iconSource: "",
                    badge: wr.source || "Web",
                    badgeColor: wr.source === "Wikipedia" ? Tokens.teal : Tokens.accentBlue,
                    copyValue: urlText,
                    path: urlText
                });
            }
        }
        list.push({
            kind: "web",
            score: 120,
            title: (launcher.webLoading && launcher.effectiveMode === "web")
                   ? ("Searching web for \"" + q + "\"…")
                   : ("Open DuckDuckGo Search for \"" + q + "\""),
            subtitle: "https://duckduckgo.com/?q=" + enc,
            detail: "https://duckduckgo.com/?q=" + enc,
            url: "https://duckduckgo.com/?q=" + enc,
            iconName: "search",
            iconSource: "",
            badge: "DuckDuckGo",
            badgeColor: Tokens.accentBlue,
            copyValue: q,
            path: ""
        });
        list.push({
            kind: "web",
            score: 130,
            title: "Open Google Search for \"" + q + "\"",
            subtitle: "https://www.google.com/search?q=" + enc,
            detail: "https://www.google.com/search?q=" + enc,
            url: "https://www.google.com/search?q=" + enc,
            iconName: "lens",
            iconSource: "",
            badge: "Google",
            badgeColor: Tokens.teal,
            copyValue: q,
            path: ""
        });
        return list;
    }

    function tagSection(items, sectionName) {
        const out = [];
        for (let i = 0; i < items.length; i++) {
            const copy = Object.assign({}, items[i]);
            copy.section = sectionName;
            copy.showSectionHeader = (i === 0);
            out.push(copy);
        }
        return out;
    }

    readonly property var displayedResults: {
        if (!launcher.expanded) return [];

        const mode = launcher.effectiveMode;
        const meta = launcher.parsedMeta;
        const q = (meta.freeText || "").trim();

        if (mode === "ai") {
            const promptText = launcher.query.replace(/^(?:@|ai:|\/ai)\s*/i, "").trim();
            return [{
                kind: "ai",
                section: "Ask Sidr AI",
                showSectionHeader: true,
                isHero: true,
                title: promptText !== "" ? ("Ask Sidr AI: \"" + promptText + "\"") : "Ask Sidr AI",
                subtitle: "Press Enter to open Dock AI Robot Bento Card",
                detail: "Handoff prompt to Right-Dock AI Robot Pill:\n" + (promptText || "(interactive desktop assistant)"),
                iconName: "sidr",
                iconSource: "",
                badge: "Sidr AI",
                badgeColor: Tokens.accentMauve,
                copyValue: promptText,
                path: ""
            }];
        }

        if (mode === "shell") {
            const cmd = launcher.query.replace(/^\s*>\s*/, "").trim();
            return [{
                kind: "shell",
                section: "Shell Command",
                showSectionHeader: true,
                isHero: true,
                title: cmd !== "" ? ("Run Shell: " + cmd) : "Type any command after > to execute",
                subtitle: "Detached sh -c execution",
                detail: cmd,
                command: cmd,
                iconName: "cpu",
                iconSource: "",
                badge: "Shell",
                badgeColor: Tokens.peach,
                copyValue: cmd,
                path: cmd
            }];
        }

        if (mode === "keybinds") {
            const bindQ = launcher.query.replace(/^\s*<\s*/, "").trim().toLowerCase();
            const kb = [];
            for (let i = 0; i < launcher.keybindItems.length; i++) {
                const b = launcher.keybindItems[i];
                if (bindQ === "" || (b.keys + " " + b.desc).toLowerCase().includes(bindQ)) {
                    kb.push({
                        kind: "keybind",
                        section: "Hyprland Keybinds",
                        showSectionHeader: kb.length === 0,
                        title: b.desc || "",
                        subtitle: b.keys || "",
                        detail: (b.keys || "") + " — " + (b.desc || ""),
                        iconName: "sliders",
                        iconSource: "",
                        badge: b.keys || "Key",
                        badgeColor: Tokens.accentMauve,
                        copyValue: b.keys + " -> " + b.desc,
                        path: ""
                    });
                }
            }
            return kb;
        }

        const heroList = [];
        if (launcher.instantHero) {
            const h = launcher.instantHero;
            heroList.push({
                kind: h.kind,
                isHero: true,
                score: -300,
                title: h.value,
                subtitle: h.formula + "  ·  Enter or ^C copies result",
                detail: h.formula + " = " + h.value,
                iconName: "sparkles",
                iconSource: "",
                badge: h.badge,
                badgeColor: h.kind === "currency" ? Tokens.green : Tokens.accentMauve,
                copyValue: h.rawNum !== undefined ? String(h.rawNum) : h.value,
                path: ""
            });
        }

        if (launcher.dictLookupWord !== "") {
            if (launcher.dictResult && launcher.dictResult.found) {
                const defs = launcher.dictResult.definitions || [];
                heroList.push({
                    kind: "dict",
                    isHero: true,
                    score: -250,
                    title: launcher.dictResult.word + (launcher.dictResult.partOfSpeech ? ("  (" + launcher.dictResult.partOfSpeech + ")") : "") + (launcher.dictResult.phonetic ? ("  " + launcher.dictResult.phonetic) : ""),
                    subtitle: defs.length > 0 ? defs[0] : "",
                    definitions: defs,
                    detail: defs.join("\n"),
                    iconName: "info",
                    iconSource: "",
                    badge: launcher.dictResult.source || "Dictionary",
                    badgeColor: Tokens.accentBlue,
                    copyValue: launcher.dictResult.word + ": " + (defs[0] || ""),
                    path: ""
                });
            } else {
                heroList.push({
                    kind: "dict",
                    isHero: true,
                    score: -250,
                    title: launcher.dictLoading ? ("Looking up \"" + launcher.dictLookupWord + "\"…") : ("No entry for \"" + launcher.dictLookupWord + "\""),
                    subtitle: launcher.dictLoading ? "Querying local/offline dictionary" : "Try another word",
                    definitions: [],
                    iconName: "info",
                    iconSource: "",
                    badge: "Dictionary",
                    badgeColor: Tokens.subtext0,
                    copyValue: launcher.dictLookupWord,
                    path: ""
                });
            }
        }

        // Pure Dedicated Browse Modes / Locked Scopes
        if (mode === "apps") {
            const apps = launcher.matchApps(meta, 40, launcher.appCategory);
            return launcher.tagSection(heroList, "Top Hit").concat(launcher.tagSection(apps, "Applications · " + launcher.appCategory));
        }
        if (mode === "files") {
            return launcher.tagSection(heroList, "Top Hit").concat(launcher.tagSection(launcher.matchFiles(36), "Files & Folders"));
        }
        if (mode === "actions") {
            return launcher.tagSection(heroList, "Top Hit").concat(launcher.tagSection(launcher.matchActions(meta, 30), "Actions & Quick Keys"));
        }
        if (mode === "clipboard") {
            return launcher.tagSection(heroList, "Top Hit").concat(launcher.tagSection(launcher.matchClipboard(meta, 50), "Clipboard History"));
        }
        if (mode === "emoji") {
            return launcher.matchEmojis(q, 216);
        }
        if (mode === "settings") {
            return launcher.tagSection(launcher.matchSettings(meta, 20), "Sidr Settings");
        }
        if (mode === "bookmarks") {
            return launcher.tagSection(launcher.matchBookmarks(meta, 30), "Bookmarks");
        }
        if (mode === "webapp") {
            const installItem = launcher.buildWebAppInstallItem();
            const installedList = launcher.matchInstalledWebApps(meta, 20);
            let waOut = [];
            if (installItem) {
                waOut = waOut.concat(launcher.tagSection([installItem], "Quick Action"));
            } else if (q === "") {
                waOut = waOut.concat(launcher.tagSection([{
                    kind: "webapp_hint",
                    isHero: true,
                    title: "Type a domain, URL, or app name (e.g. figma.com, whatsapp)",
                    subtitle: "Press Enter to install on ~/Desktop & Applications",
                    detail: "Usage: /webapp <url-or-name>",
                    iconName: "sidr",
                    iconSource: "",
                    badge: "/webapp",
                    badgeColor: Tokens.accentBlue,
                    copyValue: "",
                    path: ""
                }], "Web App Installer"));
            }
            if (installedList.length > 0) {
                waOut = waOut.concat(launcher.tagSection(installedList, "Installed Web Apps"));
            }
            return waOut;
        }
        if (mode === "web") {
            const installItem = launcher.buildWebAppInstallItem();
            const webItems = launcher.tagSection(launcher.buildWebSuggestions(meta.freeText || launcher.trimmedQuery, 8), "Web Results");
            return installItem ? launcher.tagSection([installItem], "Quick Action").concat(webItems) : webItems;
        }

        // Unified macOS Tahoe Mixed Search (active only while query/chips exist): Top Hit + Grouped Sections
        const installItem = launcher.buildWebAppInstallItem();
        const appsList = launcher.cfgAppsEnabled ? launcher.matchApps(meta, 6, "All") : [];
        const actsList = launcher.cfgActionsEnabled ? launcher.matchActions(meta, 5) : [];
        const filesList = launcher.cfgFilesEnabled ? launcher.matchFiles(10) : [];
        const setsList = launcher.cfgSettingsEnabled ? launcher.matchSettings(meta, 3) : [];
        const bmsList = launcher.cfgBookmarksEnabled ? launcher.matchBookmarks(meta, 3) : [];
        const clipsList = (launcher.cfgClipboardEnabled && q.length >= 2) ? launcher.matchClipboard(meta, 3) : [];
        const webList = (launcher.cfgWebEnabled && heroList.length === 0 && q.length >= 2) ? launcher.buildWebSuggestions(q, 5) : [];

        let topHit = null;
        if (installItem) {
            // Keep domain/URL quick-install action at index 0 for immediate Enter install
        } else if (heroList.length > 0) {
            topHit = heroList.shift();
        } else {
            // Promote best-scoring non-web match (Quick Key exact hit, exact app, etc.) to Top Hit
            let bestCand = null;
            let bestSource = "";
            const pool = [
                { arr: actsList, tag: "act" },
                { arr: appsList, tag: "app" },
                { arr: setsList, tag: "set" },
                { arr: filesList, tag: "file" },
                { arr: bmsList, tag: "bm" }
            ];
            for (let p = 0; p < pool.length; p++) {
                if (pool[p].arr.length > 0) {
                    const cand = pool[p].arr[0];
                    if (!bestCand || cand.score < bestCand.score) {
                        bestCand = cand;
                        bestSource = pool[p].tag;
                    }
                }
            }
            if (bestCand && (bestCand.score < 210 || bestSource === "app" || bestSource === "act")) {
                topHit = bestCand;
                if (bestSource === "act") actsList.shift();
                else if (bestSource === "app") appsList.shift();
                else if (bestSource === "set") setsList.shift();
                else if (bestSource === "file") filesList.shift();
                else if (bestSource === "bm") bmsList.shift();
            }
        }

        let unified = [];
        if (installItem) unified = unified.concat(launcher.tagSection([installItem], "Quick Action"));
        if (topHit) unified = unified.concat(launcher.tagSection([topHit], "Top Hit"));
        if (appsList.length > 0) unified = unified.concat(launcher.tagSection(appsList, "Applications"));
        if (actsList.length > 0) unified = unified.concat(launcher.tagSection(actsList, "Actions & Quick Keys"));
        if (filesList.length > 0) unified = unified.concat(launcher.tagSection(filesList, "Documents & Files"));
        if (setsList.length > 0) unified = unified.concat(launcher.tagSection(setsList, "System Settings"));
        if (bmsList.length > 0) unified = unified.concat(launcher.tagSection(bmsList, "Bookmarks"));
        if (clipsList.length > 0) unified = unified.concat(launcher.tagSection(clipsList, "Clipboard"));
        if (webList.length > 0) unified = unified.concat(launcher.tagSection(webList, "Siri & Web Suggestions"));
        return unified;
    }

    readonly property var selectedItem: {
        const list = launcher.displayedResults;
        if (!list || list.length === 0) return null;
        const idx = Math.max(0, Math.min(launcher.selectedIndex, list.length - 1));
        return list[idx];
    }

    function showToast(msg) {
        launcher.toastText = msg;
        toastTimer.restart();
    }

    function showWithQuery(initialQuery, initialMode) {
        launcher.selectedIndex = 0;
        launcher.browseMode = initialMode || ""; // Default collapsed floating Tahoe pill + orbs!
        launcher.activeScope = "";
        launcher.clipCategory = "All";
        launcher.emojiCategory = "All";
        launcher.quickLookOpen = false;
        launcher.listNavigated = false;
        launcher.ctrlHeld = false;
        launcher.historyCursor = -1;
        launcher.webResults = [];
        launcher.webResultsQuery = "";
        launcher.webAppCustomName = "";
        launcher.webAppEditingName = false;
        launcher.open = true;
        launcher.query = initialQuery !== undefined ? String(initialQuery) : "";

        stateFile.reload();
        launcher.refreshWebApps();
        if (launcher.cfgClipboardEnabled || launcher.effectiveMode === "clipboard") {
            clipListProc.running = false;
            clipListProc.running = true;
        }
        if (launcher.cfgBookmarksEnabled && launcher.bookmarkItems.length === 0) {
            bookmarksProc.running = true;
        }
        const nowSec = Math.floor(Date.now() / 1000);
        if (launcher.fxFetchedAt === 0 || (nowSec - launcher.fxFetchedAt) > 21600) {
            fxProc.running = true;
        }
        if (launcher.trimmedQuery !== "") {
            if (launcher.effectiveMode === "files" || launcher.cfgFilesEnabled) fileDebounce.restart();
            if (launcher.effectiveMode === "web" || (launcher.effectiveMode === "" && launcher.cfgWebEnabled)) {
                webDebounce.interval = launcher.effectiveMode === "web" ? 150 : 380;
                webDebounce.restart();
            }
        }

        searchField.forceActiveFocus();
        if (launcher.query === ":" || launcher.query === "<" || launcher.query === ">") {
            searchField.cursorPosition = searchField.text.length;
        } else {
            searchField.selectAll();
        }
        Qt.callLater(function() {
            if (launcher.open) scoutBuddy.triggerGreet();
        });
    }

    function show() {
        launcher.showWithQuery("", "");
    }

    function showInMode(mode) {
        launcher.showWithQuery("", mode || "");
    }

    function toggleMode(mode) {
        const m = mode || "";
        if (launcher.open && launcher.effectiveMode === m) {
            launcher.hide();
        } else {
            launcher.showWithQuery("", m);
        }
    }

    function hide() {
        typingPulseTimer.stop();
        launcher._typingPulse = false;
        launcher._pointerTracked = false;
        fileDebounce.stop();
        webDebounce.stop();
        launcher.open = false;
        launcher.quickLookOpen = false;
        launcher.ctrlHeld = false;
        launcher.webAppEditingName = false;
    }

    function refreshWebApps() {
        webappListProc.command = [
            "sh", "-c",
            "if [ -x \"$1\" ]; then exec \"$1\" list --json; else exec sidr-webapp list --json; fi",
            "sidr-webapp-list",
            launcher.sidrWebappBin
        ];
        webappListProc.running = false;
        webappListProc.running = true;
    }

    function installWebAppItem(item) {
        if (!item || launcher.webAppBusy) return;
        const target = String(item.targetArg || item.url || "").trim();
        if (!target) return;
        const custom = launcher.webAppCustomName.trim();
        const chosenName = custom !== "" ? custom : String(item.defaultTitle || "").trim();
        launcher.webAppBusy = true;
        launcher.webAppEditingName = false;
        launcher.showToast("Installing " + (chosenName || target) + "…");
        webappInstallProc.command = [
            "sh", "-c",
            "bin=\"$1\"; tgt=\"$2\"; nm=\"$3\"; " +
            "if [ -x \"$bin\" ]; then exec \"$bin\" install \"$tgt\" --name \"$nm\" --json; " +
            "else exec sidr-webapp install \"$tgt\" --name \"$nm\" --json; fi",
            "sidr-webapp-install",
            launcher.sidrWebappBin,
            target,
            chosenName
        ];
        webappInstallProc.running = false;
        webappInstallProc.running = true;
    }

    function removeWebApp(slug, title) {
        const s = String(slug || "").trim();
        if (!s || launcher.webAppBusy) return;
        launcher.webAppBusy = true;
        const nextRemoved = Object.assign({}, launcher.removedWebAppSlugs || {});
        nextRemoved[s] = true;
        launcher.removedWebAppSlugs = nextRemoved;
        launcher.showToast("Removing " + (title || s) + "…");
        webappRemoveProc.command = [
            "sh", "-c",
            "bin=\"$1\"; slug=\"$2\"; " +
            "if [ -x \"$bin\" ]; then exec \"$bin\" remove \"$slug\" --json; " +
            "else exec sidr-webapp remove \"$slug\" --json; fi",
            "sidr-webapp-remove",
            launcher.sidrWebappBin,
            s
        ];
        webappRemoveProc.running = false;
        webappRemoveProc.running = true;
    }

    function toggle() {
        if (launcher.open) launcher.hide();
        else launcher.show();
    }

    function setBrowseMode(mode) {
        launcher.activeScope = "";
        // Clicking the currently active orb returns cleanly to collapsed pill state
        if (launcher.browseMode === mode && launcher.trimmedQuery === "") {
            launcher.browseMode = "";
            launcher.quickLookOpen = false;
        } else {
            launcher.browseMode = mode;
        }
        launcher.selectedIndex = 0;
        launcher.listNavigated = false;
        if (launcher.browseMode === "clipboard") {
            clipListProc.running = false;
            clipListProc.running = true;
        } else if (launcher.browseMode === "files") {
            launcher.triggerFileSearch();
        }
        scoutBuddy.squash();
        searchField.forceActiveFocus();
    }

    function tryScopeTabComplete() {
        if (launcher.activeScope !== "") {
            launcher.activeScope = "";
            return true;
        }
        const t = launcher.trimmedQuery.toLowerCase();
        const scopeMap = {
            "files": "files",
            "file": "files",
            "settings": "settings",
            "setting": "settings",
            "bookmarks": "bookmarks",
            "bookmark": "bookmarks",
            "clipboard": "clipboard",
            "clip": "clipboard",
            "emoji": "emoji",
            "emojis": "emoji",
            "ask ai": "ai",
            "ai": "ai"
        };
        if (scopeMap[t]) {
            launcher.activeScope = scopeMap[t];
            launcher.query = "";
            launcher.selectedIndex = 0;
            scoutBuddy.squash();
            if (launcher.activeScope === "files") launcher.triggerFileSearch();
            else if (launcher.activeScope === "clipboard") { clipListProc.running = false; clipListProc.running = true; }
            else if (launcher.activeScope === "bookmarks") { bookmarksProc.running = false; bookmarksProc.running = true; }
            return true;
        }
        if (t === "") {
            const order = ["", "apps", "files", "actions", "clipboard", "emoji"];
            const nextIdx = (order.indexOf(launcher.browseMode) + 1) % order.length;
            launcher.setBrowseMode(order[nextIdx]);
            return true;
        }
        return false;
    }

    function persistLaunchState(appId, queryToSave) {
        const nextFreq = Object.assign({}, launcher.appFrequency || {});
        const nextRoutine = Object.assign({}, launcher.routineFreq || {});
        const bucket = Spotlight.currentRoutineBucket();
        if (appId) {
            nextFreq[appId] = (Number(nextFreq[appId]) || 0) + 1;
            const bObj = Object.assign({}, nextRoutine[bucket] || {});
            bObj[appId] = (Number(bObj[appId]) || 0) + 1;
            nextRoutine[bucket] = bObj;
            launcher.appFrequency = nextFreq;
            launcher.routineFreq = nextRoutine;
        }
        const nextRecent = (launcher.recentQueries || []).slice();
        const qClean = (queryToSave || "").trim();
        if (qClean.length >= 2) {
            const existIdx = nextRecent.indexOf(qClean);
            if (existIdx !== -1) nextRecent.splice(existIdx, 1);
            nextRecent.unshift(qClean);
            if (nextRecent.length > 20) nextRecent.length = 20;
            launcher.recentQueries = nextRecent;
        }
        const payload = JSON.stringify({
            freq: nextFreq,
            routine: nextRoutine,
            quickKeys: launcher.customQuickKeys || {},
            recent: nextRecent,
            recentEmojis: launcher.recentEmojis || []
        });
        Quickshell.execDetached([
            "python3", "-c",
            "import os,sys; p=os.path.expanduser(sys.argv[1]); os.makedirs(os.path.dirname(p), exist_ok=True); open(p+'.tmp','w').write(sys.argv[2]); os.replace(p+'.tmp', p)",
            launcher.statePath,
            payload
        ]);
    }

    function recordEmojiUse(emojiChar) {
        const ch = String(emojiChar || "").trim();
        if (ch === "") return;
        const nextRec = (launcher.recentEmojis || []).filter(function(e) { return e !== ch; });
        nextRec.unshift(ch);
        if (nextRec.length > 36) nextRec.length = 36;
        launcher.recentEmojis = nextRec;
        launcher.persistLaunchState("", "");
    }

    function copyTextValue(text) {
        const val = String(text || "");
        if (val === "") return;
        Quickshell.execDetached([
            "sh", "-c",
            "printf '%s' \"$1\" | wl-copy",
            "sidr-copy",
            val
        ]);
        launcher.showToast("Copied to clipboard");
    }

    function copyItem(item) {
        if (!item) return;
        if (item.kind === "clipboard") {
            if (item.clipId) {
                Quickshell.execDetached(["python3", launcher.scriptsDir + "/sidr-clipboard.py", "--copy", item.clipId]);
            } else if (item.videoPath) {
                Quickshell.execDetached(["sh", "-c", "wl-copy --type \"$2\" < \"$1\"", "clip-vid", item.videoPath, item.mimeType || "video/mp4"]);
            } else if (item.raw) {
                Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" | cliphist decode | wl-copy", "clip-dec", item.raw]);
            } else {
                launcher.copyTextValue(item.text || item.title);
                return;
            }
            launcher.showToast("Copied clipboard item");
            return;
        }
        if (item.kind === "emoji" && item.emoji) {
            launcher.recordEmojiUse(item.emoji);
            Quickshell.execDetached([
                "sh", "-c",
                "printf '%s' \"$1\" | wl-copy",
                "sidr-copy",
                item.emoji
            ]);
            launcher.showToast("Copied " + item.emoji);
            return;
        }
        launcher.copyTextValue(item.copyValue || item.path || item.url || item.title);
    }

    function deleteClipboardItem(item) {
        if (!item || item.kind !== "clipboard") return;
        const cid = item.clipId || "";
        const rawVal = item.raw || "";
        launcher.clipboardItems = (launcher.clipboardItems || []).filter(function(c) {
            if (cid !== "" && c.id === cid) return false;
            if (rawVal !== "" && c.raw === rawVal) return false;
            return true;
        });
        if (cid !== "") {
            Quickshell.execDetached(["python3", launcher.scriptsDir + "/sidr-clipboard.py", "--delete", cid]);
        } else if (rawVal !== "") {
            Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" | cliphist delete", "clip-del", rawVal]);
        }
        const rem = launcher.displayedResults.length;
        if (launcher.selectedIndex >= rem) {
            launcher.selectedIndex = Math.max(0, rem - 1);
        }
        launcher.showToast("Removed clipboard item");
    }

    function clearClipboardHistory() {
        launcher.clipboardItems = [];
        launcher.selectedIndex = 0;
        Quickshell.execDetached([
            "sh", "-c",
            "python3 \"$1/sidr-clipboard.py\" --clear; command -v cliphist >/dev/null 2>&1 && cliphist wipe; wl-copy -c 2>/dev/null || true",
            "sidr-clip-clear",
            launcher.scriptsDir
        ]);
        launcher.showToast("Clipboard history cleared");
    }

    function revealInFileManager(filePath) {
        if (!filePath || filePath === "") return;
        Quickshell.execDetached([
            "sh", "-c",
            "p=\"$1\"; dbus-send --session --type=method_call --dest=org.freedesktop.FileManager1 /org/freedesktop/FileManager1 org.freedesktop.FileManager1.ShowItems array:string:\"file://$p\" string:\"\" 2>/dev/null || xdg-open \"$(dirname \"$p\")\" >/dev/null 2>&1",
            "sidr-reveal",
            filePath
        ]);
        launcher.showToast("Revealed in file manager");
    }

    function runQuickAction(actionId) {
        if (actionId === "lock") { launcher.hide(); launcher.lockRequested(); return; }
        if (actionId === "overview") { launcher.hide(); launcher.overviewRequested(); return; }
        if (actionId === "displaymode") { launcher.hide(); launcher.displayModeRequested(); return; }
        if (actionId === "kdeconnect") { launcher.hide(); launcher.kdeConnectRequested(); return; }
        if (actionId === "bluetooth") { launcher.hide(); launcher.bluetoothRequested(); return; }
        if (actionId === "parcel") { launcher.hide(); launcher.parcelRequested(); return; }
        if (actionId === "screenshot") { launcher.hide(); launcher.captureRegionRequested(); return; }
        if (actionId === "ocr") { launcher.hide(); launcher.ocrRequested(); return; }
        if (actionId === "nightlight") {
            if (launcher.configStore) {
                launcher.configStore.setNightLightEnabled(!launcher.configStore.nightLightEnabled);
                launcher.showToast("Night Light " + (launcher.configStore.nightLightEnabled ? "Enabled" : "Disabled"));
            }
            return;
        }
        if (actionId === "potato") {
            if (launcher.configStore) {
                launcher.configStore.setPotatoMode(!launcher.configStore.potatoMode);
                launcher.showToast("Potato-PC Mode " + (launcher.configStore.potatoMode ? "Enabled" : "Disabled"));
            }
            return;
        }
        if (actionId === "reload") {
            launcher.hide();
            Quickshell.execDetached(["sh", "-c", "\"$HOME/projects/ai-native-shell/scripts/dev-shell.sh\" --replace"]);
            return;
        }
        if (actionId === "colorpicker") {
            launcher.hide();
            Quickshell.execDetached(["sh", "-c", "c=$(hyprpicker -a -n 2>/dev/null); [ -n \"$c\" ] && notify-send \"Sidr Color\" \"Copied $c\" || true"]);
            return;
        }
        if (actionId === "trash") {
            Quickshell.execDetached(["sh", "-c", "gio trash --empty 2>/dev/null || rm -rf \"$HOME/.local/share/Trash/files/\"* \"$HOME/.local/share/Trash/info/\"*"]);
            launcher.showToast("Trash emptied");
            return;
        }
        if (actionId.startsWith("tr_")) {
            const modeMap = {
                "tr_upper": "upper",
                "tr_lower": "lower",
                "tr_title": "title",
                "tr_b64enc": "b64enc",
                "tr_b64dec": "b64dec",
                "tr_urlenc": "urlenc",
                "tr_urldec": "urldec",
                "tr_wc": "wc"
            };
            const op = modeMap[actionId];
            if (op) {
                transformProc.command = ["python3", launcher.scriptsDir + "/sidr-clipboard.py", "--transform", op];
                transformProc.running = true;
            }
        }
    }

    function activateItem(item) {
        if (!item) return;
        launcher.persistLaunchState(item.kind === "app" && item.desktopEntry ? (item.desktopEntry.id || item.desktopEntry.name) : "", launcher.query);

        if (item.kind === "calc" || item.kind === "unit" || item.kind === "currency" || item.kind === "dict") {
            launcher.copyTextValue(item.copyValue || item.title);
            launcher.hide();
            return;
        }
        if (item.kind === "webapp_install") {
            launcher.installWebAppItem(item);
            return;
        }
        if (item.kind === "webapp_hint") {
            searchField.forceActiveFocus();
            return;
        }
        if (item.kind === "webapp_installed" && item.webAppUrl) {
            Quickshell.execDetached([
                "sh", "-c",
                "if [ -x \"$1\" ]; then exec \"$1\" \"$2\" --slug \"$3\"; else exec sidr-launch-webapp \"$2\" --slug \"$3\"; fi",
                "sidr-launch-webapp",
                launcher.sidrLaunchWebappBin,
                item.webAppUrl,
                item.webAppSlug || ""
            ]);
            launcher.hide();
            return;
        }
        if (item.kind === "app" && item.desktopEntry) {
            item.desktopEntry.execute();
            launcher.hide();
            return;
        }
        if (item.kind === "setting") {
            launcher.hide();
            launcher.settingsTabRequested(item.tabId || "");
            return;
        }
        if (item.kind === "action") {
            launcher.runQuickAction(item.actionId || "");
            return;
        }
        if (item.kind === "file" && item.path) {
            const isExeTarget = String(item.ext || "").toLowerCase() === "exe" || String(item.path).toLowerCase().endsWith(".exe");
            if (isExeTarget) {
                if (item.prefixId && item.prefixId !== "") {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "if [ -x \"$1\" ]; then exec \"$1\" --prefix \"$2\" \"$3\"; else exec hybrid-run --prefix \"$2\" \"$3\"; fi",
                        "sidr-hybrid-run",
                        launcher.hybridRunBin,
                        item.prefixId,
                        item.path
                    ]);
                } else {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "if [ -x \"$1\" ]; then exec \"$1\" \"$2\"; else exec hybrid-run \"$2\"; fi",
                        "sidr-hybrid-run",
                        launcher.hybridRunBin,
                        item.path
                    ]);
                }
                launcher.showToast("Launching " + (item.title || "app") + "…");
            } else {
                Quickshell.execDetached(["xdg-open", item.path]);
            }
            launcher.hide();
            return;
        }
        if ((item.kind === "bookmark" || item.kind === "web") && item.url) {
            Quickshell.execDetached(["xdg-open", item.url]);
            launcher.hide();
            return;
        }
        if (item.kind === "clipboard" || item.kind === "emoji") {
            launcher.copyItem(item);
            launcher.hide();
            return;
        }
        if (item.kind === "shell" && item.command) {
            Quickshell.execDetached(["sh", "-c", item.command]);
            launcher.hide();
            return;
        }
        if (item.kind === "ai") {
            launcher.hide();
            launcher.aiAskRequested(item.copyValue || "");
        }
    }

    function activateSelected() {
        launcher.activateItem(launcher.selectedItem);
    }

    function toggleQuickLook(forceFromKey) {
        if (!launcher.expanded) return;
        const item = launcher.selectedItem;
        if (!item) return;
        if (!forceFromKey && !launcher.listNavigated && launcher.query.trim() !== "")
            return;
        launcher.quickLookOpen = !launcher.quickLookOpen;
        if (launcher.quickLookOpen) {
            launcher.refreshQuickLook();
        }
    }

    function refreshQuickLook() {
        if (!launcher.quickLookOpen) return;
        const item = launcher.selectedItem;
        if (!item) {
            launcher.quickLookData = null;
            return;
        }
        if (item.kind === "file" && item.path) {
            launcher.quickLookLoading = true;
            previewProc.command = ["python3", launcher.scriptsDir + "/spotlight-search.py", "--preview", item.path];
            previewProc.running = false;
            previewProc.running = true;
        } else {
            launcher.quickLookLoading = false;
            launcher.quickLookData = { ok: true, name: item.title || "", path: item.detail || item.path || "" };
        }
    }

    function triggerFileSearch() {
        if (!launcher.open || !launcher.expanded) return;
        const wantsFiles = launcher.effectiveMode === "files"
            || (launcher.effectiveMode === "" && launcher.cfgFilesEnabled && (launcher.trimmedQuery.length >= 2 || launcher.parsedMeta.needsFiles));
        if (!wantsFiles) {
            launcher.fileResults = [];
            launcher.filesLoading = false;
            return;
        }
        launcher.filesLoading = true;
        fileSearchProc.command = [
            "python3",
            launcher.scriptsDir + "/spotlight-search.py",
            "--files",
            "--query", launcher.query,
            "--excludes", (launcher.cfgExcludedDirs || []).join(","),
            "--sort", launcher.fileSortBy,
            "--limit", launcher.effectiveMode === "files" ? "36" : "12"
        ];
        fileSearchProc.running = false;
        fileSearchProc.running = true;
    }

    function triggerWebSearch() {
        if (!launcher.open || !launcher.expanded || !launcher.cfgWebEnabled) return;
        const mode = launcher.effectiveMode;
        if (mode !== "web" && mode !== "") {
            launcher.webLoading = false;
            return;
        }
        if (launcher.instantHero || launcher.dictLookupWord !== "" || launcher.parsedMeta.needsFiles) {
            launcher.webLoading = false;
            return;
        }
        const q = (launcher.parsedMeta.freeText || "").trim();
        if (q.length < 2 || launcher.trimmedQuery.startsWith(">") || launcher.trimmedQuery.startsWith(":") || launcher.trimmedQuery.startsWith("<")) {
            launcher.webResults = [];
            launcher.webResultsQuery = "";
            launcher.webLoading = false;
            return;
        }
        if (launcher.webResultsQuery.toLowerCase() === q.toLowerCase() && launcher.webResults.length > 0)
            return;
        launcher.webLoading = true;
        webSearchProc.command = [
            "python3",
            launcher.scriptsDir + "/spotlight-search.py",
            "--web",
            "--query", q,
            "--limit", mode === "web" ? "8" : "5"
        ];
        webSearchProc.running = false;
        webSearchProc.running = true;
    }

    onQueryChanged: {
        launcher.selectedIndex = 0;
        launcher.listNavigated = false;
        launcher.webAppCustomName = "";
        launcher.webAppEditingName = false;
        if (!launcher.open) return;

        if (launcher.trimmedQuery !== "") {
            launcher._typingPulse = true;
            typingPulseTimer.restart();
        } else {
            launcher._typingPulse = false;
            typingPulseTimer.stop();
        }

        if (launcher.dictLookupWord !== "") {
            launcher.dictLoading = true;
            defineProc.command = ["python3", launcher.scriptsDir + "/spotlight-search.py", "--define", launcher.dictLookupWord];
            defineProc.running = false;
            defineProc.running = true;
        } else {
            launcher.dictResult = null;
            launcher.dictLoading = false;
        }

        if (launcher.effectiveMode === "files" || launcher.cfgFilesEnabled) {
            fileDebounce.restart();
        }
        if (launcher.effectiveMode === "web" || (launcher.effectiveMode === "" && launcher.cfgWebEnabled)) {
            webDebounce.interval = launcher.effectiveMode === "web" ? 180 : 420;
            webDebounce.restart();
        }
    }

    onFileSortByChanged: {
        if (launcher.open && launcher.expanded) launcher.triggerFileSearch();
    }

    onSelectedIndexChanged: {
        if (launcher.quickLookOpen) launcher.refreshQuickLook();
    }

    Timer {
        id: typingPulseTimer
        interval: 340
        repeat: false
        onTriggered: launcher._typingPulse = false
    }

    Timer {
        id: fileDebounce
        interval: 100
        repeat: false
        onTriggered: launcher.triggerFileSearch()
    }

    Timer {
        id: webDebounce
        interval: 380
        repeat: false
        onTriggered: launcher.triggerWebSearch()
    }

    Timer {
        id: toastTimer
        interval: 1900
        repeat: false
        onTriggered: launcher.toastText = ""
    }

    FileView {
        id: stateFile
        path: launcher.statePath
        preload: false
        printErrors: false
        onLoaded: {
            try {
                const parsed = JSON.parse(stateFile.text() || "{}");
                if (parsed && typeof parsed === "object") {
                    launcher.appFrequency = parsed.freq || {};
                    launcher.routineFreq = parsed.routine || {};
                    launcher.customQuickKeys = parsed.quickKeys || {};
                    launcher.recentQueries = Array.isArray(parsed.recent) ? parsed.recent : [];
                    launcher.recentEmojis = Array.isArray(parsed.recentEmojis) ? parsed.recentEmojis : [];
                }
            } catch (e) {}
        }
    }

    FileView {
        id: keybindsFile
        path: launcher.homeDir + "/.config/hypr/lua/keybinds.lua"
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: keybindsFile.reload()
        onLoaded: {
            const lines = (keybindsFile.text() || "").split("\n");
            const items = [];
            for (let i = 0; i < lines.length; i++) {
                const line = lines[i];
                const mDesc = line.match(/hl\.bind\(\s*([^,]+?)\s*,.*desc\s*=\s*"([^"]+)"/);
                if (mDesc) {
                    const rawKey = mDesc[1].replace(/mainMod\s*\.\.\s*"/g, "Super").replace(/"/g, "").replace(/\s*\+\s*/g, " + ").trim();
                    items.push({ keys: rawKey, desc: mDesc[2].trim() });
                    continue;
                }
                const mLegacy = line.match(/hl\.bind\([^,]+,\s*"([^"]+)"\s*,.*--\s*(.+)$/);
                if (mLegacy) items.push({ keys: mLegacy[1].trim(), desc: mLegacy[2].trim() });
            }
            launcher.keybindItems = items;
        }
    }

    onLegacyPrefixModeChanged: {
        if (launcher.legacyPrefixMode === "keybinds" && launcher.keybindItems.length === 0)
            keybindsFile.reload();
        if (launcher.legacyPrefixMode === "clipboard") {
            clipListProc.running = false;
            clipListProc.running = true;
        }
    }

    Process {
        id: fileSearchProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.filesLoading = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    launcher.filesBackend = obj.backend || "";
                    launcher.fileResults = Array.isArray(obj.results) ? obj.results : [];
                } catch (e) {
                    launcher.fileResults = [];
                }
            }
        }
    }

    Process {
        id: webSearchProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.webLoading = false;
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    launcher.webResultsQuery = String(obj.query || "");
                    launcher.webResults = Array.isArray(obj.results) ? obj.results : [];
                } catch (e) {
                    launcher.webResults = [];
                }
            }
        }
    }

    Process {
        id: previewProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.quickLookLoading = false;
                try {
                    launcher.quickLookData = JSON.parse((text || "").trim() || "{}");
                } catch (e) {
                    launcher.quickLookData = { ok: false, error: "Preview parse failed" };
                }
            }
        }
    }

    Process {
        id: defineProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.dictLoading = false;
                try {
                    launcher.dictResult = JSON.parse((text || "").trim() || "{}");
                } catch (e) {
                    launcher.dictResult = null;
                }
            }
        }
    }

    Process {
        id: fxProc
        command: ["python3", launcher.scriptsDir + "/spotlight-search.py", "--fx"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj && obj.rates) {
                        launcher.fxRates = obj.rates;
                        launcher.fxSource = obj.source || "Cached FX";
                        launcher.fxFetchedAt = obj.fetched_at || Math.floor(Date.now() / 1000);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: bookmarksProc
        command: ["python3", launcher.scriptsDir + "/spotlight-search.py", "--bookmarks", "--limit", "40"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse((text || "").trim() || "[]");
                    launcher.bookmarkItems = Array.isArray(arr) ? arr : [];
                } catch (e) {
                    launcher.bookmarkItems = [];
                }
            }
        }
    }

    Process {
        id: clipListProc
        command: ["python3", launcher.scriptsDir + "/sidr-clipboard.py", "--list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const raw = (text || "").trim();
                    const parsed = raw !== "" ? JSON.parse(raw) : [];
                    launcher.clipboardItems = Array.isArray(parsed) ? parsed : [];
                } catch (e) {
                    launcher.clipboardItems = [];
                }
            }
        }
    }

    Process {
        id: transformProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse((text || "").trim() || "{}");
                    if (res.ok) {
                        launcher.showToast(res.label || "Transformed & copied");
                        clipListProc.running = false;
                        clipListProc.running = true;
                    } else {
                        launcher.showToast(res.error || "Transform failed");
                    }
                } catch (e) {
                    launcher.showToast("Transform failed");
                }
            }
        }
    }

    Process {
        id: webappListProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const arr = JSON.parse((text || "").trim() || "[]");
                    const list = Array.isArray(arr) ? arr : [];
                    launcher.installedWebApps = list;
                    const map = {};
                    const activeSlugs = {};
                    for (let i = 0; i < list.length; i++) {
                        const wa = list[i];
                        if (!wa || !wa.slug) continue;
                        map["sidr-webapp-" + wa.slug] = wa;
                        map[wa.slug] = wa;
                        activeSlugs[wa.slug] = true;
                    }
                    launcher.installedWebAppsMap = map;
                    // Clear stale removed markers only if they are no longer absent? Keep removed markers for slugs still absent
                    const nextRemoved = {};
                    const oldRemoved = launcher.removedWebAppSlugs || {};
                    for (const k in oldRemoved) {
                        if (!activeSlugs[k]) nextRemoved[k] = true;
                    }
                    launcher.removedWebAppSlugs = nextRemoved;
                } catch (e) {}
            }
        }
    }

    Process {
        id: webappInstallProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.webAppBusy = false;
                try {
                    const res = JSON.parse((text || "").trim() || "{}");
                    if (res.ok) {
                        const nextRemoved = Object.assign({}, launcher.removedWebAppSlugs || {});
                        if (res.slug) delete nextRemoved[res.slug];
                        launcher.removedWebAppSlugs = nextRemoved;
                        launcher.refreshWebApps();
                        launcher.webAppChanged();
                        launcher.showToast("Installed " + (res.name || "Web App") + " on Desktop");
                        launcher.hide();
                    } else {
                        launcher.showToast(res.error || "Web App install failed");
                    }
                } catch (e) {
                    launcher.showToast("Web App install failed");
                }
            }
        }
    }

    Process {
        id: webappRemoveProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                launcher.webAppBusy = false;
                try {
                    const res = JSON.parse((text || "").trim() || "{}");
                    if (res.ok) {
                        launcher.refreshWebApps();
                        launcher.webAppChanged();
                        launcher.quickLookOpen = false;
                        launcher.showToast("Removed " + (res.name || res.slug || "Web App"));
                    } else {
                        launcher.showToast(res.error || "Remove failed");
                    }
                } catch (e) {
                    launcher.showToast("Remove failed");
                }
            }
        }
    }

    visible: launcher.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-launcher"
    WlrLayershell.keyboardFocus: launcher.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Click-away catch layer is completely transparent (alpha = 0 < ignore_alpha 0.25) so ONLY Spotlight surfaces receive slight frost blur!
    Item {
        id: overlayRoot
        anchors.fill: parent
        opacity: launcher.open ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: function(mouse) {
                const bx = spotlightAnchor.x + searchPill.x + scoutBuddy.x + scoutBuddy.width / 2;
                const by = spotlightAnchor.y + searchPill.y + scoutBuddy.y + scoutBuddy.height / 2;
                launcher._pointerLookX = Math.max(-1.0, Math.min(1.0, (mouse.x - bx) / 240.0));
                launcher._pointerLookY = -Math.max(-1.0, Math.min(1.0, (mouse.y - by) / 140.0));
                launcher._pointerTracked = true;
            }
            onExited: {
                launcher._pointerTracked = false;
                launcher._pointerLookX = 0.0;
                launcher._pointerLookY = 0.0;
            }
            onClicked: launcher.hide()
        }

        // Fixed top-third Spotlight anchor (like macOS Tahoe: never jumps up/down when expanding downward)
        Column {
            id: spotlightAnchor
            width: targetStageWidth
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(54, Math.round(parent.height * 0.26))
            spacing: 10
            scale: launcher.open ? 1.0 : 0.97

            readonly property int collapsedRowWidth: 420 + 5 * 48 + 5 * 8
            readonly property int expandedSingleWidth: Math.min(720, overlayRoot.width - Tokens.spaceXl * 2)
            readonly property int expandedSplitWidth: Math.min(1020, overlayRoot.width - Tokens.spaceXl * 2)
            readonly property int targetStageWidth: !launcher.expanded
                ? collapsedRowWidth
                : (launcher.quickLookOpen ? expandedSplitWidth : expandedSingleWidth)

            Behavior on width { NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }

            // 1. STAGE 1: macOS Tahoe Floating Search Pill + 4 Detached Circular Glass Orbs
            RowLayout {
                id: topBarRow
                width: parent.width
                height: 50
                spacing: 8

                // Left Floating Search Capsule (light frosted glass + crisp specular rim)
                Rectangle {
                    id: searchPill
                    Layout.fillWidth: true
                    Layout.preferredHeight: 50
                    radius: 25
                    color: launcher.rgbaTint(Tokens.base, 0.44)
                    border.color: Qt.rgba(1, 1, 1, 0.20)
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: function(mouse) {
                            mouse.accepted = true;
                            searchField.forceActiveFocus();
                        }
                    }

                    // Top subtle specular edge highlight
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: 24
                        color: "transparent"
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.09) }
                            GradientStop { position: 0.25; color: "transparent" }
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 14
                        spacing: 10

                        // Sidr Scout Companion Avatar reacting live to every search mode & result
                        AiBuddyAvatar {
                            id: scoutBuddy
                            Layout.alignment: Qt.AlignVCenter
                            Layout.preferredWidth: 40
                            Layout.preferredHeight: 40
                            buddySize: 40
                            stateName: launcher.buddyState
                            toolName: launcher.buddyToolName
                            busyLevel: launcher.buddyBusyLevel
                            reducedMotion: Tokens.reducedMotion
                            pointerActive: launcher._pointerTracked || launcher.expanded
                            lookX: launcher._pointerTracked
                                   ? launcher._pointerLookX
                                   : (launcher.trimmedQuery !== "" ? Math.min(0.45, launcher.trimmedQuery.length * 0.03) : 0.0)
                            lookY: launcher._pointerTracked
                                   ? launcher._pointerLookY
                                   : (launcher.expanded && launcher.displayedResults.length > 0
                                      ? Math.max(-0.55, -0.22 - Math.min(5, launcher.selectedIndex) * 0.06)
                                      : 0.0)

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onPositionChanged: function(mouse) {
                                    const hw = Math.max(1, width / 2);
                                    scoutBuddy.handlePointerSweep((mouse.x - hw) / hw);
                                }
                                onClicked: function(m) {
                                    m.accepted = true;
                                    scoutBuddy.triggerPoke();
                                    searchField.forceActiveFocus();
                                }
                                onDoubleClicked: function(m) {
                                    m.accepted = true;
                                    scoutBuddy.triggerGreet();
                                    searchField.forceActiveFocus();
                                }
                            }
                        }

                        // Locked App-Scoped Pill (`Files`, `Settings`, `Bookmarks`, `Clipboard`, `Ask AI`)
                        Rectangle {
                            visible: launcher.scopeDescriptor !== null
                            implicitHeight: 26
                            implicitWidth: scopePillRow.implicitWidth + 14
                            radius: Tokens.radiusPill
                            color: launcher.scopeDescriptor ? launcher.rgbaTint(launcher.scopeDescriptor.color, 0.22) : "transparent"
                            border.color: launcher.scopeDescriptor ? launcher.rgbaTint(launcher.scopeDescriptor.color, 0.50) : "transparent"
                            border.width: 1

                            RowLayout {
                                id: scopePillRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: launcher.scopeDescriptor ? launcher.scopeDescriptor.label : ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.DemiBold
                                    color: launcher.scopeDescriptor ? launcher.scopeDescriptor.color : Tokens.text
                                }

                                Text {
                                    text: "×"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 12
                                    color: launcher.scopeDescriptor ? launcher.scopeDescriptor.color : Tokens.subtext0

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            launcher.activeScope = "";
                                            searchField.forceActiveFocus();
                                        }
                                    }
                                }
                            }
                        }

                        TextInput {
                            id: searchField
                            Layout.fillWidth: true
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeLg + 1
                            color: Tokens.text
                            selectionColor: Tokens.accentMauve
                            selectedTextColor: Tokens.accentText
                            clip: true
                            text: launcher.query

                            onTextEdited: {
                                launcher.query = text;
                                launcher.historyCursor = -1;
                            }

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: searchField.text === ""
                                text: {
                                    if (launcher.activeScope === "files") return "Search files (kind:pdf, modified:week…)";
                                    if (launcher.activeScope === "settings") return "Search Sidr Settings…";
                                    if (launcher.activeScope === "bookmarks") return "Search Bookmarks…";
                                    if (launcher.activeScope === "clipboard") return "Search Clipboard History…";
                                    if (launcher.activeScope === "emoji") return "Search Emoji…";
                                    if (launcher.activeScope === "ai") return "Ask Sidr AI (Phase 6)…";
                                    if (launcher.browseMode === "apps") return "Applications";
                                    if (launcher.browseMode === "files") return "Files — kind:pdf, modified:today, NOT…";
                                    if (launcher.browseMode === "actions") return "Actions — type phrase or 2-letter Quick Key";
                                    if (launcher.browseMode === "clipboard") return "Search Clipboard History…";
                                    if (launcher.browseMode === "emoji") return "Search Emoji…";
                                    return "Sidr Scout";
                                }
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeLg
                                color: Qt.rgba(1, 1, 1, 0.52)
                                elide: Text.ElideRight
                            }

                            Keys.onReleased: function(event) {
                                if (event.key === Qt.Key_Control) launcher.ctrlHeld = false;
                            }

                            Keys.onPressed: function(event) {
                                if (event.key === Qt.Key_Control || (event.modifiers & Qt.ControlModifier))
                                    launcher.ctrlHeld = true;

                                if (event.key === Qt.Key_Escape) {
                                    launcher.hide();
                                    event.accepted = true;
                                    return;
                                }

                                // Ctrl+1..4 Browse Mode Orbs
                                if (event.modifiers & Qt.ControlModifier) {
                                    if (event.key === Qt.Key_1) { launcher.setBrowseMode("apps"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_2) { launcher.setBrowseMode("files"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_3) { launcher.setBrowseMode("actions"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_4) { launcher.setBrowseMode("clipboard"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_5) { launcher.setBrowseMode("emoji"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_Space) { launcher.toggleQuickLook(true); event.accepted = true; return; }
                                    if (event.key === Qt.Key_R && launcher.selectedItem && launcher.selectedItem.path) {
                                        launcher.revealInFileManager(launcher.selectedItem.path);
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_C && searchField.selectedText === "" && launcher.selectedItem) {
                                        launcher.copyItem(launcher.selectedItem);
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_Backspace && launcher.selectedItem && launcher.selectedItem.isWebApp && launcher.selectedItem.webAppSlug) {
                                        launcher.removeWebApp(launcher.selectedItem.webAppSlug, launcher.selectedItem.title);
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_Backspace && launcher.selectedItem && launcher.selectedItem.kind === "clipboard") {
                                        launcher.deleteClipboardItem(launcher.selectedItem);
                                        event.accepted = true;
                                        return;
                                    }
                                }

                                if (event.key === Qt.Key_F2 && launcher.selectedItem && launcher.selectedItem.kind === "webapp_install") {
                                    launcher.webAppCustomName = launcher.webAppCustomName !== "" ? launcher.webAppCustomName : (launcher.selectedItem.defaultTitle || "");
                                    launcher.webAppEditingName = !launcher.webAppEditingName;
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Delete && launcher.selectedItem && launcher.selectedItem.isWebApp && launcher.selectedItem.webAppSlug) {
                                    launcher.removeWebApp(launcher.selectedItem.webAppSlug, launcher.selectedItem.title);
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Delete && (searchField.text === "" || launcher.listNavigated) && launcher.selectedItem && launcher.selectedItem.kind === "clipboard") {
                                    launcher.deleteClipboardItem(launcher.selectedItem);
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                                    if (event.key === Qt.Key_Backtab) {
                                        launcher.activeScope = "";
                                        event.accepted = true;
                                        return;
                                    }
                                    if (launcher.tryScopeTabComplete()) {
                                        event.accepted = true;
                                        return;
                                    }
                                }

                                if (event.key === Qt.Key_Backspace && searchField.text === "") {
                                    if (launcher.activeScope !== "") {
                                        launcher.activeScope = "";
                                        event.accepted = true;
                                        return;
                                    }
                                    if (launcher.browseMode !== "") {
                                        launcher.browseMode = "";
                                        launcher.quickLookOpen = false;
                                        event.accepted = true;
                                        return;
                                    }
                                }

                                if (event.key === Qt.Key_Space && !(event.modifiers & Qt.ControlModifier)) {
                                    if (launcher.expanded && (launcher.listNavigated || searchField.text === "")) {
                                        launcher.toggleQuickLook(true);
                                        event.accepted = true;
                                        return;
                                    }
                                }

                                if (event.key === Qt.Key_Left && launcher.effectiveMode === "emoji" && (searchField.text === "" || launcher.listNavigated)) {
                                    launcher.listNavigated = true;
                                    launcher.selectedIndex = Math.max(0, launcher.selectedIndex - 1);
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Right && launcher.effectiveMode === "emoji" && (searchField.text === "" || launcher.listNavigated)) {
                                    const maxR = Math.max(0, launcher.displayedResults.length - 1);
                                    launcher.listNavigated = true;
                                    launcher.selectedIndex = Math.min(maxR, launcher.selectedIndex + 1);
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Up) {
                                    if (launcher.effectiveMode === "emoji" && launcher.expanded) {
                                        const colsUp = Math.max(1, emojiGrid.columns);
                                        launcher.listNavigated = true;
                                        launcher.selectedIndex = Math.max(0, launcher.selectedIndex - colsUp);
                                    } else if (searchField.text === "" && launcher.browseMode === "" && launcher.recentQueries.length > 0) {
                                        const nextHist = Math.min(launcher.recentQueries.length - 1, launcher.historyCursor + 1);
                                        launcher.historyCursor = nextHist;
                                        launcher.query = launcher.recentQueries[nextHist] || "";
                                        searchField.cursorPosition = searchField.text.length;
                                    } else if (launcher.expanded) {
                                        launcher.listNavigated = true;
                                        launcher.selectedIndex = Math.max(0, launcher.selectedIndex - 1);
                                    }
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Down) {
                                    if (launcher.effectiveMode === "emoji" && launcher.expanded) {
                                        const colsDn = Math.max(1, emojiGrid.columns);
                                        const maxDn = Math.max(0, launcher.displayedResults.length - 1);
                                        launcher.listNavigated = true;
                                        launcher.selectedIndex = Math.min(maxDn, launcher.selectedIndex + colsDn);
                                        event.accepted = true;
                                        return;
                                    }
                                    if (launcher.historyCursor > 0) {
                                        launcher.historyCursor -= 1;
                                        launcher.query = launcher.recentQueries[launcher.historyCursor] || "";
                                        event.accepted = true;
                                        return;
                                    }
                                    if (launcher.historyCursor === 0) {
                                        launcher.historyCursor = -1;
                                        launcher.query = "";
                                        event.accepted = true;
                                        return;
                                    }
                                    if (launcher.expanded) {
                                        const maxIdx = Math.max(0, launcher.displayedResults.length - 1);
                                        launcher.listNavigated = true;
                                        launcher.selectedIndex = Math.min(maxIdx, launcher.selectedIndex + 1);
                                    }
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                    launcher.activateSelected();
                                    event.accepted = true;
                                }
                            }
                        }

                        // Scope Tab completion hint
                        Rectangle {
                            visible: launcher.scopeAutocompleteHint !== ""
                            implicitHeight: 22
                            implicitWidth: scopeHintTxt.implicitWidth + 12
                            radius: Tokens.radiusPill
                            color: launcher.rgbaTint(Tokens.accentBlue, 0.22)
                            border.color: launcher.rgbaTint(Tokens.accentBlue, 0.45)
                            border.width: 1

                            Text {
                                id: scopeHintTxt
                                anchors.centerIn: parent
                                text: launcher.scopeAutocompleteHint
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.accentBlue
                            }
                        }

                        // Inline toast pill
                        Rectangle {
                            visible: launcher.toastText !== ""
                            implicitHeight: 22
                            implicitWidth: toastLabel.implicitWidth + 12
                            radius: Tokens.radiusPill
                            color: launcher.rgbaTint(Tokens.green, 0.22)
                            border.color: launcher.rgbaTint(Tokens.green, 0.45)
                            border.width: 1

                            Text {
                                id: toastLabel
                                anchors.centerIn: parent
                                text: launcher.toastText
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.green
                            }
                        }

                        // Quick Look Toggle inside pill (only visible when expanded)
                        Rectangle {
                            visible: launcher.expanded && launcher.selectedItem !== null
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: 14
                            color: launcher.quickLookOpen ? Tokens.accentMauve : (qlBtnMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08))

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "info"
                                size: 13
                                color: launcher.quickLookOpen ? Tokens.accentText : Tokens.text
                            }

                            MouseArea {
                                id: qlBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(m) { m.accepted = true; launcher.toggleQuickLook(true); }
                            }
                        }
                    }
                }

                // Right 5 Circular Floating Glass Orbs (matching macOS Tahoe)
                Repeater {
                    model: [
                        { mode: "apps",      label: "Applications (^1)", icon: "launcher" },
                        { mode: "files",     label: "Files (^2)",        icon: "folder" },
                        { mode: "actions",   label: "Actions (^3)",      icon: "sparkles" },
                        { mode: "clipboard", label: "Clipboard (^4)",    icon: "clipboard" },
                        { mode: "emoji",     label: "Emoji (^5)",        icon: "emoji" }
                    ]

                    delegate: Rectangle {
                        id: modeOrb
                        required property var modelData
                        readonly property bool activeOrb: launcher.browseMode === modeOrb.modelData.mode

                        Layout.preferredWidth: 48
                        Layout.preferredHeight: 48
                        radius: 24
                        color: modeOrb.activeOrb
                               ? launcher.rgbaTint(Tokens.accentMauve, 0.85)
                               : (orbMouse.containsMouse ? launcher.rgbaTint(Tokens.surface1, 0.56) : launcher.rgbaTint(Tokens.base, 0.44))
                        border.color: modeOrb.activeOrb ? Qt.rgba(1, 1, 1, 0.40) : Qt.rgba(1, 1, 1, 0.20)
                        border.width: 1

                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                        MonoIcon {
                            anchors.centerIn: parent
                            name: modeOrb.modelData.icon
                            size: 18
                            color: modeOrb.activeOrb ? Tokens.accentText : Qt.rgba(1, 1, 1, 0.88)
                        }

                        ToolTip.visible: orbMouse.containsMouse
                        ToolTip.delay: 350
                        ToolTip.text: modeOrb.modelData.label

                        MouseArea {
                            id: orbMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(m) {
                                m.accepted = true;
                                launcher.setBrowseMode(modeOrb.modelData.mode);
                            }
                        }
                    }
                }
            }

            // 2. STAGE 2 & 3: Progressive Downward Expansion Results Card (only visible when expanded!)
            Rectangle {
                id: resultsDrawer

                readonly property int chipStripH: (launcher.parsedMeta.chips.length > 0 || launcher.filesLoading) ? 30 : 0
                readonly property int browseSubbarH: (launcher.browseMode === "apps" || launcher.browseMode === "files" || launcher.effectiveMode === "clipboard" || launcher.effectiveMode === "emoji") ? 32 : 0
                readonly property int footerH: 24
                readonly property int rowsHeight: {
                    const list = launcher.displayedResults;
                    if (!list || list.length === 0) return 96;
                    if (launcher.effectiveMode === "emoji") {
                        const rows = Math.ceil(list.length / 9);
                        return Math.min(340, Math.max(120, rows * 60 + 8));
                    }
                    let total = 0;
                    for (let i = 0; i < Math.min(list.length, 10); i++) {
                        const it = list[i];
                        if (it.showSectionHeader) total += 24;
                        total += it.isHero ? 64 : ((it.kind === "clipboard" && it.thumbPath) ? 58 : 44);
                        total += 3;
                    }
                    return total;
                }
                readonly property int targetDrawerHeight: !launcher.expanded
                    ? 0
                    : Math.min(490, Math.max(118, chipStripH + browseSubbarH + footerH + rowsHeight + 30))

                width: parent.width
                height: targetDrawerHeight
                visible: height > 4
                opacity: launcher.expanded ? 1.0 : 0.0
                radius: 20
                color: launcher.rgbaTint(Tokens.base, 0.50)
                border.color: Qt.rgba(1, 1, 1, 0.18)
                border.width: 1
                clip: true

                Behavior on height { NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: Tokens.animFast } }

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(mouse) { mouse.accepted = true; }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceMd
                    spacing: 6

                    // Browse Mode Sub-bar (Apps / Files / Clipboard / Emoji pills)
                    RowLayout {
                        Layout.fillWidth: true
                        visible: launcher.browseMode === "apps" || launcher.browseMode === "files" || launcher.effectiveMode === "clipboard" || launcher.effectiveMode === "emoji"
                        spacing: 6

                        Repeater {
                            model: launcher.browseMode === "apps"
                                ? ["All", "Productivity", "Dev", "Media", "Web", "System"]
                                : []

                            delegate: Rectangle {
                                id: catPill
                                required property string modelData
                                readonly property bool selected: launcher.appCategory === catPill.modelData
                                implicitHeight: 24
                                implicitWidth: catLbl.implicitWidth + 16
                                radius: 12
                                color: catPill.selected ? Tokens.accentMauve : (catM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07))

                                Text {
                                    id: catLbl
                                    anchors.centerIn: parent
                                    text: catPill.modelData
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: catPill.selected ? Font.DemiBold : Font.Medium
                                    color: catPill.selected ? Tokens.accentText : Tokens.text
                                }

                                MouseArea {
                                    id: catM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { launcher.appCategory = catPill.modelData; launcher.selectedIndex = 0; }
                                }
                            }
                        }

                        Text {
                            visible: launcher.browseMode === "files"
                            text: "Sort:"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.subtext0
                        }

                        Repeater {
                            model: launcher.browseMode === "files"
                                ? [
                                    { id: "relevance", label: "Best Match" },
                                    { id: "modified",  label: "Date Modified" },
                                    { id: "name",      label: "Name" },
                                    { id: "size",      label: "Size" }
                                ]
                                : []

                            delegate: Rectangle {
                                id: sortPill
                                required property var modelData
                                readonly property bool selected: launcher.fileSortBy === sortPill.modelData.id
                                implicitHeight: 24
                                implicitWidth: sortLbl.implicitWidth + 16
                                radius: 12
                                color: sortPill.selected ? Tokens.accentBlue : (sortM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07))

                                Text {
                                    id: sortLbl
                                    anchors.centerIn: parent
                                    text: sortPill.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: sortPill.selected ? Font.DemiBold : Font.Medium
                                    color: sortPill.selected ? Tokens.accentText : Tokens.text
                                }

                                MouseArea {
                                    id: sortM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { launcher.fileSortBy = sortPill.modelData.id; launcher.selectedIndex = 0; }
                                }
                            }
                        }

                        Repeater {
                            model: launcher.effectiveMode === "clipboard"
                                ? ["All", "Text", "Images"]
                                : []

                            delegate: Rectangle {
                                id: clipCatPill
                                required property string modelData
                                readonly property bool selected: launcher.clipCategory === clipCatPill.modelData
                                implicitHeight: 24
                                implicitWidth: clipCatLbl.implicitWidth + 16
                                radius: 12
                                color: clipCatPill.selected ? Tokens.accentMauve : (clipCatM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07))

                                Text {
                                    id: clipCatLbl
                                    anchors.centerIn: parent
                                    text: clipCatPill.modelData
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: clipCatPill.selected ? Font.DemiBold : Font.Medium
                                    color: clipCatPill.selected ? Tokens.accentText : Tokens.text
                                }

                                MouseArea {
                                    id: clipCatM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { launcher.clipCategory = clipCatPill.modelData; launcher.selectedIndex = 0; }
                                }
                            }
                        }

                        Repeater {
                            model: launcher.effectiveMode === "emoji"
                                ? ["All", "Recent", "Smileys", "People", "Animals", "Food", "Activities", "Travel", "Objects", "Symbols"]
                                : []

                            delegate: Rectangle {
                                id: emojiCatPill
                                required property string modelData
                                readonly property bool selected: launcher.emojiCategory === emojiCatPill.modelData
                                visible: emojiCatPill.modelData !== "Recent" || launcher.recentEmojis.length > 0
                                implicitHeight: 24
                                implicitWidth: emojiCatLbl.implicitWidth + 12
                                radius: 12
                                color: emojiCatPill.selected ? Tokens.yellow : (emojiCatM.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.07))

                                Text {
                                    id: emojiCatLbl
                                    anchors.centerIn: parent
                                    text: emojiCatPill.modelData
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: emojiCatPill.selected ? Font.DemiBold : Font.Medium
                                    color: emojiCatPill.selected ? Tokens.accentText : Tokens.text
                                }

                                MouseArea {
                                    id: emojiCatM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { launcher.emojiCategory = emojiCatPill.modelData; launcher.selectedIndex = 0; }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            visible: launcher.effectiveMode === "clipboard" && launcher.clipboardItems.length > 0
                            implicitHeight: 24
                            implicitWidth: clearClipRow.implicitWidth + 14
                            radius: 12
                            color: clearClipM.containsMouse ? launcher.rgbaTint(Tokens.red, 0.28) : launcher.rgbaTint(Tokens.red, 0.14)
                            border.color: launcher.rgbaTint(Tokens.red, 0.38)
                            border.width: 1

                            RowLayout {
                                id: clearClipRow
                                anchors.centerIn: parent
                                spacing: 4

                                MonoIcon {
                                    name: "close"
                                    size: 10
                                    color: Tokens.red
                                }

                                Text {
                                    text: "Clear"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    color: Tokens.red
                                }
                            }

                            MouseArea {
                                id: clearClipM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: launcher.clearClipboardHistory()
                            }
                        }
                    }

                    // Active macOS Operator & Boolean Filter Chips
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        visible: launcher.parsedMeta.chips.length > 0 || launcher.filesLoading

                        Repeater {
                            model: launcher.parsedMeta.chips

                            delegate: Rectangle {
                                id: chipRect
                                required property var modelData
                                readonly property color chipAccent: chipRect.modelData.kind === "exclude"
                                    ? Tokens.red
                                    : (chipRect.modelData.kind === "bool" ? Tokens.accentBlue : Tokens.accentMauve)
                                implicitHeight: 21
                                implicitWidth: chipTxt.implicitWidth + 14
                                radius: Tokens.radiusPill
                                color: launcher.rgbaTint(chipRect.chipAccent, 0.18)
                                border.color: launcher.rgbaTint(chipRect.chipAccent, 0.38)
                                border.width: 1

                                Text {
                                    id: chipTxt
                                    anchors.centerIn: parent
                                    text: chipRect.modelData.label || ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    color: chipRect.chipAccent
                                }
                            }
                        }

                        Text {
                            visible: launcher.filesLoading
                            text: "Searching…"
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.subtext0
                        }
                    }

                    // Split Pane: Grouped Results List (left) + Quick Look Preview (right)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: Tokens.spaceSm

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: resultsList
                                anchors.fill: parent
                                visible: launcher.effectiveMode !== "emoji"
                                clip: true
                                spacing: 3
                                model: launcher.effectiveMode === "emoji" ? [] : launcher.displayedResults
                                currentIndex: launcher.selectedIndex

                                onCurrentIndexChanged: {
                                    if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain);
                                }

                                delegate: Column {
                                    id: delegateWrap
                                    required property var modelData
                                    required property int index
                                    readonly property bool isSelected: delegateWrap.index === launcher.selectedIndex
                                    readonly property bool isHeroRow: !!delegateWrap.modelData.isHero
                                    readonly property int rowHeight: delegateWrap.isHeroRow ? 62 : ((delegateWrap.modelData.kind === "clipboard" && delegateWrap.modelData.thumbPath) ? 56 : 44)

                                    width: resultsList.width
                                    spacing: 2

                                    // macOS Spotlight Grouped Section Header
                                    Text {
                                        visible: !!delegateWrap.modelData.showSectionHeader
                                        text: delegateWrap.modelData.section || ""
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        color: Tokens.subtext0
                                        leftPadding: 8
                                        topPadding: delegateWrap.index === 0 ? 0 : 4
                                        bottomPadding: 2
                                    }

                                    Rectangle {
                                        width: delegateWrap.width
                                        height: delegateWrap.rowHeight
                                        radius: 12
                                        color: delegateWrap.isSelected
                                               ? (delegateWrap.isHeroRow ? launcher.rgbaTint(Tokens.accentMauve, 0.25) : Qt.rgba(1, 1, 1, 0.13))
                                               : (delegateWrap.isHeroRow ? launcher.rgbaTint(Tokens.accentMauve, 0.12) : "transparent")
                                        border.color: delegateWrap.isHeroRow
                                                      ? launcher.rgbaTint(Tokens.accentMauve, delegateWrap.isSelected ? 0.55 : 0.28)
                                                      : (delegateWrap.isSelected ? Qt.rgba(1, 1, 1, 0.16) : "transparent")
                                        border.width: 1

                                        MouseArea {
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onEntered: launcher.selectedIndex = delegateWrap.index
                                            onClicked: {
                                                launcher.selectedIndex = delegateWrap.index;
                                                launcher.activateItem(delegateWrap.modelData);
                                            }
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10

                                            Item {
                                                Layout.preferredWidth: delegateWrap.isHeroRow ? 36 : (delegateWrap.modelData.thumbPath ? 42 : 28)
                                                Layout.preferredHeight: delegateWrap.isHeroRow ? 36 : (delegateWrap.modelData.thumbPath ? 42 : 28)

                                                IconImage {
                                                    anchors.centerIn: parent
                                                    width: 26
                                                    height: 26
                                                    visible: delegateWrap.modelData.iconSource && delegateWrap.modelData.iconSource !== "" && !String(delegateWrap.modelData.iconSource).startsWith("/")
                                                    source: (delegateWrap.modelData.iconSource && !String(delegateWrap.modelData.iconSource).startsWith("/")) ? Quickshell.iconPath(delegateWrap.modelData.iconSource, "application-x-executable") : ""
                                                }

                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 26
                                                    height: 26
                                                    fillMode: Image.PreserveAspectFit
                                                    asynchronous: true
                                                    visible: delegateWrap.modelData.iconSource && String(delegateWrap.modelData.iconSource).startsWith("/")
                                                    source: (delegateWrap.modelData.iconSource && String(delegateWrap.modelData.iconSource).startsWith("/")) ? ("file://" + delegateWrap.modelData.iconSource) : ""
                                                }

                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: 8
                                                    clip: true
                                                    visible: !!delegateWrap.modelData.thumbPath
                                                    color: Tokens.crust

                                                    Image {
                                                        anchors.fill: parent
                                                        fillMode: Image.PreserveAspectCrop
                                                        asynchronous: true
                                                        source: delegateWrap.modelData.thumbPath ? ("file://" + delegateWrap.modelData.thumbPath) : ""
                                                    }
                                                }

                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: 8
                                                    visible: !delegateWrap.modelData.thumbPath && !(delegateWrap.modelData.iconSource && delegateWrap.modelData.iconSource !== "")
                                                    color: delegateWrap.modelData.iconName === "sidr"
                                                           ? "transparent"
                                                           : launcher.rgbaTint(delegateWrap.modelData.badgeColor || Tokens.accentMauve, delegateWrap.isHeroRow ? 0.24 : 0.16)

                                                    MonoIcon {
                                                        anchors.centerIn: parent
                                                        name: delegateWrap.modelData.iconName || "search"
                                                        size: delegateWrap.modelData.iconName === "sidr"
                                                              ? (delegateWrap.isHeroRow ? 32 : 26)
                                                              : (delegateWrap.isHeroRow ? 17 : 14)
                                                        color: delegateWrap.modelData.badgeColor || Tokens.accentMauve
                                                    }
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: delegateWrap.modelData.title || ""
                                                    font.family: delegateWrap.isHeroRow && (delegateWrap.modelData.kind === "calc" || delegateWrap.modelData.kind === "unit" || delegateWrap.modelData.kind === "currency")
                                                                 ? Tokens.fontMono
                                                                 : Tokens.fontSans
                                                    font.pixelSize: delegateWrap.isHeroRow ? Tokens.fontSizeLg + 2 : Tokens.fontSizeMd
                                                    font.weight: delegateWrap.isHeroRow || delegateWrap.isSelected ? Font.DemiBold : Font.Medium
                                                    color: delegateWrap.isHeroRow ? Tokens.accentMauve : Tokens.text
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    visible: (delegateWrap.modelData.subtitle || "") !== ""
                                                    text: delegateWrap.modelData.subtitle || ""
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: Tokens.subtext0
                                                    elide: Text.ElideMiddle
                                                }
                                            }

                                            // Inline Name Edit / Rename pill for Web App installer
                                            Rectangle {
                                                visible: delegateWrap.modelData.kind === "webapp_install" && launcher.webAppEditingName
                                                implicitHeight: 24
                                                Layout.preferredWidth: 148
                                                radius: 7
                                                color: launcher.rgbaTint(Tokens.crust, 0.78)
                                                border.color: Tokens.accentBlue
                                                border.width: 1

                                                TextInput {
                                                    id: inlineWebAppNameField
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 8
                                                    anchors.rightMargin: 8
                                                    verticalAlignment: TextInput.AlignVCenter
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: Tokens.fontSizeXs
                                                    color: Tokens.text
                                                    selectionColor: Tokens.accentBlue
                                                    selectedTextColor: Tokens.accentText
                                                    clip: true
                                                    text: launcher.webAppCustomName
                                                    onVisibleChanged: {
                                                        if (visible) {
                                                            forceActiveFocus();
                                                            selectAll();
                                                        }
                                                    }
                                                    onTextEdited: launcher.webAppCustomName = text
                                                    Keys.onReturnPressed: function(ev) {
                                                        launcher.installWebAppItem(delegateWrap.modelData);
                                                        ev.accepted = true;
                                                    }
                                                    Keys.onEnterPressed: function(ev) {
                                                        launcher.installWebAppItem(delegateWrap.modelData);
                                                        ev.accepted = true;
                                                    }
                                                    Keys.onEscapePressed: function(ev) {
                                                        launcher.webAppEditingName = false;
                                                        searchField.forceActiveFocus();
                                                        ev.accepted = true;
                                                    }
                                                }
                                            }

                                            Rectangle {
                                                visible: delegateWrap.modelData.kind === "webapp_install" && !launcher.webAppEditingName
                                                implicitHeight: 22
                                                implicitWidth: renamePillRow.implicitWidth + 12
                                                radius: 6
                                                color: renamePillMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                                                border.color: Qt.rgba(1, 1, 1, 0.18)
                                                border.width: 1

                                                RowLayout {
                                                    id: renamePillRow
                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    MonoIcon {
                                                        name: "sliders"
                                                        size: 10
                                                        color: Tokens.subtext1
                                                    }

                                                    Text {
                                                        text: "Rename (F2)"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 10
                                                        color: Tokens.subtext1
                                                    }
                                                }

                                                MouseArea {
                                                    id: renamePillMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: function(m) {
                                                        m.accepted = true;
                                                        launcher.selectedIndex = delegateWrap.index;
                                                        launcher.webAppCustomName = launcher.webAppCustomName !== "" ? launcher.webAppCustomName : (delegateWrap.modelData.defaultTitle || "");
                                                        launcher.webAppEditingName = true;
                                                    }
                                                }
                                            }

                                            // Remove Web App button for existing X-Sidr-WebApp=true entries
                                            Rectangle {
                                                visible: !!(delegateWrap.modelData.isWebApp && delegateWrap.modelData.webAppSlug && (delegateWrap.isSelected || removeWaMouse.containsMouse))
                                                implicitHeight: 22
                                                implicitWidth: removeWaRow.implicitWidth + 12
                                                radius: 6
                                                color: removeWaMouse.containsMouse ? launcher.rgbaTint(Tokens.red, 0.28) : launcher.rgbaTint(Tokens.red, 0.14)
                                                border.color: launcher.rgbaTint(Tokens.red, 0.45)
                                                border.width: 1

                                                RowLayout {
                                                    id: removeWaRow
                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    MonoIcon {
                                                        name: "close"
                                                        size: 10
                                                        color: Tokens.red
                                                    }

                                                    Text {
                                                        text: "Remove Web App"
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 10
                                                        font.weight: Font.Medium
                                                        color: Tokens.red
                                                    }
                                                }

                                                MouseArea {
                                                    id: removeWaMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: function(m) {
                                                        m.accepted = true;
                                                        launcher.removeWebApp(delegateWrap.modelData.webAppSlug, delegateWrap.modelData.title);
                                                    }
                                                }
                                            }

                                            // Remove button for individual Clipboard entries
                                            Rectangle {
                                                visible: delegateWrap.modelData.kind === "clipboard" && (delegateWrap.isSelected || removeClipMouse.containsMouse)
                                                implicitHeight: 22
                                                implicitWidth: 22
                                                radius: 6
                                                color: removeClipMouse.containsMouse ? launcher.rgbaTint(Tokens.red, 0.28) : Qt.rgba(1, 1, 1, 0.06)
                                                border.color: removeClipMouse.containsMouse ? launcher.rgbaTint(Tokens.red, 0.45) : Qt.rgba(1, 1, 1, 0.14)
                                                border.width: 1

                                                MonoIcon {
                                                    anchors.centerIn: parent
                                                    name: "close"
                                                    size: 10
                                                    color: removeClipMouse.containsMouse ? Tokens.red : Tokens.subtext1
                                                }

                                                MouseArea {
                                                    id: removeClipMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: function(m) {
                                                        m.accepted = true;
                                                        launcher.selectedIndex = delegateWrap.index;
                                                        launcher.deleteClipboardItem(delegateWrap.modelData);
                                                    }
                                                }
                                            }

                                            // Category or Quick Key Badge
                                            Rectangle {
                                                visible: (delegateWrap.modelData.badge || "") !== ""
                                                implicitHeight: 20
                                                implicitWidth: rowBadgeTxt.implicitWidth + 12
                                                radius: 6
                                                color: launcher.rgbaTint(delegateWrap.modelData.badgeColor || Tokens.accentMauve, 0.16)
                                                border.color: launcher.rgbaTint(delegateWrap.modelData.badgeColor || Tokens.accentMauve, 0.34)
                                                border.width: 1

                                                Text {
                                                    id: rowBadgeTxt
                                                    anchors.centerIn: parent
                                                    text: delegateWrap.modelData.badge || ""
                                                    font.family: Tokens.fontMono
                                                    font.pixelSize: 10
                                                    font.weight: Font.Medium
                                                    color: delegateWrap.modelData.badgeColor || Tokens.accentMauve
                                                }
                                            }

                                            Text {
                                                visible: delegateWrap.isSelected
                                                text: "↵"
                                                font.family: Tokens.fontMono
                                                font.pixelSize: Tokens.fontSizeSm
                                                color: Tokens.subtext1
                                            }
                                        }
                                    }
                                }
                            }

                            GridView {
                                id: emojiGrid
                                readonly property int columns: 9
                                anchors.fill: parent
                                visible: launcher.effectiveMode === "emoji" && launcher.displayedResults.length > 0
                                clip: true
                                cellWidth: Math.max(48, Math.floor(width / columns))
                                cellHeight: 60
                                model: launcher.effectiveMode === "emoji" ? launcher.displayedResults : []
                                currentIndex: launcher.selectedIndex

                                onCurrentIndexChanged: {
                                    if (currentIndex >= 0) positionViewAtIndex(currentIndex, GridView.Contain);
                                }

                                delegate: Item {
                                    id: emojiCell
                                    required property var modelData
                                    required property int index
                                    readonly property bool isSelected: emojiCell.index === launcher.selectedIndex

                                    width: emojiGrid.cellWidth
                                    height: emojiGrid.cellHeight

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: 12
                                        color: emojiCell.isSelected
                                               ? launcher.rgbaTint(Tokens.yellow, 0.22)
                                               : (emojiCellMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                                        border.color: emojiCell.isSelected
                                                      ? launcher.rgbaTint(Tokens.yellow, 0.65)
                                                      : (emojiCellMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : "transparent")
                                        border.width: 1
                                        scale: emojiCell.isSelected ? 1.06 : 1.0

                                        Behavior on scale { NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on color { ColorAnimation { duration: Tokens.animFast } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: emojiCell.modelData.emoji || ""
                                            font.family: "Noto Color Emoji, Apple Color Emoji, Segoe UI Emoji, sans-serif"
                                            font.pixelSize: 28
                                        }

                                        MouseArea {
                                            id: emojiCellMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onEntered: launcher.selectedIndex = emojiCell.index
                                            onClicked: {
                                                launcher.selectedIndex = emojiCell.index;
                                                launcher.activateItem(emojiCell.modelData);
                                            }
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                visible: launcher.displayedResults.length === 0 && !launcher.filesLoading
                                spacing: 6

                                MonoIcon {
                                    Layout.alignment: Qt.AlignHCenter
                                    name: launcher.effectiveMode === "clipboard" ? "clipboard" : (launcher.effectiveMode === "emoji" ? "emoji" : "search")
                                    size: 24
                                    color: Tokens.overlay0
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: launcher.effectiveMode === "clipboard"
                                          ? (launcher.cfgClipHistoryEnabled ? "No matching clipboard entries" : "Clipboard history disabled in Settings")
                                          : (launcher.effectiveMode === "emoji" ? "No matching emoji" : "No Scout matches")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    color: Tokens.subtext0
                                }
                            }
                        }

                        QuickLookPane {
                            id: quickLook
                            visible: launcher.quickLookOpen
                            Layout.preferredWidth: launcher.quickLookOpen ? 390 : 0
                            Layout.fillHeight: true
                            activeItem: launcher.selectedItem
                            previewData: launcher.quickLookData
                            loading: launcher.quickLookLoading
                            onOpenRequested: function(it) { launcher.activateItem(it); }
                            onRevealRequested: function(fp) { launcher.revealInFileManager(fp); }
                            onCopyRequested: function(it) { launcher.copyItem(it); }
                            onRemoveWebAppRequested: function(it) {
                                if (it && it.webAppSlug) launcher.removeWebApp(it.webAppSlug, it.title);
                            }
                            onCloseRequested: launcher.quickLookOpen = false
                        }
                    }

                    // Bottom Status Bar (Hold Ctrl reveals full path; otherwise shows macOS keyword tip)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        Text {
                            Layout.fillWidth: true
                            visible: launcher.ctrlHeld && launcher.selectedItem && ((launcher.selectedItem.path || "") !== "" || (launcher.selectedItem.detail || "") !== "")
                            text: launcher.selectedItem ? (launcher.selectedItem.path || launcher.selectedItem.detail || "") : ""
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.accentBlue
                            elide: Text.ElideMiddle
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: !(launcher.ctrlHeld && launcher.selectedItem && ((launcher.selectedItem.path || "") !== "" || (launcher.selectedItem.detail || "") !== ""))
                            text: launcher.effectiveMode === "emoji"
                                  ? ((launcher.selectedItem && launcher.selectedItem.kind === "emoji" ? (launcher.selectedItem.emoji + "  " + launcher.selectedItem.title + "  ·  ") : "") + "↵ Copy · ↑↓←→ Navigate · ^C Copy · Esc Close")
                                  : (launcher.effectiveMode === "clipboard"
                                     ? "↵ Copy · Space Quick Look · ^C Copy · Del Remove · Esc Close"
                                     : "kind: · modified: · AND/OR/NOT · Tab Scope · Space Quick Look · Hold Ctrl Path")
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.overlay0
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: launcher.filesBackend !== "" && launcher.fileResults.length > 0
                            text: launcher.filesBackend
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.overlay0
                        }
                    }
                }
            }
        }
    }
}
