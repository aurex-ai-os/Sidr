pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Item {
    id: service
    visible: false

    // System battery device (laptop battery or UPS when present)
    readonly property var primaryBattery: {
        const disp = UPower.displayDevice;
        if (disp && disp.isPresent && (disp.isLaptopBattery
                                       || disp.type === UPowerDeviceType.Battery
                                       || disp.type === UPowerDeviceType.Ups)) {
            return disp;
        }
        const list = UPower.devices ? UPower.devices.values : [];
        for (let i = 0; i < list.length; i++) {
            const d = list[i];
            if (d && d.isPresent && (d.isLaptopBattery
                                     || d.type === UPowerDeviceType.Battery
                                     || d.type === UPowerDeviceType.Ups)) {
                return d;
            }
        }
        return null;
    }

    readonly property bool hasBattery: service.primaryBattery !== null && !!service.primaryBattery.isPresent
    readonly property int batteryPercent: {
        if (!service.hasBattery) return 100;
        const raw = Number(service.primaryBattery.percentage || 0);
        const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
        return Math.max(0, Math.min(100, pct));
    }
    readonly property int batteryState: service.hasBattery ? service.primaryBattery.state : UPowerDeviceState.Unknown
    readonly property bool charging: service.hasBattery
                                     && (service.batteryState === UPowerDeviceState.Charging
                                         || service.batteryState === UPowerDeviceState.PendingCharge)
    readonly property bool fullyCharged: service.hasBattery
                                         && (service.batteryState === UPowerDeviceState.FullyCharged
                                             || (service.charging && service.batteryPercent >= 99))
    readonly property bool discharging: service.hasBattery
                                        && (service.batteryState === UPowerDeviceState.Discharging
                                            || service.batteryState === UPowerDeviceState.PendingDischarge)
    readonly property bool onBattery: !!UPower.onBattery || service.discharging
    readonly property bool lowBattery: service.hasBattery && !service.charging && service.batteryPercent <= 20
    readonly property bool criticalBattery: service.hasBattery && !service.charging && service.batteryPercent <= 12

    readonly property string batteryStatusText: {
        if (!service.hasBattery) return "AC Mains";
        if (service.fullyCharged) return "Fully Charged";
        if (service.charging) return "Charging";
        if (service.discharging) return "On Battery";
        return "Plugged In";
    }

    function formatDurationSecs(secs) {
        const s = Math.floor(Number(secs) || 0);
        if (s <= 0) return "";
        const h = Math.floor(s / 3600);
        const m = Math.floor((s % 3600) / 60);
        if (h > 0) return h + "h " + m + "m";
        return Math.max(1, m) + "m";
    }

    readonly property string timeRemainingText: {
        if (!service.hasBattery) return "Desktop AC Power";
        if (service.fullyCharged) return "100% · Plugged In";
        if (service.charging) {
            const d = service.formatDurationSecs(service.primaryBattery.timeToFull);
            return d !== "" ? (d + " to full") : "Charging";
        }
        if (service.discharging) {
            const d = service.formatDurationSecs(service.primaryBattery.timeToEmpty);
            return d !== "" ? (d + " remaining") : "Discharging";
        }
        return "Plugged In";
    }

    readonly property string powerRateText: {
        if (!service.hasBattery) return "";
        const rate = Math.abs(Number(service.primaryBattery.changeRate || 0));
        if (rate <= 0.1) return "";
        return rate.toFixed(1) + " W";
    }

    readonly property int healthPercent: {
        if (!service.hasBattery || !service.primaryBattery.healthSupported) return -1;
        const raw = Number(service.primaryBattery.healthPercentage || 0);
        const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
        return Math.max(0, Math.min(100, pct));
    }

    // Peripheral / secondary batteries exposed via UPower (mouse, keyboard, controller, etc.)
    readonly property var peripheralBatteries: {
        const list = UPower.devices ? UPower.devices.values : [];
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const d = list[i];
            if (!d || !d.isPresent || d === service.primaryBattery) continue;
            if (d.type === UPowerDeviceType.LinePower || d.type === UPowerDeviceType.Unknown) continue;
            const raw = Number(d.percentage || 0);
            const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
            if (pct <= 0 && d.energyCapacity <= 0) continue;
            out.push({
                name: (d.model && d.model !== "") ? d.model : UPowerDeviceType.toString(d.type),
                percentage: Math.max(0, Math.min(100, pct)),
                charging: d.state === UPowerDeviceState.Charging
            });
        }
        return out;
    }

    // Power Mode (power-profiles-daemon via powerprofilesctl + Quickshell PowerProfiles)
    property bool powerProfilesAvailable: false
    property var availableProfiles: ["power-saver", "balanced"]
    property string powerProfile: "balanced"
    property bool profileBusy: false

    readonly property string powerProfileLabel: {
        if (service.powerProfile === "power-saver") return "Power Saver";
        if (service.powerProfile === "performance") return "Performance";
        return "Balanced";
    }

    readonly property string powerProfileShortLabel: {
        if (service.powerProfile === "power-saver") return "Saver";
        if (service.powerProfile === "performance") return "Perf";
        return "Bal";
    }

    readonly property string powerProfileIcon: {
        if (service.powerProfile === "power-saver") return "power-saver";
        if (service.powerProfile === "performance") return "power-performance";
        return "power-balanced";
    }

    function refresh() {
        if (!profilePollProc.running) {
            profilePollProc.running = true;
        }
    }

    function setPowerProfile(profileId) {
        const target = String(profileId || "").trim();
        if (target === "" || service.availableProfiles.indexOf(target) < 0) return;
        service.powerProfile = target;
        service.profileBusy = true;
        if (target === "power-saver") PowerProfiles.profile = PowerProfile.PowerSaver;
        else if (target === "balanced") PowerProfiles.profile = PowerProfile.Balanced;
        else if (target === "performance") PowerProfiles.profile = PowerProfile.Performance;

        profileSetProc.command = ["powerprofilesctl", "set", target];
        profileSetProc.running = false;
        profileSetProc.running = true;
    }

    function cyclePowerProfile() {
        const list = service.availableProfiles;
        if (!list || list.length === 0) return;
        const idx = list.indexOf(service.powerProfile);
        const nextIdx = (idx + 1) % list.length;
        service.setPowerProfile(list[nextIdx]);
    }

    Connections {
        target: PowerProfiles
        function onProfileChanged() {
            if (PowerProfiles.profile === PowerProfile.PowerSaver) service.powerProfile = "power-saver";
            else if (PowerProfiles.profile === PowerProfile.Performance) service.powerProfile = "performance";
            else service.powerProfile = "balanced";
        }
    }

    Component.onCompleted: service.refresh()

    Process {
        id: profilePollProc
        command: ["sh", "-c", "command -v powerprofilesctl >/dev/null 2>&1 && powerprofilesctl list || true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const lines = (text || "").split("\n");
                const found = [];
                let active = "";
                for (let i = 0; i < lines.length; i++) {
                    const m = lines[i].match(/^\s*(\*)?\s*(power-saver|balanced|performance)\s*:\s*$/);
                    if (m) {
                        const name = m[2];
                        if (found.indexOf(name) < 0) found.push(name);
                        if (m[1] === "*") active = name;
                    }
                }
                if (found.length > 0) {
                    const order = ["power-saver", "balanced", "performance"];
                    found.sort(function(a, b) { return order.indexOf(a) - order.indexOf(b); });
                    service.availableProfiles = found;
                    service.powerProfilesAvailable = true;
                    if (active !== "") service.powerProfile = active;
                } else {
                    service.powerProfilesAvailable = true;
                    if (PowerProfiles.profile === PowerProfile.PowerSaver) service.powerProfile = "power-saver";
                    else if (PowerProfiles.profile === PowerProfile.Performance) service.powerProfile = "performance";
                    else service.powerProfile = "balanced";
                }
            }
        }
    }

    Process {
        id: profileSetProc
        command: ["true"]
        running: false
        onExited: {
            service.profileBusy = false;
            service.refresh();
        }
    }
}
