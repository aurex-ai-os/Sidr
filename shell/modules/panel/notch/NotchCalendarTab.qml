pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../themes"
import "../../../components"

ColumnLayout {
    id: root

    property int viewYear: new Date().getFullYear()
    property int viewMonth: new Date().getMonth() // 0-based

    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]
    readonly property var weekdayLabels: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    SystemClock {
        id: secClock
        precision: SystemClock.Minutes
    }

    readonly property var calendarCells: {
        const y = root.viewYear;
        const m = root.viewMonth;
        const now = secClock.date;
        const todayY = now.getFullYear();
        const todayM = now.getMonth();
        const todayD = now.getDate();

        const firstDay = new Date(y, m, 1);
        // Convert JS getDay() (0=Sun..6=Sat) to Mon-first (0=Mon..6=Sun)
        const startOffset = (firstDay.getDay() + 6) % 7;
        const daysInMonth = new Date(y, m + 1, 0).getDate();
        const daysInPrev = new Date(y, m, 0).getDate();

        const cells = [];
        for (let i = 0; i < 42; i++) {
            const idx = i - startOffset + 1;
            let dayNum = idx;
            let inMonth = true;
            let cellY = y;
            let cellM = m;
            if (idx <= 0) {
                dayNum = daysInPrev + idx;
                inMonth = false;
                cellM = m - 1;
                if (cellM < 0) { cellM = 11; cellY--; }
            } else if (idx > daysInMonth) {
                dayNum = idx - daysInMonth;
                inMonth = false;
                cellM = m + 1;
                if (cellM > 11) { cellM = 0; cellY++; }
            }
            const isToday = (cellY === todayY && cellM === todayM && dayNum === todayD);
            cells.push({ day: dayNum, inMonth: inMonth, isToday: isToday });
        }
        return cells;
    }

    readonly property bool viewingCurrentMonth: {
        const now = secClock.date;
        return root.viewYear === now.getFullYear() && root.viewMonth === now.getMonth();
    }

    function prevMonth() {
        if (root.viewMonth === 0) {
            root.viewMonth = 11;
            root.viewYear--;
        } else {
            root.viewMonth--;
        }
    }

    function nextMonth() {
        if (root.viewMonth === 11) {
            root.viewMonth = 0;
            root.viewYear++;
        } else {
            root.viewMonth++;
        }
    }

    function resetToday() {
        const now = new Date();
        root.viewYear = now.getFullYear();
        root.viewMonth = now.getMonth();
    }

    // Pure UTC-arithmetic world clock helper supporting UK BST and US Eastern EDT rules
    function lastSundayUtc(year, month0) {
        const lastDay = new Date(Date.UTC(year, month0 + 1, 0));
        return lastDay.getUTCDate() - lastDay.getUTCDay();
    }

    function nthSundayUtc(year, month0, n) {
        const firstDow = new Date(Date.UTC(year, month0, 1)).getUTCDay();
        const firstSun = firstDow === 0 ? 1 : (8 - firstDow);
        return firstSun + (n - 1) * 7;
    }

    function formatZoneHHmm(zoneKey, nowDate) {
        const ms = nowDate.getTime();
        const utcY = nowDate.getUTCFullYear();
        let offsetMin = 0;

        if (zoneKey === "UTC") {
            offsetMin = 0;
        } else if (zoneKey === "TYO") {
            offsetMin = 9 * 60;
        } else if (zoneKey === "LON") {
            const startMs = Date.UTC(utcY, 2, root.lastSundayUtc(utcY, 2), 1, 0, 0);
            const endMs = Date.UTC(utcY, 9, root.lastSundayUtc(utcY, 9), 1, 0, 0);
            offsetMin = (ms >= startMs && ms < endMs) ? 60 : 0;
        } else if (zoneKey === "NYC") {
            // 2nd Sun Mar 07:00 UTC to 1st Sun Nov 06:00 UTC
            const startMs = Date.UTC(utcY, 2, root.nthSundayUtc(utcY, 2, 2), 7, 0, 0);
            const endMs = Date.UTC(utcY, 10, root.nthSundayUtc(utcY, 10, 1), 6, 0, 0);
            offsetMin = (ms >= startMs && ms < endMs) ? -240 : -300;
        }

        const shifted = new Date(ms + offsetMin * 60000);
        const hh = shifted.getUTCHours();
        const mm = shifted.getUTCMinutes();
        return (hh < 10 ? "0" + hh : "" + hh) + ":" + (mm < 10 ? "0" + mm : "" + mm);
    }

    spacing: Tokens.spaceSm

    StyledRect {
        Layout.fillWidth: true
        implicitHeight: calCol.implicitHeight + 16
        variant: "internal"
        radius: 14

        ColumnLayout {
            id: calCol
            anchors.fill: parent
            anchors.margins: 8
            spacing: 6

            // Month navigation header
            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                StyledRect {
                    variant: "pill"
                    hovered: prevMonthMouse.containsMouse
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 8

                    Text {
                        anchors.centerIn: parent
                        text: "<"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Bold
                        color: Tokens.text
                    }

                    MouseArea {
                        id: prevMonthMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.prevMonth()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.monthNames[root.viewMonth] + " " + root.viewYear
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                    color: Tokens.text
                }

                StyledRect {
                    visible: !root.viewingCurrentMonth
                    variant: "pill"
                    hovered: todayMouse.containsMouse
                    implicitHeight: 22
                    implicitWidth: todayTxt.implicitWidth + 12
                    radius: 8

                    Text {
                        id: todayTxt
                        anchors.centerIn: parent
                        text: "Today"
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        color: Tokens.textPrimary
                    }

                    MouseArea {
                        id: todayMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.resetToday()
                    }
                }

                StyledRect {
                    variant: "pill"
                    hovered: nextMonthMouse.containsMouse
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 8

                    Text {
                        anchors.centerIn: parent
                        text: ">"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Bold
                        color: Tokens.text
                    }

                    MouseArea {
                        id: nextMonthMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.nextMonth()
                    }
                }
            }

            // Weekday header row
            GridLayout {
                Layout.fillWidth: true
                columns: 7
                columnSpacing: 2

                Repeater {
                    model: root.weekdayLabels

                    delegate: Text {
                        required property string modelData
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        color: Tokens.subtext0
                    }
                }
            }

            // 6x7 day matrix
            GridLayout {
                Layout.fillWidth: true
                columns: 7
                columnSpacing: 2
                rowSpacing: 2

                Repeater {
                    model: root.calendarCells

                    delegate: Rectangle {
                        id: dayCell
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 24
                        radius: 12
                        color: dayCell.modelData.isToday ? Tokens.accent : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: dayCell.modelData.day
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: dayCell.modelData.isToday ? Font.Bold : Font.Medium
                            font.features: ({ "tnum": 1 })
                            color: dayCell.modelData.isToday
                                   ? Tokens.accentForeground
                                   : (dayCell.modelData.inMonth ? Tokens.textPrimary : Tokens.textSecondary)
                        }
                    }
                }
            }
        }
    }

    // World Clocks Strip
    StyledRect {
        Layout.fillWidth: true
        implicitHeight: 46
        variant: "internal"
        radius: 12

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 6

            Repeater {
                model: [
                    { code: "UTC", label: "UTC" },
                    { code: "LON", label: "London" },
                    { code: "NYC", label: "New York" },
                    { code: "TYO", label: "Tokyo" }
                ]

                delegate: ColumnLayout {
                    id: tzCol
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: tzCol.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 10
                        color: Tokens.subtext0
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.formatZoneHHmm(tzCol.modelData.code, secClock.date)
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                        color: Tokens.text
                    }
                }
            }
        }
    }
}
