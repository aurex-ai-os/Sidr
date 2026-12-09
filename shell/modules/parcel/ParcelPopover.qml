pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"
import "../../components"

PanelWindow {
    id: win

    required property ParcelService service
    property bool open: false
    property bool _shown: false
    property string activeFilter: "updates" // "updates" | "installed" | "search"
    property bool showLogs: false

    readonly property var displayRows: {
        if (!win.service) return [];
        if (win.service.query !== "") return win.service.results || [];
        if (win.activeFilter === "updates") return win.service.updateRows || [];
        return win.service.installed || [];
    }

    function show() {
        parcelCloseTimer.stop();
        win.open = true;
        win._shown = true;
        if (win.service) {
            if (win.service.updateCount === 0 && win.service.query === "") {
                win.activeFilter = "installed";
            } else if (win.service.updateCount > 0 && win.service.query === "") {
                win.activeFilter = "updates";
            }
        }
        Qt.callLater(function() { searchInput.forceActiveFocus(); });
    }

    function hide() {
        win._shown = false;
        if (Tokens.reducedMotion) {
            win.open = false;
        } else {
            parcelCloseTimer.restart();
        }
    }

    function toggle() {
        if (win.open && win._shown) win.hide();
        else win.show();
    }

    Timer {
        id: parcelCloseTimer
        interval: Tokens.animFast
        repeat: false
        onTriggered: {
            if (!win._shown) win.open = false;
        }
    }

    visible: win.open
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-parcel"
    WlrLayershell.keyboardFocus: win.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        id: rootItem
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: function(event) {
            event.accepted = true;
            win.hide();
        }

        MouseArea {
            anchors.fill: parent
            onClicked: win.hide()
        }

        StyledRect {
            id: card
            width: Math.min(440, parent.width - Tokens.spaceLg * 2)
            height: Math.min(540, parent.height - Tokens.panelHeight - Tokens.spaceLg * 2)
            anchors {
                top: parent.top
                right: parent.right
                topMargin: Tokens.panelHeight + Tokens.panelMarginTop + Tokens.spaceSm
                rightMargin: Tokens.panelMarginSide
            }
            variant: "popup"
            radius: 18
            opacity: win._shown ? 1.0 : 0.0
            scale: win._shown ? 1.0 : 0.95
            transformOrigin: Item.TopRight

            transform: Translate {
                y: win._shown ? 0 : -10
                Behavior on y {
                    enabled: !Tokens.reducedMotion
                    NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
                }
            }

            Behavior on opacity {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animFast; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                enabled: !Tokens.reducedMotion
                NumberAnimation { duration: Tokens.animNormal; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        text: "󰏗"
                        font.family: Tokens.fontMono
                        font.pixelSize: 17
                        color: Tokens.accent
                    }

                    Text {
                        text: "Parcel"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeLg
                        font.weight: Font.Bold
                        color: Tokens.text
                    }

                    Rectangle {
                        visible: win.service.helper !== ""
                        implicitHeight: 20
                        implicitWidth: helperTxt.implicitWidth + 10
                        radius: 10
                        color: Tokens.surface0

                        Text {
                            id: helperTxt
                            anchors.centerIn: parent
                            text: win.service.helper || "pacman"
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.subtext0
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: win.service.updateCount > 0 && !win.service.busy
                        implicitHeight: 28
                        implicitWidth: upAllTxt.implicitWidth + Tokens.spaceMd
                        radius: Tokens.radiusSm
                        color: upAllMouse.containsMouse ? Qt.lighter(Tokens.accent, 1.1) : Tokens.accent

                        Text {
                            id: upAllTxt
                            anchors.centerIn: parent
                            text: "Update " + win.service.updateCount
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Bold
                            color: Tokens.accentText
                        }

                        MouseArea {
                            id: upAllMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.service.upgradeSystem()
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Tokens.radiusSm
                        color: rescanMouse.containsMouse ? Tokens.surface1 : Tokens.surface0

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 14
                            color: Tokens.text

                            RotationAnimator on rotation {
                                running: win.service.scanning && !Tokens.reducedMotion
                                loops: Animation.Infinite
                                from: 0
                                to: 360
                                duration: 900
                            }
                        }

                        MouseArea {
                            id: rescanMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.service.scan()
                        }
                    }
                }

                // Search bar
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: 10
                    color: Tokens.glassRecessed
                    border.width: 1
                    border.color: searchInput.activeFocus ? Tokens.accent : Tokens.rimHighlight

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 8
                        spacing: 6

                        MonoIcon {
                            name: "search"
                            size: 14
                            color: Tokens.subtext0
                        }

                        TextInput {
                            id: searchInput
                            Layout.fillWidth: true
                            color: Tokens.text
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeSm
                            clip: true
                            onTextChanged: searchDebounce.restart()

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                text: "Search Arch packages…"
                                font: searchInput.font
                                color: Tokens.overlay0
                                visible: searchInput.text === ""
                            }
                        }

                        Rectangle {
                            visible: searchInput.text !== ""
                            implicitWidth: 18
                            implicitHeight: 18
                            radius: 9
                            color: Tokens.surface1

                            MonoIcon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 9
                                color: Tokens.text
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    searchInput.text = "";
                                    win.service.search("");
                                }
                            }
                        }
                    }

                    Timer {
                        id: searchDebounce
                        interval: 220
                        repeat: false
                        onTriggered: win.service.search(searchInput.text)
                    }
                }

                // Filter tabs when not searching
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceXs
                    visible: win.service.query === ""

                    Repeater {
                        model: [
                            { id: "updates",   label: "Updates (" + win.service.updateCount + ")" },
                            { id: "installed", label: "Installed (" + win.service.installed.length + ")" }
                        ]

                        delegate: Rectangle {
                            id: tabChip
                            required property var modelData
                            readonly property bool active: win.activeFilter === tabChip.modelData.id
                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: 8
                            color: tabChip.active ? Tokens.accent : (tabMouse.containsMouse ? Tokens.surface1 : Tokens.surface0)

                            Text {
                                anchors.centerIn: parent
                                text: tabChip.modelData.label
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Bold
                                color: tabChip.active ? Tokens.accentText : Tokens.text
                            }

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.activeFilter = tabChip.modelData.id
                            }
                        }
                    }
                }

                // Active transaction / Password challenge / Status strip
                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: txCol.implicitHeight + Tokens.spaceSm * 2
                    variant: "internal"
                    visible: win.service.busy || win.service.challenge !== null || win.service.outcome !== ""

                    ColumnLayout {
                        id: txCol
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: Tokens.spaceSm
                        }
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: win.service.busy
                                      ? (win.service.phase + (win.service.phaseDetail ? (" — " + win.service.phaseDetail) : ""))
                                      : win.service.outcome
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Bold
                                color: win.service.failed ? Tokens.red : (win.service.busy ? Tokens.accent : Tokens.green)
                            }

                            Rectangle {
                                implicitHeight: 22
                                implicitWidth: logBtnTxt.implicitWidth + 10
                                radius: 6
                                color: Tokens.surface1
                                visible: win.service.logs !== ""

                                Text {
                                    id: logBtnTxt
                                    anchors.centerIn: parent
                                    text: win.showLogs ? "Hide Log" : "Log"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: Tokens.text
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.showLogs = !win.showLogs
                                }
                            }

                            Rectangle {
                                visible: win.service.busy && win.service.cancellable
                                implicitHeight: 22
                                implicitWidth: cancelTxt.implicitWidth + 10
                                radius: 6
                                color: Tokens.red

                                Text {
                                    id: cancelTxt
                                    anchors.centerIn: parent
                                    text: "Stop"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: Tokens.crust
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.service.cancelTransaction()
                                }
                            }
                        }

                        // Progress bar
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 4
                            radius: 2
                            color: Tokens.surface1
                            visible: win.service.busy && win.service.progress >= 0

                            Rectangle {
                                width: Math.max(4, parent.width * Math.max(0, Math.min(1, win.service.progress)))
                                height: parent.height
                                radius: 2
                                color: Tokens.accent
                            }
                        }

                        // Askpass password challenge
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            visible: win.service.challenge && win.service.challenge.kind === "password"

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 30
                                radius: 8
                                color: Tokens.surface0
                                border.width: 1
                                border.color: Tokens.accent

                                TextInput {
                                    id: sudoInput
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    verticalAlignment: Text.AlignVCenter
                                    echoMode: TextInput.Password
                                    color: Tokens.text
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    onAccepted: {
                                        const pw = sudoInput.text;
                                        sudoInput.text = "";
                                        win.service.answerChallenge(pw);
                                    }

                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: "Enter password for pacman…"
                                        font: sudoInput.font
                                        color: Tokens.overlay0
                                        visible: sudoInput.text === ""
                                    }
                                }
                            }

                            Rectangle {
                                implicitHeight: 30
                                implicitWidth: authTxt.implicitWidth + 14
                                radius: 8
                                color: Tokens.accent

                                Text {
                                    id: authTxt
                                    anchors.centerIn: parent
                                    text: "Auth"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: Tokens.fontSizeXs
                                    font.weight: Font.Bold
                                    color: Tokens.accentText
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const pw = sudoInput.text;
                                        sudoInput.text = "";
                                        win.service.answerChallenge(pw);
                                    }
                                }
                            }
                        }

                        // Collapsible log viewer
                        Flickable {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 96
                            visible: win.showLogs && win.service.logs !== ""
                            contentWidth: width
                            contentHeight: logText.implicitHeight
                            clip: true

                            Text {
                                id: logText
                                width: parent.width
                                text: win.service.logs
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.subtext0
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }
                }

                // Package List
                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    model: Math.min(120, win.displayRows.length)

                    delegate: Rectangle {
                        id: pkgRow
                        required property int index
                        readonly property var rowData: win.displayRows[pkgRow.index] || ({})
                        readonly property bool isInstalled: !!pkgRow.rowData.installed
                        readonly property string updateVer: win.service.updates[pkgRow.rowData.name] || pkgRow.rowData.newVersion || ""

                        width: ListView.view.width
                        implicitHeight: pkgContent.implicitHeight + 12
                        radius: 10
                        color: pkgMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                        MouseArea {
                            id: pkgMouse
                            anchors.fill: parent
                            hoverEnabled: true
                        }

                        RowLayout {
                            id: pkgContent
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: pkgRow.rowData.name || ""
                                        font.family: Tokens.fontSans
                                        font.pixelSize: Tokens.fontSizeSm
                                        font.weight: Font.Bold
                                        color: Tokens.text
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: pkgRow.updateVer !== ""
                                              ? ((pkgRow.rowData.version || "") + " → " + pkgRow.updateVer)
                                              : (pkgRow.rowData.version || "")
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 10
                                        color: pkgRow.updateVer !== "" ? Tokens.green : Tokens.subtext0
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Text {
                                        visible: !!pkgRow.rowData.repo
                                        text: pkgRow.rowData.repo || ""
                                        font.family: Tokens.fontMono
                                        font.pixelSize: 10
                                        color: Tokens.accent
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: pkgRow.rowData.description || ""
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    color: Tokens.subtext1
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                            }

                            Rectangle {
                                visible: !win.service.busy
                                implicitHeight: 26
                                implicitWidth: pkgActTxt.implicitWidth + 14
                                radius: 7
                                color: pkgRow.isInstalled
                                       ? (pkgActMouse.containsMouse ? Tokens.red : Tokens.surface1)
                                       : (pkgActMouse.containsMouse ? Qt.lighter(Tokens.accent, 1.1) : Tokens.accent)

                                Text {
                                    id: pkgActTxt
                                    anchors.centerIn: parent
                                    text: pkgRow.isInstalled ? "Remove" : "Install"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                    color: pkgRow.isInstalled
                                           ? (pkgActMouse.containsMouse ? Tokens.crust : Tokens.text)
                                           : Tokens.accentText
                                }

                                MouseArea {
                                    id: pkgActMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (pkgRow.isInstalled) win.service.removePackage(pkgRow.rowData);
                                        else win.service.installPackage(pkgRow.rowData);
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: win.displayRows.length === 0
                        text: win.service.searching
                              ? "Searching…"
                              : (win.activeFilter === "updates" && win.service.query === ""
                                 ? "System is up to date"
                                 : "No matching packages")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        color: Tokens.subtext0
                    }
                }
            }
        }
    }
}
