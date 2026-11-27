import QtQuick
import Quickshell.Services.Notifications

Item {
    id: service
    visible: false

    property bool dndEnabled: false
    property int maxHistory: 50
    property int maxPopups: 4
    property int defaultTimeoutMs: 5500

    property var historyItems: []
    property var activePopups: []

    readonly property int unreadCount: {
        let count = 0;
        for (let i = 0; i < service.historyItems.length; i++) {
            if (service.historyItems[i].unread) count++;
        }
        return count;
    }

    function toggleDnd() {
        service.dndEnabled = !service.dndEnabled;
        if (service.dndEnabled) {
            service.activePopups = [];
        }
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
        service.activePopups = service.activePopups.filter(function(p) {
            return p.notifId !== notifId;
        });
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
    }

    function clearAll() {
        for (let i = 0; i < service.historyItems.length; i++) {
            const notif = service.historyItems[i].notification;
            if (notif) {
                notif.dismiss();
            }
        }
        service.activePopups = [];
        service.historyItems = [];
    }

    function invokeAction(notifId, action) {
        if (action) {
            action.invoke();
        }
        service.dismissPopup(notifId);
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

            const timeoutMs = (notif.expireTimeout > 0)
                              ? Math.round(notif.expireTimeout * 1000)
                              : service.defaultTimeoutMs;

            const record = {
                notifId: notif.id,
                notification: notif,
                appName: notif.appName || "Notification",
                appIcon: notif.appIcon || "",
                summary: notif.summary || "",
                body: notif.body || "",
                urgency: notif.urgency,
                actions: notif.actions || [],
                timestamp: Qt.formatTime(new Date(), "HH:mm"),
                unread: true,
                timeoutMs: timeoutMs
            };

            const nextHistory = [record].concat(
                service.historyItems.filter(function(item) { return item.notifId !== notif.id; })
            );
            if (nextHistory.length > service.maxHistory) {
                nextHistory.length = service.maxHistory;
            }
            service.historyItems = nextHistory;

            if (!service.dndEnabled) {
                const nextPopups = [record].concat(
                    service.activePopups.filter(function(p) { return p.notifId !== notif.id; })
                );
                if (nextPopups.length > service.maxPopups) {
                    nextPopups.length = service.maxPopups;
                }
                service.activePopups = nextPopups;
            }

            notif.closed.connect(function(reason) {
                service.dismissPopup(notif.id);
                if (reason === NotificationCloseReason.Dismissed) {
                    service.historyItems = service.historyItems.filter(function(item) {
                        return item.notifId !== notif.id;
                    });
                }
            });
        }
    }
}
