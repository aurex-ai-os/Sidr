pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import "../../../themes"

Item {
    id: face

    property string locationText: "UDAIPUR"
    property real tempC: NaN
    property int weatherCode: -1
    property string unit: "F" // "F" | "C"
    property bool isNight: false
    property bool loading: false
    property real scaleFactor: 1.0
    property color textColor: "#ffffff"
    property color accentColor: "#e87d1e"
    property bool shadowEnabled: true

    signal refreshClicked()

    readonly property real _s: Math.max(0.5, face.scaleFactor)
    readonly property bool _useShadow: face.shadowEnabled && !Tokens.reducedMotion

    readonly property string iconKind: {
        const c = face.weatherCode;
        if (c < 0) return "partly";
        if (c === 0 || c === 1) return "clear";
        if (c === 2) return "partly";
        if (c === 3) return "overcast";
        if (c === 45 || c === 48) return "fog";
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return "rain";
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return "snow";
        if (c >= 95) return "storm";
        return "partly";
    }

    readonly property string conditionUpper: {
        const c = face.weatherCode;
        if (c < 0) return face.loading ? "SYNCING" : "FAIR";
        if (c === 0) return "CLEAR";
        if (c === 1) return "MAINLY CLEAR";
        if (c === 2) return "FAIR";
        if (c === 3) return "OVERCAST";
        if (c === 45 || c === 48) return "FOGGY";
        if (c >= 51 && c <= 57) return "DRIZZLE";
        if ((c >= 61 && c <= 67) || (c >= 80 && c <= 82)) return "RAIN";
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return "SNOW";
        if (c >= 95) return "STORM";
        return "FAIR";
    }

    readonly property string tempText: {
        if (isNaN(face.tempC)) return "--°" + (face.unit === "C" ? "C" : "F");
        if (face.unit === "C") return Math.round(face.tempC) + "°C";
        return Math.round(face.tempC * 9.0 / 5.0 + 32.0) + "°F";
    }

    readonly property string cityUpper: String(face.locationText || "UDAIPUR").trim().toUpperCase() || "UDAIPUR"

    implicitWidth: Math.max(Math.round(230 * face._s), Math.ceil(rowLayout.implicitWidth + 12 * face._s))
    implicitHeight: Math.ceil(Math.max(Math.round(52 * face._s), rowLayout.implicitHeight + 8 * face._s))

    onIconKindChanged: iconCanvas.requestPaint()
    onIsNightChanged: iconCanvas.requestPaint()
    onScaleFactorChanged: iconCanvas.requestPaint()

    RowLayout {
        id: rowLayout
        anchors.fill: parent
        anchors.margins: Math.round(4 * face._s)
        spacing: Math.round(12 * face._s)

        Item {
            implicitWidth: Math.round(56 * face._s)
            implicitHeight: Math.round(48 * face._s)

            Canvas {
                id: iconCanvas
                anchors.fill: parent
                visible: !face._useShadow
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const s = Math.min(width / 56.0, height / 48.0);
                    ctx.save();
                    ctx.scale(s, s);

                    const k = face.iconKind;

                    function drawCloud(ox, oy, sc, fill) {
                        ctx.save();
                        ctx.translate(ox, oy);
                        ctx.scale(sc, sc);
                        ctx.fillStyle = fill;
                        ctx.beginPath();
                        ctx.arc(14, 21, 7.5, Math.PI * 0.5, Math.PI * 1.55);
                        ctx.arc(23, 14.5, 9.5, Math.PI * 1.05, Math.PI * 1.92);
                        ctx.arc(34.5, 19.5, 7.5, Math.PI * 1.45, Math.PI * 0.5);
                        ctx.lineTo(14, 28.5);
                        ctx.closePath();
                        ctx.fill();
                        ctx.restore();
                    }

                    function drawSun(cx, cy, r, withRays) {
                        ctx.fillStyle = "#ffd21e";
                        ctx.beginPath();
                        ctx.arc(cx, cy, r, 0, Math.PI * 2);
                        ctx.fill();
                        if (withRays) {
                            ctx.strokeStyle = "#ffd21e";
                            ctx.lineWidth = 2.2;
                            ctx.lineCap = "round";
                            for (let i = 0; i < 8; i++) {
                                const a = (Math.PI / 4) * i;
                                ctx.beginPath();
                                ctx.moveTo(cx + Math.cos(a) * (r + 3.0), cy + Math.sin(a) * (r + 3.0));
                                ctx.lineTo(cx + Math.cos(a) * (r + 6.2), cy + Math.sin(a) * (r + 6.2));
                                ctx.stroke();
                            }
                        }
                    }

                    if (k === "clear") {
                        if (face.isNight) {
                            // Crisp flat crescent moon
                            ctx.fillStyle = "#ffe082";
                            ctx.beginPath();
                            ctx.arc(28, 24, 13, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.globalCompositeOperation = "destination-out";
                            ctx.beginPath();
                            ctx.arc(33.5, 19.5, 11, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.globalCompositeOperation = "source-over";
                        } else {
                            drawSun(28, 24, 10.5, true);
                        }
                    } else if (k === "partly") {
                        if (face.isNight) {
                            ctx.fillStyle = "#ffe082";
                            ctx.beginPath();
                            ctx.arc(19, 17, 9.5, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.globalCompositeOperation = "destination-out";
                            ctx.beginPath();
                            ctx.arc(23, 14, 8, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.globalCompositeOperation = "source-over";
                        } else {
                            drawSun(19, 17, 10.2, false);
                        }
                        drawCloud(7, 12, 1.05, "#ffffff");
                    } else if (k === "overcast") {
                        drawCloud(12, 6, 0.88, "#d4dce6");
                        drawCloud(5, 12, 1.05, "#ffffff");
                    } else if (k === "fog") {
                        drawCloud(6, 7, 0.96, "#eef2f7");
                        ctx.strokeStyle = "#d8e0eb";
                        ctx.lineWidth = 2.4;
                        ctx.lineCap = "round";
                        ctx.beginPath();
                        ctx.moveTo(13, 38);
                        ctx.lineTo(43, 38);
                        ctx.moveTo(17, 43);
                        ctx.lineTo(39, 43);
                        ctx.stroke();
                    } else if (k === "rain") {
                        drawCloud(6, 6, 1.0, "#eef2f7");
                        ctx.strokeStyle = "#6cc4ff";
                        ctx.lineWidth = 2.3;
                        ctx.lineCap = "round";
                        for (let i = 0; i < 3; i++) {
                            const rx = 19 + i * 9;
                            ctx.beginPath();
                            ctx.moveTo(rx, 36);
                            ctx.lineTo(rx - 3.5, 43.5);
                            ctx.stroke();
                        }
                    } else if (k === "snow") {
                        drawCloud(6, 6, 1.0, "#ffffff");
                        ctx.fillStyle = "#d8efff";
                        const pts = [[19, 38.5], [28, 42.5], [37, 38.5]];
                        for (let i = 0; i < pts.length; i++) {
                            ctx.beginPath();
                            ctx.arc(pts[i][0], pts[i][1], 2.3, 0, Math.PI * 2);
                            ctx.fill();
                        }
                    } else if (k === "storm") {
                        drawCloud(6, 6, 1.0, "#cfd8e3");
                        ctx.fillStyle = "#ffd21e";
                        ctx.beginPath();
                        ctx.moveTo(29.5, 31.5);
                        ctx.lineTo(23.5, 39.0);
                        ctx.lineTo(28.5, 39.0);
                        ctx.lineTo(25.5, 46.0);
                        ctx.lineTo(34.0, 36.8);
                        ctx.lineTo(29.0, 36.8);
                        ctx.closePath();
                        ctx.fill();
                    }

                    ctx.restore();
                }
            }

            MultiEffect {
                anchors.fill: iconCanvas
                source: iconCanvas
                visible: face._useShadow
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: "#a0000000"
                shadowBlur: 0.35
                shadowOpacity: 0.55
                shadowVerticalOffset: 2
            }
        }

        Item {
            Layout.fillWidth: true
            implicitWidth: textCol.implicitWidth
            implicitHeight: textCol.implicitHeight

            ColumnLayout {
                id: textCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(2 * face._s)
                visible: !face._useShadow

                Text {
                    Layout.fillWidth: true
                    text: face.cityUpper
                    color: face.textColor
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(19 * face._s)
                    font.weight: Font.Bold
                    font.letterSpacing: Math.round(1.6 * face._s)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: face.conditionUpper + " " + face.tempText
                    color: face.textColor
                    opacity: 0.90
                    font.family: Tokens.fontSans
                    font.pixelSize: Math.round(12.5 * face._s)
                    font.weight: Font.Medium
                    font.letterSpacing: Math.round(1.1 * face._s)
                    font.features: ({ "tnum": 1 })
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            MultiEffect {
                anchors.fill: textCol
                source: textCol
                visible: face._useShadow
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: "#c0000000"
                shadowBlur: 0.40
                shadowOpacity: 0.65
                shadowVerticalOffset: 2
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: face.refreshClicked()
    }
}
