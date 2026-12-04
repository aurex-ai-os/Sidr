pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: service
    visible: false

    readonly property string backendPath: (Quickshell.env("HOME") || "/home/hell")
                                          + "/projects/ai-native-shell/scripts/parcel_backend.py"

    property bool ready: false
    property bool scanning: false
    property bool searching: false
    property string helper: ""
    property var helpers: []
    property var installed: []
    property var updates: ({})
    property var results: []
    property var details: ({})
    property string detailsError: ""
    property string query: ""

    property int job: 0
    readonly property bool busy: service.job !== 0
    property string phase: ""
    property string phaseDetail: ""
    property real progress: -1
    property bool cancellable: false
    property string logs: ""
    property string outcome: ""
    property bool failed: false
    property var challenge: null
    property var prompt: null

    property int _nextId: 1
    property int _scanId: 0
    property int _searchId: 0
    property int _detailsId: 0
    property var _pendingRequests: []

    readonly property int updateCount: Object.keys(service.updates || {}).length
    readonly property var updateRows: {
        const up = service.updates || {};
        const out = [];
        for (let i = 0; i < (service.installed || []).length; i++) {
            const row = service.installed[i];
            if (row && up[row.name]) {
                out.push(Object.assign({}, row, { newVersion: up[row.name] }));
            }
        }
        return out;
    }

    function _dispatch(obj) {
        const line = JSON.stringify(obj);
        if (service.ready && bridge.running) {
            bridge.write(line + "\n");
        } else {
            const q = service._pendingRequests.slice();
            q.push(line);
            service._pendingRequests = q;
            if (!bridge.running) bridge.running = true;
        }
    }

    function scan() {
        const id = service._nextId++;
        service._scanId = id;
        service.scanning = true;
        service._dispatch({ id: id, command: "scan", helper: "auto" });
    }

    function search(q) {
        const text = String(q || "").trim();
        service.query = text;
        if (text === "") {
            service.searching = false;
            service.results = service.installed;
            return;
        }
        const id = service._nextId++;
        service._searchId = id;
        service.searching = true;
        service._dispatch({ id: id, command: "search", query: text, helper: "auto" });
    }

    function fetchDetails(name, repo) {
        if (!name) return;
        const id = service._nextId++;
        service._detailsId = id;
        service._dispatch({ id: id, command: "details", name: name, repo: repo || "", helper: "auto" });
    }

    function installPackage(pkg) {
        if (!pkg || service.busy) return;
        const id = service._nextId++;
        service._dispatch({
            id: id,
            command: "transaction",
            operation: "install",
            name: pkg.name,
            repo: pkg.repo || "",
            helper: "auto",
            confirmed: true
        });
    }

    function removePackage(pkg) {
        if (!pkg || service.busy) return;
        const id = service._nextId++;
        service._dispatch({
            id: id,
            command: "transaction",
            operation: "remove",
            name: pkg.name,
            helper: "auto",
            confirmed: true
        });
    }

    function upgradeSystem() {
        if (service.busy) return;
        const id = service._nextId++;
        service._dispatch({
            id: id,
            command: "transaction",
            operation: "upgrade",
            helper: "auto",
            confirmed: true
        });
    }

    function answerChallenge(value) {
        if (!service.challenge) return;
        service._dispatch({
            id: service._nextId++,
            command: "answer",
            challengeId: service.challenge.id,
            value: value
        });
        service.challenge = null;
    }

    function sendPromptInput(value) {
        if (!service.prompt) return;
        service._dispatch({
            id: service._nextId++,
            command: "input",
            job: service.job,
            value: String(value || "")
        });
        service.prompt = null;
    }

    function cancelTransaction() {
        if (!service.busy || !service.cancellable) return;
        service._dispatch({
            id: service._nextId++,
            command: "cancel",
            job: service.job,
            confirmed: true
        });
    }

    function _handleEvent(msg) {
        if (!msg || !msg.event) return;
        const ev = msg.event;
        if (ev === "ready") {
            service.ready = true;
            const pending = service._pendingRequests;
            service._pendingRequests = [];
            for (let i = 0; i < pending.length; i++) {
                bridge.write(pending[i] + "\n");
            }
            service.scan();
        } else if (ev === "scan") {
            if (msg.id === service._scanId) {
                service.scanning = false;
                service.helper = msg.helper || "";
                service.helpers = msg.helpers || [];
                service.installed = msg.rows || [];
                if (service.query === "") service.results = service.installed;
            }
        } else if (ev === "updates") {
            service.updates = msg.updates || {};
        } else if (ev === "search") {
            if (msg.id === service._searchId) {
                service.results = msg.rows || [];
                if (msg.done) service.searching = false;
            }
        } else if (ev === "details") {
            if (msg.id === service._detailsId) {
                service.details = msg.details || {};
                service.detailsError = msg.error || "";
            }
        } else if (ev === "started") {
            service.job = msg.job || 1;
            service.logs = "";
            service.outcome = "";
            service.failed = false;
            service.phase = "Starting…";
            service.phaseDetail = "";
            service.progress = -1;
            service.cancellable = false;
        } else if (ev === "phase") {
            service.phase = msg.label || "";
            service.phaseDetail = msg.detail || "";
            service.progress = (msg.progress !== null && msg.progress !== undefined) ? Number(msg.progress) : -1;
            service.cancellable = !!msg.cancellable;
        } else if (ev === "log") {
            const chunk = String(msg.text || "");
            const next = service.logs + chunk;
            service.logs = next.length > 8000 ? next.slice(next.length - 8000) : next;
        } else if (ev === "challenge") {
            service.challenge = msg;
        } else if (ev === "challenge_clear") {
            if (service.challenge && service.challenge.id === msg.id) service.challenge = null;
        } else if (ev === "prompt") {
            service.prompt = msg;
        } else if (ev === "prompt_clear") {
            service.prompt = null;
        } else if (ev === "finished") {
            service.job = 0;
            service.challenge = null;
            service.prompt = null;
            service.cancellable = false;
            service.failed = !msg.ok;
            service.outcome = msg.message || (msg.ok ? "Completed" : "Failed");
            service.scan();
        } else if (ev === "error") {
            if (msg.command === "scan") service.scanning = false;
            if (msg.command === "search") service.searching = false;
            if (msg.command === "transaction") {
                service.job = 0;
                service.failed = true;
                service.outcome = msg.message || "Transaction error";
            }
        }
    }

    Process {
        id: bridge
        command: ["python3", service.backendPath]
        running: true
        stdinEnabled: true

        onExited: {
            service.ready = false;
            service.scanning = false;
            service.searching = false;
            service.job = 0;
        }

        stdout: SplitParser {
            onRead: function(line) {
                const s = (line || "").trim();
                if (!s) return;
                try {
                    service._handleEvent(JSON.parse(s));
                } catch (_e) {}
            }
        }
    }

    Timer {
        interval: 1800000
        repeat: true
        running: true
        onTriggered: service.scan()
    }
}
