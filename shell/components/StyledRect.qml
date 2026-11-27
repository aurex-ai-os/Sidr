import QtQuick
import QtQuick.Effects
import "../themes"

Item {
    id: root

    // Semantic surface variants: "bar", "popup", "pill", "focus", "internal"
    property string variant: "bar"
    property bool hovered: false
    property bool active: false
    property bool shadowEnabled: (root.variant === "bar" || root.variant === "popup")

    property alias color: glassRect.color
    property alias border: glassRect.border
    property alias radius: glassRect.radius

    readonly property color resolvedColor: {
        if (root.variant === "focus" || root.active) {
            return Tokens.accentMauve;
        }
        if (root.variant === "popup") {
            return Tokens.glassElevated;
        }
        if (root.variant === "pill" || root.variant === "internal") {
            return root.hovered ? Tokens.pillHover : Tokens.glassRecessed;
        }
        return Tokens.glassBase;
    }

    readonly property color resolvedBorder: {
        if (root.variant === "focus" || root.active) {
            return "transparent";
        }
        if (root.variant === "popup" || root.variant === "bar") {
            return Tokens.rimHighlight;
        }
        return "transparent";
    }

    readonly property int resolvedBorderWidth: {
        if (root.variant === "bar" || root.variant === "popup") {
            return 1;
        }
        return 0;
    }

    readonly property int resolvedRadius: {
        if (root.variant === "pill" || root.variant === "focus") {
            return 12;
        }
        if (root.variant === "internal") {
            return 10;
        }
        if (root.variant === "popup") {
            return 18;
        }
        return 16;
    }

    MultiEffect {
        id: ambientShadow
        anchors.fill: glassRect
        source: glassRect
        visible: root.shadowEnabled && !Tokens.reducedMotion && glassRect.color.a > 0.01
        z: -1
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: Tokens.shadowColor
        shadowOpacity: root.variant === "popup" ? 0.24 : 0.20
        shadowBlur: root.variant === "popup" ? 0.55 : 0.35
        shadowHorizontalOffset: 0
        shadowVerticalOffset: root.variant === "popup" ? 6 : 3
    }

    Rectangle {
        id: glassRect
        anchors.fill: parent
        visible: !ambientShadow.visible
        color: root.resolvedColor
        border.width: root.resolvedBorderWidth
        border.color: root.resolvedBorder
        radius: root.resolvedRadius

        Behavior on color {
            ColorAnimation { duration: Tokens.animFast }
        }

        Behavior on border.color {
            ColorAnimation { duration: Tokens.animFast }
        }
    }

    // Subtle top-lit specular glass sheen on primary floating surfaces
    Rectangle {
        anchors.fill: parent
        anchors.margins: glassRect.border.width
        radius: Math.max(0, glassRect.radius - glassRect.border.width)
        visible: (root.variant === "bar" || root.variant === "popup") && glassRect.color.a > 0.01
        color: "transparent"

        gradient: Gradient {
            GradientStop { position: 0.0; color: Tokens.rimSpecularTop }
            GradientStop { position: 0.16; color: "#05ffffff" }
            GradientStop { position: 0.45; color: "transparent" }
        }
    }
}
