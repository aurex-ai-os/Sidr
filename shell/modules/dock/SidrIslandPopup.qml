pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import "../../themes"

// Sidr Floating Island expanded view (Liquid Glass / Tokens.qml themed):
// Frosted dark glass shell, IslandHeader tabs/actions,
// Inner card with bottom radial state wash, single Hero Mochi avatar over soft glow,
// Overview 2-card split, ApprovalView (Diff + Allow/Deny capsules), and PromptView.
PanelWindow {
    id: islandWin

    required property var aiWin
    required property Item anchorHitArea
    required property int iconPx

    property string lastFeedbackVote: "" // "" | "good" | "bad"

    Connections {
        target: islandWin.aiWin
        function onSessionsChanged() {
            const s = islandWin.aiWin ? islandWin.aiWin.sessions["sidr"] : null;
            if (s && s.state === "thinking" && islandWin.lastFeedbackVote !== "") {
                islandWin.lastFeedbackVote = "";
            }
        }
    }
    readonly property string notchStyle: (islandWin.aiWin && islandWin.aiWin.configStore && islandWin.aiWin.configStore.aiNotchStyle)
                                         ? String(islandWin.aiWin.configStore.aiNotchStyle)
                                         : "dock_pill"
    readonly property bool isTopNotch: notchStyle === "top_drop" || notchStyle === "top_spread"
    readonly property bool popupHovered: popupHover.hovered
    property alias promptText: promptInput.text

    function focusPrompt() {
        Qt.callLater(function() { promptInput.forceActiveFocus(); });
    }

    function greetBuddy() {
        expandedBuddy.triggerGreet();
    }

    function applyFastWheelScroll(flick, anim, wheel) {
        if (!flick || flick.contentHeight <= flick.height) return;
        const maxY = Math.max(0, flick.contentHeight - flick.height);
        const pxY = wheel.pixelDelta ? wheel.pixelDelta.y : 0;
        const angY = wheel.angleDelta ? wheel.angleDelta.y : 0;
        const isTrackpad = Math.abs(pxY) > 0 && Math.abs(angY) < 120;
        const delta = isTrackpad ? (pxY * 1.65) : ((angY / 120.0) * 155.0);
        const base = (anim && anim.running) ? flick.targetScrollY : flick.contentY;
        const nextY = Math.max(0, Math.min(maxY, base - delta));
        flick.targetScrollY = nextY;
        if (Tokens.reducedMotion || !anim) {
            flick.contentY = nextY;
        } else {
            anim.duration = isTrackpad ? 65 : 135;
            anim.to = nextY;
            anim.restart();
        }
        wheel.accepted = true;
    }

    function _escHtml(s) {
        return String(s || "")
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");
    }

    function _formatInlineMd(line) {
        let txt = islandWin._escHtml(line);
        // Protect inline code spans first so inner underscores/stars aren't rewritten
        const codes = [];
        txt = txt.replace(/`([^`\n]+)`/g, function(_, code) {
            const idx = codes.length;
            codes.push(
                "<span style=\"font-family:'JetBrainsMono Nerd Font',monospace; background-color:" + Tokens.palette.surfaceElevated + "; color:" + Tokens.palette.accent + "; padding:1px 4px;\">"
                + code + "</span>"
            );
            return "\u0000CODE" + idx + "\u0000";
        });
        // Strip dangling single unclosed backtick mid-stream
        txt = txt.replace(/`([^`\n]*)$/, function(_, tail) {
            return "<span style=\"font-family:'JetBrainsMono Nerd Font',monospace; color:" + Tokens.palette.accent + ";\">" + tail + "</span>";
        });
        // [label](url) links
        txt = txt.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g,
            "<a href=\"$2\" style=\"color:" + Tokens.palette.accent + "; text-decoration:none;\">$1</a>");
        // Bold+Italic, Bold, Italic, Strikethrough
        txt = txt.replace(/\*\*\*([^\*\n]+)\*\*\*/g, "<b><i>$1</i></b>");
        txt = txt.replace(/\*\*([^\*\n]+)\*\*/g, "<b>$1</b>");
        txt = txt.replace(/__([^_\n]+)__/g, "<b>$1</b>");
        txt = txt.replace(/~~([^~\n]+)~~/g, "<s>$1</s>");
        txt = txt.replace(/(^|[^\*])\*([^\*\n]+)\*(?!\*)/g, "$1<i>$2</i>");
        txt = txt.replace(/(^|\s)_([^_\n]+)_(\s|$|[.,!?;:])/g, "$1<i>$2</i>$3");
        // Clean dangling trailing unclosed ** while streaming
        txt = txt.replace(/\*\*([^*\n]*)$/, "<b>$1</b>");
        // Restore protected inline code spans
        txt = txt.replace(/\u0000CODE(\d+)\u0000/g, function(_, i) {
            return codes[Number(i)] || "";
        });
        return txt;
    }

    function _splitTableRow(line) {
        let s = String(line || "").trim();
        if (s.startsWith("|")) s = s.slice(1);
        if (s.endsWith("|") && !s.endsWith("\\|")) s = s.slice(0, -1);
        const cells = [];
        let cur = "";
        for (let i = 0; i < s.length; i++) {
            if (s[i] === "\\" && i + 1 < s.length && s[i + 1] === "|") {
                cur += "|";
                i++;
            } else if (s[i] === "|") {
                cells.push(cur.trim());
                cur = "";
            } else {
                cur += s[i];
            }
        }
        cells.push(cur.trim());
        return cells;
    }

    function _isTableSeparator(line) {
        const s = String(line || "").trim();
        if (s === "" || s.indexOf("-") === -1) return false;
        const cells = islandWin._splitTableRow(s);
        if (cells.length === 0) return false;
        for (let i = 0; i < cells.length; i++) {
            if (!/^:?-{2,}:?$/.test(cells[i])) return false;
        }
        return true;
    }

    function _tableAligns(sepLine) {
        const cells = islandWin._splitTableRow(sepLine);
        return cells.map(function(c) {
            const left = c.startsWith(":");
            const right = c.endsWith(":");
            if (left && right) return "center";
            if (right) return "right";
            return "left";
        });
    }

    function markdownToRichHtml(rawMd) {
        const src = String(rawMd || "").replace(/\r\n/g, "\n");
        if (src.trim() === "") return "";
        const lines = src.split("\n");
        const out = [];
        let inCode = false;
        let codeLang = "";
        let codeLines = [];
        let quoteLines = [];

        function flushQuote() {
            if (quoteLines.length === 0) return;
            const qHtml = quoteLines.map(islandWin._formatInlineMd).join("<br/>");
            out.push(
                "<table width=\"100%\" cellspacing=\"0\" cellpadding=\"7\" style=\"margin-top:5px; margin-bottom:5px;\">"
                + "<tr><td width=\"3\" bgcolor=\"" + Tokens.palette.accent + "\"></td>"
                + "<td bgcolor=\"" + Tokens.palette.surface + "\" style=\"color:" + Tokens.palette.textPrimary + "; font-size:12px;\">" + qHtml + "</td></tr></table>"
            );
            quoteLines = [];
        }

        function flushCodeBlock() {
            const langBadge = codeLang !== ""
                ? ("<div style=\"color:" + Tokens.palette.textSecondary + "; font-size:10px; font-weight:600; margin-bottom:4px;\">"
                   + islandWin._escHtml(codeLang) + "</div>")
                : "";
            const body = codeLines.map(islandWin._escHtml).join("\n");
            out.push(
                "<table width=\"100%\" cellspacing=\"0\" cellpadding=\"10\" border=\"1\" "
                + "style=\"border-collapse:collapse; border-color:" + Tokens.palette.border + "; margin-top:6px; margin-bottom:6px;\">"
                + "<tr><td bgcolor=\"" + Tokens.palette.background + "\">"
                + langBadge
                + "<pre style=\"margin:0; font-family:'" + Tokens.fontMono + "','JetBrainsMono Nerd Font','JetBrains Mono','DejaVu Sans Mono',monospace; font-size:11px; color:" + Tokens.palette.textPrimary + "; white-space:pre-wrap;\">"
                + body + "</pre></td></tr></table>"
            );
            codeLines = [];
            codeLang = "";
        }

        for (let i = 0; i < lines.length; i++) {
            const ln = lines[i];
            const fenceMatch = ln.match(/^\s*```([a-zA-Z0-9_+-]*)\s*$/);
            if (fenceMatch) {
                flushQuote();
                if (!inCode) {
                    inCode = true;
                    codeLang = fenceMatch[1] || "";
                } else {
                    inCode = false;
                    flushCodeBlock();
                }
                continue;
            }
            if (inCode) {
                codeLines.push(ln);
                continue;
            }

            const bq = ln.match(/^\s*>\s?(.*)$/);
            if (bq) {
                quoteLines.push(bq[1]);
                continue;
            }
            flushQuote();

            // GFM Table detection: header row containing '|' followed by '|---|---|' separator
            if (ln.indexOf("|") !== -1 && i + 1 < lines.length && islandWin._isTableSeparator(lines[i + 1])) {
                const headers = islandWin._splitTableRow(ln);
                const aligns = islandWin._tableAligns(lines[i + 1]);
                let html = "<table width=\"100%\" cellspacing=\"0\" cellpadding=\"6\" border=\"1\" "
                         + "style=\"border-collapse:collapse; border-color:" + Tokens.palette.border + "; margin-top:6px; margin-bottom:6px;\">";
                html += "<tr>";
                for (let h = 0; h < headers.length; h++) {
                    const al = aligns[h] || "left";
                    html += "<th align=\"" + al + "\" bgcolor=\"" + Tokens.palette.surfaceElevated + "\" style=\"color:" + Tokens.palette.textPrimary + "; font-weight:700; font-size:11px;\">"
                          + islandWin._formatInlineMd(headers[h]) + "</th>";
                }
                html += "</tr>";
                i += 2;
                let rIdx = 0;
                while (i < lines.length) {
                    const rLn = lines[i];
                    const rTrim = rLn.trim();
                    if (rTrim === "" || rTrim.indexOf("|") === -1) {
                        i -= 1;
                        break;
                    }
                    const rowCells = islandWin._splitTableRow(rLn);
                    const rowBg = (rIdx % 2 === 0) ? Tokens.palette.surface : Tokens.palette.surfaceElevated;
                    html += "<tr>";
                    for (let c = 0; c < headers.length; c++) {
                        const al = aligns[c] || "left";
                        const cellTxt = c < rowCells.length ? rowCells[c] : "";
                        html += "<td align=\"" + al + "\" bgcolor=\"" + rowBg + "\" style=\"color:" + Tokens.palette.textPrimary + "; font-size:11px;\">"
                              + islandWin._formatInlineMd(cellTxt) + "</td>";
                    }
                    html += "</tr>";
                    rIdx++;
                    i++;
                }
                html += "</table>";
                out.push(html);
                continue;
            }

            const trimmed = ln.trim();
            if (trimmed === "") {
                out.push("<div style=\"height:4px;\"></div>");
                continue;
            }
            if (/^([-*_]){3,}$/.test(trimmed)) {
                out.push(
                    "<table width=\"100%\" cellspacing=\"0\" cellpadding=\"0\" style=\"margin-top:6px; margin-bottom:6px;\">"
                    + "<tr><td height=\"1\" bgcolor=\"" + Tokens.palette.border + "\"></td></tr></table>"
                );
                continue;
            }
            const hdr = ln.match(/^\s*(#{1,4})\s+(.+)$/);
            if (hdr) {
                const lvl = hdr[1].length;
                const sz = lvl === 1 ? 15 : (lvl === 2 ? 14 : 13);
                out.push(
                    "<div style=\"font-size:" + sz + "px; font-weight:700; color:" + Tokens.palette.textPrimary + "; margin-top:5px; margin-bottom:2px;\">"
                    + islandWin._formatInlineMd(hdr[2]) + "</div>"
                );
                continue;
            }
            const ul = ln.match(/^(\s*)[-*+]\s+(.+)$/);
            if (ul) {
                const indent = Math.min(24, 8 + Math.floor(ul[1].length / 2) * 10);
                out.push(
                    "<div style=\"margin-left:" + indent + "px;\">• " + islandWin._formatInlineMd(ul[2]) + "</div>"
                );
                continue;
            }
            const ol = ln.match(/^(\s*)(\d+)\.\s+(.+)$/);
            if (ol) {
                const indent = Math.min(24, 8 + Math.floor(ol[1].length / 2) * 10);
                out.push(
                    "<div style=\"margin-left:" + indent + "px;\">" + ol[2] + ". " + islandWin._formatInlineMd(ol[3]) + "</div>"
                );
                continue;
            }
            out.push("<div>" + islandWin._formatInlineMd(ln) + "</div>");
        }
        flushQuote();
        if (inCode && codeLines.length > 0) {
            flushCodeBlock();
        }
        return "<html><body style=\"color:" + Tokens.palette.textPrimary + "; font-family:'" + Tokens.fontSans + "',sans-serif; font-size:12px;\">" + out.join("") + "</body></html>";
    }

    function stripMarkdownPlain(rawMd) {
        return String(rawMd || "")
            .replace(/```[a-zA-Z0-9_+-]*\n?/g, "")
            .replace(/^\s*\|?(\s*:?-{2,}:?\s*\|)+\s*:?-{2,}:?\s*\|?\s*$/gm, "")
            .replace(/^\s*#{1,6}\s+/gm, "")
            .replace(/^\s*[-*+]\s+/gm, "• ")
            .replace(/\|/g, " · ")
            .replace(/\[([^\]]+)\]\([^\)]+\)/g, "$1")
            .replace(/[*_`~]/g, "")
            .replace(/\n+/g, " ")
            .trim();
    }

    visible: islandWin.aiWin.popupVisible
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
    WlrLayershell.keyboardFocus: islandWin.aiWin.popupVisible
                                 ? WlrKeyboardFocus.OnDemand
                                 : WlrKeyboardFocus.None

    onVisibleChanged: {
        if (visible) {
            expandedBuddy.triggerGreet();
            if (islandWin.aiWin.expandedView === "prompt") {
                islandWin.focusPrompt();
            }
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
            if (islandWin.aiWin.activeSession && islandWin.aiWin.activeSession.pendingApproval) {
                islandWin.aiWin.resolvePendingApproval(true);
                event.accepted = true;
            }
        }

        Keys.onEnterPressed: function(event) {
            if (islandWin.aiWin.activeSession && islandWin.aiWin.activeSession.pendingApproval) {
                islandWin.aiWin.resolvePendingApproval(true);
                event.accepted = true;
            }
        }

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            if (islandWin.aiWin.activeSession && islandWin.aiWin.activeSession.pendingApproval) {
                islandWin.aiWin.resolvePendingApproval(false);
            } else {
                islandWin.aiWin.expanded = false;
            }
        }

        MouseArea {
            id: popupBackdrop
            anchors.fill: parent
            onClicked: islandWin.aiWin.expanded = false
        }

        // Sidr Floating Island Container (Tokens.crust frosted glass, radius: 22)
        Rectangle {
            id: islandContainer

            readonly property var sess: islandWin.aiWin.activeSession
            readonly property bool isApproval: !!(sess && sess.pendingApproval)
            readonly property string modeKey: isApproval ? "approval" : (islandWin.aiWin.expandedView === "prompt" ? "prompt" : "overview")
            readonly property real targetHeight: {
                const maxAvail = Math.max(300, islandWin.height - islandWin.iconPx - 96);
                if (isApproval) {
                    const hasDiff = (sess.pendingApproval.diff_preview || "") !== "";
                    return Math.min(maxAvail, hasDiff ? 276 : 206);
                }
                if (islandWin.aiWin.expandedView === "prompt") {
                    const hasMsgs = sess && Array.isArray(sess.messages) && sess.messages.length > 0;
                    const hasResp = hasMsgs || (sess && ((sess.streamingText || "") !== "" || (sess.responseText || "") !== "")) || (sess && (sess.state === "thinking" || sess.state === "tool"));
                    return Math.min(maxAvail, (hasResp || promptLayout.historyOpen) ? 512 : 300);
                }
                return 184;
            }

            readonly property real targetWidth: {
                const cap = Math.max(360, parent.width - 36);
                if (islandWin.notchStyle === "top_spread") {
                    return Math.min(920, cap);
                }
                if (isApproval || islandWin.aiWin.expandedView === "prompt") {
                    return Math.min(820, cap);
                }
                return Math.min(660, cap);
            }

            width: targetWidth
            height: targetHeight
            radius: 22
            color: Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.96)
            border.color: Tokens.rimSubtle
            border.width: 1

            y: islandWin.isTopNotch
               ? 54
               : Math.max(18, parent.height - height - (islandWin.iconPx + 40))
            x: islandWin.isTopNotch
               ? Math.round((parent.width - width) / 2)
               : Math.max(18, Math.min(parent.width - width - 18,
                  Math.round(islandWin.anchorHitArea.x + islandWin.anchorHitArea.width / 2 - width / 2)))

            opacity: islandWin.aiWin.popupVisible ? 1.0 : 0.0
            scale: islandWin.aiWin.popupVisible ? 1.0 : 0.88
            transformOrigin: islandWin.isTopNotch ? Item.Top : Item.Bottom

            Behavior on width {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 380
                    easing.type: Easing.OutBack
                    easing.overshoot: 0.65
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 380
                    easing.type: Easing.OutBack
                    easing.overshoot: 0.65
                }
            }
            Behavior on opacity { NumberAnimation { duration: Tokens.reducedMotion ? 0 : 180 } }
            Behavior on scale {
                NumberAnimation {
                    duration: Tokens.reducedMotion ? 0 : 380
                    easing.type: Easing.OutBack
                    easing.overshoot: 0.72
                }
            }

            // Soft obsidian elevation glow behind container
            Rectangle {
                anchors.fill: parent
                anchors.margins: -1
                z: -1
                radius: islandContainer.radius + 1
                color: "transparent"
                border.color: Qt.rgba(0, 0, 0, 0.45)
                border.width: 4
            }

            // Full-card pointer tracker driving Mochi's 3D eyes
            MouseArea {
                id: cardPointerArea
                anchors.fill: parent
                hoverEnabled: true
                onPositionChanged: function(mouse) {
                    const bx = heroPlacement.x + expandedBuddy.x + expandedBuddy.width / 2;
                    const by = cardWrapper.y + heroPlacement.y + expandedBuddy.y + expandedBuddy.height / 2;
                    islandWin.aiWin.pointerLookX = Math.max(-1.0, Math.min(1.0, (mouse.x - bx) / 160.0));
                    islandWin.aiWin.pointerLookY = -Math.max(-1.0, Math.min(1.0, (mouse.y - by) / 120.0));
                }
                onClicked: function(m) { m.accepted = true; }
            }

            // Vertical Chrome: IslandHeader (34px) + CardBackground
            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 8
                anchors.bottomMargin: 10
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 4

                // 1. Sidr IslandHeader (Tab pills on left, provider/toast/close on right)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    spacing: 6

                    // Home (Overview) TabButton
                    Rectangle {
                        readonly property bool isOn: !islandContainer.isApproval && islandWin.aiWin.expandedView === "overview"
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 22
                        radius: 11
                        color: isOn ? Tokens.surface : (homeTabM.containsMouse ? Tokens.hover : "transparent")

                        Text {
                            anchors.centerIn: parent
                            text: "⌂"
                            font.family: Tokens.fontSans
                            font.pixelSize: 13
                            color: parent.isOn ? Tokens.textPrimary : (homeTabM.containsMouse ? Tokens.textSecondary : Tokens.textSecondary)
                        }

                        MouseArea {
                            id: homeTabM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: islandWin.aiWin.expandedView = "overview"
                        }
                    }

                    // Chat (Prompt) TabButton
                    Rectangle {
                        readonly property bool isOn: !islandContainer.isApproval && islandWin.aiWin.expandedView === "prompt"
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 22
                        radius: 11
                        color: isOn ? Tokens.surface : (chatTabM.containsMouse ? Tokens.hover : "transparent")

                        Text {
                            anchors.centerIn: parent
                            text: "✦"
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            color: parent.isOn ? Tokens.textPrimary : (chatTabM.containsMouse ? Tokens.textSecondary : Tokens.textSecondary)
                        }

                        MouseArea {
                            id: chatTabM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                islandWin.aiWin.expandedView = "prompt";
                                islandWin.focusPrompt();
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Inline Toast feedback
                    Text {
                        visible: islandWin.aiWin.toastText !== ""
                        text: islandWin.aiWin.toastText
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.success
                    }

                    // Provider Pill (cycles Ollama / Gemini / Anthropic / OpenAI / Auto / Offline)
                    Rectangle {
                        Layout.preferredHeight: 22
                        Layout.preferredWidth: provHeaderRow.implicitWidth + 16
                        radius: 11
                        color: provHeaderM.containsMouse ? Tokens.hover : Tokens.hover

                        RowLayout {
                            id: provHeaderRow
                            anchors.centerIn: parent
                            spacing: 5

                            Rectangle {
                                Layout.preferredWidth: 6
                                Layout.preferredHeight: 6
                                radius: 3
                                color: {
                                    const p = islandWin.aiWin.selectedProvider || "auto";
                                    if (p === "omniroute") return Tokens.success;
                                    if (p === "ollama") return "#FACC15";
                                    if (p === "gemini") return "#4285F4";
                                    if (p === "anthropic") return "#E07950";
                                    if (p === "openai") return "#10A37F";
                                    if (p === "offline") return Tokens.textSecondary;
                                    return Tokens.accentHover;
                                }
                            }

                            Text {
                                text: (islandWin.aiWin.selectedProvider || "auto").toUpperCase()
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                color: Tokens.textPrimary
                            }
                        }

                        MouseArea {
                            id: provHeaderM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: islandWin.aiWin.cycleProvider()
                        }
                    }

                    // Close Button (hidden while Approval holds island open)
                    Text {
                        visible: !islandContainer.isApproval
                        text: "×"
                        font.family: Tokens.fontSans
                        font.pixelSize: 16
                        color: closeBtnM.containsMouse ? Tokens.textPrimary : Tokens.textSecondary
                        Layout.leftMargin: 6

                        MouseArea {
                            id: closeBtnM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: islandWin.aiWin.expanded = false
                        }
                    }
                }

                // 2. Inner Sidr CardBackground (Tokens.mantle, radius: 20, subtle stroke, bottom radial wash)
                Rectangle {
                    id: cardWrapper
                    readonly property bool largeBuddyRail: islandContainer.isApproval || islandWin.aiWin.expandedView === "prompt"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 20
                    color: Tokens.surface
                    border.color: Tokens.border
                    border.width: 1
                    clip: true

                    // Bottom-center radial wash Canvas matching state washColors
                    Canvas {
                        id: washCanvas
                        anchors.fill: parent
                        readonly property string modeState: {
                            if (islandContainer.isApproval) return "approval";
                            const st = islandWin.aiWin.activeSession ? islandWin.aiWin.activeSession.state : "idle";
                            if (st === "error") return "error";
                            if (st === "done") return "done";
                            if (st === "question" || (st === "idle" && islandWin.aiWin.userTyping)) return "question";
                            if (islandWin.aiWin.expandedView === "prompt" || st === "thinking") return "prompt";
                            if (st === "tool") return "tool";
                            return "idle";
                        }

                        onModeStateChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()

                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            let washRgba = "";
                            if (modeState === "approval") washRgba = "rgba(245, 165, 36, 0.38)";
                            else if (modeState === "error") washRgba = "rgba(244, 80, 94, 0.45)";
                            else if (modeState === "done") washRgba = "rgba(52, 211, 153, 0.36)";
                            else if (modeState === "question") washRgba = "rgba(34, 211, 238, 0.28)";
                            else if (modeState === "tool") washRgba = "rgba(59, 158, 255, 0.32)";
                            else if (modeState === "prompt") washRgba = "rgba(99, 102, 241, 0.30)";
                            else return;

                            const cx = width * 0.5;
                            const cy = height * 1.18;
                            const r = Math.max(width * 0.65, height * 1.1);
                            const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, r);
                            g.addColorStop(0.0, washRgba);
                            g.addColorStop(0.7, "rgba(0, 0, 0, 0)");
                            ctx.fillStyle = g;
                            ctx.fillRect(0, 0, width, height);
                        }
                    }

                    // Left Hero Mochi Placement + Soft Radial Halo (`BotPlacement`)
                    Item {
                        id: heroPlacement
                        x: 12
                        y: Math.round((cardWrapper.height - height) / 2)
                        width: cardWrapper.largeBuddyRail ? 148 : 112
                        height: cardWrapper.largeBuddyRail ? 148 : 112
                        z: 2

                        Behavior on width {
                            NumberAnimation {
                                duration: Tokens.reducedMotion ? 0 : 280
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on height {
                            NumberAnimation {
                                duration: Tokens.reducedMotion ? 0 : 280
                                easing.type: Easing.OutCubic
                            }
                        }

                        // Soft glowing state aura circle directly behind Mochi
                        Canvas {
                            id: haloCanvas
                            anchors.centerIn: expandedBuddy
                            width: Math.round(heroPlacement.width * 1.32)
                            height: Math.round(heroPlacement.height * 1.32)
                            property color glowCol: expandedBuddy.stateTint
                            property string stKey: expandedBuddy.effectiveState

                            onGlowColChanged: requestPaint()
                            onStKeyChanged: requestPaint()
                            onWidthChanged: requestPaint()
                            onHeightChanged: requestPaint()

                            onPaint: {
                                const ctx = getContext("2d");
                                ctx.clearRect(0, 0, width, height);
                                const st = expandedBuddy.effectiveState;
                                const op = (st === "idle" || st === "sleeping") ? 0.14 : (st === "dizzy" ? 0.0 : 0.62);
                                if (op <= 0.01) return;
                                const r = width * 0.48;
                                const cr = Math.round(glowCol.r * 255);
                                const cg = Math.round(glowCol.g * 255);
                                const cb = Math.round(glowCol.b * 255);
                                const g = ctx.createRadialGradient(width / 2, height / 2, 0, width / 2, height / 2, r);
                                g.addColorStop(0.0, "rgba(" + cr + "," + cg + "," + cb + "," + op.toFixed(2) + ")");
                                g.addColorStop(0.65, "rgba(" + cr + "," + cg + "," + cb + ", 0)");
                                ctx.fillStyle = g;
                                ctx.fillRect(0, 0, width, height);
                            }
                        }

                        AiBuddyAvatar {
                            id: expandedBuddy
                            anchors.centerIn: parent
                            buddySize: cardWrapper.largeBuddyRail ? 104 : 76
                            stateName: {
                                const rawSt = islandWin.aiWin.activeSession ? islandWin.aiWin.activeSession.state : "idle";
                                if (rawSt === "idle" && islandWin.aiWin.userTyping) return "question";
                                return rawSt;
                            }
                            toolName: islandWin.aiWin.activeSession ? islandWin.aiWin.activeSession.tool : ""
                            reducedMotion: Tokens.reducedMotion
                            lookX: islandWin.aiWin.pointerLookX
                            lookY: islandWin.aiWin.pointerLookY
                            pointerActive: cardPointerArea.containsMouse
                            asleep: islandWin.aiWin.buddyAsleep
                            busyLevel: islandWin.aiWin.busyLevel

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onPositionChanged: function(mouse) {
                                    const hw = Math.max(1, width / 2);
                                    expandedBuddy.handlePointerSweep((mouse.x - hw) / hw);
                                }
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
                    }

                    // Right Content Column (gives Mochi generous breathing space on the left rail)
                    Item {
                        id: innerContent
                        anchors.fill: parent
                        anchors.leftMargin: cardWrapper.largeBuddyRail ? 168 : 132
                        anchors.rightMargin: 14
                        anchors.topMargin: 10
                        anchors.bottomMargin: 10
                        implicitHeight: Math.max(approvalLayout.implicitHeight, promptLayout.implicitHeight, 102)

                        Behavior on anchors.leftMargin {
                            NumberAnimation {
                                duration: Tokens.reducedMotion ? 0 : 280
                                easing.type: Easing.OutCubic
                            }
                        }

                        // A. APPROVAL VIEW (Tier 1/2 HITL Command / Unified Diff + Allow/Deny capsules)
                        ColumnLayout {
                            id: approvalLayout
                            anchors.fill: parent
                            visible: islandContainer.isApproval
                            spacing: 7

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 7

                                Rectangle {
                                    Layout.preferredWidth: 8
                                    Layout.preferredHeight: 8
                                    radius: 4
                                    color: Tokens.warning
                                }

                                Text {
                                    text: islandContainer.sess ? islandContainer.sess.label : "Sidr AI"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    color: Tokens.textPrimary
                                }

                                Text {
                                    text: "needs permission"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    color: Tokens.textSecondary
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    visible: islandWin.aiWin.pendingApprovalCount > 1
                                    text: "1/" + islandWin.aiWin.pendingApprovalCount
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    color: Tokens.textSecondary
                                }

                                Text {
                                    text: (islandContainer.sess && islandContainer.sess.pendingApproval)
                                          ? ("Tier " + islandContainer.sess.pendingApproval.tier + " · " + (islandContainer.sess.pendingApproval.tool || ""))
                                          : ""
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 11
                                    color: Tokens.textSecondary
                                }
                            }

                            // CodeBlock / Live Unified Diff
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 10
                                color: Tokens.hover
                                border.color: Tokens.border
                                border.width: 1
                                clip: true

                                Flickable {
                                    id: diffFlick
                                    property real targetScrollY: 0
                                    anchors.fill: parent
                                    anchors.margins: 7
                                    contentWidth: width
                                    contentHeight: diffBlockCol.implicitHeight
                                    clip: true
                                    maximumFlickVelocity: 5200
                                    flickDeceleration: 2200
                                    boundsBehavior: Flickable.StopAtBounds

                                    NumberAnimation {
                                        id: diffScrollAnim
                                        target: diffFlick
                                        property: "contentY"
                                        duration: Tokens.reducedMotion ? 0 : 130
                                        easing.type: Easing.OutCubic
                                    }

                                    WheelHandler {
                                        onWheel: function(event) {
                                            islandWin.applyFastWheelScroll(diffFlick, diffScrollAnim, event);
                                        }
                                    }

                                    Column {
                                        id: diffBlockCol
                                        width: parent.width
                                        spacing: 2

                                        Text {
                                            width: parent.width
                                            text: (islandContainer.sess && islandContainer.sess.pendingApproval)
                                                  ? (islandContainer.sess.pendingApproval.summary || islandContainer.sess.pendingApproval.tool || "Confirm action")
                                                  : ""
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 12
                                            color: Tokens.textPrimary
                                            wrapMode: Text.WrapAnywhere
                                        }

                                        Repeater {
                                            model: (islandContainer.sess && islandContainer.sess.pendingApproval && islandContainer.sess.pendingApproval.diff_preview)
                                                   ? islandContainer.sess.pendingApproval.diff_preview.split("\n").slice(0, 12)
                                                   : []

                                            delegate: Rectangle {
                                                id: cDiffRow
                                                required property string modelData
                                                readonly property bool isAdd: cDiffRow.modelData.startsWith("+") && !cDiffRow.modelData.startsWith("+++")
                                                readonly property bool isRem: cDiffRow.modelData.startsWith("-") && !cDiffRow.modelData.startsWith("---")
                                                readonly property bool isHdr: cDiffRow.modelData.startsWith("@@") || cDiffRow.modelData.startsWith("---") || cDiffRow.modelData.startsWith("+++")
                                                width: diffBlockCol.width
                                                height: cDiffTxt.implicitHeight + 2
                                                radius: 3
                                                color: cDiffRow.isAdd
                                                       ? Qt.rgba(0.133, 0.773, 0.369, 0.14)
                                                       : (cDiffRow.isRem ? Qt.rgba(0.957, 0.314, 0.369, 0.14) : "transparent")

                                                Text {
                                                    id: cDiffTxt
                                                    width: parent.width - 6
                                                    x: 3
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: cDiffRow.modelData
                                                    font.family: Tokens.fontMono
                                                    font.pixelSize: 11
                                                    elide: Text.ElideRight
                                                    color: cDiffRow.isAdd
                                                           ? Tokens.success
                                                           : (cDiffRow.isRem ? Tokens.danger : (cDiffRow.isHdr ? Tokens.accentHover : Tokens.textSecondary))
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // SecondaryButton (Deny) + PrimaryButton (Allow Capsule)
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredHeight: 28
                                    Layout.preferredWidth: denyCapLbl.implicitWidth + 28
                                    radius: 14
                                    color: denyCapM.containsMouse ? Tokens.hover : Tokens.hover

                                    Text {
                                        id: denyCapLbl
                                        anchors.centerIn: parent
                                        text: "Deny"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                        color: Tokens.textPrimary
                                    }

                                    MouseArea {
                                        id: denyCapM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: islandWin.aiWin.resolvePendingApproval(false)
                                    }
                                }

                                Rectangle {
                                    Layout.preferredHeight: 28
                                    Layout.preferredWidth: allowCapLbl.implicitWidth + 28
                                    radius: 14
                                    color: allowCapM.containsMouse ? Tokens.accentHover : Tokens.accent

                                    Text {
                                        id: allowCapLbl
                                        anchors.centerIn: parent
                                        text: "Allow"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: Tokens.accentForeground
                                    }

                                    MouseArea {
                                        id: allowCapM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: islandWin.aiWin.resolvePendingApproval(true)
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }

                        // B. OVERVIEW VIEW (Asymmetric 2-Card Split: Active Ticker Left + AgentPillsView Right)
                        RowLayout {
                            id: overviewLayout
                            anchors.fill: parent
                            visible: !islandContainer.isApproval && islandWin.aiWin.expandedView === "overview"
                            spacing: 10

                            // Left card: title row + ticker / quick launch
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Rectangle {
                                        Layout.preferredWidth: 7
                                        Layout.preferredHeight: 7
                                        radius: 3.5
                                        color: {
                                            const st = islandContainer.sess ? islandContainer.sess.state : "idle";
                                            if (st === "thinking") return Tokens.accentHover;
                                            if (st === "tool") return Tokens.accent;
                                            if (st === "done") return Tokens.success;
                                            if (st === "error") return Tokens.danger;
                                            return Tokens.accent;
                                        }
                                    }

                                    Text {
                                        text: islandContainer.sess ? islandContainer.sess.label : "Sidr AI"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: Tokens.textPrimary
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: islandContainer.sess && islandContainer.sess.source ? islandContainer.sess.source : "Pydantic AI"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: Tokens.textSecondary
                                        elide: Text.ElideRight
                                    }

                                    Item { Layout.fillWidth: true }

                                    // Crisp circular ↗ button opening full chat
                                    Rectangle {
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        radius: 9
                                        color: jumpM.containsMouse ? Tokens.hover : Tokens.hover

                                        Text {
                                            anchors.centerIn: parent
                                            text: "↗"
                                            font.pixelSize: 10
                                            color: Tokens.textSecondary
                                        }

                                        MouseArea {
                                            id: jumpM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                islandWin.aiWin.expandedView = "prompt";
                                                islandWin.focusPrompt();
                                            }
                                        }
                                    }
                                }

                                // Ticker / Compact Visual Card / Last message snippet
                                VisualResponseCard {
                                    Layout.fillWidth: true
                                    compact: true
                                    configStore: islandWin.aiWin.configStore
                                    visualPayload: (islandContainer.sess && islandContainer.sess.latestVisual) ? islandContainer.sess.latestVisual : null
                                    visible: hasPayload && islandWin.aiWin.activeBackgroundTaskCount === 0
                                    onExpandRequested: {
                                        islandWin.aiWin.expandedView = "prompt";
                                        islandWin.focusPrompt();
                                    }
                                    onExportRequested: function(fmt, payloadObj) {
                                        islandWin.aiWin.exportVisual(fmt, payloadObj);
                                    }
                                }

                                Text {
                                    visible: !(islandContainer.sess && islandContainer.sess.latestVisual && islandWin.aiWin.activeBackgroundTaskCount === 0)
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    text: {
                                        const bt = islandWin.aiWin.primaryBackgroundTask;
                                        if (bt && islandWin.aiWin.activeBackgroundTaskCount > 0) {
                                            return "Task [" + bt.specialist + " " + bt.completedSteps + "/" + Math.max(1, bt.totalSteps) + "]: "
                                                   + (bt.stepTitle || bt.title);
                                        }
                                        const s = islandContainer.sess;
                                        if (s && s.tool) return "Running " + s.tool + (s.summary ? (" — " + s.summary) : "");
                                        if (s && (s.responseText || "") !== "") return islandWin.stripMarkdownPlain(s.responseText);
                                        if (s && s.summary) return s.summary;
                                        return "Zero-idle RAM companion. Click ✦ or press Ask to run Pydantic AI.";
                                    }
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 12
                                    color: Tokens.textSecondary
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    verticalAlignment: Text.AlignVCenter
                                }

                                RowLayout {
                                    spacing: 6

                                    // Quick Ask capsule button
                                    Rectangle {
                                        Layout.preferredHeight: 26
                                        Layout.preferredWidth: askQuickLbl.implicitWidth + 22
                                        radius: 13
                                        color: askQuickM.containsMouse ? Tokens.accentHover : Tokens.accent

                                        Text {
                                            id: askQuickLbl
                                            anchors.centerIn: parent
                                            text: "Ask Sidr"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                            color: Tokens.accentForeground
                                        }

                                        MouseArea {
                                            id: askQuickM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                islandWin.aiWin.expandedView = "prompt";
                                                islandWin.focusPrompt();
                                            }
                                        }
                                    }

                                    // Quick Cancel pill for active background tasks
                                    Rectangle {
                                        visible: islandWin.aiWin.activeBackgroundTaskCount > 0
                                        Layout.preferredHeight: 26
                                        Layout.preferredWidth: bgCancelLbl.implicitWidth + 18
                                        radius: 13
                                        color: bgCancelM.containsMouse ? Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.26) : Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.16)
                                        border.width: 1
                                        border.color: Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.6)

                                        Text {
                                            id: bgCancelLbl
                                            anchors.centerIn: parent
                                            text: "Cancel Task"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: Tokens.danger
                                        }

                                        MouseArea {
                                            id: bgCancelM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: islandWin.aiWin.cancelBackgroundTask("")
                                        }
                                    }
                                }
                            }

                            // Right card: 2-column AgentPillsView
                            Rectangle {
                                Layout.preferredWidth: 214
                                Layout.fillHeight: true
                                radius: 14
                                color: Tokens.hover
                                border.color: Tokens.border
                                border.width: 1

                                GridLayout {
                                    anchors.fill: parent
                                    anchors.margins: 7
                                    columns: 2
                                    rowSpacing: 5
                                    columnSpacing: 5

                                    Repeater {
                                        model: {
                                            const items = [];
                                            const sl = islandWin.aiWin.sessionList || [];
                                            for (let i = 0; i < Math.min(2, sl.length); i++) {
                                                items.push({ kind: "session", sid: sl[i].id, label: sl[i].label || sl[i].id, st: sl[i].state || "idle" });
                                            }
                                            items.push({ kind: "status", sid: "status", label: "Vitals", st: "done" });
                                            items.push({ kind: "clip", sid: "clip", label: "Clipboard", st: "tool" });
                                            return items;
                                        }

                                        delegate: Rectangle {
                                            id: agPill
                                            required property var modelData
                                            readonly property bool selected: agPill.modelData.kind === "session" && agPill.modelData.sid === islandWin.aiWin.activeSessionId
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 10
                                            color: selected
                                                   ? Tokens.hover
                                                   : (agPillM.containsMouse ? Tokens.hover : Tokens.hover)
                                            border.color: selected ? Tokens.border : "transparent"
                                            border.width: 1

                                            RowLayout {
                                                anchors.centerIn: parent
                                                width: parent.width - 12
                                                spacing: 5

                                                Rectangle {
                                                    Layout.preferredWidth: 6
                                                    Layout.preferredHeight: 6
                                                    radius: 3
                                                    color: {
                                                        const st = agPill.modelData.st;
                                                        if (st === "approval") return Tokens.warning;
                                                        if (st === "thinking") return Tokens.accentHover;
                                                        if (st === "tool") return Tokens.accent;
                                                        if (st === "done") return Tokens.success;
                                                        if (st === "error") return Tokens.danger;
                                                        return Tokens.textSecondary;
                                                    }
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: agPill.modelData.label
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    color: Tokens.textPrimary
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            MouseArea {
                                                id: agPillM
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    if (agPill.modelData.kind === "session") {
                                                        islandWin.aiWin.activeSessionId = agPill.modelData.sid;
                                                    } else if (agPill.modelData.kind === "status") {
                                                        islandWin.aiWin.ctxSystemStatus = true;
                                                        islandWin.aiWin.expandedView = "prompt";
                                                        islandWin.aiWin.sendPrompt("system status diagnostics");
                                                    } else if (agPill.modelData.kind === "clip") {
                                                        islandWin.aiWin.ctxClipboard = true;
                                                        islandWin.aiWin.expandedView = "prompt";
                                                        islandWin.aiWin.sendPrompt("Inspect clipboard contents");
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // C. PROMPT VIEW (Sidr Prompt Card with context capsules, persistent multi-turn thread & ↑ button)
                        ColumnLayout {
                            id: promptLayout
                            property bool historyOpen: false
                            anchors.fill: parent
                            visible: !islandContainer.isApproval && islandWin.aiWin.expandedView === "prompt"
                            spacing: 7

                            // Context Chips + History/New/Copy bar
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 5

                                Repeater {
                                    model: [
                                        { id: "win",  label: "Window",    active: islandWin.aiWin.ctxActiveWindow },
                                        { id: "clip", label: "Clipboard", active: islandWin.aiWin.ctxClipboard },
                                        { id: "sys",  label: "Vitals",    active: islandWin.aiWin.ctxSystemStatus }
                                    ]

                                    delegate: Rectangle {
                                        id: cChip
                                        required property var modelData
                                        Layout.preferredHeight: 22
                                        Layout.preferredWidth: cChipRow.implicitWidth + 14
                                        radius: 11
                                        color: cChip.modelData.active ? Tokens.hover : Tokens.hover

                                        RowLayout {
                                            id: cChipRow
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Rectangle {
                                                Layout.preferredWidth: 6
                                                Layout.preferredHeight: 6
                                                radius: 3
                                                color: cChip.modelData.active ? Tokens.accent : Tokens.textSecondary
                                            }

                                            Text {
                                                text: cChip.modelData.label
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 11
                                                color: cChip.modelData.active ? Tokens.textPrimary : Tokens.textSecondary
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (cChip.modelData.id === "win") islandWin.aiWin.ctxActiveWindow = !islandWin.aiWin.ctxActiveWindow;
                                                else if (cChip.modelData.id === "clip") islandWin.aiWin.ctxClipboard = !islandWin.aiWin.ctxClipboard;
                                                else if (cChip.modelData.id === "sys") islandWin.aiWin.ctxSystemStatus = !islandWin.aiWin.ctxSystemStatus;
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                // Saved Conversations Toggle
                                Rectangle {
                                    Layout.preferredHeight: 22
                                    Layout.preferredWidth: histBtnTxt.implicitWidth + 14
                                    radius: 11
                                    color: promptLayout.historyOpen
                                           ? Qt.rgba(0.655, 0.545, 0.980, 0.24)
                                           : (histBtnM.containsMouse ? Tokens.hover : Tokens.hover)

                                    Text {
                                        id: histBtnTxt
                                        anchors.centerIn: parent
                                        text: {
                                            const n = Array.isArray(islandWin.aiWin.conversationList) ? islandWin.aiWin.conversationList.length : 0;
                                            return n > 0 ? ("Chats (" + n + ")") : "Chats";
                                        }
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: promptLayout.historyOpen ? Tokens.accentHover : Tokens.textPrimary
                                    }

                                    MouseArea {
                                        id: histBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            promptLayout.historyOpen = !promptLayout.historyOpen;
                                            if (promptLayout.historyOpen) {
                                                islandWin.aiWin.refreshConversations();
                                            }
                                        }
                                    }
                                }

                                // New Chat Capsule
                                Rectangle {
                                    Layout.preferredHeight: 22
                                    Layout.preferredWidth: newChatTxt.implicitWidth + 14
                                    radius: 11
                                    color: newChatM.containsMouse ? Tokens.hover : Tokens.hover

                                    Text {
                                        id: newChatTxt
                                        anchors.centerIn: parent
                                        text: "+ New"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: Tokens.textPrimary
                                    }

                                    MouseArea {
                                        id: newChatM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            promptLayout.historyOpen = false;
                                            islandWin.aiWin.startNewConversation();
                                        }
                                    }
                                }

                                // Copy last reply
                                Rectangle {
                                    visible: islandContainer.sess && (islandContainer.sess.responseText || "") !== ""
                                    Layout.preferredHeight: 22
                                    Layout.preferredWidth: cpTxt.implicitWidth + 14
                                    radius: 11
                                    color: cpM.containsMouse ? Tokens.hover : Tokens.hover

                                    Text {
                                        id: cpTxt
                                        anchors.centerIn: parent
                                        text: "Copy"
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 11
                                        color: Tokens.textPrimary
                                    }

                                    MouseArea {
                                        id: cpM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const txt = islandContainer.sess ? (islandContainer.sess.responseText || "") : "";
                                            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sidr-ai-copy", txt]);
                                            islandWin.aiWin.showToast("Copied");
                                        }
                                    }
                                }
                            }

                            // Response thread OR Saved Conversations Drawer
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 12
                                color: Tokens.hover
                                clip: true

                                // Saved Conversations List
                                Flickable {
                                    id: histFlick
                                    property real targetScrollY: 0
                                    visible: promptLayout.historyOpen
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    contentWidth: width
                                    contentHeight: histCol.implicitHeight
                                    clip: true
                                    maximumFlickVelocity: 5200
                                    flickDeceleration: 2200
                                    boundsBehavior: Flickable.StopAtBounds

                                    NumberAnimation {
                                        id: histScrollAnim
                                        target: histFlick
                                        property: "contentY"
                                        duration: Tokens.reducedMotion ? 0 : 130
                                        easing.type: Easing.OutCubic
                                    }

                                    WheelHandler {
                                        onWheel: function(event) {
                                            islandWin.applyFastWheelScroll(histFlick, histScrollAnim, event);
                                        }
                                    }

                                    ScrollBar.vertical: ScrollBar {
                                        policy: ScrollBar.AsNeeded
                                        width: 4
                                        contentItem: Rectangle {
                                            radius: 2
                                            color: Tokens.hover
                                        }
                                    }

                                    Column {
                                        id: histCol
                                        width: histFlick.width
                                        spacing: 5

                                        Text {
                                            visible: !Array.isArray(islandWin.aiWin.conversationList) || islandWin.aiWin.conversationList.length === 0
                                            width: histCol.width
                                            text: "No saved conversations yet. Send a message to start saving automatically."
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            color: Tokens.textSecondary
                                            wrapMode: Text.WordWrap
                                        }

                                        Repeater {
                                            model: islandWin.aiWin.conversationList || []

                                            delegate: Rectangle {
                                                id: histRow
                                                required property var modelData
                                                readonly property bool isCur: String(histRow.modelData.id) === String(islandWin.aiWin.activeConversationId)
                                                width: histCol.width
                                                height: 40
                                                radius: 9
                                                color: isCur
                                                       ? Qt.rgba(0.655, 0.545, 0.980, 0.16)
                                                       : (histRowM.containsMouse ? Tokens.hover : Tokens.hover)
                                                border.color: isCur ? Qt.rgba(0.655, 0.545, 0.980, 0.45) : "transparent"
                                                border.width: 1

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 10
                                                    anchors.rightMargin: 8
                                                    spacing: 8

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 1

                                                        Text {
                                                            Layout.fillWidth: true
                                                            text: String(histRow.modelData.title || "Untitled chat")
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 12
                                                            font.weight: isCur ? Font.DemiBold : Font.Medium
                                                            color: Tokens.textPrimary
                                                            elide: Text.ElideRight
                                                        }

                                                        Text {
                                                            Layout.fillWidth: true
                                                            text: String(histRow.modelData.message_count || 0) + " msgs" + (histRow.modelData.preview ? (" · " + islandWin.stripMarkdownPlain(histRow.modelData.preview)) : "")
                                                            font.family: Tokens.fontSans
                                                            font.pixelSize: 10
                                                            color: Tokens.textSecondary
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    Rectangle {
                                                        Layout.preferredWidth: 20
                                                        Layout.preferredHeight: 20
                                                        radius: 10
                                                        color: delConvoM.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.25) : "transparent"

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "×"
                                                            font.pixelSize: 13
                                                            color: delConvoM.containsMouse ? Tokens.danger : Tokens.textSecondary
                                                        }

                                                        MouseArea {
                                                            id: delConvoM
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: islandWin.aiWin.deleteConversation(histRow.modelData.id)
                                                        }
                                                    }
                                                }

                                                MouseArea {
                                                    id: histRowM
                                                    anchors.fill: parent
                                                    anchors.rightMargin: 30
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        promptLayout.historyOpen = false;
                                                        islandWin.aiWin.loadConversation(histRow.modelData.id);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Multi-turn Streaming Thread
                                Flickable {
                                    id: chatFlick
                                    property real targetScrollY: 0
                                    property real _prevContentHeight: 0
                                    visible: !promptLayout.historyOpen
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    contentWidth: width
                                    contentHeight: Math.max(24, chatThreadCol.implicitHeight)
                                    clip: true
                                    maximumFlickVelocity: 5600
                                    flickDeceleration: 2100
                                    boundsBehavior: Flickable.StopAtBounds

                                    NumberAnimation {
                                        id: chatScrollAnim
                                        target: chatFlick
                                        property: "contentY"
                                        duration: Tokens.reducedMotion ? 0 : 130
                                        easing.type: Easing.OutCubic
                                    }

                                    WheelHandler {
                                        onWheel: function(event) {
                                            islandWin.applyFastWheelScroll(chatFlick, chatScrollAnim, event);
                                        }
                                    }

                                    ScrollBar.vertical: ScrollBar {
                                        policy: ScrollBar.AsNeeded
                                        width: 4
                                        contentItem: Rectangle {
                                            radius: 2
                                            color: Tokens.hover
                                        }
                                    }

                                    onContentHeightChanged: {
                                        const oldMax = Math.max(0, chatFlick._prevContentHeight - height);
                                        const nearBottom = chatFlick.contentY >= oldMax - 64;
                                        const streaming = !!(islandContainer.sess && (islandContainer.sess.state === "thinking" || islandContainer.sess.state === "tool"));
                                        chatFlick._prevContentHeight = contentHeight;
                                        if (contentHeight > height && (nearBottom || streaming || chatFlick.contentY <= 1)) {
                                            const endY = contentHeight - height;
                                            chatFlick.targetScrollY = endY;
                                            chatFlick.contentY = endY;
                                        } else if (contentHeight <= height) {
                                            chatFlick.targetScrollY = 0;
                                            chatFlick.contentY = 0;
                                        }
                                    }

                                    Column {
                                        id: chatThreadCol
                                        width: chatFlick.width
                                        spacing: 8

                                        Text {
                                            visible: {
                                                const s = islandContainer.sess;
                                                const hasM = s && Array.isArray(s.messages) && s.messages.length > 0;
                                                const hasS = s && ((s.streamingText || "") !== "" || s.state === "thinking" || s.state === "tool");
                                                return !hasM && !hasS;
                                            }
                                            width: chatThreadCol.width
                                            text: "Ask anything — OmniRoute, Ollama, CodeMode, or desktop tools."
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            color: Tokens.textSecondary
                                            wrapMode: Text.WordWrap
                                        }

                                        Repeater {
                                            model: (islandContainer.sess && Array.isArray(islandContainer.sess.messages))
                                                   ? islandContainer.sess.messages
                                                   : []

                                            delegate: Item {
                                                id: msgWrap
                                                required property var modelData
                                                required property int index
                                                readonly property bool isUser: msgWrap.modelData.role === "user"
                                                width: chatThreadCol.width
                                                implicitHeight: msgWrap.isUser ? userBubble.height : asstEdit.implicitHeight

                                                Rectangle {
                                                    id: userBubble
                                                    visible: msgWrap.isUser
                                                    anchors.right: parent.right
                                                    width: Math.min(parent.width * 0.86, userBubbleTxt.implicitWidth + 20)
                                                    height: userBubbleTxt.implicitHeight + 12
                                                    radius: 11
                                                    color: Qt.rgba(0.655, 0.545, 0.980, 0.18)
                                                    border.color: Qt.rgba(0.655, 0.545, 0.980, 0.28)
                                                    border.width: 1

                                                    Text {
                                                        id: userBubbleTxt
                                                        width: Math.min(msgWrap.width * 0.86 - 20, implicitWidth)
                                                        x: 10
                                                        y: 6
                                                        text: String(msgWrap.modelData.content || "")
                                                        font.family: Tokens.fontSans
                                                        font.pixelSize: 12
                                                        color: Tokens.textPrimary
                                                        wrapMode: Text.WordWrap
                                                    }
                                                }

                                                TextEdit {
                                                    id: asstEdit
                                                    visible: !msgWrap.isUser
                                                    width: parent.width
                                                    readOnly: true
                                                    selectByMouse: true
                                                    wrapMode: TextEdit.WordWrap
                                                    textFormat: TextEdit.RichText
                                                    font.family: Tokens.fontSans
                                                    font.pixelSize: 12
                                                    color: Tokens.textPrimary
                                                    onLinkActivated: function(url) {
                                                        Quickshell.execDetached(["xdg-open", url]);
                                                    }
                                                    text: islandWin.markdownToRichHtml(String(msgWrap.modelData.content || ""))
                                                }
                                            }
                                        }

                                        // Live in-flight stream / thinking indicator
                                        TextEdit {
                                            id: liveStreamEdit
                                            visible: {
                                                const s = islandContainer.sess;
                                                return !!(s && ((s.streamingText || "") !== "" || s.state === "thinking" || s.state === "tool"));
                                            }
                                            width: chatThreadCol.width
                                            readOnly: true
                                            selectByMouse: true
                                            wrapMode: TextEdit.WordWrap
                                            textFormat: (islandContainer.sess && (islandContainer.sess.streamingText || "") !== "")
                                                        ? TextEdit.RichText
                                                        : TextEdit.PlainText
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 12
                                            color: (islandContainer.sess && (islandContainer.sess.streamingText || "") !== "") ? Tokens.textPrimary : Tokens.textSecondary
                                            onLinkActivated: function(url) {
                                                Quickshell.execDetached(["xdg-open", url]);
                                            }
                                            text: {
                                                const s = islandContainer.sess;
                                                if (s && (s.streamingText || "") !== "") return islandWin.markdownToRichHtml(s.streamingText);
                                                if (s && s.state === "tool" && s.tool) return "Running " + s.tool + "…";
                                                return "Thinking on demand via Pydantic AI…";
                                            }
                                        }

                                        VisualResponseCard {
                                            width: chatThreadCol.width
                                            compact: false
                                            configStore: islandWin.aiWin.configStore
                                            visualPayload: (islandContainer.sess && islandContainer.sess.latestVisual) ? islandContainer.sess.latestVisual : null
                                            onExportRequested: function(fmt, payloadObj) {
                                                islandWin.aiWin.exportVisual(fmt, payloadObj);
                                            }
                                        }

                                        // Subtle "Was this right?" feedback bar
                                        RowLayout {
                                            visible: !!(islandContainer.sess && islandContainer.sess.state === "done" && String(islandContainer.sess.responseText || "").trim() !== "")
                                            spacing: 6
                                            Text {
                                                text: "Was this right?"
                                                font.family: Tokens.fontSans
                                                font.pixelSize: 10
                                                color: Tokens.subtext0
                                            }
                                            Rectangle {
                                                implicitHeight: 20
                                                implicitWidth: 26
                                                radius: 6
                                                color: islandWin.lastFeedbackVote === "good" ? Qt.rgba(Tokens.green.r, Tokens.green.g, Tokens.green.b, 0.25) : Tokens.hover
                                                border.width: 1
                                                border.color: islandWin.lastFeedbackVote === "good" ? Tokens.green : "transparent"
                                                Text { anchors.centerIn: parent; text: "👍"; font.pixelSize: 10 }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        islandWin.lastFeedbackVote = "good";
                                                        Quickshell.execDetached([islandWin.aiWin.sidrBin, "feedback", "--good", "--conversation", String(islandWin.aiWin.activeConversationId || "")]);
                                                    }
                                                }
                                            }
                                            Rectangle {
                                                implicitHeight: 20
                                                implicitWidth: 26
                                                radius: 6
                                                color: islandWin.lastFeedbackVote === "bad" ? Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.25) : Tokens.hover
                                                border.width: 1
                                                border.color: islandWin.lastFeedbackVote === "bad" ? Tokens.red : "transparent"
                                                Text { anchors.centerIn: parent; text: "👎"; font.pixelSize: 10 }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        islandWin.lastFeedbackVote = "bad";
                                                        Quickshell.execDetached([islandWin.aiWin.sidrBin, "feedback", "--bad", "--conversation", String(islandWin.aiWin.activeConversationId || "")]);
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Sidr Input Field + Circular ↑ Button
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                radius: 12
                                color: Tokens.hover
                                border.color: promptInput.activeFocus ? Tokens.border : "transparent"
                                border.width: 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 6
                                    spacing: 8

                                    TextInput {
                                        id: promptInput
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        verticalAlignment: Text.AlignVCenter
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 13
                                        color: Tokens.textPrimary
                                        clip: true

                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            visible: promptInput.text === ""
                                            text: "Ask me anything…"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 13
                                            color: Tokens.textSecondary
                                            elide: Text.ElideRight
                                        }

                                        Keys.onReturnPressed: islandWin.aiWin.sendPrompt()
                                        Keys.onEnterPressed: islandWin.aiWin.sendPrompt()
                                        Keys.onEscapePressed: islandWin.aiWin.expanded = false
                                    }

                                    Binding {
                                        target: islandWin.aiWin
                                        property: "userTyping"
                                        value: islandWin.aiWin.expanded
                                               && islandWin.aiWin.expandedView === "prompt"
                                               && promptInput.activeFocus
                                               && promptInput.text.trim() !== ""
                                    }

                                    // Circular Bright White Send Button (↑)
                                    Rectangle {
                                        readonly property bool canSend: promptInput.text.trim() !== ""
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 24
                                        radius: 12
                                        color: canSend ? Tokens.accent : Tokens.hover

                                        Text {
                                            anchors.centerIn: parent
                                            text: "↑"
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 13
                                            font.weight: Font.Bold
                                            color: parent.canSend ? Tokens.accentForeground : Tokens.textSecondary
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: islandWin.aiWin.sendPrompt()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
