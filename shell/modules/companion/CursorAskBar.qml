pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../themes"
import "../dock"

// Frosted glass Cursor Ask Bar featuring Sidr's single Mochi avatar, Lite toggle, Voice & Ask input
PanelWindow {
    id: askBarWin

    property var configStore: null
    property bool open: false
    property string replyText: ""
    property bool busy: false
    property bool liteActive: configStore ? configStore.aiLiteMode : false
    property string sidrBin: Tokens.repoRoot + "/scripts/sidr"
    property string _buf: ""
    property string lastSubmittedPrompt: ""
    property bool approvalPending: false

    signal requestPenLasso()
    signal screenAnnotationRequested(var payload)
    signal openInDockRequested(string promptText)

    visible: open
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-cursor-ask-bar"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    mask: Region { item: cardWrap }

    onOpenChanged: {
        if (open) {
            Qt.callLater(function() { inputBox.forceActiveFocus(); });
        }
    }

    Process {
        id: askProc
        stdout: SplitParser {
            onRead: function(line) {
                if (!line || !line.trim()) return;
                try {
                    const obj = JSON.parse(line);
                    if (obj.type === "chunk" && obj.text) {
                        askBarWin._buf += String(obj.text);
                        askBarWin.replyText = askBarWin._buf;
                    } else if (obj.type === "tool_call") {
                        const toolNote = "[Tool: " + String(obj.tool || "working") + (obj.summary ? (" — " + String(obj.summary)) : "") + "]";
                        if (askBarWin._buf === "") {
                            askBarWin.replyText = toolNote;
                        }
                    } else if (obj.type === "approval_required") {
                        askBarWin.approvalPending = true;
                        askBarWin.busy = false;
                        const summary = String(obj.summary || obj.tool || "Action requires approval");
                        askBarWin.replyText = (askBarWin._buf ? (askBarWin._buf + "\n\n") : "")
                                              + "[Approval Required] " + summary + "\nOpen Dock AI to approve or deny.";
                    } else if (obj.type === "visual.rendered") {
                        const alt = (obj.payload && obj.payload.alt_text) ? String(obj.payload.alt_text) : "Visual card ready in Dock AI.";
                        if (askBarWin._buf === "") {
                            askBarWin.replyText = alt;
                        }
                    } else if (obj.type === "screen.annotation" || obj.type === "screen.annotate" || obj.type === "screen.clear" || obj.type === "screen.pen") {
                        askBarWin.screenAnnotationRequested(obj);
                    } else if (obj.type === "done") {
                        askBarWin.busy = false;
                        if (obj.text && askBarWin._buf === "") {
                            askBarWin.replyText = String(obj.text);
                        }
                    } else if (obj.type === "error") {
                        askBarWin.busy = false;
                        askBarWin.replyText = String(obj.message || "Request failed");
                    }
                } catch (e) {}
            }
        }
        onExited: function() {
            askBarWin.busy = false;
        }
    }

    function submitQuery() {
        const q = inputBox.text.trim();
        if (!q || askBarWin.busy) return;
        askBarWin.busy = true;
        askBarWin.approvalPending = false;
        askBarWin.lastSubmittedPrompt = q;
        askBarWin._buf = "";
        askBarWin.replyText = "Thinking...";
        const cmd = [askBarWin.sidrBin, "ask", "--prompt", q];
        if (askBarWin.configStore) {
            if (askBarWin.configStore.aiProvider && askBarWin.configStore.aiProvider !== "") {
                cmd.push("--provider", askBarWin.configStore.aiProvider);
            }
            if (askBarWin.configStore.aiModel && askBarWin.configStore.aiModel.trim() !== "") {
                cmd.push("--model", askBarWin.configStore.aiModel.trim());
            }
            if (askBarWin.configStore.aiApprovalStrictness && askBarWin.configStore.aiApprovalStrictness !== "") {
                cmd.push("--strictness", askBarWin.configStore.aiApprovalStrictness);
            }
            if (askBarWin.configStore.aiMemoryPaused) {
                cmd.push("--memory-paused");
            }
        }
        if (askBarWin.liteActive) cmd.push("--lite");
        askProc.command = cmd;
        askProc.running = false;
        askProc.running = true;
        inputBox.text = "";
    }

    MouseArea {
        anchors.fill: parent
        onClicked: askBarWin.open = false
    }

    Rectangle {
        id: cardWrap
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: -40
        width: Math.min(620, parent.width - 48)
        height: mainCol.implicitHeight + 24
        radius: 18
        color: Tokens.glassElevated
        border.width: 1
        border.color: inputBox.activeFocus ? Tokens.accentMauve : Tokens.rimSubtle

        Keys.onEscapePressed: askBarWin.open = false

        ColumnLayout {
            id: mainCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                AiBuddyAvatar {
                    buddySize: 34
                    companionSize: "cursor"
                    stateName: askBarWin.busy ? "thinking" : (askBarWin.replyText !== "" ? "done" : "idle")
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    radius: 10
                    color: Tokens.surface0
                    border.width: 1
                    border.color: inputBox.activeFocus ? Tokens.accentMauve : Tokens.rimSubtle

                    TextInput {
                        id: inputBox
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: Text.AlignVCenter
                        font.family: Tokens.fontSans
                        font.pixelSize: 13
                        color: Tokens.text
                        clip: true

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: inputBox.text === ""
                            text: "Ask Sidr anything (Enter to send, Esc to close)…"
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            color: Tokens.subtext0
                            elide: Text.ElideRight
                        }

                        Keys.onReturnPressed: askBarWin.submitQuery()
                        Keys.onEnterPressed: askBarWin.submitQuery()
                        Keys.onEscapePressed: askBarWin.open = false
                    }
                }

                // Lite 12k budget toggle pill
                Rectangle {
                    implicitWidth: liteLbl.implicitWidth + 14
                    Layout.preferredHeight: 28
                    radius: 8
                    color: askBarWin.liteActive ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.25) : Tokens.surface0
                    border.width: 1
                    border.color: askBarWin.liteActive ? Tokens.accentMauve : Tokens.rimSubtle
                    Text {
                        id: liteLbl
                        anchors.centerIn: parent
                        text: "Lite"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: askBarWin.liteActive ? Tokens.mauve : Tokens.subtext0
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: askBarWin.liteActive = !askBarWin.liteActive
                    }
                }

                // Open in Dock AI button
                Rectangle {
                    visible: askBarWin.approvalPending || askBarWin.replyText !== ""
                    implicitWidth: dockBtnLbl.implicitWidth + 12
                    Layout.preferredHeight: 28
                    radius: 8
                    color: Tokens.surface0
                    border.width: 1
                    border.color: askBarWin.approvalPending ? Tokens.yellow : Tokens.rimSubtle
                    Text {
                        id: dockBtnLbl
                        anchors.centerIn: parent
                        text: askBarWin.approvalPending ? "Review" : "Dock"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: askBarWin.approvalPending ? Tokens.yellow : Tokens.subtext1
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: askBarWin.openInDockRequested(askBarWin.lastSubmittedPrompt)
                    }
                }

                // Pen Lasso Screen Button
                Rectangle {
                    implicitWidth: 28
                    Layout.preferredHeight: 28
                    radius: 8
                    color: Tokens.surface0
                    border.width: 1
                    border.color: Tokens.rimSubtle
                    Text { anchors.centerIn: parent; text: "✎"; font.pixelSize: 12; color: Tokens.teal }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            askBarWin.open = false;
                            askBarWin.requestPenLasso();
                        }
                    }
                }
            }

            Rectangle {
                visible: askBarWin.replyText !== ""
                Layout.fillWidth: true
                implicitHeight: Math.min(260, replyEdit.implicitHeight + 16)
                radius: 10
                color: Tokens.glassRecessed
                border.width: 1
                border.color: Tokens.rimSubtle
                clip: true

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 8
                    contentHeight: replyEdit.implicitHeight
                    clip: true
                    TextEdit {
                        id: replyEdit
                        width: parent.width
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.WordWrap
                        text: askBarWin.replyText
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: Tokens.text
                    }
                }
            }
        }
    }
}
