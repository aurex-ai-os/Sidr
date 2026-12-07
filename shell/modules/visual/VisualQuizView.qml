pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"

// Interactive Quiz deck with instant answer validation & explanation reveal in Sidr glass theme
ColumnLayout {
    id: quizRoot
    property var blockData: ({})
    property var selectedAnswers: ({})
    spacing: 8

    Repeater {
        model: (quizRoot.blockData && Array.isArray(quizRoot.blockData.questions)) ? quizRoot.blockData.questions : []
        delegate: Rectangle {
            id: qCard
            required property var modelData
            required property int index
            readonly property int picked: (quizRoot.selectedAnswers[index] !== undefined) ? quizRoot.selectedAnswers[index] : -1
            readonly property int correctIdx: Number(modelData.answer_index || 0)

            Layout.fillWidth: true
            implicitHeight: qCol.implicitHeight + 14
            radius: 8
            color: Tokens.glassRecessed
            border.color: Tokens.rimSubtle
            border.width: 1

            ColumnLayout {
                id: qCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 7
                spacing: 5

                Text {
                    Layout.fillWidth: true
                    text: "Q" + (qCard.index + 1) + ". " + String(qCard.modelData.prompt || "")
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Tokens.text
                    wrapMode: Text.WordWrap
                }

                Repeater {
                    model: Array.isArray(qCard.modelData.options) ? qCard.modelData.options : []
                    delegate: Rectangle {
                        id: optPill
                        required property string modelData
                        required property int index
                        readonly property bool isPicked: qCard.picked === index
                        readonly property bool answered: qCard.picked >= 0
                        readonly property bool isRight: index === qCard.correctIdx

                        Layout.fillWidth: true
                        implicitHeight: optTxt.implicitHeight + 8
                        radius: 6
                        color: answered
                               ? (isRight ? Qt.rgba(Tokens.green.r, Tokens.green.g, Tokens.green.b, 0.20)
                                          : (isPicked ? Qt.rgba(Tokens.red.r, Tokens.red.g, Tokens.red.b, 0.20) : Tokens.surface0))
                               : Tokens.surface0
                        border.width: 1
                        border.color: answered
                                      ? (isRight ? Tokens.green : (isPicked ? Tokens.red : Tokens.rimSubtle))
                                      : Tokens.rimSubtle

                        Text {
                            id: optTxt
                            anchors.fill: parent
                            anchors.margins: 5
                            text: optPill.modelData
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.text
                            wrapMode: Text.WordWrap
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const next = Object.assign({}, quizRoot.selectedAnswers);
                                next[qCard.index] = optPill.index;
                                quizRoot.selectedAnswers = next;
                            }
                        }
                    }
                }

                Text {
                    visible: qCard.picked >= 0 && String(qCard.modelData.explanation || "") !== ""
                    Layout.fillWidth: true
                    text: String(qCard.modelData.explanation || "")
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
