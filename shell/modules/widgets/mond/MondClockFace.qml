pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import "../../../themes"

Item {
    id: face

    property string fontStyle: "stencil" // "stencil" | "sans"
    property bool use12h: true
    property bool showDashes: true
    property bool dateUppercase: true
    property bool dateTrailingDot: true
    property real letterSpacing: 1.0
    property real scaleFactor: 1.0
    property color textColor: "#ffffff"
    property color accentColor: "#e87d1e"
    property bool shadowEnabled: true
    property date currentDate: internalClock.date

    readonly property real _s: Math.max(0.5, face.scaleFactor)
    readonly property bool _useShadow: face.shadowEnabled && !Tokens.reducedMotion

    readonly property var _weekdays: [
        "SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY"
    ]
    readonly property var _months: [
        "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
        "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"
    ]

    readonly property string weekdayText: {
        const d = face.currentDate;
        if (!d || isNaN(d.getTime())) return "FRIDAY";
        return face._weekdays[d.getDay()] || "FRIDAY";
    }

    readonly property string dateLineText: {
        const d = face.currentDate;
        if (!d || isNaN(d.getTime())) return "14 SEPTEMBER, 2018.";
        const day = d.getDate();
        const mon = face._months[d.getMonth()] || "SEPTEMBER";
        const yr = d.getFullYear();
        let line = day + " " + mon + ", " + yr;
        if (!face.dateUppercase) {
            line = day + " " + mon.charAt(0) + mon.slice(1).toLowerCase() + ", " + yr;
        }
        return face.dateTrailingDot ? (line + ".") : line;
    }

    readonly property string timeLineText: {
        const d = face.currentDate;
        if (!d || isNaN(d.getTime())) return "- 11:30 AM -";
        const h24 = d.getHours();
        const mins = String(d.getMinutes()).padStart(2, "0");
        let core = "";
        if (face.use12h) {
            const ampm = h24 >= 12 ? "PM" : "AM";
            const h12 = (h24 % 12 === 0) ? 12 : (h24 % 12);
            core = h12 + ":" + mins + " " + ampm;
        } else {
            core = String(h24).padStart(2, "0") + ":" + mins;
        }
        return face.showDashes ? ("- " + core + " -") : core;
    }

    // Ideal stencil canvas dimensions based on character count & spacing
    readonly property real _glyphH: Math.round(34 * face._s)
    readonly property real _glyphW: Math.round(26 * face._s)
    readonly property real _glyphGap: Math.round(18 * face._s * Math.max(0.4, face.letterSpacing))
    readonly property real _stencilNaturalWidth: {
        const n = Math.max(1, face.weekdayText.length);
        return n * face._glyphW + Math.max(0, n - 1) * face._glyphGap;
    }

    implicitWidth: Math.max(Math.round(340 * face._s), Math.ceil(contentCol.implicitWidth + 16 * face._s))
    implicitHeight: Math.ceil(contentCol.implicitHeight + 8 * face._s)

    onWeekdayTextChanged: stencilCanvas.requestPaint()
    onFontStyleChanged: stencilCanvas.requestPaint()
    onTextColorChanged: stencilCanvas.requestPaint()
    onScaleFactorChanged: stencilCanvas.requestPaint()
    onLetterSpacingChanged: stencilCanvas.requestPaint()

    SystemClock {
        id: internalClock
        precision: SystemClock.Minutes
    }

    ColumnLayout {
        id: contentCol
        anchors.centerIn: parent
        width: Math.max(face.width - 12 * face._s, implicitWidth)
        spacing: Math.round(8 * face._s)
        visible: !face._useShadow

        // Stencil Canvas Weekday (Anurati-inspired geometric cuts)
        Item {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(face.width - 12 * face._s, Math.max(face._stencilNaturalWidth, 60))
            Layout.preferredHeight: face._glyphH + 6
            visible: face.fontStyle !== "sans"

            Canvas {
                id: stencilCanvas
                anchors.fill: parent
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const word = String(face.weekdayText || "").toUpperCase();
                    const n = word.length;
                    if (n === 0 || width <= 0 || height <= 0) return;

                    // Fit gracefully if container is narrower than natural spacing
                    const naturalW = face._stencilNaturalWidth;
                    const fitScale = naturalW > width ? (width / naturalW) : 1.0;
                    const gw = face._glyphW * fitScale;
                    const gh = face._glyphH * fitScale;
                    const gap = face._glyphGap * fitScale;
                    const totalW = n * gw + Math.max(0, n - 1) * gap;
                    const startX = (width - totalW) * 0.5;
                    const startY = (height - gh) * 0.5;
                    const sw = Math.max(2.0, gh * 0.135);

                    ctx.strokeStyle = face.textColor;
                    ctx.fillStyle = face.textColor;
                    ctx.lineWidth = sw;
                    ctx.lineCap = "butt";
                    ctx.lineJoin = "miter";

                    for (let i = 0; i < n; i++) {
                        const ch = word.charAt(i);
                        const gx = startX + i * (gw + gap);
                        face.drawStencilGlyph(ctx, ch, gx, startY, gw, gh, sw);
                    }
                }
            }
        }

        // Sans Weekday alternative
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: Math.max(60, face.width - 12 * face._s)
            visible: face.fontStyle === "sans"
            text: face.weekdayText
            color: face.textColor
            font.family: Tokens.fontSans
            font.pixelSize: Math.round(32 * face._s)
            font.weight: Font.DemiBold
            font.letterSpacing: Math.round(14 * face._s * Math.max(0.4, face.letterSpacing))
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        // Date Line: "14 SEPTEMBER, 2018."
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: Math.max(60, face.width - 12 * face._s)
            text: face.dateLineText
            color: face.textColor
            opacity: 0.92
            font.family: Tokens.fontSans
            font.pixelSize: Math.round(12 * face._s)
            font.weight: Font.Medium
            font.letterSpacing: Math.round(3.6 * face._s)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        // Time Line: "- 11:30 AM -"
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: Math.max(60, face.width - 12 * face._s)
            text: face.timeLineText
            color: face.textColor
            opacity: 0.88
            font.family: Tokens.fontSans
            font.pixelSize: Math.round(11 * face._s)
            font.weight: Font.Normal
            font.letterSpacing: Math.round(2.4 * face._s)
            font.features: ({ "tnum": 1 })
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }

    MultiEffect {
        anchors.fill: contentCol
        source: contentCol
        visible: face._useShadow
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: "#c0000000"
        shadowBlur: 0.42
        shadowOpacity: 0.65
        shadowVerticalOffset: 2
    }

    function drawStencilGlyph(ctx, ch, x, y, w, h, sw) {
        function seg(x1, y1, x2, y2) {
            ctx.beginPath();
            ctx.moveTo(x + x1 * w, y + y1 * h);
            ctx.lineTo(x + x2 * w, y + y2 * h);
            ctx.stroke();
        }
        function poly(pts) {
            if (pts.length < 2) return;
            ctx.beginPath();
            ctx.moveTo(x + pts[0][0] * w, y + pts[0][1] * h);
            for (let i = 1; i < pts.length; i++) {
                ctx.lineTo(x + pts[i][0] * w, y + pts[i][1] * h);
            }
            ctx.stroke();
        }

        switch (ch) {
        case "A":
            // Signature Anurati open chevron without crossbar
            ctx.save();
            ctx.lineJoin = "miter";
            poly([[0.06, 0.96], [0.50, 0.08], [0.94, 0.96]]);
            ctx.restore();
            break;
        case "B":
            seg(0.14, 0.04, 0.14, 0.96);
            ctx.beginPath();
            ctx.moveTo(x + 0.34 * w, y + 0.09 * h);
            ctx.lineTo(x + 0.62 * w, y + 0.09 * h);
            ctx.arc(x + 0.62 * w, y + 0.28 * h, 0.19 * h, -Math.PI * 0.5, Math.PI * 0.5);
            ctx.lineTo(x + 0.34 * w, y + 0.47 * h);
            ctx.stroke();
            ctx.beginPath();
            ctx.moveTo(x + 0.34 * w, y + 0.53 * h);
            ctx.lineTo(x + 0.66 * w, y + 0.53 * h);
            ctx.arc(x + 0.66 * w, y + 0.72 * h, 0.19 * h, -Math.PI * 0.5, Math.PI * 0.5);
            ctx.lineTo(x + 0.34 * w, y + 0.91 * h);
            ctx.stroke();
            break;
        case "C":
            ctx.beginPath();
            ctx.arc(x + 0.54 * w, y + 0.50 * h, 0.42 * h, Math.PI * 0.22, Math.PI * 0.88);
            ctx.stroke();
            ctx.beginPath();
            ctx.arc(x + 0.54 * w, y + 0.50 * h, 0.42 * h, Math.PI * 1.12, Math.PI * 1.78);
            ctx.stroke();
            break;
        case "D":
            seg(0.14, 0.04, 0.14, 0.96);
            ctx.beginPath();
            ctx.moveTo(x + 0.36 * w, y + 0.09 * h);
            ctx.lineTo(x + 0.52 * w, y + 0.09 * h);
            ctx.bezierCurveTo(x + 0.96 * w, y + 0.09 * h, x + 0.96 * w, y + 0.91 * h, x + 0.52 * w, y + 0.91 * h);
            ctx.lineTo(x + 0.36 * w, y + 0.91 * h);
            ctx.stroke();
            break;
        case "E":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.36, 0.09, 0.92, 0.09);
            seg(0.36, 0.50, 0.84, 0.50);
            seg(0.36, 0.91, 0.92, 0.91);
            break;
        case "F":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.36, 0.09, 0.92, 0.09);
            seg(0.36, 0.50, 0.82, 0.50);
            break;
        case "G":
            ctx.beginPath();
            ctx.arc(x + 0.52 * w, y + 0.50 * h, 0.42 * h, Math.PI * 1.12, Math.PI * 1.78);
            ctx.stroke();
            ctx.beginPath();
            ctx.arc(x + 0.52 * w, y + 0.50 * h, 0.42 * h, Math.PI * 0.12, Math.PI * 0.88);
            ctx.stroke();
            seg(0.56, 0.52, 0.92, 0.52);
            break;
        case "H":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.86, 0.04, 0.86, 0.96);
            seg(0.36, 0.50, 0.64, 0.50);
            break;
        case "I":
            seg(0.50, 0.04, 0.50, 0.96);
            break;
        case "J":
            seg(0.76, 0.04, 0.76, 0.64);
            ctx.beginPath();
            ctx.arc(x + 0.46 * w, y + 0.64 * h, 0.28 * h, 0.12 * Math.PI, 0.92 * Math.PI);
            ctx.stroke();
            break;
        case "K":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.86, 0.06, 0.36, 0.46);
            seg(0.38, 0.54, 0.88, 0.94);
            break;
        case "L":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.36, 0.91, 0.92, 0.91);
            break;
        case "M":
            seg(0.10, 0.04, 0.10, 0.96);
            seg(0.90, 0.04, 0.90, 0.96);
            poly([[0.28, 0.10], [0.50, 0.58], [0.72, 0.10]]);
            break;
        case "N":
            seg(0.14, 0.04, 0.14, 0.96);
            seg(0.86, 0.04, 0.86, 0.96);
            seg(0.32, 0.18, 0.68, 0.82);
            break;
        case "O":
            // Geometric circle split cleanly top & bottom
            ctx.beginPath();
            ctx.ellipse(x + 0.50 * w, y + 0.50 * h, 0.42 * w, 0.42 * h, 0, Math.PI * 0.64, Math.PI * 1.36);
            ctx.stroke();
            ctx.beginPath();
            ctx.ellipse(x + 0.50 * w, y + 0.50 * h, 0.42 * w, 0.42 * h, 0, -Math.PI * 0.36, Math.PI * 0.36);
            ctx.stroke();
            break;
        case "P":
            seg(0.14, 0.04, 0.14, 0.96);
            ctx.beginPath();
            ctx.moveTo(x + 0.36 * w, y + 0.09 * h);
            ctx.lineTo(x + 0.60 * w, y + 0.09 * h);
            ctx.bezierCurveTo(x + 0.94 * w, y + 0.09 * h, x + 0.94 * w, y + 0.53 * h, x + 0.60 * w, y + 0.53 * h);
            ctx.lineTo(x + 0.36 * w, y + 0.53 * h);
            ctx.stroke();
            break;
        case "Q":
            ctx.beginPath();
            ctx.ellipse(x + 0.50 * w, y + 0.48 * h, 0.40 * w, 0.40 * h, 0, Math.PI * 0.64, Math.PI * 1.36);
            ctx.stroke();
            ctx.beginPath();
            ctx.ellipse(x + 0.50 * w, y + 0.48 * h, 0.40 * w, 0.40 * h, 0, -Math.PI * 0.36, Math.PI * 0.36);
            ctx.stroke();
            seg(0.58, 0.66, 0.92, 0.96);
            break;
        case "R":
            seg(0.14, 0.04, 0.14, 0.96);
            ctx.beginPath();
            ctx.moveTo(x + 0.36 * w, y + 0.09 * h);
            ctx.lineTo(x + 0.58 * w, y + 0.09 * h);
            ctx.bezierCurveTo(x + 0.92 * w, y + 0.09 * h, x + 0.92 * w, y + 0.51 * h, x + 0.58 * w, y + 0.51 * h);
            ctx.lineTo(x + 0.36 * w, y + 0.51 * h);
            ctx.stroke();
            seg(0.52, 0.60, 0.88, 0.95);
            break;
        case "S":
            // Upper curve + lower curve with diagonal stencil break
            ctx.beginPath();
            ctx.moveTo(x + 0.84 * w, y + 0.18 * h);
            ctx.bezierCurveTo(x + 0.72 * w, y + 0.04 * h, x + 0.18 * w, y + 0.05 * h, x + 0.16 * w, y + 0.27 * h);
            ctx.bezierCurveTo(x + 0.15 * w, y + 0.40 * h, x + 0.32 * w, y + 0.44 * h, x + 0.42 * w, y + 0.47 * h);
            ctx.stroke();
            ctx.beginPath();
            ctx.moveTo(x + 0.58 * w, y + 0.53 * h);
            ctx.bezierCurveTo(x + 0.70 * w, y + 0.56 * h, x + 0.85 * w, y + 0.61 * h, x + 0.84 * w, y + 0.74 * h);
            ctx.bezierCurveTo(x + 0.82 * w, y + 0.95 * h, x + 0.28 * w, y + 0.96 * h, x + 0.16 * w, y + 0.82 * h);
            ctx.stroke();
            break;
        case "T":
            seg(0.06, 0.09, 0.94, 0.09);
            seg(0.50, 0.32, 0.50, 0.96);
            break;
        case "U":
            ctx.beginPath();
            ctx.moveTo(x + 0.14 * w, y + 0.04 * h);
            ctx.lineTo(x + 0.14 * w, y + 0.62 * h);
            ctx.bezierCurveTo(x + 0.14 * w, y + 0.84 * h, x + 0.26 * w, y + 0.92 * h, x + 0.40 * w, y + 0.92 * h);
            ctx.stroke();
            ctx.beginPath();
            ctx.moveTo(x + 0.86 * w, y + 0.04 * h);
            ctx.lineTo(x + 0.86 * w, y + 0.62 * h);
            ctx.bezierCurveTo(x + 0.86 * w, y + 0.84 * h, x + 0.74 * w, y + 0.92 * h, x + 0.60 * w, y + 0.92 * h);
            ctx.stroke();
            break;
        case "V":
            poly([[0.08, 0.06], [0.50, 0.92], [0.92, 0.06]]);
            break;
        case "W":
            seg(0.08, 0.05, 0.24, 0.95);
            poly([[0.34, 0.74], [0.50, 0.28], [0.66, 0.74]]);
            seg(0.76, 0.95, 0.92, 0.05);
            break;
        case "X":
            seg(0.12, 0.06, 0.42, 0.42);
            seg(0.58, 0.58, 0.88, 0.94);
            seg(0.88, 0.06, 0.12, 0.94);
            break;
        case "Y":
            poly([[0.10, 0.06], [0.50, 0.50], [0.90, 0.06]]);
            seg(0.50, 0.68, 0.50, 0.96);
            break;
        case "Z":
            seg(0.10, 0.09, 0.90, 0.09);
            seg(0.86, 0.24, 0.14, 0.76);
            seg(0.10, 0.91, 0.90, 0.91);
            break;
        default:
            ctx.save();
            ctx.font = "600 " + Math.round(h * 0.95) + "px sans-serif";
            ctx.textAlign = "center";
            ctx.textBaseline = "middle";
            ctx.fillText(ch, x + w * 0.5, y + h * 0.52);
            ctx.restore();
            break;
        }
    }
}
