pragma Singleton
import QtQuick
import Quickshell.Services.Mpris

QtObject {
    id: root

    property var mediaService: null

    readonly property var filteredPlayers: {
        const vals = (Mpris.players && Mpris.players.values) ? Mpris.players.values : [];
        const out = [];
        for (let i = 0; i < vals.length; i++) {
            if (vals[i]) out.push(vals[i]);
        }
        return out;
    }

    property var _selectedPlayer: null
    readonly property var activePlayer: {
        const list = root.filteredPlayers || [];
        if (root._selectedPlayer && list.indexOf(root._selectedPlayer) >= 0)
            return root._selectedPlayer;
        if (root.mediaService && root.mediaService.activePlayer)
            return root.mediaService.activePlayer;
        for (let i = 0; i < list.length; i++) {
            if (list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property bool canGoNext: { const p = root.activePlayer; return Boolean(p && p.canGoNext === true); }
    readonly property bool canGoPrevious: { const p = root.activePlayer; return Boolean(p && p.canGoPrevious === true); }
    readonly property bool canTogglePlaying: { const p = root.activePlayer; return Boolean(p && p.canTogglePlaying === true); }
    readonly property bool shuffleSupported: { const p = root.activePlayer; return Boolean(p && p.shuffleSupported === true); }
    readonly property bool loopSupported: { const p = root.activePlayer; return Boolean(p && p.loopSupported === true); }
    readonly property bool hasShuffle: { const p = root.activePlayer; return Boolean(p && p.shuffle === true); }
    readonly property int loopState: { const p = root.activePlayer; return (p && p.loopState !== undefined) ? Number(p.loopState) : 0; }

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
