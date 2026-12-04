pragma Singleton
import QtQuick
import Quickshell.Services.Mpris

QtObject {
    id: root

    property var mediaService: null

    readonly property var filteredPlayers: {
        const vals = Mpris.players ? Mpris.players.values : [];
        const out = [];
        for (let i = 0; i < vals.length; i++) {
            if (vals[i]) out.push(vals[i]);
        }
        return out;
    }

    property var _selectedPlayer: null
    readonly property var activePlayer: {
        if (root._selectedPlayer && root.filteredPlayers.indexOf(root._selectedPlayer) >= 0)
            return root._selectedPlayer;
        if (root.mediaService && root.mediaService.activePlayer)
            return root.mediaService.activePlayer;
        for (let i = 0; i < root.filteredPlayers.length; i++) {
            if (root.filteredPlayers[i].isPlaying) return root.filteredPlayers[i];
        }
        return root.filteredPlayers.length > 0 ? root.filteredPlayers[0] : null;
    }

    readonly property bool canGoNext: !!(root.activePlayer && root.activePlayer.canGoNext)
    readonly property bool canGoPrevious: !!(root.activePlayer && root.activePlayer.canGoPrevious)
    readonly property bool canTogglePlaying: !!(root.activePlayer && root.activePlayer.canTogglePlaying)
    readonly property bool shuffleSupported: !!(root.activePlayer && root.activePlayer.shuffleSupported)
    readonly property bool loopSupported: !!(root.activePlayer && root.activePlayer.loopSupported)
    readonly property bool hasShuffle: !!(root.activePlayer && root.activePlayer.shuffle)
    readonly property int loopState: root.activePlayer ? (root.activePlayer.loopState || 0) : 0

    function setActivePlayer(p) { root._selectedPlayer = p; }
    function cyclePlayer(step) {
        const list = root.filteredPlayers;
        if (list.length <= 1) return;
        const idx = list.indexOf(root.activePlayer);
        const nextIdx = (idx + (step || 1) + list.length) % list.length;
        root._selectedPlayer = list[nextIdx];
    }
    function togglePlaying() { if (root.activePlayer && root.activePlayer.canTogglePlaying) root.activePlayer.togglePlaying(); }
    function next() { if (root.activePlayer && root.activePlayer.canGoNext) root.activePlayer.next(); }
    function previous() { if (root.activePlayer && root.activePlayer.canGoPrevious) root.activePlayer.previous(); }
    function setShuffle(v) { if (root.activePlayer && root.activePlayer.shuffleSupported) root.activePlayer.shuffle = !!v; }
    function setLoopState(v) { if (root.activePlayer && root.activePlayer.loopSupported) root.activePlayer.loopState = v; }
}
