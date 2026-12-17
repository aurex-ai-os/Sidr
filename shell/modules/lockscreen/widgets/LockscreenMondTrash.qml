pragma ComponentBehavior: Bound

import QtQuick
import "../compat"
import "../LockscreenCustomization.js" as Customization
import "../../widgets" as Widgets
import "../../widgets/mond" as Mond

Item {
    id: root

    required property var settings
    property bool sample: false
    property real renderScale: 1

    readonly property var savedFrame: Customization.read(settings.mondTrashFrame)
    readonly property var appearance: Customization.read(settings.mondTrashAppearance)
    readonly property real requestedScale: {
        if (Number.isFinite(savedFrame.scale))
            return Math.max(0.5, Math.min(2.0, savedFrame.scale));
        return Math.max(0.5, Math.min(2.0, (settings.mondTrashScale ?? 100) / 100));
    }
    readonly property color resolvedTextColor: Config.resolveColor(settings.mondTrashTextColor, "#ffffff")
    readonly property color resolvedAccentColor: Config.resolveColor(settings.mondTrashAccentColor, "#e87d1e")
    readonly property real _faceScale: root.renderScale >= 0.5 ? root.renderScale : 1.0
    readonly property real _downscale: root.renderScale >= 0.5 ? 1.0 : Math.max(0.01, root.renderScale)

    readonly property real baseWidth: Math.max(1, measurement.implicitWidth)
    readonly property real baseHeight: Math.max(1, measurement.implicitHeight)
    readonly property real naturalWidth: baseWidth
    readonly property real naturalHeight: baseHeight

    opacity: (appearance.opacity ?? 100) / 100
    width: baseWidth * renderScale
    height: baseHeight * renderScale

    Widgets.TrashService {
        id: trashSvc
        active: root.visible && !root.sample
    }

    Connections {
        target: GlobalStates
        function onLockscreenVisibleChanged() {
            if (GlobalStates.lockscreenVisible && root.visible && !root.sample) {
                trashSvc.refresh();
            }
        }
    }

    WidgetAppearance {
        widget: root
        style: root.appearance
        renderScale: root.renderScale
    }

    readonly property int displayCount: root.sample && trashSvc.fileCount === 0 ? 12 : trashSvc.fileCount
    readonly property string displayFormattedCount: root.sample && trashSvc.fileCount === 0 ? "12" : trashSvc.formattedCount
    readonly property string displayFormattedSize: root.sample && trashSvc.fileCount === 0 ? "42 MB" : trashSvc.formattedSize

    Mond.MondTrashFace {
        id: measurement
        visible: false
        scaleFactor: 1.0
        alignment: root.settings.mondTrashAlign === "left" ? "left" : "right"
        labelText: root.settings.mondTrashLabel || "RECYCLE BIN"
        fileCount: root.displayCount
        formattedCount: root.displayFormattedCount
        formattedSize: root.displayFormattedSize
        interactive: false
        shadowEnabled: false
    }

    Item {
        id: renderedFace
        width: face.implicitWidth
        height: face.implicitHeight
        transformOrigin: Item.TopLeft
        scale: root._downscale

        Mond.MondTrashFace {
            id: face
            scaleFactor: root._faceScale
            alignment: root.settings.mondTrashAlign === "left" ? "left" : "right"
            labelText: root.settings.mondTrashLabel || "RECYCLE BIN"
            fileCount: root.displayCount
            formattedCount: root.displayFormattedCount
            formattedSize: root.displayFormattedSize
            textColor: root.resolvedTextColor
            accentColor: root.resolvedAccentColor
            interactive: false
            shadowEnabled: root.settings.mondTrashShadow === true
        }
    }
}
