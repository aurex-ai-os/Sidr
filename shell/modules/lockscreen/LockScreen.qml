pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import "../../themes"
import "../../components"
import "./compat" as LockscreenCompat

Item {
    id: lockRoot

    property var configStore: null
    property var mediaService: null
    property bool locked: false
    property bool aiPendingApproval: false
    property int aiPendingApprovalCount: 0
    property string aiBuddyState: "idle"
    property string aiBuddyTool: ""
    property bool authenticating: false
    property string statusText: ""
    property string errorText: ""
    property int shakeCounter: 0
    property string _pendingPassword: ""
    property bool fingerprintAvailable: false
    property bool fingerprintAutoPrompt: true
    property string fingerprintScriptPath: Tokens.repoRoot + "/scripts/sidr-fingerprint.py"

    readonly property string userName: Quickshell.env("USER") || "hell"
    readonly property string homeDir: Quickshell.env("HOME") || ("/home/" + lockRoot.userName)
    readonly property string displayName: lockRoot.userName.length > 0
                                          ? (lockRoot.userName.charAt(0).toUpperCase() + lockRoot.userName.slice(1))
                                          : "User"
    readonly property string desktopWallpaperPath: (lockRoot.configStore && lockRoot.configStore.wallpaperPath !== "")
                                                   ? lockRoot.configStore.wallpaperPath
                                                   : "/usr/share/wallpapers/City-Horizon/contents/images/1920x1080.jpg"

    signal authSucceeded()
    signal authRejected()

    function syncCompat() {
        LockscreenCompat.Config.sidrConfigStore = lockRoot.configStore;
        LockscreenCompat.GlobalStates.sidrConfigStore = lockRoot.configStore;
        LockscreenCompat.MprisController.mediaService = lockRoot.mediaService;
        LockscreenCompat.GlobalStates.lockscreenVisible = lockRoot.locked;
    }

    onConfigStoreChanged: lockRoot.syncCompat()
    onMediaServiceChanged: lockRoot.syncCompat()

    Component.onCompleted: lockRoot.syncCompat()

    function lock() {
        if (lockRoot.locked) return;
        lockRoot.syncCompat();
        lockRoot.errorText = "";
        lockRoot.statusText = "";
        lockRoot.authenticating = false;
        lockRoot._pendingPassword = "";
        lockRoot.locked = true;
        fpStatusProc.running = false;
        fpStatusProc.running = true;
    }

    function startFingerprintAuth() {
        if (!lockRoot.locked || !lockRoot.fingerprintAvailable) return;
        if (pamCtx.active) return;
        lockRoot.errorText = "";
        lockRoot.statusText = "Touch fingerprint sensor…";
        pamCtx.start();
    }

    function submitPassword(rawPwd) {
        if (lockRoot.authenticating && !(pamCtx.active && !pamCtx.responseRequired)) return;
        const candidate = rawPwd || "";
        if (candidate === "") {
            lockRoot.errorText = "Enter password";
            lockRoot.shakeCounter++;
            lockRoot.authRejected();
            return;
        }
        lockRoot.errorText = "";
        lockRoot.statusText = "Unlocking…";
        lockRoot.authenticating = true;
        lockRoot._pendingPassword = candidate;

        if (pamCtx.active) {
            if (pamCtx.responseRequired) {
                const resp = lockRoot._pendingPassword;
                lockRoot._pendingPassword = "";
                pamCtx.respond(resp);
            } else {
                lockRoot.statusText = "Password queued — finish or cancel sensor scan…";
            }
        } else {
            if (!pamCtx.start()) {
                lockRoot._pendingPassword = "";
                lockRoot.authenticating = false;
                lockRoot.statusText = "";
                lockRoot.errorText = "Unable to start PAM session";
                lockRoot.shakeCounter++;
                lockRoot.authRejected();
            }
        }
    }

    onLockedChanged: {
        lockRoot.syncCompat();
        if (!lockRoot.locked) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            lockRoot.statusText = "";
            lockRoot.errorText = "";
            if (pamCtx.active) {
                pamCtx.abort();
            }
        }
    }

    PamContext {
        id: pamCtx
        config: "login"
        user: lockRoot.userName

        onPamMessage: {
            if (pamCtx.responseRequired && lockRoot._pendingPassword !== "") {
                const resp = lockRoot._pendingPassword;
                lockRoot._pendingPassword = "";
                pamCtx.respond(resp);
            } else if ((pamCtx.message || "") !== "") {
                if (pamCtx.messageIsError) {
                    lockRoot.errorText = pamCtx.message;
                } else if (!pamCtx.responseRequired) {
                    lockRoot.statusText = pamCtx.message;
                }
            }
        }

        onCompleted: function(result) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            if (result === PamResult.Success) {
                lockRoot.statusText = "";
                lockRoot.errorText = "";
                lockRoot.authSucceeded();
            } else {
                lockRoot.statusText = "";
                lockRoot.errorText = (result === PamResult.MaxTries)
                    ? "Too many attempts — wait a moment"
                    : "Incorrect password";
                lockRoot.shakeCounter++;
                lockRoot.authRejected();
            }
        }

        onError: function(err) {
            lockRoot._pendingPassword = "";
            lockRoot.authenticating = false;
            lockRoot.statusText = "";
            lockRoot.errorText = err === PamError.StartFailed
                ? "PAM unavailable"
                : "Authentication error";
            lockRoot.shakeCounter++;
            lockRoot.authRejected();
        }
    }

    Process {
        id: fpStatusProc
        property string _rawOut: ""
        command: ["python3", lockRoot.fingerprintScriptPath, "status"]
        running: false
        onRunningChanged: { if (running) _rawOut = ""; }
        stdout: StdioCollector { onStreamFinished: fpStatusProc._rawOut = (text || "").trim() }
        onExited: function(_code) {
            const raw = fpStatusProc._rawOut;
            fpStatusProc._rawOut = "";
            if (raw === "") return;
            try {
                const obj = JSON.parse(raw);
                const cfg = (obj && obj.config) ? obj.config : ({});
                const enrolled = (obj && Array.isArray(obj.enrolledFingers)) ? obj.enrolledFingers : [];
                const pamLogin = !!(obj && obj.pam && obj.pam.login && obj.pam.login.enabled);
                lockRoot.fingerprintAutoPrompt = cfg.auto_prompt_lockscreen !== false;
                lockRoot.fingerprintAvailable = !!(cfg.enabled !== false && obj.hasReader && enrolled.length > 0 && pamLogin);
                if (lockRoot.locked && lockRoot.fingerprintAvailable && lockRoot.fingerprintAutoPrompt && !pamCtx.active) {
                    lockRoot.startFingerprintAuth();
                }
            } catch (_e) {}
        }
    }

    LockscreenVideoCache {
        id: videoCache
    }

    WlSessionLock {
        id: sessionLock
        locked: lockRoot.locked

        surface: Component {
            WlSessionLockSurface {
                id: surface
                color: Tokens.crust

                function showLockscreen(immediate) {
                    entryDelay.stop();
                    slide.enter(!!immediate);
                    scene.focusPassword();
                }

                Timer {
                    id: entryDelay
                    interval: scene.customWallpaper && !scene.hasCustomBackground && slide.duration > 0 ? 280 : 1
                    onTriggered: surface.showLockscreen(false)
                }

                Component.onCompleted: entryDelay.start()

                Connections {
                    target: lockRoot
                    function onAuthSucceeded() {
                        slide.leave();
                    }
                    function onAuthRejected() {
                        scene.rejectPassword();
                    }
                }

                LockscreenSlide {
                    id: slide
                    anchors.fill: parent
                    duration: Tokens.reducedMotion ? 0 : Math.max(180, Math.min(600, Tokens.animNormal * 2))
                    desktopPath: lockRoot.desktopWallpaperPath
                    onExited: lockRoot.locked = false

                    LockscreenScene {
                        id: scene
                        anchors.fill: parent
                        screen: surface.screen
                        authenticating: lockRoot.authenticating
                        videoCache: videoCache
                        preparedVideo: videoCache.playback
                        videoPoster: videoCache.poster
                        suspending: false
                        username: lockRoot.displayName

                        onHasCustomBackgroundChanged: {
                            if (hasCustomBackground && entryDelay.running) {
                                surface.showLockscreen(false);
                            }
                        }

                        onPasswordSubmitted: function(password) {
                            lockRoot.submitPassword(password);
                        }
                    }

                    // Sidr AI approval reminder badge when agent waits for confirmation
                    StyledRect {
                        visible: lockRoot.aiPendingApproval
                        anchors.top: parent.top
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.topMargin: 28
                        z: 100
                        variant: "popup"
                        radius: 16
                        implicitHeight: 34
                        implicitWidth: aiLockRow.implicitWidth + Tokens.spaceMd * 2
                        border.color: Tokens.yellow

                        RowLayout {
                            id: aiLockRow
                            anchors.centerIn: parent
                            spacing: 8

                            MonoIcon {
                                name: "sidr"
                                size: 18
                            }

                            Text {
                                text: "Sidr AI awaiting approval (" + lockRoot.aiPendingApprovalCount + ")"
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeSm
                                font.weight: Font.DemiBold
                                color: Tokens.text
                            }
                        }
                    }

                    // Fingerprint status / tap-to-scan pill
                    StyledRect {
                        visible: lockRoot.fingerprintAvailable
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottomMargin: 28
                        z: 100
                        variant: "popup"
                        hovered: fpLockMouse.containsMouse
                        radius: 18
                        implicitHeight: 36
                        implicitWidth: fpLockRow.implicitWidth + Tokens.spaceMd * 2
                        border.color: lockRoot.errorText !== "" ? Tokens.danger : Tokens.accentBorder

                        RowLayout {
                            id: fpLockRow
                            anchors.centerIn: parent
                            spacing: 8

                            MonoIcon {
                                name: "fingerprint"
                                size: 17
                                color: lockRoot.errorText !== "" ? Tokens.danger : Tokens.accentMauve
                            }

                            Text {
                                text: lockRoot.errorText !== ""
                                      ? lockRoot.errorText
                                      : (lockRoot.statusText !== "" ? lockRoot.statusText : "Touch fingerprint sensor or enter password")
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                font.weight: Font.Medium
                                color: Tokens.textPrimary
                            }
                        }

                        MouseArea {
                            id: fpLockMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: lockRoot.startFingerprintAuth()
                        }
                    }
                }
            }
        }
    }
}
