#!/bin/sh
# integrate.sh [--remove]: puts Vetris (sidr-vetris) among the desktop's programs, so the launcher lists it with its icon:
# the icon (~/.local/share/icons/hicolor/scalable/apps/sidr-vetris.svg) and the entry (~/.local/share/applications/sidr-vetris.desktop, with the
# path of this copy in its Exec: the programs that start it do not have ~/.local/bin on their PATH). --remove takes both away.
set -e
here=$(cd "$(dirname "$0")" && pwd)
dest=$(cd "$here/.." && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
icon=$data/icons/hicolor/scalable/apps/sidr-vetris.svg
entry=$data/applications/sidr-vetris.desktop
# Run by install.sh on a terminal (SIDR_UI=1), its lines look like the installer's; otherwise the plain ones.
if [ "${SIDR_UI:-}" = 1 ]; then
    say() { printf '  \033[38;5;45m•\033[0m %s\n' "$*"; }
else
    say() { printf 'sidr · %s\n' "$*"; }
fi
have() { command -v "$1" > /dev/null 2>&1; }
refresh_caches() {
    have update-desktop-database && update-desktop-database "$data/applications" 2> /dev/null || true
    have gtk-update-icon-cache && [ -f "$data/icons/hicolor/index.theme" ] && gtk-update-icon-cache -q -t -f "$data/icons/hicolor" 2> /dev/null || true
}
if [ "${1:-}" = --remove ]; then
    rm -f "$entry" "$icon"
    refresh_caches
    say "Vetris is no longer among the desktop's programs"
    exit 0
fi
[ -z "${1:-}" ] || { echo "integrate.sh: I do not know $1" >&2; exit 1; }
mkdir -p "$(dirname "$icon")" "$(dirname "$entry")"
cp "$here/sidr-vetris.svg" "$icon"
# The path is quoted in the entry only when it has to be (as view/integrate.sh does, and why), then its `|`, `&` or `\` escaped for sed.
bin=$dest/bin/sidr-vetris
case $bin in *[!A-Za-z0-9/._+-]*) bin="\"$bin\"" ;; esac
bin_esc=$(printf '%s' "$bin" | sed 's/[\\&|]/\\&/g')
sed "s|@BIN@|$bin_esc|" "$here/sidr-vetris.desktop" > "$entry"
refresh_caches
say "Vetris has its icon and its entry ($entry)"
