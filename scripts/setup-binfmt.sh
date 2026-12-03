#!/usr/bin/env bash
# Register/manage MZ (.exe) binfmt_misc handler -> /usr/local/bin/hybrid-run
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
HYBRID_SRC="$REPO_ROOT/bin/hybrid-run"
HYBRID_DST="/usr/local/bin/hybrid-run"
BINFMT_CONF="/etc/binfmt.d/sidr-exe.conf"
BINFMT_PROC="/proc/sys/fs/binfmt_misc/sidr-exe"
BINFMT_RULE=":sidr-exe:M::MZ::/usr/local/bin/hybrid-run:"

MODE="install"
DRY_RUN=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [--install | --status | --uninstall] [--dry-run]

Registers Windows PE (.exe) MZ magic bytes via systemd-binfmt / binfmt_misc:
  $BINFMT_RULE
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install)   MODE="install"; shift ;;
        --status)    MODE="status"; shift ;;
        --uninstall) MODE="uninstall"; shift ;;
        --dry-run)   DRY_RUN=true; shift ;;
        -h|--help)   usage; exit 0 ;;
        *)           echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

run_step() {
    if $DRY_RUN; then
        printf '[DRY-RUN] %s\n' "$*"
    else
        "$@"
    fi
}

if [[ "$MODE" == "status" ]]; then
    bin_ok=false
    conf_ok=false
    proc_ok=false
    [[ -x "$HYBRID_DST" ]] && bin_ok=true
    [[ -f "$BINFMT_CONF" ]] && grep -qF "$BINFMT_RULE" "$BINFMT_CONF" 2>/dev/null && conf_ok=true
    [[ -f "$BINFMT_PROC" ]] && grep -qi "enabled" "$BINFMT_PROC" 2>/dev/null && proc_ok=true
    printf '{"bin_linked":%s,"conf_present":%s,"kernel_registered":%s,"rule":"%s"}\n' \
        "$bin_ok" "$conf_ok" "$proc_ok" "$BINFMT_RULE"
    exit 0
fi

if [[ "$MODE" == "uninstall" ]]; then
    if [[ -f "$BINFMT_PROC" ]]; then
        if $DRY_RUN; then
            printf '[DRY-RUN] echo -1 | sudo tee %s\n' "$BINFMT_PROC"
        else
            echo -1 | sudo tee "$BINFMT_PROC" >/dev/null || true
        fi
    fi
    if [[ -f "$BINFMT_CONF" ]]; then
        run_step sudo rm -f "$BINFMT_CONF"
    fi
    if [[ -L "$HYBRID_DST" ]]; then
        run_step sudo rm -f "$HYBRID_DST"
    fi
    if command -v systemctl >/dev/null 2>&1; then
        run_step sudo systemctl restart systemd-binfmt || true
    fi
    echo "Uninstalled sidr-exe binfmt_misc handler."
    exit 0
fi

if [[ ! -f "$HYBRID_SRC" ]]; then
    echo "Error: missing $HYBRID_SRC" >&2
    exit 1
fi
chmod +x "$HYBRID_SRC" || true

run_step sudo mkdir -p /usr/local/bin /etc/binfmt.d
run_step sudo ln -sf "$HYBRID_SRC" "$HYBRID_DST"

if $DRY_RUN; then
    printf '[DRY-RUN] Write %s -> %s\n' "$BINFMT_CONF" "$BINFMT_RULE"
else
    printf '%s\n' "$BINFMT_RULE" | sudo tee "$BINFMT_CONF" >/dev/null
fi

if command -v systemctl >/dev/null 2>&1; then
    run_step sudo systemctl restart systemd-binfmt || true
fi

if ! $DRY_RUN && [[ ! -f "$BINFMT_PROC" ]] && [[ -w /proc/sys/fs/binfmt_misc/register || -e /proc/sys/fs/binfmt_misc/register ]]; then
    printf '%s\n' "$BINFMT_RULE" | sudo tee /proc/sys/fs/binfmt_misc/register >/dev/null || true
fi

echo "Configured sidr-exe binfmt_misc ($BINFMT_CONF -> $HYBRID_DST)."
