import QtQuick
import QtQuick.Effects
import "../themes"

Item {
    id: iconRoot

    property string name: ""
    property int size: 16
    property color color: Tokens.text

    implicitWidth: iconRoot.size
    implicitHeight: iconRoot.size

    Image {
        id: img
        anchors.fill: parent
        source: iconRoot.name !== "" ? ("../assets/icons/" + iconRoot.name + ".svg") : ""
        sourceSize.width: iconRoot.size * 2
        sourceSize.height: iconRoot.size * 2
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        visible: false
    }

    MultiEffect {
        anchors.fill: img
        source: img
        visible: img.status === Image.Ready
        colorization: 1.0
        colorizationColor: iconRoot.color
    }
}
