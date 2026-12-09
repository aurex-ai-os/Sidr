pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: service
    visible: false

    property bool available: false
    property string backendMode: "none" // "backlight" | "hyprsunset" | "none"
    property string deviceName: ""
    property int brightnessPercent: 100
    property bool nightLightUseHyprsunset: false
    property bool nightLightEnabled: false
    property bool probeDone: false
    property int _pendingTarget: -1
    property bool _userModified: false

    readonly property int minPercent: service.backendMode === "backlight" ? 5 : 15
    readonly property string backendLabel: service.backendMode === "backlight"
                                         ? "Backlight"
                                         : (service.backendMode === "hyprsunset" ? "Display" : "Unavailable")

    function clampBrightness(pct) {
        return Math.max(service.minPercent, Math.min(100, Math.round(Number(pct) || 100)));
    }

    function refresh() {
        if (!probeProc.running) {
            probeProc.running = true;
        }
    }

    function setBrightness(pct) {
        if (!service.available) return;
        const clamped = service.clampBrightness(pct);
        service._userModified = true;
        service.brightnessPercent = clamped;
        service._pendingTarget = clamped;
        applyDebounce.restart();
    }

    function stepBrightness(delta) {
        service.setBrightness(service.brightnessPercent + delta);
    }

    function toggleComfortDim() {
        if (service.brightnessPercent > 65) {
            service.setBrightness(50);
        } else {
            service.setBrightness(100);
        }
    }

    function applyNightLight(enabled) {
        service.nightLightEnabled = !!enabled;
        if (!service.probeDone) return;
        service._syncHyprsunsetOrShader();
    }

    function _syncHyprsunsetOrShader() {
        const nl = service.nightLightEnabled;
        const pct = service.brightnessPercent;

        if (service.nightLightUseHyprsunset) {
            const needRunning = nl || (service.backendMode === "hyprsunset" && pct < 100);
            if (needRunning) {
                const tempArg = nl ? "-t 4200" : "-i";
                const tempIpc = nl ? "temperature 4200" : "identity";
                const gammaArg = service.backendMode === "hyprsunset" ? (" -g " + pct) : "";
                const gammaIpc = service.backendMode === "hyprsunset" ? ("; hyprctl hyprsunset gamma " + pct + " >/dev/null 2>&1 || true") : "";
                applyProc.command = [
                    "sh", "-c",
                    "if pgrep -x hyprsunset >/dev/null 2>&1; then "
                    + "hyprctl hyprsunset " + tempIpc + " >/dev/null 2>&1 || true" + gammaIpc + "; "
                    + "else setsid -f hyprsunset " + tempArg + gammaArg + " >/dev/null 2>&1; fi"
                ];
            } else {
                applyProc.command = [
                    "sh", "-c",
                    "if pgrep -x hyprsunset >/dev/null 2>&1; then "
                    + "hyprctl hyprsunset gamma 100 >/dev/null 2>&1 || true; "
                    + "hyprctl hyprsunset identity >/dev/null 2>&1 || true; "
                    + "pkill -x hyprsunset >/dev/null 2>&1 || true; "
                    + "fi"
                ];
            }
            applyProc.running = false;
            applyProc.running = true;
        } else {
            const home = Quickshell.env("HOME") || "/home/hell";
            const shaderVal = nl ? (home + "/.config/hypr/shaders/nightlight.glsl") : "[[EMPTY]]";
            applyProc.command = [
                "hyprctl",
                "eval",
                "hl.config({ decoration = { screen_shader = \"" + shaderVal + "\" } })"
            ];
            applyProc.running = false;
            applyProc.running = true;
        }
    }

    function _commitBrightness(pct) {
        if (service.backendMode === "backlight") {
            brightnessWriteProc.command = ["brightnessctl", "-c", "backlight", "set", pct + "%"];
            brightnessWriteProc.running = false;
            brightnessWriteProc.running = true;
        } else if (service.backendMode === "hyprsunset") {
            service._syncHyprsunsetOrShader();
        }
    }

    Component.onCompleted: service.refresh()

    Timer {
        id: applyDebounce
        interval: 45
        repeat: false
        onTriggered: {
            if (service._pendingTarget >= 0) {
                const target = service._pendingTarget;
                service._pendingTarget = -1;
                service._commitBrightness(target);
            }
        }
    }

    Process {
        id: probeProc
        command: [
            "sh", "-c",
            "bl=$(ls -A /sys/class/backlight 2>/dev/null | head -n1 || true); "
            + "hs=$(command -v hyprsunset >/dev/null 2>&1 && echo 1 || echo 0); "
            + "if [ -n \"$bl\" ] && command -v brightnessctl >/dev/null 2>&1; then "
            + "  line=$(brightnessctl -c backlight -m 2>/dev/null | head -n1 || true); "
            + "  echo \"BACKLIGHT|$hs|$line\"; "
            + "elif [ \"$hs\" = \"1\" ]; then "
            + "  if pgrep -x hyprsunset >/dev/null 2>&1; then "
            + "    g=$(hyprctl hyprsunset gamma 2>/dev/null | tr -dc '0-9.' || true); "
            + "  else "
            + "    g=100; "
            + "  fi; "
            + "  echo \"HYPRSUNSET|$hs|$g\"; "
            + "else "
            + "  echo \"NONE|$hs|\"; "
            + "fi"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                const parts = raw.split("|");
                const mode = parts.length >= 1 ? parts[0] : "NONE";
                const hs = parts.length >= 2 && parts[1] === "1";
                const payload = parts.length >= 3 ? parts.slice(2).join("|").trim() : "";

                service.nightLightUseHyprsunset = hs;

                if (mode === "BACKLIGHT") {
                    service.backendMode = "backlight";
                    service.available = true;
                    const fields = payload.split(",");
                    service.deviceName = fields.length >= 1 && fields[0] !== "" ? fields[0] : "Backlight";
                    if (fields.length >= 4 && !service._userModified) {
                        const pctNum = parseInt(fields[3].replace("%", ""), 10);
                        if (!isNaN(pctNum)) {
                            service.brightnessPercent = service.clampBrightness(pctNum);
                        }
                    }
                } else if (mode === "HYPRSUNSET") {
                    service.backendMode = "hyprsunset";
                    service.available = true;
                    service.deviceName = "Display Gamma";
                    if (!service._userModified && payload !== "") {
                        const gNum = Math.round(parseFloat(payload));
                        if (!isNaN(gNum) && gNum > 0) {
                            service.brightnessPercent = service.clampBrightness(gNum);
                        }
                    }
                } else {
                    service.backendMode = "none";
                    service.available = false;
                    service.deviceName = "";
                }

                const wasProbed = service.probeDone;
                service.probeDone = true;
                if (!wasProbed && service.nightLightEnabled) {
                    service._syncHyprsunsetOrShader();
                }
            }
        }
    }

    Process {
        id: brightnessWriteProc
        command: ["true"]
        running: false
    }

    Process {
        id: applyProc
        command: ["true"]
        running: false
    }
}
