pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Renders radial hierarchical mindmap nodes & curved tree links using Sidr Tokens palette
Rectangle {
    id: mmRoot
    property var blockData: ({})

    implicitHeight: 195
    radius: 8
    color: Tokens.glassRecessed
    border.color: Tokens.rimSubtle
    border.width: 1

    onBlockDataChanged: mmCanvas.requestPaint()

    Canvas {
        id: mmCanvas
        anchors.fill: parent
        anchors.margins: 8

        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            const nodes = (mmRoot.blockData && Array.isArray(mmRoot.blockData.nodes)) ? mmRoot.blockData.nodes : [];
            const byId = {};
            for (let i = 0; i < nodes.length; i++) byId[String(nodes[i].id)] = nodes[i];

            ctx.strokeStyle = Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.55);
            ctx.lineWidth = 1.5;
            for (let i = 0; i < nodes.length; i++) {
                const n = nodes[i];
                if (!n.parent_id || !byId[String(n.parent_id)]) continue;
                const p = byId[String(n.parent_id)];
                const px = Number(p.x || 0.5) * width, py = Number(p.y || 0.5) * height;
                const nx = Number(n.x || 0.5) * width, ny = Number(n.y || 0.5) * height;
                ctx.beginPath();
                ctx.moveTo(px, py);
                ctx.quadraticCurveTo((px + nx) * 0.5, py, nx, ny);
                ctx.stroke();
            }
        }
    }

    Repeater {
        model: (mmRoot.blockData && Array.isArray(mmRoot.blockData.nodes)) ? mmRoot.blockData.nodes : []
        delegate: Rectangle {
            required property var modelData
            readonly property bool isRoot: Number(modelData.depth || 0) === 0
            x: Math.max(4, Math.min(mmRoot.width - width - 4, 8 + Number(modelData.x || 0.5) * (mmRoot.width - 16) - width * 0.5))
            y: Math.max(4, Math.min(mmRoot.height - height - 4, 8 + Number(modelData.y || 0.5) * (mmRoot.height - 16) - height * 0.5))
            width: Math.min(115, mmTxt.implicitWidth + 14)
            height: 22
            radius: isRoot ? 11 : 7
            color: isRoot ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.25) : Tokens.mantle
            border.width: 1
            border.color: isRoot ? Tokens.mauve : Tokens.rimSubtle

            Text {
                id: mmTxt
                anchors.centerIn: parent
                text: String(parent.modelData.label || "")
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: parent.isRoot ? Font.Bold : Font.Medium
                color: Tokens.text
            }
        }
    }
}
