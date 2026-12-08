pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../themes"
import "../../components"
import "./components"

ColumnLayout {
    id: aiRoot

    required property var settingsWin

    property bool _memoriesTriggered: false
    property bool _integrationsTriggered: false
    property bool _routinesTriggered: false

    readonly property var hybridSlotMeta: [
        { key: "computer", label: "Computer Use",      hint: "Screen vision & GUI actions (e.g. gpt-4o, gemini-2.5-flash)" },
        { key: "code",     label: "Coding & Shell",    hint: "Code generation, refactoring & debugging" },
        { key: "agents",   label: "Multi-Agent",       hint: "Planner & background task delegation" },
        { key: "draw",     label: "Diagrams & Visual", hint: "Canvas, SVG & structured visual reasoning" },
        { key: "web",      label: "Web Research",      hint: "Search synthesis & document summarization" }
    ]

    readonly property var effortOptions: [
        { value: "",       label: "Auto" },
        { value: "off",    label: "Off" },
        { value: "low",    label: "Low" },
        { value: "medium", label: "Med" },
        { value: "high",   label: "High" },
        { value: "xhigh",  label: "XHigh" },
        { value: "max",    label: "Max" }
    ]

    spacing: Tokens.spaceMd

    function saveProp(propName, val) {
        if (!aiRoot.settingsWin || !aiRoot.settingsWin.configStore) return;
        aiRoot.settingsWin.configStore[propName] = val;
        aiRoot.settingsWin.configStore.saveConfig();
    }

    function setHybridSlotModel(slotKey, modelText) {
        const store = aiRoot.settingsWin ? aiRoot.settingsWin.configStore : null;
        if (!store) return;
        const next = Object.assign({}, store.aiHybridSlots || {});
        const cleaned = String(modelText || "").trim();
        if (cleaned === "") {
            delete next[slotKey];
        } else {
            next[slotKey] = cleaned;
        }
        store.aiHybridSlots = next;
        store.saveConfig();
    }

    function setSlotEffort(slotKey, effortVal) {
        const store = aiRoot.settingsWin ? aiRoot.settingsWin.configStore : null;
        if (!store) return;
        const next = Object.assign({}, store.aiEffortLevels || {});
        const cleaned = String(effortVal || "").trim().toLowerCase();
        if (cleaned === "") {
            delete next[slotKey];
        } else {
            next[slotKey] = cleaned;
        }
        store.aiEffortLevels = next;
        store.saveConfig();
    }

    function triggerSubTabLazyLoad() {
        const w = aiRoot.settingsWin;
        if (!w || !w.open || w.activeTab !== "ai") return;
        if (w.aiSubTab === "memory" && !aiRoot._memoriesTriggered) {
            aiRoot._memoriesTriggered = true;
            w.loadAiMemories();
        } else if (w.aiSubTab === "agents" && !aiRoot._integrationsTriggered) {
            aiRoot._integrationsTriggered = true;
            w.loadAiIntegrations();
        } else if (w.aiSubTab === "safety" && !aiRoot._routinesTriggered) {
            aiRoot._routinesTriggered = true;
            w.loadAiRoutines();
        }
    }

    Connections {
        target: aiRoot.settingsWin
        function onOpenChanged() { aiRoot.triggerSubTabLazyLoad(); }
        function onActiveTabChanged() { aiRoot.triggerSubTabLazyLoad(); }
        function onAiSubTabChanged() { aiRoot.triggerSubTabLazyLoad(); }
        function onAiNewMemoryTextChanged() {
            if (aiRoot.settingsWin && aiRoot.settingsWin.aiNewMemoryText === "" && memAddInput.text !== "") {
                memAddInput.text = "";
            }
        }
    }

    // =========================================================================
    // 1. OVERVIEW & UI SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai assistant enable dock pill mochi companion floating size notch style placeholder hint game mode sidebar keep replies lite mode context", "overview")
        title: "Assistant & Companion UI"
        subtitle: "Master switch, Dock Pill, Mochi Companion, launcher hints, and session presentation"

        SettingsToggleRow {
            label: "Enable AI Assistant"
            description: "Master toggle for the local-first Sidr AI Command Center and companion integrations"
            iconName: "sparkles"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiEnabled : false
            onToggled: function(val) { aiRoot.saveProp("aiEnabled", val); }
        }

        SettingsToggleRow {
            label: "Right-Dock AI Robot Pill"
            description: "Show Liquid Glass AI Robot Pill symmetrically to the right of the center Dock"
            iconName: "robot"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiDockPillEnabled : true
            onToggled: function(val) { aiRoot.saveProp("aiDockPillEnabled", val); }
        }

        SettingsToggleRow {
            label: "Show Launcher AI Hint Placeholder"
            description: "Display prompt hint in the launcher search box when AI commands are available"
            iconName: "search"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.showAiPlaceholder : true
            onToggled: function(val) { aiRoot.saveProp("showAiPlaceholder", val); }
        }

        SettingsToggleRow {
            label: "Floating Desktop Mochi Companion"
            description: "Show an interactive desktop mascot pet with mood reactions, quick ask bar, and tool telemetry"
            iconName: "sparkles"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiCompanionFloating : false
            onToggled: function(val) { aiRoot.saveProp("aiCompanionFloating", val); }
        }

        SettingsSegmentedRow {
            label: "Mochi Companion Size"
            description: "Visual size preset for the floating companion widget"
            options: [
                { label: "Default", value: "default" },
                { label: "Compact", value: "compact" },
                { label: "Cursor",  value: "cursor" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiCompanionSize : "default"
            onSelected: function(val) { aiRoot.saveProp("aiCompanionSize", val); }
        }

        SettingsSegmentedRow {
            label: "AI Island Presentation Style"
            description: "Dock Pill floats beside Dock; Top Drop drops below bar; Top Spread slides top-bar pills sideways"
            options: [
                { label: "Dock Pill",  value: "dock_pill" },
                { label: "Top Drop",   value: "top_drop" },
                { label: "Top Spread", value: "top_spread" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiNotchStyle : "dock_pill"
            onSelected: function(val) { aiRoot.saveProp("aiNotchStyle", val); }
        }

        SettingsToggleRow {
            label: "Expand Game Mode Dock Sidebar"
            description: "Keep the Game Mode companion dock sidebar expanded cleanly by default"
            iconName: "gamepad"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiGameModeSidebar : false
            onToggled: function(val) { aiRoot.saveProp("aiGameModeSidebar", val); }
        }

        SettingsToggleRow {
            label: "Keep Replies Across Sessions"
            description: "Preserve recent conversation replies when reopening the AI overlay or companion"
            iconName: "info"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiKeepReplies : true
            onToggled: function(val) { aiRoot.saveProp("aiKeepReplies", val); }
        }

        SettingsToggleRow {
            label: "Lite Mode (12k Context Budget)"
            description: "Disable dynamic tool definitions to save prompt tokens on lightweight local models"
            iconName: "cpu"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiLiteMode : false
            onToggled: function(val) { aiRoot.saveProp("aiLiteMode", val); }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai daemon idle timeout unload ipc overlay companion panel onboarding wizard cli hooks claude gemini", "overview")
        title: "Runtime, Daemon & Quick Launch"
        subtitle: "Zero-idle-RAM daemon lifecycle, companion launchers, onboarding, and CLI coding hooks"

        SettingsSliderRow {
            label: "AI Daemon Idle Unload Timeout"
            description: "Seconds before the warm Python AI daemon unloads on idle (0 = stay loaded; >= 10s enabled)"
            from: 0
            to: 1800
            stepSize: 10
            suffix: " s"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiDaemonIdleTtlS : 300
            onValueEdited: function(v) {
                const rounded = Math.round(v);
                const valid = rounded <= 0 ? 0 : Math.max(10, Math.min(3600, rounded));
                aiRoot.saveProp("aiDaemonIdleTtlS", valid);
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: Tokens.spaceSm
            rowSpacing: Tokens.spaceSm

            Repeater {
                model: [
                    { label: "Toggle AI Overlay",      icon: "sparkles", colorRole: "mauve", action: "overlay" },
                    { label: "Open Companion Panel",   icon: "robot",    colorRole: "blue",  action: "companion" },
                    { label: "Launch Setup Wizard",    icon: "sliders",  colorRole: "mauve", action: "onboarding" },
                    { label: "Install CLI Agent Hooks",icon: "robot",    colorRole: "blue",  action: "hooks" }
                ]

                delegate: Rectangle {
                    id: quickActBtn
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: 10
                    color: quickActMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        MonoIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: quickActBtn.modelData.icon
                            size: 14
                            color: quickActBtn.modelData.colorRole === "blue" ? Tokens.accentBlue : Tokens.accentMauve
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: quickActBtn.modelData.label
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            font.weight: Font.Medium
                            color: Tokens.text
                        }
                    }

                    MouseArea {
                        id: quickActMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const act = quickActBtn.modelData.action;
                            if (act === "hooks") {
                                Quickshell.execDetached([
                                    "sh", "-c",
                                    "\"$1\" hooks install >/dev/null && notify-send \"Sidr AI\" \"Installed Claude Code, Gemini CLI, OpenCode & Shell hooks\"",
                                    "sidr-hooks",
                                    aiRoot.settingsWin.sidrScriptPath
                                ]);
                            } else {
                                const ipcFn = act === "overlay"
                                              ? "toggleAiOverlay"
                                              : (act === "companion" ? "toggleCompanionPanel" : "openOnboarding");
                                Quickshell.execDetached([
                                    "quickshell", "ipc", "-p", aiRoot.settingsWin.shellQmlPath, "call", "shell", ipcFn
                                ]);
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 2. MODELS, ROUTING & KEYS SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai provider auto omniroute ollama llamacpp gemini anthropic openai openrouter offline model override failover retries priority order", "models")
        title: "Provider Routing & Failover"
        subtitle: "Default inference backend, failover chain order, retry budget, and model pin"

        SettingsSegmentedRow {
            label: "Default AI Provider"
            description: "Auto probes OmniRoute (port 20128) -> Ollama -> secrets.env keys -> Offline Diagnostics"
            options: [
                { value: "auto",       label: "Auto" },
                { value: "omniroute",  label: "OmniRoute" },
                { value: "ollama",     label: "Ollama" },
                { value: "llamacpp",   label: "llama.cpp" },
                { value: "gemini",     label: "Gemini" },
                { value: "anthropic",  label: "Claude" },
                { value: "openai",     label: "OpenAI" },
                { value: "openrouter", label: "OpenRouter" },
                { value: "offline",    label: "Offline" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiProvider : "auto"
            onSelected: function(v) { aiRoot.saveProp("aiProvider", v); }
        }

        SettingsTextFieldRow {
            label: "Default Model Override"
            description: "Pin a specific model ID across general queries (leave blank for provider auto-selection)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiModel : ""
            placeholderText: "Auto-select per provider (e.g. gpt-4o-mini, qwen2.5:7b)"
            buttonLabel: "Apply"
            secondaryButtonLabel: "Clear"
            onSubmitted: function(txt) { aiRoot.saveProp("aiModel", String(txt || "").trim()); }
            onSecondaryClicked: aiRoot.saveProp("aiModel", "")
        }

        SettingsToggleRow {
            label: "Automatic Provider Failover"
            description: "Step down the provider priority chain if the active backend hits rate limits or errors"
            iconName: "refresh"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiFailoverEnabled : true
            onToggled: function(val) { aiRoot.saveProp("aiFailoverEnabled", val); }
        }

        SettingsSliderRow {
            label: "Max Retries Per Provider"
            description: "Retry attempts on transient errors before failing over to the next provider (0-5)"
            from: 0
            to: 5
            stepSize: 1
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiMaxRetriesPerProvider : 1
            onValueEdited: function(v) { aiRoot.saveProp("aiMaxRetriesPerProvider", Math.max(0, Math.min(5, Math.round(v)))); }
        }

        // Failover Priority Chain
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: priorityCol.implicitHeight + Tokens.spaceMd
            radius: 10
            color: Tokens.glassRecessed

            ColumnLayout {
                id: priorityCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "Provider Priority Order (click chip to promote)"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.subtext1
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: resetPriLbl.implicitWidth + 14
                        radius: 7
                        color: resetPriMouse.containsMouse ? Tokens.pillHover : Tokens.base

                        Text {
                            id: resetPriLbl
                            anchors.centerIn: parent
                            text: "Reset Order"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.subtext0
                        }

                        MouseArea {
                            id: resetPriMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (aiRoot.settingsWin.configStore) {
                                    aiRoot.settingsWin.configStore.aiProviderPriority = aiRoot.settingsWin.configStore.defaultAiProviderPriority.slice();
                                    aiRoot.settingsWin.configStore.saveConfig();
                                }
                            }
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiProviderPriority : []

                        delegate: Rectangle {
                            id: priChip
                            required property string modelData
                            required property int index

                            implicitHeight: 24
                            implicitWidth: priTxt.implicitWidth + 16
                            radius: 8
                            color: priChipMouse.containsMouse ? Tokens.pillHover : Tokens.base
                            border.color: priChip.index === 0 ? Tokens.accentMauve : Tokens.borderSubtle
                            border.width: 1

                            Text {
                                id: priTxt
                                anchors.centerIn: parent
                                text: (priChip.index + 1) + ". " + priChip.modelData
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: priChip.index === 0 ? Tokens.accentMauve : Tokens.text
                            }

                            MouseArea {
                                id: priChipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (aiRoot.settingsWin.configStore && priChip.index > 0) {
                                        const next = aiRoot.settingsWin.configStore.aiProviderPriority.slice();
                                        const tmp = next[priChip.index - 1];
                                        next[priChip.index - 1] = next[priChip.index];
                                        next[priChip.index] = tmp;
                                        aiRoot.settingsWin.configStore.aiProviderPriority = next;
                                        aiRoot.settingsWin.configStore.saveConfig();
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai hybrid slots model computer code agents draw web reasoning effort low medium high xhigh max ultra", "models")
        title: "Hybrid Task Slots & Reasoning Effort"
        subtitle: "Route specialized tasks (Code, Computer Use, Agents, Web, Draw) to dedicated models and thinking budgets"

        Repeater {
            model: aiRoot.hybridSlotMeta

            delegate: Rectangle {
                id: slotCard
                required property var modelData

                readonly property string slotModelValue: {
                    const m = aiRoot.settingsWin.configStore ? (aiRoot.settingsWin.configStore.aiHybridSlots || {}) : {};
                    return typeof m[slotCard.modelData.key] === "string" ? m[slotCard.modelData.key] : "";
                }
                readonly property string slotEffortValue: {
                    const e = aiRoot.settingsWin.configStore ? (aiRoot.settingsWin.configStore.aiEffortLevels || {}) : {};
                    return typeof e[slotCard.modelData.key] === "string" ? e[slotCard.modelData.key] : "";
                }

                Layout.fillWidth: true
                implicitHeight: slotCol.implicitHeight + Tokens.spaceMd
                radius: 10
                color: Tokens.glassRecessed

                ColumnLayout {
                    id: slotCol
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceSm
                    spacing: 6

                    SettingsTextFieldRow {
                        label: slotCard.modelData.label + " (" + slotCard.modelData.key + ")"
                        description: slotCard.modelData.hint
                        value: slotCard.slotModelValue
                        placeholderText: "Inherit default model"
                        buttonLabel: "Set"
                        secondaryButtonLabel: slotCard.slotModelValue !== "" ? "Reset" : ""
                        onSubmitted: function(txt) { aiRoot.setHybridSlotModel(slotCard.modelData.key, txt); }
                        onSecondaryClicked: aiRoot.setHybridSlotModel(slotCard.modelData.key, "")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: "Reasoning Effort:"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.subtext1
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 4

                            Repeater {
                                model: aiRoot.effortOptions

                                delegate: Rectangle {
                                    id: effPill
                                    required property var modelData
                                    readonly property bool active: slotCard.slotEffortValue === effPill.modelData.value

                                    implicitHeight: 22
                                    implicitWidth: effTxt.implicitWidth + 12
                                    radius: 6
                                    color: effPill.active ? Tokens.accentMauve : (effMouse.containsMouse ? Tokens.pillHover : Tokens.base)
                                    border.color: effPill.active ? Tokens.accentMauve : Tokens.borderSubtle
                                    border.width: 1

                                    Text {
                                        id: effTxt
                                        anchors.centerIn: parent
                                        text: effPill.modelData.label
                                        font.family: Tokens.fontSans
                                        font.pixelSize: 10
                                        font.weight: effPill.active ? Font.DemiBold : Font.Normal
                                        color: effPill.active ? Tokens.accentText : Tokens.subtext1
                                    }

                                    MouseArea {
                                        id: effMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: aiRoot.setSlotEffort(slotCard.modelData.key, effPill.modelData.value)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai omniroute gateway localhost 20128 dashboard install start stop service", "models")
        title: "OmniRoute Gateway (localhost:20128)"
        subtitle: "Unified local OpenAI-compatible multi-provider gateway & web dashboard"

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: omniCol.implicitHeight + Tokens.spaceMd * 2
            radius: 12
            color: Tokens.hover
            border.color: aiRoot.settingsWin.omnirouteRunning ? Qt.rgba(0.204, 0.831, 0.600, 0.35) : Tokens.border
            border.width: 1

            ColumnLayout {
                id: omniCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceXs + 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 8
                        Layout.preferredHeight: 8
                        radius: 4
                        color: aiRoot.settingsWin.omnirouteRunning ? Tokens.success : (aiRoot.settingsWin.omnirouteInstalled ? Tokens.warning : Tokens.textSecondary)
                    }

                    Text {
                        text: "Gateway Status"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: Tokens.textPrimary
                        Layout.fillWidth: true
                    }

                    Text {
                        text: aiRoot.settingsWin.omnirouteBusy
                              ? "Working..."
                              : (aiRoot.settingsWin.omnirouteRunning
                                 ? ("Running" + (aiRoot.settingsWin.omnirouteVersion ? (" · v" + aiRoot.settingsWin.omnirouteVersion) : ""))
                                 : (aiRoot.settingsWin.omnirouteInstalled
                                    ? ("Installed" + (aiRoot.settingsWin.omnirouteVersion ? (" · v" + aiRoot.settingsWin.omnirouteVersion) : "") + " (Stopped)")
                                    : "Not Installed"))
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: aiRoot.settingsWin.omnirouteRunning ? Tokens.success : Tokens.textSecondary
                    }
                }

                Text {
                    text: "Endpoint: http://127.0.0.1:20128/v1"
                    font.family: Tokens.fontMono
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.textSecondary
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: omniInstLbl.implicitWidth + 20
                        radius: 14
                        color: aiRoot.settingsWin.omnirouteInstalled ? Tokens.glassRecessed : Tokens.textPrimary

                        Text {
                            id: omniInstLbl
                            anchors.centerIn: parent
                            text: aiRoot.settingsWin.omnirouteInstalled ? "Re-Setup / Update" : "Install & Set Up OmniRoute"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: aiRoot.settingsWin.omnirouteInstalled ? Tokens.textPrimary : Tokens.background
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.runOmnirouteAction("install")
                        }
                    }

                    Rectangle {
                        visible: aiRoot.settingsWin.omnirouteInstalled
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: omniSvcLbl.implicitWidth + 20
                        radius: 14
                        color: aiRoot.settingsWin.omnirouteRunning
                               ? Qt.rgba(0.957, 0.314, 0.369, 0.15)
                               : Tokens.textPrimary

                        Text {
                            id: omniSvcLbl
                            anchors.centerIn: parent
                            text: aiRoot.settingsWin.omnirouteRunning ? "Stop Service" : "Start Service"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: aiRoot.settingsWin.omnirouteRunning ? Tokens.danger : Tokens.background
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.runOmnirouteAction(aiRoot.settingsWin.omnirouteRunning ? "stop" : "start")
                        }
                    }

                    Rectangle {
                        visible: aiRoot.settingsWin.omnirouteRunning
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: omniDashLbl.implicitWidth + 18
                        radius: 14
                        color: Tokens.glassRecessed

                        Text {
                            id: omniDashLbl
                            anchors.centerIn: parent
                            text: "Open Dashboard ↗"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.textPrimary
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Quickshell.execDetached(["xdg-open", "http://127.0.0.1:20128"])
                        }
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai api key gemini anthropic claude openai openrouter omniroute ollama llamacpp secrets env probe test providers", "models")
        title: "API Keys & Local Endpoints"
        subtitle: "Stored securely in ~/.config/sidr/secrets.env (chmod 600); never written to git or config.json"

        RowLayout {
            Layout.fillWidth: true

            Text {
                text: "Credentials & Server URLs"
                font.family: Tokens.fontSans
                font.pixelSize: Tokens.fontSizeSm
                font.weight: Font.DemiBold
                color: Tokens.text
                Layout.fillWidth: true
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: showKeyLbl.implicitWidth + 16
                radius: 8
                color: showKeyMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: showKeyLbl
                    anchors.centerIn: parent
                    text: aiRoot.settingsWin.showAiSecrets ? "Hide Keys" : "Show Keys"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: showKeyMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: aiRoot.settingsWin.showAiSecrets = !aiRoot.settingsWin.showAiSecrets
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            rowSpacing: 6
            columnSpacing: 10

            Repeater {
                model: [
                    { key: "gemini",        label: "Gemini API Key",       secret: true,  ph: "AIza..." },
                    { key: "anthropic",     label: "Anthropic API Key",    secret: true,  ph: "sk-ant-..." },
                    { key: "openai",        label: "OpenAI API Key",       secret: true,  ph: "sk-..." },
                    { key: "openrouter",    label: "OpenRouter API Key",   secret: true,  ph: "sk-or-..." },
                    { key: "omniroute_url", label: "OmniRoute Base URL",   secret: false, ph: "http://127.0.0.1:20128/v1" },
                    { key: "omniroute_key", label: "OmniRoute API Key",    secret: true,  ph: "auto or token" },
                    { key: "ollama",        label: "Ollama Host URL",      secret: false, ph: "http://127.0.0.1:11434" },
                    { key: "llamacpp",      label: "llama.cpp Server URL", secret: false, ph: "http://127.0.0.1:8080/v1" }
                ]

                delegate: ColumnLayout {
                    id: secretFieldItem
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 3

                    Text {
                        text: secretFieldItem.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.subtext0
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: 8
                        color: Tokens.base
                        border.color: secretInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                        border.width: 1

                        TextInput {
                            id: secretInput
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontMono
                            font.pixelSize: 11
                            color: Tokens.text
                            clip: true
                            echoMode: (secretFieldItem.modelData.secret && !aiRoot.settingsWin.showAiSecrets)
                                      ? TextInput.Password
                                      : TextInput.Normal

                            function syncFromLoad() {
                                const k = secretFieldItem.modelData.key;
                                const w = aiRoot.settingsWin;
                                if (k === "gemini") text = w.aiKeyGemini;
                                else if (k === "anthropic") text = w.aiKeyAnthropic;
                                else if (k === "openai") text = w.aiKeyOpenAI;
                                else if (k === "openrouter") text = w.aiKeyOpenRouter;
                                else if (k === "omniroute_url") text = w.aiOmnirouteUrl;
                                else if (k === "omniroute_key") text = w.aiKeyOmniroute;
                                else if (k === "ollama") text = w.aiOllamaHost;
                                else if (k === "llamacpp") text = w.aiLlamaCppUrl;
                            }

                            Connections {
                                target: aiRoot.settingsWin
                                function on_AiSecretsLoadedRevChanged() { secretInput.syncFromLoad(); }
                            }

                            Component.onCompleted: syncFromLoad()

                            onTextChanged: {
                                const k = secretFieldItem.modelData.key;
                                const w = aiRoot.settingsWin;
                                if (k === "gemini") w.aiKeyGemini = text;
                                else if (k === "anthropic") w.aiKeyAnthropic = text;
                                else if (k === "openai") w.aiKeyOpenAI = text;
                                else if (k === "openrouter") w.aiKeyOpenRouter = text;
                                else if (k === "omniroute_url") w.aiOmnirouteUrl = text;
                                else if (k === "omniroute_key") w.aiKeyOmniroute = text;
                                else if (k === "ollama") w.aiOllamaHost = text;
                                else if (k === "llamacpp") w.aiLlamaCppUrl = text;
                            }

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: secretInput.text === ""
                                text: secretFieldItem.modelData.ph
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: Tokens.overlay0
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                implicitHeight: 30
                implicitWidth: saveKeysLbl.implicitWidth + 20
                radius: 8
                color: saveKeysMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                Text {
                    id: saveKeysLbl
                    anchors.centerIn: parent
                    text: "Save Keys & Test Providers"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }

                MouseArea {
                    id: saveKeysMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: aiRoot.settingsWin.saveAiSecretsAndProbe()
                }
            }

            Text {
                Layout.fillWidth: true
                text: aiRoot.settingsWin.aiProbeSummary
                font.family: Tokens.fontMono
                font.pixelSize: 10
                color: Tokens.subtext1
                elide: Text.ElideRight
            }
        }
    }

    // =========================================================================
    // 3. VOICE & COMPUTER USE SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai voice pipeline mute privacy cloud stt tts parakeet whisper faster-whisper vosk piper espeak spd-say voicestudio speed wake word input output audio device idle unload sfx live mode", "voice")
        title: "Voice Pipeline, STT & TTS"
        subtitle: "Zero-idle-RAM push-to-talk speech recognition, voice synthesis, wake word, and audio routing"

        SettingsToggleRow {
            label: "Enable Voice Pipeline"
            description: "Activate local push-to-talk STT/TTS runtime and Mic controls in the AI overlay"
            iconName: "mic"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceEnabled : true
            onToggled: function(val) { aiRoot.saveProp("voiceEnabled", val); }
        }

        SettingsToggleRow {
            label: "Mute Microphone (Privacy Lock)"
            description: "Block push-to-talk audio capture even when triggered by keyboard shortcut"
            iconName: "mic-off"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceMuted : false
            onToggled: function(val) { aiRoot.saveProp("voiceMuted", val); }
        }

        SettingsToggleRow {
            label: "Allow Cloud Voice STT/TTS"
            description: "Allow cloud transcription/synthesis fallback when local STT/TTS engines are unavailable"
            iconName: "info"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceAllowCloudVoice : false
            onToggled: function(val) { aiRoot.saveProp("voiceAllowCloudVoice", val); }
        }

        SettingsToggleRow {
            label: "Voice Live Mode"
            description: "Continuous voice turn-taking & spoken response playback when voice chat is active"
            iconName: "mic"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceLiveMode : false
            onToggled: function(val) { aiRoot.saveProp("voiceLiveMode", val); }
        }

        SettingsToggleRow {
            label: "Voice Chime SFX"
            description: "Play subtle audio chimes for listening, complete, and confirmation alerts"
            iconName: "speaker"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceSfxEnabled : true
            onToggled: function(val) { aiRoot.saveProp("voiceSfxEnabled", val); }
        }

        SettingsToggleRow {
            label: "Wake-Word Detection"
            description: "Listen for the configured wake phrase when Live Voice Mode is open (off by default)"
            iconName: "bell"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceWakeWordEnabled : false
            onToggled: function(val) { aiRoot.saveProp("voiceWakeWordEnabled", val); }
        }

        SettingsTextFieldRow {
            label: "Wake-Word Phrase"
            description: "Trigger phrase when Wake-Word Detection is active (2-40 characters)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceWakeWord : "Hey Sidr"
            placeholderText: "Hey Sidr"
            buttonLabel: "Set"
            secondaryButtonLabel: "Reset"
            mono: false
            onSubmitted: function(txt) {
                const cleaned = String(txt || "").trim();
                if (cleaned.length >= 2 && cleaned.length <= 40) {
                    aiRoot.saveProp("voiceWakeWord", cleaned);
                }
            }
            onSecondaryClicked: aiRoot.saveProp("voiceWakeWord", "Hey Sidr")
        }

        SettingsSegmentedRow {
            label: "STT Backend"
            description: "Local speech-to-text engine preference (Auto prefers Parakeet / whisper.cpp / faster-whisper / Vosk)"
            options: [
                { value: "auto",           label: "Auto" },
                { value: "parakeet",       label: "Parakeet" },
                { value: "whisper.cpp",    label: "whisper.cpp" },
                { value: "faster-whisper", label: "faster-whisper" },
                { value: "vosk",           label: "Vosk" },
                { value: "cloud",          label: "Cloud" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceSttBackend : "auto"
            onSelected: function(v) { aiRoot.saveProp("voiceSttBackend", v); }
        }

        SettingsSegmentedRow {
            label: "TTS Backend"
            description: "Text-to-speech synthesis backend preference (VoiceStudio runs local neural voices)"
            options: [
                { value: "auto",        label: "Auto" },
                { value: "piper",       label: "Piper" },
                { value: "espeak-ng",   label: "eSpeak-NG" },
                { value: "spd-say",     label: "SpeechD" },
                { value: "voicestudio", label: "VoiceStudio" },
                { value: "cloud",       label: "Cloud" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceTtsBackend : "auto"
            onSelected: function(v) { aiRoot.saveProp("voiceTtsBackend", v); }
        }

        SettingsTextFieldRow {
            label: "Preferred TTS Voice ID / Model"
            description: "Optional voice name or Piper ONNX model path (leave blank for backend default)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceTtsVoice : ""
            placeholderText: "Default backend voice (e.g. en_US-amy-medium)"
            buttonLabel: "Apply"
            secondaryButtonLabel: "Clear"
            onSubmitted: function(txt) { aiRoot.saveProp("voiceTtsVoice", String(txt || "").trim()); }
            onSecondaryClicked: aiRoot.saveProp("voiceTtsVoice", "")
        }

        SettingsSliderRow {
            label: "TTS Speech Speed"
            description: "Adjust spoken playback rate (0.50x to 2.50x)"
            from: 50
            to: 250
            stepSize: 5
            suffix: "%"
            value: aiRoot.settingsWin.configStore ? Math.round(aiRoot.settingsWin.configStore.voiceTtsSpeed * 100) : 100
            onValueEdited: function(v) {
                aiRoot.saveProp("voiceTtsSpeed", Math.max(0.5, Math.min(2.5, Math.round(v) / 100.0)));
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: Tokens.spaceSm
            rowSpacing: Tokens.spaceSm

            SettingsTextFieldRow {
                Layout.fillWidth: true
                label: "Audio Input Device"
                description: "ALSA / PipeWire capture source"
                value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceInputDevice : "default"
                placeholderText: "default"
                buttonLabel: "Set"
                onSubmitted: function(txt) {
                    const cleaned = String(txt || "").trim() || "default";
                    aiRoot.saveProp("voiceInputDevice", cleaned);
                }
            }

            SettingsTextFieldRow {
                Layout.fillWidth: true
                label: "Audio Output Device"
                description: "ALSA / PipeWire playback sink"
                value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceOutputDevice : "default"
                placeholderText: "default"
                buttonLabel: "Set"
                onSubmitted: function(txt) {
                    const cleaned = String(txt || "").trim() || "default";
                    aiRoot.saveProp("voiceOutputDevice", cleaned);
                }
            }
        }

        SettingsSliderRow {
            label: "Voice Engine Idle Unload"
            description: "Seconds of silence before unloaded local STT/TTS models free RAM"
            from: 5
            to: 600
            stepSize: 5
            suffix: " s"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.voiceIdleUnloadS : 30
            onValueEdited: function(v) {
                aiRoot.saveProp("voiceIdleUnloadS", Math.max(1, Math.min(3600, Math.round(v))));
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai computer use screen window input control cloud vision ocr screenshot history", "voice")
        title: "Computer Use (Screen & Input)"
        subtitle: "Screen reading, local OCR, vision privacy, and explicit desktop pointer/keyboard automation"

        SettingsToggleRow {
            label: "Enable Computer Use (Screen & Window)"
            description: "Allow Sidr to capture active windows, run local OCR, and inspect visible UI elements"
            iconName: "monitor"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.computerUseEnabled : true
            onToggled: function(val) { aiRoot.saveProp("computerUseEnabled", val); }
        }

        SettingsToggleRow {
            label: "Allow Desktop Input Control"
            description: "Permit mouse clicks and typing on your desktop (each action requires Tier 2 approval)"
            iconName: "keyboard"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.computerUseAllowInputControl : false
            onToggled: function(val) { aiRoot.saveProp("computerUseAllowInputControl", val); }
        }

        SettingsToggleRow {
            label: "Allow Cloud Vision Upload"
            description: "Allow encrypted screenshots to be sent to Gemini / Claude / OpenAI when local vision isn't active"
            iconName: "image"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.computerUseAllowCloudVision : false
            onToggled: function(val) { aiRoot.saveProp("computerUseAllowCloudVision", val); }
        }

        SettingsToggleRow {
            label: "Retain Screenshot History"
            description: "Keep temporary captures in cache after a turn finishes (off cleans captures automatically)"
            iconName: "folder"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.computerUseRetainScreenshots : false
            onToggled: function(val) { aiRoot.saveProp("computerUseRetainScreenshots", val); }
        }
    }

    // =========================================================================
    // 4. MEMORY & RESEARCH SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai persistent memory sqlite memory.db pause sync dir folder search export import markdown preference project decision profile task conflict delete clear", "memory")
        title: "Persistent Memory & Brain Sync"
        subtitle: "Encrypted/local SQLite long-term memory (~/.local/share/sidr/memory.db) with Markdown sync"

        SettingsToggleRow {
            label: "Pause AI Persistent Memory"
            description: "Temporarily stop saving or injecting long-term memories across conversations"
            iconName: "pause"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiMemoryPaused : false
            onToggled: function(val) { aiRoot.saveProp("aiMemoryPaused", val); }
        }

        SettingsTextFieldRow {
            label: "Brain & Memory Sync Directory"
            description: "Optional synced folder (e.g. Syncthing / Dropbox) for cross-machine AI memory mirrors"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiSyncDir : ""
            placeholderText: "Disabled (e.g. ~/Sync/sidr-brain)"
            buttonLabel: "Save"
            secondaryButtonLabel: "Clear"
            onSubmitted: function(txt) { aiRoot.saveProp("aiSyncDir", String(txt || "").trim()); }
            onSecondaryClicked: aiRoot.saveProp("aiSyncDir", "")
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: memPanelCol.implicitHeight + Tokens.spaceMd
            radius: 10
            color: Tokens.glassRecessed

            ColumnLayout {
                id: memPanelCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                spacing: Tokens.spaceXs + 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Memory Records (memory.db)"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeSm
                        font.weight: Font.DemiBold
                        color: Tokens.text
                        Layout.fillWidth: true
                    }

                    Text {
                        text: aiRoot.settingsWin.aiMemoryStatus
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.subtext0
                        elide: Text.ElideRight
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: 7
                        color: Tokens.base
                        border.color: memSearchInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                        border.width: 1

                        TextInput {
                            id: memSearchInput
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.text
                            clip: true
                            onTextChanged: aiRoot.settingsWin.aiMemoryQuery = text
                            Keys.onReturnPressed: aiRoot.settingsWin.loadAiMemories()

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: memSearchInput.text === ""
                                text: "Search memories (BM25 + TF-IDF)..."
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.overlay0
                            }
                        }
                    }

                    Repeater {
                        model: [
                            { label: "Search",    action: "search", danger: false },
                            { label: "Export MD", action: "export", danger: false },
                            { label: "Import MD", action: "import", danger: false },
                            { label: "Clear All", action: "clear",  danger: true  }
                        ]

                        delegate: Rectangle {
                            id: memToolBtn
                            required property var modelData
                            implicitHeight: 28
                            implicitWidth: memToolLbl.implicitWidth + 12
                            radius: 7
                            color: memToolMouse.containsMouse ? Tokens.pillHover : Tokens.base

                            Text {
                                id: memToolLbl
                                anchors.centerIn: parent
                                text: memToolBtn.modelData.label
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                color: memToolBtn.modelData.danger ? Tokens.red : Tokens.text
                            }

                            MouseArea {
                                id: memToolMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const a = memToolBtn.modelData.action;
                                    if (a === "search") aiRoot.settingsWin.loadAiMemories();
                                    else if (a === "export") aiRoot.settingsWin.exportAiMemories();
                                    else if (a === "import") aiRoot.settingsWin.importAiMemories();
                                    else if (a === "clear") aiRoot.settingsWin.clearAiMemories();
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: 7
                        color: Tokens.base
                        border.color: memAddInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                        border.width: 1

                        TextInput {
                            id: memAddInput
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            verticalAlignment: Text.AlignVCenter
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.text
                            clip: true
                            onTextChanged: aiRoot.settingsWin.aiNewMemoryText = text
                            Keys.onReturnPressed: aiRoot.settingsWin.addAiMemory()

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: memAddInput.text === ""
                                text: "Add preference, profile, project, or decision note..."
                                font.family: Tokens.fontSans
                                font.pixelSize: Tokens.fontSizeXs
                                color: Tokens.overlay0
                            }
                        }
                    }

                    Repeater {
                        model: ["preference", "project", "decision", "profile", "task"]

                        delegate: Rectangle {
                            id: catChip
                            required property string modelData
                            readonly property bool selected: aiRoot.settingsWin.aiNewMemoryCategory === catChip.modelData
                            implicitHeight: 26
                            implicitWidth: catChipLbl.implicitWidth + 10
                            radius: 6
                            color: catChip.selected ? Tokens.accentMauve : Tokens.base

                            Text {
                                id: catChipLbl
                                anchors.centerIn: parent
                                text: catChip.modelData
                                font.family: Tokens.fontSans
                                font.pixelSize: 10
                                color: catChip.selected ? Tokens.accentText : Tokens.subtext1
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: aiRoot.settingsWin.aiNewMemoryCategory = catChip.modelData
                            }
                        }
                    }

                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: memAddBtnLbl.implicitWidth + 14
                        radius: 7
                        color: memAddBtnMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                        Text {
                            id: memAddBtnLbl
                            anchors.centerIn: parent
                            text: "Save"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: Tokens.accentText
                        }

                        MouseArea {
                            id: memAddBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.addAiMemory()
                        }
                    }
                }

                Text {
                    visible: aiRoot.settingsWin.aiMemories.length === 0
                    text: "No memories stored yet."
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.overlay0
                }

                Repeater {
                    model: aiRoot.settingsWin.aiMemories

                    delegate: Rectangle {
                        id: memRow
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: memRowLayout.implicitHeight + 10
                        radius: 7
                        color: Tokens.base
                        border.color: memRow.modelData.contradicts_id ? Tokens.red : Tokens.borderSubtle
                        border.width: 1

                        RowLayout {
                            id: memRowLayout
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 6
                            spacing: 6

                            Text {
                                text: "[" + String(memRow.modelData.category || "memory") + "]"
                                      + (memRow.modelData.project_scope ? (" (" + String(memRow.modelData.project_scope) + ")") : "")
                                      + (memRow.modelData.contradicts_id ? " [conflict]" : "")
                                font.family: Tokens.fontMono
                                font.pixelSize: 10
                                color: memRow.modelData.contradicts_id ? Tokens.red : Tokens.accentMauve
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(memRow.modelData.content || "")
                                font.family: Tokens.fontSans
                                font.pixelSize: 11
                                color: Tokens.text
                                wrapMode: Text.Wrap
                            }

                            Rectangle {
                                implicitHeight: 22
                                implicitWidth: delMemLbl.implicitWidth + 10
                                radius: 6
                                color: delMemMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                                Text {
                                    id: delMemLbl
                                    anchors.centerIn: parent
                                    text: "Delete"
                                    font.family: Tokens.fontSans
                                    font.pixelSize: 10
                                    color: Tokens.red
                                }

                                MouseArea {
                                    id: delMemMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: aiRoot.settingsWin.deleteAiMemory(memRow.modelData.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai research web search documents fts5 searxng duckduckgo brave loopback url fetch bytes index mb excluded paths globs", "memory")
        title: "Web Research & Document Indexing"
        subtitle: "SSRF-safe web search/fetch budgets and local SQLite FTS5 workspace document indexing"

        SettingsToggleRow {
            label: "Enable Research & Document Index"
            description: "Allow AI web searches, SSRF-safe page fetching, and local workspace document retrieval"
            iconName: "search"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.researchEnabled : true
            onToggled: function(val) { aiRoot.saveProp("researchEnabled", val); }
        }

        SettingsSegmentedRow {
            label: "Web Search Provider"
            description: "Auto prefers loopback SearXNG -> DuckDuckGo; Brave uses secrets.env key"
            options: [
                { value: "auto",       label: "Auto" },
                { value: "searxng",    label: "SearXNG" },
                { value: "duckduckgo", label: "DuckDuckGo" },
                { value: "brave",      label: "Brave" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.researchSearchProvider : "auto"
            onSelected: function(v) { aiRoot.saveProp("researchSearchProvider", v); }
        }

        SettingsTextFieldRow {
            label: "Loopback SearXNG URL"
            description: "Private self-hosted SearXNG instance (http(s)://127.0.0.1:... or localhost)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.researchSearxngUrl : ""
            placeholderText: "http://127.0.0.1:8080"
            buttonLabel: "Save URL"
            statusText: aiRoot.settingsWin.aiResearchUrlStatus
            onSubmitted: function(txt) {
                if (!aiRoot.settingsWin.configStore) return;
                if (aiRoot.settingsWin.configStore.setResearchSearxngUrl(txt)) {
                    aiRoot.settingsWin.aiResearchUrlStatus = String(txt || "").trim() === "" ? "Cleared SearXNG URL" : "Saved SearXNG URL";
                } else {
                    aiRoot.settingsWin.aiResearchUrlStatus = "Rejected: only http(s)://127.0.0.1, ::1, or localhost URLs allowed";
                }
            }
        }

        SettingsSliderRow {
            label: "Max Web Fetch Size"
            description: "Maximum response size (KB) per fetched web page (64 KB to 10 MB)"
            from: 64
            to: 10240
            stepSize: 64
            suffix: " KB"
            value: aiRoot.settingsWin.configStore ? Math.max(64, Math.round(aiRoot.settingsWin.configStore.researchMaxFetchBytes / 1024)) : 1024
            onValueEdited: function(v) {
                const clampedBytes = Math.max(1024, Math.min(10485760, Math.round(v) * 1024));
                aiRoot.saveProp("researchMaxFetchBytes", clampedBytes);
            }
        }

        SettingsSliderRow {
            label: "Max Indexed Document Size"
            description: "Skip indexing files larger than this size threshold (1-100 MB)"
            from: 1
            to: 100
            stepSize: 1
            suffix: " MB"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.researchMaxIndexFileMb : 20
            onValueEdited: function(v) { aiRoot.saveProp("researchMaxIndexFileMb", Math.max(1, Math.min(100, Math.round(v)))); }
        }

        SettingsChipListEditor {
            label: "Excluded Document Indexing Paths & Globs"
            description: "Directories or glob patterns excluded from FTS5 local workspace indexing"
            items: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.researchExcludedPaths : []
            placeholderText: "Add path or glob (e.g. private, *.bak)"
            onItemsUpdated: function(nextList) {
                if (aiRoot.settingsWin.configStore) aiRoot.settingsWin.configStore.setResearchExcludedPaths(nextList);
            }
        }
    }

    // =========================================================================
    // 5. AGENTS, SKILLS & MCP SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai agents workers background concurrent steps task plan approval allowed project roots", "agents")
        title: "Background Agents & Task Planner"
        subtitle: "Multi-step autonomous delegation bounds, concurrency limits, and project root sandboxing"

        SettingsToggleRow {
            label: "Enable Background Multi-Agent Workers"
            description: "Allow the assistant to spawn subagents for codebase exploration, coding, and synthesis"
            iconName: "robot"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.agentsEnabled : true
            onToggled: function(val) { aiRoot.saveProp("agentsEnabled", val); }
        }

        SettingsSliderRow {
            label: "Max Concurrent Agents"
            description: "Maximum parallel subagent workers running simultaneously (1-8)"
            from: 1
            to: 8
            stepSize: 1
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.agentsMaxConcurrent : 2
            onValueEdited: function(v) { aiRoot.saveProp("agentsMaxConcurrent", Math.max(1, Math.min(8, Math.round(v)))); }
        }

        SettingsSliderRow {
            label: "Max Steps Per Agent Task"
            description: "Safety step ceiling per delegated agent run (1-50)"
            from: 1
            to: 50
            stepSize: 1
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.agentsMaxStepsPerTask : 12
            onValueEdited: function(v) { aiRoot.saveProp("agentsMaxStepsPerTask", Math.max(1, Math.min(50, Math.round(v)))); }
        }

        SettingsToggleRow {
            label: "Require Plan Approval Before Execution"
            description: "Prompt for user confirmation before an agent starts executing a multi-step plan"
            iconName: "lock"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.agentsRequirePlanApproval : true
            onToggled: function(val) { aiRoot.saveProp("agentsRequirePlanApproval", val); }
        }

        SettingsChipListEditor {
            label: "Allowed Agent Project Roots"
            description: "Restrict agent file operations to these workspace directories (empty = default home rules)"
            items: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.agentsAllowedProjectRoots : []
            placeholderText: "Add allowed root (e.g. ~/projects)"
            emptyHintText: "No explicit root restriction list (uses default workspace rules)."
            onItemsUpdated: function(nextList) { aiRoot.saveProp("agentsAllowedProjectRoots", nextList); }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai skills declarative auto learn skills dir directory refresh toggle", "agents")
        title: "Declarative Skills (SKILL.md)"
        subtitle: "Reusable instruction packs and automatic workflow skill learning"

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Text {
                text: aiRoot.settingsWin.aiSkillsStatus
                font.family: Tokens.fontMono
                font.pixelSize: 10
                color: Tokens.subtext0
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            Rectangle {
                implicitHeight: 26
                implicitWidth: skillRefreshLbl.implicitWidth + 14
                radius: 7
                color: skillRefreshMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: skillRefreshLbl
                    anchors.centerIn: parent
                    text: "Refresh"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.text
                }

                MouseArea {
                    id: skillRefreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: aiRoot.settingsWin.loadAiIntegrations()
                }
            }
        }

        SettingsToggleRow {
            label: "Enable Declarative Skills"
            description: "Load SKILL.md instruction packs into the AI runtime prompt when relevant"
            iconName: "sparkles"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.integrationsSkillsEnabled : true
            onToggled: function(val) { aiRoot.saveProp("integrationsSkillsEnabled", val); }
        }

        SettingsToggleRow {
            label: "Auto-Learn New Skills"
            description: "Allow Sidr to propose and record reusable SKILL.md packs after complex solved tasks"
            iconName: "sparkles"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiAutoLearnSkills : true
            onToggled: function(val) { aiRoot.saveProp("aiAutoLearnSkills", val); }
        }

        SettingsTextFieldRow {
            label: "Custom Skills Directory"
            description: "Override location scanned for custom skills (blank = ~/.config/sidr/skills)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.integrationsSkillsDir : ""
            placeholderText: "~/.config/sidr/skills"
            buttonLabel: "Save"
            secondaryButtonLabel: "Clear"
            onSubmitted: function(txt) {
                aiRoot.saveProp("integrationsSkillsDir", String(txt || "").trim());
                aiRoot.settingsWin.loadAiIntegrations();
            }
            onSecondaryClicked: {
                aiRoot.saveProp("integrationsSkillsDir", "");
                aiRoot.settingsWin.loadAiIntegrations();
            }
        }

        Text {
            text: "Installed & Built-in Skills (" + aiRoot.settingsWin.aiSkillsList.length + ")"
            font.family: Tokens.fontSans
            font.pixelSize: 11
            font.weight: Font.Medium
            color: Tokens.subtext1
        }

        Repeater {
            model: aiRoot.settingsWin.aiSkillsList

            delegate: Rectangle {
                id: skillRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: skillRowLayout.implicitHeight + 10
                radius: 7
                color: Tokens.glassRecessed
                border.color: skillRow.modelData.valid === false ? Tokens.red : Tokens.borderSubtle
                border.width: 1

                RowLayout {
                    id: skillRowLayout
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 6
                    spacing: 6

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: String(skillRow.modelData.name || "skill")
                                  + " v" + String(skillRow.modelData.version || "1.0.0")
                                  + " (" + String(skillRow.modelData.source || "local") + ")"
                                  + (skillRow.modelData.valid === false ? " [invalid]" : "")
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: skillRow.modelData.valid === false ? Tokens.red : Tokens.accentMauve
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(skillRow.modelData.description || "")
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: Tokens.subtext0
                            wrapMode: Text.Wrap
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: skillTogLbl.implicitWidth + 12
                        radius: 6
                        color: skillRow.modelData.enabled ? Tokens.accentMauve : Tokens.base

                        Text {
                            id: skillTogLbl
                            anchors.centerIn: parent
                            text: skillRow.modelData.enabled ? "Enabled" : "Disabled"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: skillRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.toggleSkillEnabled(skillRow.modelData.name, !!skillRow.modelData.enabled)
                        }
                    }
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai mcp servers model context protocol config path tools test transport stdio", "agents")
        title: "MCP Servers (Model Context Protocol)"
        subtitle: "External tool servers probed cleanly at runtime (" + aiRoot.settingsWin.aiMcpStatus + ")"

        SettingsTextFieldRow {
            label: "MCP Config File Path"
            description: "Path to standalone MCP server JSON manifest (blank = ~/.config/sidr/mcp.json)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.integrationsMcpConfigPath : ""
            placeholderText: "~/.config/sidr/mcp.json"
            buttonLabel: "Save"
            secondaryButtonLabel: "Clear"
            onSubmitted: function(txt) {
                aiRoot.saveProp("integrationsMcpConfigPath", String(txt || "").trim());
                aiRoot.settingsWin.loadAiIntegrations();
            }
            onSecondaryClicked: {
                aiRoot.saveProp("integrationsMcpConfigPath", "");
                aiRoot.settingsWin.loadAiIntegrations();
            }
        }

        RowLayout {
            Layout.fillWidth: true

            Text {
                text: "Configured MCP Servers (" + aiRoot.settingsWin.aiMcpServersList.length + ")"
                font.family: Tokens.fontSans
                font.pixelSize: 11
                font.weight: Font.Medium
                color: Tokens.subtext1
                Layout.fillWidth: true
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: mcpRefreshLbl.implicitWidth + 12
                radius: 7
                color: mcpRefreshMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: mcpRefreshLbl
                    anchors.centerIn: parent
                    text: "Refresh"
                    font.family: Tokens.fontSans
                    font.pixelSize: 10
                    color: Tokens.text
                }

                MouseArea {
                    id: mcpRefreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: aiRoot.settingsWin.loadAiIntegrations()
                }
            }
        }

        Text {
            visible: aiRoot.settingsWin.aiMcpServersList.length === 0
            text: "No MCP servers configured (add entries in integrations.mcp_servers or ~/.config/sidr/mcp.json)."
            font.family: Tokens.fontSans
            font.pixelSize: 11
            color: Tokens.overlay0
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }

        Repeater {
            model: aiRoot.settingsWin.aiMcpServersList

            delegate: Rectangle {
                id: mcpRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: mcpRowLayout.implicitHeight + 10
                radius: 7
                color: Tokens.glassRecessed
                border.color: mcpRow.modelData.blocked_reason ? Tokens.red : Tokens.borderSubtle
                border.width: 1

                RowLayout {
                    id: mcpRowLayout
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 6
                    spacing: 6

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: String(mcpRow.modelData.name || "mcp")
                                  + " [" + String(mcpRow.modelData.transport || "stdio")
                                  + " · Tier " + String(mcpRow.modelData.default_tier !== undefined ? mcpRow.modelData.default_tier : 2) + "]"
                                  + (mcpRow.modelData.blocked_reason ? (" · " + String(mcpRow.modelData.blocked_reason)) : "")
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: mcpRow.modelData.blocked_reason ? Tokens.red : Tokens.accentBlue
                        }

                        Text {
                            Layout.fillWidth: true
                            text: mcpRow.modelData.url
                                  ? String(mcpRow.modelData.url)
                                  : (String(mcpRow.modelData.command || "") + " " + (Array.isArray(mcpRow.modelData.args) ? mcpRow.modelData.args.join(" ") : "")).trim()
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.subtext0
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: mcpTestLbl.implicitWidth + 10
                        radius: 6
                        color: mcpTestMouse.containsMouse ? Tokens.pillHover : Tokens.base

                        Text {
                            id: mcpTestLbl
                            anchors.centerIn: parent
                            text: "Test"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.text
                        }

                        MouseArea {
                            id: mcpTestMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.testMcpServer(mcpRow.modelData.name)
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: mcpTogLbl.implicitWidth + 12
                        radius: 6
                        color: mcpRow.modelData.enabled ? Tokens.accentMauve : Tokens.base

                        Text {
                            id: mcpTogLbl
                            anchors.centerIn: parent
                            text: mcpRow.modelData.enabled ? "Enabled" : "Disabled"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: mcpRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.toggleMcpServerEnabled(mcpRow.modelData.name, !!mcpRow.modelData.enabled)
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 6. SAFETY & AUTOMATION SUB-TAB
    // =========================================================================
    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai safety local-only privacy approval strictness balanced strict autonomous tier confirmation audit log audit.jsonl protected paths reset", "safety")
        title: "Safety Broker & 4-Tier Policy"
        subtitle: "Execution gating, privacy air-gap, filesystem write protection, and audit logging"

        SettingsToggleRow {
            label: "Local-Only AI Mode"
            description: "Refuse cloud providers (Gemini/Claude/OpenAI/OpenRouter) and force local inference only"
            iconName: "lock"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.safetyLocalOnly : true
            onToggled: function(val) { aiRoot.saveProp("safetyLocalOnly", val); }
        }

        SettingsSegmentedRow {
            label: "Action Approval Strictness"
            description: "Balanced pauses on Tier 2 file/shell mutations; Strict pauses on Tier 1+ actions"
            options: [
                { value: "balanced", label: "Balanced (Tier 2+)" },
                { value: "strict",   label: "Strict (Tier 1+)" }
            ]
            currentValue: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.aiApprovalStrictness : "balanced"
            onSelected: function(v) { aiRoot.saveProp("aiApprovalStrictness", v); }
        }

        SettingsSegmentedRow {
            label: "Max Autonomous Tier (No Prompt)"
            description: "Highest tier allowed without interactive user approval (confirmation tier always sits above this)"
            options: [
                { value: "0", label: "Tier 0 · Read Only" },
                { value: "1", label: "Tier 1 · Reversible" },
                { value: "2", label: "Tier 2 · Mutations" }
            ]
            currentValue: String(aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.safetyMaxAutonomousTier : 1)
            onSelected: function(v) {
                const store = aiRoot.settingsWin ? aiRoot.settingsWin.configStore : null;
                if (!store) return;
                const tier = Math.max(0, Math.min(2, parseInt(v, 10) || 0));
                store.safetyMaxAutonomousTier = tier;
                if (store.safetyRequireConfirmationFromTier <= tier) {
                    store.safetyRequireConfirmationFromTier = Math.min(3, tier + 1);
                }
                store.saveConfig();
            }
        }

        SettingsSegmentedRow {
            label: "Require Confirmation Starting From"
            description: "Minimum action tier requiring deferred approval & pre-change snapshot (must exceed Autonomous Tier)"
            options: [
                { value: "1", label: "Tier 1+" },
                { value: "2", label: "Tier 2+" },
                { value: "3", label: "Tier 3 Only" }
            ]
            currentValue: String(aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.safetyRequireConfirmationFromTier : 2)
            onSelected: function(v) {
                const store = aiRoot.settingsWin ? aiRoot.settingsWin.configStore : null;
                if (!store) return;
                const requested = Math.max(1, Math.min(3, parseInt(v, 10) || 2));
                const minAllowed = Math.min(3, store.safetyMaxAutonomousTier + 1);
                store.safetyRequireConfirmationFromTier = Math.max(requested, minAllowed);
                store.saveConfig();
            }
        }

        SettingsToggleRow {
            label: "Write Security Audit Log"
            description: "Record all tool invocations and safety decisions to ~/.local/share/sidr/audit.jsonl"
            iconName: "info"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.safetyAuditLogEnabled : true
            onToggled: function(val) { aiRoot.saveProp("safetyAuditLogEnabled", val); }
        }

        SettingsChipListEditor {
            label: "Protected System Paths"
            description: "Critical system prefixes blocked from automated AI writes (at least one entry required)"
            items: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.safetyProtectedPaths : []
            placeholderText: "Add protected path prefix (e.g. /opt)"
            resetButtonLabel: "Reset Defaults"
            allowEmpty: false
            onItemsUpdated: function(nextList) {
                if (nextList.length > 0) aiRoot.saveProp("safetyProtectedPaths", nextList);
            }
            onResetRequested: {
                if (aiRoot.settingsWin.configStore) {
                    aiRoot.saveProp("safetyProtectedPaths", aiRoot.settingsWin.configStore.defaultSafetyProtectedPaths.slice());
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: tierCol.implicitHeight + Tokens.spaceMd
            radius: 10
            color: Tokens.glassRecessed

            ColumnLayout {
                id: tierCol
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                spacing: 3

                Text {
                    text: "4-Tier Policy: Tier 0 Read · Tier 1 Reversible · Tier 2 Deferred Approval + Snapshot · Tier 3 Blocked"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    font.weight: Font.DemiBold
                    color: Tokens.text
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }

                Text {
                    text: "Audit trail: ~/.local/share/sidr/audit.jsonl · Secrets: ~/.config/sidr/secrets.env"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }
    }

    SettingsCard {
        visible: aiRoot.settingsWin.matchesSearch("ai", "ai automation routines reminders briefing morning timer systemd schedule timezone concurrent focus distractions", "safety")
        title: "Routines, Focus Guard & Automation"
        subtitle: "Zero-idle-RAM scheduled routines, reminders, distraction guard, and systemd user timer sync"

        SettingsToggleRow {
            label: "Enable Automation Scheduler"
            description: "Allow scheduled routines and one-shot reminders to trigger notifications and summaries"
            iconName: "timer"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.automationEnabled : true
            onToggled: function(val) { aiRoot.saveProp("automationEnabled", val); }
        }

        SettingsToggleRow {
            label: "systemd --user Background Timer"
            description: "Run due routines on a 60s user timer even when the AI window stays closed"
            iconName: "refresh"
            checked: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.automationSystemdUserTimer : false
            onToggled: function(val) {
                aiRoot.saveProp("automationSystemdUserTimer", val);
                aiRoot.settingsWin.syncAutomationTimer(val);
            }
        }

        SettingsTextFieldRow {
            label: "Scheduler Timezone"
            description: "IANA timezone or 'local' (e.g. Asia/Kolkata, America/New_York, UTC)"
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.automationTimezone : "local"
            placeholderText: "local"
            buttonLabel: "Set TZ"
            statusText: aiRoot.settingsWin.aiAutomationTzStatus
            onSubmitted: function(txt) {
                if (!aiRoot.settingsWin.configStore) return;
                if (aiRoot.settingsWin.configStore.setAutomationTimezone(txt)) {
                    aiRoot.settingsWin.aiAutomationTzStatus = "Saved timezone: " + aiRoot.settingsWin.configStore.automationTimezone;
                } else {
                    aiRoot.settingsWin.aiAutomationTzStatus = "Invalid timezone string (expected local, UTC, or IANA zone)";
                }
            }
        }

        SettingsSliderRow {
            label: "Max Concurrent Routines"
            description: "Maximum scheduled routines executing in parallel (1-4)"
            from: 1
            to: 4
            stepSize: 1
            value: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.automationMaxConcurrentRoutines : 1
            onValueEdited: function(v) {
                aiRoot.saveProp("automationMaxConcurrentRoutines", Math.max(1, Math.min(4, Math.round(v))));
            }
        }

        SettingsChipListEditor {
            label: "Focus Distraction App Classes"
            description: "Window classes/titles treated as distractions during Focus routines (normalized lowercase)"
            items: aiRoot.settingsWin.configStore ? aiRoot.settingsWin.configStore.automationFocusDistractions : []
            placeholderText: "Add app class (e.g. discord, steam, reddit)"
            lowercaseEntries: true
            emptyHintText: "No distraction apps listed yet."
            onItemsUpdated: function(nextList) { aiRoot.saveProp("automationFocusDistractions", nextList); }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 32
                radius: 9
                color: briefMouse.containsMouse ? Tokens.pillHover : Tokens.glassRecessed

                Row {
                    anchors.centerIn: parent
                    spacing: 6
                    MonoIcon { anchors.verticalCenter: parent.verticalCenter; name: "timer"; size: 13; color: Tokens.accentMauve }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Enable Morning Briefing (0-RAM)"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.text
                    }
                }

                MouseArea {
                    id: briefMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (aiRoot.settingsWin.configStore) {
                            aiRoot.settingsWin.configStore.automationSystemdUserTimer = true;
                            aiRoot.settingsWin.configStore.scheduleSave();
                        }
                        aiRoot.settingsWin.setupMorningBriefing();
                    }
                }
            }

            Rectangle {
                implicitHeight: 32
                implicitWidth: rtnRefLbl.implicitWidth + 16
                radius: 9
                color: rtnRefMouse.containsMouse ? Tokens.pillHover : Tokens.surface1

                Text {
                    id: rtnRefLbl
                    anchors.centerIn: parent
                    text: "Refresh"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.text
                }

                MouseArea {
                    id: rtnRefMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: aiRoot.settingsWin.loadAiRoutines()
                }
            }
        }

        Text {
            text: "Status: " + aiRoot.settingsWin.aiRoutinesStatus
            font.family: Tokens.fontMono
            font.pixelSize: 10
            color: Tokens.subtext0
            Layout.fillWidth: true
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                color: Tokens.base
                border.color: quickReminderMsgInput.activeFocus ? Tokens.accentMauve : Tokens.borderSubtle
                border.width: 1

                TextInput {
                    id: quickReminderMsgInput
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    verticalAlignment: Text.AlignVCenter
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.text
                    clip: true

                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: quickReminderMsgInput.text === ""
                        text: "New reminder (e.g. Check builds)..."
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.overlay0
                    }
                }
            }

            Rectangle {
                implicitWidth: 68
                implicitHeight: 30
                radius: 8
                color: Tokens.base
                border.color: Tokens.borderSubtle
                border.width: 1

                TextInput {
                    id: quickReminderAtInput
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    verticalAlignment: Text.AlignVCenter
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    color: Tokens.text
                    text: "+15m"
                    clip: true
                }
            }

            Rectangle {
                implicitHeight: 30
                implicitWidth: 58
                radius: 8
                color: remAddMouse.containsMouse ? Tokens.accentLavender : Tokens.accentMauve

                Text {
                    anchors.centerIn: parent
                    text: "Remind"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: Tokens.accentText
                }

                MouseArea {
                    id: remAddMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        aiRoot.settingsWin.addQuickReminder(quickReminderMsgInput.text, quickReminderAtInput.text);
                        quickReminderMsgInput.text = "";
                    }
                }
            }
        }

        Repeater {
            model: aiRoot.settingsWin.aiRoutinesList

            delegate: Rectangle {
                id: rtnRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: rtnInner.implicitHeight + 10
                radius: 8
                color: Tokens.glassRecessed
                border.color: Tokens.borderSubtle
                border.width: 1

                RowLayout {
                    id: rtnInner
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 6
                    spacing: 6

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            text: String(rtnRow.modelData.name || "routine") + " [" + String(rtnRow.modelData.kind || "") + "]"
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Tokens.text
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Text {
                            text: String(rtnRow.modelData.schedule_type || "") + " " + String(rtnRow.modelData.schedule_expr || "") + " · " + String(rtnRow.modelData.last_status || "IDLE")
                            font.family: Tokens.fontMono
                            font.pixelSize: 9
                            color: Tokens.subtext0
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: 36
                        radius: 6
                        color: rtnRunMouse.containsMouse ? Tokens.pillHover : Tokens.base

                        Text {
                            anchors.centerIn: parent
                            text: "Run"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: Tokens.text
                        }

                        MouseArea {
                            id: rtnRunMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.runRoutineNow(rtnRow.modelData.name)
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: rtnTogTxt.implicitWidth + 10
                        radius: 6
                        color: rtnRow.modelData.enabled ? Tokens.accentMauve : Tokens.base

                        Text {
                            id: rtnTogTxt
                            anchors.centerIn: parent
                            text: rtnRow.modelData.enabled ? "On" : "Off"
                            font.family: Tokens.fontSans
                            font.pixelSize: 10
                            color: rtnRow.modelData.enabled ? Tokens.accentText : Tokens.subtext1
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.toggleRoutineEnabled(rtnRow.modelData.name, !!rtnRow.modelData.enabled)
                        }
                    }

                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: 22
                        radius: 6
                        color: rtnDelMouse.containsMouse ? Tokens.pillHover : Tokens.base

                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            font.family: Tokens.fontMono
                            font.pixelSize: 12
                            color: Tokens.red
                        }

                        MouseArea {
                            id: rtnDelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: aiRoot.settingsWin.removeRoutine(rtnRow.modelData.name)
                        }
                    }
                }
            }
        }
    }
}
