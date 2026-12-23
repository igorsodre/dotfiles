# macOS steps: Homebrew, the Brewfile, apps that need more than a cask, and system settings.

COPYQ_VERSION=17.0.0
COPYQ_SHA256_ARM64=d14ceb215821be1d127a4153f27b914b41d542749d92beb21e9446896db89346
COPYQ_SHA256_X64=ab5b10a799741fd6c750ba5ef8dd9c6d8ff8804ff8d93a68d3facf3150f0a6b8
GHOSTTY_BACKGROUND=1318275.png

step_homebrew() {
	if has brew; then info "ok: $(brew --version | head -n 1)"; return 0; fi
	run env NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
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
	local foreign
	foreign="$(apps_without_cask)" || true
	if [[ -n "$foreign" ]]; then
		warn "Homebrew cannot install a cask over an app it did not install: $foreign"
		note_manual "Apps installed without Homebrew ($foreign): run brew install --cask --adopt <cask> for each, or move the app to the Trash, then run ./setup.sh --only brewfile"
	fi
	run brew bundle install --no-upgrade
}

# Prints the apps from the Brewfile's casks that are in /Applications but were not installed by Homebrew.
apps_without_cask() {
	local casks skip='^$'
	# The Brewfile lists the work casks only with --work.
	[[ "${HOMEBREW_DOTFILES_WORK:-0}" == 1 ]] || skip='ENV\["HOMEBREW_DOTFILES_WORK"\]'
	casks="$(grep -v "$skip" "$HOMEBREW_BUNDLE_FILE" | sed -n 's/^cask "\([^"]*\)".*/\1/p')"
	# shellcheck disable=SC2086 # one argument per cask
	brew info --json=v2 --cask $casks 2>/dev/null | python3 -I -c '
import json, os, sys
try:
    casks = json.load(sys.stdin)["casks"]
except (ValueError, KeyError, TypeError):
    sys.exit(0)
if not isinstance(casks, list):
    sys.exit(0)
apps = []
for cask in casks:
    if cask.get("installed"):
        continue
    for artifact in cask.get("artifacts", []):
        for app in artifact.get("app", []) if isinstance(artifact, dict) else []:
            if isinstance(app, str) and os.path.exists("/Applications/" + app):
                apps.append(cask["token"] + " (" + app + ")")
print(", ".join(apps))
'
}

step_mac_apps() {
	local failed=0
	part install_copyq
	part configure_copyq
	link_file "$REPO_DIR/config/linearmouse/linearmouse.json" "$HOME/Library/Application Support/linearmouse/linearmouse.json"
	part remove_unnatural_scroll_wheels
	printf 'config-file = %s\nbackground-image = %s\n' "$REPO_DIR/config/ghostty/config.ghostty" "$HOME/Pictures/Wallpapers/$GHOSTTY_BACKGROUND" \
		| put_file "$HOME/.config/ghostty/config.ghostty"
	part colima_docker
	launch_agent com.dotfiles.capslock-escape
	launch_agent com.dotfiles.copyq
	note_manual "Allow Accessibility for CopyQ, LinearMouse, Rectangle, Raycast and DockDoor in System Settings > Privacy & Security (see docs/mac-setup.md). CopyQ needs it again after every update."
	note_manual "Turn on 'Launch at login' in LinearMouse, Rectangle, Raycast, DockDoor and Stats (docs/mac-setup.md)."
	note_manual "If a keyboard still sends Caps Lock, set it to Escape in System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys (docs/mac-setup.md)."
	note_manual "Allow LinearMouse and Ghostty to access the Documents folder when macOS asks: their settings are files in this repo (docs/mac-setup.md)."
	return $failed
}

install_copyq() {
	local app=/Applications/CopyQ.app
	if [[ "$(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null)" == "$COPYQ_VERSION" ]]; then
		info "ok: CopyQ $COPYQ_VERSION"
		return 0
	fi
	local suffix sha
	if [[ "$(uname -m)" == arm64 ]]; then suffix=13-m1; sha="$COPYQ_SHA256_ARM64"; else suffix=13; sha="$COPYQ_SHA256_X64"; fi
	[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] install CopyQ $COPYQ_VERSION from its GitHub release"; return 0; }
	local dmg="$RUN_DIR/copyq.dmg" mount
	download_checked "https://github.com/hluk/CopyQ/releases/download/v$COPYQ_VERSION/CopyQ-$COPYQ_VERSION-macos-$suffix.dmg" "$dmg" "$sha" || return 1
	mount="$(hdiutil attach -nobrowse -readonly -noautoopen "$dmg" | awk -F'\t' '/\/Volumes\//{print $NF}')"
	[[ -d "$mount/CopyQ.app" ]] || { warn "CopyQ.app was not in the disk image"; return 1; }
	osascript -e 'quit app "CopyQ"' >/dev/null 2>&1 || true
	run rm -rf "$app"
	run ditto "$mount/CopyQ.app" "$app"
	run hdiutil detach "$mount" -quiet
	# CopyQ is not notarized; its install guide removes the quarantine flag and signs the app locally.
	run xattr -dr com.apple.quarantine "$app" 2>/dev/null || true
	run codesign --force --deep --sign - "$app"
	local prefix
	prefix="$(brew --prefix)" && [[ -n "$prefix" ]] || { warn "Homebrew is missing, so the copyq command was not linked"; return 1; }
	run ln -sf "$app/Contents/MacOS/CopyQ" "$prefix/bin/copyq"
	note_manual "CopyQ was installed or updated: remove and add it again under Privacy & Security > Accessibility."
}

# Option+V shows CopyQ's window, through its "Show/hide main window" global command.
configure_copyq() {
	has copyq || [[ "$DRY_RUN" == 1 ]] || { warn "the copyq command is missing"; return 1; }
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] set CopyQ's global shortcut to Option+V"; return 0; fi
	open -a CopyQ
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
	elif [[ -d /Applications/UnnaturalScrollWheels.app ]]; then
		osascript -e 'quit app "UnnaturalScrollWheels"' >/dev/null 2>&1 || true
		run rm -rf /Applications/UnnaturalScrollWheels.app
	else
		info "ok: UnnaturalScrollWheels is not installed"
		return 0
	fi
	run osascript -e 'tell application "System Events" to delete login item "UnnaturalScrollWheels"' >/dev/null 2>&1 || true
	note_manual "Remove UnnaturalScrollWheels from Privacy & Security > Accessibility; LinearMouse replaces it."
}

# Homebrew's docker CLI finds the compose and buildx plugins through cliPluginsExtraDirs.
colima_docker() {
	has colima || return 0
	local plugins
	plugins="$(brew --prefix)/lib/docker/cli-plugins"
	run python3 - "$HOME/.docker/config.json" "$plugins" <<'PY'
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
	if brew services list 2>/dev/null | grep -q '^colima .*started'; then info "ok: colima runs at login"; else run brew services start colima; fi
}

# launchd reads a job's plist only when the job is loaded, so a changed plist means unloading the old job first.
launch_agent() {
	local label="$1" target="$HOME/Library/LaunchAgents/$1.plist" domain changed=0
	domain="gui/$(id -u)"
	cmp -s "$REPO_DIR/setup/mac/$label.plist" "$target" || changed=1
	put_file "$target" < "$REPO_DIR/setup/mac/$label.plist"
	if launchctl print "$domain/$label" >/dev/null 2>&1; then
		[[ $changed == 0 ]] && { info "ok: $label is loaded"; return 0; }
		run launchctl bootout "$domain/$label" || true
		# bootout returns before launchd has removed the job, and bootstrap fails while it is still there.
		local tries=0
		while [[ "$DRY_RUN" != 1 && $tries -lt 10 ]] && launchctl print "$domain/$label" >/dev/null 2>&1; do sleep 0.5; tries=$((tries + 1)); done
	fi
	run launchctl bootstrap "$domain" "$target" || warn "could not load $label"
}

# dset <domain> <key> <type> <value> [-currentHost]: writes a default when it differs.
dset() {
	local domain="$1" key="$2" type="$3" value="$4" host=() current value_read
	[[ "${5:-}" == -currentHost ]] && host=(-currentHost)
	current="$(defaults ${host[@]+"${host[@]}"} read "$domain" "$key" 2>/dev/null || true)"
	case "$type" in -bool) [[ "$value" == true ]] && value_read=1 || value_read=0 ;; *) value_read="$value" ;; esac
	[[ "$current" == "$value_read" ]] && return 0
	run defaults ${host[@]+"${host[@]}"} write "$domain" "$key" "$type" "$value"
	CHANGED_DEFAULTS=1
}

step_mac_defaults() {
	CHANGED_DEFAULTS=0
	dset NSGlobalDomain KeyRepeat -int 2
	dset NSGlobalDomain InitialKeyRepeat -int 15
	dset com.microsoft.VSCode ApplePressAndHoldEnabled -bool false
	dset NSGlobalDomain AppleShowAllExtensions -bool true
	dset com.apple.finder AppleShowAllFiles -bool true
	dset com.apple.finder ShowPathbar -bool true
	dset com.apple.finder ShowStatusBar -bool true
	dset com.apple.finder _FXSortFoldersFirst -bool true
	dset com.apple.finder FXPreferredViewStyle -string Nlsv
	dset com.apple.finder FXEnableExtensionChangeWarning -bool false
	dset com.apple.desktopservices DSDontWriteNetworkStores -bool true
	dset com.apple.desktopservices DSDontWriteUSBStores -bool true
	dset com.apple.dock autohide -bool true
	dset com.apple.dock show-recents -bool false
	dset com.apple.dock mru-spaces -bool false
	run mkdir -p "$HOME/Pictures/Screenshots"
	dset com.apple.screencapture location -string "$HOME/Pictures/Screenshots"
	dset com.apple.screencapture type -string png
	dset com.apple.AppleMultitouchTrackpad Clicking -bool true
	dset com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
	dset NSGlobalDomain com.apple.mouse.tapBehavior -int 1
	dset NSGlobalDomain com.apple.mouse.tapBehavior -int 1 -currentHost
	if [[ "$CHANGED_DEFAULTS" == 1 ]]; then
		run killall Finder Dock SystemUIServer >/dev/null 2>&1 || true
		note_relogin "key repeat and tap to click"
	else
		info "ok: all defaults already set"
	fi
}
