pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Mpris
import "../../../themes"
import "../../../components"
import "../mond"

Item {
    id: card

    property var configStore: null
    property var mediaService: null
    property string sizePreset: "medium"

    readonly property bool frameless: (card.configStore && card.configStore.mondStyleFrameless !== undefined)
                                      ? Boolean(card.configStore.mondStyleFrameless)
                                      : true
    readonly property color accentColor: (card.configStore && card.configStore.mondAccentColor && card.configStore.mondAccentColor !== "")
                                         ? card.configStore.mondAccentColor
                                         : "#e87d1e"
    readonly property color textColor: (card.configStore && card.configStore.mondTextColor && card.configStore.mondTextColor !== "")
                                       ? card.configStore.mondTextColor
                                       : (card.frameless ? "#ffffff" : Tokens.text)
    readonly property bool showTimes: (card.configStore && card.configStore.mondMediaShowTimes !== undefined)
                                      ? Boolean(card.configStore.mondMediaShowTimes)
                                      : true
    readonly property bool showControls: (card.configStore && card.configStore.mondMediaShowControls !== undefined)
                                         ? Boolean(card.configStore.mondMediaShowControls)
                                         : true
    readonly property real scaleFactor: card.sizePreset === "compact" ? 0.86 : (card.sizePreset === "expanded" ? 1.15 : 1.0)
    readonly property int pad: card.frameless ? 6 : 16

    readonly property var activePlayer: {
        if (card.mediaService) return card.mediaService.activePlayer;
        const list = Mpris.players ? Mpris.players.values : [];
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool hasPlayer: card.mediaService ? card.mediaService.hasPlayer : (card.activePlayer !== null)
    readonly property bool isPlaying: card.mediaService ? card.mediaService.isPlaying : (card.hasPlayer && card.activePlayer.isPlaying)

    readonly property string trackName: {
        if (!card.hasPlayer) return "NOTHING PLAYING";
        if (card.mediaService) return card.mediaService.trackName;
        const t = card.activePlayer.trackTitle || "";
        return t !== "" ? t : (card.activePlayer.identity || "PLAYING MEDIA");
    }

    readonly property string artistName: {
        if (!card.hasPlayer) return "NO ACTIVE PLAYER";
        if (card.mediaService) return card.mediaService.artistName;
        const a = card.activePlayer.trackArtist || "";
        return a !== "" ? a : (card.activePlayer.identity || "MEDIA");
    }

    readonly property real positionSec: {
        if (!card.hasPlayer) return 0;
        if (card.mediaService) {
            void card.mediaService.posTick;
            return Math.max(0, Number(card.mediaService.trackedPos || 0));
        }
        return Math.max(0, Number(card.activePlayer.position || 0));
    }

    readonly property real lengthSec: {
        if (!card.hasPlayer) return 0;
        if (card.mediaService) return Math.max(0, Number(card.mediaService.trackLength || 0));
        return Math.max(0, Number(card.activePlayer.length || 0));
    }

    // Fallback lightweight position tick only if mediaService is not passed
    Timer {
        interval: 1000
        running: !card.mediaService && card.visible && card.isPlaying
        repeat: true
        onTriggered: {
            if (card.activePlayer) card.activePlayer.positionChanged();
        }
    }

    implicitWidth: Math.max(Math.round(316 * card.scaleFactor), mediaFace.implicitWidth + card.pad * 2)
    implicitHeight: mediaFace.implicitHeight + card.pad * 2

    StyledRect {
        anchors.fill: parent
        variant: "popup"
        radius: 22
        visible: !card.frameless
    }

    MondMediaFace {
        id: mediaFace
        anchors.fill: parent
        anchors.margins: card.pad
        titleText: card.trackName
        artistText: card.artistName
        positionSec: card.positionSec
        lengthSec: card.lengthSec
        isPlaying: card.isPlaying
        hasPlayer: card.hasPlayer
        canGoPrevious: Boolean(card.activePlayer && card.activePlayer.canGoPrevious)
        canGoNext: Boolean(card.activePlayer && card.activePlayer.canGoNext)
        canTogglePlaying: Boolean(card.activePlayer && card.activePlayer.canTogglePlaying)
        canSeek: Boolean(card.activePlayer && card.activePlayer.positionSupported)
        showTimes: card.showTimes
        showControls: card.showControls
        scaleFactor: card.scaleFactor
        textColor: card.textColor
        accentColor: card.accentColor
        shadowEnabled: card.frameless

        onSeekRequested: function(fraction) {
            if (card.mediaService) {
                card.mediaService.seekToFraction(fraction);
            } else if (card.activePlayer && card.activePlayer.positionSupported && card.lengthSec > 0) {
                card.activePlayer.position = Math.max(0, Math.min(1, fraction)) * card.lengthSec;
            }
        }
        onPreviousClicked: {
            if (card.activePlayer && card.activePlayer.canGoPrevious) {
                card.activePlayer.previous();
            }
        }
        onPlayPauseClicked: {
            if (card.activePlayer && card.activePlayer.canTogglePlaying) {
                card.activePlayer.togglePlaying();
            }
        }
        onNextClicked: {
            if (card.activePlayer && card.activePlayer.canGoNext) {
                card.activePlayer.next();
            }
        }
    }
}
