pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"

// Symmetrical Right-Side Dock AI Companion Pill + Multi-Session Bento Workspace.
PanelWindow {
    id: aiWin

    property var configStore: null
    property bool revealed: true
    property int iconPx: 32
    property real dockCardWidth: 260
    property bool expanded: false

    // Multi-session registry: { sessionId: { id, label, source, state, tool, summary, responseText, toolLog, pendingApproval, updatedAt } }
    property var sessions: ({
        "sidr": {
            id: "sidr",
            label: "Sidr AI",
            source: "Sidr AI",
            state: "idle",
            tool: "",
            summary: "",
            responseText: "",
            toolLog: [],
            pendingApproval: null,
            updatedAt: 0
        }
    })
    property string activeSessionId: "sidr"
    property int _rev: 0
    property string toastText: ""
    property string _pendingQuery: ""

    // Coucou-inspired pointer tracking, hover quick-action tooltip, and sleep inactivity state
    property real pointerLookX: 0.0
    property real pointerLookY: 0.0
    property bool buddyAsleep: false
    property string hoverTooltip: ""

    // Desktop context chips
    property bool ctxActiveWindow: true
    property bool ctxClipboard: false
    property bool ctxSystemStatus: false

    // Provider discovery & selection
    property var availableProviders: ["auto", "ollama", "gemini", "anthropic", "openai", "openrouter", "offline"]
    property string selectedProvider: aiWin.configStore ? aiWin.configStore.aiProvider : "auto"
    property string selectedModel: aiWin.configStore ? aiWin.configStore.aiModel : ""
    property var probedInfo: ({})

    readonly property bool dockEnabled: aiWin.configStore ? aiWin.configStore.dockEnabled : true
    readonly property bool aiPillEnabled: aiWin.configStore ? aiWin.configStore.aiDockPillEnabled : true
    readonly property bool enabled: aiWin.dockEnabled && aiWin.aiPillEnabled
    readonly property bool popupVisible: aiWin.expanded
    readonly property bool hovered: aiHover.hovered || aiEdgeHover.hovered || popupHover.hovered
    readonly property real islandWidth: aiCard.width

    readonly property int diskSize: Math.max(32, aiWin.iconPx + 8)
    readonly property int pillHeight: aiWin.iconPx + 24

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string sidrBin: aiWin.homeDir + "/projects/ai-native-shell/scripts/sidr"
    readonly property string scratchpadPath: aiWin.homeDir + "/.local/share/ai-native-shell/scratchpad.md"

    function _urgencyRank(sess) {
        if (!sess) return 99;
        if (sess.pendingApproval || sess.state === "approval") return 0;
        if (sess.state === "error") return 1;
        if (sess.state === "thinking" || sess.state === "tool") return 2;
        if (sess.state === "done") return 3;
        return sess.id === "sidr" ? 4 : 5;
    }

    readonly property var sessionList: {
        void(aiWin._rev);
        const list = [];
        const keys = Object.keys(aiWin.sessions || {});
        for (let i = 0; i < keys.length; i++) {
            list.push(aiWin.sessions[keys[i]]);
        }
        list.sort(function(a, b) {
            const ra = aiWin._urgencyRank(a);
            const rb = aiWin._urgencyRank(b);
            if (ra !== rb) return ra - rb;
            if (a.id === "sidr") return -1;
            if (b.id === "sidr") return 1;
            return (b.updatedAt || 0) - (a.updatedAt || 0);
        });
        return list;
    }

    readonly property var activeSession: {
        void(aiWin._rev);
        return aiWin.sessions[aiWin.activeSessionId] || aiWin.sessions["sidr"];
    }

    readonly property int pendingApprovalCount: {
        void(aiWin._rev);
        let cnt = 0;
        const keys = Object.keys(aiWin.sessions || {});
        for (let i = 0; i < keys.length; i++) {
            const s = aiWin.sessions[keys[i]];
            if (s && s.pendingApproval) cnt++;
        }
        return cnt;
    }

    readonly property bool hasPendingApproval: aiWin.pendingApprovalCount > 0

    // Prioritize approval -> active tool/thinking -> activeSession for collapsed buddy display
    readonly property var pillDisplaySession: {
        void(aiWin._rev);
        const list = aiWin.sessionList;
        for (let i = 0; i < list.length; i++) {
            if (list[i].pendingApproval) return list[i];
        }
        for (let j = 0; j < list.length; j++) {
            if (list[j].state === "thinking" || list[j].state === "tool") return list[j];
        }
        return aiWin.activeSession;
    }

    readonly property string buddyState: aiWin.pillDisplaySession ? aiWin.pillDisplaySession.state : "idle"
    readonly property string buddyTool: aiWin.pillDisplaySession ? aiWin.pillDisplaySession.tool : ""

    function _updateSession(sid, patch) {
        const next = Object.assign({}, aiWin.sessions || {});
        const prev = next[sid] || {
            id: sid,
            label: patch.label || sid,
            source: patch.source || sid,
            state: "idle",
            tool: "",
            summary: "",
            responseText: "",
            toolLog: [],
            pendingApproval: null,
            updatedAt: Date.now()
        };
        next[sid] = Object.assign({}, prev, patch, { updatedAt: Date.now() });
        aiWin.sessions = next;
        aiWin._rev++;
    }

    function removeSession(sid) {
        if (!sid || sid === "sidr") return;
        const next = Object.assign({}, aiWin.sessions || {});
        delete next[sid];
        aiWin.sessions = next;
        if (aiWin.activeSessionId === sid) aiWin.activeSessionId = "sidr";
        aiWin._rev++;
    }

    function showToast(msg) {
        aiWin.toastText = msg;
        toastClearTimer.restart();
    }

    function togglePopup() {
        aiWin.expanded = !aiWin.expanded;
    }

    function openWithPrompt(promptText) {
        const cleaned = (promptText || "").trim();
        aiWin.activeSessionId = "sidr";
        aiWin.expanded = true;
        if (cleaned !== "") {
            promptInput.text = cleaned;
            aiWin.sendPrompt(cleaned);
        } else {
            Qt.callLater(function() { promptInput.forceActiveFocus(); });
        }
    }

    function cycleProvider() {
        const idx = aiWin.availableProviders.indexOf(aiWin.selectedProvider);
        const next = aiWin.availableProviders[(idx + 1) % aiWin.availableProviders.length];
        aiWin.selectedProvider = next;
        if (aiWin.configStore) {
            aiWin.configStore.aiProvider = next;
            aiWin.configStore.saveConfig();
        }
    }

    function handleExternalAgentEvent(rawJsonOrObj) {
        let obj = rawJsonOrObj;
        if (typeof rawJsonOrObj === "string") {
            try {
                obj = JSON.parse(rawJsonOrObj);
            } catch (e) {
                return;
            }
        }
        if (!obj || typeof obj !== "object") return;
        const st = String(obj.state || "idle").toLowerCase();
        const src = String(obj.source || "cli");
        const sid = String(obj.session || obj.source || "cli");
        const toolStr = String(obj.tool || "");
        const summaryStr = String(obj.summary || "");
        const existing = aiWin.sessions[sid];
        const nextLog = existing && Array.isArray(existing.toolLog) ? existing.toolLog.slice(-5) : [];

        if (st === "tool" && toolStr !== "") {
            nextLog.push({ tool: toolStr, summary: summaryStr });
        }

        if (st === "approval") {
            aiWin._updateSession(sid, {
                label: src,
                source: src,
                state: "approval",
                tool: toolStr || src,
                summary: summaryStr,
                toolLog: nextLog,
                pendingApproval: {
                    request_id: String(obj.request_id || ("cli-" + Date.now())),
                    tier: Number(obj.tier !== undefined ? obj.tier : 2),
                    tool: toolStr || src,
                    summary: summaryStr || ("Approval requested by " + src),
                    diff_preview: String(obj.diff_preview || ""),
                    source: src
                }
            });
            aiWin.activeSessionId = sid;
            aiWin.expanded = true;
        } else if (st === "thinking" || st === "tool") {
            aiWin._updateSession(sid, {
                label: src,
                source: src,
                state: st,
                tool: toolStr,
                summary: summaryStr,
                toolLog: nextLog,
                pendingApproval: null
            });
        } else if (st === "done" || st === "error") {
            aiWin._updateSession(sid, {
                label: src,
                source: src,
                state: st,
                tool: "",
                summary: summaryStr,
                pendingApproval: null
            });
            doneResetTimer.targetSid = sid;
            doneResetTimer.restart();
        } else {
            // idle
            let keepPend = existing ? existing.pendingApproval : null;
            if (keepPend && obj.request_id && keepPend.request_id === obj.request_id) {
                keepPend = null;
            } else if (!obj.request_id) {
                keepPend = null;
            }
            aiWin._updateSession(sid, {
                label: src,
                source: src,
                state: keepPend ? "approval" : "idle",
                tool: "",
                pendingApproval: keepPend
            });
        }
    }

    function sendPrompt(textOverride) {
        const raw = (textOverride !== undefined ? String(textOverride) : promptInput.text).trim();
        if (raw === "" || aiProc.running) return;
        promptInput.text = "";
        aiWin.activeSessionId = "sidr";
        aiWin._updateSession("sidr", {
            state: "thinking",
            tool: "",
            summary: "",
            responseText: "",
            toolLog: [],
            pendingApproval: null
        });
        aiWin._pendingQuery = raw;

        if (aiWin.ctxActiveWindow || aiWin.ctxClipboard) {
            ctxGatherProc.running = false;
            ctxGatherProc.running = true;
        } else {
            aiWin._launchAskProcess({});
        }
    }

    function _launchAskProcess(ctxObj) {
        const finalCtx = Object.assign({}, ctxObj || {});
        if (aiWin.ctxSystemStatus) finalCtx.system_status = true;
        const strict = (aiWin.configStore && aiWin.configStore.aiApprovalStrictness) ? aiWin.configStore.aiApprovalStrictness : "balanced";
        const memPaused = !!(aiWin.configStore && aiWin.configStore.aiMemoryPaused);
        const cmd = [
            aiWin.sidrBin,
            "ask",
            "--prompt", aiWin._pendingQuery,
            "--provider", aiWin.selectedProvider || "auto",
            "--strictness", strict
        ];
        if (aiWin.selectedModel && aiWin.selectedModel !== "") {
            cmd.push("--model");
            cmd.push(aiWin.selectedModel);
        }
        if (memPaused) {
            cmd.push("--memory-paused");
        }
        if (Object.keys(finalCtx).length > 0) {
            cmd.push("--context-json");
            cmd.push(JSON.stringify(finalCtx));
        }
        aiProc.command = cmd;
        aiProc.running = true;
    }

    function resolvePendingApproval(approve) {
        const cur = aiWin.activeSession;
        if (!cur || !cur.pendingApproval) return;
        const req = cur.pendingApproval;
        const sid = cur.id;
        const strict = (aiWin.configStore && aiWin.configStore.aiApprovalStrictness) ? aiWin.configStore.aiApprovalStrictness : "balanced";

        aiWin._updateSession(sid, {
            pendingApproval: null,
            state: approve ? "thinking" : "idle",
            responseText: (cur.responseText || "")
        });

        if (sid === "sidr") {
            aiProc.command = [
                aiWin.sidrBin,
                "approve",
                "--request-id", req.request_id,
                "--decision", approve ? "approve" : "deny",
                "--strictness", strict
            ];
            aiProc.running = true;
        } else {
            // Unblock external `sidr agent-event --wait-approval` CLI session via atomic approval resolution
            cliApproveProc.targetSid = sid;
            cliApproveProc.summaryCopy = req.summary;
            cliApproveProc.wasApproved = approve;
            cliApproveProc.command = [
                aiWin.sidrBin,
                "approve",
                "--request-id", req.request_id,
                "--decision", approve ? "approve" : "deny",
                "--strictness", strict
            ];
            cliApproveProc.running = true;
        }
    }

    function _handleJsonLine(line) {
        const s = (line || "").trim();
        if (s === "") return;
        try {
            const ev = JSON.parse(s);
            const t = ev.type || "";
            const cur = aiWin.sessions["sidr"] || {};
            if (t === "thinking") {
                const sub = ev.provider ? (ev.provider + (ev.model ? (" · " + ev.model) : "")) : "";
                aiWin._updateSession("sidr", { state: "thinking", summary: sub });
            } else if (t === "tool_call") {
                const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
                nextLog.push({ tool: ev.tool || "tool", summary: ev.summary || "" });
                aiWin._updateSession("sidr", {
                    state: "tool",
                    tool: String(ev.tool || "tool"),
                    toolLog: nextLog
                });
            } else if (t === "approval_required") {
                aiWin._updateSession("sidr", {
                    state: "approval",
                    tool: String(ev.tool || "action"),
                    pendingApproval: {
                        request_id: String(ev.request_id || ""),
                        tier: Number(ev.tier !== undefined ? ev.tier : 2),
                        tool: String(ev.tool || "action"),
                        summary: String(ev.summary || "Action requires approval"),
                        diff_preview: String(ev.diff_preview || ""),
                        source: "Sidr AI"
                    }
                });
                aiWin.activeSessionId = "sidr";
                aiWin.expanded = true;
            } else if (t === "chunk") {
                aiWin._updateSession("sidr", { responseText: (cur.responseText || "") + String(ev.text || "") });
            } else if (t === "error") {
                aiWin._updateSession("sidr", {
                    state: "error",
                    responseText: (cur.responseText || "") + "\n[Error] " + String(ev.message || "Execution failed")
                });
                doneResetTimer.targetSid = "sidr";
                doneResetTimer.restart();
            } else if (t === "done") {
                const hasPend = !!cur.pendingApproval;
                const finalResp = (cur.responseText || "").trim() === "" && ev.text ? String(ev.text) : (cur.responseText || "");
                aiWin._updateSession("sidr", {
                    state: hasPend ? "approval" : "done",
                    tool: "",
                    responseText: finalResp
                });
                if (!hasPend) {
                    doneResetTimer.targetSid = "sidr";
                    doneResetTimer.restart();
                }
            }
        } catch (e) {}
    }

    onExpandedChanged: {
        aiWin._wakeBuddy(aiWin.expanded);
        if (aiWin.expanded) {
            if (!providerProbeProc.running && Object.keys(aiWin.probedInfo).length === 0) {
                providerProbeProc.running = true;
            }
            Qt.callLater(function() { promptInput.forceActiveFocus(); });
        }
    }

    visible: aiWin.enabled
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    implicitHeight: aiWin.iconPx + 58

    anchors {
        bottom: true
        left: true
        right: true
    }

    margins {
        bottom: 0
    }

    mask: Region {
        item: aiWin.revealed ? aiHitArea : aiEdgeHotspot
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-dock-ai"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Timer {
        id: toastClearTimer
        interval: 1900
        repeat: false
        onTriggered: aiWin.toastText = ""
    }

    Timer {
        id: doneResetTimer
        property string targetSid: "sidr"
        interval: 1600
        repeat: false
        onTriggered: {
            const s = aiWin.sessions[targetSid];
            if (s && (s.state === "done" || s.state === "error")) {
                aiWin._updateSession(targetSid, { state: "idle", tool: "" });
            }
        }
    }

    Process {
        id: providerProbeProc
        command: [aiWin.sidrBin, "providers"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    aiWin.probedInfo = JSON.parse((text || "").trim() || "{}");
                } catch (e) {}
            }
        }
    }

    Process {
        id: ctxGatherProc
        command: [
            "sh", "-c",
            "aw=$(hyprctl activewindow -j 2>/dev/null | jq -r '(.class // \"\") + \": \" + (.title // \"\")' 2>/dev/null || true); "
            + "cb=$(wl-paste -n 2>/dev/null | head -c 500 || true); "
            + "jq -cn --arg aw \"$aw\" --arg cb \"$cb\" '{active_window:$aw, clipboard:$cb}'"
        ]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = {};
                try {
                    parsed = JSON.parse((text || "").trim() || "{}");
                } catch (e) {
                    parsed = {};
                }
                const cleaned = {};
                if (aiWin.ctxActiveWindow && parsed.active_window) cleaned.active_window = parsed.active_window;
                if (aiWin.ctxClipboard && parsed.clipboard) cleaned.clipboard = parsed.clipboard;
                aiWin._launchAskProcess(cleaned);
            }
        }
    }

    Process {
        id: aiProc
        running: false
        stdout: SplitParser {
            onRead: function(data) {
                aiWin._handleJsonLine(data);
            }
        }
        onExited: function(code, status) {
            const s = aiWin.sessions["sidr"];
            if (s && (s.state === "thinking" || s.state === "tool")) {
                aiWin._updateSession("sidr", { state: code === 0 ? "done" : "error", tool: "" });
                doneResetTimer.targetSid = "sidr";
                doneResetTimer.restart();
            }
        }
    }

    Process {
        id: cliApproveProc
        property string targetSid: ""
        property string summaryCopy: ""
        property bool wasApproved: false
        running: false
        onExited: function(code, status) {
            const cur = aiWin.sessions[targetSid];
            if (cur) {
                const tag = wasApproved ? "[Approved] " : "[Denied] ";
                aiWin._updateSession(targetSid, {
                    state: wasApproved ? "done" : "idle",
                    responseText: ((cur.responseText || "") ? (cur.responseText + "\n") : "") + tag + summaryCopy
                });
                if (wasApproved) {
                    doneResetTimer.targetSid = targetSid;
                    doneResetTimer.restart();
                }
            }
        }
    }

    // Bottom-edge hotspot when dock is dodging
    Item {
        id: aiEdgeHotspot
        anchors.bottom: parent.bottom
        height: 6
        width: aiCard.width + 8
        x: Math.min(aiWin.width - width - 8, Math.round((aiWin.width + aiWin.dockCardWidth) / 2) + 8)

        HoverHandler {
            id: aiEdgeHover
        }
    }

    function _wakeBuddy(greet) {
        if (aiWin.buddyAsleep) {
            aiWin.buddyAsleep = false;
            if (greet) collapsedBuddy.triggerGreet();
        }
        sleepInactivityTimer.restart();
    }

    Timer {
        id: sleepInactivityTimer
        interval: 90000
        running: aiWin.enabled && aiWin.buddyState === "idle" && !aiWin.expanded && !aiHover.hovered
        onTriggered: {
            if (aiWin.buddyState === "idle" && !aiWin.expanded && !aiHover.hovered) {
                aiWin.buddyAsleep = true;
            }
        }
    }

    // Symmetrical Right-Side Dock AI Buddy Pill
    Item {
        id: aiHitArea
        anchors.bottom: parent.bottom
        height: aiWin.iconPx + 90
        width: Math.max(aiCard.width + 16, hoverTipPill.width + 16)
        x: Math.min(aiWin.width - width - 8, Math.round((aiWin.width + aiWin.dockCardWidth) / 2) + 8)

        HoverHandler {
            id: aiHover
            onHoveredChanged: {
                if (hovered) {
                    aiWin._wakeBuddy(false);
                } else {
                    aiWin.pointerLookX = 0.0;
                    aiWin.pointerLookY = 0.0;
                    aiWin.hoverTooltip = "";
                }
            }
        }

        // Floating dark Liquid Glass tooltip rising above quick-action buttons on hover
        Rectangle {
            id: hoverTipPill
            readonly property bool shown: aiHover.hovered && !aiWin.expanded && aiWin.hoverTooltip !== ""
            anchors.horizontalCenter: aiCard.horizontalCenter
            anchors.bottom: aiCard.top
            anchors.bottomMargin: 8
            width: hoverTipLbl.implicitWidth + 18
            height: 24
            radius: 12
            color: Qt.rgba(Tokens.mantle.r, Tokens.mantle.g, Tokens.mantle.b, 0.94)
            border.color: Qt.rgba(Tokens.rimHighlight.r, Tokens.rimHighlight.g, Tokens.rimHighlight.b, 0.9)
            border.width: 1
            opacity: shown ? 1.0 : 0.0
            scale: shown ? 1.0 : 0.90
            transformOrigin: Item.Bottom
            visible: opacity > 0.01

            Behavior on opacity { NumberAnimation { duration: Tokens.reducedMotion ? 0 : 140 } }
            Behavior on scale {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 180
                    easing.type: Easing.OutBack
                }
            }

            Text {
                id: hoverTipLbl
                anchors.centerIn: parent
                text: aiWin.hoverTooltip
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: Tokens.text
            }
        }

        StyledRect {
            id: aiCard
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            variant: "bar"
            radius: Math.round(aiWin.pillHeight / 2)
            implicitHeight: aiWin.pillHeight
            implicitWidth: aiPillRow.implicitWidth + 20
            hovered: aiHover.hovered
            border.color: aiWin.hasPendingApproval
                          ? Tokens.yellow
                          : (aiWin.expanded ? Tokens.accentMauve : Tokens.rimHighlight)
            opacity: aiWin.revealed ? 1.0 : 0.0
            scale: aiWin.revealed ? 1.0 : 0.94

            transform: Translate {
                y: aiWin.revealed ? 0 : (aiWin.iconPx + 54)

                Behavior on y {
                    NumberAnimation {
                        duration: Tokens.reducedMotion ? 0 : 280
                        easing.type: aiWin.revealed ? Easing.OutExpo : Easing.InCubic
                    }
                }
            }

            Behavior on implicitWidth {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 260
                    easing.type: Easing.OutBack
                    easing.overshoot: 0.65
                }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 240
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on opacity {
                NumberAnimation { duration: Tokens.reducedMotion ? 0 : 180 }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: function(mouse) {
                    const bx = aiPillRow.x + collapsedBuddy.x + collapsedBuddy.width / 2;
                    const by = aiPillRow.y + collapsedBuddy.y + collapsedBuddy.height / 2;
                    aiWin.pointerLookX = Math.max(-1.0, Math.min(1.0, (mouse.x - bx) / 72.0));
                    aiWin.pointerLookY = -Math.max(-1.0, Math.min(1.0, (mouse.y - by) / 36.0));
                }
                onClicked: aiWin.togglePopup()
            }

            RowLayout {
                id: aiPillRow
                anchors.centerIn: parent
                spacing: 8

                AiBuddyAvatar {
                    id: collapsedBuddy
                    Layout.alignment: Qt.AlignVCenter
                    buddySize: aiWin.diskSize + 6
                    stateName: aiWin.buddyState
                    toolName: aiWin.buddyTool
                    reducedMotion: Tokens.reducedMotion
                    lookX: aiWin.pointerLookX
                    lookY: aiWin.pointerLookY
                    pointerActive: aiHover.hovered
                    asleep: aiWin.buddyAsleep

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(m) {
                            m.accepted = true;
                            aiWin._wakeBuddy(false);
                            if (aiWin.hasPendingApproval) {
                                aiWin.togglePopup();
                            } else {
                                collapsedBuddy.triggerPoke();
                            }
                        }
                        onDoubleClicked: function(m) {
                            m.accepted = true;
                            aiWin._wakeBuddy(true);
                            collapsedBuddy.triggerGreet();
                            aiWin.expanded = true;
                        }
                    }
                }

                ColumnLayout {
                    spacing: 0

                    RowLayout {
                        spacing: 5

                        Text {
                            text: {
                                if (aiWin.pendingApprovalCount > 1) return "Approvals (" + aiWin.pendingApprovalCount + ")";
                                if (aiWin.hasPendingApproval) return "Approval Needed";
                                if (aiWin.buddyState === "tool") return aiWin.buddyTool !== "" ? aiWin.buddyTool : "Tool Running";
                                if (aiWin.buddyState === "thinking") return "Thinking…";
                                if (aiWin.buddyState === "done") return "Done";
                                if (aiWin.buddyState === "error") return "Error";
                                if (aiWin.buddyAsleep) return "Sleeping…";
                                return "Sidr AI";
                            }
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            font.weight: Font.DemiBold
                            color: aiWin.hasPendingApproval ? Tokens.yellow : Tokens.text
                        }

                        // Compact monochrome tool badge ("Terminal" | "Edit" | "Search" | "Web")
                        Rectangle {
                            visible: aiWin.buddyState === "tool" && collapsedBuddy.normalizedToolBadge !== ""
                            implicitWidth: badgeCatTxt.implicitWidth + 10
                            implicitHeight: 16
                            radius: 5
                            color: Qt.rgba(collapsedBuddy.stateTint.r, collapsedBuddy.stateTint.g, collapsedBuddy.stateTint.b, 0.22)

                            Text {
                                id: badgeCatTxt
                                anchors.centerIn: parent
                                text: collapsedBuddy.normalizedToolBadge
                                font.family: Tokens.fontMono
                                font.pixelSize: 9
                                font.weight: Font.DemiBold
                                color: collapsedBuddy.stateTint
                            }
                        }
                    }

                    Text {
                        visible: aiWin.buddyState !== "idle" || aiWin.hasPendingApproval
                        text: {
                            const s = aiWin.pillDisplaySession;
                            if (!s) return "";
                            if (s.pendingApproval) return "Tier " + s.pendingApproval.tier + " · " + (s.source || "Sidr");
                            if (s.source && s.source !== "Sidr AI") return s.source;
                            return s.summary !== "" ? s.summary : "On-demand";
                        }
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.subtext0
                    }
                }

                // Coucou-inspired Hover Quick-Action Pill Toolbar (revealed smoothly under cursor)
                RowLayout {
                    id: quickToolbar
                    readonly property bool showToolbar: aiHover.hovered && !aiWin.expanded && !aiWin.hasPendingApproval && aiWin.buddyState === "idle"
                    visible: showToolbar
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 18
                        color: Tokens.borderSubtle
                    }

                    Repeater {
                        model: [
                            { id: "ask",    glyph: "✦", tip: "Ask Sidr AI" },
                            { id: "status", glyph: "♥", tip: "System Check" },
                            { id: "clip",   glyph: "⎘", tip: "Inspect Clipboard" }
                        ]

                        delegate: StyledRect {
                            id: qBtn
                            required property var modelData
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 13
                            variant: "internal"
                            hovered: qBtnMouse.containsMouse

                            Text {
                                anchors.centerIn: parent
                                text: qBtn.modelData.glyph
                                font.family: Tokens.fontSans
                                font.pixelSize: 12
                                color: qBtnMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                            }

                            MouseArea {
                                id: qBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onHoveredChanged: {
                                    if (containsMouse) {
                                        aiWin.hoverTooltip = qBtn.modelData.tip;
                                    } else if (aiWin.hoverTooltip === qBtn.modelData.tip) {
                                        aiWin.hoverTooltip = "";
                                    }
                                }
                                onClicked: function(m) {
                                    m.accepted = true;
                                    aiWin.hoverTooltip = "";
                                    if (qBtn.modelData.id === "ask") {
                                        aiWin.openWithPrompt("");
                                    } else if (qBtn.modelData.id === "status") {
                                        aiWin.ctxSystemStatus = true;
                                        aiWin.openWithPrompt("system status diagnostics");
                                    } else if (qBtn.modelData.id === "clip") {
                                        aiWin.ctxClipboard = true;
                                        aiWin.openWithPrompt("Inspect and summarize clipboard contents");
                                    }
                                }
                            }
                        }
                    }
                }

                // Multi-session indicator dots when external CLI sessions coexist
                Row {
                    visible: aiWin.sessionList.length > 1
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4

                    Repeater {
                        model: aiWin.sessionList

                        delegate: Rectangle {
                            id: sessDot
                            required property var modelData
                            width: 6
                            height: 6
                            radius: 3
                            color: {
                                const st = sessDot.modelData.state || "idle";
                                if (sessDot.modelData.pendingApproval || st === "approval") return Tokens.yellow;
                                if (st === "thinking") return Tokens.accentMauve;
                                if (st === "tool") return Tokens.accentBlue;
                                if (st === "done") return Tokens.green;
                                if (st === "error") return Tokens.red;
                                return Tokens.overlay0;
                            }
                        }
                    }
                }
            }
        }
    }

    // Upward-Morphing Tactile Spring Bento Workspace
    PanelWindow {
        id: popupWin

        visible: aiWin.popupVisible
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        mask: Region {
            item: popupBackdrop
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "ai-native-shell-dock-ai-popup"
        WlrLayershell.keyboardFocus: aiWin.popupVisible
                                     ? WlrKeyboardFocus.OnDemand
                                     : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible) {
                Qt.callLater(function() { promptInput.forceActiveFocus(); });
            }
        }

        Item {
            id: popupFocusRoot
            anchors.fill: parent
            focus: true

            HoverHandler {
                id: popupHover
            }

            Keys.onReturnPressed: function(event) {
                if (aiWin.activeSession && aiWin.activeSession.pendingApproval) {
                    aiWin.resolvePendingApproval(true);
                    event.accepted = true;
                }
            }

            Keys.onEnterPressed: function(event) {
                if (aiWin.activeSession && aiWin.activeSession.pendingApproval) {
                    aiWin.resolvePendingApproval(true);
                    event.accepted = true;
                }
            }

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                if (aiWin.activeSession && aiWin.activeSession.pendingApproval) {
                    aiWin.resolvePendingApproval(false);
                } else {
                    aiWin.expanded = false;
                }
            }

            MouseArea {
                id: popupBackdrop
                anchors.fill: parent
                onClicked: aiWin.expanded = false
            }

            StyledRect {
                id: popupCard
                width: Math.min(450, parent.width - Tokens.spaceLg * 2)
                implicitHeight: Math.min(560, bentoCol.implicitHeight + Tokens.spaceLg * 2)
                variant: "popup"
                radius: 20
                anchors.bottom: parent.bottom
                anchors.bottomMargin: aiWin.iconPx + 42
                x: Math.max(Tokens.spaceLg, Math.min(parent.width - width - Tokens.spaceLg, Math.round(aiHitArea.x + aiHitArea.width / 2 - width / 2)))
                opacity: aiWin.popupVisible ? 1.0 : 0.0
                scale: aiWin.popupVisible ? 1.0 : 0.90
                transformOrigin: Item.Bottom

                Behavior on opacity { NumberAnimation { duration: Tokens.animNormal } }
                Behavior on scale {
                    NumberAnimation {
                        duration: Tokens.reducedMotion ? 0 : 280
                        easing.type: Easing.OutBack
                        easing.overshoot: 0.75
                    }
                }

                // Coucou-inspired bottom radial state wash tint inside open card
                Rectangle {
                    anchors.fill: parent
                    radius: popupCard.radius
                    z: 0
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop {
                            position: 1.0
                            color: Qt.rgba(expandedBuddy.stateTint.r, expandedBuddy.stateTint.g, expandedBuddy.stateTint.b,
                                           (aiWin.activeSession && aiWin.activeSession.state !== "idle") ? 0.16 : 0.0)
                        }
                    }
                }

                MouseArea {
                    id: popupCardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onPositionChanged: function(mouse) {
                        const bx = bentoCol.x + expandedBuddy.x + expandedBuddy.width / 2;
                        const by = bentoCol.y + expandedBuddy.y + expandedBuddy.height / 2;
                        aiWin.pointerLookX = Math.max(-1.0, Math.min(1.0, (mouse.x - bx) / 140.0));
                        aiWin.pointerLookY = -Math.max(-1.0, Math.min(1.0, (mouse.y - by) / 120.0));
                    }
                    onClicked: function(m) { m.accepted = true; }
                }

                ColumnLayout {
                    id: bentoCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceSm + 2

                    // 1. Header: Expressive Buddy + Status + Provider Pill
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        AiBuddyAvatar {
                            id: expandedBuddy
                            Layout.alignment: Qt.AlignVCenter
                            buddySize: 48
                            stateName: aiWin.activeSession ? aiWin.activeSession.state : "idle"
                            toolName: aiWin.activeSession ? aiWin.activeSession.tool : ""
                            reducedMotion: Tokens.reducedMotion
                            lookX: aiWin.pointerLookX
                            lookY: aiWin.pointerLookY
                            pointerActive: popupCardMouse.containsMouse
                            asleep: aiWin.buddyAsleep

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(m) {
                                    m.accepted = true;
                                    expandedBuddy.triggerPoke();
                                }
                                onDoubleClicked: function(m) {
                                    m.accepted = true;
                                    expandedBuddy.triggerGreet();
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                text: aiWin.activeSession ? aiWin.activeSession.label : "Sidr AI"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeMd
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Text {
                                text: {
                                    const s = aiWin.activeSession;
                                    if (s && s.state !== "idle")
                                        return s.state + (s.tool ? (" · " + s.tool) : "") + (s.summary ? (" · " + s.summary) : "");
                                    return aiWin.probedInfo.ollama_running
                                           ? "Zero-Idle RAM · Ollama ready"
                                           : "Zero-Idle RAM · On-Demand";
                                }
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }

                        Text {
                            visible: aiWin.toastText !== ""
                            text: aiWin.toastText
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.green
                        }

                        StyledRect {
                            variant: "pill"
                            hovered: provMouse.containsMouse
                            implicitHeight: 26
                            implicitWidth: provLbl.implicitWidth + 16
                            radius: 13

                            Text {
                                id: provLbl
                                anchors.centerIn: parent
                                text: aiWin.selectedProvider.toUpperCase()
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                color: Tokens.accentMauve
                            }

                            MouseArea {
                                id: provMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: aiWin.cycleProvider()
                            }
                        }

                        StyledRect {
                            variant: "pill"
                            hovered: closeAiMouse.containsMouse
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 12
                                color: Tokens.subtext1
                            }

                            MouseArea {
                                id: closeAiMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: aiWin.expanded = false
                            }
                        }
                    }

                    // 2. Multi-Session Switcher Tabs (visible when >1 session is registered)
                    Flow {
                        Layout.fillWidth: true
                        visible: aiWin.sessionList.length > 1
                        spacing: 6

                        Repeater {
                            model: aiWin.sessionList

                            delegate: StyledRect {
                                id: sessTab
                                required property var modelData
                                readonly property bool selected: aiWin.activeSessionId === sessTab.modelData.id
                                implicitHeight: 24
                                implicitWidth: sessTabRow.implicitWidth + 16
                                radius: 12
                                variant: sessTab.selected ? "focus" : "internal"
                                hovered: sessTabMouse.containsMouse

                                RowLayout {
                                    id: sessTabRow
                                    anchors.centerIn: parent
                                    spacing: 5

                                    Rectangle {
                                        Layout.preferredWidth: 6
                                        Layout.preferredHeight: 6
                                        radius: 3
                                        color: sessTab.modelData.pendingApproval
                                               ? Tokens.yellow
                                               : (sessTab.selected ? Tokens.accentText : Tokens.accentMauve)
                                    }

                                    Text {
                                        text: sessTab.modelData.label || sessTab.modelData.id
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: sessTab.selected ? Font.DemiBold : Font.Medium
                                        color: sessTab.selected ? Tokens.accentText : Tokens.text
                                    }

                                    Text {
                                        visible: sessTab.modelData.id !== "sidr" && sessTab.modelData.state === "idle"
                                        text: "×"
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        color: sessTab.selected ? Tokens.accentText : Tokens.subtext0

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: aiWin.removeSession(sessTab.modelData.id)
                                        }
                                    }
                                }

                                MouseArea {
                                    id: sessTabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: aiWin.activeSessionId = sessTab.modelData.id
                                }
                            }
                        }
                    }

                    // 3. Toggleable Desktop Context Chips
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { id: "win",  label: "Active Window", active: aiWin.ctxActiveWindow },
                                { id: "clip", label: "Clipboard",     active: aiWin.ctxClipboard },
                                { id: "sys",  label: "System Status", active: aiWin.ctxSystemStatus }
                            ]

                            delegate: StyledRect {
                                id: ctxChip
                                required property var modelData
                                implicitHeight: 24
                                implicitWidth: ctxTxt.implicitWidth + 16
                                radius: 12
                                variant: ctxChip.modelData.active ? "focus" : "internal"
                                hovered: ctxM.containsMouse

                                Text {
                                    id: ctxTxt
                                    anchors.centerIn: parent
                                    text: (ctxChip.modelData.active ? "● " : "○ ") + ctxChip.modelData.label
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: ctxChip.modelData.active ? Font.DemiBold : Font.Medium
                                    color: ctxChip.modelData.active ? Tokens.accentText : Tokens.subtext1
                                }

                                MouseArea {
                                    id: ctxM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (ctxChip.modelData.id === "win") aiWin.ctxActiveWindow = !aiWin.ctxActiveWindow;
                                        else if (ctxChip.modelData.id === "clip") aiWin.ctxClipboard = !aiWin.ctxClipboard;
                                        else if (ctxChip.modelData.id === "sys") aiWin.ctxSystemStatus = !aiWin.ctxSystemStatus;
                                    }
                                }
                            }
                        }
                    }

                    // 4. Inline Approval Card (Enter Approve / Esc Deny)
                    Rectangle {
                        id: approvalCard
                        readonly property var pend: aiWin.activeSession ? aiWin.activeSession.pendingApproval : null
                        visible: pend !== null
                        Layout.fillWidth: true
                        implicitHeight: appCol.implicitHeight + Tokens.spaceMd * 2
                        radius: 12
                        color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.14)
                        border.color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.48)
                        border.width: 1

                        ColumnLayout {
                            id: appCol
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceMd
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: approvalCard.pend
                                          ? ("TIER " + approvalCard.pend.tier + " APPROVAL")
                                          : ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: Tokens.yellow
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: approvalCard.pend ? (approvalCard.pend.tool || "") : ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: Tokens.subtext1
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: approvalCard.pend ? (approvalCard.pend.summary || "") : ""
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.text
                                wrapMode: Text.WordWrap
                            }

                            // Coucou-style Colorized Live Diff View (+ green / - red hunks)
                            Rectangle {
                                Layout.fillWidth: true
                                visible: approvalCard.pend && (approvalCard.pend.diff_preview || "") !== ""
                                implicitHeight: Math.min(130, diffCol.implicitHeight + 10)
                                radius: 8
                                color: Tokens.base
                                border.color: Tokens.borderSubtle
                                border.width: 1
                                clip: true

                                Flickable {
                                    anchors.fill: parent
                                    anchors.margins: 5
                                    contentWidth: width
                                    contentHeight: diffCol.implicitHeight
                                    clip: true

                                    Column {
                                        id: diffCol
                                        width: parent.width
                                        spacing: 1

                                        Repeater {
                                            model: approvalCard.pend && approvalCard.pend.diff_preview
                                                   ? approvalCard.pend.diff_preview.split("\n").slice(0, 16)
                                                   : []

                                            delegate: Rectangle {
                                                id: diffRow
                                                required property string modelData
                                                readonly property bool isAdd: diffRow.modelData.startsWith("+") && !diffRow.modelData.startsWith("+++")
                                                readonly property bool isRem: diffRow.modelData.startsWith("-") && !diffRow.modelData.startsWith("---")
                                                readonly property bool isHdr: diffRow.modelData.startsWith("@@") || diffRow.modelData.startsWith("---") || diffRow.modelData.startsWith("+++")
                                                width: diffCol.width
                                                height: diffLineTxt.implicitHeight + 2
                                                radius: 3
                                                color: diffRow.isAdd
                                                       ? Qt.rgba(Tokens.green.r, Tokens.green.g, Tokens.green.b, 0.14)
                                                       : (diffRow.isRem
                                                          ? Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.14)
                                                          : "transparent")

                                                Text {
                                                    id: diffLineTxt
                                                    width: parent.width - 6
                                                    x: 3
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: diffRow.modelData
                                                    font.family: Tokens.fontMono
                                                    font.pixelSize: 10
                                                    elide: Text.ElideRight
                                                    color: diffRow.isAdd
                                                           ? Tokens.green
                                                           : (diffRow.isRem
                                                              ? Tokens.red
                                                              : (diffRow.isHdr ? Tokens.accentLavender : Tokens.subtext0))
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                StyledRect {
                                    Layout.fillWidth: true
                                    implicitHeight: 28
                                    radius: 8
                                    variant: "pill"
                                    hovered: denyM.containsMouse

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Deny (Esc)"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        color: Tokens.red
                                    }

                                    MouseArea {
                                        id: denyM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: aiWin.resolvePendingApproval(false)
                                    }
                                }

                                StyledRect {
                                    Layout.fillWidth: true
                                    implicitHeight: 28
                                    radius: 8
                                    variant: "focus"
                                    hovered: appM.containsMouse

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Approve (↵)"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        color: Tokens.accentText
                                    }

                                    MouseArea {
                                        id: appM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: aiWin.resolvePendingApproval(true)
                                    }
                                }
                            }
                        }
                    }

                    // 5. Scrollable Streaming Output & Tool Log
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(240, Math.max(108, respFlick.contentHeight + toolStrip.implicitHeight + 24))
                        radius: 12
                        color: Tokens.base
                        border.color: Tokens.borderSubtle
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceSm
                            spacing: 6

                            Flow {
                                id: toolStrip
                                Layout.fillWidth: true
                                spacing: 5
                                visible: aiWin.activeSession && Array.isArray(aiWin.activeSession.toolLog) && aiWin.activeSession.toolLog.length > 0

                                Repeater {
                                    model: (aiWin.activeSession && aiWin.activeSession.toolLog) ? aiWin.activeSession.toolLog : []

                                    delegate: Rectangle {
                                        id: tPill
                                        required property var modelData
                                        implicitHeight: 20
                                        implicitWidth: tLbl.implicitWidth + 12
                                        radius: 6
                                        color: Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.16)

                                        Text {
                                            id: tLbl
                                            anchors.centerIn: parent
                                            text: "⚙ " + tPill.modelData.tool
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 10
                                            color: Tokens.accentBlue
                                        }
                                    }
                                }
                            }

                            Flickable {
                                id: respFlick
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentWidth: width
                                contentHeight: Math.max(40, respEdit.implicitHeight)
                                clip: true

                                onContentHeightChanged: {
                                    if (contentHeight > height) contentY = contentHeight - height;
                                }

                                TextEdit {
                                    id: respEdit
                                    width: respFlick.width
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.WordWrap
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeSm
                                    color: (aiWin.activeSession && (aiWin.activeSession.responseText || "") !== "") ? Tokens.text : Tokens.subtext0
                                    text: {
                                        const s = aiWin.activeSession;
                                        if (s && (s.responseText || "") !== "") return s.responseText;
                                        if (s && s.state === "thinking") return "Thinking on demand (0 MB idle daemon)…";
                                        return "Ask anything — local Ollama, cloud APIs, `py:` CodeMode, diagnostics, or desktop tools.";
                                    }
                                }
                            }
                        }
                    }

                    // Copy & Scratchpad Bar
                    RowLayout {
                        Layout.fillWidth: true
                        visible: aiWin.activeSession && (aiWin.activeSession.responseText || "") !== ""
                        spacing: 6

                        StyledRect {
                            implicitHeight: 26
                            implicitWidth: copyRespLbl.implicitWidth + 16
                            radius: 8
                            variant: "pill"
                            hovered: copyRespMouse.containsMouse

                            Text {
                                id: copyRespLbl
                                anchors.centerIn: parent
                                text: "Copy"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                color: Tokens.text
                            }

                            MouseArea {
                                id: copyRespMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const txt = aiWin.activeSession ? (aiWin.activeSession.responseText || "") : "";
                                    Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sidr-ai-copy", txt]);
                                    aiWin.showToast("Copied response");
                                }
                            }
                        }

                        StyledRect {
                            implicitHeight: 26
                            implicitWidth: padRespLbl.implicitWidth + 16
                            radius: 8
                            variant: "pill"
                            hovered: padRespMouse.containsMouse

                            Text {
                                id: padRespLbl
                                anchors.centerIn: parent
                                text: "Scratchpad"
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                color: Tokens.text
                            }

                            MouseArea {
                                id: padRespMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const txt = aiWin.activeSession ? (aiWin.activeSession.responseText || "") : "";
                                    Quickshell.execDetached([
                                        "python3", "-c",
                                        "import os,sys; p=os.path.expanduser(sys.argv[1]); os.makedirs(os.path.dirname(p), exist_ok=True); open(p,'a').write('\\n' + sys.argv[2] + '\\n')",
                                        aiWin.scratchpadPath,
                                        txt
                                    ]);
                                    aiWin.showToast("Appended to Scratchpad");
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    // 6. Prompt Box
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 38
                            radius: 12
                            color: Tokens.base
                            border.color: promptInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                            border.width: 1

                            TextInput {
                                id: promptInput
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                verticalAlignment: Text.AlignVCenter
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                color: Tokens.text
                                clip: true

                                Text {
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    visible: promptInput.text === ""
                                    text: "Ask Sidr AI (`system status`, `py: 2^10`, `remember: ...`)"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    color: Tokens.overlay0
                                    elide: Text.ElideRight
                                }

                                Keys.onReturnPressed: {
                                    if (aiWin.activeSession && aiWin.activeSession.pendingApproval && promptInput.text.trim() === "") {
                                        aiWin.resolvePendingApproval(true);
                                    } else {
                                        aiWin.sendPrompt();
                                    }
                                }
                                Keys.onEnterPressed: {
                                    if (aiWin.activeSession && aiWin.activeSession.pendingApproval && promptInput.text.trim() === "") {
                                        aiWin.resolvePendingApproval(true);
                                    } else {
                                        aiWin.sendPrompt();
                                    }
                                }
                                Keys.onEscapePressed: {
                                    if (aiWin.activeSession && aiWin.activeSession.pendingApproval) {
                                        aiWin.resolvePendingApproval(false);
                                    } else {
                                        aiWin.expanded = false;
                                    }
                                }
                            }
                        }

                        StyledRect {
                            implicitWidth: 64
                            implicitHeight: 38
                            radius: 12
                            variant: "focus"
                            hovered: sendM.containsMouse

                            Text {
                                anchors.centerIn: parent
                                text: aiProc.running ? "Busy" : "Ask ↵"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.DemiBold
                                color: Tokens.accentText
                            }

                            MouseArea {
                                id: sendM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: aiWin.sendPrompt()
                            }
                        }
                    }
                }
            }
        }
    }
}
