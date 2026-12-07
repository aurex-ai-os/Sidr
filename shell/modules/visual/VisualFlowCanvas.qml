pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Renders pre-laid-out layered DAG flowchart nodes & routed edges in Sidr glass theme
Rectangle {
    id: flowRoot
    property var blockData: ({})

    implicitHeight: 205
    radius: 8
    color: Tokens.glassRecessed
    border.color: Tokens.rimSubtle
    border.width: 1

    onBlockDataChanged: flowCanvas.requestPaint()

    Canvas {
        id: flowCanvas
        anchors.fill: parent
        anchors.margins: 6

        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            const routes = (flowRoot.blockData && Array.isArray(flowRoot.blockData.routes))
                           ? flowRoot.blockData.routes
                           : [];

            ctx.strokeStyle = Tokens.mauve;
            ctx.lineWidth = 1.6;
            for (let i = 0; i < routes.length; i++) {
                const rt = routes[i];
                if (!Array.isArray(rt) || rt.length < 2) continue;
                ctx.beginPath();
                ctx.moveTo(Number(rt[0][0]) * width, Number(rt[0][1]) * height);
                for (let k = 1; k < rt.length; k++) {
                    ctx.lineTo(Number(rt[k][0]) * width, Number(rt[k][1]) * height);
                }
                ctx.stroke();
                const p0 = rt[rt.length - 2], p1 = rt[rt.length - 1];
                const ang = Math.atan2((p1[1] - p0[1]) * height, (p1[0] - p0[0]) * width);
                const ex = Number(p1[0]) * width, ey = Number(p1[1]) * height;
                ctx.beginPath();
                ctx.moveTo(ex, ey);
                ctx.lineTo(ex - 7 * Math.cos(ang - 0.45), ey - 7 * Math.sin(ang - 0.45));
                ctx.moveTo(ex, ey);
                ctx.lineTo(ex - 7 * Math.cos(ang + 0.45), ey - 7 * Math.sin(ang + 0.45));
                ctx.stroke();
            }
        }
    }

    Repeater {
        model: (flowRoot.blockData && Array.isArray(flowRoot.blockData.nodes)) ? flowRoot.blockData.nodes : []
        delegate: Rectangle {
            required property var modelData
            x: 6 + Number(modelData.x || 0.1) * (flowRoot.width - 12)
            y: 6 + Number(modelData.y || 0.1) * (flowRoot.height - 12)
            width: Math.max(48, Number(modelData.w || 0.18) * (flowRoot.width - 12))
            height: Math.max(24, Number(modelData.h || 0.14) * (flowRoot.height - 12))
            radius: modelData.shape === "start" || modelData.shape === "end" ? height * 0.5 : 6
            color: Tokens.mantle
            border.width: 1.2
            border.color: modelData.status === "done" ? Tokens.green
                        : (modelData.status === "active" ? Tokens.mauve
                        : (modelData.status === "warn" ? Tokens.yellow
                        : (modelData.status === "failed" ? Tokens.red : Tokens.rimSubtle)))

            Text {
                anchors.centerIn: parent
                width: parent.width - 8
                horizontalAlignment: Text.AlignHCenter
                text: String(parent.modelData.label || "")
                font.family: Tokens.fontSans
                font.pixelSize: 10
                font.weight: Font.Medium
                color: Tokens.text
                elide: Text.ElideRight
            }
        }
    }
}
