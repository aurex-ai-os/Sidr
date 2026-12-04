pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import "../../../themes"

ClippingRectangle {
    id: root

    property string variant: "common"
    property bool enableShadow: false
    property bool enableBorder: true
    property bool animateRadius: true
    property real backgroundOpacity: -1
    property color itemColor: {
        if (root.variant === "primary" || root.variant === "primaryfocus") return Tokens.accentText;
        if (root.variant === "error") return Tokens.crust;
        return Tokens.text;
    }
    property color item: root.itemColor

    clip: true
    antialiasing: true
    contentUnderBorder: true
    radius: Tokens.radiusMd

    color: {
        let baseCol = Tokens.glassElevated;
        if (root.variant === "primary") baseCol = Tokens.accentMauve;
        else if (root.variant === "primaryfocus") baseCol = Qt.lighter(Tokens.accentMauve, 1.12);
        else if (root.variant === "focus") baseCol = Tokens.surface1;
        else if (root.variant === "internalbg" || root.variant === "common") baseCol = Tokens.surface0;
        else if (root.variant === "error") baseCol = Tokens.red;
        else if (root.variant === "bg") baseCol = Tokens.base;
        if (root.backgroundOpacity >= 0) {
            return Qt.rgba(baseCol.r, baseCol.g, baseCol.b, root.backgroundOpacity);
        }
        return baseCol;
    }

    border.width: root.enableBorder && (root.variant === "popup" || root.variant === "bg" || root.variant === "common") ? 1 : 0
    border.color: Tokens.rimHighlight

    Behavior on color {
        enabled: !Tokens.reducedMotion
        ColorAnimation { duration: Tokens.animFast }
    }
}
