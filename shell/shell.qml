import Quickshell
import "./modules/panel"

ShellRoot {
    id: root

    Variants {
        model: Quickshell.screens

        TopPanel {
            required property var modelData
            screen: modelData
        }
    }
}
