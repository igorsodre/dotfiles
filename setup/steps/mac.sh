# macOS steps: Homebrew, the Brewfile, apps that need more than a cask, and system settings.

# Homebrew disabled the casks of these apps, so they come from their GitHub releases.
COPYQ_VERSION=17.0.0
COPYQ_SHA256_ARM64=d14ceb215821be1d127a4153f27b914b41d542749d92beb21e9446896db89346
COPYQ_SHA256_X64=ab5b10a799741fd6c750ba5ef8dd9c6d8ff8804ff8d93a68d3facf3150f0a6b8
FLAMESHOT_VERSION=15.0.0
FLAMESHOT_SHA256_ARM64=ff2f63fb630992385a8738f45fb819051dd6a30ff87909a8e98bfbf21170df3d
FLAMESHOT_SHA256_X64=bb3ba6c0f556c32051795d7007409e4d5ec2d810adb6c4e6e58498eeb1b51204
QBITTORRENT_VERSION=5.3.2
QBITTORRENT_SHA256=67d6b55c8da4ded29212f490c17f172c311d4d263974bcaea23ddacf06a8ced6
GHOSTTY_BACKGROUND=1318275.png
APPLICATIONS=/Applications
ACTIVATE_SETTINGS=/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings

step_homebrew() {
	if has brew; then info "ok: $(brew --version | head -n 1)"; return 0; fi
	download https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh "$RUN_DIR/homebrew-install.sh"
	run env NONINTERACTIVE=1 /bin/bash "$RUN_DIR/homebrew-install.sh"
	load_brew_env
	has brew || [[ "$DRY_RUN" == 1 ]]
}

step_brewfile() {
	if ! has brew; then
		[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] install everything in setup/Brewfile once Homebrew is installed"; return 0; }
		warn "Homebrew is missing (run the homebrew step)"
		return 1
	fi
	export HOMEBREW_BUNDLE_FILE="$REPO_DIR/setup/Brewfile" HOMEBREW_DOTFILES_WORK="$WITH_WORK"
	if brew bundle check --no-upgrade >/dev/null 2>&1; then info "ok: everything in setup/Brewfile"; return 0; fi
	run brew bundle install --no-upgrade && return 0
	note_manual "If a Homebrew download failed, run ./setup.sh again with the same options. If an app already exists in /Applications, move it to the Trash first."
	return 1
}

step_mac_apps() {
	local failed=0
	part install_copyq
	part configure_copyq
	part install_flameshot
	part install_qbittorrent
	link_file "$REPO_DIR/config/linearmouse/linearmouse.json" "$HOME/Library/Application Support/linearmouse/linearmouse.json"
	part remove_unnatural_scroll_wheels
	printf 'config-file = %s\nbackground-image = %s\n' "$REPO_DIR/config/ghostty/config.ghostty" "$HOME/Pictures/Wallpapers/$GHOSTTY_BACKGROUND" \
		| put_file "$HOME/.config/ghostty/config.ghostty"
	part colima_docker
	part app_settings com.knollsoft.Rectangle Rectangle
	part app_settings com.ethanbills.DockDoor DockDoor
	part app_settings com.dwarvesv.minimalbar "Hidden Bar"
	open_rectangle
	part launch_agent com.dotfiles.capslock-escape
	part remove_old_copyq_job
	part launch_agent com.dotfiles.login-apps
	note_manual "In System Settings > Privacy & Security > System & App Protection Override (called Accessibility or \"Device Control and Data Access\" before macOS 27.3), add CopyQ, LinearMouse, Rectangle, Raycast, DockDoor, Hidden Bar and Ghostty. Under Screen Recording, add DockDoor and Flameshot (docs/mac-setup.md). Ghostty needs it only for Ctrl+Cmd+T, and the commands you run in Ghostty can probably use it too."
	note_manual "Set Raycast's shortcut to Command+F1 (docs/mac-setup.md)."
	note_manual "If a keyboard still sends Caps Lock, set it to Escape in System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys (docs/mac-setup.md)."
	note_manual "Allow LinearMouse and Ghostty to access the Documents folder when macOS asks: their settings are files in this repo (docs/mac-setup.md)."
	return $failed
}

# app_version <app>: CopyQ has the full version only in CFBundleVersion, qBittorrent only in CFBundleShortVersionString.
app_version() {
	local short build
	short="$(defaults read "$1/Contents/Info" CFBundleShortVersionString 2>/dev/null)" || true
	build="$(defaults read "$1/Contents/Info" CFBundleVersion 2>/dev/null)" || true
	if [[ "$build" == "$short"* ]]; then echo "$build"; else echo "$short"; fi
}

# version_at_least <version> <wanted>: compares dotted numbers field by field, without a suffix such as rc1.
version_at_least() {
	awk -v have="$1" -v want="$2" 'BEGIN {
		sub(/[^0-9.].*/, "", have)
		if (have !~ /[0-9]/) exit 1
		count = split(have, h, "."); wanted = split(want, w, ".")
		if (wanted > count) count = wanted
		for (i = 1; i <= count; i++) if (h[i] + 0 != w[i] + 0) exit (h[i] + 0 < w[i] + 0)
	}'
}

# Another user who is logged in can run the same apps.
app_runs() { pgrep -U "$(id -u)" -xiq "$1"; }

quit_app() {
	local tries=0
	osascript -e "quit app \"$1\"" >/dev/null 2>&1 || true
	while app_runs "$1"; do
		((++tries <= 20)) || return 1
		sleep 0.5
	done
}

# install_dmg_app <name> <version> <url> <sha256>: puts the app of a disk image in $APPLICATIONS/<name>.app.
# Sets DMG_APP_INSTALLED to 1 when it installed or updated the app.
install_dmg_app() {
	local name="$1" version="$2" url="$3" sha="$4" app="$APPLICATIONS/$1.app"
	local installed leftover old="$APPLICATIONS/.$1.app.old" new="$APPLICATIONS/.$1.app.new"
	DMG_APP_INSTALLED=0
	# An interrupted run can leave only the old app, under its temporary name.
	if [[ ! -e "$app" && -e "$old" ]]; then run mv "$old" "$app" || return 1; fi
	installed="$(app_version "$app")"
	if version_at_least "$installed" "$version"; then
		info "ok: $name $installed"
		for leftover in "$old" "$new"; do
			[[ ! -e "$leftover" ]] || run rm -rf "$leftover" || warn "could not delete $leftover"
		done
		return 0
	fi
	[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] install $name $version from its GitHub release"; return 0; }
	local dmg="$RUN_DIR/$name.dmg" staged="$RUN_DIR/$name.app" mount source copied=1
	download_checked "$url" "$dmg" "$sha" || return 1
	mount="$(hdiutil attach -nobrowse -readonly -noautoopen "$dmg" | awk -F'\t' '/\/Volumes\//{print $NF}')" || true
	[[ -d "$mount" ]] || { warn "could not open the disk image of $name"; return 1; }
	source="$(find "$mount" -maxdepth 1 -name '*.app' -print -quit)"
	[[ -d "$source" ]] || { warn "there is no app in the disk image of $name"; hdiutil detach "$mount" -quiet; return 1; }
	run ditto "$source" "$staged" || copied=0
	run hdiutil detach "$mount" -quiet || warn "could not eject the disk image of $name"
	[[ $copied == 1 ]] || { warn "could not copy $name from its disk image"; return 1; }
	# These apps are not notarized, so the quarantine flag is removed and the app is signed locally.
	run xattr -dr com.apple.quarantine "$staged" 2>/dev/null || true
	run codesign --force --deep --sign - "$staged" || { warn "could not sign $name"; return 1; }
	# This move can be a copy to another disk. The moves below are renames, so $app is never half copied.
	run rm -rf "$new" || return 1
	run mv "$staged" "$new" || { warn "could not move $name to $APPLICATIONS"; run rm -rf "$new"; return 1; }
	# The old app is replaced only now, so a failure above leaves it in place and the next run tries again.
	quit_app "$name" || { warn "$name is still running. Quit it and run setup.sh again."; run rm -rf "$new"; return 1; }
	if [[ -e "$app" ]]; then
		if ! run rm -rf "$old" || ! run mv "$app" "$old"; then
			warn "could not move the old $name out of the way"
			run rm -rf "$new"
			return 1
		fi
	fi
	if ! run mv "$new" "$app"; then
		warn "could not move $name into place"
		[[ ! -e "$old" ]] || run mv "$old" "$app"
		run rm -rf "$new"
		return 1
	fi
	run rm -rf "$old" || warn "could not delete $old"
	DMG_APP_INSTALLED=1
}

# by_arch <arm64 value> <x64 value>
by_arch() { if [[ "$(uname -m)" == arm64 ]]; then echo "$1"; else echo "$2"; fi; }

install_copyq() {
	install_dmg_app CopyQ "$COPYQ_VERSION" \
		"https://github.com/hluk/CopyQ/releases/download/v$COPYQ_VERSION/CopyQ-$COPYQ_VERSION-macos-$(by_arch 13-m1 13).dmg" \
		"$(by_arch "$COPYQ_SHA256_ARM64" "$COPYQ_SHA256_X64")"
	[[ $DMG_APP_INSTALLED == 0 ]] || note_manual "CopyQ was installed or updated: if it already had its permission, remove it there and add it again (docs/mac-setup.md)."
	[[ "$DRY_RUN" == 1 ]] && ! has brew && return 0
	local prefix
	prefix="$(brew --prefix)" && [[ -n "$prefix" ]] || { warn "Homebrew is missing, so the copyq command was not linked"; return 1; }
	link_file "$APPLICATIONS/CopyQ.app/Contents/MacOS/CopyQ" "$prefix/bin/copyq"
}

install_flameshot() {
	install_dmg_app Flameshot "$FLAMESHOT_VERSION" \
		"https://github.com/flameshot-org/flameshot/releases/download/v$FLAMESHOT_VERSION/Flameshot-$FLAMESHOT_VERSION-macos-$(by_arch arm64 intel).dmg" \
		"$(by_arch "$FLAMESHOT_SHA256_ARM64" "$FLAMESHOT_SHA256_X64")"
	# Flameshot rewrites its settings file, so a file that exists is kept.
	[[ -e "$HOME/.config/flameshot/flameshot.ini" ]] || put_file "$HOME/.config/flameshot/flameshot.ini" < "$REPO_DIR/setup/mac/flameshot.ini"
	[[ $DMG_APP_INSTALLED == 0 ]] || note_manual "Flameshot was installed or updated: if it already had its permissions, remove it there and add it again (docs/mac-setup.md)."
}

install_qbittorrent() {
	install_dmg_app qBittorrent "$QBITTORRENT_VERSION" \
		"https://github.com/qbittorrent/qBittorrent/releases/download/release-$QBITTORRENT_VERSION/qbittorrent-$QBITTORRENT_VERSION.dmg" \
		"$QBITTORRENT_SHA256"
}

# apply_defaults <domain>: writes setup/mac/defaults/<domain>.plist where it differs. Sets DEFAULTS_CHANGED.
apply_defaults() {
	local status=0 flags=()
	[[ "$DRY_RUN" == 1 ]] && flags=(--dry-run)
	DEFAULTS_CHANGED=0
	python3 -I "$REPO_DIR/setup/mac/apply-defaults.py" ${flags[@]+"${flags[@]}"} "$REPO_DIR/setup/mac/defaults/$1.plist" || status=$?
	case $status in
		0) ;;
		10) DEFAULTS_CHANGED=1 ;;
		11) DEFAULTS_CHANGED=1; warn "could not apply all settings of $1"; return 1 ;;
		*) warn "could not apply the settings of $1"; return 1 ;;
	esac
}

# app_settings <domain> <app>: an app that is running is restarted when its settings changed.
app_settings() {
	local status=0
	apply_defaults "$1" || status=1
	[[ $DEFAULTS_CHANGED == 1 ]] && app_runs "$2" || return $status
	run pkill -U "$(id -u)" -x "$2"
	[[ "$DRY_RUN" == 1 ]] || sleep 1
	run open -g -a "$2" || status=1
	return $status
}

# Rectangle adds itself to the login items when it starts with launchOnLogin set. Opening it while it runs shows its settings window.
open_rectangle() { app_runs Rectangle || run open -g -a Rectangle || warn "could not open Rectangle"; }

# Option+V shows CopyQ's window, through its "Show/hide main window" global command.
configure_copyq() {
	has copyq || [[ "$DRY_RUN" == 1 ]] || { warn "the copyq command is missing"; return 1; }
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] set CopyQ's global shortcut to Option+V"; return 0; fi
	# By path, because macOS does not find an app by name right after its install.
	open "$APPLICATIONS/CopyQ.app"
	local tries=0
	until copyq eval 1 >/dev/null 2>&1 || ((++tries > 20)); do sleep 0.5; done
	run copyq config activate_pastes true activate_closes true check_clipboard true maxitems 1000 >/dev/null
	run copyq eval '
		var others = commands().filter(function (c) { return c.internalId != "copyq_global_toggle"; });
		others.push({ name: "Show/hide main window", cmd: "copyq: toggle()", isGlobalShortcut: true,
			globalShortcuts: ["alt+v"], internalId: "copyq_global_toggle", icon: "\uf022" });
		setCommands(others);'
}

remove_unnatural_scroll_wheels() {
	if brew list --cask unnaturalscrollwheels >/dev/null 2>&1; then
		run brew uninstall --zap --cask unnaturalscrollwheels
	elif [[ -d "$APPLICATIONS/UnnaturalScrollWheels.app" ]]; then
		run osascript -e 'quit app "UnnaturalScrollWheels"' >/dev/null || true
		run rm -rf "$APPLICATIONS/UnnaturalScrollWheels.app"
	else
		info "ok: UnnaturalScrollWheels is not installed"
		return 0
	fi
	run osascript -e 'tell application "System Events" to delete login item "UnnaturalScrollWheels"' >/dev/null 2>&1 || true
	note_manual "Remove UnnaturalScrollWheels from the permission list of step 1 in docs/mac-setup.md; LinearMouse replaces it."
}

# Homebrew's docker CLI finds the compose and buildx plugins through cliPluginsExtraDirs.
colima_docker() {
	if [[ -d "${DOCKER_DESKTOP_APP:-/Applications/Docker.app}" ]]; then
		info "Docker Desktop is installed, so setup.sh does not start Colima or change Docker's settings"
		if has brew && brew services list 2>/dev/null | grep -q '^colima .*started'; then
			note_manual "Colima starts at login next to Docker Desktop. To use only Docker Desktop, run: brew services stop colima && docker context use desktop-linux"
		fi
		return 0
	fi
	has colima || return 0
	local plugins
	plugins="$(brew --prefix)/lib/docker/cli-plugins"
	run python3 -I - "$HOME/.docker/config.json" "$plugins" <<'PY'
import json, os, sys
path, plugins = sys.argv[1:3]
config = {}
if os.path.exists(path):
    with open(path) as handle:
        config = json.load(handle)
dirs = config.setdefault("cliPluginsExtraDirs", [])
if plugins not in dirs:
    dirs.append(plugins)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as handle:
        json.dump(config, handle, indent=2)
    print("  added " + plugins + " to " + path)
PY
	if brew services list 2>/dev/null | grep -q '^colima .*started'; then info "ok: colima runs at login"; else run brew services restart colima; fi
}

# launchd reads a job's plist only when the job is loaded, so a changed plist means unloading the old job first.
launch_agent() {
	local label="$1" target="$HOME/Library/LaunchAgents/$1.plist" domain changed=0
	domain="gui/$(id -u)"
	cmp -s "$REPO_DIR/setup/mac/$label.plist" "$target" || changed=1
	put_file "$target" < "$REPO_DIR/setup/mac/$label.plist"
	if launchctl print "$domain/$label" >/dev/null 2>&1; then
		if [[ $changed == 0 ]]; then
			info "ok: $label is loaded"
			# Opens the login apps that are not running, such as one this run updated.
			[[ "$label" != com.dotfiles.login-apps ]] || run launchctl kickstart "$domain/$label" || warn "could not start $label"
			return 0
		fi
		run launchctl bootout "$domain/$label" || true
		# bootout returns before launchd has removed the job, and bootstrap fails while it is still there.
		local tries=0
		while [[ "$DRY_RUN" != 1 && $tries -lt 10 ]] && launchctl print "$domain/$label" >/dev/null 2>&1; do sleep 0.5; tries=$((tries + 1)); done
	fi
	run launchctl bootstrap "$domain" "$target" || { warn "could not load $label"; return 1; }
}

# com.dotfiles.login-apps opens CopyQ, so a Mac with the older CopyQ-only job would open it from two jobs.
remove_old_copyq_job() {
	local label=com.dotfiles.copyq plist="$HOME/Library/LaunchAgents/com.dotfiles.copyq.plist"
	[[ -e "$plist" ]] || return 0
	run launchctl bootout "gui/$(id -u)/$label" || true
	run rm -f "$plist"
}

# dset <domain> <key> <type> <value>: writes a default when it differs. A failed write sets DSET_FAILED and does not stop the step.
dset() {
	local domain="$1" key="$2" type="$3" value="$4" current wanted
	current="$(defaults read "$domain" "$key" 2>/dev/null || true)"
	case "$type" in -bool) [[ "$value" == true ]] && wanted=1 || wanted=0 ;; *) wanted="$value" ;; esac
	[[ "$current" == "$wanted" ]] && return 0
	run defaults write "$domain" "$key" "$type" "$value" || { warn "could not write $domain $key"; DSET_FAILED=1; return 0; }
	CHANGED_DEFAULTS=1
}

step_mac_defaults() {
	CHANGED_DEFAULTS=0 DSET_FAILED=0
	local desktop_disks failed=0
	dset NSGlobalDomain KeyRepeat -int 2
	dset NSGlobalDomain InitialKeyRepeat -int 15
	dset NSGlobalDomain ApplePressAndHoldEnabled -bool false
	dset com.microsoft.VSCode ApplePressAndHoldEnabled -bool false
	dset NSGlobalDomain com.apple.keyboard.fnState -bool true
	dset NSGlobalDomain AppleInterfaceStyleSwitchesAutomatically -bool false
	dset NSGlobalDomain AppleInterfaceStyle -string Dark
	dset com.apple.TextInputMenu visible -bool true
	# Rectangle handles a double click on a title bar only when macOS does nothing with it.
	dset NSGlobalDomain AppleActionOnDoubleClick -string None
	dset NSGlobalDomain AppleShowAllExtensions -bool true
	dset com.apple.finder AppleShowAllFiles -bool true
	dset com.apple.finder ShowPathbar -bool true
	dset com.apple.finder ShowStatusBar -bool true
	dset com.apple.finder _FXSortFoldersFirst -bool true
	dset com.apple.finder FXPreferredViewStyle -string Nlsv
	dset com.apple.finder FXEnableExtensionChangeWarning -bool false
	dset com.apple.finder FXDefaultSearchScope -string SCcf
	dset com.apple.finder FXRemoveOldTrashItems -bool true
	dset com.apple.finder WarnOnEmptyTrash -bool false
	dset com.apple.finder NewWindowTarget -string PfHm
	for desktop_disks in ShowExternalHardDrivesOnDesktop ShowHardDrivesOnDesktop ShowRemovableMediaOnDesktop; do
		dset com.apple.finder "$desktop_disks" -bool false
	done
	dset com.apple.desktopservices DSDontWriteNetworkStores -bool true
	dset com.apple.desktopservices DSDontWriteUSBStores -bool true
	dset com.apple.WindowManager EnableStandardClickToShowDesktop -bool false
	dset com.apple.WindowManager EnableTilingByEdgeDrag -bool false
	dset com.apple.WindowManager EnableTopTilingByEdgeDrag -bool false
	dset com.apple.WindowManager EnableTilingOptionAccelerator -bool false
	dset com.apple.WindowManager EnableTiledWindowMargins -bool false
	dset com.apple.WindowManager StandardHideDesktopIcons -bool true
	dset com.apple.WindowManager StandardHideWidgets -bool true
	run mkdir -p "$HOME/Pictures/Screenshots"
	# macOS 27 reads location-screenshot, earlier versions read location.
	dset com.apple.screencapture location -string "$HOME/Pictures/Screenshots"
	dset com.apple.screencapture location-screenshot -string "$HOME/Pictures/Screenshots"
	dset com.apple.screencapture type -string png
	part system_plists
	[[ "$DRY_RUN" == 1 || -d "$APPLICATIONS/DockDoor.app" ]] || note_manual "setup.sh hides the Dock, but DockDoor, which brings back minimized windows, is not installed. Run ./setup.sh again, or bring back the Dock (docs/mac-setup.md)."
	[[ "$DRY_RUN" == 1 || -d "$APPLICATIONS/Flameshot.app" ]] || note_manual "setup.sh turns off the macOS screenshot shortcuts, but Flameshot is not installed. Run ./setup.sh again, or turn them on in System Settings > Keyboard > Keyboard Shortcuts."
	[[ $DSET_FAILED == 0 ]] || failed=1
	if [[ "$CHANGED_DEFAULTS" == 1 || -e "$RUN_DIR/plists-changed" ]]; then
		run killall Finder SystemUIServer || true
		# On a normal quit the Dock saves its old icons over the new settings.
		run killall -KILL Dock || true
		note_relogin "keyboard layouts, key repeat, dark mode and desktop settings"
	elif [[ $failed == 0 ]]; then
		info "ok: all defaults already set"
	fi
	return $failed
}

# The Dock, the keyboard shortcuts and the keyboard layouts.
system_plists() {
	local domain status=0
	for domain in com.apple.dock com.apple.symbolichotkeys com.apple.HIToolbox; do
		apply_defaults "$domain" || status=1
		[[ $DEFAULTS_CHANGED == 1 ]] || continue
		touch "$RUN_DIR/plists-changed"
		# Loads the new keyboard shortcuts without a logout.
		[[ "$domain" != com.apple.symbolichotkeys ]] || run "$ACTIVATE_SETTINGS" -u || warn "log out to load the keyboard shortcuts"
	done
	return $status
}
