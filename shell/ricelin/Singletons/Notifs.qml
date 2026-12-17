pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

/**
 * Notification bridge for Ricelin UI: mirrors ai-native-shell's shared NotificationService
 * without instantiating a second org.freedesktop.Notifications D-Bus server.
 */
Singleton {
    id: root

    property var externalService: null
    property var seenIds: ({})
    property var arrivalMs: ({})
    property var popups: []
    property int tick: 0
    property var expandedApps: ({})
    property var expireAt: ({})

    /**
     * Newest notification as `{ id, app, summary }` for the resting pill's live line, held a few seconds after the toasts clear; null when nothing is fresh.
     */
    property var flash: null
    readonly property int flashMs: 6000

    function bindService(svc) {
        if (root.externalService === svc)
            return;
        root.externalService = svc || null;
        if (!svc) {
            root.popups = [];
            root.flash = null;
            return;
        }
        var items = svc.historyItems || [];
        var a = Object.assign({}, root.arrivalMs);
        for (var i = 0; i < items.length; i++) {
            var it = items[i];
            if (it && it.id !== undefined && !a[it.id])
                a[it.id] = it.time || Date.now();
        }
        root.arrivalMs = a;
    }

    onPopupsChanged: if (popups.length === 0 && flash)
        flashTimer.restart()

    Timer {
        id: flashTimer
        interval: root.flashMs
        onTriggered: root.flash = null
    }

    readonly property var allItems: (externalService && externalService.historyItems) ? externalService.historyItems : []
    readonly property int count: allItems.length

    readonly property int unread: {
        var u = 0;
        for (var i = 0; i < allItems.length; i++) {
            var it = allItems[i];
            if (it && it.unread !== false && !seenIds[it.id])
                u++;
        }
        return u;
    }

    readonly property var groups: {
        var map = {};
        var order = [];
        for (var i = 0; i < allItems.length; i++) {
            var n = allItems[i];
            if (!n)
                continue;
            var app = root.appOf(n);
            if (map[app] === undefined) {
                map[app] = [];
                order.push(app);
            }
            map[app].push({
                live: !n.isCached,
                n: n,
                t: n.time || arrivalMs[n.id] || 0
            });
        }
        function coalesce(list, it) {
            var last = list.length > 0 ? list[list.length - 1] : null;
            if (last && last.n.summary === it.n.summary && last.n.body === it.n.body) {
                last.count++;
                last.items.push(it.n);
            } else {
                list.push({ live: it.live, n: it.n, count: 1, items: [it.n] });
            }
        }
        var gs = order.map(function(app) {
            var items = map[app];
            items.sort(function(a, b) { return b.t - a.t; });
            var criticals = [];
            var entries = [];
            for (var k = 0; k < items.length; k++)
                coalesce(items[k].n.urgency === NotificationUrgency.Critical ? criticals : entries, items[k]);
            var preview = items.find(function(it) { return it.n.urgency !== NotificationUrgency.Critical; });
            return {
                app: app,
                count: items.length,
                t: items[0].t,
                newest: items[0].n,
                preview: preview ? preview.n : items[0].n,
                criticals: criticals,
                entries: entries
            };
        });
        gs.sort(function(a, b) { return b.t - a.t; });
        return gs;
    }

    function appOf(n) {
        return (n && n.appName && n.appName.length) ? n.appName : "System";
    }

    function isMuted(app) {
        return (Flags.notifMuted || []).indexOf(app) >= 0;
    }

    /** Apps seen this session plus every muted one, so a muted app stays switchable after its notifications are gone. */
    readonly property var knownApps: {
        var out = [];
        var add = function(a) { if (a && out.indexOf(a) < 0) out.push(a); };
        for (var i = 0; i < groups.length; i++) add(groups[i].app);
        var m = Flags.notifMuted || [];
        for (var j = 0; j < m.length; j++) add(m[j]);
        return out.sort(function(a, b) { return a.toLowerCase() < b.toLowerCase() ? -1 : 1; });
    }

    function setMuted(app, on) {
        var m = (Flags.notifMuted || []).filter(function(a) { return a !== app; });
        if (on) m.push(app);
        Flags.notifMuted = m;
    }

    /**
     * Notification text without terminal colour codes, which some CLI tools send along.
     */
    function plain(text) {
        return String(text || "").replace(/\x1b\[[0-9;]*m/g, "");
    }

    function _desktopEntryOf(n) {
        if (!n) return "";
        if (n.desktopEntry && n.desktopEntry.length) return n.desktopEntry;
        if (n.notification && n.notification.desktopEntry && n.notification.desktopEntry.length)
            return n.notification.desktopEntry;
        return "";
    }

    function iconFor(n) {
        if (!n) return "";
        var img = n.image || "";
        var names = [];
        if (img.indexOf("image://icon/") === 0) {
            names.push(img.substring(13));
        } else if (img.length && !/\.svg$/i.test(img)) {
            return img;
        }
        names.push(n.appIcon, _desktopEntryOf(n), (n.appName || n.app || "").toLowerCase());
        for (var i = 0; i < names.length; i++) {
            var nm = names[i];
            if (!nm || !nm.length) continue;
            if (nm.indexOf("/") === 0 || nm.indexOf("file://") === 0) return nm;
            var p = Quickshell.iconPath(nm, true);
            if (p.length) return p;
        }
        return "";
    }

    function dismissEntry(e) {
        if (!e || !e.items) return;
        var ids = [];
        var idSet = {};
        for (var i = 0; i < e.items.length; i++) {
            var n = e.items[i];
            if (!n) continue;
            var nid = n.notifId !== undefined ? n.notifId : n.id;
            if (nid !== undefined) {
                ids.push(nid);
                idSet[nid] = true;
            }
        }
        if (root.flash && idSet[root.flash.id])
            root.flash = null;
        root.popups = root.popups.filter(function(p) {
            var pid = p.notifId !== undefined ? p.notifId : p.id;
            return !idSet[pid];
        });
        if (externalService && ids.length > 0)
            externalService.discardNotifications(ids);
    }

    /**
     * Focuses the app's window, workspace switch included, by matching desktopEntry or appName to window classes.
     */
    function raiseWindow(n) {
        if (!n) return;
        var de = _desktopEntryOf(n);
        var token = String(de.length ? de : (n.appName || "")).toLowerCase();
        if (token.length === 0) return;
        Quickshell.execDetached(["sh", "-c",
            "addr=$(hyprctl clients -j | jq -r --arg q \"$1\" 'first(.[] | select(((.class | if . then ascii_downcase else \"\" end) | contains($q)) or ((.initialClass | if . then ascii_downcase else \"\" end) | contains($q))) | .address)'); [ -n \"$addr\" ] && hyprctl dispatch \"hl.dsp.focus({ window = \\\"address:$addr\\\" })\"",
            "sh", token]);
    }

    /**
     * Invokes the default action when there is one, then jumps to the app's window.
     */
    function activateNotif(n) {
        if (!n) return;
        var acts = n.actions || [];
        for (var i = 0; i < acts.length; i++) {
            if (acts[i] && acts[i].identifier === "default" && typeof acts[i].invoke === "function") {
                acts[i].invoke();
                break;
            }
        }
        raiseWindow(n);
    }

    function activateEntry(e) {
        if (!e || !e.n) return;
        activateNotif(e.n);
        dismissEntry(e);
    }

    function dismissApp(app) {
        var ids = [];
        var idSet = {};
        for (var i = 0; i < allItems.length; i++) {
            var n = allItems[i];
            if (n && root.appOf(n) === app) {
                var nid = n.notifId !== undefined ? n.notifId : n.id;
                ids.push(nid);
                idSet[nid] = true;
            }
        }
        if (root.flash && idSet[root.flash.id])
            root.flash = null;
        root.popups = root.popups.filter(function(p) {
            var pid = p.notifId !== undefined ? p.notifId : p.id;
            return !idSet[pid];
        });
        if (externalService && ids.length > 0)
            externalService.discardNotifications(ids);
    }

    function markAllSeen() {
        var m = Object.assign({}, root.seenIds);
        for (var i = 0; i < allItems.length; i++) {
            if (allItems[i]) m[allItems[i].id] = true;
        }
        root.seenIds = m;
        if (externalService)
            externalService.markAllRead();
    }

    function clearAll() {
        root.popups = [];
        root.flash = null;
        root.seenIds = ({});
        root.arrivalMs = ({});
        root.expireAt = ({});
        if (externalService)
            externalService.clearAll();
    }

    function removePopup(n) {
        if (!n) return;
        var nid = n.notifId !== undefined ? n.notifId : n.id;
        root.popups = root.popups.filter(function(p) {
            var pid = p.notifId !== undefined ? p.notifId : p.id;
            return p !== n && pid !== nid;
        });
        if (externalService && nid !== undefined)
            externalService.dismissPopup(nid);
    }

    function toggleExpanded(app) {
        var e = Object.assign({}, expandedApps);
        e[app] = e[app] !== true;
        root.expandedApps = e;
    }

    function ageLabel(n) {
        void root.tick;
        if (!n) return "";
        var t = arrivalMs[n.id] || n.time || n.ts;
        if (!t) return "";
        var m = Math.floor((Date.now() - t) / 60000);
        if (m < 1) return "now";
        if (m < 60) return m + "m";
        return Math.floor(m / 60) + "h";
    }

    Timer {
        interval: 30000
        running: root.count > 0
        repeat: true
        onTriggered: root.tick++
    }

    Connections {
        target: root.externalService

        function onNotify(record) {
            if (!record)
                return;
            var nid = record.id;
            var a = Object.assign({}, root.arrivalMs);
            a[nid] = record.time || Date.now();
            root.arrivalMs = a;

            var e = Object.assign({}, root.expireAt);
            var ms = Math.max(1, Flags.notifSecs || 4) * 1000;
            e[nid] = Date.now() + (record.urgency === NotificationUrgency.Low ? ms * 0.625 : ms);
            root.expireAt = e;

            var critical = record.urgency === NotificationUrgency.Critical;
            if (critical || (!Flags.dnd && !root.isMuted(root.appOf(record)))) {
                root.popups = root.popups.filter(function(p) { return p.id !== nid; }).concat([record]).slice(-3);
                root.flash = {
                    id: nid,
                    app: root.appOf(record),
                    summary: root.plain(record.summary || record.body)
                };
                flashTimer.restart();
            }
        }

        function onDiscard(id) {
            root.popups = root.popups.filter(function(p) { return p.id !== id && p.notifId !== id; });
            if (root.flash && root.flash.id === id)
                root.flash = null;
            var a = Object.assign({}, root.arrivalMs);
            delete a[id];
            root.arrivalMs = a;
            var e = Object.assign({}, root.expireAt);
            delete e[id];
            root.expireAt = e;
        }

        function onDiscardAll() {
            root.popups = [];
            root.flash = null;
            root.arrivalMs = ({});
            root.expireAt = ({});
        }
    }
}
