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

    // Multi-session registry: { sessionId: { id, label, source, state, tool, summary, responseText, streamingText, messages, toolLog, pendingApproval, updatedAt } }
    property var sessions: ({
        "sidr": {
            id: "sidr",
            label: "Sidr AI",
            source: "Sidr AI",
            state: "idle",
            tool: "",
            summary: "",
            responseText: "",
            streamingText: "",
            messages: [],
            toolLog: [],
            pendingApproval: null,
            latestVisual: null,
            updatedAt: 0
        }
    })
    property string activeSessionId: "sidr"
    property string activeConversationId: "default"
    property var conversationList: []
    property int _rev: 0
    property string toastText: ""
    property string _pendingQuery: ""

    // Pointer tracking, hover quick-action tooltip, and sleep inactivity state
    property real pointerLookX: 0.0
    property real pointerLookY: 0.0
    property bool buddyAsleep: false
    property bool userTyping: false
    property string hoverTooltip: ""
    property string expandedView: "overview" // "overview" | "prompt"

    // Desktop context chips
    property bool ctxActiveWindow: true
    property bool ctxClipboard: false
    property bool ctxSystemStatus: false

    // Computer Use privacy indicator state
    property bool computerUseActive: false
    property string computerUseLabel: ""

    // Phase 5 Voice HUD privacy indicator & push-to-talk state
    property string voiceState: "idle" // "idle" | "listening" | "transcribing" | "speaking" | "interrupted"
    readonly property bool voiceActive: aiWin.voiceState === "listening"
                                        || aiWin.voiceState === "transcribing"
                                        || aiWin.voiceState === "speaking"
    readonly property bool voiceMuted: aiWin.configStore ? aiWin.configStore.voiceMuted : false

    // Phase 6 Background Agents & Task Planner live status
    property var backgroundTasks: ({})
    property int _bgRev: 0
    readonly property var activeBackgroundTasks: {
        void(aiWin._bgRev);
        const out = [];
        const keys = Object.keys(aiWin.backgroundTasks || {});
        for (let i = 0; i < keys.length; i++) {
            const item = aiWin.backgroundTasks[keys[i]];
            if (item && item.status !== "COMPLETED" && item.status !== "FAILED" && item.status !== "CANCELLED") {
                out.push(item);
            }
        }
        out.sort(function(a, b) {
            return (b.updatedAt || 0) - (a.updatedAt || 0);
        });
        return out;
    }
    readonly property int activeBackgroundTaskCount: aiWin.activeBackgroundTasks.length
    readonly property var primaryBackgroundTask: aiWin.activeBackgroundTasks.length > 0 ? aiWin.activeBackgroundTasks[0] : null

    // Provider discovery & selection
    property var availableProviders: ["auto", "omniroute", "ollama", "llamacpp", "gemini", "anthropic", "openai", "openrouter", "offline"]
    property string selectedProvider: aiWin.configStore ? aiWin.configStore.aiProvider : "auto"
    property string selectedModel: aiWin.configStore ? aiWin.configStore.aiModel : ""
    property var probedInfo: ({})
    property string activeProviderStatus: ""

    readonly property bool dockEnabled: aiWin.configStore ? aiWin.configStore.dockEnabled : true
    readonly property bool aiPillEnabled: aiWin.configStore ? aiWin.configStore.aiDockPillEnabled : true
    readonly property bool enabled: aiWin.dockEnabled && aiWin.aiPillEnabled
    readonly property bool popupVisible: aiWin.expanded
    readonly property bool hovered: aiHover.hovered || aiEdgeHover.hovered || popupIsland.popupHovered
    readonly property real islandWidth: aiCard.width

    readonly property int diskSize: Math.max(32, aiWin.iconPx + 8)
    readonly property int pillHeight: aiWin.iconPx + 24

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string sidrBin: Tokens.repoRoot + "/scripts/sidr"
    readonly property string scratchpadPath: aiWin.homeDir + "/.local/share/ai-native-shell/scratchpad.md"

    signal screenAnnotationRequested(var payload)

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
    readonly property real busyLevel: {
        void(aiWin._rev);
        const list = aiWin.sessionList || [];
        let activeCnt = 0;
        let maxTools = 0;
        for (let i = 0; i < list.length; i++) {
            const s = list[i];
            if (!s) continue;
            if (s.pendingApproval || s.state === "thinking" || s.state === "tool") {
                activeCnt++;
                const tl = Array.isArray(s.toolLog) ? s.toolLog.length : 0;
                if (tl > maxTools) maxTools = tl;
            }
        }
        if (activeCnt === 0) return 0.0;
        if (activeCnt >= 2 || maxTools >= 2 || aiWin.hasPendingApproval) return 0.85;
        return 0.45;
    }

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
            streamingText: "",
            messages: [],
            toolLog: [],
            pendingApproval: null,
            latestVisual: null,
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
        aiWin.expandedView = "prompt";
        aiWin.expanded = true;
        if (cleaned !== "") {
            popupIsland.promptText = cleaned;
            aiWin.sendPrompt(cleaned);
        } else {
            popupIsland.focusPrompt();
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

    function _handleBackgroundTaskEvent(eventType, ev) {
        if (!ev || typeof ev !== "object") return false;
        const t = String(eventType || "");
        if (
            t !== "agent.plan.created"
            && t !== "agent.progress"
            && t !== "agent.completed"
            && t !== "agent.failed"
            && t !== "agent.cancelled"
        ) {
            return false;
        }
        const tid = String(ev.task_id || "");
        if (tid === "") return true;
        const prev = (aiWin.backgroundTasks || {})[tid] || {
            task_id: tid,
            title: "Background Task",
            status: "RUNNING",
            specialist: "researcher",
            completedSteps: 0,
            totalSteps: 0,
            stepTitle: "",
            detail: "",
            updatedAt: 0
        };
        let nextStatus = String(ev.status || prev.status || "RUNNING");
        if (t === "agent.completed") nextStatus = "COMPLETED";
        else if (t === "agent.failed") nextStatus = "FAILED";
        else if (t === "agent.cancelled") nextStatus = "CANCELLED";

        const nextEntry = {
            task_id: tid,
            title: String(ev.title || prev.title || "Task"),
            status: nextStatus,
            specialist: String(ev.specialist || prev.specialist || "researcher"),
            completedSteps: Number(ev.completed_steps !== undefined ? ev.completed_steps : prev.completedSteps),
            totalSteps: Number(ev.total_steps !== undefined ? ev.total_steps : prev.totalSteps),
            stepTitle: String(ev.step_title || prev.stepTitle || ""),
            detail: String(ev.detail || ev.summary || ev.error || ev.reason || ""),
            updatedAt: Date.now()
        };
        const nextMap = Object.assign({}, aiWin.backgroundTasks || {});
        nextMap[tid] = nextEntry;
        aiWin.backgroundTasks = nextMap;
        aiWin._bgRev++;

        const cur = aiWin.sessions["sidr"] || {};
        const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
        if (t === "agent.plan.created") {
            nextLog.push({ tool: "planner", summary: nextEntry.title + " (" + nextEntry.totalSteps + " steps)" });
            aiWin._updateSession("sidr", {
                state: ev.requires_approval ? "idle" : "tool",
                tool: ev.requires_approval ? "" : "tasks",
                summary: nextEntry.title,
                toolLog: nextLog
            });
            if (ev.requires_approval) {
                aiWin.showToast("Task plan awaiting approval: " + nextEntry.title);
            }
        } else if (t === "agent.progress") {
            const progLbl = nextEntry.completedSteps + "/" + Math.max(1, nextEntry.totalSteps)
                            + (nextEntry.stepTitle ? (" · " + nextEntry.stepTitle) : "");
            aiWin._updateSession("sidr", { state: "tool", tool: nextEntry.specialist, summary: progLbl });
        } else if (t === "agent.completed") {
            nextLog.push({ tool: "tasks", summary: "Done: " + nextEntry.title });
            aiWin._updateSession("sidr", { state: "done", tool: "", summary: nextEntry.detail || nextEntry.title, toolLog: nextLog });
            aiWin.showToast("Task completed: " + nextEntry.title);
        } else if (t === "agent.failed") {
            aiWin.showToast("Task failed: " + String(ev.error || nextEntry.title));
        } else if (t === "agent.cancelled") {
            aiWin.showToast("Task cancelled: " + nextEntry.title);
        }
        return true;
    }

    function _handleAutomationEvent(eventType, ev) {
        if (!ev || typeof ev !== "object") return false;
        const t = String(eventType || "");
        if (t !== "automation.triggered" && t !== "automation.completed" && t !== "automation.failed") {
            return false;
        }
        const rName = String(ev.routine_name || ev.name || "Routine");
        const rKind = String(ev.kind || "automation");
        const cur = aiWin.sessions["sidr"] || {};
        const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
        if (t === "automation.triggered") {
            const msg = String(ev.summary || ("Running " + rName));
            nextLog.push({ tool: rKind, summary: msg });
            aiWin._updateSession("sidr", {
                state: "tool",
                tool: rKind,
                summary: msg,
                toolLog: nextLog
            });
            aiWin.showToast("Routine triggered: " + rName);
        } else if (t === "automation.completed") {
            const msg = String(ev.summary || (rName + " completed"));
            nextLog.push({ tool: rKind, summary: msg });
            aiWin._updateSession("sidr", {
                state: "done",
                tool: "",
                summary: msg,
                toolLog: nextLog
            });
            doneResetTimer.targetSid = "sidr";
            doneResetTimer.restart();
            aiWin.showToast(msg);
        } else if (t === "automation.failed") {
            const errMsg = String(ev.error || ev.summary || ("Routine failed: " + rName));
            nextLog.push({ tool: rKind, summary: "Failed: " + errMsg });
            aiWin._updateSession("sidr", {
                state: "error",
                tool: "",
                summary: errMsg,
                toolLog: nextLog
            });
            doneResetTimer.targetSid = "sidr";
            doneResetTimer.restart();
            aiWin.showToast("Routine blocked/failed (" + rName + "): " + errMsg);
        }
        return true;
    }

    function _handleVisualRenderedEvent(eventType, ev) {
        if (!ev || typeof ev !== "object") return false;
        if (String(eventType || "") !== "visual.rendered") return false;
        const vis = (ev.visual && typeof ev.visual === "object")
                    ? ev.visual
                    : {
                        title: String(ev.title || "Visual Response"),
                        summary: String(ev.summary || ""),
                        alt_text: String(ev.alt_text || ev.title || "Visual Response"),
                        fallback_markdown: String(ev.fallback_markdown || ev.summary || ""),
                        theme_hint: "auto",
                        blocks: []
                    };
        const cur = aiWin.sessions["sidr"] || {};
        const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
        nextLog.push({ tool: "visual", summary: String(vis.title || "Visual Card") });
        aiWin._updateSession("sidr", {
            latestVisual: vis,
            toolLog: nextLog
        });
        aiWin.showToast("Visual ready: " + String(vis.title || "Card"));
        return true;
    }

    function exportVisual(formatStr, payloadObj) {
        if (!payloadObj || typeof payloadObj !== "object") return;
        const fmt = String(formatStr || "markdown").toLowerCase();
        if (fmt !== "markdown" && fmt !== "svg" && fmt !== "json") return;
        const serialized = JSON.stringify(payloadObj);
        visualExportProc.fmt = fmt;
        visualExportProc.command = [
            "sh", "-c",
            "\"$HOME/projects/ai-native-shell/scripts/sidr\" visual export --json \"$1\" --format \"$2\" | wl-copy",
            "sidr-vis-export",
            serialized,
            fmt
        ];
        visualExportProc.running = false;
        visualExportProc.running = true;
    }

    function cancelBackgroundTask(taskId) {
        const tid = String(taskId || (aiWin.primaryBackgroundTask ? aiWin.primaryBackgroundTask.task_id : ""));
        if (tid === "" || bgTaskCancelProc.running) return;
        bgTaskCancelProc.targetTaskId = tid;
        bgTaskCancelProc.command = [aiWin.sidrBin, "tasks", "cancel", tid];
        bgTaskCancelProc.running = true;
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
        const evType = String(obj.type || obj.event_type || "");
        if (evType !== "" && aiWin._handleBackgroundTaskEvent(evType, obj)) {
            if (obj.stopped !== true) return;
        }
        if (evType !== "" && aiWin._handleAutomationEvent(evType, obj)) {
            if (obj.stopped !== true) return;
        }
        if (evType !== "" && aiWin._handleVisualRenderedEvent(evType, obj)) {
            if (obj.stopped !== true) return;
        }
        if (evType === "screen.annotation" || evType === "screen.annotate" || evType === "screen.clear" || evType === "screen.pen") {
            aiWin.screenAnnotationRequested(obj);
            return;
        }
        const st = String(obj.state || "idle").toLowerCase();
        const src = String(obj.source || "cli");
        const sid = String(obj.session || obj.source || "cli");
        const toolStr = String(obj.tool || "");
        const summaryStr = String(obj.summary || "");
        if (obj.computer_use === true) {
            aiWin.computerUseActive = true;
            aiWin.computerUseLabel = toolStr || summaryStr || "Screen Active";
        } else if (obj.computer_use === false || obj.stopped === true || st === "done" || st === "error") {
            aiWin.computerUseActive = false;
            aiWin.computerUseLabel = "";
        }
        if (typeof obj.voice_state === "string" && obj.voice_state !== "") {
            const vs = String(obj.voice_state).toLowerCase();
            aiWin.voiceState = (vs === "listening" || vs === "transcribing" || vs === "speaking") ? vs : "idle";
        } else if (obj.stopped === true || st === "done" || st === "error") {
            aiWin.voiceState = "idle";
        }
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
        } else if (st === "thinking" || st === "tool" || st === "question") {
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

    function _applyLoadedConversation(convoObj, onlyIfEmpty) {
        if (!convoObj || typeof convoObj !== "object") return;
        const cid = String(convoObj.id || "default");
        const cur = aiWin.sessions["sidr"] || {};
        const curMsgs = Array.isArray(cur.messages) ? cur.messages : [];
        if (onlyIfEmpty && (curMsgs.length > 0 || aiProc.running || (cur.streamingText || "") !== "")) {
            return;
        }
        const rawMsgs = Array.isArray(convoObj.messages) ? convoObj.messages : [];
        const cleanMsgs = [];
        let lastResp = "";
        for (let i = 0; i < rawMsgs.length; i++) {
            const m = rawMsgs[i];
            if (m && m.content) {
                const role = String(m.role || "user");
                const content = String(m.content || "");
                cleanMsgs.push({
                    role: role,
                    content: content,
                    provider: String(m.provider || ""),
                    model: String(m.model || "")
                });
                if (role === "assistant") lastResp = content;
            }
        }
        aiWin.activeConversationId = cid;
        aiWin._updateSession("sidr", {
            state: cur.pendingApproval ? "approval" : "idle",
            messages: cleanMsgs,
            responseText: lastResp,
            streamingText: ""
        });
    }

    function refreshConversations() {
        if (!convoListProc.running) {
            convoListProc.running = true;
        }
    }

    function startNewConversation() {
        if (aiProc.running) return;
        aiWin.activeSessionId = "sidr";
        aiWin.expandedView = "prompt";
        convoNewProc.running = true;
        popupIsland.focusPrompt();
    }

    function loadConversation(cid) {
        if (!cid || aiProc.running) return;
        aiWin.activeSessionId = "sidr";
        aiWin.expandedView = "prompt";
        convoGetProc.command = [aiWin.sidrBin, "convo", "get", "--id", String(cid)];
        convoGetProc.running = true;
    }

    function deleteConversation(cid) {
        if (!cid || aiProc.running) return;
        convoDelProc.command = [aiWin.sidrBin, "convo", "delete", "--id", String(cid)];
        convoDelProc.running = true;
    }

    function sendPrompt(textOverride) {
        const raw = (textOverride !== undefined ? String(textOverride) : popupIsland.promptText).trim();
        if (raw === "" || aiProc.running) return;
        popupIsland.promptText = "";
        aiWin.activeSessionId = "sidr";
        aiWin.expandedView = "prompt";
        const cur = aiWin.sessions["sidr"] || {};
        const nextMsgs = Array.isArray(cur.messages) ? cur.messages.slice(-40) : [];
        nextMsgs.push({ role: "user", content: raw, provider: "", model: "" });
        aiWin._updateSession("sidr", {
            state: "thinking",
            tool: "",
            summary: "",
            responseText: "",
            streamingText: "",
            messages: nextMsgs,
            toolLog: [],
            pendingApproval: null,
            latestVisual: null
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
            "--strictness", strict,
            "--conversation", aiWin.activeConversationId || "default"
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
            streamingText: "",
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
                aiWin.activeProviderStatus = sub;
                aiWin._updateSession("sidr", { state: "thinking", summary: sub });
            } else if (t === "provider_status") {
                const sub = ev.provider ? (ev.provider + (ev.model ? (" · " + ev.model) : "")) : "";
                const st = String(ev.status || "");
                if (st === "active") {
                    aiWin.activeProviderStatus = sub;
                    aiWin._updateSession("sidr", { summary: sub });
                } else if (st === "blocked" || st === "cooldown") {
                    aiWin.showToast((ev.provider || "provider") + ": " + (ev.reason || st));
                }
            } else if (t === "failover") {
                const toLbl = (ev.to_provider || "") + (ev.to_model ? (" · " + ev.to_model) : "");
                const foMsg = (ev.from_provider || "") + " -> " + (ev.to_provider || "")
                              + (ev.reason ? (" (" + ev.reason + ")") : "");
                aiWin.activeProviderStatus = toLbl;
                const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
                nextLog.push({ tool: "failover", summary: foMsg });
                aiWin._updateSession("sidr", { summary: toLbl, toolLog: nextLog });
                aiWin.showToast("Failover: " + foMsg);
            } else if (t === "memory_updated") {
                const act = String(ev.action || "");
                const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
                if (act === "contradiction") {
                    const warnTxt = String(ev.warning || ev.content || "Conflicting memory detected");
                    nextLog.push({ tool: "memory", summary: "Conflict flagged: " + warnTxt.slice(0, 72) });
                    aiWin._updateSession("sidr", { toolLog: nextLog });
                    aiWin.showToast("Memory conflict flagged — review in Settings");
                } else if (act === "rejected_secret") {
                    aiWin.showToast("Blocked storing secret/credential in memory");
                } else if (act === "added" || act === "merged") {
                    const preview = String(ev.content || "").slice(0, 64);
                    nextLog.push({ tool: "memory", summary: act + ": " + preview });
                    aiWin._updateSession("sidr", { toolLog: nextLog });
                }
            } else if (t === "computer_use.active") {
                aiWin.computerUseActive = true;
                aiWin.computerUseLabel = String(ev.mode || ev.tool || "Screen");
                const nextLog = Array.isArray(cur.toolLog) ? cur.toolLog.slice(-6) : [];
                nextLog.push({ tool: ev.tool || "computer_use", summary: ev.summary || "Screen access active" });
                aiWin._updateSession("sidr", {
                    state: "tool",
                    tool: String(ev.tool || "computer_use"),
                    summary: String(ev.summary || "Computer Use active"),
                    toolLog: nextLog
                });
            } else if (t === "computer_use.stopped") {
                aiWin.computerUseActive = false;
                aiWin.computerUseLabel = "";
            } else if (t === "voice.listening") {
                aiWin.voiceState = "listening";
                aiWin._updateSession("sidr", { state: "tool", tool: "voice", summary: "Listening…" });
            } else if (t === "voice.transcribing") {
                aiWin.voiceState = "transcribing";
                aiWin._updateSession("sidr", { state: "thinking", tool: "voice", summary: "Transcribing…" });
            } else if (t === "voice.transcription") {
                const spokenTxt = String(ev.text || "").trim();
                if (ev.is_final && spokenTxt !== "") {
                    const nextMsgs = Array.isArray(cur.messages) ? cur.messages.slice(-40) : [];
                    nextMsgs.push({ role: "user", content: spokenTxt, provider: "", model: "" });
                    aiWin._updateSession("sidr", { state: "thinking", messages: nextMsgs, summary: spokenTxt.slice(0, 60) });
                }
            } else if (t === "voice.speaking") {
                aiWin.voiceState = "speaking";
                aiWin._updateSession("sidr", { state: "tool", tool: "voice", summary: "Speaking reply…" });
            } else if (t === "voice.interrupted") {
                aiWin.voiceState = "idle";
                aiWin._updateSession("sidr", { state: "idle", tool: "", summary: "Speech interrupted" });
            } else if (t === "voice.error") {
                aiWin.voiceState = "idle";
                const vErr = String(ev.message || "Voice error");
                aiWin.showToast(vErr);
                aiWin._updateSession("sidr", { state: "error", tool: "", summary: vErr });
                doneResetTimer.targetSid = "sidr";
                doneResetTimer.restart();
            } else if (aiWin._handleBackgroundTaskEvent(t, ev)) {
                return;
            } else if (aiWin._handleAutomationEvent(t, ev)) {
                return;
            } else if (aiWin._handleVisualRenderedEvent(t, ev)) {
                return;
            } else if (t === "screen.annotation" || t === "screen.annotate" || t === "screen.clear" || t === "screen.pen") {
                aiWin.screenAnnotationRequested(ev);
                return;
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
                const nextStream = (cur.streamingText || "") + String(ev.text || "");
                aiWin._updateSession("sidr", { streamingText: nextStream, responseText: nextStream });
            } else if (t === "error") {
                aiWin.computerUseActive = false;
                aiWin.computerUseLabel = "";
                aiWin.voiceState = "idle";
                const errTxt = (cur.streamingText ? (cur.streamingText + "\n") : "") + "[Error] " + String(ev.message || "Execution failed");
                const nextMsgs = Array.isArray(cur.messages) ? cur.messages.slice(-40) : [];
                nextMsgs.push({ role: "assistant", content: errTxt, provider: "", model: "" });
                aiWin._updateSession("sidr", {
                    state: "error",
                    streamingText: "",
                    messages: nextMsgs,
                    responseText: errTxt
                });
                doneResetTimer.targetSid = "sidr";
                doneResetTimer.restart();
            } else if (t === "done") {
                aiWin.computerUseActive = false;
                aiWin.computerUseLabel = "";
                aiWin.voiceState = "idle";
                const hasPend = !!cur.pendingApproval;
                const finalResp = (cur.streamingText || "").trim() === "" && ev.text
                                  ? String(ev.text)
                                  : (cur.streamingText || cur.responseText || "");
                const nextMsgs = Array.isArray(cur.messages) ? cur.messages.slice(-40) : [];
                if (finalResp.trim() !== "") {
                    nextMsgs.push({
                        role: "assistant",
                        content: finalResp,
                        provider: String(ev.provider || ""),
                        model: String(ev.model || "")
                    });
                }
                aiWin._updateSession("sidr", {
                    state: hasPend ? "approval" : "done",
                    tool: "",
                    streamingText: "",
                    messages: nextMsgs,
                    responseText: finalResp
                });
                aiWin.refreshConversations();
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
            if (aiWin.conversationList.length === 0) {
                aiWin.refreshConversations();
            }
            if (aiWin.expandedView === "prompt") {
                popupIsland.focusPrompt();
            }
        }
    }

    Component.onCompleted: {
        convoListProc.running = true;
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
        id: convoListProc
        command: [aiWin.sidrBin, "convo", "list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.conversations)) {
                        aiWin.conversationList = obj.conversations;
                    }
                    if (obj.active) {
                        aiWin._applyLoadedConversation(obj.active, true);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: convoGetProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj.conversation) {
                        aiWin._applyLoadedConversation(obj.conversation, false);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: convoNewProc
        command: [aiWin.sidrBin, "convo", "new"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (obj.conversation) {
                        aiWin._applyLoadedConversation(obj.conversation, false);
                        aiWin.refreshConversations();
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: convoDelProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const obj = JSON.parse((text || "").trim() || "{}");
                    if (Array.isArray(obj.conversations)) {
                        aiWin.conversationList = obj.conversations;
                    }
                    if (obj.active) {
                        aiWin._applyLoadedConversation(obj.active, false);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: ctxGatherProc
        command: [
            "sh", "-c",
            "aw=$(hyprctl activewindow -j 2>/dev/null | jq -r '(.class // \"\") + \": \" + (.title // \"\")' 2>/dev/null || true); "
            + "cb=$(timeout 0.4 wl-paste -n 2>/dev/null | head -c 500 || true); "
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
        property string _errBuf: ""
        running: false
        stdout: SplitParser {
            onRead: function(data) {
                aiWin._handleJsonLine(data);
            }
        }
        stderr: SplitParser {
            onRead: function(data) {
                if (data && data.trim() !== "") aiProc._errBuf += data + "\n";
            }
        }
        onStarted: aiProc._errBuf = ""
        onExited: function(code, status) {
            const s = aiWin.sessions["sidr"];
            if (s && code !== 0 && (s.responseText || "").trim() === "" && aiProc._errBuf.trim() !== "") {
                aiWin._updateSession("sidr", {
                    state: "error",
                    tool: "",
                    responseText: "[Backend error] " + aiProc._errBuf.trim()
                });
                doneResetTimer.targetSid = "sidr";
                doneResetTimer.restart();
                return;
            }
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

    Process {
        id: emergencyStopProc
        command: [aiWin.sidrBin, "stop", "--reason", "Emergency stop clicked from Dock AI Pill"]
        running: false
        onExited: function() {
            aiWin.computerUseActive = false;
            aiWin.computerUseLabel = "";
            aiWin.voiceState = "idle";
            aiWin._updateSession("sidr", {
                state: "error",
                tool: "",
                summary: "Emergency stop active (`sidr stop --clear` to resume)"
            });
            aiWin.showToast("Emergency Stop triggered (`sidr stop`)");
        }
    }

    Process {
        id: voicePttProc
        running: false
        stdout: SplitParser {
            onRead: function(data) {
                aiWin._handleJsonLine(data);
            }
        }
        onExited: function(code, status) {
            aiWin.voiceState = "idle";
        }
    }

    Process {
        id: voiceStopProc
        command: [aiWin.sidrBin, "voice", "stop"]
        running: false
        onExited: function() {
            aiWin.voiceState = "idle";
            aiWin._updateSession("sidr", { state: "idle", tool: "" });
        }
    }

    Process {
        id: visualExportProc
        property string fmt: "markdown"
        command: ["true"]
        running: false
        onExited: function(code) {
            if (code === 0) {
                aiWin.showToast("Copied visual as " + visualExportProc.fmt.toUpperCase());
            } else {
                aiWin.showToast("Visual export failed");
            }
        }
    }

    Process {
        id: bgTaskCancelProc
        property string targetTaskId: ""
        running: false
        onExited: function() {
            const tid = bgTaskCancelProc.targetTaskId;
            if (tid !== "" && (aiWin.backgroundTasks || {})[tid]) {
                aiWin._handleBackgroundTaskEvent("agent.cancelled", {
                    task_id: tid,
                    title: aiWin.backgroundTasks[tid].title || "Task",
                    reason: "Cancelled from Dock AI Pill"
                });
            }
            bgTaskCancelProc.targetTaskId = "";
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
            property real approvalPulse: 1.0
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
                          ? Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, aiCard.approvalPulse)
                          : (aiWin.expanded ? Tokens.accentMauve : Tokens.rimHighlight)
            opacity: aiWin.revealed ? 1.0 : 0.0
            scale: aiWin.revealed ? 1.0 : 0.94

            SequentialAnimation {
                running: aiWin.enabled && aiWin.hasPendingApproval && !Tokens.reducedMotion
                loops: Animation.Infinite
                onRunningChanged: {
                    if (!running) aiCard.approvalPulse = 1.0;
                }
                NumberAnimation { target: aiCard; property: "approvalPulse"; from: 1.0; to: 0.38; duration: 750; easing.type: Easing.InOutSine }
                NumberAnimation { target: aiCard; property: "approvalPulse"; from: 0.38; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
            }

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
                    visible: aiWin.enabled && (aiWin.revealed || aiCard.opacity > 0.01)
                    Layout.alignment: Qt.AlignVCenter
                    buddySize: aiWin.diskSize + 6
                    stateName: (aiWin.buddyState === "idle" && aiWin.userTyping) ? "question" : aiWin.buddyState
                    toolName: aiWin.buddyTool
                    reducedMotion: Tokens.reducedMotion
                    lookX: aiWin.pointerLookX
                    lookY: aiWin.pointerLookY
                    pointerActive: aiHover.hovered
                    asleep: aiWin.buddyAsleep
                    busyLevel: aiWin.busyLevel

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPositionChanged: function(mouse) {
                            const hw = Math.max(1, width / 2);
                            collapsedBuddy.handlePointerSweep((mouse.x - hw) / hw);
                        }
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
                            visible: aiWin.buddyState === "tool" && collapsedBuddy.normalizedToolBadge !== "" && !aiWin.computerUseActive && !aiWin.voiceActive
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

                        // Phase 6 Background Tasks Progress Badge & Quick Cancel
                        Rectangle {
                            id: bgTasksBadge
                            visible: aiWin.activeBackgroundTaskCount > 0
                            implicitWidth: bgTasksRow.implicitWidth + 10
                            implicitHeight: 17
                            radius: 6
                            color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.20)
                            border.width: 1
                            border.color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.68)

                            Row {
                                id: bgTasksRow
                                anchors.centerIn: parent
                                spacing: 4

                                Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: (aiWin.primaryBackgroundTask && aiWin.primaryBackgroundTask.status === "AWAITING_PLAN_APPROVAL")
                                           ? Tokens.yellow
                                           : Tokens.accentMauve
                                }

                                Text {
                                    text: {
                                        const pt = aiWin.primaryBackgroundTask;
                                        const cnt = aiWin.activeBackgroundTaskCount;
                                        const prog = pt ? (pt.completedSteps + "/" + Math.max(1, pt.totalSteps)) : "";
                                        return "BG " + cnt + (prog !== "" ? (" · " + prog) : "") + " · Stop";
                                    }
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    color: Tokens.text
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onHoveredChanged: {
                                    if (containsMouse) {
                                        const pt = aiWin.primaryBackgroundTask;
                                        aiWin.hoverTooltip = pt
                                                             ? ("Cancel Task: " + pt.title + (pt.stepTitle ? (" — " + pt.stepTitle) : ""))
                                                             : "Cancel Background Task";
                                    } else if (aiWin.hoverTooltip.indexOf("Cancel Task:") === 0 || aiWin.hoverTooltip === "Cancel Background Task") {
                                        aiWin.hoverTooltip = "";
                                    }
                                }
                                onClicked: function(m) {
                                    m.accepted = true;
                                    aiWin.hoverTooltip = "";
                                    aiWin.cancelBackgroundTask("");
                                }
                            }
                        }

                        // Voice Pipeline Privacy Badge & One-Click Interrupt
                        Rectangle {
                            id: voicePrivacyBadge
                            visible: aiWin.voiceActive
                            implicitWidth: voiceBadgeRow.implicitWidth + 10
                            implicitHeight: 17
                            radius: 6
                            color: Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.22)
                            border.width: 1
                            border.color: Qt.rgba(Tokens.accentBlue.r, Tokens.accentBlue.g, Tokens.accentBlue.b, 0.72)

                            Row {
                                id: voiceBadgeRow
                                anchors.centerIn: parent
                                spacing: 4

                                Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: aiWin.voiceState === "speaking" ? Tokens.accentMauve : Tokens.green
                                }

                                Text {
                                    text: {
                                        if (aiWin.voiceState === "listening") return "Listening · Stop";
                                        if (aiWin.voiceState === "transcribing") return "Transcribing · Stop";
                                        if (aiWin.voiceState === "speaking") return "Speaking · Stop";
                                        return "Voice";
                                    }
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    color: Tokens.text
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onHoveredChanged: {
                                    if (containsMouse) {
                                        aiWin.hoverTooltip = "Voice Active — Click to Interrupt";
                                    } else if (aiWin.hoverTooltip === "Voice Active — Click to Interrupt") {
                                        aiWin.hoverTooltip = "";
                                    }
                                }
                                onClicked: function(m) {
                                    m.accepted = true;
                                    aiWin.hoverTooltip = "";
                                    if (!voiceStopProc.running) voiceStopProc.running = true;
                                }
                            }
                        }

                        // Computer Use Privacy Indicator & One-Click Emergency Stop (`sidr stop`)
                        Rectangle {
                            id: cuPrivacyBadge
                            visible: aiWin.computerUseActive
                            implicitWidth: cuPrivacyRow.implicitWidth + 10
                            implicitHeight: 17
                            radius: 6
                            color: Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.20)
                            border.width: 1
                            border.color: Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.72)

                            Row {
                                id: cuPrivacyRow
                                anchors.centerIn: parent
                                spacing: 4

                                Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: Tokens.red
                                }

                                Text {
                                    text: "CU · Stop"
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    font.weight: Font.Bold
                                    color: Tokens.red
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onHoveredChanged: {
                                    if (containsMouse) {
                                        aiWin.hoverTooltip = "Screen/Input Active — Emergency Stop";
                                    } else if (aiWin.hoverTooltip === "Screen/Input Active — Emergency Stop") {
                                        aiWin.hoverTooltip = "";
                                    }
                                }
                                onClicked: function(m) {
                                    m.accepted = true;
                                    aiWin.hoverTooltip = "";
                                    if (!emergencyStopProc.running) emergencyStopProc.running = true;
                                }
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

                // Hover Quick-Action Pill Toolbar (revealed smoothly under cursor)
                RowLayout {
                    id: quickToolbar
                    readonly property bool showToolbar: aiHover.hovered && !aiWin.expanded && !aiWin.hasPendingApproval && aiWin.buddyState === "idle"
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4
                    opacity: showToolbar ? 1.0 : 0.0
                    scale: showToolbar ? 1.0 : 0.88
                    Layout.preferredWidth: showToolbar ? implicitWidth : 0
                    visible: opacity > 0.01 || showToolbar
                    clip: true

                    Behavior on opacity { NumberAnimation { duration: Tokens.reducedMotion ? 0 : 160 } }
                    Behavior on scale {
                        NumberAnimation {
                            duration: Tokens.reducedMotion ? 0 : 200
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on Layout.preferredWidth {
                        NumberAnimation {
                            duration: Tokens.reducedMotion ? 0 : 200
                            easing.type: Easing.OutCubic
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 18
                        color: Tokens.borderSubtle
                    }

                    Repeater {
                        model: [
                            { id: "ask",    glyph: "✦", iconName: "", tip: "Ask Sidr AI" },
                            { id: "voice",  glyph: "",  iconName: aiWin.voiceMuted ? "mic-off" : "mic", tip: aiWin.voiceMuted ? "Mic Muted (Click to Unmute)" : "Push-to-Talk Voice" },
                            { id: "status", glyph: "♥", iconName: "", tip: "System Check" },
                            { id: "clip",   glyph: "⎘", iconName: "", tip: "Inspect Clipboard" }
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
                                visible: qBtn.modelData.iconName === ""
                                anchors.centerIn: parent
                                text: qBtn.modelData.glyph
                                font.family: Tokens.fontSans
                                font.pixelSize: 12
                                color: qBtnMouse.containsMouse ? Tokens.accentMauve : Tokens.subtext1
                            }

                            MonoIcon {
                                visible: qBtn.modelData.iconName !== ""
                                anchors.centerIn: parent
                                name: qBtn.modelData.iconName
                                size: 13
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
                                    } else if (qBtn.modelData.id === "voice") {
                                        if (aiWin.voiceMuted && aiWin.configStore) {
                                            aiWin.configStore.voiceMuted = false;
                                            aiWin.configStore.saveConfig();
                                            aiWin.showToast("Microphone unmuted");
                                            return;
                                        }
                                        if (aiWin.voiceActive) {
                                            if (!voiceStopProc.running) voiceStopProc.running = true;
                                        } else if (!voicePttProc.running) {
                                            voicePttProc.command = [aiWin.sidrBin, "voice", "ptt", "--provider", aiWin.selectedProvider || "auto"];
                                            voicePttProc.running = true;
                                        }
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


    // Sidr Floating Island Expanded View
    SidrIslandPopup {
        id: popupIsland
        aiWin: aiWin
        anchorHitArea: aiHitArea
        iconPx: aiWin.iconPx
    }
}
