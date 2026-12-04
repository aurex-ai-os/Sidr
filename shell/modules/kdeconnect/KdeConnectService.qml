pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: service
    visible: false

    readonly property string helperPath: (Quickshell.env("HOME") || "/home/hell")
                                         + "/projects/ai-native-shell/scripts/kde_connect_helper.py"

    property bool installed: false
    property bool daemonRunning: false
    property var devices: []
    property string preferredDeviceId: ""
    property bool scanning: false
    property bool busy: false
    property string statusMessage: ""
    property bool statusIsError: false

    property int _nextReqId: 1
    property var _activeReq: null
    property var _queuedReq: null

    readonly property var pairedDevices: (service.devices || []).filter(function(d) { return !!d.paired; })
    readonly property var connectedDevices: service.pairedDevices.filter(function(d) { return !!d.reachable; })
    readonly property var selectedDevice: {
        if (service.preferredDeviceId !== "") {
            const pref = service.pairedDevices.find(function(d) { return d.id === service.preferredDeviceId; });
            if (pref) return pref;
        }
        if (service.connectedDevices.length > 0) return service.connectedDevices[0];
        return service.pairedDevices.length > 0 ? service.pairedDevices[0] : null;
    }

    function _send(command, data, timeoutMs) {
        if (service._activeReq) {
            if (command !== "scan") {
                service._queuedReq = { command: command, data: data || {}, timeout: timeoutMs || 12000 };
            }
            return false;
        }
        const req = Object.assign({}, data || {});
        req.id = service._nextReqId++;
        req.command = command;
        service._activeReq = req;
        service.scanning = (command === "scan");
        service.busy = (command !== "scan");
        if (command !== "scan") {
            service.statusMessage = "";
            service.statusIsError = false;
        }
        reqTimeout.interval = timeoutMs || 12000;
        reqTimeout.restart();
        if (bridge.running) {
            bridge.write(JSON.stringify(req) + "\n");
        } else {
            service._queuedReq = req;
            bridge.running = true;
        }
        return true;
    }

    function scan() {
        service._send("scan", {}, 8000);
    }

    function refreshDevices() {
        if (!service.daemonRunning) {
            service.startDaemon();
            return;
        }
        service._send("action", { kind: "refresh" }, 8000);
    }

    function startDaemon() {
        service._send("start_daemon", {}, 10000);
    }

    function openApp() {
        service._send("open", {}, 8000);
    }

    function ping(deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        if (!id) return;
        service._send("action", { kind: "ping", deviceId: id }, 8000);
    }

    function ring(deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        if (!id) return;
        service._send("action", { kind: "ring", deviceId: id }, 8000);
    }

    function browseFiles(deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        if (!id) return;
        service._send("action", { kind: "browse_files", deviceId: id }, 10000);
    }

    function shareText(text, deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        const trimmed = String(text || "").trim();
        if (!id || !trimmed) {
            service.statusMessage = "Clipboard is empty";
            service.statusIsError = true;
            return;
        }
        service._send("action", { kind: "share_text", deviceId: id, text: trimmed }, 10000);
    }

    function shareClipboard(deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        if (!id || clipProc.running) return;
        clipProc.targetDeviceId = id;
        clipProc.running = true;
    }

    function chooseAndShareFiles(deviceId) {
        const id = deviceId || (service.selectedDevice ? service.selectedDevice.id : "");
        if (!id) return;
        service.preferredDeviceId = id;
        service._send("choose_files", { title: "Send files to phone" }, 120000);
    }

    function _handleResponse(resp) {
        reqTimeout.stop();
        const cmd = service._activeReq ? service._activeReq.command : "";
        service._activeReq = null;
        service.scanning = false;
        service.busy = false;

        if (!resp || !resp.ok) {
            const code = resp && resp.code ? resp.code : "operation_failed";
            service.statusMessage = code.replace(/_/g, " ");
            service.statusIsError = true;
        } else {
            const d = resp.data || {};
            if (cmd === "scan") {
                service.installed = !!d.installed;
                service.daemonRunning = !!d.daemonRunning;
                service.devices = Array.isArray(d.devices) ? d.devices : [];
            } else if (cmd === "choose_files") {
                const paths = Array.isArray(d.paths) ? d.paths : [];
                if (paths.length > 0 && service.selectedDevice) {
                    service._send("action", {
                        kind: "share_files",
                        deviceId: service.selectedDevice.id,
                        paths: paths
                    }, 15000);
                }
            } else if (cmd === "start_daemon") {
                service.statusMessage = "KDE Connect daemon started";
                service.statusIsError = false;
                Qt.callLater(service.scan);
            } else if (cmd === "action") {
                service.statusMessage = "Sent";
                service.statusIsError = false;
                statusClearTimer.restart();
                Qt.callLater(service.scan);
            }
        }

        if (service._queuedReq) {
            const q = service._queuedReq;
            service._queuedReq = null;
            service._send(q.command, q.data, q.timeout);
        }
    }

    Timer {
        id: statusClearTimer
        interval: 2600
        repeat: false
        onTriggered: {
            if (!service.statusIsError) service.statusMessage = "";
        }
    }

    Timer {
        id: reqTimeout
        interval: 12000
        repeat: false
        onTriggered: {
            service._activeReq = null;
            service.scanning = false;
            service.busy = false;
            service.statusMessage = "Operation timed out";
            service.statusIsError = true;
            if (bridge.running) bridge.running = false;
        }
    }

    Timer {
        id: pollTimer
        interval: 20000
        repeat: true
        running: true
        onTriggered: service.scan()
    }

    Process {
        id: clipProc
        property string targetDeviceId: ""
        command: ["sh", "-c", "wl-paste --no-newline 2>/dev/null || xclip -o -selection clipboard 2>/dev/null || true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                service.shareText(text || "", clipProc.targetDeviceId);
            }
        }
    }

    Process {
        id: bridge
        command: ["python3", service.helperPath]
        running: true
        stdinEnabled: true

        onRunningChanged: {
            if (bridge.running && service._queuedReq) {
                const req = service._queuedReq;
                service._queuedReq = null;
                bridge.write(JSON.stringify(req) + "\n");
            }
        }

        stdout: SplitParser {
            onRead: function(line) {
                const s = (line || "").trim();
                if (!s) return;
                try {
                    const obj = JSON.parse(s);
                    service._handleResponse(obj);
                } catch (_e) {}
            }
        }
    }

    Component.onCompleted: {
        Qt.callLater(service.scan);
    }
}
