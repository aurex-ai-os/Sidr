pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"

StyledRect {
    id: menu

    property string mode: "wallpaper" // "wallpaper" | "icon" | "drop"
    property var targetItem: null
    property var dropTargetItem: null
    property bool useStacks: false
    property string sortBy: "none"
    property bool editWidgetsActive: false
    property string activeTag: ""

    signal actionTriggered(string actionId, string extra)
    signal tagSelected(string tagColor)
    signal closeRequested()

    readonly property var tagPalette: [
        { id: "",       color: "transparent", label: "Clear" },
        { id: "red",    color: "#EF4444",     label: "Red" },
        { id: "orange", color: "#F97316",     label: "Orange" },
        { id: "yellow", color: "#EAB308",     label: "Yellow" },
        { id: "green",  color: "#22C55E",     label: "Green" },
        { id: "blue",   color: "#3B82F6",     label: "Blue" },
        { id: "purple", color: "#A855F7",     label: "Purple" },
        { id: "gray",   color: "#94A3B8",     label: "Gray" }
    ]

    property bool showSortSub: false
    onVisibleChanged: {
        if (!visible) menu.showSortSub = false;
    }

    variant: "popup"
    radius: 14
    width: 240
    height: Math.max(40, col.implicitHeight + 12)
    z: 90

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: 6
        spacing: 2

        // WALLPAPER MENU
        Repeater {
            model: menu.mode === "wallpaper" ? [
                { id: "new_folder",   label: "New Folder",                       icon: "folder",   accent: false, danger: false },
                { id: "new_note",     label: "New Note",                         icon: "clipboard",accent: false, danger: false },
                { id: "wallpaper",    label: "Change Wallpaper…",                icon: "image",    accent: false, danger: false },
                { id: "edit_widgets", label: menu.editWidgetsActive ? "Done Editing Widgets" : "Edit Widgets (Super+Shift+E)", icon: "sliders", accent: true, danger: false },
                { id: "use_stacks",   label: (menu.useStacks ? "✓ " : "") + "Use Stacks", icon: "monitor", accent: menu.useStacks, danger: false },
                { id: "sort_menu",    label: "Sort By  ▸ (" + menu.sortBy + ")", icon: "search",   accent: false, danger: false },
                { id: "snap_grid",    label: "Clean Up / Snap to Grid",          icon: "home",     accent: false, danger: false },
                { id: "view_options", label: "Show View Options",                icon: "settings", accent: false, danger: false }
            ] : []

            delegate: Rectangle {
                id: wRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 8
                color: wMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    MonoIcon {
                        name: wRow.modelData.icon
                        size: 13
                        color: wRow.modelData.accent ? Tokens.accentBlue : Tokens.subtext1
                    }

                    Text {
                        Layout.fillWidth: true
                        text: wRow.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: wRow.modelData.accent ? Tokens.accentBlue : Tokens.text
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    id: wMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (wRow.modelData.id === "sort_menu") {
                            menu.showSortSub = !menu.showSortSub;
                        } else {
                            menu.actionTriggered(wRow.modelData.id, "");
                            menu.closeRequested();
                        }
                    }
                }
            }
        }

        // Inline Sort By picker when expanded inside wallpaper menu
        StyledRect {
            visible: menu.mode === "wallpaper" && menu.showSortSub
            variant: "recessed"
            radius: 10
            Layout.fillWidth: true
            implicitHeight: sortCol.implicitHeight + 8

            ColumnLayout {
                id: sortCol
                anchors.fill: parent
                anchors.margins: 4
                spacing: 2

                Repeater {
                    model: [
                        { id: "none",     label: "None (Freeform)" },
                        { id: "name",     label: "Name" },
                        { id: "kind",     label: "Kind" },
                        { id: "modified", label: "Date Modified" },
                        { id: "size",     label: "Size" }
                    ]

                    delegate: Rectangle {
                        id: sRow
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 24
                        radius: 6
                        color: sMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            text: (menu.sortBy === sRow.modelData.id ? "✓ " : "   ") + sRow.modelData.label
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            color: menu.sortBy === sRow.modelData.id ? Tokens.accentMauve : Tokens.subtext1
                        }

                        MouseArea {
                            id: sMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                menu.actionTriggered("sort_by", sRow.modelData.id);
                                menu.closeRequested();
                            }
                        }
                    }
                }
            }
        }

        // FILE / APP ICON MENU
        Repeater {
            model: {
                if (menu.mode !== "icon") return [];
                const out = [
                    { id: "open",          label: "Open",                         icon: "launcher", danger: false },
                    { id: "open_with",     label: "Open With…",                   icon: "window",   danger: false },
                    { id: "get_info",      label: "Get Info",                     icon: "info",     danger: false },
                    { id: "rename",        label: "Rename  (F2)",                 icon: "sliders",  danger: false },
                    { id: "duplicate",     label: "Duplicate",                    icon: "clipboard",danger: false },
                    { id: "compress",      label: "Compress (.zip)",              icon: "folder",   danger: false },
                    { id: "copy_file",     label: "Copy File URI",                icon: "clipboard",danger: false },
                    { id: "copy_path",     label: "Copy Path",                    icon: "clipboard",danger: false },
                    { id: "open_terminal", label: "Open in Terminal",             icon: "cpu",      danger: false },
                    { id: "send_ai",       label: "Quick Actions → Send to Sidr AI", icon: "sparkles", danger: false }
                ];
                if (menu.targetItem && menu.targetItem.isWebApp) {
                    out.push({ id: "remove_webapp", label: "Remove Web App", icon: "close", danger: true });
                }
                out.push({ id: "trash", label: "Move to Trash  (Del)", icon: "stop", danger: true });
                return out;
            }

            delegate: Rectangle {
                id: iRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: 27
                radius: 8
                color: iMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.13) : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    MonoIcon {
                        name: iRow.modelData.icon
                        size: 13
                        color: iRow.modelData.danger ? Tokens.red : (iRow.modelData.id === "send_ai" ? Tokens.accentMauve : Tokens.subtext1)
                    }

                    Text {
                        Layout.fillWidth: true
                        text: iRow.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: iRow.modelData.danger ? Tokens.red : Tokens.text
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    id: iMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        menu.actionTriggered(iRow.modelData.id, "");
                        menu.closeRequested();
                    }
                }
            }
        }

        // macOS Color Tags strip for icon menu
        Rectangle {
            visible: menu.mode === "icon"
            Layout.fillWidth: true
            implicitHeight: 30
            radius: 8
            color: Qt.rgba(1, 1, 1, 0.04)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 6

                Text {
                    text: "Tags:"
                    font.family: Tokens.fontSans
                    font.pixelSize: 11
                    color: Tokens.subtext0
                }

                Repeater {
                    model: menu.tagPalette

                    delegate: Rectangle {
                        id: dotRect
                        required property var modelData
                        readonly property bool isSel: menu.activeTag === dotRect.modelData.id
                        implicitWidth: 14
                        implicitHeight: 14
                        radius: 7
                        color: dotRect.modelData.color === "transparent" ? Qt.rgba(1, 1, 1, 0.08) : dotRect.modelData.color
                        border.width: dotRect.isSel ? 2 : 1
                        border.color: dotRect.isSel ? "#ffffff" : Qt.rgba(1, 1, 1, 0.28)

                        Text {
                            visible: dotRect.modelData.id === ""
                            anchors.centerIn: parent
                            text: "×"
                            font.pixelSize: 9
                            color: Tokens.subtext1
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                menu.tagSelected(dotRect.modelData.id);
                                menu.closeRequested();
                            }
                        }
                    }
                }
            }
        }

        // RIGHT-CLICK DRAG-AND-DROP MENU
        Repeater {
            model: {
                if (menu.mode !== "drop") return [];
                const out = [
                    { id: "drop_move",  label: "Move Here",         icon: "folder",   danger: false },
                    { id: "drop_copy",  label: "Copy Here",         icon: "clipboard",danger: false },
                    { id: "drop_alias", label: "Create Alias Here", icon: "pin",      danger: false }
                ];
                if (menu.dropTargetItem && (menu.dropTargetItem.isDesktop || menu.dropTargetItem.ext === "exe" || menu.dropTargetItem.launchKind === "lnk")) {
                    out.unshift({
                        id: "drop_open_with",
                        label: "Open With " + (menu.dropTargetItem.displayName || menu.dropTargetItem.name || "App"),
                        icon: "launcher",
                        danger: false
                    });
                }
                out.push({ id: "drop_cancel", label: "Cancel", icon: "close", danger: true });
                return out;
            }

            delegate: Rectangle {
                id: dRow
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 8
                color: dMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    MonoIcon {
                        name: dRow.modelData.icon
                        size: 13
                        color: dRow.modelData.danger ? Tokens.subtext0 : Tokens.accentBlue
                    }

                    Text {
                        Layout.fillWidth: true
                        text: dRow.modelData.label
                        font.family: Tokens.fontSans
                        font.pixelSize: 12
                        color: dRow.modelData.danger ? Tokens.subtext1 : Tokens.text
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    id: dMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        menu.actionTriggered(dRow.modelData.id, "");
                        menu.closeRequested();
                    }
                }
            }
        }
    }
}
