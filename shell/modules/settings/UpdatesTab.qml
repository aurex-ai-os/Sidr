pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../themes"
import "../../components"
import "./components"

ColumnLayout {
    id: root

    property var configStore: null
    property bool tabVisible: false
    property bool busy: false
    property string busyAction: "" // "check" | "install" | "rollback"
    property string bannerMessage: ""
    property bool bannerIsError: false

    property bool autoStashDirty: false
    property string selectedTarget: ""
    property string lastOutputLog: ""
    property bool _autoCheckedOnce: false

    property var info: ({
        ok: true,
        isGitRepo: true,
        repoRoot: "",
        repoSlug: "aurex-ai-os/Sidr",
        repoUrl: "https://github.com/aurex-ai-os/Sidr",
        branch: "main",
        detached: false,
        localSha: "",
        localShortSha: "",
        localTag: "",
        localVersion: "checking...",
        commitCount: 0,
        localSubject: "",
        localDate: "",
        dirty: false,
        dirtyCount: 0,
        dirtyFiles: [],
        quickshellSymlinkExists: false,
        aheadCount: 0,
        behindCount: 0,
        remoteSha: "",
        remoteShortSha: "",
        remoteVersion: "",
        remoteSubject: "",
        remoteDate: "",
        updateAvailable: false,
        statusKind: "up_to_date",
        statusMessage: "Ready to check GitHub for updates",
        fetchError: "",
        apiError: "",
        commits: [],
        diffStat: "",
        releases: [],
        latestRelease: null,
        newerRelease: null,
        targets: [],
        compareUrl: "",
        lastChecked: "",
        lastUpdatePreviousSha: ""
    })

    readonly property string scriptPath: Tokens.repoRoot + "/scripts/sidr-updater.py"
    readonly property string doctorPath: Tokens.repoRoot + "/scripts/doctor.sh"
    readonly property string reloadShellScriptPath: Tokens.repoRoot + "/integrations/hyprland/scripts/reload-shell.sh"

    function reloadDesktopShell() {
        Quickshell.execDetached(["sh", "-c", "setsid -f \"$1\" >/dev/null 2>&1", "reload-shell", root.reloadShellScriptPath]);
    }

    readonly property bool hasInstallableTarget: {
        if (!root.info || !root.info.isGitRepo) return false;
        if (root.info.updateAvailable) return true;
        const tgt = root.selectedTarget || "";
        if (tgt !== "" && tgt.indexOf("refs/tags/") === 0) {
            const tag = tgt.slice("refs/tags/".length);
            return tag !== (root.info.localTag || "");
        }
        return false;
    }

    readonly property var activeReleasePreview: {
        const rels = root.info && Array.isArray(root.info.releases) ? root.info.releases : [];
        if (rels.length === 0) return null;
        const tgt = root.selectedTarget || "";
        if (tgt.indexOf("refs/tags/") === 0) {
            const tag = tgt.slice("refs/tags/".length);
            for (let i = 0; i < rels.length; i++) {
                if (rels[i].tag === tag) return rels[i];
            }
        }
        return root.info.newerRelease || root.info.latestRelease || rels[0];
    }

    function showBanner(msg, isErr) {
        root.bannerMessage = msg || "";
        root.bannerIsError = !!isErr;
    }

    function loadStatus() {
        if (root.busy) return;
        root.busy = true;
        root.busyAction = "status";
        updaterProc.mode = "status";
        updaterProc.command = ["python3", root.scriptPath, "status"];
        updaterProc.running = false;
        updaterProc.running = true;
    }

    function checkUpdates() {
        if (root.busy) return;
        root.busy = true;
        root.busyAction = "check";
        root.bannerMessage = "";
        updaterProc.mode = "check";
        updaterProc.command = ["python3", root.scriptPath, "check"];
        updaterProc.running = false;
        updaterProc.running = true;
    }

    function installSelectedUpdate() {
        if (root.busy) return;
        root.busy = true;
        root.busyAction = "install";
        root.bannerMessage = "";

        const args = ["python3", root.scriptPath, "install"];
        if (root.selectedTarget && root.selectedTarget !== "") {
            args.push("--target");
            args.push(root.selectedTarget);
        }
        if (root.autoStashDirty) {
            args.push("--stash-dirty");
        }
        if (root.configStore && root.configStore.updatesSyncConfig) {
            args.push("--sync-config");
        }
        updaterProc.mode = "install";
        updaterProc.command = args;
        updaterProc.running = false;
        updaterProc.running = true;
    }

    function rollbackPrevious() {
        if (root.busy) return;
        root.busy = true;
        root.busyAction = "rollback";
        root.bannerMessage = "";
        const args = ["python3", root.scriptPath, "rollback"];
        if (root.autoStashDirty) {
            args.push("--stash-dirty");
        }
        updaterProc.mode = "rollback";
        updaterProc.command = args;
        updaterProc.running = false;
        updaterProc.running = true;
    }

    function onTabActivated() {
        const wantAutoCheck = root.configStore ? root.configStore.updatesAutoCheck : true;
        if (wantAutoCheck && !root._autoCheckedOnce) {
            root._autoCheckedOnce = true;
            root.checkUpdates();
        } else {
            root.loadStatus();
        }
    }

    function syncSelectedTargetFromInfo(data) {
        if (!data || !Array.isArray(data.targets) || data.targets.length === 0) {
            root.selectedTarget = "";
            return;
        }
        // Keep existing selection if still present in new targets list
        for (let i = 0; i < data.targets.length; i++) {
            if (data.targets[i].ref === root.selectedTarget) {
                return;
            }
        }
        if (data.newerRelease && data.newerRelease.tag && (data.behindCount || 0) === 0) {
            root.selectedTarget = "refs/tags/" + data.newerRelease.tag;
        } else {
            root.selectedTarget = data.targets[0].ref || "";
        }
    }

    spacing: Tokens.spaceMd

    Process {
        id: updaterProc
        property string mode: "status"
        command: ["true"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                const prevAction = root.busyAction;
                root.busyAction = "";
                const raw = (text || "").trim();
                if (raw === "") {
                    root.showBanner("Updater returned an empty response.", true);
                    return;
                }
                try {
                    const res = JSON.parse(raw);
                    if (updaterProc.mode === "status" || updaterProc.mode === "check") {
                        root.info = res;
                        root.syncSelectedTargetFromInfo(res);
                        if (updaterProc.mode === "check") {
                            if (!res.ok) {
                                root.showBanner(res.fetchError || res.statusMessage || "GitHub check failed", true);
                            } else if (!res.updateAvailable) {
                                root.showBanner("Checked GitHub — " + (res.statusMessage || "Up to date"), false);
                            } else {
                                root.bannerMessage = "";
                            }
                        }
                    } else {
                        if (res.log) {
                            root.lastOutputLog = res.log;
                        }
                        if (res.status) {
                            root.info = res.status;
                            root.syncSelectedTargetFromInfo(res.status);
                        }
                        if (res.needsStash) {
                            root.autoStashDirty = true;
                            root.showBanner(res.message + " Enabled 'Auto-stash local changes' — click Install again to proceed.", true);
                        } else if (res.ok) {
                            root.showBanner(res.message || "Update completed cleanly.", false);
                            if (prevAction === "install" && res.updated && root.configStore && root.configStore.updatesAutoReload) {
                                reloadDelayTimer.restart();
                            }
                        } else {
                            root.showBanner(res.message || "Update failed.", true);
                        }
                    }
                } catch (e) {
                    root.showBanner("Failed to parse updater output: " + e, true);
                }
            }
        }
        onExited: function(code) {
            if (root.busy) {
                root.busy = false;
                root.busyAction = "";
                if (code !== 0) {
                    root.showBanner("Updater command failed (exit " + code + ").", true);
                }
            }
        }
    }

    Timer {
        id: reloadDelayTimer
        interval: 900
        repeat: false
        onTriggered: root.reloadDesktopShell()
    }

    // 1. GITHUB CONNECTION & VERSION STATUS CARD
    SettingsCard {
        title: "GitHub Software Updates"
        subtitle: "Fetch new commits and releases directly from GitHub and install updates on demand"

        // Connected repository + status summary box
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: statusBoxCol.implicitHeight + Tokens.spaceMd * 2
            radius: 12
            color: {
                const k = root.info.statusKind || "up_to_date";
                if (k === "update_available") return Qt.rgba(0.475, 0.753, 1.0, 0.11);
                if (k === "diverged" || k === "error") return Qt.rgba(0.96, 0.62, 0.25, 0.11);
                return Qt.rgba(0.55, 0.88, 0.62, 0.08);
            }
            border.color: {
                const k = root.info.statusKind || "up_to_date";
                if (k === "update_available") return Qt.rgba(0.475, 0.753, 1.0, 0.35);
                if (k === "diverged" || k === "error") return Qt.rgba(0.96, 0.62, 0.25, 0.35);
                return Qt.rgba(0.55, 0.88, 0.62, 0.25);
            }
            border.width: 1

            ColumnLayout {
                id: statusBoxCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        radius: 10
                        color: {
                            const k = root.info.statusKind || "up_to_date";
                            if (k === "update_available") return Qt.rgba(0.475, 0.753, 1.0, 0.18);
                            if (k === "diverged" || k === "error") return Qt.rgba(0.96, 0.62, 0.25, 0.18);
                            return Qt.rgba(0.55, 0.88, 0.62, 0.16);
                        }

                        MonoIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            size: 16
                            color: {
                                const k = root.info.statusKind || "up_to_date";
                if (k === "update_available") return Tokens.accent;
                                if (k === "diverged" || k === "error") return "#F59E0B";
                                return Tokens.green;
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: root.busy
                                      ? (root.busyAction === "install"
                                         ? "Installing GitHub update..."
                                         : (root.busyAction === "rollback" ? "Rolling back..." : "Checking GitHub..."))
                                      : (root.info.statusMessage || "Checking status...")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.DemiBold
                                color: Tokens.textPrimary
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Rectangle {
                                visible: (root.info.branch || "") !== ""
                                implicitWidth: branchLabel.implicitWidth + 14
                                implicitHeight: 20
                                radius: 10
                                color: Tokens.hover
                                border.color: Tokens.border
                                border.width: 1

                                Text {
                                    id: branchLabel
                                    anchors.centerIn: parent
                                    text: root.info.detached ? "detached" : (root.info.branch || "main")
                                    font.family: Tokens.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                    color: Tokens.textPrimary
                                }
                            }
                        }

                        Text {
                            text: "GitHub: " + (root.info.repoSlug || root.info.repoUrl || "origin")
                                  + (root.info.lastChecked ? ("  ·  Last checked: " + root.info.lastChecked) : "")
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.textSecondary
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }
                }

                // Current vs Remote metadata grid
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: localMetaCol.implicitHeight + 14
                        radius: 9
                        color: Qt.rgba(0, 0, 0, 0.25)
                        border.color: Tokens.border
                        border.width: 1

                        ColumnLayout {
                            id: localMetaCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 2

                            Text {
                                text: "INSTALLED VERSION"
                                font.family: Tokens.fontSans
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: Tokens.textSecondary
                            }
                            Text {
                                text: root.info.localVersion || "unknown"
                                font.family: Tokens.fontMono
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: Tokens.textPrimary
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Text {
                                text: (root.info.localSubject || "No commit info") + (root.info.localDate ? (" · " + root.info.localDate) : "")
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.textSecondary
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: remoteMetaCol.implicitHeight + 14
                        radius: 9
                        color: Qt.rgba(0, 0, 0, 0.25)
                        border.color: Tokens.border
                        border.width: 1

                        ColumnLayout {
                            id: remoteMetaCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 2

                            Text {
                                text: "GITHUB LATEST"
                                font.family: Tokens.fontSans
                                font.pixelSize: 9
                                font.weight: Font.Bold
                                color: Tokens.textSecondary
                            }
                            Text {
                                text: root.info.remoteVersion || root.info.localVersion || "unknown"
                                font.family: Tokens.fontMono
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: root.info.updateAvailable ? Tokens.accent : Tokens.success
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Text {
                                text: (root.info.remoteSubject || "Click Check GitHub to fetch latest")
                                      + (root.info.remoteDate ? (" · " + root.info.remoteDate) : "")
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: Tokens.textSecondary
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }
                }
            }
        }

        // Action Feedback Banner
        Rectangle {
            visible: root.bannerMessage !== ""
            Layout.fillWidth: true
            implicitHeight: bannerTxt.implicitHeight + 14
            radius: 10
            color: root.bannerIsError ? Qt.rgba(0.957, 0.314, 0.369, 0.14) : Qt.rgba(0.475, 0.753, 1.0, 0.12)
            border.color: root.bannerIsError ? Qt.rgba(0.957, 0.314, 0.369, 0.35) : Qt.rgba(0.475, 0.753, 1.0, 0.30)
            border.width: 1

            Text {
                id: bannerTxt
                anchors.fill: parent
                anchors.margins: 8
                text: root.bannerMessage
                font.family: Tokens.fontSans
                font.pixelSize: 11
                color: root.bannerIsError ? Tokens.danger : Tokens.accentHover
                wrapMode: Text.WordWrap
            }
        }

        // Primary Action Buttons Row
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 36
                radius: 10
                opacity: root.busy ? 0.55 : 1.0
                color: checkBtnMouse.containsMouse && !root.busy ? Tokens.hover : Tokens.hover
                border.color: Tokens.border
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: root.busy && root.busyAction === "check" ? "Checking GitHub..." : "Check for Updates"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: checkBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.checkUpdates()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 36
                radius: 10
                opacity: (root.busy || !root.hasInstallableTarget) ? 0.45 : 1.0
                color: root.hasInstallableTarget
                       ? (installBtnMouse.containsMouse && !root.busy ? Qt.rgba(0.24, 0.60, 0.96, 0.42) : Qt.rgba(0.24, 0.60, 0.96, 0.28))
                       : Tokens.hover
                border.color: root.hasInstallableTarget ? Qt.rgba(0.475, 0.753, 1.0, 0.50) : Tokens.border
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: root.busy && root.busyAction === "install"
                          ? "Installing Update..."
                          : (root.hasInstallableTarget ? "Install Selected Update" : "Up to Date")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: root.hasInstallableTarget ? Tokens.textPrimary : Tokens.textSecondary
                }

                MouseArea {
                    id: installBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy && root.hasInstallableTarget
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.installSelectedUpdate()
                }
            }

            Rectangle {
                visible: (root.info.repoUrl || "") !== ""
                implicitWidth: openGhTxt.implicitWidth + 24
                implicitHeight: 36
                radius: 10
                color: openGhMouse.containsMouse ? Tokens.hover : Tokens.hover
                border.color: Tokens.border
                border.width: 1

                Text {
                    id: openGhTxt
                    anchors.centerIn: parent
                    text: (root.info.compareUrl || "") !== "" ? "View Diff" : "GitHub"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: openGhMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const targetUrl = (root.info.compareUrl && root.info.compareUrl !== "")
                                          ? root.info.compareUrl
                                          : (root.info.repoUrl + "/releases");
                        Quickshell.execDetached(["xdg-open", targetUrl]);
                    }
                }
            }
        }
    }

    // 2. VERSION PICKER, RELEASE NOTES & CHANGELOG CARD
    SettingsCard {
        visible: (root.info.targets && root.info.targets.length > 0)
                 || (root.info.commits && root.info.commits.length > 0)
                 || (root.activeReleasePreview !== null)
        title: "Available Versions & Changelog"
        subtitle: "Pick the GitHub branch tip or release tag you want to install"

        // Target Version Pills
        Flow {
            Layout.fillWidth: true
            spacing: 6
            visible: root.info.targets && root.info.targets.length > 0

            Repeater {
                model: root.info.targets || []

                delegate: Rectangle {
                    id: targetPill
                    required property var modelData
                    readonly property bool selected: root.selectedTarget === targetPill.modelData.ref

                    implicitWidth: targetPillTxt.implicitWidth + 20
                    implicitHeight: 28
                    radius: 8
                    color: targetPill.selected
                           ? Qt.rgba(0.475, 0.753, 1.0, 0.22)
                           : (tgtMouse.containsMouse ? Tokens.hover : Tokens.hover)
                    border.color: targetPill.selected ? Tokens.accent : Tokens.border
                    border.width: 1

                    Text {
                        id: targetPillTxt
                        anchors.centerIn: parent
                        text: targetPill.modelData.label || targetPill.modelData.ref
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: targetPill.selected ? Font.DemiBold : Font.Normal
                        color: Tokens.textPrimary
                    }

                    MouseArea {
                        id: tgtMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectedTarget = targetPill.modelData.ref
                    }
                }
            }
        }

        // GitHub Release Notes Box (when a GitHub Release exists)
        Rectangle {
            visible: root.activeReleasePreview !== null
            Layout.fillWidth: true
            implicitHeight: relCol.implicitHeight + 16
            radius: 10
            color: Tokens.hover
            border.color: Tokens.border
            border.width: 1

            ColumnLayout {
                id: relCol
                anchors.fill: parent
                anchors.margins: 10
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: root.activeReleasePreview ? (root.activeReleasePreview.name || root.activeReleasePreview.tag) : ""
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Tokens.textPrimary
                    }
                    Rectangle {
                        visible: !!(root.activeReleasePreview && root.activeReleasePreview.prerelease)
                        implicitWidth: 68
                        implicitHeight: 18
                        radius: 9
                        color: Qt.rgba(0.96, 0.62, 0.25, 0.18)
                        Text {
                            anchors.centerIn: parent
                            text: "Pre-release"
                            font.family: Tokens.fontSans
                            font.pixelSize: 9
                            color: Tokens.warning
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        visible: !!(root.activeReleasePreview && root.activeReleasePreview.publishedAt)
                        text: root.activeReleasePreview ? String(root.activeReleasePreview.publishedAt || "").slice(0, 10) : ""
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.textSecondary
                    }
                }

                Text {
                    visible: !!(root.activeReleasePreview && root.activeReleasePreview.body)
                    text: root.activeReleasePreview ? (root.activeReleasePreview.body || "") : ""
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.textSecondary
                    wrapMode: Text.WordWrap
                    maximumLineCount: 8
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
        }

        // Incoming Commits List
        ColumnLayout {
            visible: root.info.commits && root.info.commits.length > 0
            Layout.fillWidth: true
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: "Incoming GitHub Changes (" + (root.info.commits ? root.info.commits.length : 0) + ")"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Tokens.textPrimary
                }
                Item { Layout.fillWidth: true }
                Text {
                    visible: (root.info.diffStat || "") !== ""
                    text: root.info.diffStat || ""
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    color: Tokens.textSecondary
                }
            }

            Repeater {
                model: root.info.commits || []

                delegate: Rectangle {
                    id: commitCard
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: commitRow.implicitHeight + 10
                    radius: 8
                    color: Tokens.hover
                    border.color: Tokens.border
                    border.width: 1

                    RowLayout {
                        id: commitRow
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 8

                        Rectangle {
                            implicitWidth: shaTxt.implicitWidth + 10
                            implicitHeight: 18
                            radius: 5
                            color: Qt.rgba(0.475, 0.753, 1.0, 0.14)
                            Text {
                                id: shaTxt
                                anchors.centerIn: parent
                                text: commitCard.modelData.shortSha || ""
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.accent
                            }
                        }

                        Text {
                            text: commitCard.modelData.subject || ""
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.textPrimary
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Text {
                            text: (commitCard.modelData.author || "") + (commitCard.modelData.date ? (" · " + commitCard.modelData.date) : "")
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.textSecondary
                        }
                    }
                }
            }
        }
    }

    // 3. USER PREFERENCES & RECOVERY OPTIONS
    SettingsCard {
        title: "Update Preferences & Maintenance"
        subtitle: "Control how updates are checked, synced, and applied on your system"

        SettingsToggleRow {
            label: "Auto-check GitHub & notify on new updates"
            description: "Check GitHub on startup and every 2 hours, and push an install notification when a new update arrives"
            checked: root.configStore ? root.configStore.updatesAutoCheck : true
            onToggled: function(val) {
                if (root.configStore) {
                    root.configStore.updatesAutoCheck = val;
                    root.configStore.saveConfig();
                }
            }
        }

        SettingsToggleRow {
            label: "Remind on every shell & system startup"
            description: "Always show the update summary card and changelog on each startup until an available update is installed"
            checked: root.configStore ? root.configStore.updatesRemindOnStartup : true
            onToggled: function(val) {
                if (root.configStore) {
                    root.configStore.updatesRemindOnStartup = val;
                    root.configStore.saveConfig();
                }
            }
        }

        SettingsToggleRow {
            label: "Auto-reload Sidr Shell after installing an update"
            description: "Seamlessly restart Quickshell once new QML and module files are pulled"
            checked: root.configStore ? root.configStore.updatesAutoReload : true
            onToggled: function(val) {
                if (root.configStore) {
                    root.configStore.updatesAutoReload = val;
                    root.configStore.saveConfig();
                }
            }
        }

        SettingsToggleRow {
            label: "Run Installer Config Sync (install.sh --config-only)"
            description: "Also refresh Hyprland drop-ins, desktop entries, and CLI symlinks after git pull"
            checked: root.configStore ? root.configStore.updatesSyncConfig : false
            onToggled: function(val) {
                if (root.configStore) {
                    root.configStore.updatesSyncConfig = val;
                    root.configStore.saveConfig();
                }
            }
        }

        SettingsToggleRow {
            label: "Auto-stash local modifications before updating"
            description: root.info.dirty
                         ? (root.info.dirtyCount + " uncommitted file(s) detected in repository — stashes safely instead of aborting")
                         : "Automatically preserve uncommitted workspace changes with git stash if present"
            checked: root.autoStashDirty
            onToggled: function(val) {
                root.autoStashDirty = val;
            }
        }

        // Dirty files callout if present
        Rectangle {
            visible: !!root.info.dirty && Array.isArray(root.info.dirtyFiles) && root.info.dirtyFiles.length > 0
            Layout.fillWidth: true
            implicitHeight: dirtyCol.implicitHeight + 14
            radius: 10
            color: Qt.rgba(0.96, 0.62, 0.25, 0.08)
            border.color: Qt.rgba(0.96, 0.62, 0.25, 0.25)
            border.width: 1

            ColumnLayout {
                id: dirtyCol
                anchors.fill: parent
                anchors.margins: 8
                spacing: 2

                Text {
                    text: "Modified / Untracked Files (" + (root.info.dirtyCount || 0) + "):"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: Tokens.warning
                }

                Text {
                    text: (root.info.dirtyFiles || []).slice(0, 8).join("\n")
                          + ((root.info.dirtyFiles && root.info.dirtyFiles.length > 8) ? "\n..." : "")
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    color: Tokens.textPrimary
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }

        // Quick maintenance row
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 34
                radius: 10
                color: reloadShellMouse.containsMouse ? Tokens.hover : Tokens.hover
                border.color: Tokens.border
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "Reload Sidr Shell"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: reloadShellMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.reloadDesktopShell()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 34
                radius: 10
                color: runDocMouse.containsMouse ? Tokens.hover : Tokens.hover
                border.color: Tokens.border
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "Run Doctor Check"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.Medium
                    color: Tokens.textPrimary
                }

                MouseArea {
                    id: runDocMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Quickshell.execDetached([
                        "kitty", "--title", "Sidr Doctor", "-e", "bash", "-c",
                        "bash \"" + root.doctorPath + "\"; echo; read -n 1 -s -r -p 'Press any key to close...'"
                    ])
                }
            }

            Rectangle {
                visible: (root.info.lastUpdatePreviousSha || "") !== ""
                Layout.fillWidth: true
                implicitHeight: 34
                radius: 10
                opacity: root.busy ? 0.5 : 1.0
                color: rbMouse.containsMouse ? Qt.rgba(0.957, 0.314, 0.369, 0.24) : Qt.rgba(0.957, 0.314, 0.369, 0.14)
                border.color: Qt.rgba(0.957, 0.314, 0.369, 0.30)
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "Rollback (" + String(root.info.lastUpdatePreviousSha || "").slice(0, 7) + ")"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.danger
                }

                MouseArea {
                    id: rbMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.rollbackPrevious()
                }
            }
        }
    }

    // 4. OUTPUT LOG CARD
    SettingsCard {
        visible: root.lastOutputLog !== ""
        title: "Last Update Output Log"
        subtitle: "Command output from git & installer steps"

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.min(220, logText.implicitHeight + 16)
            radius: 10
            color: Tokens.background
            border.color: Tokens.border
            border.width: 1
            clip: true

            Flickable {
                anchors.fill: parent
                anchors.margins: 8
                contentWidth: width
                contentHeight: logText.implicitHeight
                clip: true

                Text {
                    id: logText
                    width: parent.width
                    text: root.lastOutputLog
                    font.family: Tokens.fontMono
                    font.pixelSize: 10
                    color: Tokens.textSecondary
                    wrapMode: Text.WrapAnywhere
                }
            }
        }
    }
}
