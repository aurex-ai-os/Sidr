#!/usr/bin/env bash
# sync-sddm-wallpaper.sh — Read or apply Static / Live Video / GIF wallpaper for Sidr SDDM theme.
set -euo pipefail

SDDM_THEME_DST="/usr/share/sddm/themes/sidr"
THEME_CONF="$SDDM_THEME_DST/theme.conf"

MODE=""
SRC_PATH=""
BLUR=""
DIM=""
THEME_SRC=""
STATUS_ONLY=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --status) STATUS_ONLY=true; shift ;;
        --mode) MODE="${2:-}"; shift 2 ;;
        --path) SRC_PATH="${2:-}"; shift 2 ;;
        --blur) BLUR="${2:-}"; shift 2 ;;
        --dim) DIM="${2:-}"; shift 2 ;;
        --theme-src) THEME_SRC="${2:-}"; shift 2 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

if $STATUS_ONLY; then
    python3 - "$THEME_CONF" "$SDDM_THEME_DST" <<'PYEOF'
import json, sys
from pathlib import Path

conf_path = Path(sys.argv[1])
theme_dir = Path(sys.argv[2])
vals = {
    "WallpaperMode": "static",
    "Background": "assets/wallpaper.jpg",
    "LiveBackground": "",
    "BackgroundBlur": "24",
    "BackgroundDim": "18",
}
if conf_path.is_file():
    for raw in conf_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("[") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k, v = k.strip(), v.strip()
        if k in vals:
            vals[k] = v

print(json.dumps({
    "ok": True,
    "themeInstalled": theme_dir.is_dir(),
    "mode": vals["WallpaperMode"].lower() if vals["WallpaperMode"].lower() in ("static", "live") else "static",
    "background": vals["Background"],
    "liveBackground": vals["LiveBackground"],
    "blur": int(float(vals["BackgroundBlur"])) if vals["BackgroundBlur"].replace(".", "", 1).isdigit() else 24,
    "dim": int(float(vals["BackgroundDim"])) if vals["BackgroundDim"].replace(".", "", 1).isdigit() else 18,
}))
PYEOF
    exit 0
fi

if [[ "$EUID" -ne 0 ]]; then
    echo "Root privileges required (run via pkexec)" >&2
    exit 1
fi

if [[ ! -d "$SDDM_THEME_DST" ]]; then
    echo "SDDM theme directory not found: $SDDM_THEME_DST" >&2
    exit 1
fi

if [[ "$MODE" != "static" && "$MODE" != "live" ]]; then
    echo "Invalid --mode (expected static or live): $MODE" >&2
    exit 1
fi

if [[ -z "$SRC_PATH" || ! -f "$SRC_PATH" ]]; then
    echo "Wallpaper file not found: $SRC_PATH" >&2
    exit 1
fi

mkdir -p "$SDDM_THEME_DST/assets"

if [[ -f "$THEME_CONF" && ! -f "$THEME_CONF.sidr-backup" ]]; then
    cp -a "$THEME_CONF" "$THEME_CONF.sidr-backup"
fi

if [[ -n "$THEME_SRC" && -f "$THEME_SRC/Main.qml" ]]; then
    install -m 0644 "$THEME_SRC/Main.qml" "$SDDM_THEME_DST/Main.qml"
fi

ext="${SRC_PATH##*.}"
ext="${ext,,}"
[[ -z "$ext" ]] && ext="bin"

BG_REL=""
LIVE_REL=""

if [[ "$MODE" == "static" ]]; then
    rm -f "$SDDM_THEME_DST"/assets/sddm-wallpaper.* 2>/dev/null || true
    dst_file="$SDDM_THEME_DST/assets/sddm-wallpaper.$ext"
    install -m 0644 "$SRC_PATH" "$dst_file"
    BG_REL="assets/sddm-wallpaper.$ext"
else
    rm -f "$SDDM_THEME_DST"/assets/sddm-live-wallpaper.* 2>/dev/null || true
    dst_live="$SDDM_THEME_DST/assets/sddm-live-wallpaper.$ext"
    install -m 0644 "$SRC_PATH" "$dst_live"
    LIVE_REL="assets/sddm-live-wallpaper.$ext"

    # Generate instant poster frame for live videos if ffmpeg is available
    if [[ "$ext" != "gif" && "$ext" != "apng" && "$ext" != "webp" ]] && command -v ffmpeg >/dev/null 2>&1; then
        poster_tmp="$(mktemp /tmp/sidr-sddm-poster.XXXXXX.jpg)"
        if ffmpeg -nostdin -loglevel error -y -ss 00:00:01 -i "$SRC_PATH" -vframes 1 -q:v 3 "$poster_tmp" 2>/dev/null \
           || ffmpeg -nostdin -loglevel error -y -ss 00:00:00 -i "$SRC_PATH" -vframes 1 -q:v 3 "$poster_tmp" 2>/dev/null; then
            install -m 0644 "$poster_tmp" "$SDDM_THEME_DST/assets/sddm-poster.jpg"
            BG_REL="assets/sddm-poster.jpg"
        fi
        rm -f "$poster_tmp"
    fi
fi

python3 - "$THEME_CONF" "$MODE" "$BG_REL" "$LIVE_REL" "$BLUR" "$DIM" <<'PYEOF'
import sys
from pathlib import Path

conf_path = Path(sys.argv[1])
mode, bg_rel, live_rel, blur, dim = sys.argv[2:7]

lines = conf_path.read_text(encoding="utf-8", errors="ignore").splitlines() if conf_path.is_file() else ["[General]"]
updates = {"WallpaperMode": mode}
if bg_rel:
    updates["Background"] = bg_rel
if mode == "live":
    updates["LiveBackground"] = live_rel
else:
    updates["LiveBackground"] = ""
if blur != "":
    updates["BackgroundBlur"] = str(max(0, min(100, int(float(blur)))))
if dim != "":
    updates["BackgroundDim"] = str(max(0, min(100, int(float(dim)))))

seen = set()
out = []
for line in lines:
    stripped = line.strip()
    if stripped and not stripped.startswith("#") and not stripped.startswith("[") and "=" in line:
        k = line.split("=", 1)[0].strip()
        if k in updates:
            out.append(f"{k}={updates[k]}")
            seen.add(k)
            continue
    out.append(line)

for k, v in updates.items():
    if k not in seen:
        out.append(f"{k}={v}")

tmp = conf_path.with_name(conf_path.name + ".tmp")
tmp.write_text("\n".join(out).rstrip() + "\n", encoding="utf-8")
tmp.replace(conf_path)
PYEOF

echo "Synced SDDM wallpaper ($MODE)"
