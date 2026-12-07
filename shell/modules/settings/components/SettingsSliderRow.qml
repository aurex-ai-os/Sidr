import QtQuick
import QtQuick.Layouts
import "../../../themes"

Item {
    id: sliderRoot

    property string label: ""
    property string description: ""
    property real value: 0
    property real from: 0
    property real to: 100
    property real stepSize: 1
    property string suffix: ""
    property int decimals: 0

    signal valueEdited(real newValue)

    readonly property real norm: {
        const span = sliderRoot.to - sliderRoot.from;
        if (span <= 0) return 0;
        return Math.max(0, Math.min(1, (sliderRoot.value - sliderRoot.from) / span));
    }

    function applyRatio(r) {
        const clamped = Math.max(0, Math.min(1, r));
        let raw = sliderRoot.from + clamped * (sliderRoot.to - sliderRoot.from);
        if (sliderRoot.stepSize > 0) {
            raw = Math.round((raw - sliderRoot.from) / sliderRoot.stepSize) * sliderRoot.stepSize + sliderRoot.from;
        }
        const bounded = Math.max(sliderRoot.from, Math.min(sliderRoot.to, raw));
        const factor = Math.pow(10, Math.max(0, sliderRoot.decimals + 2));
        sliderRoot.valueEdited(Math.round(bounded * factor) / factor);
    }

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight

    ColumnLayout {
        id: col
        anchors.fill: parent
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: sliderRoot.label
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.Medium
                    color: Tokens.text
                    wrapMode: Text.WordWrap
                }

                Text {
                    Layout.fillWidth: true
                    visible: sliderRoot.description !== ""
                    text: sliderRoot.description
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                }
            }

            Text {
                text: (sliderRoot.decimals > 0
                       ? sliderRoot.value.toFixed(sliderRoot.decimals)
                       : String(Math.round(sliderRoot.value))) + sliderRoot.suffix
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: Tokens.accentMauve
            }
        }

        Item {
            Layout.fillWidth: true
            implicitHeight: 20

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 6
                radius: 3
                color: Tokens.surface1

                Rectangle {
                    height: parent.height
                    width: sliderRoot.norm * parent.width
                    radius: 3
                    color: Tokens.accentMauve
                }

                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(parent.width - width, sliderRoot.norm * parent.width - width / 2))
                    color: Tokens.text
                    border.width: 2
                    border.color: Tokens.accentMauve
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onPressed: function(mouse) {
                    if (width > 0) sliderRoot.applyRatio(mouse.x / width);
                }
                onPositionChanged: function(mouse) {
                    if (pressed && width > 0) sliderRoot.applyRatio(mouse.x / width);
                }
                onWheel: function(wheel) {
                    if (!(wheel.modifiers & Qt.ControlModifier)) {
                        wheel.accepted = false;
                        return;
                    }
                    const dir = wheel.angleDelta.y > 0 ? 1 : (wheel.angleDelta.y < 0 ? -1 : 0);
                    if (dir === 0) return;
                    const step = sliderRoot.stepSize > 0 ? sliderRoot.stepSize : ((sliderRoot.to - sliderRoot.from) / 20);
                    const next = Math.max(sliderRoot.from, Math.min(sliderRoot.to, sliderRoot.value + dir * step));
                    const factor = Math.pow(10, Math.max(0, sliderRoot.decimals + 2));
                    sliderRoot.valueEdited(Math.round(next * factor) / factor);
                    wheel.accepted = true;
                }
            }
        }
    }
}
