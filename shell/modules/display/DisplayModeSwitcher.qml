pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../themes"
import "../../components"
import "./DisplayLogic.js" as Logic

Item {
    id: root

    property bool locked: false
    property var outputs: []
    property string target: ""
    property bool opened: false
    property bool opening: false
    property int openingSerial: 0
    property int focused: 0
    property var controller: null
    property int pendingSteps: 0
    property double lastTrigger: 0

    readonly property bool isLaptop: Logic.hasLaptopPanel(root.outputs)
    readonly property var labels: root.isLaptop
                                  ? ["Laptop only", "Mirror", "Extend", "External only"]
                                  : ["Primary only", "Mirror", "Extend", "External only"]
    readonly property var externals: Logic.external(root.outputs)
    readonly property int currentMode: Logic.mode(root.outputs, root.target)

    function notify(message) {
        Quickshell.execDetached(["notify-send", "-a", "Display Mode", "-t", "3500", "Display Mode", String(message)]);
    }

    function delay(ms) {
        return new Promise(function(resolve) {
            const timer = timerFactory.createObject(root, { interval: ms });
            timer.triggered.connect(function() {
                resolve();
                timer.destroy();
            });
            timer.start();
        });
    }

    function run(args) {
        return new Promise(function(resolve, reject) {
            const p = processFactory.createObject(root, { command: args });
            p.exited.connect(function(code, status) {
                const result = p.stdout.text;
                if (code === 0 && status === 0) resolve(result);
                else reject(Error("Compositor command failed"));
                p.destroy();
            });
            p.running = true;
        });
    }

    function query() {
        return root.run(["hyprctl", "monitors", "all", "-j"]).then(function(text) {
            const data = JSON.parse(text);
            if (!Array.isArray(data)) throw Error("Invalid compositor response");
            root.outputs = data;
            return data;
        });
    }

    function setMonitor(s) {
        return root.run(["hyprctl", "eval", Logic.lua(s)]);
    }

    function close() {
        dismissTimer.stop();
        root.opened = false;
        root.opening = false;
        root.pendingSteps = 0;
        ++root.openingSerial;
    }

    function navigate(step) {
        root.focused = (root.focused + step + 4) % 4;
        root.lastTrigger = Date.now();
        dismissTimer.interval = 1200;
        dismissTimer.restart();
    }

    function toggle() {
        if (root.locked) return;
        root.lastTrigger = Date.now();
        if (root.opened) {
            root.navigate(1);
            return;
        }
        if (root.opening) {
            ++root.pendingSteps;
            return;
        }
        const ticket = ++root.openingSerial;
        root.pendingSteps = 0;
        root.opening = true;
        root.query().then(function(data) {
            if (ticket !== root.openingSerial) return;
            if (!Logic.internal(data)) {
                root.notify("No primary display identified");
                return;
            }
            const ext = Logic.external(data);
            if (!ext.some(m => m.name === root.target)) {
                root.target = ext.length ? ext[0].name : "";
            }
            const active = data.find(m => m.focused);
            panel.screen = Quickshell.screens.find(s => active && s.name === active.name) || Quickshell.screens[0];
            root.focused = ((root.currentMode >= 0 ? root.currentMode : 0) + root.pendingSteps) % 4;
            root.opened = true;
            dismissTimer.interval = Math.max(1, 1200 - (Date.now() - root.lastTrigger));
            dismissTimer.restart();
            Qt.callLater(function() { keyScope.forceActiveFocus(); });
        }).catch(function(e) {
            root.notify(String(e.message || e));
        }).then(function() {
            if (ticket === root.openingSerial) root.opening = false;
        });
    }

    function apply(index) {
        root.close();
        if (index !== 0 && !root.externals.length) {
            root.notify("No external display connected");
            return;
        }
        if (root.currentMode === index) return;
        root.controller.apply(index, root.target).then(function() {
            root.notify(root.labels[index] + " applied");
        }, function(e) {
            root.notify(String(e.message || e));
        });
    }

    onLockedChanged: {
        if (root.locked) root.close();
    }

    Timer {
        id: dismissTimer
        interval: 1200
        onTriggered: {
            if (root.opened) root.apply(root.focused);
        }
    }

    Component.onCompleted: {
        root.controller = new Logic.Controller({
            query: root.query,
            set: root.setMonitor,
            delay: root.delay
        });
        recovery.start();
    }

    Component.onDestruction: {
        if (root.controller) root.controller.cancel();
    }

    Component { id: timerFactory; Timer {} }

    Component {
        id: processFactory
        Process {
            id: commandProcess
            stdout: StdioCollector {}
            stderr: StdioCollector {}
            property Timer watchdog: Timer {
                interval: 4000
                running: commandProcess.running
                onTriggered: commandProcess.signal(9)
            }
        }
    }

    // Automatic recovery if an external monitor is unplugged while primary was disabled
    Timer {
        id: recovery
        interval: 2500
        repeat: true
        onTriggered: {
            if (!root.controller || root.controller.busy || root.opening) return;
            root.query().then(function(data) {
                const i = Logic.internal(data);
                if (i && !Logic.enabled(i) && !Logic.external(data).some(Logic.enabled)) {
                    root.controller.apply(0, "").then(function() {
                        root.notify("Primary display restored");
                    }, function(e) {
                        root.notify(String(e.message || e));
                    });
                }
            }, function() {});
        }
    }

    PanelWindow {
        id: panel
        visible: root.opened
        color: "transparent"
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "ai-native-shell-displaymode"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        MouseArea {
            anchors.fill: parent
            onClicked: root.close()
        }

        StyledRect {
            id: card
            variant: "popup"
            radius: 18
            width: Math.min(548, panel.width - 32)
            height: keyScope.height + 24
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 36

            MouseArea {
                anchors.fill: parent
                onClicked: function(mouse) { mouse.accepted = true; }
            }

            Column {
                id: content
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }

                FocusScope {
                    id: keyScope
                    width: parent.width
                    height: 112

                    Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Escape) root.close();
                        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) root.navigate(-1);
                        else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) root.navigate(1);
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) root.apply(root.focused);
                        else if (event.key === Qt.Key_Menu && root.externals.length > 1) targetPicker.popup();
                        else return;
                        event.accepted = true;
                    }

                    Menu {
                        id: targetPicker
                        onOpened: dismissTimer.stop()
                        onClosed: { if (root.opened) root.navigate(0); }

                        Repeater {
                            model: root.externals
                            MenuItem {
                                required property var modelData
                                text: modelData.name
                                checkable: true
                                checked: root.target === modelData.name
                                onTriggered: root.target = modelData.name
                            }
                        }
                    }

                    Row {
                        anchors.fill: parent
                        spacing: 8

                        Repeater {
                            model: 4
                            delegate: Button {
                                id: modeBtn
                                required property int index
                                readonly property bool isCurrent: root.currentMode === modeBtn.index
                                readonly property bool isFocused: root.focused === modeBtn.index
                                readonly property bool disabledChoice: modeBtn.index !== 0 && root.externals.length === 0

                                width: (keyScope.width - 24) / 4
                                height: keyScope.height
                                hoverEnabled: true
                                opacity: modeBtn.disabledChoice ? 0.45 : 1.0
                                onClicked: root.apply(modeBtn.index)

                                background: Rectangle {
                                    radius: 12
                                    color: modeBtn.isCurrent
                                           ? Tokens.accent
                                           : (modeBtn.hovered ? Tokens.pillHover : Tokens.glassRecessed)
                                    border.width: modeBtn.isFocused ? 2 : 1
                                    border.color: modeBtn.isFocused
                                                  ? (modeBtn.isCurrent ? Tokens.text : Tokens.accent)
                                                  : Tokens.rimHighlight

                                    Behavior on color {
                                        enabled: !Tokens.reducedMotion
                                        ColorAnimation { duration: Tokens.animFast }
                                    }
                                }

                                contentItem: Item {
                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 8

                                        DisplayIcon {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: 44
                                            height: 40
                                            mode: modeBtn.index
                                            color: modeBtn.isCurrent ? Tokens.accentText : Tokens.text
                                        }

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: root.labels[modeBtn.index]
                                            color: modeBtn.isCurrent ? Tokens.accentText : Tokens.text
                                            font.family: Tokens.fontSans
                                            font.pixelSize: Tokens.fontSizeSm
                                            font.weight: Font.Bold
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        acceptedButtons: Qt.RightButton
                                        onClicked: {
                                            if (root.externals.length > 1) targetPicker.popup();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
