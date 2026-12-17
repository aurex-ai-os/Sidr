pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Services.Mpris
import "../compat"
import "../LockscreenCustomization.js" as Customization
import "../../widgets/mond" as Mond

Item {
    id: root

    required property var settings
    property bool sample: false
    property bool interactive: true
    property real renderScale: 1

    readonly property var savedFrame: Customization.read(settings.mondMediaFrame)
    readonly property var appearance: Customization.read(settings.mondMediaAppearance)
    readonly property real requestedScale: {
        if (Number.isFinite(savedFrame.scale))
            return Math.max(0.5, Math.min(2.0, savedFrame.scale));
        return Math.max(0.5, Math.min(2.0, (settings.mondMediaScale ?? 100) / 100));
    }
    readonly property color resolvedTextColor: Config.resolveColor(settings.mondMediaTextColor, "#ffffff")
    readonly property color resolvedAccentColor: Config.resolveColor(settings.mondMediaAccentColor, "#e87d1e")
    readonly property real _faceScale: root.renderScale >= 0.5 ? root.renderScale : 1.0
    readonly property real _downscale: root.renderScale >= 0.5 ? 1.0 : Math.max(0.01, root.renderScale)

    readonly property var player: MprisController.activePlayer
    readonly property var svc: MprisController.mediaService
    readonly property bool useSvc: Boolean(root.svc && root.svc.hasPlayer && (!root.player || root.svc.activePlayer === root.player))
    readonly property bool hasPlayer: root.player !== null || Boolean(root.svc && root.svc.hasPlayer)
    readonly property bool isPlaying: root.useSvc
        ? Boolean(root.svc.isPlaying)
        : (root.player?.playbackState === MprisPlaybackState.Playing)

    readonly property string resolvedTitle: {
        if (root.useSvc) return root.svc.trackName;
        if (root.player) {
            const t = String(root.player.trackTitle || "").trim();
            return t !== "" ? t : (String(root.player.identity || "").trim() || "Playing Media");
        }
        return root.sample ? "DON'T LEAVE ME ALONE (FEAT. ANNE-MARIE)" : "QUIET DESK";
    }
    readonly property string resolvedArtist: {
        if (root.useSvc) return root.svc.artistName;
        if (root.player) {
            const a = String(root.player.trackArtist || "").trim();
            return a !== "" ? a : (String(root.player.identity || "").trim() || "Media");
        }
        return root.sample ? "DAVID GUETTA" : "NOTHING PLAYING";
    }
    readonly property real resolvedPosition: {
        if (root.useSvc) {
            void root.svc.posTick;
            return Math.max(0, Number(root.svc.trackedPos || 0));
        }
        if (root.player) return Math.max(0, Number(root.player.position || 0));
        return root.sample ? 183 : 0;
    }
    readonly property real resolvedLength: {
        if (root.useSvc) {
            const l = Number(root.svc.trackLength || 0);
            if (l > 0) return l;
        }
        if (root.player) {
            const l = Number(root.player.length || 0);
            if (l > 0) return l;
        }
        return root.sample && !root.hasPlayer ? 336 : 0;
    }

    readonly property real baseWidth: Math.max(1, measurement.implicitWidth)
    readonly property real baseHeight: Math.max(1, measurement.implicitHeight)
    readonly property real naturalWidth: baseWidth
    readonly property real naturalHeight: baseHeight

    visible: root.sample || root.hasPlayer
    opacity: (appearance.opacity ?? 100) / 100
    width: baseWidth * renderScale
    height: baseHeight * renderScale

    WidgetAppearance {
        widget: root
        style: root.appearance
        renderScale: root.renderScale
    }

    Timer {
        interval: 1000
        running: !root.sample && root.visible && root.isPlaying && !root.useSvc
        repeat: true
        onTriggered: MprisController.activePlayer?.positionChanged()
    }

    Mond.MondMediaFace {
        id: measurement
        visible: false
        scaleFactor: 1.0
        titleText: root.resolvedTitle
        artistText: root.resolvedArtist
        positionSec: root.resolvedPosition
        lengthSec: root.resolvedLength
        isPlaying: root.isPlaying
        hasPlayer: root.hasPlayer || root.sample
        showTimes: root.settings.mondMediaShowTimes ?? true
        showControls: root.settings.mondMediaShowControls ?? true
        textColor: root.resolvedTextColor
        accentColor: root.resolvedAccentColor
        shadowEnabled: false
    }

    Item {
        id: renderedFace
        width: face.implicitWidth
        height: face.implicitHeight
        transformOrigin: Item.TopLeft
        scale: root._downscale
        enabled: !root.sample && root.interactive

        Mond.MondMediaFace {
            id: face
            scaleFactor: root._faceScale
            titleText: root.resolvedTitle
            artistText: root.resolvedArtist
            positionSec: root.resolvedPosition
            lengthSec: root.resolvedLength
            isPlaying: root.isPlaying
            hasPlayer: root.hasPlayer || root.sample
            canGoPrevious: MprisController.canGoPrevious
            canGoNext: MprisController.canGoNext
            canTogglePlaying: MprisController.canTogglePlaying
            canSeek: Boolean(root.player?.canSeek)
            showTimes: root.settings.mondMediaShowTimes ?? true
            showControls: root.settings.mondMediaShowControls ?? true
            textColor: root.resolvedTextColor
            accentColor: root.resolvedAccentColor
            shadowEnabled: root.settings.mondMediaShadow === true

            onSeekRequested: function(fraction) {
                const p = MprisController.activePlayer;
                if (p && p.canSeek && root.resolvedLength > 0) {
                    const target = Math.max(0, Math.min(1, fraction)) * root.resolvedLength;
                    p.position = target;
                    if (root.useSvc && root.svc) {
                        root.svc.trackedPos = target;
                        root.svc.posTick++;
                    }
                }
            }
            onPreviousClicked: MprisController.previous()
            onPlayPauseClicked: MprisController.togglePlaying()
            onNextClicked: MprisController.next()
        }
    }
}
