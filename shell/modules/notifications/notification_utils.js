.pragma library
.import Quickshell as QS

function getFriendlyNotifTimeString(timestampMs, _tick) {
    if (!timestampMs) return "";
    const messageTime = new Date(timestampMs);
    const now = new Date();
    const diffMs = now.getTime() - messageTime.getTime();

    if (diffMs < 60000)
        return "Now";

    if (messageTime.toDateString() === now.toDateString()) {
        const diffMinutes = Math.floor(diffMs / 60000);
        const diffHours = Math.floor(diffMs / 3600000);
        if (diffHours > 0)
            return diffHours + "h";
        return diffMinutes + "m";
    }

    const diffDays = Math.floor(diffMs / 86400000);
    if (diffDays > 0)
        return diffDays + "d";

    if (messageTime.toDateString() === new Date(now.getTime() - 86400000).toDateString())
        return "Yesterday";

    return Qt.formatDateTime(messageTime, "MMMM dd");
}

function processNotificationBody(body, appName) {
    if (!body)
        return "";

    let processedBody = String(body).trim();
    
    // If body is empty or whitespace-only after trimming, return empty string
    if (processedBody.length === 0)
        return "";

    // Strip leading hyperlink header added by Chromium-based browsers
    if (appName) {
        const lowerApp = String(appName).toLowerCase();
        const chromiumBrowsers = ["brave", "chrome", "chromium", "vivaldi", "opera", "microsoft edge"];
        if (chromiumBrowsers.some(name => lowerApp.includes(name))) {
            const lines = processedBody.split("\n\n");
            if (lines.length > 1 && lines[0].startsWith("<a")) {
                processedBody = lines.slice(1).join("\n\n");
            }
        }
    }

    return processedBody;
}

function resolveIconSource(icon) {
    if (!icon) return "";
    const s = String(icon);
    if (s.startsWith("/")) return "file://" + s;
    if (s.startsWith("file://") || s.startsWith("image://") || s.startsWith("data:")) return s;
    const resolved = QS.Quickshell.iconPath(s, "");
    return resolved || "";
}
