#!/usr/bin/env bash
# Runs the kde-look and kde-panel steps against a temporary home with stub Plasma commands, twice, and a dry run.
# Usage: setup/test/kde-check.sh <theme cache folder>
# The theme cache holds the three pinned theme checkouts (as fetch_path names them), so the test needs no network.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CACHE="$1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kde-check.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }

STUBS="$WORK/stubs"
mkdir -p "$STUBS"
CALLS="$WORK/calls"
stub() {
	printf '#!/bin/sh\necho "%s $*" >> "%s"\n%s\n' "$1" "$CALLS" "${2:-}" > "$STUBS/$1"
	chmod +x "$STUBS/$1"
}
# Stub calls that only read: the D-Bus probes and the sudo password check.
writes() { grep -vE '^(qdbus6 org[.]kde|sudo -)' "$CALLS" 2>/dev/null; }
stub sudo 'while [ "${1#-}" != "$1" ]; do shift; done; [ $# -gt 0 ] && exec "$@"; exit 0'
stub plasma-apply-lookandfeel 'kwriteconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage com.github.vinceliuice.Orchis-dark'
stub plasma-apply-colorscheme 'kwriteconfig6 --file kdeglobals --group General --key ColorScheme "$1"'
stub plasma-apply-desktoptheme 'kwriteconfig6 --file plasmarc --group Theme --key name "$1"'
stub plasma-apply-cursortheme 'kwriteconfig6 --file kcminputrc --group Mouse --key cursorTheme "$1"'
stub plasma-apply-wallpaperimage 'printf "[x]\nImage=%s\n" "$1" > "$XDG_CONFIG_HOME/plasma-org.kde.plasma.desktop-appletsrc"'
stub plasma-changeicons 'kwriteconfig6 --file kdeglobals --group Icons --key Theme "$1"'
stub kvantummanager 'mkdir -p "$XDG_CONFIG_HOME/Kvantum"; kwriteconfig6 --file Kvantum/kvantum.kvconfig --group General --key theme "$2"'
stub qdbus6 'exit 1'
stub plasmashell

run_setup() {
	env -i PATH="$STUBS:/usr/bin:/bin" HOME="$WORK/home" USER="$USER" TERM=dumb \
		XDG_CONFIG_HOME="$WORK/home/.config" XDG_DATA_HOME="$WORK/home/.local/share" XDG_CACHE_HOME="$WORK/home/.cache" \
		FORCE_PLASMA=1 WAYLAND_DISPLAY=kde-check PLASMA_CHANGEICONS="$STUBS/plasma-changeicons" \
		bash "$REPO_DIR/setup.sh" --only kde-look,kde-panel "$@" < /dev/null
}

mkdir -p "$WORK/home/.cache/dotfiles" "$WORK/home/Pictures/Wallpapers"
ln -s "$CACHE" "$WORK/home/.cache/dotfiles/themes"
touch "$WORK/home/Pictures/Wallpapers/fantasy_30.jpg"

run_setup --dry-run > "$WORK/dry.log" 2>&1
dry=$?
check "dry run has no failed step" '[[ $dry == 0 ]]'
check "dry run writes no setting" '[[ ! -e "$WORK/home/.config/kxkbrc" && ! -e "$WORK/home/.local/share/aurorae" && -z "$(writes)" ]] || { ls -R "$WORK/home" | head -20; cat "$CALLS"; false; }'

run_setup > "$WORK/run1.log" 2>&1
run1=$?
check "first run has no failed step" '[[ $run1 == 0 ]] || { tail -n 30 "$WORK/run1.log"; false; }'
C="$WORK/home/.config"; D="$WORK/home/.local/share"
read_kde() { XDG_CONFIG_HOME="$C" kreadconfig6 --file "$1" --group "$2" --key "$3"; }
check "window decoration installed" '[[ -f "$D/aurorae/themes/Orchis-dark_Nvidia/metadata.desktop" || -d "$D/aurorae/themes/Orchis-dark_Nvidia" ]]'
check "Kvantum theme installed" '[[ -f "$C/Kvantum/Orchis-dark/Orchis-dark.kvconfig" ]]'
check "icons installed" '[[ -f "$D/icons/Magna-Dark-Icons/index.theme" ]]'
check "splash installed" '[[ -f "$D/plasma/look-and-feel/Sweet-Mars/metadata.json" ]]'
check "Plasma style has its colours and icons" '[[ -f "$D/plasma/desktoptheme/Orchis-dark/colors" && -d "$D/plasma/desktoptheme/Orchis-dark/icons" ]]'
check "global theme, colours and cursor applied" '[[ "$(read_kde kdeglobals KDE LookAndFeelPackage)/$(read_kde kdeglobals General ColorScheme)/$(read_kde kcminputrc Mouse cursorTheme)" == com.github.vinceliuice.Orchis-dark/OrchisDark/Adwaita ]]'
check "Caps Lock is Escape" '[[ "$(read_kde kxkbrc Layout Options)" == caps:escape ]]'
check "key repeat 200/40" '[[ "$(read_kde kcminputrc Keyboard RepeatDelay)/$(read_kde kcminputrc Keyboard RepeatRate)" == 200/40 ]]'
check "CopyQ on Meta+V" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group services --group copyq.desktop --key _launch)" == Meta+V ]]'
check "CopyQ launcher toggles CopyQ" 'grep -qx "Exec=copyq toggle" "$D/applications/copyq.desktop"'
WALK_LINE='Walk Through Windows of Current Application=Alt+'"'"',Alt+`\tMeta+`,Walk Through Windows of Current Application'
check "walk-through shortcut matches the KDE file format" 'grep -qxF "$WALK_LINE" "$C/kglobalshortcutsrc"'
check "lock screen picture" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image)" == "$WORK/home/Pictures/Wallpapers/1309053.jpg" ]]'
check "Konsole profile linked" '[[ "$(readlink "$D/konsole/Sodre.profile")" == "$REPO_DIR/f/Sodre.profile" ]]'
check "Konsole colours point at this home" 'grep -qx "Wallpaper=$WORK/home/Pictures/Wallpapers/1318275.png" "$D/konsole/MonaLisa.colorscheme"'
check "Konsole default profile" '[[ "$(read_kde konsolerc "Desktop Entry" DefaultProfile)" == Sodre.profile ]]'
check "panel left for after login" 'grep -q "only kde-panel" "$WORK/run1.log"'

: > "$CALLS"
run_setup > "$WORK/run2.log" 2>&1
run2=$?
check "second run has no failed step" '[[ $run2 == 0 ]]'
check "second run changes nothing" '! grep -E "^  \+ " "$WORK/run2.log" && [[ -z "$(writes)" ]] || { grep -E "^  \+ " "$WORK/run2.log"; cat "$CALLS"; false; }'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
