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
PLASMA_CHANGEICONS="${PLASMA_CHANGEICONS:-/usr/lib/plasma-changeicons}"

step_kde_look() {
	if ! is_plasma; then info "not a Plasma desktop: skipped"; return 0; fi
	has kwriteconfig6 || { warn "kwriteconfig6 is missing (it comes with Plasma 6)"; return 1; }
	local failed=0
	part install_themes
	part apply_theme
	kde_settings
	kde_shortcuts
	konsole_profile
	if has qdbus6 && qdbus6 org.kde.KWin >/dev/null 2>&1; then run qdbus6 org.kde.KWin /KWin reconfigure || true; fi
	note_relogin "the keyboard layout, key repeat and global shortcuts"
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
	install_dir "$orchis/aurorae/Orchis-dark_Nvidia" "$DATA_HOME/aurorae/themes/Orchis-dark_Nvidia" "$ORCHIS_KDE"
	install_dir "$orchis/Kvantum/Orchis-dark" "$CONFIG_HOME/Kvantum/Orchis-dark" "$ORCHIS_KDE"
	install_dir "$orchis/plasma/look-and-feel/com.github.vinceliuice.Orchis-dark" "$DATA_HOME/plasma/look-and-feel/com.github.vinceliuice.Orchis-dark" "$ORCHIS_KDE"
	install_dir "$orchis/plasma/desktoptheme/Orchis-dark" "$DATA_HOME/plasma/desktoptheme/Orchis-dark" "$ORCHIS_KDE"
	if [[ "$DRY_RUN" != 1 && ! -e "$DATA_HOME/plasma/desktoptheme/Orchis-dark/icons" ]]; then
		cp -R "$orchis/plasma/desktoptheme/icons" "$DATA_HOME/plasma/desktoptheme/Orchis-dark/icons"
		cp "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/plasma/desktoptheme/Orchis-dark/colors"
	fi
	if ! cmp -s "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/color-schemes/OrchisDark.colors"; then
		run mkdir -p "$DATA_HOME/color-schemes"
		run cp "$orchis/color-schemes/OrchisDark.colors" "$DATA_HOME/color-schemes/"
	fi
	install_dir "$magna" "$DATA_HOME/icons/Magna-Dark-Icons" "$MAGNA"
	install_dir "$sweet" "$DATA_HOME/plasma/look-and-feel/Sweet-Mars" "$SWEET"
}

apply_theme() {
	local status=0
	# The plasma-apply tools abort without a display, for example over SSH.
	if [[ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
		note_manual "Log in to Plasma, then run: ./setup.sh --only kde-look (the theme needs a running desktop)"
		return 0
	fi
	if [[ "$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage)" == com.github.vinceliuice.Orchis-dark ]]; then
		info "ok: global theme Orchis-dark"
	else
		run plasma-apply-lookandfeel -a com.github.vinceliuice.Orchis-dark || status=1
	fi
	kread kdeglobals General ColorScheme OrchisDark || run plasma-apply-colorscheme OrchisDark >/dev/null || status=1
	kread plasmarc Theme name Orchis-dark || run plasma-apply-desktoptheme Orchis-dark >/dev/null || status=1
	kread kcminputrc Mouse cursorTheme Adwaita || run plasma-apply-cursortheme Adwaita >/dev/null || status=1
	if [[ "$(kreadconfig6 --file kdeglobals --group Icons --key Theme)" == Magna-Dark-Icons ]]; then
		info "ok: icons Magna-Dark-Icons"
	elif [[ -x "$PLASMA_CHANGEICONS" ]]; then
		run "$PLASMA_CHANGEICONS" Magna-Dark-Icons || status=1
	else
		kset kdeglobals Icons Theme Magna-Dark-Icons
	fi
	if has kvantummanager && ! kread Kvantum/kvantum.kvconfig General theme Orchis-dark; then
		run kvantummanager --set Orchis-dark || status=1
	fi
	kset kdeglobals KDE widgetStyle kvantum-dark
	kset kwinrc org.kde.kdecoration2 library org.kde.kwin.aurorae.v2
	kset kwinrc org.kde.kdecoration2 theme __aurorae__svg__Orchis-dark_Nvidia
	kset ksplashrc KSplash Theme Sweet-Mars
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
}

kde_settings() {
	kset kwinrc TabBox LayoutName thumbnail_grid
	kset kwinrc TabBox HighlightWindows false
	kset kwinrc Effect-overview BorderActivate 9
	kset kxkbrc Layout LayoutList br
	kset kxkbrc Layout Use true
	kset kxkbrc Layout Options caps:escape
	kset kxkbrc Layout ResetOldOptions true
	kset kcminputrc Keyboard RepeatDelay 200
	kset kcminputrc Keyboard RepeatRate 40
	kset kcminputrc Keyboard NumLock 0
	kset ksmserverrc General loginMode emptySession
	kset kscreenlockerrc Daemon LockGrace 30
	kset kscreenlockerrc Greeter/Wallpaper/org.kde.image/General Image "$HOME/Pictures/Wallpapers/$LOCK_WALLPAPER"
	kset kscreenlockerrc Greeter/Wallpaper/org.kde.image/General PreviewImage "$HOME/Pictures/Wallpapers/$LOCK_WALLPAPER"
}

kde_shortcuts() {
	local tab=$'\t'
	# The packaged CopyQ launcher only shows the window; this one toggles it.
	put_file "${XDG_DATA_HOME:-$HOME/.local/share}/applications/copyq.desktop" <<'DESKTOP'
[Desktop Entry]
Exec=copyq toggle
Name=copyq toggle
NoDisplay=true
StartupNotify=false
Type=Application
X-KDE-GlobalAccel-CommandShortcut=true
DESKTOP
	kset kglobalshortcutsrc services/copyq.desktop _launch Meta+V
	kset kglobalshortcutsrc plasmashell show-on-mouse-pos "none,Meta+V,Show Clipboard Items at Mouse Position"
	kset kglobalshortcutsrc plasmashell clipboard_action "none,Meta+Ctrl+X,Automatic Action Popup Menu"
	kset kglobalshortcutsrc plasmashell repeat_action "none,Meta+Ctrl+R,Manually Invoke Action on Current Clipboard"
	kset kglobalshortcutsrc plasmashell "next activity" "Meta+A,none,Walk through activities"
	kset kglobalshortcutsrc plasmashell "previous activity" "Meta+Shift+A,none,Walk through activities (Reverse)"
	kset kglobalshortcutsrc plasmashell "show dashboard" "none,Ctrl+F12,Show Desktop"
	kset kglobalshortcutsrc services/org.kde.spectacle.desktop RectangularRegionScreenShot Print
	kset kglobalshortcutsrc services/org.kde.spectacle.desktop FullScreenScreenShot none
	kset kglobalshortcutsrc services/org.kde.spectacle.desktop _launch none
	kset kglobalshortcutsrc services/org.kde.krunner.desktop _launch Alt+F2
	kset kglobalshortcutsrc services/org.kde.krunner.desktop RunClipboard none
	kset kglobalshortcutsrc ksmserver "Shut Down" "Ctrl+Alt+End,none,Shut Down"
	kset kglobalshortcutsrc ksmserver "Halt Without Confirmation" "Ctrl+Alt+Shift+End,none,Shut Down Without Confirmation"
	kset kglobalshortcutsrc kwin "Walk Through Windows of Current Application" "Alt+',Alt+\`${tab}Meta+\`,Walk Through Windows of Current Application"
	kset kglobalshortcutsrc kwin "Walk Through Windows of Current Application (Reverse)" "Alt+\",Alt+~${tab}Meta+~,Walk Through Windows of Current Application (Reverse)"
}

konsole_profile() {
	local dir="$DATA_HOME/konsole"
	link_file "$REPO_DIR/f/Sodre.profile" "$dir/Sodre.profile"
	sed "s|__HOME__|$HOME|g" "$REPO_DIR/f/konsole_themes/MonaLisa.colorscheme" | put_file "$dir/MonaLisa.colorscheme"
	kset konsolerc "Desktop Entry" DefaultProfile Sodre.profile
	kset konsolerc MainWindow MenuBar Disabled
	kset konsolerc MainWindow RemoveWindowTitleBarAndFrame true
}

step_kde_panel() {
	if ! is_plasma; then info "not a Plasma desktop: skipped"; return 0; fi
	if ! has qdbus6 || ! qdbus6 org.kde.plasmashell >/dev/null 2>&1; then
		note_manual "Log in to Plasma, then run: ./setup.sh --only kde-panel"
		info "Plasma is not running, so the panel was not built"
		return 0
	fi
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] run setup/kde/panel.js in plasmashell"; return 0; fi
	qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$(cat "$REPO_DIR/setup/kde/panel.js")"
}
