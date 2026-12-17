pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

// Async Trash watcher & helper for MondRecycleBin desktop and lockscreen widgets.
Item {
    id: svc
    visible: false

    property bool active: true
    property int pollIntervalMs: 15000

    property int fileCount: 0
    property real totalBytes: 0
    property bool busy: false

    readonly property string dataHome: Quickshell.env("XDG_DATA_HOME")
                                       || ((Quickshell.env("HOME") || "/home/hell") + "/.local/share")
    readonly property string trashFilesDir: svc.dataHome + "/Trash/files"

    readonly property string formattedCount: {
        const c = Math.max(0, svc.fileCount);
        if (c >= 1000000) return (c / 1000000.0).toFixed(1).replace(/\.0$/, "") + "M";
        if (c >= 1000) return (c / 1000.0).toFixed(1).replace(/\.0$/, "") + "K";
        return String(c);
    }

    readonly property string formattedSize: {
        const b = Math.max(0, svc.totalBytes);
        if (b <= 0) return "0 B";
        const kb = 1024.0;
        const mb = kb * 1024.0;
        const gb = mb * 1024.0;
        const tb = gb * 1024.0;
        function fmt(v, unit) {
            const s = v >= 10.0 ? String(Math.round(v)) : v.toFixed(1).replace(/\.0$/, "");
            return s + " " + unit;
        }
        if (b >= tb) return fmt(b / tb, "TB");
        if (b >= gb) return fmt(b / gb, "GB");
        if (b >= mb) return fmt(b / mb, "MB");
        if (b >= kb) return fmt(b / kb, "KB");
        return Math.round(b) + " B";
    }

    function refresh() {
        if (scanProc.running) return;
        scanProc.running = true;
    }

    function openTrash() {
        Quickshell.execDetached(["gio", "open", "trash:///"]);
    }

    function emptyTrash() {
        if (emptyProc.running) return;
        svc.busy = true;
        emptyProc.running = true;
    }

    Component.onCompleted: {
        if (svc.active) svc.refresh();
    }

    onActiveChanged: {
        if (svc.active) svc.refresh();
    }

    Timer {
        interval: Math.max(3000, svc.pollIntervalMs)
        running: svc.active
        repeat: true
        onTriggered: svc.refresh()
    }

    Process {
        id: scanProc
        command: [
            "python3", "-c",
            "import json, os, sys\n"
            + "root = sys.argv[1]\n"
            + "count = 0\n"
            + "total = 0\n"
            + "def walk_bytes(p):\n"
            + "    b = 0\n"
            + "    try:\n"
            + "        with os.scandir(p) as it:\n"
            + "            for e in it:\n"
            + "                try:\n"
            + "                    if e.is_symlink() or e.is_file(follow_symlinks=False):\n"
            + "                        b += e.stat(follow_symlinks=False).st_size\n"
            + "                    elif e.is_dir(follow_symlinks=False):\n"
            + "                        b += walk_bytes(e.path)\n"
            + "                except OSError:\n"
            + "                    pass\n"
            + "    except OSError:\n"
            + "        pass\n"
            + "    return b\n"
            + "if os.path.isdir(root):\n"
            + "    try:\n"
            + "        with os.scandir(root) as it:\n"
            + "            for entry in it:\n"
            + "                count += 1\n"
            + "                try:\n"
            + "                    if entry.is_symlink() or entry.is_file(follow_symlinks=False):\n"
            + "                        total += entry.stat(follow_symlinks=False).st_size\n"
            + "                    elif entry.is_dir(follow_symlinks=False):\n"
            + "                        total += walk_bytes(entry.path)\n"
            + "                except OSError:\n"
            + "                    pass\n"
            + "    except OSError:\n"
            + "        pass\n"
            + "print(json.dumps({'count': count, 'bytes': total}))",
            svc.trashFilesDir
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw === "") return;
                try {
                    const obj = JSON.parse(raw);
                    svc.fileCount = Math.max(0, Math.round(Number(obj.count || 0)));
                    svc.totalBytes = Math.max(0, Number(obj.bytes || 0));
                } catch (e) {
                    // Ignore malformed output
                }
            }
        }
    }

    Process {
        id: emptyProc
        command: ["gio", "trash", "--empty"]
        running: false
        onExited: {
            svc.busy = false;
            svc.refresh();
        }
    }
}
