pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

Item {
    id: service
    visible: false

    property var configStore: null
    property bool dndEnabled: false
    property int maxHistory: 50
    property int maxPopups: 6
    property int defaultTimeoutMs: 5500

    property var historyItems: []
    property var activePopups: []
    property var _timersById: ({})
    property double _lastSoundMs: 0
    property int _nextInternalId: -1000
    readonly property string defaultSoundPath: decodeURIComponent(
        Qt.resolvedUrl("../../assets/sounds/notification-chime.wav").toString().replace(/^file:\/\//, "")
    )

    function playNotificationSound(notif) {
        if (service.dndEnabled) return;
        const soundEnabled = service.configStore ? service.configStore.notificationSoundEnabled : true;
        if (!soundEnabled) return;

        const hints = (notif && ("hints" in notif) && notif.hints) ? notif.hints : null;
        if (hints && (hints["suppress-sound"] === true || hints["suppress-sound"] === 1)) {
            return;
        }

        const now = Date.now();
        if (now - service._lastSoundMs < 450) return;
        service._lastSoundMs = now;

        const hintFile = (hints && hints["sound-file"])
                         ? String(hints["sound-file"]).replace(/^file:\/\//, "")
                         : "";
        const hintName = (hints && hints["sound-name"]) ? String(hints["sound-name"]) : "";
        const urgencyTag = (notif && notif.urgency === NotificationUrgency.Critical) ? "critical" : "normal";

        Quickshell.execDetached([
            "sh",
            "-c",
            "play_file() { "
            + "if command -v pw-play >/dev/null 2>&1; then pw-play --media-role=Notification \"$1\" >/dev/null 2>&1 && return 0; fi; "
            + "if command -v paplay >/dev/null 2>&1; then paplay \"$1\" >/dev/null 2>&1 && return 0; fi; "
            + "return 1; "
            + "}; "
            + "if [ -n \"$1\" ] && [ -f \"$1\" ]; then play_file \"$1\" && exit 0; fi; "
            + "if [ -n \"$2\" ] && command -v canberra-gtk-play >/dev/null 2>&1; then canberra-gtk-play -i \"$2\" >/dev/null 2>&1 && exit 0; fi; "
            + "if [ \"$3\" = \"critical\" ] && [ -f /usr/share/sounds/freedesktop/stereo/dialog-warning.oga ]; then play_file /usr/share/sounds/freedesktop/stereo/dialog-warning.oga && exit 0; fi; "
            + "if [ -f \"$4\" ]; then play_file \"$4\" && exit 0; fi; "
            + "if [ -f /usr/share/sounds/freedesktop/stereo/message-new-instant.oga ]; then play_file /usr/share/sounds/freedesktop/stereo/message-new-instant.oga && exit 0; fi",
            "sidr-notif-sound",
            hintFile,
            hintName,
            urgencyTag,
            service.defaultSoundPath
        ]);
    }

    readonly property bool silent: service.dndEnabled
    readonly property var notifications: service.historyItems
    readonly property var popupList: service.activePopups

    readonly property var groupsByAppName: _buildGroups(service.historyItems)
    readonly property var appNameList: _sortedAppNames(service.groupsByAppName)

    readonly property int unreadCount: {
        let count = 0;
        for (let i = 0; i < service.historyItems.length; i++) {
            if (service.historyItems[i].unread) count++;
        }
        return count;
    }

    signal notify(var notification)
    signal discard(int id)
    signal discardAll()
    signal timeout(int id)
    signal timeoutWithAnimation(int id)

    Component {
        id: popupTimerComponent
        Timer {
            id: pTimer
            required property int notifId
            property string appName: ""
            property int remainingMs: 5500
            property double startedAtMs: 0
            property bool paused: false

            interval: Math.max(100, pTimer.remainingMs)
            repeat: false
            running: false

            function startFresh(ms) {
                pTimer.remainingMs = Math.max(200, ms);
                pTimer.paused = false;
                pTimer.interval = pTimer.remainingMs;
                pTimer.startedAtMs = Date.now();
                pTimer.restart();
            }

            function pause() {
                if (pTimer.paused || !pTimer.running) return;
                const elapsed = Math.max(0, Date.now() - pTimer.startedAtMs);
                pTimer.remainingMs = Math.max(200, pTimer.remainingMs - elapsed);
                pTimer.paused = true;
                pTimer.stop();
            }

            function resume() {
                if (!pTimer.paused) return;
                pTimer.paused = false;
                pTimer.interval = Math.max(200, pTimer.remainingMs);
                pTimer.startedAtMs = Date.now();
                pTimer.restart();
            }

            onTriggered: {
                service.timeoutNotification(pTimer.notifId);
            }
        }
    }

    function _buildGroups(items) {
        const groups = {};
        for (let i = 0; i < items.length; i++) {
            const n = items[i];
            if (!n || !n.appName || (!n.summary && !n.body)) continue;
            if (!groups[n.appName]) {
                groups[n.appName] = {
                    appName: n.appName,
                    appIcon: n.appIcon || "",
                    notifications: [],
                    time: 0,
                    totalCount: 0
                };
            }
            const g = groups[n.appName];
            if (!g.appIcon && n.appIcon) g.appIcon = n.appIcon;
            g.notifications.push(n);
            g.time = Math.max(g.time, n.time || 0);
            g.totalCount++;
        }
        return groups;
    }

    function _sortedAppNames(groups) {
        return Object.keys(groups).sort(function(a, b) {
            return (groups[b].time || 0) - (groups[a].time || 0);
        });
    }

    function _destroyTimer(notifId) {
        const key = String(notifId);
        const t = service._timersById[key];
        if (t) {
            t.stop();
            t.destroy();
            delete service._timersById[key];
        }
    }

    function _createOrRestartTimer(record) {
        if (!record) return;
        // Critical notifications stay visible until dismissed unless explicit positive timeout is given
        if (record.urgency === NotificationUrgency.Critical && !(record.rawExpireTimeout > 0)) {
            service._destroyTimer(record.notifId);
            return;
        }
        const key = String(record.notifId);
        let t = service._timersById[key];
        if (!t) {
            t = popupTimerComponent.createObject(service, {
                notifId: record.notifId,
                appName: record.appName
            });
            service._timersById[key] = t;
        } else {
            t.appName = record.appName;
        }
        const configuredMs = (service.configStore && service.configStore.notificationTimeoutMs)
                             ? service.configStore.notificationTimeoutMs
                             : service.defaultTimeoutMs;
        const ms = record.rawExpireTimeout > 0 ? record.rawExpireTimeout : configuredMs;
        t.startFresh(ms);
    }

    function pauseAllTimers() {
        const keys = Object.keys(service._timersById);
        for (let i = 0; i < keys.length; i++) {
            const t = service._timersById[keys[i]];
            if (t) t.pause();
        }
    }

    function resumeAllTimers() {
        const keys = Object.keys(service._timersById);
        for (let i = 0; i < keys.length; i++) {
            const t = service._timersById[keys[i]];
            if (t) t.resume();
        }
    }

    function pauseGroupTimers(appName) {
        if (!appName) return;
        const keys = Object.keys(service._timersById);
        for (let i = 0; i < keys.length; i++) {
            const t = service._timersById[keys[i]];
            if (t && t.appName === appName) t.pause();
        }
    }

    function resumeGroupTimers(appName) {
        if (!appName) return;
        const keys = Object.keys(service._timersById);
        for (let i = 0; i < keys.length; i++) {
            const t = service._timersById[keys[i]];
            if (t && t.appName === appName) t.resume();
        }
    }

    function timeoutNotification(notifId) {
        service.timeoutWithAnimation(notifId);
        service.timeout(notifId);
        service.dismissPopup(notifId);
    }

    function toggleDnd() {
        service.dndEnabled = !service.dndEnabled;
        if (service.dndEnabled) {
            service.clearPopups();
        }
    }

    function clearPopups() {
        const keys = Object.keys(service._timersById);
        for (let i = 0; i < keys.length; i++) {
            service._destroyTimer(keys[i]);
        }
        service.activePopups = [];
    }

    function markAllRead() {
        let changed = false;
        const next = service.historyItems.map(function(item) {
            if (item.unread) {
                changed = true;
                return Object.assign({}, item, { unread: false });
            }
            return item;
        });
        if (changed) {
            service.historyItems = next;
        }
    }

    function dismissPopup(notifId) {
        service._destroyTimer(notifId);
        service.activePopups = service.activePopups.filter(function(p) {
            return p.notifId !== notifId;
        });
    }

    function discardNotification(notifId) {
        service.dismissHistory(notifId);
    }

    function discardNotifications(ids) {
        if (!ids || ids.length === 0) return;
        const idSet = {};
        for (let i = 0; i < ids.length; i++) {
            const id = Number(ids[i]);
            idSet[id] = true;
            service._destroyTimer(id);
        }
        for (let i = 0; i < service.historyItems.length; i++) {
            const item = service.historyItems[i];
            if (idSet[item.notifId] && item.notification) {
                item.notification.dismiss();
            }
        }
        service.historyItems = service.historyItems.filter(function(item) {
            return !idSet[item.notifId];
        });
        service.activePopups = service.activePopups.filter(function(p) {
            return !idSet[p.notifId];
        });
        for (let i = 0; i < ids.length; i++) {
            service.discard(Number(ids[i]));
        }
    }

    function dismissHistory(notifId) {
        const target = service.historyItems.find(function(item) {
            return item.notifId === notifId;
        });
        if (target && target.notification) {
            target.notification.dismiss();
        }
        service.historyItems = service.historyItems.filter(function(item) {
            return item.notifId !== notifId;
        });
        service.dismissPopup(notifId);
        service.discard(notifId);
    }

    function discardAllNotifications() {
        service.clearAll();
    }

    function clearAll() {
        for (let i = 0; i < service.historyItems.length; i++) {
            const notif = service.historyItems[i].notification;
            if (notif) {
                notif.dismiss();
            }
        }
        service.clearPopups();
        service.historyItems = [];
        service.discardAll();
    }

    function invokeAction(notifId, action) {
        if (action && typeof action.invoke === "function") {
            action.invoke();
        }
        service.dismissPopup(notifId);
    }

    function attemptInvokeAction(notifId, actionOrId, autoDiscard) {
        const shouldDiscard = autoDiscard === undefined ? true : !!autoDiscard;
        let actionObj = null;
        if (actionOrId && typeof actionOrId.invoke === "function") {
            actionObj = actionOrId;
        } else {
            const target = service.historyItems.find(function(item) {
                return item.notifId === notifId;
            }) || service.activePopups.find(function(item) {
                return item.notifId === notifId;
            });
            if (target && target.actions) {
                for (let i = 0; i < target.actions.length; i++) {
                    const a = target.actions[i];
                    if (a && (a.identifier === actionOrId || a.text === actionOrId)) {
                        actionObj = a;
                        break;
                    }
                }
            }
        }
        if (actionObj && typeof actionObj.invoke === "function") {
            actionObj.invoke();
        }
        if (shouldDiscard) {
            service.dismissHistory(notifId);
        }
    }

    onDndEnabledChanged: {
        if (service.dndEnabled) {
            service.clearPopups();
        }
    }

    function _snapshotActions(rawActions) {
        const out = [];
        if (!rawActions) return out;
        const len = rawActions.length || 0;
        for (let i = 0; i < len; i++) {
            const a = rawActions[i];
            if (a) out.push(a);
        }
        return out;
    }

    function _enqueueRecord(record, soundSource) {
        const nextHistory = [record].concat(
            service.historyItems.filter(function(item) { return item.notifId !== record.notifId; })
        );
        if (nextHistory.length > service.maxHistory) {
            nextHistory.length = service.maxHistory;
        }
        service.historyItems = nextHistory;

        if (!service.dndEnabled) {
            // Append newest at end so Ambxst StackView slides to newest (length - 1)
            const filtered = service.activePopups.filter(function(p) { return p.notifId !== record.notifId; });
            filtered.push(record);
            if (filtered.length > service.maxPopups) {
                const dropped = filtered.splice(0, filtered.length - service.maxPopups);
                for (let i = 0; i < dropped.length; i++) {
                    service._destroyTimer(dropped[i].notifId);
                }
            }
            service.activePopups = filtered;
            service._createOrRestartTimer(record);
            service.playNotificationSound(soundSource);
        }

        service.notify(record);
    }

    function pushInternalNotification(opts) {
        const o = opts || {};
        const nid = service._nextInternalId--;
        const nowMs = Date.now();
        const rawExpireMs = (o.timeoutMs && Number(o.timeoutMs) > 0) ? Math.round(Number(o.timeoutMs)) : 0;
        const timeoutMs = rawExpireMs > 0
                          ? rawExpireMs
                          : ((service.configStore && service.configStore.notificationTimeoutMs)
                             ? service.configStore.notificationTimeoutMs
                             : service.defaultTimeoutMs);
        const urgencyVal = o.critical
                           ? NotificationUrgency.Critical
                           : ((o.urgency !== undefined) ? o.urgency : NotificationUrgency.Normal);
        const record = {
            id: nid,
            notifId: nid,
            notification: null,
            appName: String(o.appName || "Sidr"),
            appIcon: String(o.appIcon || "sidr"),
            desktopEntry: String(o.desktopEntry || ""),
            image: String(o.image || ""),
            summary: String(o.summary || ""),
            body: String(o.body || ""),
            urgency: urgencyVal,
            actions: Array.isArray(o.actions) ? o.actions : [],
            time: nowMs,
            timestamp: Qt.formatTime(new Date(nowMs), "HH:mm"),
            unread: true,
            rawExpireTimeout: rawExpireMs,
            timeoutMs: timeoutMs,
            isCached: false
        };
        service._enqueueRecord(record, { urgency: urgencyVal, hints: null });
        return nid;
    }

    NotificationServer {
        id: server
        keepOnReload: true
        actionsSupported: true
        bodySupported: true
        bodyMarkupSupported: false
        bodyHyperlinksSupported: false
        imageSupported: true
        inlineReplySupported: false

        onNotification: function(notif) {
            notif.tracked = true;

            const rawExpireMs = (notif.expireTimeout > 0)
                                ? Math.round(notif.expireTimeout * 1000)
                                : 0;
            const timeoutMs = rawExpireMs > 0
                              ? rawExpireMs
                              : ((service.configStore && service.configStore.notificationTimeoutMs)
                                 ? service.configStore.notificationTimeoutMs
                                 : service.defaultTimeoutMs);

            const nowMs = Date.now();
            const record = {
                id: notif.id,
                notifId: notif.id,
                notification: notif,
                appName: notif.appName || "Notification",
                appIcon: notif.appIcon || "",
                desktopEntry: notif.desktopEntry || "",
                image: notif.image || "",
                summary: notif.summary || "",
                body: notif.body || "",
                urgency: notif.urgency,
                actions: service._snapshotActions(notif.actions),
                time: nowMs,
                timestamp: Qt.formatTime(new Date(nowMs), "HH:mm"),
                unread: true,
                rawExpireTimeout: rawExpireMs,
                timeoutMs: timeoutMs,
                isCached: false
            };

            service._enqueueRecord(record, notif);

            notif.closed.connect(function(reason) {
                service.dismissPopup(notif.id);
                if (reason === NotificationCloseReason.Dismissed) {
                    service.historyItems = service.historyItems.filter(function(item) {
                        return item.notifId !== notif.id;
                    });
                } else {
                    // Mark actions stale after close and drop dead QObject references
                    service.historyItems = service.historyItems.map(function(item) {
                        if (item.notifId === notif.id) {
                            return Object.assign({}, item, { isCached: true, notification: null, actions: [] });
                        }
                        return item;
                    });
                }
            });
        }
    }
}
