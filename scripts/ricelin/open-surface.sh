#!/bin/sh
SHELL_QML="/home/hell/projects/ai-native-shell/shell/shell.qml"
[ -n "${1:-}" ] || exit 1
case "$1" in
    eq|micFilter|hide)
        exec quickshell ipc -p "$SHELL_QML" call pill "$1"
        ;;
    page)
        exec quickshell ipc -p "$SHELL_QML" call pill page "${2:-}" "${3:-}"
        ;;
    *)
        exec quickshell ipc -p "$SHELL_QML" call pill "$1" "${2:-}"
        ;;
esac
