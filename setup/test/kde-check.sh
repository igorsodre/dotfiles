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
# Stub calls that only read: localectl, the D-Bus probes and the sudo password check.
writes() { grep -vE '^(localectl|qdbus6 org[.]kde|sudo -|dbus-send .*(NameHasOwner|KGlobalAccel[.]shortcut |getComponent))' "$CALLS" 2>/dev/null; }
stub localectl 'echo "   X11 Layout: br"'
stub albert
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
stub kbuildsycoca6
stub copyq
# Plasma's shortcut service is running, so shortcuts also go to it over D-Bus; it keeps the keys it is given.
mkdir -p "$WORK/shortcuts"
cat > "$STUBS/dbus-send" <<SH
#!/bin/sh
echo "dbus-send \$*" >> "$CALLS"
for a; do case "\$a" in array:string:*) id=\$(printf %s "\$a" | tr -c 'A-Za-z0-9' _) ;; array:int32:*) codes="\${a#array:int32:}" ;; esac; done
case "\$*" in
	*NameHasOwner*) echo "   boolean true" ;;
	*getComponent*copyq.desktop*) [ -e "$WORK/shortcuts/copyq-registered" ] || exit 1 ;;
	# dbus-send drops empty array elements, and doRegister ignores an id with fewer than four.
	*doRegister*copyq.desktop*) [ "\$(printf %s "\$*" | sed 's/.*array:string://; s/ .*//' | tr , '\n' | grep -c .)" = 4 ] && : > "$WORK/shortcuts/copyq-registered" ;;
	*setForeignShortcut*|*KGlobalAccel.setShortcut*) printf '%s\n' "\$codes" > "$WORK/shortcuts/\$id" ;;
	*KGlobalAccel.shortcut*) tr , '\n' < "$WORK/shortcuts/\$id" | sed 's/^/      int32 /' ;;
esac
SH
chmod +x "$STUBS/dbus-send"

run_setup() {
	env -i PATH="$STUBS:/usr/bin:/bin" HOME="$WORK/home" USER="$USER" TERM=dumb \
		XDG_CONFIG_HOME="$WORK/home/.config" XDG_DATA_HOME="$WORK/home/.local/share" XDG_CACHE_HOME="$WORK/home/.cache" \
		FORCE_PLASMA=1 WAYLAND_DISPLAY=kde-check DESKTOP_DIRS="${DESKTOP_DIRS:-$WORK/apps}" PLASMA_CHANGEICONS="$STUBS/plasma-changeicons" \
		bash "$REPO_DIR/setup.sh" --only kde-look,kde-panel "$@" < /dev/null
}

mkdir -p "$WORK/home/.cache/dotfiles" "$WORK/home/Pictures/Wallpapers" "$WORK/apps"
touch "$WORK/apps/firefox.desktop"
ln -s "$CACHE" "$WORK/home/.cache/dotfiles/themes"
touch "$WORK/home/Pictures/Wallpapers/fantasy_30.jpg"

mkdir -p "$WORK/home/.config"
printf '[kwin]\nTest Action=Ctrl+Space,none,Test Action\n' > "$WORK/home/.config/kglobalshortcutsrc"
run_setup --dry-run > "$WORK/dry.log" 2>&1
dry=$?
check "dry run has no failed step" '[[ $dry == 0 ]]'
check "dry run asks for no re-login" '! grep -q "Log out and back in" "$WORK/dry.log"'
check "dry run writes no setting" '[[ ! -e "$WORK/home/.config/kxkbrc" && ! -e "$WORK/home/.local/share/aurorae" && -z "$(writes)" ]] || { ls -R "$WORK/home" | head -20; cat "$CALLS"; false; }'

run_setup > "$WORK/run1.log" 2>&1
run1=$?
cp "$CALLS" "$WORK/calls1"
check "first run has no failed step" '[[ $run1 == 0 ]] || { tail -n 30 "$WORK/run1.log"; false; }'
C="$WORK/home/.config"; D="$WORK/home/.local/share"
read_kde() { XDG_CONFIG_HOME="$C" kreadconfig6 --file "$1" --group "$2" --key "$3"; }
check "first run registers CopyQ's new component and sets its key as present" 'grep -n "doRegister array:string:copyq.desktop,_launch,[^,]\\+,[^,]\\+\$" "$WORK/calls1" | head -1 | cut -d: -f1 | { read -r n; [[ -n $n && $n -lt $(grep -n "KGlobalAccel.setShortcut array:string:copyq.desktop,_launch.* uint32:6" "$WORK/calls1" | cut -d: -f1) ]]; }'
check "a loaded component is not registered again" '! grep -q "doRegister array:string:org.kde.spectacle" "$WORK/calls1" || { grep doRegister "$WORK/calls1"; false; }'
check "first run finds every shortcut kept by the service" '! grep -q "did not keep" "$WORK/run1.log" || { grep "did not keep" "$WORK/run1.log"; false; }'
check "window decoration installed" '[[ -f "$D/aurorae/themes/Orchis-dark_Nvidia/metadata.desktop" ]]'
check "Kvantum theme installed" '[[ -f "$C/Kvantum/Orchis-dark/Orchis-dark.kvconfig" ]]'
check "icons installed" '[[ -f "$D/icons/Magna-Dark-Icons/index.theme" ]]'
check "splash installed" '[[ -f "$D/plasma/look-and-feel/Sweet-Mars/metadata.json" ]]'
check "Plasma style has its colours and icons" '[[ -f "$D/plasma/desktoptheme/Orchis-dark/colors" && -d "$D/plasma/desktoptheme/Orchis-dark/icons" ]]'
check "global theme, colours and cursor applied" '[[ "$(read_kde kdeglobals KDE LookAndFeelPackage)/$(read_kde kdeglobals General ColorScheme)/$(read_kde kcminputrc Mouse cursorTheme)" == com.github.vinceliuice.Orchis-dark/OrchisDark/Adwaita ]]'
check "Caps Lock is Escape" '[[ "$(read_kde kxkbrc Layout Options)" == caps:escape ]]'
check "br layout with no variant" '[[ "$(read_kde kxkbrc Layout LayoutList)" == br && -z "$(read_kde kxkbrc Layout VariantList)" ]]'
default_app() { XDG_CONFIG_HOME="$C" kreadconfig6 --file mimeapps.list --group "Default Applications" --key "$1"; }
check "text opens in VS Code, PDF in Okular" '[[ "$(default_app text/plain) $(default_app application/pdf)" == "code.desktop; okularApplication_pdf.desktop;" ]]'
check "HTML, links and FLAC open in Firefox" '[[ "$(default_app text/html) $(default_app x-scheme-handler/https) $(default_app audio/flac)" == "firefox.desktop; firefox.desktop; firefox.desktop;" ]]'
check "images open in nomacs, video and audio in Haruna" '[[ "$(default_app image/png) $(default_app video/mp4) $(default_app audio/mpeg)" == "org.nomacs.ImageLounge.desktop; org.kde.haruna.desktop; org.kde.haruna.desktop;" ]]'
check "task switcher thumbnail grid" '[[ "$(read_kde kwinrc TabBox LayoutName)" == thumbnail_grid ]]'
check "overview on the top-left corner" '[[ "$(read_kde kwinrc Effect-overview BorderActivate)" == 9 ]]'
check "window decoration selected" '[[ "$(read_kde kwinrc org.kde.kdecoration2 theme)" == __aurorae__svg__Orchis-dark_Nvidia ]]'
check "Kvantum widget style" '[[ "$(read_kde kdeglobals KDE widgetStyle)" == kvantum-dark ]]'
check "Sweet-Mars splash" '[[ "$(read_kde ksplashrc KSplash Theme)" == Sweet-Mars ]]'
check "the password is needed from 30 seconds after the lock" '[[ "$(read_kde kscreenlockerrc Daemon LockGrace)" == 30 ]]'
check "the screen locks after 300 minutes idle" '[[ "$(read_kde kscreenlockerrc Daemon Timeout)" == 300 ]]'
power() { XDG_CONFIG_HOME="$C" kreadconfig6 --file powerdevilrc --group "$1" --group "$2" --key "$3"; }
check "on mains power: dim at 10 min, screen off at 30 min, sleep at 7 h" '[[ "$(power AC Display DimDisplayIdleTimeoutSec) $(power AC Display TurnOffDisplayIdleTimeoutSec) $(power AC SuspendAndShutdown AutoSuspendIdleTimeoutSec)" == "600 1800 25200" ]]'
check "on battery: dim at 9 min, screen off at 10 min, sleep at 30 min" '[[ "$(power Battery Display DimDisplayIdleTimeoutSec) $(power Battery Display TurnOffDisplayIdleTimeoutSec) $(power Battery SuspendAndShutdown AutoSuspendIdleTimeoutSec)" == "540 600 1800" ]]'
check "Spectacle region capture on Print" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group services --group org.kde.spectacle.desktop --key RectangularRegionScreenShot)" == Print ]]'
check "KRunner on Alt+F2, also in the running shortcut service" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group services --group org.kde.krunner.desktop --key _launch)" == Alt+F2 ]] && grep -qF "setForeignShortcut array:string:org.kde.krunner.desktop,_launch,dotfiles,_launch array:int32:150994993" "$CALLS"'
check "Klipper gives up Meta+V in the running shortcut service" 'grep -qF "array:string:plasmashell,show-on-mouse-pos,dotfiles,show-on-mouse-pos array:int32:" "$CALLS"'
check "key repeat 200/40" '[[ "$(read_kde kcminputrc Keyboard RepeatDelay)/$(read_kde kcminputrc Keyboard RepeatRate)" == 200/40 ]]'
check "Albert on Ctrl+Space, taken from the action that had it" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group services --group albert-toggle.desktop --key _launch)" == Ctrl+Space && "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group kwin --key "Test Action")" == "none,none,Test Action" ]] && grep -qx "Exec=albert toggle" "$D/applications/albert-toggle.desktop"'
check "Albert's own hotkey is off, and Albert starts at login" 'grep -qx "hotkey=" "$C/albert/config" && grep -qx "Exec=albert --platform xcb" "$C/autostart/albert.desktop"'
check "CopyQ on Meta+V" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kglobalshortcutsrc --group services --group copyq.desktop --key _launch)" == Meta+V ]]'
check "CopyQ launcher toggles CopyQ" 'grep -qx "Exec=copyq toggle" "$D/applications/copyq.desktop"'
WALK_LINE='Walk Through Windows of Current Application=Alt+'"'"',Alt+`\tMeta+`,Walk Through Windows of Current Application'
check "walk-through shortcut matches the KDE file format" 'grep -qxF "$WALK_LINE" "$C/kglobalshortcutsrc"'
check "lock screen picture" '[[ "$(XDG_CONFIG_HOME="$C" kreadconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image)" == "$WORK/home/Pictures/Wallpapers/1309053.jpg" ]]'
check "Konsole profile linked" '[[ "$(readlink "$D/konsole/Sodre.profile")" == "$REPO_DIR/f/Sodre.profile" ]]'
check "Konsole colours point at this home" 'grep -qx "Wallpaper=$WORK/home/Pictures/Wallpapers/1318275.png" "$D/konsole/MonaLisa.colorscheme"'
check "Konsole default profile" '[[ "$(read_kde konsolerc "Desktop Entry" DefaultProfile)" == Sodre.profile ]]'
check "Konsole toolbar hidden" 'source <(sed -n "/^KONSOLE_STATE=/p;/^konsole_toolbar_hidden()/,/^}/p" "$REPO_DIR/setup/steps/kde.sh") && konsole_toolbar_hidden "$WORK/home/.local/state/konsolestaterc"'
check "panel left for after login" 'grep -q "only kde-panel" "$WORK/run1.log"'

: > "$CALLS"
run_setup > "$WORK/run2.log" 2>&1
run2=$?
check "second run has no failed step" '[[ $run2 == 0 ]]'
check "first run asks for a re-login" 'grep -q "Log out and back in" "$WORK/run1.log"'
check "second run asks for no re-login" '! grep -q "Log out and back in" "$WORK/run2.log"'
check "second run changes nothing" '! grep -E "^  \+ " "$WORK/run2.log" && [[ -z "$(writes)" ]] || { grep -E "^  \+ " "$WORK/run2.log"; cat "$CALLS"; false; }'

# A shortcut service that rejects the D-Bus call must not stop the step.
stub dbus-send 'case "$*" in *NameHasOwner*) echo "   boolean true" ;; *) exit 1 ;; esac'
rm -rf "$WORK/home/.config/kglobalshortcutsrc"
run_setup > "$WORK/run3.log" 2>&1
run3=$?
check "a rejected D-Bus call only warns" '[[ $run3 == 0 ]] && grep -q "did not take" "$WORK/run3.log" && [[ "$(read_kde konsolerc "Desktop Entry" DefaultProfile)" == Sodre.profile ]]'

run_setup --keyboard 'us(altgr-intl)' > "$WORK/run4.log" 2>&1
run4=$?
check "--keyboard sets the layout and its variant" '[[ $run4 == 0 && "$(read_kde kxkbrc Layout LayoutList) $(read_kde kxkbrc Layout VariantList)" == "us altgr-intl" ]]'
stub localectl 'printf "   X11 Layout: us\n  X11 Variant: altgr-intl\n"'
run_setup > "$WORK/run5.log" 2>&1
check "without --keyboard, the installed layout and variant" '[[ "$(read_kde kxkbrc Layout LayoutList) $(read_kde kxkbrc Layout VariantList)" == "us altgr-intl" ]] && ! grep -qE "^  \+ .*kxkbrc" "$WORK/run5.log"'
stub localectl 'echo "   X11 Layout: br"'
run_setup > "$WORK/run6.log" 2>&1
check "back to br clears the variant" '[[ "$(read_kde kxkbrc Layout LayoutList)" == br && -z "$(read_kde kxkbrc Layout VariantList)" ]]'
run_setup --keyboard 'us;rm' > "$WORK/bad-keyboard.log" 2>&1
bad_keyboard=$?
check "--keyboard rejects a value that is not a layout" '[[ $bad_keyboard == 1 ]] && grep -q "needs an xkb layout" "$WORK/bad-keyboard.log"'

if [[ -f /usr/share/X11/xkb/rules/evdev.lst ]]; then
	run_setup --keyboard 'de(T3)' > "$WORK/variant-keyboard.log" 2>&1
	check "--keyboard takes a variant with capitals" '[[ "$(read_kde kxkbrc Layout LayoutList) $(read_kde kxkbrc Layout VariantList)" == "de T3" ]]'
	run_setup --keyboard 'xx(yy)' > "$WORK/unknown-keyboard.log" 2>&1
	unknown_keyboard=$?
	check "--keyboard rejects a layout xkb does not list" '[[ $unknown_keyboard == 1 ]]'
	run_setup --keyboard 'us(T3)' > "$WORK/unknown-variant.log" 2>&1
	unknown_variant=$?
	check "--keyboard rejects a variant the layout does not have" '[[ $unknown_variant == 1 ]]'
	run_setup --keyboard 'de(neo_qwertz)' > "$WORK/extra-keyboard.log" 2>&1
	check "--keyboard takes a less common layout from evdev.extras.xml" '[[ "$(read_kde kxkbrc Layout VariantList)" == neo_qwertz ]]'
fi
mkdir -p "$WORK/fedora-apps"
touch "$WORK/fedora-apps/org.mozilla.firefox.desktop"
DESKTOP_DIRS="$WORK/fedora-apps" run_setup > "$WORK/fedora-firefox.log" 2>&1
check "links open in the Firefox menu file this system has" '[[ "$(default_app x-scheme-handler/https)" == "org.mozilla.firefox.desktop;" ]]'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
