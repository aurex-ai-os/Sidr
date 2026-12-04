pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: service
    visible: false

    property bool adapterAvailable: false
    property bool enabled: false
    property bool discovering: false
    property bool busy: false
    property string busyAddress: ""
    property var devices: []

    readonly property var pairedDevices: (service.devices || []).filter(function(d) { return !!d.paired; })
    readonly property var connectedDevices: service.pairedDevices.filter(function(d) { return !!d.connected; })
    readonly property var discoveredDevices: (service.devices || []).filter(function(d) { return !d.paired; })
    readonly property var withBattery: service.connectedDevices
        .filter(function(d) { return d.battery >= 0; })
        .slice()
        .sort(function(a, b) { return a.battery - b.battery; })
    readonly property var lowestBatteryDevice: service.withBattery.length > 0 ? service.withBattery[0] : null

    function refresh() {
        if (!pollProc.running) pollProc.running = true;
    }

    function togglePower() {
        if (!service.adapterAvailable || actionProc.running) return;
        const targetOn = !service.enabled;
        service.busy = true;
        actionProc.command = targetOn
            ? ["sh", "-c", "rfkill unblock bluetooth 2>/dev/null || true; bluetoothctl power on >/dev/null 2>&1 || true"]
            : ["sh", "-c", "bluetoothctl power off >/dev/null 2>&1 || true"];
        actionProc.running = true;
    }

    function setDiscovering(on) {
        if (!service.adapterAvailable || !service.enabled) {
            service.discovering = false;
            scanProc.running = false;
            return;
        }
        if (on) {
            service.discovering = true;
            if (!scanProc.running) scanProc.running = true;
            scanRefreshTimer.restart();
        } else {
            service.discovering = false;
            scanRefreshTimer.stop();
            scanProc.running = false;
        }
    }

    function toggleScan() {
        service.setDiscovering(!service.discovering);
    }

    function connectDevice(mac) {
        if (!mac || actionProc.running) return;
        service.busy = true;
        service.busyAddress = mac;
        actionProc.command = ["bluetoothctl", "connect", mac];
        actionProc.running = true;
    }

    function disconnectDevice(mac) {
        if (!mac || actionProc.running) return;
        service.busy = true;
        service.busyAddress = mac;
        actionProc.command = ["bluetoothctl", "disconnect", mac];
        actionProc.running = true;
    }

    function forgetDevice(mac) {
        if (!mac || actionProc.running) return;
        service.busy = true;
        service.busyAddress = mac;
        actionProc.command = ["bluetoothctl", "remove", mac];
        actionProc.running = true;
    }

    function openExternalManager() {
        Quickshell.execDetached([
            "sh",
            "-c",
            "command -v blueman-manager >/dev/null 2>&1 && blueman-manager || kcmshell6 kcm_bluetooth >/dev/null 2>&1 || true"
        ]);
    }

    function _parsePollOutput(text) {
        const lines = (text || "").split("\n");
        let hasAdapter = false;
        let powered = false;
        const parsed = [];
        let current = null;

        for (let i = 0; i < lines.length; i++) {
            const raw = lines[i];
            const line = raw.trim();
            if (line.startsWith("===ADAPTER:")) {
                hasAdapter = line.endsWith("1");
            } else if (line.startsWith("===POWERED:")) {
                powered = line.endsWith("yes");
            } else if (line.startsWith("===DEV ")) {
                if (current) parsed.push(current);
                const mac = line.slice(7).trim();
                current = {
                    address: mac,
                    name: mac,
                    icon: "",
                    paired: false,
                    connected: false,
                    trusted: false,
                    battery: -1
                };
            } else if (current) {
                if (line.startsWith("Name:")) {
                    current.name = line.slice(5).trim() || current.address;
                } else if (line.startsWith("Alias:") && current.name === current.address) {
                    current.name = line.slice(6).trim() || current.address;
                } else if (line.startsWith("Icon:")) {
                    current.icon = line.slice(5).trim();
                } else if (line.startsWith("Paired:")) {
                    current.paired = line.slice(7).trim() === "yes";
                } else if (line.startsWith("Connected:")) {
                    current.connected = line.slice(10).trim() === "yes";
                } else if (line.startsWith("Trusted:")) {
                    current.trusted = line.slice(8).trim() === "yes";
                } else if (line.startsWith("Battery Percentage:")) {
                    const m = line.match(/\((\d+)\)/);
                    if (m) {
                        current.battery = Math.max(0, Math.min(100, parseInt(m[1], 10)));
                    }
                }
            }
        }
        if (current) parsed.push(current);

        // Sort: connected first, then paired, then alphabetical
        parsed.sort(function(a, b) {
            if (a.connected !== b.connected) return a.connected ? -1 : 1;
            if (a.paired !== b.paired) return a.paired ? -1 : 1;
            return a.name.localeCompare(b.name);
        });

        service.adapterAvailable = hasAdapter;
        service.enabled = powered;
        service.devices = parsed;
        if (!powered && service.discovering) {
            service.setDiscovering(false);
        }
    }

    Process {
        id: pollProc
        command: [
            "sh",
            "-c",
            "if [ -n \"$(ls -A /sys/class/bluetooth 2>/dev/null)\" ]; then echo '===ADAPTER:1'; "
            + "bluetoothctl show 2>/dev/null | awk '/Powered:/{print \"===POWERED:\"$2; exit}'; "
            + "bluetoothctl devices 2>/dev/null | sed -n 's/.*Device \\([0-9A-Fa-f:]\\{17\\}\\).*/\\1/p' | while read -r mac; do "
            + "echo \"===DEV $mac\"; bluetoothctl info \"$mac\" 2>/dev/null; done; "
            + "else echo '===ADAPTER:0'; echo '===POWERED:no'; fi"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: service._parsePollOutput(text || "")
        }
    }

    Process {
        id: actionProc
        command: ["true"]
        running: false
        onExited: {
            service.busy = false;
            service.busyAddress = "";
            service.refresh();
        }
    }

    Process {
        id: scanProc
        command: ["bluetoothctl", "--timeout", "15", "scan", "on"]
        running: false
        onExited: {
            service.discovering = false;
            scanRefreshTimer.stop();
            service.refresh();
        }
    }

    Timer {
        id: scanRefreshTimer
        interval: 2000
        repeat: true
        running: false
        onTriggered: service.refresh()
    }

    Timer {
        id: pollTimer
        interval: 20000
        repeat: true
        running: service.adapterAvailable && service.enabled
        onTriggered: service.refresh()
    }

    Component.onCompleted: {
        Qt.callLater(service.refresh);
    }
}
