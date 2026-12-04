pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// Centralized MPRIS tracker with persistent reload/crash recovery and art caching.
Item {
    id: svc
    visible: false

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string stateDir: svc.homeDir + "/.local/share/sidr"
    readonly property string statePath: svc.stateDir + "/media-state.json"
    readonly property string artCacheDir: svc.stateDir + "/media-art"

    // Reactive public state consumed by BrushMediaWidget, DockMusicIsland, and LockScreen
    property int posTick: 0
    property real trackedPos: 0
    property string cachedArtPath: ""
    property string cachedArtUrl: ""
    property string cachedTrackUrl: ""
    property real cachedTrackLen: 0
    property real polledLen: 0
    property real ytDuration: 0
    property int artRevision: 0

    // Internal tracking state
    readonly property var _playerMemory: ({ last: null })
    property string _currentPlayerName: ""
    property string _currentTitle: ""
    property string _currentArtist: ""
    property string _currentCanonicalUrl: ""
    property string _currentYoutubeId: ""
    property string _currentTrackKey: ""
    property string _polledTitle: ""
    property string _polledArtist: ""
    property string _lastCachedArtSource: ""
    property real _lastRawDbusPos: -1
    property double _lastTickMs: 0
    property double _lastHeartbeatSaveMs: 0
    property double _lastSelfWriteMs: 0
    property bool _pollQueued: false
    property bool _artCopyQueued: false
    property string _pendingArtCopySrc: ""
    property string _pendingArtCopyKey: ""
    property int _artRetryCount: 0
    property string _lastFailedArtUrl: ""
    property string _lastFetchedYtId: ""
    property bool _ytFetchQueued: false
    property string _pendingYtFetchId: ""
    property var _savedState: null
    property bool _savedStateLoaded: false
    property string _restoredSavedTrackKey: ""
    property bool _saveQueued: false

    readonly property var activePlayer: {
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        if (svc._playerMemory.last) {
            for (let j = 0; j < list.length; j++) {
                if (list[j] === svc._playerMemory.last) return list[j];
            }
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: Boolean(svc.activePlayer)
    readonly property bool isPlaying: Boolean(svc.activePlayer && svc.activePlayer.isPlaying)

    readonly property string trackName: {
        if (!svc.hasPlayer) return "Quiet Desk";
        const t = String(svc.activePlayer.trackTitle || svc._polledTitle || "").trim();
        return t !== "" ? t : (String(svc.activePlayer.identity || "").trim() || "Playing Media");
    }

    readonly property string artistName: {
        if (!svc.hasPlayer) return "Nothing playing right now";
        const a = String(svc.activePlayer.trackArtist || svc._polledArtist || "").trim();
        return a !== "" ? a : (String(svc.activePlayer.identity || "").trim() || "Media");
    }

    readonly property string rawDbusArtUrl: {
        if (!svc.hasPlayer) return "";
        const direct = String(svc.activePlayer.trackArtUrl || "").trim();
        if (direct !== "") return direct;
        const meta = svc.activePlayer.metadata;
        if (meta && meta["mpris:artUrl"]) {
            const mArt = String(meta["mpris:artUrl"]).trim();
            if (mArt !== "") return mArt;
        }
        return "";
    }

    readonly property string artUrl: {
        void svc.artRevision;
        if (!svc.hasPlayer) return "";
        if (svc.cachedArtPath !== "") {
            const fileUrl = "file://" + svc.cachedArtPath;
            if (svc.artRevision > 0) return fileUrl + "?rev=" + svc.artRevision;
            return fileUrl;
        }
        if (svc.rawDbusArtUrl !== "") return svc.rawDbusArtUrl;
        if (svc.cachedArtUrl !== "") return svc.cachedArtUrl;
        if (svc._currentYoutubeId !== "") {
            return "https://i.ytimg.com/vi/" + svc._currentYoutubeId + "/hqdefault.jpg";
        }
        return "";
    }

    readonly property real trackLength: {
        if (!svc.hasPlayer) return 0;
        let dbusLen = 0;
        if (svc.polledLen >= 1.0) {
            dbusLen = svc.polledLen;
        } else {
            const l = Number(svc.activePlayer.length || 0);
            if (l >= 1.0 && isFinite(l)) {
                dbusLen = l;
            } else {
                const meta = svc.activePlayer.metadata;
                if (meta && meta["mpris:length"] !== undefined) {
                    const us = Number(meta["mpris:length"]);
                    if (us >= 1000000.0 && isFinite(us)) dbusLen = us / 1000000.0;
                }
            }
        }
        if (dbusLen < 1.0 && svc.cachedTrackLen >= 1.0) {
            dbusLen = svc.cachedTrackLen;
        }
        if (svc.ytDuration >= 1.0) {
            // Prefer authoritative YouTube video length if D-Bus length is missing or just a partial MSE buffer/ad
            if (dbusLen < 1.0 || dbusLen < (svc.ytDuration - 10.0)) {
                return svc.ytDuration;
            }
        }
        return dbusLen;
    }

    readonly property real progressFraction: {
        void svc.posTick;
        if (!svc.hasPlayer) return 0;
        const len = svc.trackLength;
        const pos = Math.max(0, svc.trackedPos);
        if (len >= 1.0) {
            return Math.max(0, Math.min(1, pos / len));
        }
        return Math.max(0.03, Math.min(0.92, pos / (pos + 120.0)));
    }

    function normalizedPlayerName(player) {
        if (!player) return "";
        const db = String(player.dbusName || "");
        if (db.startsWith("org.mpris.MediaPlayer2.")) {
            const rest = db.slice("org.mpris.MediaPlayer2.".length);
            const instIdx = rest.indexOf(".instance");
            return (instIdx > 0 ? rest.slice(0, instIdx) : rest).toLowerCase();
        }
        return String(player.identity || "").trim().toLowerCase();
    }

    function mprisPlayerArg() {
        if (!svc.activePlayer) return "";
        const db = String(svc.activePlayer.dbusName || "");
        if (db.startsWith("org.mpris.MediaPlayer2.")) {
            return db.slice("org.mpris.MediaPlayer2.".length);
        }
        return "";
    }

    function extractYoutubeId(rawUrl) {
        const u = String(rawUrl || "").trim();
        if (u === "") return "";
        let m = u.match(/[?&]v=([A-Za-z0-9_-]{11})/);
        if (m && m[1]) return m[1];
        m = u.match(/youtu\.be\/([A-Za-z0-9_-]{11})/);
        if (m && m[1]) return m[1];
        m = u.match(/youtube\.com\/(?:shorts|embed|live)\/([A-Za-z0-9_-]{11})/);
        if (m && m[1]) return m[1];
        return "";
    }

    function canonicalTrackUrl(rawUrl) {
        const u = String(rawUrl || "").trim();
        if (u === "") return "";
        const ytId = svc.extractYoutubeId(u);
        if (ytId !== "") return "yt:" + ytId;
        return u;
    }

    function fnv1aHex(str) {
        let h = 2166136261;
        const s = String(str || "");
        for (let i = 0; i < s.length; i++) {
            h ^= s.charCodeAt(i);
            h = Math.imul(h, 16777619);
        }
        return (h >>> 0).toString(16).padStart(8, "0");
    }

    function computeTrackKey(pName, title, artist, cUrl) {
        const p = String(pName || "").trim().toLowerCase();
        const u = String(cUrl || "").trim();
        if (u.startsWith("yt:")) return p + "|" + u;
        const t = String(title || "").trim();
        const a = String(artist || "").trim();
        return p + "|" + t + "|" + a + "|" + u;
    }

    function savedMatchesCurrent(saved, pName, title, artist, cUrl, ytId) {
        if (!saved || typeof saved !== "object") return false;
        const sp = String(saved.player || "").trim().toLowerCase();
        const cp = String(pName || "").trim().toLowerCase();
        if (sp !== "" && cp !== "" && sp !== cp) return false;

        const savedAt = Number(saved.savedAtMs || 0);
        if (savedAt <= 0 || (Date.now() - savedAt) > 6 * 3600 * 1000) return false;

        const sYt = String(saved.youtubeId || "").trim();
        if (sYt !== "" && ytId !== "") {
            return sYt === ytId;
        }

        const st = String(saved.title || "").trim();
        const ct = String(title || "").trim();
        if (st === "" || ct === "" || st !== ct) return false;

        const sUrl = String(saved.canonicalUrl || "").trim();
        if (sUrl !== "" && cUrl !== "" && sUrl !== cUrl) return false;

        const sa = String(saved.artist || "").trim();
        const ca = String(artist || "").trim();
        if (sa !== "" && ca !== "" && sa !== ca) return false;

        return true;
    }

    function currentMetadataUrl() {
        if (!svc.hasPlayer) return "";
        const meta = svc.activePlayer.metadata;
        if (meta && meta["xesam:url"]) {
            return String(meta["xesam:url"]).trim();
        }
        return "";
    }

    function playbackRate() {
        if (!svc.hasPlayer) return 1.0;
        const r = Number(svc.activePlayer.rate || 1.0);
        return (r > 0.05 && r <= 8.0 && isFinite(r)) ? r : 1.0;
    }

    function captureArtSource(rawArt) {
        const art = String(rawArt || "").trim();
        if (art === "") return;

        if (art !== svc.cachedArtUrl) {
            svc.cachedArtUrl = art;
            svc.scheduleSave();
        }

        if (art.startsWith("file://") || art.startsWith("data:image/")) {
            const key = svc._currentTrackKey !== "" ? svc._currentTrackKey : (svc._currentPlayerName + "|" + svc._currentTitle);
            if (art !== svc._lastCachedArtSource || svc.cachedArtPath === "") {
                svc._lastCachedArtSource = art;
                svc.enqueueArtCache(art, key);
            }
        }
    }

    function enqueueArtCache(artSrc, trackKey) {
        if (!artSrc || artSrc === "") return;
        const hash = svc.fnv1aHex(trackKey + "|" + artSrc);
        if (artCacheProc.running) {
            svc._artCopyQueued = true;
            svc._pendingArtCopySrc = artSrc;
            svc._pendingArtCopyKey = trackKey;
            return;
        }
        artCacheProc.command = [
            "python3", "-c",
            "import os, sys, time, base64, shutil, urllib.parse, glob\n" +
            "src, cache_dir, h = sys.argv[1], sys.argv[2], sys.argv[3]\n" +
            "os.makedirs(cache_dir, exist_ok=True)\n" +
            "dst = ''\n" +
            "if src.startswith('file://'):\n" +
            "    p = urllib.parse.unquote(src[7:])\n" +
            "    ext = os.path.splitext(p)[1].lower()\n" +
            "    if ext not in ('.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'): ext = '.png'\n" +
            "    dst = os.path.join(cache_dir, f'art_{h}{ext}')\n" +
            "    for _ in range(6):\n" +
            "        if os.path.isfile(p) and os.path.getsize(p) > 0:\n" +
            "            break\n" +
            "        time.sleep(0.08)\n" +
            "    if os.path.isfile(p) and os.path.getsize(p) > 0:\n" +
            "        tmp = dst + '.tmp'\n" +
            "        shutil.copyfile(p, tmp)\n" +
            "        os.replace(tmp, dst)\n" +
            "    else:\n" +
            "        dst = ''\n" +
            "elif src.startswith('data:image/'):\n" +
            "    try:\n" +
            "        hdr, b64 = src.split(',', 1)\n" +
            "        ext = '.jpg' if 'jpeg' in hdr or 'jpg' in hdr else ('.webp' if 'webp' in hdr else '.png')\n" +
            "        dst = os.path.join(cache_dir, f'art_{h}{ext}')\n" +
            "        tmp = dst + '.tmp'\n" +
            "        open(tmp, 'wb').write(base64.b64decode(b64))\n" +
            "        os.replace(tmp, dst)\n" +
            "    except Exception:\n" +
            "        dst = ''\n" +
            "if dst and os.path.isfile(dst):\n" +
            "    files = sorted(glob.glob(os.path.join(cache_dir, 'art_*')), key=os.path.getmtime, reverse=True)\n" +
            "    for old in files[6:]:\n" +
            "        try: os.remove(old)\n" +
            "        except OSError: pass\n" +
            "    print(dst)\n",
            artSrc,
            svc.artCacheDir,
            hash
        ];
        artCacheProc.running = true;
    }

    function notifyArtLoadError(failedUrl) {
        if (!svc.hasPlayer || !failedUrl || failedUrl === "") return;
        const cleanFailed = failedUrl.split("?")[0];
        if (svc.cachedArtPath !== "" && cleanFailed === ("file://" + svc.cachedArtPath)) {
            if (svc._lastFailedArtUrl !== cleanFailed) {
                svc._lastFailedArtUrl = cleanFailed;
                svc._artRetryCount = 0;
            }
            if (svc._artRetryCount < 2) {
                svc._artRetryCount++;
                artRetryTimer.restart();
            } else {
                // Cached file missing/corrupted; fall back to live raw URL or YouTube thumbnail
                svc.cachedArtPath = "";
                svc._lastCachedArtSource = "";
                if (svc.rawDbusArtUrl !== "") {
                    svc.captureArtSource(svc.rawDbusArtUrl);
                }
            }
            return;
        }
        if (svc.rawDbusArtUrl !== "" && cleanFailed === svc.rawDbusArtUrl && svc._artRetryCount < 2) {
            svc._artRetryCount++;
            artRetryTimer.restart();
        }
    }

    function applySavedStateIfMatching(pName, title, artist, cUrl, ytId) {
        if (!svc._savedState || !svc.savedMatchesCurrent(svc._savedState, pName, title, artist, cUrl, ytId)) {
            return false;
        }
        const curKey = svc._currentTrackKey !== "" ? svc._currentTrackKey : svc.computeTrackKey(pName, title, artist, cUrl);
        if (curKey !== "" && svc._restoredSavedTrackKey === curKey) {
            return false;
        }
        svc._restoredSavedTrackKey = curKey;
        const s = svc._savedState;
        const savedLen = Number(s.length || 0);
        const savedYtDur = Number(s.ytDuration || 0);
        if (savedYtDur >= 1.0 && svc.ytDuration < 1.0) {
            svc.ytDuration = savedYtDur;
            svc._lastFetchedYtId = ytId;
        }
        if (savedLen >= 1.0 && svc.polledLen < 1.0 && svc.cachedTrackLen < 1.0) {
            svc.cachedTrackLen = savedLen;
            svc.polledLen = savedLen;
        }
        const savedArtPath = String(s.cachedArtPath || "").trim();
        const savedArtUrl = String(s.artUrl || "").trim();
        if (svc.cachedArtPath === "" && savedArtPath !== "") {
            svc.cachedArtPath = savedArtPath;
            svc.artRevision++;
        }
        if (svc.cachedArtUrl === "" && savedArtUrl !== "") {
            svc.cachedArtUrl = savedArtUrl;
        }
        const savedPos = Number(s.position || 0);
        const savedDbusPos = (s.lastDbusPos !== undefined) ? Number(s.lastDbusPos) : -1;
        const savedAt = Number(s.savedAtMs || 0);
        const wasPlaying = Boolean(s.isPlaying);
        const savedRate = Number(s.rate || 1.0);
        const dt = savedAt > 0 ? Math.max(0, (Date.now() - savedAt) / 1000.0) : 0;

        let restored = savedPos;
        if (wasPlaying && dt > 0 && dt < 3600) {
            restored += dt * ((savedRate > 0.05 && savedRate <= 8.0) ? savedRate : 1.0);
        }
        const len = svc.trackLength;
        if (len >= 1.0) restored = Math.min(len, restored);

        if (savedDbusPos >= 0 && svc._lastRawDbusPos < 0) {
            svc._lastRawDbusPos = savedDbusPos;
        }

        // Only apply restored position if D-Bus hasn't already given a newer valid position
        if (restored > 0.25 && (svc._lastRawDbusPos <= 0.25 || Math.abs(svc._lastRawDbusPos - savedDbusPos) < 0.25)) {
            if (svc.trackedPos < restored - 0.5 || svc.trackedPos <= 0.25) {
                svc.trackedPos = restored;
                svc._lastTickMs = Date.now();
                svc.posTick++;
            }
        }
        return true;
    }

    function reconcileTrackMetadata(forceReset) {
        const now = Date.now();
        if (!svc.hasPlayer) {
            svc._currentPlayerName = "";
            svc._currentTitle = "";
            svc._currentArtist = "";
            svc._currentCanonicalUrl = "";
            svc._currentYoutubeId = "";
            svc._currentTrackKey = "";
            svc._polledTitle = "";
            svc._polledArtist = "";
            svc._lastCachedArtSource = "";
            svc._lastRawDbusPos = -1;
            svc.trackedPos = 0;
            svc.polledLen = 0;
            svc.cachedTrackLen = 0;
            svc.ytDuration = 0;
            svc._lastFetchedYtId = "";
            svc.cachedArtPath = "";
            svc.cachedArtUrl = "";
            svc.cachedTrackUrl = "";
            svc._lastTickMs = now;
            svc.posTick++;
            clearOnPlayerGoneTimer.restart();
            return;
        }

        clearOnPlayerGoneTimer.stop();
        svc._playerMemory.last = svc.activePlayer;

        const pName = svc.normalizedPlayerName(svc.activePlayer);
        const ident = String(svc.activePlayer.identity || "").trim();
        const rawTitle = String(svc.activePlayer.trackTitle || svc._polledTitle || "").trim();
        const isGenericTitle = (rawTitle === "" || rawTitle === ident || rawTitle.toLowerCase() === pName);
        const title = !isGenericTitle ? rawTitle : (svc._currentTitle !== "" ? svc._currentTitle : (ident || pName));
        const artist = String(svc.activePlayer.trackArtist || svc._polledArtist || "").trim();
        const rawUrl = svc.currentMetadataUrl() || svc.cachedTrackUrl;
        const ytId = svc.extractYoutubeId(rawUrl);
        const cUrl = svc.canonicalTrackUrl(rawUrl);

        // Determine if this is genuinely a NEW track vs metadata enrichment/flicker on the same track
        let isNewTrack = false;
        if (svc._currentTrackKey === "") {
            isNewTrack = true;
        } else if (svc._currentPlayerName !== "" && pName !== svc._currentPlayerName) {
            isNewTrack = true;
        } else if (svc._currentYoutubeId !== "" && ytId !== "") {
            isNewTrack = (svc._currentYoutubeId !== ytId);
        } else if (!isGenericTitle && svc._currentTitle !== "" && rawTitle !== svc._currentTitle) {
            // If we already know the YouTube ID and this update just omitted xesam:url, don't reset on minor title tweaks
            if (svc._currentYoutubeId === "" && svc._currentTitle !== ident && svc._currentTitle.toLowerCase() !== pName) {
                isNewTrack = true;
            }
        } else if (svc._currentCanonicalUrl !== "" && cUrl !== "" && svc._currentCanonicalUrl !== cUrl && !isGenericTitle && rawTitle !== svc._currentTitle) {
            isNewTrack = true;
        }

        if (isNewTrack || forceReset) {
            svc._currentPlayerName = pName;
            svc._currentTitle = title;
            svc._currentArtist = artist;
            svc._currentCanonicalUrl = cUrl;
            svc._currentYoutubeId = ytId;
            svc._currentTrackKey = svc.computeTrackKey(pName, title, artist, cUrl);
            svc.cachedTrackUrl = rawUrl;
            svc.polledLen = 0;
            svc.cachedTrackLen = 0;
            svc.ytDuration = 0;
            svc._lastFetchedYtId = "";
            svc.cachedArtPath = "";
            svc.cachedArtUrl = "";
            svc._lastCachedArtSource = "";
            svc._lastRawDbusPos = -1;
            svc._restoredSavedTrackKey = "";
            svc._artRetryCount = 0;
            svc._lastFailedArtUrl = "";
            svc.trackedPos = 0;
            svc._lastTickMs = now;

            svc.applySavedStateIfMatching(pName, title, artist, cUrl, ytId);
            svc.posTick++;
        } else {
            // Same track: enrich any newly arrived fields without wiping progress/art
            if (rawTitle !== "") svc._currentTitle = title;
            if (artist !== "") svc._currentArtist = artist;
            if (rawUrl !== "") svc.cachedTrackUrl = rawUrl;
            if (cUrl !== "") svc._currentCanonicalUrl = cUrl;
            if (ytId !== "") svc._currentYoutubeId = ytId;
            svc._currentTrackKey = svc.computeTrackKey(pName, svc._currentTitle, svc._currentArtist, svc._currentCanonicalUrl);
            svc.applySavedStateIfMatching(pName, svc._currentTitle, svc._currentArtist, svc._currentCanonicalUrl, svc._currentYoutubeId);
        }

        const liveArt = svc.rawDbusArtUrl;
        if (liveArt !== "") {
            svc.captureArtSource(liveArt);
        }
        if (svc._currentYoutubeId !== "" && svc.ytDuration < 1.0 && svc._lastFetchedYtId !== svc._currentYoutubeId) {
            svc.fetchYoutubeDuration(svc._currentYoutubeId);
        }
        svc.triggerDbusPoll();
    }

    function fetchYoutubeDuration(ytId) {
        const id = String(ytId || "").trim();
        if (id === "") return;
        if (ytDurProc.running) {
            svc._ytFetchQueued = true;
            svc._pendingYtFetchId = id;
            return;
        }
        svc._lastFetchedYtId = id;
        ytDurProc.command = [
            "python3", "-c",
            "import re, sys, urllib.request\n" +
            "vid = sys.argv[1]\n" +
            "try:\n" +
            "    req = urllib.request.Request(\n" +
            "        f'https://www.youtube.com/watch?v={vid}',\n" +
            "        headers={'User-Agent': 'Mozilla/5.0', 'Accept-Language': 'en-US,en;q=0.9'}\n" +
            "    )\n" +
            "    html = urllib.request.urlopen(req, timeout=4).read().decode('utf-8', 'ignore')\n" +
            "    if '\"isLive\":true' in html:\n" +
            "        print(f'{vid}|0')\n" +
            "    else:\n" +
            "        m = re.search(r'\"lengthSeconds\":\"(\\d+)\"', html)\n" +
            "        print(f'{vid}|{m.group(1) if m else 0}')\n" +
            "except Exception:\n" +
            "    print(f'{vid}|0')\n",
            id
        ];
        ytDurProc.running = true;
    }

    function applyDbusSample(posSec, lenSec, artStr, urlStr, artistStr, titleStr) {
        if (!svc.hasPlayer) return;
        const now = Date.now();
        const pName = svc.normalizedPlayerName(svc.activePlayer);
        const cleanTitle = String(titleStr || "").trim();
        const cleanArtist = String(artistStr || "").trim();
        const cleanUrl = String(urlStr || "").trim();
        const cleanArt = String(artStr || "").trim();

        if (cleanTitle !== "") svc._polledTitle = cleanTitle;
        if (cleanArtist !== "") svc._polledArtist = cleanArtist;

        const ytId = svc.extractYoutubeId(cleanUrl);
        const cUrl = svc.canonicalTrackUrl(cleanUrl);
        const effTitle = cleanTitle !== "" ? cleanTitle : svc._currentTitle;
        const effArtist = cleanArtist !== "" ? cleanArtist : svc._currentArtist;

        // Check if track changed between signal and poll completion
        const ident = String(svc.activePlayer.identity || "").trim();
        const isGenericPollTitle = (cleanTitle === "" || cleanTitle === ident || cleanTitle.toLowerCase() === pName);
        let trackChanged = false;
        if (svc._currentYoutubeId !== "" && ytId !== "" && svc._currentYoutubeId !== ytId) {
            trackChanged = true;
        } else if (!isGenericPollTitle && svc._currentTitle !== "" && cleanTitle !== svc._currentTitle) {
            if (svc._currentYoutubeId === "" && svc._currentTitle !== ident && svc._currentTitle.toLowerCase() !== pName) {
                trackChanged = true;
            }
        }

        if (trackChanged) {
            svc._currentPlayerName = pName;
            svc._currentTitle = effTitle;
            svc._currentArtist = effArtist;
            svc._currentCanonicalUrl = cUrl;
            svc._currentYoutubeId = ytId;
            svc._currentTrackKey = svc.computeTrackKey(pName, effTitle, effArtist, cUrl);
            svc.cachedTrackUrl = cleanUrl;
            svc.cachedTrackLen = lenSec >= 1.0 ? lenSec : 0;
            svc.polledLen = lenSec >= 1.0 ? lenSec : 0;
            svc.ytDuration = 0;
            svc._lastFetchedYtId = "";
            svc.cachedArtPath = "";
            svc.cachedArtUrl = "";
            svc._lastCachedArtSource = "";
            svc._restoredSavedTrackKey = "";
            svc._lastRawDbusPos = posSec >= 0 ? posSec : -1;
            svc.trackedPos = Math.max(0, posSec);
            svc._lastTickMs = now;
            svc.applySavedStateIfMatching(pName, effTitle, effArtist, cUrl, ytId);
            if (cleanArt !== "") svc.captureArtSource(cleanArt);
            if (ytId !== "") svc.fetchYoutubeDuration(ytId);
            svc.posTick++;
            svc.scheduleSave();
            return;
        }

        // Same track: update metadata fields without clearing cached values
        if (cleanTitle !== "") svc._currentTitle = cleanTitle;
        if (cleanArtist !== "") svc._currentArtist = cleanArtist;
        if (cleanUrl !== "") svc.cachedTrackUrl = cleanUrl;
        if (cUrl !== "") svc._currentCanonicalUrl = cUrl;
        if (ytId !== "") svc._currentYoutubeId = ytId;
        svc._currentTrackKey = svc.computeTrackKey(pName, svc._currentTitle, svc._currentArtist, svc._currentCanonicalUrl);

        if (lenSec >= 1.0) {
            if (Math.abs(lenSec - svc.cachedTrackLen) > 0.5) {
                svc.cachedTrackLen = lenSec;
                svc.scheduleSave();
            }
            svc.polledLen = lenSec;
        } else if (svc.cachedTrackLen >= 1.0) {
            svc.polledLen = svc.cachedTrackLen;
        }
        if (svc._currentYoutubeId !== "" && svc.ytDuration < 1.0 && svc._lastFetchedYtId !== svc._currentYoutubeId) {
            svc.fetchYoutubeDuration(svc._currentYoutubeId);
        }

        if (cleanArt !== "") {
            svc.captureArtSource(cleanArt);
        } else if (svc.rawDbusArtUrl !== "") {
            svc.captureArtSource(svc.rawDbusArtUrl);
        }

        if (posSec >= 0) {
            const prevRaw = svc._lastRawDbusPos;
            svc._lastRawDbusPos = posSec;
            const len = svc.trackLength;
            const clampedPos = len >= 1.0 ? Math.min(len, posSec) : posSec;

            if (posSec > 0.25) {
                const rawMoved = (prevRaw < 0) || (Math.abs(posSec - prevRaw) >= 0.15);
                if (rawMoved) {
                    // D-Bus reported a genuine advancing/seeked position
                    svc.trackedPos = clampedPos;
                    svc._lastTickMs = now;
                    svc.scheduleSave();
                } else if (!svc.isPlaying) {
                    // Paused at a real D-Bus position
                    svc.trackedPos = clampedPos;
                    svc._lastTickMs = now;
                } else if (svc.trackedPos < clampedPos - 0.5) {
                    svc.trackedPos = clampedPos;
                    svc._lastTickMs = now;
                }
                // If raw didn't move while playing, D-Bus is frozen at a stale value; keep smooth wall-clock!
            } else {
                // posSec <= 0.25: only reset if D-Bus previously gave real >1.5s positions (user restarted/looped)
                if (prevRaw > 1.5) {
                    svc.trackedPos = clampedPos;
                    svc._lastTickMs = now;
                    svc.scheduleSave();
                }
            }
        }

        // Re-check saved state in case metadata/url arrived for the first time via this poll
        svc.applySavedStateIfMatching(pName, svc._currentTitle, svc._currentArtist, svc._currentCanonicalUrl, svc._currentYoutubeId);
        svc.posTick++;
    }

    function advanceWallClock() {
        const now = Date.now();
        if (!svc.hasPlayer || !svc.isPlaying) {
            svc._lastTickMs = now;
            return;
        }
        const dt = svc._lastTickMs > 0 ? (now - svc._lastTickMs) / 1000.0 : 0;
        svc._lastTickMs = now;
        if (dt > 0 && dt < 30.0) {
            const nextPos = svc.trackedPos + dt * svc.playbackRate();
            const len = svc.trackLength;
            if (len >= 1.0 && nextPos > (len + 2.0) && svc._lastRawDbusPos <= 0.25 && svc.ytDuration < 1.0) {
                // Playing past a partial/MSE buffer length without authoritative YouTube duration: uncap instead of freezing
                svc.cachedTrackLen = 0;
                svc.polledLen = 0;
                svc.trackedPos = nextPos;
                svc.scheduleSave();
            } else {
                svc.trackedPos = len >= 1.0 ? Math.min(len, nextPos) : nextPos;
            }
            svc.posTick++;
        }
        if ((now - svc._lastHeartbeatSaveMs) >= 4000) {
            svc.saveStateNow();
        }
    }

    function triggerDbusPoll() {
        if (!svc.hasPlayer) return;
        if (mprisPollProc.running) {
            svc._pollQueued = true;
            return;
        }
        const pName = svc.mprisPlayerArg();
        const fmt = "{{position}}\x1f{{mpris:length}}\x1f{{mpris:artUrl}}\x1f{{xesam:url}}\x1f{{xesam:artist}}\x1f{{status}}\x1f{{xesam:title}}";
        mprisPollProc.command = pName !== ""
            ? ["playerctl", "-p", pName, "metadata", "--format", fmt]
            : ["playerctl", "metadata", "--format", fmt];
        mprisPollProc.running = true;
    }

    function seekToFraction(frac) {
        if (!svc.hasPlayer) return;
        const f = Math.max(0, Math.min(1, Number(frac) || 0));
        const len = svc.trackLength;
        const canSeek = Boolean(svc.activePlayer.canSeek);
        if (!canSeek) return;
        if (len >= 1.0) {
            const target = f * len;
            const delta = target - svc.trackedPos;
            if (svc.activePlayer.positionSupported) {
                svc.activePlayer.position = target;
            } else {
                svc.activePlayer.seek(delta);
            }
            svc.trackedPos = target;
        } else {
            const delta = (f - 0.5) * 30.0;
            svc.activePlayer.seek(delta);
            svc.trackedPos = Math.max(0, svc.trackedPos + delta);
        }
        svc._lastTickMs = Date.now();
        svc.posTick++;
        svc.saveStateNow();
        svc.triggerDbusPoll();
    }

    function seekRelative(deltaSeconds) {
        if (!svc.hasPlayer || !svc.activePlayer.canSeek) return;
        const d = Number(deltaSeconds) || 0;
        const len = svc.trackLength;
        let next = Math.max(0, svc.trackedPos + d);
        if (len >= 1.0) next = Math.min(len, next);
        svc.activePlayer.seek(d);
        svc.trackedPos = next;
        svc._lastTickMs = Date.now();
        svc.posTick++;
        svc.saveStateNow();
        svc.triggerDbusPoll();
    }

    function scheduleSave() {
        saveDebounceTimer.restart();
    }

    function saveStateNow() {
        if (!svc.hasPlayer || svc._currentTitle === "") return;
        const ident = String(svc.activePlayer.identity || "").trim();
        if (svc._currentTitle === ident || svc._currentTitle.toLowerCase() === svc._currentPlayerName) {
            return;
        }
        if (svc.trackedPos < 0.5 && svc._restoredSavedTrackKey === "" && svc._savedState &&
            svc.savedMatchesCurrent(svc._savedState, svc._currentPlayerName, svc._currentTitle, svc._currentArtist, svc._currentCanonicalUrl, svc._currentYoutubeId)) {
            // Don't clobber a matching saved position with 0 before restoration runs
            return;
        }
        if (saveStateProc.running) {
            svc._saveQueued = true;
            return;
        }
        const now = Date.now();
        svc._lastHeartbeatSaveMs = now;
        svc._lastSelfWriteMs = now;
        const payloadObj = {
            version: 1,
            player: svc._currentPlayerName,
            trackKey: svc._currentTrackKey,
            title: svc._currentTitle,
            artist: svc._currentArtist,
            canonicalUrl: svc._currentCanonicalUrl,
            youtubeId: svc._currentYoutubeId,
            url: svc.cachedTrackUrl,
            length: svc.trackLength,
            ytDuration: svc.ytDuration,
            position: svc.trackedPos,
            lastDbusPos: svc._lastRawDbusPos,
            isPlaying: svc.isPlaying,
            rate: svc.playbackRate(),
            artUrl: svc.cachedArtUrl || svc.rawDbusArtUrl,
            cachedArtPath: svc.cachedArtPath,
            savedAtMs: now
        };
        svc._savedState = payloadObj;
        const payload = JSON.stringify(payloadObj, null, 2) + "\n";
        saveStateProc.command = [
            "python3", "-c",
            "import os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p), exist_ok=True); tmp=p+'.tmp'; open(tmp,'w',encoding='utf-8').write(sys.argv[2]); os.replace(tmp,p)",
            svc.statePath,
            payload
        ];
        saveStateProc.running = true;
    }

    function clearSavedState() {
        svc._savedState = null;
        svc._restoredSavedTrackKey = "";
        svc._lastSelfWriteMs = Date.now();
        saveStateProc.command = [
            "python3", "-c",
            "import os,sys\ntry: os.remove(sys.argv[1])\nexcept OSError: pass",
            svc.statePath
        ];
        saveStateProc.running = false;
        saveStateProc.running = true;
    }

    function applyLoadedSavedState(rawText) {
        svc._savedStateLoaded = true;
        if (!rawText || rawText.trim() === "") {
            svc._savedState = null;
            return;
        }
        try {
            const parsed = JSON.parse(rawText);
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                svc._savedState = parsed;
                if (svc.hasPlayer) {
                    svc.applySavedStateIfMatching(
                        svc._currentPlayerName || svc.normalizedPlayerName(svc.activePlayer),
                        svc._currentTitle || svc.trackName,
                        svc._currentArtist || String(svc.activePlayer.trackArtist || "").trim(),
                        svc._currentCanonicalUrl,
                        svc._currentYoutubeId
                    );
                }
            }
        } catch (e) {
            svc._savedState = null;
        }
    }

    onActivePlayerChanged: svc.reconcileTrackMetadata(false)
    onTrackNameChanged: svc.reconcileTrackMetadata(false)
    onRawDbusArtUrlChanged: {
        if (svc.rawDbusArtUrl !== "") {
            svc.captureArtSource(svc.rawDbusArtUrl);
        }
    }
    onIsPlayingChanged: {
        svc._lastTickMs = Date.now();
        if (svc.isPlaying) {
            svc.scheduleSave();
        } else {
            svc.saveStateNow();
        }
        svc.triggerDbusPoll();
    }

    Component.onCompleted: {
        if (svc.hasPlayer) {
            svc.reconcileTrackMetadata(true);
        }
    }

    Connections {
        target: svc.activePlayer
        ignoreUnknownSignals: true

        function onPositionChanged() {
            svc.triggerDbusPoll();
        }
        function onMetadataChanged() {
            svc.reconcileTrackMetadata(false);
        }
        function onPlaybackStateChanged() {
            svc._lastTickMs = Date.now();
            svc.saveStateNow();
            svc.triggerDbusPoll();
        }
    }

    Timer {
        id: wallClockTimer
        interval: 1000
        running: svc.hasPlayer && svc.isPlaying
        repeat: true
        onTriggered: svc.advanceWallClock()
    }

    Timer {
        id: dbusPollTimer
        interval: 3000
        running: svc.hasPlayer && svc.isPlaying
        repeat: true
        onTriggered: svc.triggerDbusPoll()
    }

    Timer {
        id: saveDebounceTimer
        interval: 150
        repeat: false
        onTriggered: svc.saveStateNow()
    }

    Timer {
        id: clearOnPlayerGoneTimer
        interval: 5000
        repeat: false
        onTriggered: {
            if (!svc.hasPlayer) {
                svc.clearSavedState();
            }
        }
    }

    Timer {
        id: artRetryTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (!svc.hasPlayer) return;
            if (svc.rawDbusArtUrl !== "") {
                svc._lastCachedArtSource = "";
                svc.captureArtSource(svc.rawDbusArtUrl);
            } else if (svc.cachedArtPath !== "") {
                svc.artRevision++;
            }
        }
    }

    Process {
        id: mprisPollProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").replace(/\r?\n$/, "");
                if (raw !== "") {
                    const parts = raw.split("\x1f");
                    if (parts.length >= 2) {
                        const posUs = Number((parts[0] || "").trim());
                        const lenUs = Number((parts[1] || "").trim());
                        const artStr = parts.length >= 3 ? (parts[2] || "").trim() : "";
                        const urlStr = parts.length >= 4 ? (parts[3] || "").trim() : "";
                        const artistStr = parts.length >= 5 ? (parts[4] || "").trim() : "";
                        const titleStr = parts.length >= 7 ? parts.slice(6).join("\x1f").trim() : "";
                        const posSec = (!isNaN(posUs) && posUs >= 0) ? (posUs / 1000000.0) : -1;
                        const lenSec = (!isNaN(lenUs) && lenUs >= 1000000.0) ? (lenUs / 1000000.0) : 0;
                        svc.applyDbusSample(posSec, lenSec, artStr, urlStr, artistStr, titleStr);
                    }
                }
                if (svc._pollQueued) {
                    svc._pollQueued = false;
                    svc.triggerDbusPoll();
                }
            }
        }
    }

    Process {
        id: artCacheProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const dst = (text || "").trim();
                if (dst !== "" && svc.hasPlayer) {
                    svc.cachedArtPath = dst;
                    svc.artRevision++;
                    svc.scheduleSave();
                }
                if (svc._artCopyQueued) {
                    const nextSrc = svc._pendingArtCopySrc;
                    const nextKey = svc._pendingArtCopyKey;
                    svc._artCopyQueued = false;
                    svc._pendingArtCopySrc = "";
                    svc._pendingArtCopyKey = "";
                    if (nextSrc !== "" && svc.hasPlayer) {
                        svc.enqueueArtCache(nextSrc, nextKey);
                    }
                }
            }
        }
    }

    Process {
        id: ytDurProc
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                const sep = raw.indexOf("|");
                if (sep > 0) {
                    const vid = raw.slice(0, sep).trim();
                    const dur = Number(raw.slice(sep + 1).trim());
                    if (vid === svc._currentYoutubeId && dur >= 1.0 && isFinite(dur)) {
                        svc.ytDuration = dur;
                        svc.posTick++;
                        svc.scheduleSave();
                    }
                }
                if (svc._ytFetchQueued) {
                    const nextVid = svc._pendingYtFetchId;
                    svc._ytFetchQueued = false;
                    svc._pendingYtFetchId = "";
                    if (nextVid !== "" && nextVid === svc._currentYoutubeId && svc.ytDuration < 1.0) {
                        svc.fetchYoutubeDuration(nextVid);
                    }
                }
            }
        }
    }

    Process {
        id: saveStateProc
        command: ["true"]
        running: false
        onExited: {
            if (svc._saveQueued) {
                svc._saveQueued = false;
                if (svc.hasPlayer && svc._currentTitle !== "") {
                    svc.saveStateNow();
                }
            }
        }
    }

    FileView {
        id: stateFile
        path: svc.statePath
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: svc.applyLoadedSavedState(stateFile.text())
        onLoadFailed: svc.applyLoadedSavedState("")
    }
}
