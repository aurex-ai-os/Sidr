pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"
import "../../components"

StyledRect {
    id: root

    property var activeItem: null
    property var previewData: null
    property bool loading: false

    signal openRequested(var item)
    signal revealRequested(string filePath)
    signal copyRequested(var item)
    signal removeWebAppRequested(var item)
    signal closeRequested()

    readonly property string itemKind: activeItem ? (activeItem.kind || "") : ""
    readonly property string fileKind: previewData && previewData.ok ? (previewData.kind || "binary") : ""
    readonly property bool isExeFile: itemKind === "file" && (fileKind === "exe" || (activeItem && String(activeItem.ext || "").toLowerCase() === "exe"))
    readonly property var peInfo: (previewData && previewData.peInfo) ? previewData.peInfo : null
    readonly property var codeLines: {
        if (!previewData || !previewData.previewText)
            return [];
        return String(previewData.previewText).split("\n").slice(0, 120);
    }

    function rgbaTint(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }

    function accentForExt(ext) {
        const e = (ext || "").toLowerCase();
        if (["py", "qml", "js", "ts", "rs", "go", "c", "cpp", "h", "lua", "sh", "bash"].indexOf(e) !== -1)
            return Tokens.accentBlue;
        if (["json", "yaml", "yml", "toml", "xml", "html", "css"].indexOf(e) !== -1)
            return Tokens.teal;
        if (["md", "txt", "log", "csv", "rst"].indexOf(e) !== -1)
            return Tokens.accentMauve;
        if (e === "pdf")
            return Tokens.peach;
        return Tokens.accentLavender;
    }

    function lineTint(line) {
        const s = (line || "").trim();
        if (s.startsWith("#") || s.startsWith("//") || s.startsWith("--") || s.startsWith("/*") || s.startsWith("*"))
            return Tokens.subtext0;
        if (/^(import|from|def|class|function|const|let|var|property|readonly|signal|return|if|else|for|while|export|local|async|await)\b/.test(s))
            return Tokens.accentBlue;
        if (/^[A-Za-z0-9_.-]+\s*[:=]/.test(s))
            return Tokens.teal;
        return Tokens.text;
    }

    variant: "internal"
    radius: Tokens.radiusLg
    border.color: Tokens.borderSubtle

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceSm

        // Top Quick Look Header
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            Rectangle {
                id: qlHeaderIconBox
                readonly property bool isSidrBrandIcon: {
                    if (root.activeItem && root.activeItem.iconName === "sidr") return true;
                    const src = root.activeItem && root.activeItem.iconSource ? String(root.activeItem.iconSource) : "";
                    return src === "sidr" || src === "sidr-settings" || src === "sidr-store";
                }
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                radius: 8
                color: qlHeaderIconBox.isSidrBrandIcon ? "transparent" : root.rgbaTint(Tokens.accentMauve, 0.16)
                border.color: root.rgbaTint(Tokens.accentMauve, 0.35)
                border.width: qlHeaderIconBox.isSidrBrandIcon ? 0 : 1

                MonoIcon {
                    anchors.centerIn: parent
                    size: qlHeaderIconBox.isSidrBrandIcon ? 26 : 14
                    color: Tokens.accentMauve
                    name: {
                        if (qlHeaderIconBox.isSidrBrandIcon) return "sidr";
                        if (root.itemKind === "file") {
                            if (root.fileKind === "dir") return "folder";
                            if (root.fileKind === "image") return "image";
                            if (root.fileKind === "exe") return "window";
                            return "search";
                        }
                        if (root.itemKind === "clipboard") return "clipboard";
                        if (root.itemKind === "app") return "sidr";
                        if (root.itemKind === "setting") return "settings";
                        if (root.itemKind === "action") return "sparkles";
                        return "info";
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: root.previewData && root.previewData.name
                          ? root.previewData.name
                          : (root.activeItem ? (root.activeItem.title || "Quick Look") : "Quick Look")
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    font.weight: Font.DemiBold
                    color: Tokens.text
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: {
                        if (root.itemKind === "file" && root.previewData && root.previewData.path)
                            return root.previewData.path;
                        if (root.activeItem && root.activeItem.subtitle)
                            return root.activeItem.subtitle;
                        return "Space to close preview";
                    }
                    font.family: Tokens.fontMono
                    font.pixelSize: Tokens.fontSizeXs - 1
                    color: Tokens.subtext0
                    elide: Text.ElideMiddle
                }
            }

            StyledRect {
                implicitWidth: 26
                implicitHeight: 26
                radius: 8
                variant: "pill"
                hovered: qlCloseMouse.containsMouse

                MonoIcon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 12
                    color: Tokens.subtext1
                }

                MouseArea {
                    id: qlCloseMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }
        }

        // Metadata Pill Strip (when available)
        Flow {
            Layout.fillWidth: true
            spacing: 6
            visible: root.itemKind === "file" && root.previewData && root.previewData.ok

            Repeater {
                model: {
                    if (!root.previewData || !root.previewData.ok)
                        return [];
                    const pills = [];
                    if (root.previewData.ext)
                        pills.push({ label: root.previewData.ext.toUpperCase(), accent: root.accentForExt(root.previewData.ext) });
                    else if (root.fileKind === "dir")
                        pills.push({ label: "FOLDER", accent: Tokens.accentBlue });
                    if (root.previewData.sizeStr)
                        pills.push({ label: root.previewData.sizeStr, accent: Tokens.subtext1 });
                    if (root.previewData.dimensions)
                        pills.push({ label: root.previewData.dimensions, accent: Tokens.teal });
                    if (root.previewData.pageCount && root.previewData.pageCount > 0)
                        pills.push({ label: root.previewData.pageCount + (root.previewData.pageCount === 1 ? " page" : " pages"), accent: Tokens.peach });
                    if (root.previewData.lineCount && root.previewData.lineCount > 0)
                        pills.push({ label: root.previewData.lineCount + " lines", accent: Tokens.accentMauve });
                    if (root.peInfo && root.peInfo.valid) {
                        if (root.peInfo.arch)
                            pills.push({ label: root.peInfo.arch, accent: Tokens.accentBlue });
                        if (root.peInfo.peFormat)
                            pills.push({ label: root.peInfo.peFormat, accent: Tokens.teal });
                        if (root.peInfo.subsystem)
                            pills.push({ label: root.peInfo.subsystem, accent: Tokens.accentMauve });
                    }
                    if (root.previewData.perms)
                        pills.push({ label: "mode " + root.previewData.perms, accent: Tokens.subtext0 });
                    if (root.previewData.mtimeStr)
                        pills.push({ label: root.previewData.mtimeStr, accent: Tokens.subtext0 });
                    return pills;
                }

                delegate: Rectangle {
                    id: metaPill
                    required property var modelData
                    implicitWidth: metaText.implicitWidth + 12
                    implicitHeight: 20
                    radius: 6
                    color: root.rgbaTint(metaPill.modelData.accent, 0.14)
                    border.color: root.rgbaTint(metaPill.modelData.accent, 0.28)
                    border.width: 1

                    Text {
                        id: metaText
                        anchors.centerIn: parent
                        text: metaPill.modelData.label
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        color: metaPill.modelData.accent
                    }
                }
            }
        }

        // Main Preview Viewport
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Tokens.radiusMd
            color: Tokens.base
            border.color: Tokens.borderSubtle
            border.width: 1
            clip: true

            // Loading indicator
            ColumnLayout {
                anchors.centerIn: parent
                spacing: 8
                visible: root.loading

                MonoIcon {
                    Layout.alignment: Qt.AlignHCenter
                    name: "refresh"
                    size: 20
                    color: Tokens.accentMauve
                }

                Text {
                    text: "Generating preview…"
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeXs
                    color: Tokens.subtext0
                }
            }

            // 1) Image & PDF Page-1 Preview
            Item {
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                visible: !root.loading && (
                    (root.itemKind === "file" && (root.fileKind === "image" || root.fileKind === "pdf") && ((root.previewData && root.previewData.thumbPath) || root.fileKind === "image"))
                    || (root.itemKind === "clipboard" && root.activeItem && root.activeItem.thumbPath && root.activeItem.thumbPath !== "")
                )

                Image {
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                    source: {
                        if (root.itemKind === "clipboard" && root.activeItem && root.activeItem.thumbPath)
                            return "file://" + root.activeItem.thumbPath;
                        if (root.previewData && root.previewData.thumbPath)
                            return "file://" + root.previewData.thumbPath;
                        if (root.previewData && root.previewData.path && root.fileKind === "image")
                            return "file://" + root.previewData.path;
                        return "";
                    }
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    visible: root.fileKind === "pdf"
                    implicitWidth: pdfLabel.implicitWidth + 14
                    implicitHeight: 22
                    radius: 7
                    color: root.rgbaTint(Tokens.crust, 0.85)
                    border.color: Tokens.borderActive
                    border.width: 1

                    Text {
                        id: pdfLabel
                        anchors.centerIn: parent
                        text: root.previewData && root.previewData.pageCount
                              ? ("Page 1 of " + root.previewData.pageCount)
                              : "PDF Page 1"
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.peach
                    }
                }
            }

            // 2) Syntax-Tinted Text / Code Preview
            ListView {
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                clip: true
                spacing: 2
                visible: !root.loading && root.itemKind === "file" && root.fileKind === "text"
                model: root.codeLines

                delegate: RowLayout {
                    id: codeLineRow
                    required property string modelData
                    required property int index
                    width: ListView.view.width
                    spacing: 8

                    Text {
                        Layout.preferredWidth: 26
                        horizontalAlignment: Text.AlignRight
                        text: String(codeLineRow.index + 1)
                        font.family: Tokens.fontMono
                        font.pixelSize: 10
                        color: Tokens.overlay0
                    }

                    Text {
                        Layout.fillWidth: true
                        text: codeLineRow.modelData
                        font.family: Tokens.fontMono
                        font.pixelSize: 11
                        color: root.lineTint(codeLineRow.modelData)
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }

            // 3) Directory Entries Preview
            ListView {
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                clip: true
                spacing: 4
                visible: !root.loading && root.itemKind === "file" && root.fileKind === "dir"
                model: (root.previewData && root.previewData.dirEntries) ? root.previewData.dirEntries : []

                delegate: Rectangle {
                    id: dirRow
                    required property var modelData
                    width: ListView.view.width
                    height: 26
                    radius: 7
                    color: root.rgbaTint(Tokens.surface0, 0.4)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        MonoIcon {
                            name: dirRow.modelData.isDir ? "folder" : "search"
                            size: 13
                            color: dirRow.modelData.isDir ? Tokens.accentBlue : Tokens.subtext1
                        }

                        Text {
                            Layout.fillWidth: true
                            text: dirRow.modelData.name || ""
                            font.family: Tokens.fontSans
                            font.pixelSize: Tokens.fontSizeXs
                            color: Tokens.text
                            elide: Text.ElideRight
                        }

                        Text {
                            text: dirRow.modelData.isDir ? "Folder" : "File"
                            font.family: Tokens.fontMono
                            font.pixelSize: 10
                            color: Tokens.subtext0
                        }
                    }
                }
            }

            // 4) Clipboard Full Text Preview
            Flickable {
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                clip: true
                contentWidth: width
                contentHeight: clipTextPreview.implicitHeight
                visible: !root.loading && root.itemKind === "clipboard" && !(root.activeItem && root.activeItem.thumbPath && root.activeItem.thumbPath !== "")

                Text {
                    id: clipTextPreview
                    width: parent.width
                    text: root.activeItem ? (root.activeItem.text || root.activeItem.title || "") : ""
                    font.family: Tokens.fontMono
                    font.pixelSize: 11
                    color: Tokens.text
                    wrapMode: Text.WrapAnywhere
                }
            }

            // 5) Dictionary / Calc / Unit / Action / App / Binary Summary Card
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceMd
                spacing: Tokens.spaceSm
                visible: !root.loading && !(
                    (root.itemKind === "file" && (root.fileKind === "image" || root.fileKind === "pdf" || root.fileKind === "text" || root.fileKind === "dir"))
                    || root.itemKind === "clipboard"
                )

                Text {
                    Layout.fillWidth: true
                    visible: root.itemKind === "calc" || root.itemKind === "unit" || root.itemKind === "currency"
                    text: root.activeItem ? (root.activeItem.title || "") : ""
                    font.family: Tokens.fontMono
                    font.pixelSize: 28
                    font.weight: Font.Bold
                    color: Tokens.accentMauve
                    wrapMode: Text.Wrap
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.itemKind === "dict" && root.activeItem && root.activeItem.definitions && root.activeItem.definitions.length > 0
                    text: {
                        if (!root.activeItem || !root.activeItem.definitions)
                            return "";
                        return root.activeItem.definitions.map(function(d, idx) {
                            return (idx + 1) + ". " + d;
                        }).join("\n\n");
                    }
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    color: Tokens.text
                    wrapMode: Text.WordWrap
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.itemKind !== "calc" && root.itemKind !== "unit" && root.itemKind !== "currency" && root.itemKind !== "dict"
                    text: {
                        if (root.itemKind === "file" && root.previewData && !root.previewData.ok)
                            return root.previewData.error || "Unable to preview this file.";
                        if (root.itemKind === "file" && root.fileKind === "exe") {
                            if (root.peInfo && root.peInfo.valid) {
                                return "Windows Portable Executable (" + (root.peInfo.isDll ? "DLL" : "Application") + ")\n"
                                    + "Architecture: " + (root.peInfo.arch || "Unknown") + " (" + (root.peInfo.peFormat || "PE") + ")\n"
                                    + "Subsystem: " + (root.peInfo.subsystem || "Unknown") + "\n"
                                    + "Sections: " + (root.peInfo.sections || 0) + "  ·  Entry RVA: " + (root.peInfo.entryRva || "0x0") + "\n"
                                    + "Runner: hybrid-run (CoW Wine prefix · Z:\\ isolated · 0 MB idle RAM)";
                            }
                            return "Windows .exe executable (" + (root.peInfo && root.peInfo.error ? root.peInfo.error : "PE header") + "). Press Enter to run with hybrid-run.";
                        }
                        if (root.itemKind === "file" && root.fileKind === "binary")
                            return "Binary or non-text file. Press Enter to open with your default application or Ctrl+R to reveal in your file manager.";
                        if (root.activeItem && root.activeItem.detail)
                            return root.activeItem.detail;
                        if (root.activeItem && root.activeItem.subtitle)
                            return root.activeItem.subtitle;
                        return "Select any result and press Enter to run or open.";
                    }
                    font.family: Tokens.fontSans
                    font.pixelSize: Tokens.fontSizeSm
                    color: Tokens.subtext1
                    wrapMode: Text.WordWrap
                }

                Item { Layout.fillHeight: true }
            }
        }

        // Bottom Action Bar
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            StyledRect {
                visible: root.itemKind === "file" && root.activeItem && root.activeItem.path
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                variant: "pill"
                hovered: revealMouse.containsMouse

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 5

                    MonoIcon {
                        name: "folder"
                        size: 12
                        color: Tokens.accentBlue
                    }

                    Text {
                        text: "Reveal ^R"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.text
                    }
                }

                MouseArea {
                    id: revealMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.activeItem && root.activeItem.path)
                            root.revealRequested(root.activeItem.path);
                    }
                }
            }

            StyledRect {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                variant: "pill"
                hovered: copyMouse.containsMouse

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 5

                    MonoIcon {
                        name: "clipboard"
                        size: 12
                        color: Tokens.teal
                    }

                    Text {
                        text: "Copy ^C"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.text
                    }
                }

                MouseArea {
                    id: copyMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.activeItem)
                            root.copyRequested(root.activeItem);
                    }
                }
            }

            StyledRect {
                visible: !!(root.activeItem && root.activeItem.isWebApp && root.activeItem.webAppSlug)
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                variant: "pill"
                hovered: removeWebAppMouse.containsMouse

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 5

                    MonoIcon {
                        name: "close"
                        size: 12
                        color: Tokens.red
                    }

                    Text {
                        text: "Remove Web App"
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.Medium
                        color: Tokens.red
                    }
                }

                MouseArea {
                    id: removeWebAppMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.activeItem)
                            root.removeWebAppRequested(root.activeItem);
                    }
                }
            }

            StyledRect {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                variant: "focus"
                hovered: openMouse.containsMouse

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        text: root.isExeFile
                              ? "Run with hybrid-run ↵"
                              : (root.itemKind === "clipboard" ? "Paste / Copy ↵" : "Open ↵")
                        font.family: Tokens.fontSans
                        font.pixelSize: Tokens.fontSizeXs
                        font.weight: Font.DemiBold
                        color: Tokens.accentText
                    }
                }

                MouseArea {
                    id: openMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.activeItem)
                            root.openRequested(root.activeItem);
                    }
                }
            }
        }
    }
}
