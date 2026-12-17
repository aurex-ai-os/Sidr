#!/bin/sh
mon=$(hyprctl activeworkspace -j | jq -r '.monitor')
exec quickshell ipc -p /home/hell/projects/ai-native-shell/shell/shell.qml call pill quickRecord "$mon"
