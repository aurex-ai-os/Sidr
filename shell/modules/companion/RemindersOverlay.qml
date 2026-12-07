pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"

// Top-right frosted commitment/focus reminder cards with Snooze 15m & Dismiss controls
PanelWindow {
    id: remWin

    property var items: [] // [{ id, title, detail, kind: "reminder" | "focus" }]
    property var _snoozedQueue: [] // [{ dueMs, item }]

    function pushReminder(obj) {
        const arr = (remWin.items || []).slice();
        arr.push(obj);
        remWin.items = arr.slice(-4);
    }

    function dismissAt(idx) {
        const arr = [];
        for (let i = 0; i < (remWin.items || []).length; i++) {
            if (i !== idx) arr.push(remWin.items[i]);
        }
        remWin.items = arr;
    }

    function snoozeAt(idx, minutes) {
        const list = remWin.items || [];
        if (idx < 0 || idx >= list.length) return;
        const item = list[idx];
        remWin.dismissAt(idx);
        const mins = Math.max(1, Number(minutes || 15));
        const q = (remWin._snoozedQueue || []).slice();
        q.push({ dueMs: Date.now() + mins * 60000, item: item });
        remWin._snoozedQueue = q;
    }

    Timer {
        id: snoozeWakeTimer
        interval: 15000
        repeat: true
        running: (remWin._snoozedQueue || []).length > 0
        onTriggered: {
            const now = Date.now();
            const q = remWin._snoozedQueue || [];
            const keep = [];
            for (let i = 0; i < q.length; i++) {
                const entry = q[i];
                if (entry && entry.dueMs <= now) {
                    remWin.pushReminder(entry.item);
                } else if (entry) {
                    keep.push(entry);
                }
            }
            remWin._snoozedQueue = keep;
        }
    }

    visible: (items || []).length > 0
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        right: true
    }
    margins.top: 54
    margins.right: 18
    implicitWidth: 320
    implicitHeight: remCol.implicitHeight

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sidr-reminders-overlay"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    ColumnLayout {
        id: remCol
        width: remWin.implicitWidth
        spacing: 8

        Repeater {
            model: remWin.items || []
            delegate: Rectangle {
                id: remCard
                required property var modelData
                required property int index
                readonly property bool isFocus: String(modelData.kind || "") === "focus"

                Layout.fillWidth: true
                implicitHeight: cardInner.implicitHeight + 18
                radius: 14
                color: Tokens.glassElevated
                border.width: 1
                border.color: isFocus ? Tokens.yellow : Tokens.accentMauve

                ColumnLayout {
                    id: cardInner
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: String(remCard.modelData.title || "Reminder")
                            font.family: Tokens.fontSans
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            color: Tokens.text
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            implicitWidth: snzTxt.implicitWidth + 10
                            implicitHeight: 18
                            radius: 6
                            color: Qt.rgba(1, 1, 1, 0.08)
                            Text {
                                id: snzTxt
                                anchors.centerIn: parent
                                text: "Snooze 15m"
                                font.family: Tokens.fontSans
                                font.pixelSize: 9
                                color: Tokens.subtext1
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: remWin.snoozeAt(remCard.index, 15)
                            }
                        }
                        Text {
                            text: "✕"
                            font.pixelSize: 11
                            color: Tokens.subtext0
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: remWin.dismissAt(remCard.index)
                            }
                        }
                    }

                    Text {
                        visible: String(remCard.modelData.detail || "") !== ""
                        Layout.fillWidth: true
                        text: String(remCard.modelData.detail || "")
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.subtext1
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
