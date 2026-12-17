pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import "../../../themes"

Item {
    id: face

    property string alignment: "right" // "right" | "left"
    property string labelText: "RECYCLE BIN"
    property int fileCount: 0
    property string formattedCount: "0"
    property string formattedSize: "0 B"
    property bool interactive: true
    property real scaleFactor: 1.0
    property color textColor: "#ffffff"
    property color accentColor: "#e87d1e"
    property bool shadowEnabled: true

    signal openRequested()
    signal emptyRequested()

    readonly property real _s: Math.max(0.5, face.scaleFactor)
    readonly property bool _useShadow: face.shadowEnabled && !Tokens.reducedMotion
    readonly property bool _isLeft: face.alignment === "left"
    readonly property string _titleUpper: String(face.labelText || "RECYCLE BIN").trim().toUpperCase() || "RECYCLE BIN"

    implicitWidth: Math.max(Math.round(210 * face._s), Math.ceil(mainRow.implicitWidth + 12 * face._s))
    implicitHeight: Math.ceil(Math.max(Math.round(56 * face._s), mainRow.implicitHeight + 8 * face._s))

    onFileCountChanged: binCanvas.requestPaint()
    onAccentColorChanged: binCanvas.requestPaint()
    onScaleFactorChanged: binCanvas.requestPaint()

    RowLayout {
        id: mainRow
        anchors.fill: parent
        anchors.margins: Math.round(4 * face._s)
        layoutDirection: face._isLeft ? Qt.RightToLeft : Qt.LeftToRight
        spacing: Math.round(14 * face._s)

        Item {
            Layout.fillWidth: true
            implicitWidth: infoCol.implicitWidth
            implicitHeight: infoCol.implicitHeight

            ColumnLayout {
                id: infoCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(2 * face._s)
                visible: !face._useShadow

                Text {
                    Layout.fillWidth: true
                    text: face._titleUpper
                    color: face.textColor
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(15.5 * face._s)
                    font.weight: Font.Bold
                    font.letterSpacing: Math.round(1.5 * face._s)
                    horizontalAlignment: face._isLeft ? Text.AlignLeft : Text.AlignRight
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: "FILES " + String(face.formattedCount || "0").toUpperCase()
                    color: face.textColor
                    opacity: 0.88
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(11.5 * face._s)
                    font.weight: Font.Medium
                    font.letterSpacing: Math.round(1.1 * face._s)
                    font.features: ({ "tnum": 1 })
                    horizontalAlignment: face._isLeft ? Text.AlignLeft : Text.AlignRight
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: "SIZE " + String(face.formattedSize || "0 B").toUpperCase()
                    color: face.textColor
                    opacity: 0.88
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(11.5 * face._s)
                    font.weight: Font.Medium
                    font.letterSpacing: Math.round(1.1 * face._s)
                    font.features: ({ "tnum": 1 })
                    horizontalAlignment: face._isLeft ? Text.AlignLeft : Text.AlignRight
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            MultiEffect {
                anchors.fill: infoCol
                source: infoCol
                visible: face._useShadow
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: "#c0000000"
                shadowBlur: 0.40
                shadowOpacity: 0.65
                shadowVerticalOffset: 2
            }
        }

        Item {
            implicitWidth: Math.round(44 * face._s)
            implicitHeight: Math.round(52 * face._s)

            Canvas {
                id: binCanvas
                anchors.fill: parent
                visible: !face._useShadow
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const s = Math.min(width / 44.0, height / 52.0);
                    ctx.save();
                    ctx.scale(s, s);

                    ctx.strokeStyle = face.accentColor;
                    ctx.fillStyle = face.accentColor;
                    ctx.lineWidth = 2.2;
                    ctx.lineJoin = "round";
                    ctx.lineCap = "round";

                    // Tilted lid at top (classic Rainmeter Mond angled lid)
                    ctx.save();
                    ctx.translate(22, 11);
                    ctx.rotate(face.fileCount > 0 ? -0.22 : -0.10);
                    // Lid bar
                    ctx.beginPath();
                    ctx.moveTo(-14, 0);
                    ctx.lineTo(14, 0);
                    ctx.stroke();
                    // Lid top handle
                    ctx.beginPath();
                    ctx.moveTo(-5, 0);
                    ctx.lineTo(-4, -4.5);
                    ctx.lineTo(4, -4.5);
                    ctx.lineTo(5, 0);
                    ctx.stroke();
                    ctx.restore();

                    // Tapered trapezoid bin body
                    ctx.beginPath();
                    ctx.moveTo(9.5, 17);
                    ctx.lineTo(34.5, 17);
                    ctx.lineTo(31.2, 47.5);
                    ctx.lineTo(12.8, 47.5);
                    ctx.closePath();
                    ctx.stroke();

                    // Geometric blocks inside the bin
                    if (face.fileCount > 0) {
                        function drawRotatedBlock(cx, cy, size, angle) {
                            ctx.save();
                            ctx.translate(cx, cy);
                            ctx.rotate(angle);
                            ctx.lineWidth = 1.8;
                            ctx.strokeRect(-size * 0.5, -size * 0.5, size, size);
                            ctx.restore();
                        }
                        drawRotatedBlock(18.5, 38.5, 7.2, 0.20);
                        drawRotatedBlock(26.0, 36.5, 6.8, -0.28);
                        if (face.fileCount > 1) {
                            drawRotatedBlock(22.2, 26.5, 6.6, 0.14);
                        }
                    } else {
                        // Clean subtle vertical ribs when empty
                        ctx.lineWidth = 1.6;
                        ctx.globalAlpha = 0.55;
                        ctx.beginPath();
                        ctx.moveTo(18, 24);
                        ctx.lineTo(18.8, 41);
                        ctx.moveTo(26, 24);
                        ctx.lineTo(25.2, 41);
                        ctx.stroke();
                    }

                    ctx.restore();
                }
            }

            MultiEffect {
                anchors.fill: binCanvas
                source: binCanvas
                visible: face._useShadow
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: "#b0000000"
                shadowBlur: 0.35
                shadowOpacity: 0.60
                shadowVerticalOffset: 2
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: face.interactive
        acceptedButtons: Qt.LeftButton
        cursorShape: face.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: face.openRequested()
    }
}
