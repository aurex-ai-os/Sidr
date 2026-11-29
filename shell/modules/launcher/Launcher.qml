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
import "SpotlightEngine.js" as Spotlight

PanelWindow {
    id: launcher

    property var configStore: null

    property bool open: false
    property int selectedIndex: 0
    property string query: ""
    property string browseMode: "apps"   // "apps" | "files" | "actions" | "clipboard"
    property string activeScope: ""      // "" | "files" | "settings" | "bookmarks" | "clipboard" | "ai"
    property bool quickLookOpen: false
    property bool listNavigated: false
    property bool ctrlHeld: false
    property string toastText: ""

    // Persistent frequency & query history (~/.local/share/sidr/launcher-state.json)
    property var appFrequency: ({})
    property var recentQueries: []
    property int historyCursor: -1

    // Async backend results (populated only while open)
    property var fileResults: []
    property bool filesLoading: false
    property string filesBackend: ""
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
    signal settingsTabRequested(string tabId)
    signal captureRegionRequested()
    signal ocrRequested()

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string scriptsDir: homeDir + "/.config/hypr/scripts"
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

    function rgbaTint(c, a) { return Qt.rgba(c.r, c.g, c.b, a); }

    readonly property string activeMode: launcher.effectiveMode
    readonly property string effectiveMode: {
        if (launcher.legacyPrefixMode !== "") return launcher.legacyPrefixMode;
        if (launcher.activeScope !== "") return launcher.activeScope;
        if (launcher.parsedMeta.shortcutMode === "clipboard") return "clipboard";
        if (launcher.parsedMeta.shortcutMode === "settings") return "settings";
        if (launcher.parsedMeta.shortcutMode === "web") return "web";
        if (launcher.parsedMeta.shortcutMode === "files" || launcher.parsedMeta.needsFiles) {
            if (launcher.browseMode === "apps") return "files";
        }
        return launcher.browseMode;
    }

    readonly property var scopeDescriptor: {
        const map = {
            "files":     { label: "Files",     color: Tokens.accentBlue,     icon: "folder" },
            "settings":  { label: "Settings",  color: Tokens.teal,     icon: "settings" },
            "bookmarks": { label: "Bookmarks", color: Tokens.yellow,   icon: "lens" },
            "clipboard": { label: "Clipboard", color: Tokens.accentMauve,    icon: "clipboard" },
            "ai":        { label: "Ask AI",    color: Tokens.accentLavender, icon: "sparkles" }
        };
        return map[launcher.activeScope] || null;
    }

    readonly property string scopeAutocompleteHint: {
        if (launcher.activeScope !== "") return "";
        const t = launcher.trimmedQuery.toLowerCase();
        if (t === "files" || t === "file") return "Tab -> Search Files";
        if (t === "settings" || t === "setting") return "Tab -> Search Settings";
        if (t === "bookmarks" || t === "bookmark") return "Tab -> Search Bookmarks";
        if (t === "clipboard" || t === "clip") return "Tab -> Search Clipboard";
        if (t === "ask ai" || t === "ai") return "Tab -> Ask AI (Phase 6)";
        return "";
    }

    // Instant Calculator & Unit/Currency Evaluation (< 1ms)
    readonly property var instantHero: {
        if (launcher.effectiveMode === "clipboard" || launcher.effectiveMode === "keybinds" || launcher.effectiveMode === "shell" || launcher.effectiveMode === "ai")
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
        const m = launcher.trimmedQuery.match(/^(?:define|def)\s+([a-zA-Z-]{2,32})$/i);
        return m ? m[1].toLowerCase() : "";
    }

    // Settings Index Items
    readonly property var settingsIndex: [
        { title: "Quick Settings",       subtitle: "Most used toggles, appearance & layout", tabId: "quick",      keywords: "quick dashboard overview toggles" },
        { title: "General Preferences",  subtitle: "Shell startup, defaults & behavior",     tabId: "general",    keywords: "general startup clock format" },
        { title: "Top Panel & Bar",      subtitle: "Menu bar height, widgets & Dynamic Notch", tabId: "bar",      keywords: "panel bar notch clock battery" },
        { title: "Wallpaper & Background", subtitle: "Static & live mpvpaper wallpapers",   tabId: "background", keywords: "wallpaper background video image" },
        { title: "Themes & Liquid Glass", subtitle: "Catppuccin palettes, accent, blur & reduced motion", tabId: "themes", keywords: "theme dark glass accent color blur reduced motion" },
        { title: "Interface & Dock",     subtitle: "Traffic lights, dock dodge, icon size & OSD", tabId: "interface", keywords: "dock traffic lights osd notifications" },
        { title: "Spotlight & Search",   subtitle: "Categories, excluded folders & clipboard history", tabId: "spotlight", keywords: "spotlight search launcher excluded clipboard" },
        { title: "Services & AI",        subtitle: "Clipboard clear, Audio, Bluetooth & AI backend", tabId: "ai",      keywords: "services ai audio bluetooth cliphist" },
        { title: "Advanced & Performance", subtitle: "Potato-PC mode, reduced motion & diagnostics", tabId: "advanced", keywords: "advanced potato performance motion lock" },
        { title: "About Sidr",           subtitle: "Build info & desktop stack",             tabId: "about",      keywords: "about version sidr" }
    ]

    // Built-in Quick Actions Library (System + Shell + Text Transforms)
    readonly property var quickActionsCatalog: [
        { id: "lock",          title: "Lock Screen",             subtitle: "Engage Liquid Glass PAM lock screen",     category: "System",    iconName: "lock",      keywords: "lock sleep suspend security" },
        { id: "overview",      title: "Mission Control",         subtitle: "Open macOS-style workspace & window overview", category: "System", iconName: "window",    keywords: "mission control expose workspaces windows" },
        { id: "nightlight",    title: "Toggle Night Light",      subtitle: (launcher.configStore && launcher.configStore.nightLightEnabled) ? "Currently On (4200K) — Click to disable" : "Warm 4200K evening display filter", category: "Display", iconName: "moon", keywords: "night light blue light hyprsunset redshift" },
        { id: "potato",        title: "Toggle Potato-PC Mode",   subtitle: (launcher.configStore && launcher.configStore.potatoMode) ? "Currently On (Zero-cost FX) — Disable" : "Disable heavy blur & animations cleanly", category: "Performance", iconName: "sliders", keywords: "potato performance reduced motion fx low spec" },
        { id: "reload",        title: "Reload Shell",            subtitle: "Restart Quickshell daemon seamlessly",    category: "Shell",     iconName: "refresh",   keywords: "reload restart quickshell sidr refresh" },
        { id: "colorpicker",   title: "Pick Screen Color",       subtitle: "Sample any pixel hex code via hyprpicker", category: "Capture",  iconName: "palette",   keywords: "color picker eyedropper hex hyprpicker" },
        { id: "screenshot",    title: "Screenshot Region",       subtitle: "Capture a screen area with annotation/save", category: "Capture", iconName: "region",   keywords: "screenshot snip capture grim slurp" },
        { id: "ocr",           title: "OCR Screen Text",         subtitle: "Extract text from screen region to clipboard", category: "Capture", iconName: "scan-text", keywords: "ocr extract text tesseract lens" },
        { id: "trash",         title: "Empty Trash",             subtitle: "Permanently remove files from XDG Trash", category: "System",    iconName: "close",     keywords: "empty trash bin clean" },
        { id: "tr_upper",      title: "Clipboard -> UPPERCASE",  subtitle: "Convert clipboard text to uppercase",     category: "Transform", iconName: "clipboard", keywords: "uppercase caps text transform clipboard" },
        { id: "tr_lower",      title: "Clipboard -> lowercase",  subtitle: "Convert clipboard text to lowercase",     category: "Transform", iconName: "clipboard", keywords: "lowercase small text transform clipboard" },
        { id: "tr_title",      title: "Clipboard -> Title Case", subtitle: "Capitalize each word in clipboard",       category: "Transform", iconName: "clipboard", keywords: "title case capitalize text transform" },
        { id: "tr_b64enc",     title: "Clipboard -> Base64 Encode", subtitle: "Encode current clipboard text to Base64", category: "Transform", iconName: "clipboard", keywords: "base64 encode clipboard" },
        { id: "tr_b64dec",     title: "Clipboard -> Base64 Decode", subtitle: "Decode Base64 text in clipboard",       category: "Transform", iconName: "clipboard", keywords: "base64 decode clipboard" },
        { id: "tr_urlenc",     title: "Clipboard -> URL Encode", subtitle: "Percent-encode clipboard text for URLs",  category: "Transform", iconName: "clipboard", keywords: "url encode percent escape" },
        { id: "tr_urldec",     title: "Clipboard -> URL Decode", subtitle: "Decode URL-encoded clipboard text",       category: "Transform", iconName: "clipboard", keywords: "url decode unescape" },
        { id: "tr_wc",         title: "Clipboard Word & Char Count", subtitle: "Count words, lines & characters in clipboard", category: "Transform", iconName: "info", keywords: "word count character line length wc" }
    ]

    function isSidrApp(entry) {
        if (!entry) return false;
        const id = (entry.id || "").toLowerCase();
        const name = (entry.name || "").toLowerCase();
        return id === "sidr-settings" || id === "sidr-settings.desktop" || name === "sidr settings";
    }

    function appScore(entry, q) {
        const name = (entry.name || "").toLowerCase();
        const id = entry.id || name;
        const freq = launcher.appFrequency[id] ? Number(launcher.appFrequency[id]) : 0;
        if (q === "")
            return -freq * 10;
        let base = 50;
        if (q.length >= 2 && launcher.isSidrApp(entry)) base = 0;
        else if (name === q) base = 1;
        else if (name.startsWith(q)) base = 2;
        else {
            const words = name.split(/[\s\-_]+/);
            let wordHit = false;
            for (let i = 0; i < words.length; i++) {
                if (words[i].startsWith(q)) { wordHit = true; break; }
            }
            if (wordHit) base = 3;
            else if (name.includes(q)) base = 4;
            else base = 8;
        }
        return base * 100 - Math.min(freq, 40);
    }

    function matchApps(q, limit) {
        const raw = DesktopEntries.applications ? DesktopEntries.applications.values : [];
        const matches = [];
        for (let i = 0; i < raw.length; i++) {
            const entry = raw[i];
            if (!entry || entry.noDisplay) continue;
            const id = (entry.id || "").toLowerCase();
            const name = (entry.name || "").toLowerCase();
            const generic = (entry.genericName || "").toLowerCase();
            const comment = (entry.comment || "").toLowerCase();
            const keywords = Array.isArray(entry.keywords) ? entry.keywords.join(" ").toLowerCase() : "";
            const cats = Array.isArray(entry.categories) ? entry.categories.join(" ").toLowerCase() : "";
            if (q === "" || name.includes(q) || generic.includes(q) || comment.includes(q) || keywords.includes(q) || id.includes(q) || cats.includes(q)) {
                matches.push(entry);
            }
        }
        matches.sort(function(a, b) {
            const sa = launcher.appScore(a, q);
            const sb = launcher.appScore(b, q);
            if (sa !== sb) return sa - sb;
            return (a.name || "").toLowerCase().localeCompare((b.name || "").toLowerCase());
        });
        const items = [];
        const lim = Math.min(limit, matches.length);
        for (let j = 0; j < lim; j++) {
            const e = matches[j];
            const cats = Array.isArray(e.categories) ? e.categories : [];
            const isWebApp = cats.indexOf("Network") !== -1 || cats.indexOf("WebBrowser") !== -1;
            const freq = launcher.appFrequency[e.id || e.name] || 0;
            items.push({
                kind: "app",
                title: e.name || "Unknown",
                subtitle: (e.genericName && e.genericName !== "") ? e.genericName : (e.comment || e.id || ""),
                detail: (e.comment || "") + (e.id ? ("\nDesktop ID: " + e.id) : ""),
                iconName: "launcher",
                iconSource: e.icon || "",
                desktopEntry: e,
                badge: freq > 0 ? ("App · " + freq + "×") : (isWebApp ? "Web App" : "App"),
                badgeColor: isWebApp ? Tokens.accentBlue : Tokens.accentMauve,
                copyValue: e.name || "",
                path: ""
            });
        }
        return items;
    }

    function matchSettings(q, limit) {
        const out = [];
        for (let i = 0; i < launcher.settingsIndex.length; i++) {
            const s = launcher.settingsIndex[i];
            const hay = (s.title + " " + s.subtitle + " " + s.keywords + " " + s.tabId).toLowerCase();
            if (q === "" || hay.includes(q)) {
                out.push({
                    kind: "setting",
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

    function matchActions(q, limit) {
        const out = [];
        for (let i = 0; i < launcher.quickActionsCatalog.length; i++) {
            const a = launcher.quickActionsCatalog[i];
            const hay = (a.title + " " + a.subtitle + " " + a.category + " " + a.keywords).toLowerCase();
            if (q === "" || hay.includes(q)) {
                out.push({
                    kind: "action",
                    actionId: a.id,
                    title: a.title,
                    subtitle: a.subtitle,
                    detail: a.category + " Action — " + a.subtitle,
                    iconName: a.iconName || "sparkles",
                    iconSource: "",
                    badge: a.category,
                    badgeColor: a.category === "Transform" ? Tokens.peach : Tokens.accentBlue,
                    copyValue: a.title,
                    path: ""
                });
                if (out.length >= limit) break;
            }
        }
        return out;
    }

    function matchFiles(limit) {
        const out = [];
        const lim = Math.min(limit, launcher.fileResults.length);
        for (let i = 0; i < lim; i++) {
            const f = launcher.fileResults[i];
            const isImg = ["png", "jpg", "jpeg", "webp", "gif", "svg"].indexOf((f.ext || "").toLowerCase()) !== -1;
            const badge = f.isDir ? "Folder" : (f.ext ? f.ext.toUpperCase() : "File");
            out.push({
                kind: "file",
                title: f.name || "",
                subtitle: (f.relDir || "") + (f.sizeStr && !f.isDir ? ("  ·  " + f.sizeStr) : "") + (f.mtimeStr ? ("  ·  " + f.mtimeStr) : ""),
                detail: f.path || "",
                iconName: f.isDir ? "folder" : (isImg ? "image" : "search"),
                iconSource: "",
                path: f.path || "",
                isDir: !!f.isDir,
                ext: f.ext || "",
                badge: badge,
                badgeColor: f.isDir ? Tokens.accentBlue : (f.ext === "pdf" ? Tokens.peach : Tokens.subtext1),
                copyValue: f.path || ""
            });
        }
        return out;
    }

    function matchBookmarks(q, limit) {
        const out = [];
        for (let i = 0; i < launcher.bookmarkItems.length; i++) {
            const b = launcher.bookmarkItems[i];
            const hay = ((b.title || "") + " " + (b.url || "")).toLowerCase();
            if (q === "" || hay.includes(q)) {
                out.push({
                    kind: "bookmark",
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

    function matchClipboard(q, limit) {
        const out = [];
        for (let i = 0; i < launcher.clipboardItems.length; i++) {
            const c = launcher.clipboardItems[i];
            const hay = ((c.preview || "") + " " + (c.text || "") + " " + (c.mimeType || "") + " " + (c.meta || "")).toLowerCase();
            if (q === "" || hay.includes(q)) {
                const isVideo = c.kind === "video";
                const isImg = c.kind === "image";
                out.push({
                    kind: "clipboard",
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

    function buildWebSuggestions(rawQ) {
        const q = rawQ.trim();
        if (q === "" || q.length < 2) return [];
        const enc = encodeURIComponent(q);
        const list = [];
        if (/^https?:\/\//i.test(q) || /^[a-z0-9-]+\.(com|org|net|io|dev|ai|in|co|edu|gov)(\/.*)?$/i.test(q)) {
            const targetUrl = /^https?:\/\//i.test(q) ? q : ("https://" + q);
            list.push({
                kind: "web",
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
        list.push({
            kind: "web",
            title: "Search Web for \"" + q + "\"",
            subtitle: "Open query in DuckDuckGo",
            detail: "https://duckduckgo.com/?q=" + enc,
            url: "https://duckduckgo.com/?q=" + enc,
            iconName: "search",
            iconSource: "",
            badge: "Web",
            badgeColor: Tokens.accentBlue,
            copyValue: q,
            path: ""
        });
        list.push({
            kind: "web",
            title: "Search Google for \"" + q + "\"",
            subtitle: "Open query in Google Search",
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

    readonly property var displayedResults: {
        const mode = launcher.effectiveMode;
        const items = [];
        const q = launcher.parsedMeta.freeText.toLowerCase();

        if (mode === "ai") {
            const promptText = launcher.query.replace(/^(?:@|ai:|\/ai)\s*/i, "").trim();
            items.push({
                kind: "ai",
                title: promptText !== "" ? ("Ask Sidr AI: \"" + promptText + "\"") : "Ask Sidr AI (Queued for Phase 6)",
                subtitle: "Local LLM agent handoff & contextual workspace actions arrive in Phase 6.",
                detail: "Prompt ready for Phase 6 agent pipeline:\n" + (promptText || "(type any natural-language request)"),
                iconName: "sparkles",
                iconSource: "",
                badge: "Phase 6",
                badgeColor: Tokens.accentLavender,
                copyValue: promptText,
                path: ""
            });
            return items;
        }

        if (mode === "shell") {
            const cmd = launcher.query.replace(/^\s*>\s*/, "").trim();
            items.push({
                kind: "shell",
                title: cmd !== "" ? ("Run Shell: " + cmd) : "Type any command after > to execute",
                subtitle: "Detached sh -c execution with zero background footprint",
                detail: cmd,
                command: cmd,
                iconName: "cpu",
                iconSource: "",
                badge: "Shell",
                badgeColor: Tokens.peach,
                copyValue: cmd,
                path: cmd
            });
            return items;
        }

        if (mode === "keybinds") {
            const bindQ = launcher.query.replace(/^\s*<\s*/, "").trim().toLowerCase();
            for (let i = 0; i < launcher.keybindItems.length; i++) {
                const b = launcher.keybindItems[i];
                if (bindQ === "" || (b.keys + " " + b.desc).toLowerCase().includes(bindQ)) {
                    items.push({
                        kind: "keybind",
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
            return items;
        }

        // Hero Math / Unit / Currency card
        if (launcher.instantHero) {
            const h = launcher.instantHero;
            items.push({
                kind: h.kind,
                isHero: true,
                title: h.value,
                subtitle: h.formula + "  ·  Press Enter or Ctrl+C to copy",
                detail: h.formula + " = " + h.value,
                iconName: "sparkles",
                iconSource: "",
                badge: h.badge,
                badgeColor: h.kind === "currency" ? Tokens.green : Tokens.accentMauve,
                copyValue: h.rawNum || h.value,
                path: ""
            });
        }

        // Dictionary Hero card (`define <word>`)
        if (launcher.dictLookupWord !== "") {
            if (launcher.dictResult && launcher.dictResult.found) {
                const defs = launcher.dictResult.definitions || [];
                items.push({
                    kind: "dict",
                    isHero: true,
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
                items.push({
                    kind: "dict",
                    isHero: true,
                    title: launcher.dictLoading ? ("Looking up \"" + launcher.dictLookupWord + "\"…") : ("No dictionary entry for \"" + launcher.dictLookupWord + "\""),
                    subtitle: launcher.dictLoading ? "Querying local/offline dictionary" : "Try another common English word",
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

        // Pure Mode Views
        if (mode === "clipboard") {
            return items.concat(launcher.matchClipboard(q, 50));
        }
        if (mode === "actions") {
            return items.concat(launcher.matchActions(q, 30));
        }
        if (mode === "files") {
            return items.concat(launcher.matchFiles(36));
        }
        if (mode === "settings") {
            return items.concat(launcher.matchSettings(q, 20));
        }
        if (mode === "bookmarks") {
            return items.concat(launcher.matchBookmarks(q, 30));
        }
        if (mode === "web") {
            return items.concat(launcher.buildWebSuggestions(launcher.parsedMeta.freeText || launcher.trimmedQuery));
        }

        // Default unified Apps + Multi-category Spotlight Search
        if (launcher.cfgAppsEnabled) {
            const apps = launcher.matchApps(q, q === "" ? 28 : 14);
            for (let i = 0; i < apps.length; i++) items.push(apps[i]);
        }

        if (q !== "" || launcher.parsedMeta.chips.length > 0) {
            if (launcher.cfgSettingsEnabled) {
                const st = launcher.matchSettings(q, 4);
                for (let i = 0; i < st.length; i++) items.push(st[i]);
            }
            if (launcher.cfgActionsEnabled) {
                const ac = launcher.matchActions(q, 5);
                for (let i = 0; i < ac.length; i++) items.push(ac[i]);
            }
            if (launcher.cfgFilesEnabled) {
                const fl = launcher.matchFiles(12);
                for (let i = 0; i < fl.length; i++) items.push(fl[i]);
            }
            if (launcher.cfgBookmarksEnabled) {
                const bm = launcher.matchBookmarks(q, 4);
                for (let i = 0; i < bm.length; i++) items.push(bm[i]);
            }
            if (launcher.cfgClipboardEnabled && q.length >= 2) {
                const cl = launcher.matchClipboard(q, 3);
                for (let i = 0; i < cl.length; i++) items.push(cl[i]);
            }
            if (launcher.cfgWebEnabled && !launcher.instantHero && launcher.dictLookupWord === "") {
                const wb = launcher.buildWebSuggestions(launcher.parsedMeta.freeText);
                for (let i = 0; i < wb.length; i++) items.push(wb[i]);
            }
        }
        return items;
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

    function showWithQuery(initialQuery) {
        launcher.query = initialQuery !== undefined ? String(initialQuery) : "";
        launcher.selectedIndex = 0;
        launcher.browseMode = "apps";
        launcher.activeScope = "";
        launcher.quickLookOpen = false;
        launcher.listNavigated = false;
        launcher.ctrlHeld = false;
        launcher.historyCursor = -1;
        launcher.open = true;

        stateFile.reload();
        if (launcher.cfgClipboardEnabled) {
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

        searchField.forceActiveFocus();
        searchField.selectAll();
    }

    function show() {
        launcher.showWithQuery("");
    }

    function hide() {
        fileDebounce.stop();
        launcher.open = false;
        launcher.quickLookOpen = false;
        launcher.ctrlHeld = false;
    }

    function toggle() {
        if (launcher.open) launcher.hide();
        else launcher.show();
    }

    function setBrowseMode(mode) {
        launcher.activeScope = "";
        launcher.browseMode = mode;
        launcher.selectedIndex = 0;
        launcher.listNavigated = false;
        if (mode === "clipboard") {
            clipListProc.running = false;
            clipListProc.running = true;
        } else if (mode === "files") {
            launcher.triggerFileSearch();
        }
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
            "ask ai": "ai",
            "ai": "ai"
        };
        if (scopeMap[t]) {
            launcher.activeScope = scopeMap[t];
            launcher.query = "";
            launcher.selectedIndex = 0;
            if (launcher.activeScope === "files") launcher.triggerFileSearch();
            else if (launcher.activeScope === "clipboard") { clipListProc.running = false; clipListProc.running = true; }
            else if (launcher.activeScope === "bookmarks") { bookmarksProc.running = false; bookmarksProc.running = true; }
            return true;
        }
        if (t === "") {
            const order = ["apps", "files", "actions", "clipboard"];
            const nextIdx = (order.indexOf(launcher.browseMode) + 1) % order.length;
            launcher.setBrowseMode(order[nextIdx]);
            return true;
        }
        return false;
    }

    function persistLaunchState(appId, queryToSave) {
        const nextFreq = Object.assign({}, launcher.appFrequency || {});
        if (appId) {
            nextFreq[appId] = (Number(nextFreq[appId]) || 0) + 1;
            launcher.appFrequency = nextFreq;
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
        const payload = JSON.stringify({ freq: nextFreq, recent: nextRecent });
        Quickshell.execDetached([
            "python3", "-c",
            "import os,sys; p=os.path.expanduser(sys.argv[1]); os.makedirs(os.path.dirname(p), exist_ok=True); open(p+'.tmp','w').write(sys.argv[2]); os.replace(p+'.tmp', p)",
            launcher.statePath,
            payload
        ]);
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
        launcher.copyTextValue(item.copyValue || item.path || item.url || item.title);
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
            Quickshell.execDetached(["xdg-open", item.path]);
            launcher.hide();
            return;
        }
        if ((item.kind === "bookmark" || item.kind === "web") && item.url) {
            Quickshell.execDetached(["xdg-open", item.url]);
            launcher.hide();
            return;
        }
        if (item.kind === "clipboard") {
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
            launcher.showToast("Ask AI pipeline arrives in Phase 6");
        }
    }

    function activateSelected() {
        launcher.activateItem(launcher.selectedItem);
    }

    function toggleQuickLook(forceFromKey) {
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
        if (!launcher.open) return;
        const wantsFiles = launcher.effectiveMode === "files"
            || (launcher.effectiveMode === "apps" && launcher.cfgFilesEnabled && (launcher.trimmedQuery.length >= 2 || launcher.parsedMeta.needsFiles));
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
            "--limit", launcher.effectiveMode === "files" ? "36" : "14"
        ];
        fileSearchProc.running = false;
        fileSearchProc.running = true;
    }

    onQueryChanged: {
        launcher.selectedIndex = 0;
        launcher.listNavigated = false;
        if (!launcher.open) return;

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
    }

    onSelectedIndexChanged: {
        if (launcher.quickLookOpen) {
            launcher.refreshQuickLook();
        }
    }

    Timer {
        id: fileDebounce
        interval: 110
        repeat: false
        onTriggered: launcher.triggerFileSearch()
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
                    launcher.recentQueries = Array.isArray(parsed.recent) ? parsed.recent : [];
                }
            } catch (e) {}
        }
    }

    FileView {
        id: keybindsFile
        path: launcher.homeDir + "/.config/hypr/lua/keybinds.lua"
        preload: false
        printErrors: false
        onLoaded: {
            const lines = (keybindsFile.text() || "").split("\n");
            const items = [];
            for (let i = 0; i < lines.length; i++) {
                const m = lines[i].match(/hl\.bind\([^,]+,\s*"([^"]+)"\s*,.*--\s*(.+)$/);
                if (m) items.push({ keys: m[1].trim(), desc: m[2].trim() });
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

    Rectangle {
        anchors.fill: parent
        color: "#7311111b"
        opacity: launcher.open ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: Tokens.animFast }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: launcher.hide()
        }

        StyledRect {
            id: card

            readonly property int targetWidth: launcher.quickLookOpen
                ? Math.min(1040, parent.width - Tokens.spaceXl * 2)
                : Math.min(720, parent.width - Tokens.spaceXl * 2)
            readonly property int targetHeight: Math.min(580, Math.max(430, parent.height - 140))

            width: targetWidth
            height: targetHeight
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(40, Math.round((parent.height - height) * 0.28))
            variant: "popup"
            scale: launcher.open ? 1.0 : 0.97

            Behavior on width { NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: Tokens.animFast } }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm

                // 1. Unified Spotlight Mode Switcher Header (Ctrl+1..4)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { mode: "apps",      label: "Apps",      shortcut: "^1", icon: "launcher" },
                            { mode: "files",     label: "Files",     shortcut: "^2", icon: "folder" },
                            { mode: "actions",   label: "Actions",   shortcut: "^3", icon: "sparkles" },
                            { mode: "clipboard", label: "Clipboard", shortcut: "^4", icon: "clipboard" }
                        ]

                        delegate: StyledRect {
                            id: modeTab
                            required property var modelData
                            readonly property bool selected: launcher.effectiveMode === modeTab.modelData.mode && launcher.activeScope === ""
                            implicitHeight: 28
                            implicitWidth: tabRow.implicitWidth + 18
                            radius: Tokens.radiusPill
                            variant: modeTab.selected ? "focus" : "internal"
                            hovered: modeMouse.containsMouse

                            RowLayout {
                                id: tabRow
                                anchors.centerIn: parent
                                spacing: 6

                                MonoIcon {
                                    name: modeTab.modelData.icon
                                    size: 13
                                    color: modeTab.selected ? Tokens.accentText : Tokens.subtext1
                                }

                                Text {
                                    text: modeTab.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: modeTab.selected ? Font.DemiBold : Font.Medium
                                    color: modeTab.selected ? Tokens.accentText : Tokens.text
                                }

                                Text {
                                    text: modeTab.modelData.shortcut
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: modeTab.selected ? Tokens.accentText : Tokens.overlay0
                                    opacity: modeTab.selected ? 0.85 : 0.9
                                }
                            }

                            MouseArea {
                                id: modeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: launcher.setBrowseMode(modeTab.modelData.mode)
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Toast feedback badge or Ask AI Phase 6 cue
                    Rectangle {
                        visible: launcher.toastText !== ""
                        implicitHeight: 24
                        implicitWidth: toastLabel.implicitWidth + 16
                        radius: Tokens.radiusPill
                        color: launcher.rgbaTint(Tokens.green, 0.2)
                        border.color: launcher.rgbaTint(Tokens.green, 0.45)
                        border.width: 1

                        Text {
                            id: toastLabel
                            anchors.centerIn: parent
                            text: launcher.toastText
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Tokens.green
                        }
                    }

                    StyledRect {
                        visible: launcher.toastText === ""
                        implicitHeight: 26
                        implicitWidth: aiHintRow.implicitWidth + 14
                        radius: Tokens.radiusPill
                        variant: launcher.effectiveMode === "ai" ? "focus" : "pill"
                        hovered: aiHintMouse.containsMouse

                        RowLayout {
                            id: aiHintRow
                            anchors.centerIn: parent
                            spacing: 5

                            MonoIcon {
                                name: "sparkles"
                                size: 12
                                color: launcher.effectiveMode === "ai" ? Tokens.accentText : Tokens.accentLavender
                            }

                            Text {
                                text: "Ask AI"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                color: launcher.effectiveMode === "ai" ? Tokens.accentText : Tokens.subtext1
                            }
                        }

                        MouseArea {
                            id: aiHintMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                launcher.activeScope = launcher.activeScope === "ai" ? "" : "ai";
                                launcher.selectedIndex = 0;
                                searchField.forceActiveFocus();
                            }
                        }
                    }
                }

                // 2. Spotlight Search Bar + Scoped Tab Pill
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 46
                    variant: "internal"
                    radius: Tokens.radiusMd

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceMd
                        anchors.rightMargin: Tokens.spaceMd
                        spacing: Tokens.spaceSm

                        MonoIcon {
                            name: launcher.scopeDescriptor ? launcher.scopeDescriptor.icon : "search"
                            size: 18
                            color: launcher.scopeDescriptor ? launcher.scopeDescriptor.color : Tokens.accentMauve
                        }

                        // Locked App-Scoped Pill (`Files`, `Settings`, `Bookmarks`, `Clipboard`, `Ask AI`)
                        Rectangle {
                            visible: launcher.scopeDescriptor !== null
                            implicitHeight: 26
                            implicitWidth: scopePillRow.implicitWidth + 14
                            radius: Tokens.radiusPill
                            color: launcher.scopeDescriptor ? launcher.rgbaTint(launcher.scopeDescriptor.color, 0.22) : "transparent"
                            border.color: launcher.scopeDescriptor ? launcher.rgbaTint(launcher.scopeDescriptor.color, 0.5) : "transparent"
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
                            font.pixelSize: Tokens.fontSizeLg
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
                                    if (launcher.activeScope === "files") return "Search files, /pdf, kind:, contains:…";
                                    if (launcher.activeScope === "settings") return "Filter Sidr settings pages…";
                                    if (launcher.activeScope === "bookmarks") return "Search browser bookmarks…";
                                    if (launcher.activeScope === "clipboard") return "Search clipboard text & images…";
                                    if (launcher.activeScope === "ai") return "Type AI request (Phase 6)…";
                                    if (launcher.browseMode === "files") return "Search files (/pdf /img ext:qml contains:…)…";
                                    if (launcher.browseMode === "actions") return "Filter Quick Actions & Clipboard Transforms…";
                                    if (launcher.browseMode === "clipboard") return "Search clipboard history…";
                                    return "Spotlight — Apps, files, math, currency, define, /pdf…";
                                }
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeMd
                                color: Tokens.overlay0
                                elide: Text.ElideRight
                            }

                            Keys.onReleased: function(event) {
                                if (event.key === Qt.Key_Control)
                                    launcher.ctrlHeld = false;
                            }

                            Keys.onPressed: function(event) {
                                if (event.key === Qt.Key_Control || (event.modifiers & Qt.ControlModifier))
                                    launcher.ctrlHeld = true;

                                if (event.key === Qt.Key_Escape) {
                                    launcher.hide();
                                    event.accepted = true;
                                    return;
                                }

                                // Ctrl+1..4 Switch Modes
                                if (event.modifiers & Qt.ControlModifier) {
                                    if (event.key === Qt.Key_1) { launcher.setBrowseMode("apps"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_2) { launcher.setBrowseMode("files"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_3) { launcher.setBrowseMode("actions"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_4) { launcher.setBrowseMode("clipboard"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_Space) { launcher.toggleQuickLook(true); event.accepted = true; return; }
                                    if (event.key === Qt.Key_R) {
                                        if (launcher.selectedItem && launcher.selectedItem.path) {
                                            launcher.revealInFileManager(launcher.selectedItem.path);
                                            event.accepted = true;
                                            return;
                                        }
                                    }
                                    if (event.key === Qt.Key_C) {
                                        if (searchField.selectedText === "" && launcher.selectedItem) {
                                            launcher.copyItem(launcher.selectedItem);
                                            event.accepted = true;
                                            return;
                                        }
                                    }
                                }

                                // Tab Scoped Search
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

                                // Backspace on empty clears scope pill
                                if (event.key === Qt.Key_Backspace && searchField.text === "" && launcher.activeScope !== "") {
                                    launcher.activeScope = "";
                                    event.accepted = true;
                                    return;
                                }

                                // Space toggles Quick Look when navigating rows or when input is empty
                                if (event.key === Qt.Key_Space && !(event.modifiers & Qt.ControlModifier)) {
                                    if (launcher.listNavigated || searchField.text === "") {
                                        launcher.toggleQuickLook(true);
                                        event.accepted = true;
                                        return;
                                    }
                                }

                                if (event.key === Qt.Key_Up) {
                                    if (searchField.text === "" && launcher.recentQueries.length > 0 && launcher.selectedIndex === 0 && !launcher.listNavigated) {
                                        const nextHist = Math.min(launcher.recentQueries.length - 1, launcher.historyCursor + 1);
                                        launcher.historyCursor = nextHist;
                                        launcher.query = launcher.recentQueries[nextHist] || "";
                                        searchField.cursorPosition = searchField.text.length;
                                    } else {
                                        launcher.listNavigated = true;
                                        launcher.selectedIndex = Math.max(0, launcher.selectedIndex - 1);
                                    }
                                    event.accepted = true;
                                    return;
                                }

                                if (event.key === Qt.Key_Down) {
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
                                    const maxIdx = Math.max(0, launcher.displayedResults.length - 1);
                                    launcher.listNavigated = true;
                                    launcher.selectedIndex = Math.min(maxIdx, launcher.selectedIndex + 1);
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
                            implicitWidth: scopeHintTxt.implicitWidth + 14
                            radius: Tokens.radiusPill
                            color: launcher.rgbaTint(Tokens.accentBlue, 0.16)
                            border.color: launcher.rgbaTint(Tokens.accentBlue, 0.35)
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

                        // Quick Look Toggle Button
                        StyledRect {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: 8
                            variant: launcher.quickLookOpen ? "focus" : "pill"
                            hovered: qlBtnMouse.containsMouse

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "info"
                                size: 13
                                color: launcher.quickLookOpen ? Tokens.accentText : Tokens.subtext1
                            }

                            MouseArea {
                                id: qlBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: launcher.toggleQuickLook(true)
                            }
                        }
                    }
                }

                // 3. Active Filter Chips (/pdf, kind:, ext:, contains:, etc.)
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    visible: launcher.parsedMeta.chips.length > 0 || launcher.filesLoading

                    Repeater {
                        model: launcher.parsedMeta.chips

                        delegate: Rectangle {
                            required property var modelData
                            implicitHeight: 21
                            implicitWidth: chipTxt.implicitWidth + 14
                            radius: Tokens.radiusPill
                            color: launcher.rgbaTint(Tokens.accentMauve, 0.16)
                            border.color: launcher.rgbaTint(Tokens.accentMauve, 0.35)
                            border.width: 1

                            Text {
                                id: chipTxt
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                color: Tokens.accentMauve
                            }
                        }
                    }

                    Text {
                        visible: launcher.filesLoading
                        text: "Searching local files…"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        color: Tokens.subtext0
                    }
                }

                // 4. Split Pane: Results List (left) + Quick Look Preview (right)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: Tokens.spaceSm

                    // Results List
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        ListView {
                            id: resultsList
                            anchors.fill: parent
                            clip: true
                            spacing: 4
                            model: launcher.displayedResults
                            currentIndex: launcher.selectedIndex

                            onCurrentIndexChanged: {
                                if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain);
                            }

                            delegate: Rectangle {
                                id: row
                                required property var modelData
                                required property int index
                                readonly property bool isSelected: row.index === launcher.selectedIndex
                                readonly property bool isHeroRow: !!row.modelData.isHero

                                width: resultsList.width
                                height: row.isHeroRow ? 66 : (row.modelData.kind === "clipboard" && row.modelData.thumbPath ? 60 : 48)
                                radius: Tokens.radiusMd
                                color: row.isSelected
                                       ? (row.isHeroRow ? launcher.rgbaTint(Tokens.accentMauve, 0.22) : Tokens.surface0)
                                       : (row.isHeroRow ? launcher.rgbaTint(Tokens.accentMauve, 0.10) : "transparent")
                                border.color: row.isHeroRow
                                              ? launcher.rgbaTint(Tokens.accentMauve, row.isSelected ? 0.55 : 0.30)
                                              : (row.isSelected ? Tokens.borderSubtle : "transparent")
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceSm + 4
                                    anchors.rightMargin: Tokens.spaceSm + 4
                                    spacing: Tokens.spaceSm + 2

                                    // Left Icon / App Icon / Thumbnail
                                    Item {
                                        Layout.preferredWidth: row.isHeroRow ? 38 : (row.modelData.thumbPath ? 46 : 30)
                                        Layout.preferredHeight: row.isHeroRow ? 38 : (row.modelData.thumbPath ? 46 : 30)

                                        IconImage {
                                            anchors.centerIn: parent
                                            width: 28
                                            height: 28
                                            visible: row.modelData.kind === "app" && row.modelData.iconSource && row.modelData.iconSource !== ""
                                            source: row.modelData.iconSource ? Quickshell.iconPath(row.modelData.iconSource, "application-x-executable") : ""
                                        }

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 8
                                            clip: true
                                            visible: !!row.modelData.thumbPath
                                            color: Tokens.crust

                                            Image {
                                                anchors.fill: parent
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                source: row.modelData.thumbPath ? ("file://" + row.modelData.thumbPath) : ""
                                            }
                                        }

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 9
                                            visible: !row.modelData.thumbPath && !(row.modelData.kind === "app" && row.modelData.iconSource && row.modelData.iconSource !== "")
                                            color: launcher.rgbaTint(row.modelData.badgeColor || Tokens.accentMauve, row.isHeroRow ? 0.22 : 0.14)

                                            MonoIcon {
                                                anchors.centerIn: parent
                                                name: row.modelData.iconName || "search"
                                                size: row.isHeroRow ? 18 : 15
                                                color: row.modelData.badgeColor || Tokens.accentMauve
                                            }
                                        }
                                    }

                                    // Title + Subtitle
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: row.modelData.title || ""
                                            font.family: row.isHeroRow && (row.modelData.kind === "calc" || row.modelData.kind === "unit" || row.modelData.kind === "currency")
                                                         ? Tokens.fontMono
                                                         : Tokens.fontSans
                                            font.pixelSize: row.isHeroRow ? Tokens.fontSizeLg + 2 : Tokens.fontSizeMd
                                            font.weight: row.isHeroRow || row.isSelected ? Font.DemiBold : Font.Medium
                                            color: row.isHeroRow ? Tokens.accentMauve : Tokens.text
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            visible: (row.modelData.subtitle || "") !== ""
                                            text: row.modelData.subtitle || ""
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeXs
                                            color: Tokens.subtext0
                                            elide: Text.ElideMiddle
                                        }
                                    }

                                    // Category Badge
                                    Rectangle {
                                        visible: (row.modelData.badge || "") !== ""
                                        implicitHeight: 20
                                        implicitWidth: rowBadgeTxt.implicitWidth + 12
                                        radius: 6
                                        color: launcher.rgbaTint(row.modelData.badgeColor || Tokens.accentMauve, 0.15)
                                        border.color: launcher.rgbaTint(row.modelData.badgeColor || Tokens.accentMauve, 0.30)
                                        border.width: 1

                                        Text {
                                            id: rowBadgeTxt
                                            anchors.centerIn: parent
                                            text: row.modelData.badge || ""
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: row.modelData.badgeColor || Tokens.accentMauve
                                        }
                                    }

                                    // Enter cue when selected
                                    Text {
                                        visible: row.isSelected
                                        text: "↵"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: Tokens.fontSizeSm
                                        color: Tokens.subtext1
                                    }
                                }

                                MouseArea {
                                    id: rowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: launcher.selectedIndex = row.index
                                    onClicked: {
                                        launcher.selectedIndex = row.index;
                                        launcher.activateItem(row.modelData);
                                    }
                                }
                            }
                        }

                        // Empty state
                        ColumnLayout {
                            anchors.centerIn: parent
                            visible: launcher.displayedResults.length === 0 && !launcher.filesLoading
                            spacing: 6

                            MonoIcon {
                                Layout.alignment: Qt.AlignHCenter
                                name: launcher.effectiveMode === "clipboard" ? "clipboard" : "search"
                                size: 26
                                color: Tokens.overlay0
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: launcher.effectiveMode === "clipboard"
                                      ? (launcher.cfgClipHistoryEnabled ? "No matching clipboard entries" : "Clipboard history disabled in Settings")
                                      : "No Spotlight matches"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.subtext0
                            }
                        }
                    }

                    // Quick Look Split Pane
                    QuickLookPane {
                        id: quickLook
                        visible: launcher.quickLookOpen
                        Layout.preferredWidth: launcher.quickLookOpen ? 410 : 0
                        Layout.fillHeight: true
                        activeItem: launcher.selectedItem
                        previewData: launcher.quickLookData
                        loading: launcher.quickLookLoading
                        onOpenRequested: function(it) { launcher.activateItem(it); }
                        onRevealRequested: function(fp) { launcher.revealInFileManager(fp); }
                        onCopyRequested: function(it) { launcher.copyItem(it); }
                        onCloseRequested: launcher.quickLookOpen = false
                    }
                }

                // 5. Status Footer Bar (Ctrl shows full resolved path)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        Layout.fillWidth: true
                        visible: launcher.ctrlHeld && launcher.selectedItem && ((launcher.selectedItem.path || "") !== "" || (launcher.selectedItem.detail || "") !== "")
                        text: launcher.selectedItem ? (launcher.selectedItem.path || launcher.selectedItem.detail || "") : ""
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs - 1
                        color: Tokens.accentBlue
                        elide: Text.ElideMiddle
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: !(launcher.ctrlHeld && launcher.selectedItem && ((launcher.selectedItem.path || "") !== "" || (launcher.selectedItem.detail || "") !== ""))
                        text: "^1-4 Modes · Tab Scope · Space Quick Look · ^R Reveal · ^C Copy · Hold Ctrl Path"
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs - 1
                        color: Tokens.overlay0
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: launcher.filesBackend !== "" && launcher.fileResults.length > 0
                        text: "backend: " + launcher.filesBackend
                        font.family: Tokens.fontMono
                        font.pixelSize: Tokens.fontSizeXs - 1
                        color: Tokens.overlay0
                    }
                }
            }
        }
    }
}
