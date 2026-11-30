#!/usr/bin/env bash
# Reproducible local performance benchmark suite for Sidr (ai-native-shell)
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

time_cmd_ms() {
    local runs="$1"
    shift
    local total_ns=0
    local min_ms=999999
    local max_ms=0
    local i t0 t1 dt_ns dt_ms
    for ((i = 1; i <= runs; i++)); do
        t0=$(date +%s%N)
        "$@" >/dev/null 2>&1 || true
        t1=$(date +%s%N)
        dt_ns=$((t1 - t0))
        dt_ms=$((dt_ns / 1000000))
        total_ns=$((total_ns + dt_ns))
        if ((dt_ms < min_ms)); then min_ms=$dt_ms; fi
        if ((dt_ms > max_ms)); then max_ms=$dt_ms; fi
    done
    local avg_ms=$((total_ns / runs / 1000000))
    printf 'avg=%dms min=%dms max=%dms (runs=%d)' "$avg_ms" "$min_ms" "$max_ms" "$runs"
}

echo "=== Sidr Benchmark Environment ==="
echo "Date:      $(date -Iseconds)"
echo "Host:      $(uname -srmo)"
echo "CPU:       $(lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
echo "Memory:    $(free -h | awk '/Mem:/ {print $2}')"
echo "GPU:       $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null | head -n1 || echo 'n/a')"
echo "Hyprland:  $(hyprctl version -j 2>/dev/null | jq -r '.tag // "unknown"' || Hyprland --version | head -n1)"
echo "Quickshell:$(quickshell --version 2>/dev/null | head -n1)"
echo "Commit:    $(git rev-parse --short HEAD)"
echo ""

echo "=== Process Memory & Idle Overhead ==="
qs_pid=$(pgrep -xo quickshell | head -n1 || true)
if [[ -n "$qs_pid" ]]; then
    ps -p "$qs_pid" -o pid=,pcpu=,rss=,vsz=,comm= | awk '{printf "Quickshell Shell (PID %s): %.1f MiB RSS | %s%% CPU\n", $1, $3/1024, $2}'
else
    echo "Quickshell Shell: not running"
fi

py_idle=$(pgrep -af "sidr_ai" | wc -l || true)
echo "Idle sidr_ai Python processes: $py_idle (0 MiB idle Python RAM by design)"

omni_rss_kib=$(pgrep -f "/.local/share/sidr/omniroute|^omniroute " | xargs -r ps -o rss= -p 2>/dev/null | awk '{s+=$1} END {print s+0}')
omni_cnt=$(pgrep -f "/.local/share/sidr/omniroute|^omniroute " | wc -l || true)
if [[ "${omni_cnt:-0}" -gt 0 ]]; then
    awk -v k="$omni_rss_kib" -v c="$omni_cnt" 'BEGIN {printf "Optional OmniRoute daemon (%d proc): %.1f MiB RSS\n", c, k/1024}'
fi
echo ""

echo "=== Latency Benchmarks ==="
printf 'sidr --help cold CLI:             %s\n' "$(time_cmd_ms 5 ./scripts/sidr --help)"
printf 'sidr offline diagnostics turn:    %s\n' "$(time_cmd_ms 5 ./scripts/sidr ask --prompt 'system status diagnostics' --provider offline)"
printf 'Scout backend --files ($HOME):    %s\n' "$(time_cmd_ms 3 python3 integrations/hyprland/scripts/spotlight-search.py --files --query sidr --limit 10)"
printf 'Scout backend --fx cache:         %s\n' "$(time_cmd_ms 5 python3 integrations/hyprland/scripts/spotlight-search.py --fx)"
printf 'install.sh --dry-run:             %s\n' "$(time_cmd_ms 3 ./install.sh --dry-run)"
if [[ -n "$qs_pid" ]]; then
    printf 'IPC open+close Scout launcher:    %s\n' "$(time_cmd_ms 3 sh -c 'quickshell ipc -p shell/shell.qml call shell openLauncher && quickshell ipc -p shell/shell.qml call shell closeLauncher')"
    printf 'IPC open+close Mission Control:   %s\n' "$(time_cmd_ms 3 sh -c 'quickshell ipc -p shell/shell.qml call shell openOverview && quickshell ipc -p shell/shell.qml call shell closeOverview')"
fi
