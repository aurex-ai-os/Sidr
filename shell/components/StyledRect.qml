import QtQuick
import "../themes"

Rectangle {
    id: root

    // Semantic surface variants: "bar", "popup", "pill", "focus", "internal"
    property string variant: "bar"
    property bool hovered: false
    property bool active: false

    readonly property color resolvedColor: {
        if (root.variant === "focus" || root.active) {
            return Tokens.accentMauve;
        }
        if (root.variant === "popup") {
            return Tokens.glassElevated;
        }
        if (root.variant === "pill") {
            return root.hovered ? Tokens.pillHover : Tokens.glassRecessed;
        }
        if (root.variant === "internal") {
            return root.hovered ? Tokens.surface1 : Tokens.surface0;
        }
        return Tokens.glassBase;
    }

    readonly property color resolvedBorder: {
        if (root.variant === "focus" || root.active) {
            return Tokens.accentLavender;
        }
        if (root.variant === "popup") {
            return Tokens.borderActive;
        }
        if (root.variant === "internal") {
            return root.hovered ? Tokens.rimSubtle : Tokens.surface1;
        }
        return Tokens.rimSubtle;
    }

    readonly property int resolvedRadius: {
        if (root.variant === "pill" || root.variant === "focus") {
            return Tokens.radiusMd;
        }
        if (root.variant === "internal") {
            return Tokens.radiusSm;
        }
        return Tokens.radiusLg;
    }

    color: root.resolvedColor
    border.width: 1
    border.color: root.resolvedBorder
    radius: root.resolvedRadius

    Behavior on color {
        ColorAnimation { duration: Tokens.animFast }
    }

    Behavior on border.color {
        ColorAnimation { duration: Tokens.animFast }
    }

    // 1px inner specular highlight rim
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, root.radius - 1)
        color: "transparent"
        border.width: 1
        border.color: Tokens.rimHighlight
        visible: root.variant !== "internal"
    }
}
