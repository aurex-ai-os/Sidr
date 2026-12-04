import QtQuick
import "../../themes"

Item {
    id: root

    property Item targetItem: null
    property real dismissOvershoot: 20
    property real parentWidth: 0
    property bool isDiscardAll: false

    signal destroyFinished()

    ParallelAnimation {
        id: destroyAnimation
        running: false

        NumberAnimation {
            target: root.targetItem ? root.targetItem.anchors : null
            property: "leftMargin"
            to: root.parentWidth / 8 + root.dismissOvershoot
            duration: Tokens.animNormal
            easing.type: Easing.OutBack
            easing.overshoot: 1.1
        }

        NumberAnimation {
            target: root.targetItem
            property: "scale"
            from: 1.0
            to: 0.8
            duration: Tokens.animNormal
            easing.type: Easing.OutQuad
        }

        NumberAnimation {
            target: root.targetItem
            property: "opacity"
            from: 1.0
            to: 0.0
            duration: Tokens.animNormal
            easing.type: Easing.OutQuad
        }

        onFinished: {
            root.destroyFinished();
        }
    }

    function startDestroy() {
        if (Tokens.reducedMotion) {
            if (root.targetItem) {
                root.targetItem.opacity = 0.0;
            }
            root.destroyFinished();
            return;
        }
        destroyAnimation.running = true;
    }
}
