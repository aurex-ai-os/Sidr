pragma ComponentBehavior: Bound

import QtQuick
import "../compat"
import "../LockscreenCustomization.js" as Customization
import "../../widgets/mond" as Mond

Item {
    id: root

    required property var settings
    property bool live: true
    property real renderScale: 1
    property date currentTime: live ? new Date() : new Date(2026, 10, 22, 11, 33, 28)

    readonly property var savedFrame: Customization.read(settings.mondClockFrame)
    readonly property var appearance: Customization.read(settings.mondClockAppearance)
    readonly property real requestedScale: {
        if (Number.isFinite(savedFrame.scale))
            return Math.max(0.5, Math.min(2.0, savedFrame.scale));
        return Math.max(0.5, Math.min(2.0, (settings.mondClockScale ?? 100) / 100));
    }
    readonly property color resolvedTextColor: Config.resolveColor(settings.mondClockTextColor, "#ffffff")
    readonly property color resolvedAccentColor: Config.resolveColor(settings.mondClockAccentColor, "#e87d1e")
    readonly property real _faceScale: root.renderScale >= 0.5 ? root.renderScale : 1.0
    readonly property real _downscale: root.renderScale >= 0.5 ? 1.0 : Math.max(0.01, root.renderScale)

    readonly property real baseWidth: Math.max(1, measurement.implicitWidth)
    readonly property real baseHeight: Math.max(1, measurement.implicitHeight)
    readonly property real naturalWidth: baseWidth
    readonly property real naturalHeight: baseHeight

    opacity: (appearance.opacity ?? 100) / 100
    width: baseWidth * renderScale
    height: baseHeight * renderScale

    WidgetAppearance {
        widget: root
        style: root.appearance
        renderScale: root.renderScale
    }

    Mond.MondClockFace {
        id: measurement
        visible: false
        scaleFactor: 1.0
        fontStyle: root.settings.mondClockFontStyle || "stencil"
        use12h: root.settings.mondClockUse12h ?? true
        showDashes: root.settings.mondClockShowDashes ?? true
        textColor: root.resolvedTextColor
        accentColor: root.resolvedAccentColor
        shadowEnabled: false
        currentDate: root.currentTime
    }

    Item {
        id: renderedFace
        width: face.implicitWidth
        height: face.implicitHeight
        transformOrigin: Item.TopLeft
        scale: root._downscale

        Mond.MondClockFace {
            id: face
            scaleFactor: root._faceScale
            fontStyle: root.settings.mondClockFontStyle || "stencil"
            use12h: root.settings.mondClockUse12h ?? true
            showDashes: root.settings.mondClockShowDashes ?? true
            textColor: root.resolvedTextColor
            accentColor: root.resolvedAccentColor
            shadowEnabled: root.settings.mondClockShadow === true
            currentDate: root.currentTime
        }
    }

    Timer {
        interval: 1000
        running: root.live
        repeat: true
        onTriggered: root.currentTime = new Date()
    }
}
