pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: root

    property bool lockscreenVisible: false
    property int videoSyncTick: 0
    property string settingsTargetScreenName: Quickshell.screens.length > 0 ? Quickshell.screens[0].name : ""
    property var sidrConfigStore: null

    readonly property var wallpaperManager: QtObject {
        readonly property string wallpaperDir: (root.sidrConfigStore && root.sidrConfigStore.wallpaperDir)
                                             ? String(root.sidrConfigStore.wallpaperDir)
                                             : ((Quickshell.env("HOME") || "/home/hell") + "/Pictures")
        readonly property string effectiveWallpaper: (root.sidrConfigStore && root.sidrConfigStore.wallpaperPath)
                                                   ? String(root.sidrConfigStore.wallpaperPath)
                                                   : "/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg"
        readonly property string currentWallpaper: effectiveWallpaper
        function getLockscreenFramePath(p) { return p; }
    }

    function wallpaperForScreen(_screenName) {
        return root.wallpaperManager;
    }
}
