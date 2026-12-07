pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../visual"

Rectangle {
    id: cardRoot

    property var visualPayload: null
    property bool compact: false
    property var configStore: null
    property bool reducedMotion: Tokens.reducedMotion || (configStore ? (configStore.reducedMotion || configStore.potatoMode) : false)
    property int focusedBlockIndex: 0

    signal exportRequested(string format, var payload)
    signal expandRequested()

    readonly property bool hasPayload: !!(visualPayload && typeof visualPayload === "object" && Array.isArray(visualPayload.blocks) && visualPayload.blocks.length > 0)
    readonly property bool useLight: !!(visualPayload && visualPayload.theme_hint === "light")
    readonly property color surfaceBg: useLight ? "#FFFFFF" : Qt.rgba(Tokens.mantle.r, Tokens.mantle.g, Tokens.mantle.b, 0.92)
    readonly property color tileBg: useLight ? "#F3F4F6" : Tokens.hover
    readonly property color borderClr: useLight ? "#D1D5DB" : Tokens.borderSubtle
    readonly property color textClr: useLight ? "#111827" : Tokens.text
    readonly property color subtextClr: useLight ? "#4B5563" : Tokens.subtext0
    readonly property string titleStr: hasPayload ? String(visualPayload.title || "Visual Card") : ""
    readonly property string summaryStr: hasPayload ? String(visualPayload.summary || "") : ""
    readonly property string altStr: hasPayload ? String(visualPayload.alt_text || titleStr) : ""

    function statusColor(statusStr) {
        const s = String(statusStr || "normal").toLowerCase();
        if (s === "good" || s === "done" || s === "completed") return Tokens.green;
        if (s === "warn" || s === "warning" || s === "in_progress" || s === "active") return Tokens.yellow;
        if (s === "critical" || s === "failed" || s === "blocked" || s === "error") return Tokens.red;
        return Tokens.accentMauve;
    }

    function maxChartVal(points) {
        let m = 1.0;
        if (!Array.isArray(points)) return m;
        for (let i = 0; i < points.length; i++) {
            const v = Math.abs(Number(points[i].value || 0));
            if (v > m) m = v;
        }
        return m;
    }

    visible: hasPayload
    implicitHeight: hasPayload ? (compact ? compactCol.implicitHeight + 16 : expandedCol.implicitHeight + 20) : 0
    radius: 12
    color: surfaceBg
    border.width: activeFocus ? 2 : 1
    border.color: activeFocus ? Tokens.accentMauve : borderClr
    activeFocusOnTab: true

    Accessible.role: Accessible.Grouping
    Accessible.name: titleStr
    Accessible.description: altStr

    Behavior on implicitHeight {
        enabled: !cardRoot.reducedMotion
        NumberAnimation { duration: cardRoot.reducedMotion ? 0 : 120; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: function(ev) {
        const blocks = cardRoot.hasPayload ? cardRoot.visualPayload.blocks : [];
        if (ev.key === Qt.Key_Down || ev.key === Qt.Key_Right) {
            if (blocks.length > 0) {
                cardRoot.focusedBlockIndex = (cardRoot.focusedBlockIndex + 1) % blocks.length;
                ev.accepted = true;
            }
        } else if (ev.key === Qt.Key_Up || ev.key === Qt.Key_Left) {
            if (blocks.length > 0) {
                cardRoot.focusedBlockIndex = (cardRoot.focusedBlockIndex + blocks.length - 1) % blocks.length;
                ev.accepted = true;
            }
        } else if (ev.key === Qt.Key_M) {
            cardRoot.exportRequested("markdown", cardRoot.visualPayload);
            ev.accepted = true;
        } else if (ev.key === Qt.Key_S) {
            cardRoot.exportRequested("svg", cardRoot.visualPayload);
            ev.accepted = true;
        } else if (cardRoot.compact && (ev.key === Qt.Key_Return || ev.key === Qt.Key_Space)) {
            cardRoot.expandRequested();
            ev.accepted = true;
        }
    }

    // Compact Mode: Slim Summary Card for Pill / Overview
    ColumnLayout {
        id: compactCol
        visible: cardRoot.compact && cardRoot.hasPayload
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 8
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                Layout.preferredWidth: 7
                Layout.preferredHeight: 7
                radius: 3.5
                color: Tokens.accentMauve
            }

            Text {
                Layout.fillWidth: true
                text: cardRoot.titleStr
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: cardRoot.textClr
                elide: Text.ElideRight
            }

            Rectangle {
                implicitHeight: 20
                implicitWidth: openCompactLbl.implicitWidth + 12
                radius: 6
                color: openCompactMouse.containsMouse ? Tokens.pillHover : cardRoot.tileBg
                border.color: cardRoot.borderClr
                border.width: 1
                Text {
                    id: openCompactLbl
                    anchors.centerIn: parent
                    text: "Inspect"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: cardRoot.textClr
                }
                MouseArea {
                    id: openCompactMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cardRoot.expandRequested()
                }
            }
        }

        Text {
            visible: cardRoot.summaryStr !== ""
            Layout.fillWidth: true
            text: cardRoot.summaryStr
            font.family: Tokens.fontSans
            font.pixelSize: 10
            color: cardRoot.subtextClr
            elide: Text.ElideRight
            maximumLineCount: 2
            wrapMode: Text.WordWrap
        }

        Flow {
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                model: cardRoot.hasPayload ? cardRoot.visualPayload.blocks : []
                delegate: Rectangle {
                    id: cChip
                    required property var modelData
                    implicitHeight: 18
                    implicitWidth: cChipTxt.implicitWidth + 10
                    radius: 5
                    color: cardRoot.tileBg
                    border.color: cardRoot.borderClr
                    border.width: 1
                    Text {
                        id: cChipTxt
                        anchors.centerIn: parent
                        text: String(cChip.modelData.kind || "block") + ": " + String(cChip.modelData.title || "")
                        font.family: Tokens.fontMono
                        font.pixelSize: 9
                        color: cardRoot.subtextClr
                    }
                }
            }
        }
    }

    // Expanded Mode: Rich Native Cards, Tables, Checklists, Charts, Diagrams, Code & Annotations
    ColumnLayout {
        id: expandedCol
        visible: !cardRoot.compact && cardRoot.hasPayload
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    text: cardRoot.titleStr
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    color: cardRoot.textClr
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Text {
                    visible: cardRoot.summaryStr !== ""
                    text: cardRoot.summaryStr
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: cardRoot.subtextClr
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }

            Rectangle {
                implicitHeight: 22
                implicitWidth: mdBtnTxt.implicitWidth + 12
                radius: 6
                color: mdBtnM.containsMouse ? Tokens.pillHover : cardRoot.tileBg
                border.color: cardRoot.borderClr
                border.width: 1
                Accessible.role: Accessible.Button
                Accessible.name: "Export visual as Markdown"
                Text {
                    id: mdBtnTxt
                    anchors.centerIn: parent
                    text: "Export MD"
                    font.family: Tokens.fontMono
                    font.pixelSize: 9
                    color: cardRoot.textClr
                }
                MouseArea {
                    id: mdBtnM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cardRoot.exportRequested("markdown", cardRoot.visualPayload)
                }
            }

            Rectangle {
                implicitHeight: 22
                implicitWidth: svgBtnTxt.implicitWidth + 12
                radius: 6
                color: svgBtnM.containsMouse ? Tokens.pillHover : cardRoot.tileBg
                border.color: cardRoot.borderClr
                border.width: 1
                Accessible.role: Accessible.Button
                Accessible.name: "Export visual as SVG"
                Text {
                    id: svgBtnTxt
                    anchors.centerIn: parent
                    text: "Export SVG"
                    font.family: Tokens.fontMono
                    font.pixelSize: 9
                    color: cardRoot.textClr
                }
                MouseArea {
                    id: svgBtnM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cardRoot.exportRequested("svg", cardRoot.visualPayload)
                }
            }
        }

        Repeater {
            model: cardRoot.hasPayload ? cardRoot.visualPayload.blocks : []
            delegate: Rectangle {
                id: blkBox
                required property var modelData
                required property int index
                readonly property string kind: String(modelData.kind || "card")
                readonly property bool isFocusedBlk: cardRoot.activeFocus && cardRoot.focusedBlockIndex === index

                Layout.fillWidth: true
                implicitHeight: blkInner.implicitHeight + 14
                radius: 9
                color: cardRoot.tileBg
                border.width: isFocusedBlk ? 1.5 : 1
                border.color: isFocusedBlk ? Tokens.accentMauve : cardRoot.borderClr

                Accessible.role: Accessible.Pane
                Accessible.name: String(modelData.title || kind)
                Accessible.description: String(modelData.alt_text || "")

                ColumnLayout {
                    id: blkInner
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 7
                    spacing: 6

                    Text {
                        text: String(blkBox.modelData.title || "")
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: cardRoot.textClr
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    // 1. Card Block (metrics grid + body)
                    Flow {
                        visible: blkBox.kind === "card"
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: (blkBox.kind === "card" && Array.isArray(blkBox.modelData.metrics)) ? blkBox.modelData.metrics : []
                            delegate: Rectangle {
                                id: mTile
                                required property var modelData
                                implicitWidth: Math.max(88, mTileCol.implicitWidth + 14)
                                implicitHeight: mTileCol.implicitHeight + 8
                                radius: 7
                                color: cardRoot.surfaceBg
                                border.color: cardRoot.borderClr
                                border.width: 1
                                Column {
                                    id: mTileCol
                                    anchors.centerIn: parent
                                    spacing: 1
                                    Row {
                                        spacing: 4
                                        Rectangle {
                                            width: 6
                                            height: 6
                                            radius: 3
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: cardRoot.statusColor(mTile.modelData.status)
                                        }
                                        Text {
                                            text: String(mTile.modelData.label || "")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 9
                                            color: cardRoot.subtextClr
                                        }
                                    }
                                    Text {
                                        text: String(mTile.modelData.value || "") + (mTile.modelData.unit ? (" " + String(mTile.modelData.unit)) : "")
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        color: cardRoot.textClr
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        visible: blkBox.kind === "card" && String(blkBox.modelData.body || "") !== ""
                        Layout.fillWidth: true
                        text: String(blkBox.modelData.body || "")
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: cardRoot.subtextClr
                        wrapMode: Text.WordWrap
                    }

                    // 2. Table Block
                    ColumnLayout {
                        visible: blkBox.kind === "table"
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Repeater {
                                model: (blkBox.kind === "table" && Array.isArray(blkBox.modelData.columns)) ? blkBox.modelData.columns : []
                                delegate: Text {
                                    id: thCell
                                    required property var modelData
                                    Layout.fillWidth: true
                                    text: String(thCell.modelData || "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                    color: Tokens.accentMauve
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Repeater {
                            model: (blkBox.kind === "table" && Array.isArray(blkBox.modelData.rows)) ? blkBox.modelData.rows.slice(0, 12) : []
                            delegate: Rectangle {
                                id: trRow
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                implicitHeight: trCols.implicitHeight + 6
                                radius: 4
                                color: (trRow.index % 2 === 1) ? cardRoot.surfaceBg : "transparent"

                                RowLayout {
                                    id: trCols
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: 3
                                    spacing: 4
                                    Repeater {
                                        model: Array.isArray(trRow.modelData) ? trRow.modelData : []
                                        delegate: Text {
                                            id: tdCell
                                            required property var modelData
                                            Layout.fillWidth: true
                                            text: String(tdCell.modelData || "")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: cardRoot.textClr
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3. Checklist Block
                    ColumnLayout {
                        visible: blkBox.kind === "checklist"
                        Layout.fillWidth: true
                        spacing: 3
                        Repeater {
                            model: (blkBox.kind === "checklist" && Array.isArray(blkBox.modelData.items)) ? blkBox.modelData.items.slice(0, 14) : []
                            delegate: RowLayout {
                                id: chkRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6
                                readonly property bool isDone: !!(chkRow.modelData.checked || String(chkRow.modelData.status) === "done")

                                Rectangle {
                                    Layout.preferredWidth: 12
                                    Layout.preferredHeight: 12
                                    radius: 3
                                    color: chkRow.isDone ? cardRoot.statusColor(chkRow.modelData.status) : "transparent"
                                    border.width: 1.5
                                    border.color: cardRoot.statusColor(chkRow.modelData.status)
                                    Text {
                                        visible: chkRow.isDone
                                        anchors.centerIn: parent
                                        text: "✓"
                                        font.pixelSize: 8
                                        color: Tokens.accentForeground
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: String(chkRow.modelData.label || "") + (chkRow.modelData.detail ? (" · " + String(chkRow.modelData.detail)) : "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: chkRow.isDone ? cardRoot.textClr : cardRoot.subtextClr
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    // 4. Chart Block (bar / line / sparkline)
                    ColumnLayout {
                        visible: blkBox.kind === "chart"
                        Layout.fillWidth: true
                        spacing: 4
                        readonly property real maxV: (blkBox.kind === "chart") ? cardRoot.maxChartVal(blkBox.modelData.points) : 1.0

                        Repeater {
                            model: (blkBox.kind === "chart" && Array.isArray(blkBox.modelData.points)) ? blkBox.modelData.points.slice(0, 12) : []
                            delegate: RowLayout {
                                id: barRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    Layout.preferredWidth: 68
                                    text: String(barRow.modelData.label || "")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    color: cardRoot.subtextClr
                                    elide: Text.ElideRight
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 10
                                    radius: 5
                                    color: cardRoot.surfaceBg
                                    Rectangle {
                                        height: parent.height
                                        width: Math.max(4, parent.width * Math.min(1.0, Math.abs(Number(barRow.modelData.value || 0)) / Math.max(1e-6, cardRoot.maxChartVal(blkBox.modelData.points))))
                                        radius: 5
                                        color: cardRoot.statusColor(barRow.modelData.status)
                                        Behavior on width {
                                            enabled: !cardRoot.reducedMotion
                                            NumberAnimation { duration: cardRoot.reducedMotion ? 0 : 140 }
                                        }
                                    }
                                }
                                Text {
                                    Layout.preferredWidth: 44
                                    horizontalAlignment: Text.AlignRight
                                    text: String(barRow.modelData.value !== undefined ? barRow.modelData.value : "")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    color: cardRoot.textClr
                                }
                            }
                        }
                    }

                    // 5. Diagram / Timeline Block
                    ColumnLayout {
                        visible: blkBox.kind === "diagram"
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: (blkBox.kind === "diagram" && Array.isArray(blkBox.modelData.nodes)) ? blkBox.modelData.nodes.slice(0, 12) : []
                            delegate: RowLayout {
                                id: diagNode
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6

                                Rectangle {
                                    Layout.preferredWidth: 8
                                    Layout.preferredHeight: 8
                                    radius: 4
                                    color: cardRoot.statusColor(diagNode.modelData.status)
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: diagTxt.implicitHeight + 8
                                    radius: 6
                                    color: cardRoot.surfaceBg
                                    border.color: cardRoot.borderClr
                                    border.width: 1
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        spacing: 6
                                        Text {
                                            id: diagTxt
                                            Layout.fillWidth: true
                                            text: String(diagNode.modelData.label || "")
                                            font.family: Tokens.fontSans
                                            font.pixelSize: 10
                                            color: cardRoot.textClr
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            visible: String(diagNode.modelData.role || diagNode.modelData.timestamp || "") !== ""
                                            text: String(diagNode.modelData.timestamp || diagNode.modelData.role || "")
                                            font.family: Tokens.fontMono
                                            font.pixelSize: 9
                                            color: cardRoot.subtextClr
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 6. Code Preview Block
                    Rectangle {
                        visible: blkBox.kind === "code"
                        Layout.fillWidth: true
                        implicitHeight: codePrevTxt.implicitHeight + 10
                        radius: 6
                        color: cardRoot.surfaceBg
                        border.color: cardRoot.borderClr
                        border.width: 1
                        Text {
                            id: codePrevTxt
                            anchors.fill: parent
                            anchors.margins: 5
                            text: (blkBox.kind === "code") ? String(blkBox.modelData.code || "") : ""
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            color: cardRoot.textClr
                            wrapMode: Text.WrapAnywhere
                        }
                    }

                    // 7. Annotation Block
                    Rectangle {
                        visible: blkBox.kind === "annotation"
                        Layout.fillWidth: true
                        implicitHeight: 110
                        radius: 6
                        color: cardRoot.surfaceBg
                        border.color: cardRoot.borderClr
                        border.width: 1
                        clip: true

                        Repeater {
                            model: (blkBox.kind === "annotation" && Array.isArray(blkBox.modelData.regions)) ? blkBox.modelData.regions.slice(0, 12) : []
                            delegate: Rectangle {
                                id: annReg
                                required property var modelData
                                required property int index
                                x: Number(annReg.modelData.x || 0) * (parent ? parent.width : 100)
                                y: Number(annReg.modelData.y || 0) * (parent ? parent.height : 100)
                                width: Math.max(10, Number(annReg.modelData.width || 0.1) * (parent ? parent.width : 100))
                                height: Math.max(10, Number(annReg.modelData.height || 0.1) * (parent ? parent.height : 100))
                                radius: 4
                                color: "transparent"
                                border.width: 1.5
                                border.color: cardRoot.statusColor(annReg.modelData.severity)
                                Text {
                                    x: 2
                                    y: 1
                                    text: String(annReg.index + 1) + ": " + String(annReg.modelData.label || "")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 8
                                    color: cardRoot.textClr
                                }
                            }
                        }
                    }
                    // 8..15 Domain Visual Sub-Renderers (Clean-room Sidr Tokens UI)
                    VisualMoleculeCanvas {
                        visible: blkBox.kind === "molecule"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "molecule" ? blkBox.modelData : ({})
                    }

                    Visual3DCanvas {
                        visible: blkBox.kind === "model"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "model" ? blkBox.modelData : ({})
                    }

                    VisualMathCanvas {
                        visible: blkBox.kind === "math"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "math" ? blkBox.modelData : ({})
                    }

                    VisualGeometryCanvas {
                        visible: blkBox.kind === "geometry"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "geometry" ? blkBox.modelData : ({})
                    }

                    VisualMapCanvas {
                        visible: blkBox.kind === "map"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "map" ? blkBox.modelData : ({})
                    }

                    VisualFlowCanvas {
                        visible: blkBox.kind === "flow"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "flow" ? blkBox.modelData : ({})
                    }

                    VisualMindmapView {
                        visible: blkBox.kind === "mindmap"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "mindmap" ? blkBox.modelData : ({})
                    }

                    VisualQuizView {
                        visible: blkBox.kind === "quiz"
                        Layout.fillWidth: true
                        blockData: blkBox.kind === "quiz" ? blkBox.modelData : ({})
                    }

                    // 16. Note / Clip Callout
                    Rectangle {
                        visible: blkBox.kind === "note" || blkBox.kind === "clip"
                        Layout.fillWidth: true
                        implicitHeight: noteBodyTxt.implicitHeight + 12
                        radius: 7
                        color: cardRoot.surfaceBg
                        border.color: blkBox.kind === "note" && blkBox.modelData.tone === "warn" ? Tokens.yellow
                                    : (blkBox.kind === "note" && blkBox.modelData.tone === "important" ? Tokens.mauve : cardRoot.borderClr)
                        border.width: 1
                        Text {
                            id: noteBodyTxt
                            anchors.fill: parent
                            anchors.margins: 6
                            text: blkBox.kind === "clip" ? String(blkBox.modelData.excerpt || "") : String(blkBox.modelData.body || "")
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: cardRoot.textClr
                            wrapMode: Text.WordWrap
                        }
                    }

                    // 17. Sources List
                    ColumnLayout {
                        visible: blkBox.kind === "sources"
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: (blkBox.kind === "sources" && Array.isArray(blkBox.modelData.items)) ? blkBox.modelData.items : []
                            delegate: Rectangle {
                                id: srcDelegate
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                implicitHeight: srcLbl.implicitHeight + 8
                                radius: 6
                                color: cardRoot.surfaceBg
                                border.color: cardRoot.borderClr
                                border.width: 1
                                Text {
                                    id: srcLbl
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    text: "[" + (srcDelegate.index + 1) + "] " + String(srcDelegate.modelData.title || srcDelegate.modelData.url || "")
                                          + (srcDelegate.modelData.domain ? (" · " + String(srcDelegate.modelData.domain)) : "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: Tokens.teal
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    // 18. Photo Preview
                    ColumnLayout {
                        visible: blkBox.kind === "photo"
                        Layout.fillWidth: true
                        spacing: 4
                        Image {
                            visible: blkBox.kind === "photo" && String(blkBox.modelData.image_path || "") !== ""
                            Layout.fillWidth: true
                            Layout.preferredHeight: 140
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            source: (blkBox.kind === "photo" && blkBox.modelData.image_path) ? ("file://" + String(blkBox.modelData.image_path)) : ""
                        }
                        Text {
                            visible: blkBox.kind === "photo" && String(blkBox.modelData.caption || "") !== ""
                            Layout.fillWidth: true
                            text: blkBox.kind === "photo" ? String(blkBox.modelData.caption || "") : ""
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: cardRoot.subtextClr
                            wrapMode: Text.WordWrap
                        }
                    }

                    // 19. Legend Swatches
                    Flow {
                        visible: blkBox.kind === "legend"
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: (blkBox.kind === "legend" && Array.isArray(blkBox.modelData.items)) ? blkBox.modelData.items : []
                            delegate: RowLayout {
                                id: lgRow
                                required property var modelData
                                spacing: 4
                                Rectangle {
                                    Layout.preferredWidth: 10
                                    Layout.preferredHeight: 10
                                    radius: 5
                                    color: cardRoot.statusColor(lgRow.modelData.color_role)
                                }
                                Text {
                                    text: String(lgRow.modelData.label || "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: cardRoot.textClr
                                }
                            }
                        }
                    }

                    // 20. Timeline Events
                    ColumnLayout {
                        visible: blkBox.kind === "timeline"
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: (blkBox.kind === "timeline" && Array.isArray(blkBox.modelData.events)) ? blkBox.modelData.events : []
                            delegate: RowLayout {
                                id: tlRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    Layout.preferredWidth: 7
                                    Layout.preferredHeight: 7
                                    radius: 3.5
                                    color: tlRow.modelData.status === "done" ? Tokens.green
                                         : (tlRow.modelData.status === "active" ? Tokens.mauve : Tokens.overlay0)
                                }
                                Text {
                                    text: String(tlRow.modelData.date || "")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 9
                                    color: Tokens.teal
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: String(tlRow.modelData.title || "")
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: cardRoot.textClr
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    // 21 & 22. Ticket Pass & Medal Achievement
                    Rectangle {
                        visible: blkBox.kind === "ticket" || blkBox.kind === "medal"
                        Layout.fillWidth: true
                        implicitHeight: badgeCol.implicitHeight + 12
                        radius: 8
                        color: cardRoot.surfaceBg
                        border.width: 1
                        border.color: blkBox.kind === "medal" ? Tokens.yellow : Tokens.mauve

                        ColumnLayout {
                            id: badgeCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 6
                            spacing: 4
                            Text {
                                text: blkBox.kind === "medal"
                                      ? ("Tier: " + String(blkBox.modelData.tier || "gold").toUpperCase()
                                         + (blkBox.modelData.score ? (" · " + String(blkBox.modelData.score)) : ""))
                                      : ("Ticket #" + String(blkBox.modelData.ticket_id || "")
                                         + " (" + String(blkBox.modelData.status || "open") + ")")
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                color: blkBox.kind === "medal" ? Tokens.yellow : Tokens.mauve
                            }
                            Text {
                                visible: blkBox.kind === "medal" && String(blkBox.modelData.criteria || "") !== ""
                                Layout.fillWidth: true
                                text: blkBox.kind === "medal" ? String(blkBox.modelData.criteria || "") : ""
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: cardRoot.subtextClr
                                wrapMode: Text.WordWrap
                            }
                            Repeater {
                                model: blkBox.kind === "ticket" && Array.isArray(blkBox.modelData.fields)
                                       ? blkBox.modelData.fields
                                       : []
                                delegate: RowLayout {
                                    id: tktField
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        text: String(tktField.modelData.label || "")
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        color: cardRoot.subtextClr
                                    }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: String(tktField.modelData.value || "")
                                              + (tktField.modelData.unit ? (" " + String(tktField.modelData.unit)) : "")
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: cardRoot.textClr
                                    }
                                }
                            }
                            Text {
                                visible: blkBox.kind === "ticket" && String(blkBox.modelData.code || "") !== ""
                                Layout.fillWidth: true
                                text: blkBox.kind === "ticket" ? String(blkBox.modelData.code || "") : ""
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.teal
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }
        }
    }
}
