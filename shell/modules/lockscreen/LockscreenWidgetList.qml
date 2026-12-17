pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import "./compat"

Rectangle {
    id: panel

    required property var widgets
    required property string selection
    required property real topLimit
    property bool dockRight: false
    signal selected(string key)
    signal reordered(var order)

    readonly property int rowStep: 36
    readonly property var order: widgets.map(widget => widget.key)
    property var previewOrder: []
    property string draggingKey: ""
    property real draggedY: 0
    property point panelPosition: Qt.point(-1, -1)

    width: Math.min(216, Math.max(0, parent.width - 24))
    height: 49 + widgets.length * rowStep
    x: panelPosition.x < 0 ? (dockRight ? parent.width - width - 12 : 12)
        : Math.max(0, Math.min(parent.width - width, panelPosition.x))
    y: panelPosition.y < 0 ? topLimit : Math.max(topLimit, Math.min(parent.height - height, panelPosition.y))
    radius: 12
    color: Colors.surfaceContainerLow
    border.color: Colors.outlineVariant

    function icon(key) {
        return ({
            clock: Icons.clock, media: Icons.play, login: Icons.lock, visualizer: Icons.waveform,
            mondClock: Icons.clock, mondMedia: Icons.player, mondWeather: "󰖐", mondTrash: "󰆴",
            "shortcut:poweroff": Icons.shutdown, "shortcut:reboot": Icons.reboot
        })[key] ?? Icons.squaresFour;
    }

    function moveKey(keys, key, to) {
        const result = keys.slice();
        const from = result.indexOf(key);
        if (from >= 0 && to >= 0 && to < result.length)
            result.splice(to, 0, result.splice(from, 1)[0]);
        return result;
    }

    function beginRow(key, y) {
        draggingKey = key;
        draggedY = y;
        previewOrder = order.slice();
    }

    function dragRow(y) {
        const maximum = Math.max(0, (order.length - 1) * rowStep);
        draggedY = Math.max(0, Math.min(maximum, y));
        const to = Math.round(draggedY / rowStep);
        if (previewOrder.indexOf(draggingKey) !== to)
            previewOrder = moveKey(previewOrder, draggingKey, to);
    }

    function finishRow(commit = true) {
        if (!draggingKey)
            return;
        if (commit)
            reordered(previewOrder);
        draggingKey = "";
        previewOrder = [];
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
    }

    Item {
        id: header
        objectName: "layersPanelHeader"
        x: 10
        width: parent.width - 20
        height: 40
        Accessible.name: "Move layers panel"
        ToolTip.text: "Drag to move this panel. Top rows appear in front."
        ToolTip.delay: 550
        ToolTip.visible: headerHover.hovered && !panelDrag.active

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            text: "Layers"
            font.family: Config.theme.font
            font.pixelSize: 14
            font.weight: Font.DemiBold
            color: Colors.overSurface
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            text: Icons.arrowsOutCardinal
            font.family: Icons.font
            font.pixelSize: 17
            color: headerHover.hovered || panelDrag.active ? Colors.overSurface : Colors.overSurfaceVariant
        }

        HoverHandler {
            id: headerHover
            cursorShape: panelDrag.active ? Qt.ClosedHandCursor : Qt.SizeAllCursor
        }

        DragHandler {
            id: panelDrag
            target: null
            property point origin
            onActiveChanged: if (active) origin = Qt.point(panel.x, panel.y)
            onActiveTranslationChanged: if (active) {
                panel.panelPosition = Qt.point(
                    Math.max(0, Math.min(panel.parent.width - panel.width, origin.x + activeTranslation.x)),
                    Math.max(panel.topLimit, Math.min(panel.parent.height - panel.height, origin.y + activeTranslation.y)));
            }
        }
    }

    Rectangle {
        x: 10
        y: header.height
        width: parent.width - 20
        height: 1
        color: Colors.outlineVariant
        opacity: 0.65
    }

    Item {
        id: rows
        x: 6
        y: 44
        width: parent.width - 12
        height: panel.widgets.length * panel.rowStep

        Repeater {
            model: panel.widgets

            delegate: Item {
                id: row
                required property var modelData
                readonly property string key: modelData.key
                readonly property bool chosen: panel.selection === key
                readonly property bool dragging: panel.draggingKey === key
                readonly property var currentOrder: panel.previewOrder.length ? panel.previewOrder : panel.order
                width: rows.width
                height: panel.rowStep - 3
                z: dragging ? 1 : 0
                y: dragging ? panel.draggedY : currentOrder.indexOf(key) * panel.rowStep

                Behavior on y {
                    enabled: !row.dragging && Config.animDuration > 0
                    NumberAnimation { duration: 125; easing.type: Easing.OutCubic }
                }

                Basic.Button {
                    id: selectButton
                    anchors.fill: parent
                    hoverEnabled: true
                    leftPadding: 8
                    rightPadding: grip.width + 5
                    text: row.modelData.title
                    font.family: Config.theme.font
                    font.pixelSize: 13
                    Accessible.checkable: true
                    Accessible.checked: row.chosen
                    onClicked: panel.selected(row.key)
                    Keys.onPressed: event => {
                        if (!(event.modifiers & Qt.AltModifier) || ![Qt.Key_Up, Qt.Key_Down].includes(event.key))
                            return;
                        const direction = event.key === Qt.Key_Up ? -1 : 1;
                        panel.reordered(panel.moveKey(panel.order, row.key, panel.order.indexOf(row.key) + direction));
                        event.accepted = true;
                    }

                    background: Rectangle {
                        radius: 7
                        color: row.dragging || row.chosen ? Colors.secondaryContainer
                            : selectButton.hovered || gripHover.hovered ? Colors.surfaceContainerHigh : "transparent"
                        border.width: selectButton.visualFocus ? 1 : 0
                        border.color: Colors.outline
                    }

                    contentItem: RowLayout {
                        spacing: 8
                        Text {
                            text: panel.icon(row.key)
                            font.family: Icons.font
                            font.pixelSize: 15
                            color: row.chosen || row.dragging ? Colors.overSecondaryContainer : Colors.overSurfaceVariant
                            Accessible.ignored: true
                        }
                        Text {
                            Layout.fillWidth: true
                            text: selectButton.text
                            font: selectButton.font
                            elide: Text.ElideRight
                            color: row.chosen || row.dragging ? Colors.overSecondaryContainer : Colors.overSurface
                        }
                    }
                }

                Item {
                    id: grip
                    objectName: "layerReorderGrip"
                    anchors.right: parent.right
                    width: 32
                    height: parent.height
                    ToolTip.text: "Drag to change the stacking order."
                    ToolTip.delay: 550
                    ToolTip.visible: gripHover.hovered && !row.dragging

                    Column {
                        anchors.centerIn: parent
                        spacing: 3
                        Repeater {
                            model: 2
                            Rectangle {
                                width: 12
                                height: 2
                                radius: 1
                                color: row.chosen || row.dragging ? Colors.overSecondaryContainer : Colors.overSurfaceVariant
                                opacity: gripHover.hovered || row.dragging ? 1 : 0.72
                            }
                        }
                    }

                    HoverHandler {
                        id: gripHover
                        cursorShape: row.dragging ? Qt.ClosedHandCursor : Qt.SizeVerCursor
                    }

                    DragHandler {
                        target: null
                        xAxis.enabled: false
                        property real origin
                        onActiveChanged: {
                            if (active) {
                                origin = row.y;
                                panel.beginRow(row.key, origin);
                            } else if (panel.draggingKey === row.key) {
                                panel.finishRow();
                            }
                        }
                        onActiveTranslationChanged: if (active) panel.dragRow(origin + activeTranslation.y)
                        onCanceled: panel.finishRow(false)
                    }
                }
            }
        }
    }
}
