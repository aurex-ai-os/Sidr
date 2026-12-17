pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"

Item {
    id: wrap

    required property string widgetId
    required property string title
    property bool editMode: false
    property bool snapToGrid: true
    property int gridSize: 16
    property real boundsWidth: 1920
    property real boundsHeight: 1080
    property real minWidgetWidth: 220
    property real maxWidgetWidth: 640
    property real defaultHeight: 140
    property string sizePreset: "medium" // "compact" | "medium" | "expanded"
    property real customWidth: 0
    property real customHeight: 0
    property bool frameless: false
    property bool showFramelessToggle: false
    property real compactWidth: 264
    property real mediumWidth: 316
    property real expandedWidth: 388

    default property alias content: contentSlot.data

    signal geometryCommitted(string id, real nx, real ny, real nw, real nh, string preset)
    signal disableRequested(string id)
    signal toggleFramelessRequested(string id)
    signal editModeRequested()
    signal resetLayoutRequested()
    signal contextMenuRequested(string id, real gx, real gy)

    readonly property real presetWidth: wrap.sizePreset === "compact" ? wrap.compactWidth : (wrap.sizePreset === "expanded" ? wrap.expandedWidth : wrap.mediumWidth)
    readonly property real targetWidth: wrap.customWidth > 0 ? Math.max(wrap.minWidgetWidth, Math.min(wrap.maxWidgetWidth, wrap.customWidth)) : wrap.presetWidth
    readonly property real naturalContentHeight: contentSlot.childrenRect.height > 0 ? contentSlot.childrenRect.height : wrap.defaultHeight

    width: wrap.targetWidth
    height: wrap.customHeight > 0 ? Math.max(88, wrap.customHeight) : wrap.naturalContentHeight

    function clampX(rawX) {
        const maxX = Math.max(12, wrap.boundsWidth - wrap.width - 12);
        let nx = Math.max(12, Math.min(maxX, rawX));
        if (wrap.snapToGrid && wrap.gridSize > 1) {
            nx = Math.round(nx / wrap.gridSize) * wrap.gridSize;
            nx = Math.max(12, Math.min(maxX, nx));
        }
        return Math.round(nx);
    }

    function clampY(rawY) {
        const minY = 48;
        const maxY = Math.max(minY, wrap.boundsHeight - wrap.height - 76);
        let ny = Math.max(minY, Math.min(maxY, rawY));
        if (wrap.snapToGrid && wrap.gridSize > 1) {
            ny = Math.round(ny / wrap.gridSize) * wrap.gridSize;
            ny = Math.max(minY, Math.min(maxY, ny));
        }
        return Math.round(ny);
    }

    Item {
        id: contentSlot
        anchors.fill: parent
        clip: !wrap.frameless
    }

    // Normal state right-click listener for per-widget context menu
    MouseArea {
        anchors.fill: parent
        z: 5
        acceptedButtons: Qt.RightButton
        propagateComposedEvents: true
        visible: !wrap.editMode
        onClicked: function(mouse) {
            const p = wrap.mapToItem(null, mouse.x, mouse.y);
            wrap.contextMenuRequested(wrap.widgetId, p.x, p.y);
            mouse.accepted = true;
        }
    }

    // Edit-mode Liquid Glass frame, drag handle, preset pills & corner resize grip
    Rectangle {
        id: editFrame
        anchors.fill: parent
        anchors.margins: -4
        z: 10
        visible: wrap.editMode
        radius: 24
        color: dragArea.pressed ? Qt.rgba(0.796, 0.651, 0.969, 0.10) : Qt.rgba(0.118, 0.118, 0.180, 0.24)
        border.width: 1.5
        border.color: dragArea.pressed || resizeArea.pressed ? Tokens.accentMauve : Qt.rgba(0.796, 0.651, 0.969, 0.55)

        // Full-widget drag area during Edit Mode
        MouseArea {
            id: dragArea
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property real startGlobalX: 0
            property real startGlobalY: 0
            property real origX: 0
            property real origY: 0

            onPressed: function(mouse) {
                if (mouse.button === Qt.RightButton) {
                    const p = wrap.mapToItem(null, mouse.x, mouse.y);
                    wrap.contextMenuRequested(wrap.widgetId, p.x, p.y);
                    return;
                }
                const gp = dragArea.mapToItem(null, mouse.x, mouse.y);
                dragArea.startGlobalX = gp.x;
                dragArea.startGlobalY = gp.y;
                dragArea.origX = wrap.x;
                dragArea.origY = wrap.y;
            }
            onPositionChanged: function(mouse) {
                if (!(mouse.buttons & Qt.LeftButton)) return;
                const gp = dragArea.mapToItem(null, mouse.x, mouse.y);
                wrap.x = wrap.clampX(dragArea.origX + (gp.x - dragArea.startGlobalX));
                wrap.y = wrap.clampY(dragArea.origY + (gp.y - dragArea.startGlobalY));
            }
            onReleased: function(mouse) {
                if (mouse.button === Qt.LeftButton) {
                    wrap.geometryCommitted(wrap.widgetId, wrap.x, wrap.y, wrap.customWidth, wrap.customHeight, wrap.sizePreset);
                }
            }
        }

        // Top Liquid Glass Edit Pill Bar
        StyledRect {
            id: editBar
            variant: "popup"
            radius: 14
            height: 28
            width: Math.min(parent.width - 12, editRow.implicitWidth + 14)
            anchors.top: parent.top
            anchors.topMargin: -14
            anchors.horizontalCenter: parent.horizontalCenter
            z: 20

            RowLayout {
                id: editRow
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 6
                spacing: 4

                Text {
                    text: wrap.title
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: Tokens.text
                    elide: Text.ElideRight
                    Layout.maximumWidth: 90
                }

                Repeater {
                    model: [
                        { id: "compact", label: "S" },
                        { id: "medium", label: "M" },
                        { id: "expanded", label: "L" }
                    ]

                    delegate: Rectangle {
                        id: sizePill
                        required property var modelData
                        readonly property bool active: wrap.sizePreset === sizePill.modelData.id && wrap.customWidth === 0
                        implicitWidth: 20
                        implicitHeight: 18
                        radius: 6
                        color: sizePill.active ? Tokens.accentBlue : (sizeM.containsMouse ? Tokens.hover : Tokens.hover)

                        Text {
                            anchors.centerIn: parent
                            text: sizePill.modelData.label
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: sizePill.active ? Tokens.accentText : Tokens.subtext1
                        }

                        MouseArea {
                            id: sizeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                wrap.sizePreset = sizePill.modelData.id;
                                wrap.customWidth = 0;
                                wrap.customHeight = 0;
                                wrap.x = wrap.clampX(wrap.x);
                                wrap.y = wrap.clampY(wrap.y);
                                wrap.geometryCommitted(wrap.widgetId, wrap.x, wrap.y, 0, 0, wrap.sizePreset);
                            }
                        }
                    }
                }

                Rectangle {
                    visible: wrap.showFramelessToggle
                    implicitWidth: frameTxt.implicitWidth + 10
                    implicitHeight: 18
                    radius: 6
                    color: wrap.frameless ? Tokens.accentMauve : Tokens.hover

                    Text {
                        id: frameTxt
                        anchors.centerIn: parent
                        text: wrap.frameless ? "Flat" : "Card"
                        font.family: Tokens.fontMono
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        color: wrap.frameless ? Tokens.accentText : Tokens.subtext1
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: wrap.toggleFramelessRequested(wrap.widgetId)
                    }
                }

                Rectangle {
                    implicitWidth: 18
                    implicitHeight: 18
                    radius: 9
                    color: closeM.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.32) : Tokens.hover

                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        font.weight: Font.Bold
                        color: closeM.containsMouse ? Tokens.danger : Tokens.subtext1
                    }

                    MouseArea {
                        id: closeM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: wrap.disableRequested(wrap.widgetId)
                    }
                }
            }
        }

        // Bottom-right corner resize handle
        Rectangle {
            width: 18
            height: 18
            radius: 9
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 2
            z: 22
            color: resizeArea.containsMouse || resizeArea.pressed ? Tokens.accentMauve : Tokens.hover
            border.width: 1
            border.color: Tokens.rimHighlight

            Text {
                anchors.centerIn: parent
                text: "↘"
                font.family: Tokens.fontMono
                font.pixelSize: 10
                font.weight: Font.Bold
                color: resizeArea.containsMouse || resizeArea.pressed ? Tokens.accentText : Tokens.text
            }

            MouseArea {
                id: resizeArea
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.SizeFDiagCursor
                property real startGlobalX: 0
                property real startGlobalY: 0
                property real origW: 316
                property real origH: 140

                onPressed: function(mouse) {
                    const gp = resizeArea.mapToItem(null, mouse.x, mouse.y);
                    resizeArea.startGlobalX = gp.x;
                    resizeArea.startGlobalY = gp.y;
                    resizeArea.origW = wrap.width;
                    resizeArea.origH = wrap.height;
                }
                onPositionChanged: function(mouse) {
                    if (!(mouse.buttons & Qt.LeftButton)) return;
                    const gp = resizeArea.mapToItem(null, mouse.x, mouse.y);
                    const rawW = resizeArea.origW + (gp.x - resizeArea.startGlobalX);
                    const rawH = resizeArea.origH + (gp.y - resizeArea.startGlobalY);
                    wrap.customWidth = Math.round(Math.max(wrap.minWidgetWidth, Math.min(wrap.maxWidgetWidth, rawW)));
                    wrap.customHeight = Math.round(Math.max(88, Math.min(520, rawH)));
                }
                onReleased: function() {
                    const snapW = wrap.customWidth;
                    const midLow = (wrap.compactWidth + wrap.mediumWidth) * 0.5;
                    const midHigh = (wrap.mediumWidth + wrap.expandedWidth) * 0.5;
                    wrap.sizePreset = snapW <= midLow ? "compact" : (snapW >= midHigh ? "expanded" : "medium");
                    wrap.geometryCommitted(wrap.widgetId, wrap.x, wrap.y, wrap.customWidth, wrap.customHeight, wrap.sizePreset);
                }
            }
        }
    }
}
