pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"

// Floating AI Robot Pill anchored symmetrically to the right of the center Dock pill.
PanelWindow {
    id: aiWin

    property var configStore: null
    property bool revealed: true
    property int iconPx: 32
    property real dockCardWidth: 260
    property bool expanded: false

    // Live agent state ("idle" | "thinking" | "tool" | "approval")
    property string agentState: "idle"
    property string agentSource: "Sidr AI"
    property string activeToolName: ""
    property string statusSubtitle: ""
    property var pendingApproval: null // { request_id, tier, tool, summary, diff_preview, source }
    property string responseText: ""
    property var toolLog: []
    property string toastText: ""

    // Desktop context toggles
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
    readonly property bool hasPendingApproval: aiWin.pendingApproval !== null
    readonly property bool hovered: aiHover.hovered || aiEdgeHover.hovered || popupHover.hovered
    readonly property real islandWidth: aiCard.width

    readonly property int diskSize: Math.max(30, aiWin.iconPx + 6)
    readonly property int pillHeight: aiWin.iconPx + 24

    readonly property string homeDir: Quickshell.env("HOME") || "/home/hell"
    readonly property string sidrBin: aiWin.homeDir + "/projects/ai-native-shell/scripts/sidr"
    readonly property string scratchpadPath: aiWin.homeDir + "/.local/share/ai-native-shell/scratchpad.md"

    function showToast(msg) {
        aiWin.toastText = msg;
        toastClearTimer.restart();
    }

    function togglePopup() {
        aiWin.expanded = !aiWin.expanded;
    }

    function openWithPrompt(promptText) {
        const cleaned = (promptText || "").trim();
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
        aiWin.agentSource = src;
        aiWin.activeToolName = String(obj.tool || "");
        aiWin.statusSubtitle = String(obj.summary || "");

        if (st === "approval") {
            aiWin.agentState = "approval";
            aiWin.pendingApproval = {
                request_id: String(obj.request_id || ("cli-" + Date.now())),
                tier: Number(obj.tier !== undefined ? obj.tier : 2),
                tool: String(obj.tool || src),
                summary: String(obj.summary || ("Approval requested by " + src)),
                diff_preview: String(obj.diff_preview || ""),
                source: src
            };
            aiWin.expanded = true;
        } else if (st === "thinking" || st === "tool") {
            aiWin.agentState = st;
        } else {
            aiWin.agentState = "idle";
            if (obj.request_id && aiWin.pendingApproval && aiWin.pendingApproval.request_id === obj.request_id) {
                aiWin.pendingApproval = null;
            }
            if (st === "idle" && !obj.request_id) {
                aiWin.activeToolName = "";
            }
        }
    }

    function sendPrompt(textOverride) {
        const raw = (textOverride !== undefined ? String(textOverride) : promptInput.text).trim();
        if (raw === "" || aiProc.running) return;
        promptInput.text = "";
        aiWin.responseText = "";
        aiWin.toolLog = [];
        aiWin.pendingApproval = null;
        aiWin.agentSource = "Sidr AI";
        aiWin.agentState = "thinking";
        aiWin.activeToolName = "";
        aiWin._pendingQuery = raw;

        if (aiWin.ctxActiveWindow || aiWin.ctxClipboard) {
            ctxGatherProc.running = false;
            ctxGatherProc.running = true;
        } else {
            aiWin._launchAskProcess({});
        }
    }

    property string _pendingQuery: ""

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
        if (!aiWin.pendingApproval) return;
        const req = aiWin.pendingApproval;
        const strict = (aiWin.configStore && aiWin.configStore.aiApprovalStrictness) ? aiWin.configStore.aiApprovalStrictness : "balanced";
        if (req.source && req.source !== "Sidr AI" && String(req.request_id).startsWith("cli-")) {
            // External CLI event cleared cleanly
            aiWin.responseText += (aiWin.responseText !== "" ? "\n\n" : "")
                + (approve ? "[Approved] " : "[Denied] ") + req.summary;
            aiWin.pendingApproval = null;
            aiWin.agentState = "idle";
            return;
        }
        aiWin.pendingApproval = null;
        aiWin.agentState = "thinking";
        aiProc.command = [
            aiWin.sidrBin,
            "approve",
            "--request-id", req.request_id,
            "--decision", approve ? "approve" : "deny",
            "--strictness", strict
        ];
        aiProc.running = true;
    }

    function _handleJsonLine(line) {
        const s = (line || "").trim();
        if (s === "") return;
        try {
            const ev = JSON.parse(s);
            const t = ev.type || "";
            if (t === "thinking") {
                aiWin.agentState = "thinking";
                if (ev.provider) aiWin.statusSubtitle = ev.provider + (ev.model ? (" · " + ev.model) : "");
            } else if (t === "tool_call") {
                aiWin.agentState = "tool";
                aiWin.activeToolName = String(ev.tool || "tool");
                const nextLog = aiWin.toolLog.slice();
                nextLog.push({ tool: ev.tool || "tool", summary: ev.summary || "" });
                aiWin.toolLog = nextLog;
            } else if (t === "approval_required") {
                aiWin.agentState = "approval";
                aiWin.pendingApproval = {
                    request_id: String(ev.request_id || ""),
                    tier: Number(ev.tier !== undefined ? ev.tier : 2),
                    tool: String(ev.tool || "action"),
                    summary: String(ev.summary || "Action requires approval"),
                    diff_preview: String(ev.diff_preview || ""),
                    source: "Sidr AI"
                };
                aiWin.expanded = true;
            } else if (t === "chunk") {
                aiWin.responseText += String(ev.text || "");
            } else if (t === "error") {
                aiWin.agentState = "idle";
                aiWin.responseText += "\n[Error] " + String(ev.message || "Execution failed");
            } else if (t === "done") {
                aiWin.agentState = aiWin.pendingApproval ? "approval" : "idle";
                aiWin.activeToolName = "";
                if (aiWin.responseText.trim() === "" && ev.text) {
                    aiWin.responseText = String(ev.text);
                }
            }
        } catch (e) {}
    }

    onExpandedChanged: {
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
            if (aiWin.agentState !== "approval") {
                aiWin.agentState = "idle";
                aiWin.activeToolName = "";
            }
        }
    }

    // Bottom-edge hotspot when dock is hidden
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

    // Symmetrical Right-Side Dock AI Robot Pill
    Item {
        id: aiHitArea
        anchors.bottom: parent.bottom
        height: aiWin.iconPx + 56
        width: aiCard.width + 8
        x: Math.min(aiWin.width - width - 8, Math.round((aiWin.width + aiWin.dockCardWidth) / 2) + 8)

        HoverHandler {
            id: aiHover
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
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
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
                cursorShape: Qt.PointingHandCursor
                onClicked: aiWin.togglePopup()
            }

            RowLayout {
                id: aiPillRow
                anchors.centerIn: parent
                spacing: 9

                // Monochrome/Accent Robot Badge mirroring left Media disk size cleanly
                Rectangle {
                    id: robotBadge
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: aiWin.diskSize
                    implicitHeight: aiWin.diskSize
                    radius: Math.round(aiWin.diskSize / 2)
                    color: aiWin.hasPendingApproval
                           ? Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.24)
                           : (aiWin.agentState === "thinking" || aiWin.agentState === "tool"
                              ? Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.26)
                              : Qt.rgba(1, 1, 1, 0.08))
                    border.width: (aiWin.hasPendingApproval || aiWin.agentState === "thinking" || aiWin.agentState === "tool") ? 2 : 1
                    border.color: aiWin.hasPendingApproval
                                  ? Tokens.yellow
                                  : ((aiWin.agentState === "thinking" || aiWin.agentState === "tool") ? Tokens.accentMauve : Tokens.rimHighlight)

                    property real pulseOpacity: 1.0

                    SequentialAnimation {
                        running: (aiWin.agentState === "thinking" || aiWin.agentState === "tool") && !Tokens.reducedMotion && aiWin.revealed
                        loops: Animation.Infinite
                        NumberAnimation { target: robotBadge; property: "pulseOpacity"; to: 0.45; duration: 550 }
                        NumberAnimation { target: robotBadge; property: "pulseOpacity"; to: 1.0; duration: 550 }
                    }

                    MonoIcon {
                        anchors.centerIn: parent
                        name: "robot"
                        size: Math.max(15, Math.round(aiWin.diskSize * 0.48))
                        opacity: (aiWin.agentState === "thinking" || aiWin.agentState === "tool") ? robotBadge.pulseOpacity : 1.0
                        color: aiWin.hasPendingApproval ? Tokens.yellow : Tokens.accentMauve
                    }
                }

                // Live compact status label
                ColumnLayout {
                    spacing: 0

                    Text {
                        text: {
                            if (aiWin.hasPendingApproval) return "Approval Needed";
                            if (aiWin.agentState === "tool") return aiWin.activeToolName !== "" ? aiWin.activeToolName : "Running tool…";
                            if (aiWin.agentState === "thinking") return "Thinking…";
                            return "Sidr AI";
                        }
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: aiWin.hasPendingApproval ? Tokens.yellow : Tokens.text
                    }

                    Text {
                        visible: aiWin.agentState !== "idle" || aiWin.hasPendingApproval
                        text: {
                            if (aiWin.hasPendingApproval) return "Tap to review Tier " + aiWin.pendingApproval.tier;
                            if (aiWin.agentSource !== "Sidr AI") return aiWin.agentSource;
                            return aiWin.statusSubtitle !== "" ? aiWin.statusSubtitle : "On-demand";
                        }
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.subtext0
                        opacity: 0.85
                    }
                }

                // Notification dot when pending approval
                Rectangle {
                    visible: aiWin.hasPendingApproval
                    implicitWidth: 8
                    implicitHeight: 8
                    radius: 4
                    color: Tokens.yellow
                }
            }
        }
    }

    // Expanded Bento AI Card morphing smoothly upward from the right-dock pill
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

            Keys.onEscapePressed: function(event) {
                event.accepted = true;
                aiWin.expanded = false;
            }

            MouseArea {
                id: popupBackdrop
                anchors.fill: parent
                onClicked: aiWin.expanded = false
            }

            StyledRect {
                id: popupCard
                width: Math.min(430, parent.width - Tokens.spaceLg * 2)
                implicitHeight: Math.min(540, bentoCol.implicitHeight + Tokens.spaceLg * 2)
                variant: "popup"
                radius: 20
                anchors.bottom: parent.bottom
                anchors.bottomMargin: aiWin.iconPx + 42
                x: Math.max(Tokens.spaceLg, Math.min(parent.width - width - Tokens.spaceLg, Math.round(aiHitArea.x + aiHitArea.width / 2 - width / 2)))
                opacity: aiWin.popupVisible ? 1.0 : 0.0
                scale: aiWin.popupVisible ? 1.0 : 0.94
                transformOrigin: Item.Bottom

                Behavior on opacity { NumberAnimation { duration: Tokens.animNormal } }
                Behavior on scale { NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic } }

                MouseArea {
                    anchors.fill: parent
                    onClicked: function(m) { m.accepted = true; }
                }

                ColumnLayout {
                    id: bentoCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceSm + 2

                    // 1. Bento Header Row + Provider Selector Pill
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceSm

                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: 9
                            color: Qt.rgba(Tokens.accentMauve.r, Tokens.accentMauve.g, Tokens.accentMauve.b, 0.18)

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "robot"
                                size: 15
                                color: Tokens.accentMauve
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                text: "Sidr AI"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeMd
                                font.weight: Font.Bold
                                color: Tokens.text
                            }

                            Text {
                                text: aiWin.agentState !== "idle"
                                      ? (aiWin.agentSource + " · " + aiWin.agentState)
                                      : (aiWin.probedInfo.ollama_running ? "Zero-Idle RAM · Ollama ready" : "Zero-Idle RAM · On-Demand")
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                            }
                        }

                        // Toast indicator
                        Text {
                            visible: aiWin.toastText !== ""
                            text: aiWin.toastText
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.green
                        }

                        // Model / Provider Selector Pill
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

                    // 2. Toggleable Desktop Context Chips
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

                    // 3. Human-in-the-Loop Approval Banner (4-Tier Broker)
                    Rectangle {
                        visible: aiWin.hasPendingApproval
                        Layout.fillWidth: true
                        implicitHeight: appCol.implicitHeight + Tokens.spaceMd * 2
                        radius: 12
                        color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.14)
                        border.color: Qt.rgba(Tokens.yellow.r, Tokens.yellow.g, Tokens.yellow.b, 0.45)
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
                                    text: aiWin.pendingApproval ? ("TIER " + aiWin.pendingApproval.tier + " APPROVAL") : ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: Tokens.yellow
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: aiWin.pendingApproval ? (aiWin.pendingApproval.tool || "") : ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    color: Tokens.subtext1
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: aiWin.pendingApproval ? (aiWin.pendingApproval.summary || "") : ""
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.text
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: aiWin.pendingApproval && (aiWin.pendingApproval.diff_preview || "") !== ""
                                text: aiWin.pendingApproval ? (aiWin.pendingApproval.diff_preview || "") : ""
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                                elide: Text.ElideRight
                                maximumLineCount: 3
                                wrapMode: Text.WrapAnywhere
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
                                        text: "Deny"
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
                                        text: "Approve"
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

                    // 4. Streaming Response & Tool Execution Pane
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(250, Math.max(110, respFlick.contentHeight + toolStrip.implicitHeight + 24))
                        radius: 12
                        color: Tokens.base
                        border.color: Tokens.borderSubtle
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceSm
                            spacing: 6

                            // Tool activity pills
                            Flow {
                                id: toolStrip
                                Layout.fillWidth: true
                                spacing: 5
                                visible: aiWin.toolLog.length > 0

                                Repeater {
                                    model: aiWin.toolLog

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
                                    color: aiWin.responseText !== "" ? Tokens.text : Tokens.subtext0
                                    text: aiWin.responseText !== ""
                                          ? aiWin.responseText
                                          : (aiWin.agentState === "thinking"
                                             ? "Thinking on demand (0 MB idle daemon)…"
                                             : "Ask anything — local Ollama, cloud APIs, `py:` CodeMode, diagnostics, or desktop tools.")
                                }
                            }
                        }
                    }

                    // Response Utility Bar (Copy & Send to Scratchpad)
                    RowLayout {
                        Layout.fillWidth: true
                        visible: aiWin.responseText !== ""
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
                                    Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sidr-ai-copy", aiWin.responseText]);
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
                                    Quickshell.execDetached([
                                        "python3", "-c",
                                        "import os,sys; p=os.path.expanduser(sys.argv[1]); os.makedirs(os.path.dirname(p), exist_ok=True); open(p,'a').write('\\n' + sys.argv[2] + '\\n')",
                                        aiWin.scratchpadPath,
                                        aiWin.responseText
                                    ]);
                                    aiWin.showToast("Appended to Scratchpad");
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    // 5. Prompt Input Field + Send Pill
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

                                Keys.onReturnPressed: aiWin.sendPrompt()
                                Keys.onEnterPressed: aiWin.sendPrompt()
                                Keys.onEscapePressed: aiWin.expanded = false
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
