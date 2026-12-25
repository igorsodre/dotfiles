# KDE Plasma look: themes from pinned upstream commits, settings with kwriteconfig6, and the panel.

THEME_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/themes"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
# Commits matching the files installed on the machine this look came from.
ORCHIS_KDE=f702b63d7539215cbbadbaca73700585d7b69ce4
MAGNA=16444a850ca0809f757e0d7d68c371796e0776ff
SWEET=72f4396417a10482554aeb6b8568a9c579982965
WALLPAPER=fantasy_30.jpg
LOCK_WALLPAPER=1309053.jpg
# Theme names, also kept by the cleanup command.
LOOK_AND_FEEL=com.github.vinceliuice.Orchis-dark
DESKTOP_THEME=Orchis-dark
KVANTUM_THEME=Orchis-dark
DECORATION_THEME=Orchis-dark_Nvidia
COLOR_SCHEME=OrchisDark
ICON_THEME=Magna-Dark-Icons
SPLASH_THEME=Sweet-Mars
PLASMA_CHANGEICONS="${PLASMA_CHANGEICONS:-/usr/lib/plasma-changeicons}"

step_kde_look() {
	if ! is_plasma; then info "not a Plasma desktop: skipped"; return 0; fi
	has kwriteconfig6 || { warn "kwriteconfig6 is missing (it comes with Plasma 6)"; return 1; }
	local failed=0
	rm -f "$RUN_DIR/kde-changed"
	part install_themes
	part apply_theme
	kde_settings
	kde_shortcuts
	konsole_profile
	if has qdbus6 && qdbus6 org.kde.KWin >/dev/null 2>&1; then run qdbus6 org.kde.KWin /KWin reconfigure || true; fi
	[[ -e "$RUN_DIR/kde-changed" ]] && note_relogin "the KDE settings this run changed (for example the keyboard layout and key repeat)"
	note_manual "KDE steps without a command (tiling layout, mouse acceleration, login screen): see docs/kde-setup.md"
	return $failed
}

# fetch_path <github repo> <commit> <path in repo>: prints the local folder holding that path at that commit.
fetch_path() {
	local repo="$1" commit="$2" path="$3" dir
	dir="$THEME_CACHE/${repo//\//-}-$commit"
	if [[ "$(git -C "$dir" rev-parse -q --verify HEAD 2>/dev/null)" != "$commit" && "$DRY_RUN" != 1 ]]; then
		rm -rf "$dir"
		mkdir -p "$dir"
		{
			git -C "$dir" init -q
			git -C "$dir" remote add origin "https://github.com/$repo.git"
			if [[ "$path" != . ]]; then git -C "$dir" sparse-checkout set --no-cone "/$path/"; fi
			git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$commit"
			git -C "$dir" checkout -q FETCH_HEAD
		} >&2 || return 1
	fi
	echo "$dir/$path"
}

# install_dir <source> <target> <commit>: replaces target with a copy of source, unless it already came from that commit.
install_dir() {
	local source="$1" target="$2" commit="$3"
	if [[ -f "$target/.dotfiles-commit" && "$(cat "$target/.dotfiles-commit")" == "$commit" ]]; then
		info "ok: $target"
		return 0
	fi
	run rm -rf "$target"
	run mkdir -p "$(dirname "$target")"
	run cp -R "$source" "$target"
	[[ "$DRY_RUN" == 1 ]] || echo "$commit" > "$target/.dotfiles-commit"
}

install_themes() {
	local orchis magna sweet
	orchis="$(fetch_path vinceliuice/Orchis-kde "$ORCHIS_KDE" .)" || { warn "could not download Orchis-kde"; return 1; }
	magna="$(fetch_path L4ki/Magna-Plasma-Themes "$MAGNA" "Magna Icons Themes/Magna-Dark-Icons")" || { warn "could not download the Magna icons"; return 1; }
	sweet="$(fetch_path EliverLara/Sweet "$SWEET" kde/plasma/look-and-feel/Plasma6/Sweet-Mars)" || { warn "could not download the Sweet-Mars splash"; return 1; }
	install_dir "$orchis/aurorae/Orchis-dark_Nvidia" "$DATA_HOME/aurorae/themes/$DECORATION_THEME" "$ORCHIS_KDE"
	install_dir "$orchis/Kvantum/Orchis-dark" "$CONFIG_HOME/Kvantum/$KVANTUM_THEME" "$ORCHIS_KDE"
	install_dir "$orchis/plasma/look-and-feel/com.github.vinceliuice.Orchis-dark" "$DATA_HOME/plasma/look-and-feel/$LOOK_AND_FEEL" "$ORCHIS_KDE"
	install_dir "$orchis/plasma/desktoptheme/Orchis-dark" "$DATA_HOME/plasma/desktoptheme/$DESKTOP_THEME" "$ORCHIS_KDE"
	if [[ "$DRY_RUN" != 1 && ! -e "$DATA_HOME/plasma/desktoptheme/$DESKTOP_THEME/icons" ]]; then
		cp -R "$orchis/plasma/desktoptheme/icons" "$DATA_HOME/plasma/desktoptheme/$DESKTOP_THEME/icons"
		cp "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/plasma/desktoptheme/$DESKTOP_THEME/colors"
	fi
	if ! cmp -s "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/color-schemes/$COLOR_SCHEME.colors"; then
		run mkdir -p "$DATA_HOME/color-schemes"
		run cp "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/color-schemes/$COLOR_SCHEME.colors"
	fi
	install_dir "$magna" "$DATA_HOME/icons/$ICON_THEME" "$MAGNA"
	install_dir "$sweet" "$DATA_HOME/plasma/look-and-feel/$SPLASH_THEME" "$SWEET"
}

apply_theme() {
	local status=0
	# The plasma-apply tools abort without a display, for example over SSH.
	if [[ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
		note_manual "Log in to Plasma, then run: ./setup.sh --only kde-look (the theme needs a running desktop)"
		return 0
	fi
	if kread kdeglobals KDE LookAndFeelPackage "$LOOK_AND_FEEL"; then
		info "ok: global theme $LOOK_AND_FEEL"
	else
		run plasma-apply-lookandfeel -a "$LOOK_AND_FEEL" || status=1
	fi
	kread kdeglobals General ColorScheme "$COLOR_SCHEME" || run plasma-apply-colorscheme "$COLOR_SCHEME" >/dev/null || status=1
	kread plasmarc Theme name "$DESKTOP_THEME" || run plasma-apply-desktoptheme "$DESKTOP_THEME" >/dev/null || status=1
	# adwaita-cursors 51 marks the theme Hidden, which plasma-apply-cursortheme refuses; Plasma still loads it by name.
	kset kcminputrc Mouse cursorTheme Adwaita
	if kread kdeglobals Icons Theme "$ICON_THEME"; then
		info "ok: icons $ICON_THEME"
	elif [[ -x "$PLASMA_CHANGEICONS" ]]; then
		run "$PLASMA_CHANGEICONS" "$ICON_THEME" || status=1
	else
		kset kdeglobals Icons Theme "$ICON_THEME"
	fi
	if has kvantummanager && ! kread Kvantum/kvantum.kvconfig General theme "$KVANTUM_THEME"; then
		run kvantummanager --set "$KVANTUM_THEME" || status=1
	fi
	kset kdeglobals KDE widgetStyle kvantum-dark
	kset kwinrc org.kde.kdecoration2 library org.kde.kwin.aurorae.v2
	kset kwinrc org.kde.kdecoration2 theme "__aurorae__svg__$DECORATION_THEME"
	kset ksplashrc KSplash Theme "$SPLASH_THEME"
	kset ksplashrc KSplash Engine KSplashQML
	if grep -q "^Image=.*/$WALLPAPER\$" "$CONFIG_HOME/plasma-org.kde.plasma.desktop-appletsrc" 2>/dev/null; then
		info "ok: wallpaper $WALLPAPER"
	elif [[ -f "$HOME/Pictures/Wallpapers/$WALLPAPER" ]] && has plasma-apply-wallpaperimage; then
		run plasma-apply-wallpaperimage "$HOME/Pictures/Wallpapers/$WALLPAPER" >/dev/null || status=1
	fi
	return $status
}

# kread <file> <group> <key> <value>: true when the setting already has that value.
kread() { [[ "$(kreadconfig6 --file "$1" --group "$2" --key "$3")" == "$4" ]]; }

# kset <file> <group[/subgroup...]> <key> <value>: writes one setting when it differs.
kset() {
	local file="$1" groups="$2" key="$3" value="$4" args=() group
	local IFS=/
	for group in $groups; do args+=(--group "$group"); done
	unset IFS
	if [[ "$(kreadconfig6 --file "$file" "${args[@]}" --key "$key")" == "$value" ]]; then return 0; fi
	run kwriteconfig6 --file "$file" "${args[@]}" --key "$key" "$value"
	: > "$RUN_DIR/kde-changed"
}

# The system layout localectl reports, such as br or us(altgr-intl); br when it reports none.
installed_keyboard() {
	local status layout variant
	status="$(localectl status 2>/dev/null)"
	layout="$(sed -n 's/^ *X11 Layout: //p' <<< "$status" | cut -d, -f1)"
	variant="$(sed -n 's/^ *X11 Variant: //p' <<< "$status" | cut -d, -f1)"
	if [[ -z "$layout" ]]; then echo br
	elif [[ -n "$variant" ]]; then echo "$layout($variant)"
	else echo "$layout"; fi
}

# Software cannot read what is printed on the keys, so a run in a terminal asks.
choose_keyboard() {
	local installed default answer
	installed="$(installed_keyboard)"
	if [[ ! -t 0 || ! -t 2 ]]; then echo "$installed"; return; fi
	if [[ "$installed" == br* ]]; then default=y; else default=n; fi
	read -r -p "Keyboard: does the key to the right of L say Ç? y = Brazilian, n = US international with AltGr accents [Enter: $default] " answer
	case "${answer:-$default}" in
		[yYsS]*) echo br ;;
		*) echo "us(altgr-intl)" ;;
	esac
}

# Distros name some menu files differently, such as firefox.desktop and Fedora's org.mozilla.firefox.desktop.
desktop_id() {
	local dirs dir id list
	dirs="${DESKTOP_DIRS:-${XDG_DATA_HOME:-$HOME/.local/share}/applications:$HOME/.local/share/flatpak/exports/share/applications:/var/lib/flatpak/exports/share/applications:/var/lib/snapd/desktop/applications:/usr/local/share/applications:/usr/share/applications}"
	IFS=: read -ra list <<< "$dirs"
	for id in "$@"; do
		for dir in "${list[@]}"; do
			[[ -f "$dir/$id" ]] && { echo "$id"; return 0; }
		done
	done
	echo "$1"
}

kde_settings() {
	kset kwinrc TabBox LayoutName thumbnail_grid
	kset kwinrc TabBox HighlightWindows false
	kset kwinrc Effect-overview BorderActivate 9
	local layout="${KEYBOARD:-$(installed_keyboard)}" variant="" mime firefox
	if [[ "$layout" == *"("*")" ]]; then
		variant="${layout#*(}"
		variant="${variant%)}"
		layout="${layout%%(*}"
	fi
	kset kxkbrc Layout LayoutList "$layout"
	kset kxkbrc Layout VariantList "$variant"
	kset kxkbrc Layout Use true
	kset kxkbrc Layout Options caps:escape
	kset kxkbrc Layout ResetOldOptions true
	kset kcminputrc Keyboard RepeatDelay 200
	kset kcminputrc Keyboard RepeatRate 40
	kset kcminputrc Keyboard NumLock 0
	kset ksmserverrc General loginMode emptySession
	kset kscreenlockerrc Daemon LockGrace 30
	for mime in text/plain text/markdown text/x-shellscript application/json application/x-yaml application/xml; do
		kset mimeapps.list "Default Applications" "$mime" "code.desktop;"
	done
	firefox="$(desktop_id firefox.desktop org.mozilla.firefox.desktop firefox-esr.desktop firefox_firefox.desktop)"
	for mime in text/html application/xhtml+xml x-scheme-handler/http x-scheme-handler/https audio/flac audio/x-flac; do
		kset mimeapps.list "Default Applications" "$mime" "$firefox;"
	done
	for mime in image/png image/jpeg image/gif image/webp image/bmp image/tiff image/avif image/heif; do
		kset mimeapps.list "Default Applications" "$mime" "org.nomacs.ImageLounge.desktop;"
	done
	for mime in video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg video/ogg application/x-matroska audio/mpeg audio/mp4 audio/ogg audio/x-wav audio/aac audio/opus; do
		kset mimeapps.list "Default Applications" "$mime" "org.kde.haruna.desktop;"
	done
	kset mimeapps.list "Default Applications" application/pdf "okularApplication_pdf.desktop;"
	# kscreenlocker counts Timeout in minutes and powerdevil counts its timeouts in seconds.
	kset kscreenlockerrc Daemon Timeout 300
	kset powerdevilrc AC/Display DimDisplayIdleTimeoutSec 600
	kset powerdevilrc AC/Display TurnOffDisplayIdleTimeoutSec 1800
	kset powerdevilrc AC/SuspendAndShutdown AutoSuspendIdleTimeoutSec 25200
	kset powerdevilrc Battery/Display DimDisplayIdleTimeoutSec 540
	kset powerdevilrc Battery/Display TurnOffDisplayIdleTimeoutSec 600
	kset powerdevilrc Battery/SuspendAndShutdown AutoSuspendIdleTimeoutSec 1800
	kset kscreenlockerrc Greeter/Wallpaper/org.kde.image/General Image "$HOME/Pictures/Wallpapers/$LOCK_WALLPAPER"
	kset kscreenlockerrc Greeter/Wallpaper/org.kde.image/General PreviewImage "$HOME/Pictures/Wallpapers/$LOCK_WALLPAPER"
}

kde_shortcuts() {
	local tab=$'\t' copyq
	if copyq="$(copyq_command)"; then
		# The packaged CopyQ launcher only shows the window; this one toggles it.
		put_file "$DATA_HOME/applications/copyq.desktop" <<DESKTOP
[Desktop Entry]
Exec=$copyq toggle
Name=copyq toggle
NoDisplay=true
StartupNotify=false
Type=Application
X-KDE-GlobalAccel-CommandShortcut=true
DESKTOP
		kshortcut copyq.desktop _launch Meta+V 268435542
		kshortcut plasmashell show-on-mouse-pos "none,Meta+V,Show Clipboard Items at Mouse Position"
	else
		info "CopyQ is not installed, so Meta+V stays with Klipper"
	fi
	if has albert; then
		free_shortcut Ctrl+Space albert-toggle.desktop
		# Albert's own hotkey cannot work on Wayland, so Plasma's shortcut service runs albert toggle.
		put_file "$DATA_HOME/applications/albert-toggle.desktop" <<'DESKTOP'
[Desktop Entry]
Exec=albert toggle
Name=Albert toggle
NoDisplay=true
StartupNotify=false
Type=Application
X-KDE-GlobalAccel-CommandShortcut=true
DESKTOP
		kshortcut albert-toggle.desktop _launch Ctrl+Space 67108896
		if ! grep -qx 'hotkey=' "$CONFIG_HOME/albert/config" 2>/dev/null; then
			run kwriteconfig6 --file albert/config --group General --key hotkey ""
		fi
		# albert toggle only reaches a running Albert; X11 (through XWayland) lets Albert place its own window.
		[[ -e "$CONFIG_HOME/autostart/albert.desktop" ]] || put_file "$CONFIG_HOME/autostart/albert.desktop" <<'DESKTOP'
[Desktop Entry]
Exec=albert --platform xcb
Icon=albert
Name=Albert
StartupNotify=false
Type=Application
X-GNOME-Autostart-Delay=3
DESKTOP
	else
		info "Albert is not installed, so Ctrl+Space is left as it is"
	fi
	# The numbers are Qt key codes: Shift 0x02000000, Ctrl 0x04000000, Alt 0x08000000 and Meta 0x10000000, plus the key.
	kshortcut plasmashell clipboard_action "none,Meta+Ctrl+X,Automatic Action Popup Menu"
	kshortcut plasmashell repeat_action "none,Meta+Ctrl+R,Manually Invoke Action on Current Clipboard"
	kshortcut plasmashell "next activity" "Meta+A,none,Walk through activities" 268435521
	kshortcut plasmashell "previous activity" "Meta+Shift+A,none,Walk through activities (Reverse)" 301989953
	kshortcut plasmashell "show dashboard" "none,Ctrl+F12,Show Desktop"
	kshortcut org.kde.spectacle.desktop RectangularRegionScreenShot Print 16777225
	kshortcut org.kde.spectacle.desktop FullScreenScreenShot none
	kshortcut org.kde.spectacle.desktop _launch none
	kshortcut org.kde.krunner.desktop _launch Alt+F2 150994993
	kshortcut org.kde.krunner.desktop RunClipboard none
	kshortcut ksmserver "Shut Down" "Ctrl+Alt+End,none,Shut Down" 218103825
	kshortcut ksmserver "Halt Without Confirmation" "Ctrl+Alt+Shift+End,none,Shut Down Without Confirmation" 251658257
	kshortcut kwin "Walk Through Windows of Current Application" "Alt+',Alt+\`${tab}Meta+\`,Walk Through Windows of Current Application" 134217767
	kshortcut kwin "Walk Through Windows of Current Application (Reverse)" "Alt+\",Alt+~${tab}Meta+~,Walk Through Windows of Current Application (Reverse)" 134217762
}

# free_shortcut <keys> <component>: unbinds every action of another component that uses exactly these keys.
free_shortcut() {
	local keys="$1" keep="$2" component action value
	[[ -f "$CONFIG_HOME/kglobalshortcutsrc" ]] || return 0
	while IFS=$'\t' read -r component action value; do
		[[ "$component" == "$keep" ]] && continue
		info "$keys was $action in $component, which now has no shortcut"
		if [[ "$value" == *,* ]]; then kshortcut "$component" "$action" "none,${value#*,}"; else kshortcut "$component" "$action" none; fi
	done < <(awk -v keys="$keys" '
		/^\[services\]\[/ { component = substr($0, 12, length($0) - 12); next }
		/^\[/ { component = substr($0, 2, length($0) - 2); next }
		{
			eq = index($0, "="); if (eq == 0) next
			value = substr($0, eq + 1); first = value; sub(/,.*/, "", first)
			n = split(first, alternatives, "\t")
			for (i = 1; i <= n; i++) if (alternatives[i] == keys) { print component "\t" substr($0, 1, eq - 1) "\t" value; break }
		}' "$CONFIG_HOME/kglobalshortcutsrc")
}

# openSUSE has CopyQ only as a Flatpak, which puts no copyq command on PATH.
copyq_command() {
	if has copyq; then
		echo copyq
	elif has flatpak && flatpak info com.github.hluk.copyq >/dev/null 2>&1; then
		echo "flatpak run com.github.hluk.copyq"
	else
		return 1
	fi
}

# kshortcut <component> <action> <file value> [Qt key codes...]: the running shortcut service never re-reads the file, so it also gets the keys over D-Bus.
kshortcut() {
	local component="$1" action="$2" value="$3" group="$1" args=(--group "$1") current codes
	shift 3
	if [[ "$component" == *.desktop ]]; then group="services/$component"; args=(--group services --group "$component"); fi
	current="$(kreadconfig6 --file kglobalshortcutsrc "${args[@]}" --key "$action")"
	# Only the first field is the shortcut in use; the service rewrites the default and the description.
	[[ "${current%%,*}" == "${value%%,*}" ]] && return 0
	kset kglobalshortcutsrc "$group" "$action" "$value"
	shortcut_service_running || return 0
	codes="$(IFS=,; echo "$*")"
	local id="array:string:$component,$action,dotfiles,$action" again="run ./setup.sh --only kde-look again after the next login"
	local method=setForeignShortcut flags=()
	# setForeignShortcut ignores a component the service has not loaded, such as a new copyq.desktop.
	# For one, the service needs the app cache rebuilt, a registration, and SetPresent|NoAutoloading (6) so it grabs the keys.
	if [[ "$component" == *.desktop ]] && ! component_loaded "$component"; then
		if has kbuildsycoca6; then run kbuildsycoca6 >/dev/null 2>&1 || true; fi
		# The service reads the rebuilt cache a moment later, and doRegister ignores a component it cannot find yet.
		# dbus-send drops empty array elements, and doRegister needs all four, so the names are not left empty.
		local tries=0
		while (( tries++ < 10 )); do
			run dbus-send --session --print-reply --dest=org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel.doRegister \
				"array:string:$component,$action,$component,$action" >/dev/null || true
			[[ "$DRY_RUN" == 1 ]] || component_loaded "$component" && break
			sleep 0.3
		done
		method=setShortcut flags=(uint32:6)
	fi
	if ! run dbus-send --session --print-reply --dest=org.kde.kglobalaccel /kglobalaccel "org.kde.KGlobalAccel.$method" \
		"$id" "array:int32:$codes" ${flags[@]+"${flags[@]}"} >/dev/null; then
		warn "the running shortcut service did not take $component/$action; $again"
		return 0
	fi
	[[ "$DRY_RUN" == 1 ]] && return 0
	[[ "$(live_shortcut "$id")" == "$codes" ]] || warn "the running shortcut service did not keep $component/$action; $again"
}

component_loaded() {
	dbus-send --session --print-reply --dest=org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel.getComponent "string:$1" >/dev/null 2>&1
}

# live_shortcut <actionId argument>: the Qt key codes the running service holds for the action, comma-separated.
live_shortcut() {
	dbus-send --session --print-reply --dest=org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel.shortcut "$1" 2>/dev/null \
		| awk '$1 == "int32" { printf "%s%s", sep, $2; sep = "," }'
}

shortcut_service_running() {
	has dbus-send || return 1
	dbus-send --session --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.NameHasOwner string:org.kde.kglobalaccel 2>/dev/null | grep -q 'boolean true'
}

# Konsole keeps toolbar visibility only in the Qt window layout it saves; this one, from a window with the toolbar hidden, has no other change.
KONSOLE_STATE='AAAA/wAAAAD9AAAAAQAAAAAAAAAAAAAAAPwCAAAAAvsAAAAiAFEAdQBpAGMAawBDAG8AbQBtAGEAbgBkAHMARABvAGMAawAAAAAA/////wAAAXYA////+wAAABwAUwBTAEgATQBhAG4AYQBnAGUAcgBEAG8AYwBrAAAAAAD/////AAABEgD///8AAAoAAAAEDgAAAAQAAAAEAAAACAAAAAj8AAAAAQAAAAIAAAACAAAAFgBtAGEAaQBuAFQAbwBvAGwAQgBhAHIAAAAAAP////8AAAAAAAAAAAAAABwAcwBlAHMAcwBpAG8AbgBUAG8AbwBsAGIAYQByAAAAAAD/////AAAAAAAAAAA='

# Qt saves each toolbar as its UTF-16 object name followed by a byte whose lowest bit is "shown".
konsole_toolbar_hidden() {
	local state hex rest name=006d00610069006e0054006f006f006c004200610072
	state="$(kreadconfig6 --file "$1" --group MainWindow --key State)"
	[[ -n "$state" ]] || return 1
	hex="$(printf '%s' "$state" | base64 -d 2>/dev/null | od -An -v -tx1 | tr -d ' \n')"
	rest="${hex#*"$name"}"
	[[ "$rest" != "$hex" && -n "$rest" ]] || return 1
	(( (16#${rest:0:2} & 1) == 0 ))
}

konsole_profile() {
	local dir="$DATA_HOME/konsole"
	link_file "$REPO_DIR/f/Sodre.profile" "$dir/Sodre.profile"
	sed "s|__HOME__|$HOME|g" "$REPO_DIR/f/konsole_themes/MonaLisa.colorscheme" | put_file "$dir/MonaLisa.colorscheme"
	kset konsolerc "Desktop Entry" DefaultProfile Sodre.profile
	# An open Konsole window can save its own menu bar state when it closes.
	if ! kread konsolerc MainWindow MenuBar Disabled && pgrep -x konsole >/dev/null 2>&1; then
		note_manual "Konsole is open: if its menu bar comes back, press Ctrl+Shift+M or run ./setup.sh --only kde-look after closing every Konsole window"
	fi
	kset konsolerc MainWindow MenuBar Disabled
	kset konsolerc MainWindow RemoveWindowTitleBarAndFrame true
	local state_file="${XDG_STATE_HOME:-$HOME/.local/state}/konsolestaterc"
	if konsole_toolbar_hidden "$state_file"; then
		info "ok: Konsole toolbar hidden"
	else
		pgrep -x konsole >/dev/null 2>&1 && note_manual "Konsole is open: if its toolbar comes back, close every Konsole window and run ./setup.sh --only kde-look"
		run mkdir -p "${state_file%/*}"
		kset "$state_file" MainWindow State "$KONSOLE_STATE"
	fi
}

step_kde_panel() {
	if ! is_plasma; then info "not a Plasma desktop: skipped"; return 0; fi
	if ! has qdbus6 || ! qdbus6 org.kde.plasmashell >/dev/null 2>&1; then
		note_manual "Log in to Plasma, then run: ./setup.sh --only kde-panel"
		info "Plasma is not running, so the panel was not built"
		return 0
	fi
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] run setup/kde/panel.js in plasmashell"; return 0; fi
	local battery=false supply
	# A Device scope is a mouse or keyboard battery.
	for supply in /sys/class/power_supply/*; do
		[[ "$(cat "$supply/type" 2>/dev/null)" == Battery && "$(cat "$supply/scope" 2>/dev/null)" != Device ]] && battery=true
	done
	qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "var HAS_BATTERY = $battery; $(cat "$REPO_DIR/setup/kde/panel.js")"
}
