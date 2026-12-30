#!/usr/bin/env bash
# Runs the macOS settings, GitHub app installs, login apps and Docker steps with stub Mac commands, on Linux or macOS. Nothing on this computer changes.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mac-defaults-check.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }

export WORK STORE="$WORK/store" CALLS="$WORK/calls"
mkdir -p "$WORK/stubs" "$WORK/home" "$STORE" "$WORK/Docker.app"
# Keeps each domain in $STORE/<domain>.plist and answers export, read and write like the real command.
cat > "$WORK/stubs/defaults" <<'PY'
#!/usr/bin/env python3
import os, plistlib, sys
verb, domain, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
if os.environ.get("DEFAULTS_BROKEN"):
    sys.exit(1)
path = os.path.join(os.environ["STORE"], domain + ".plist")
data = {}
if os.path.exists(path):
    with open(path, "rb") as handle:
        data = plistlib.load(handle)
if verb == "export":
    sys.stdout.buffer.write(plistlib.dumps(data))
elif verb == "read":
    if domain.endswith("/Contents/Info"):
        path = domain + ".plist"
        data = plistlib.load(open(path, "rb")) if os.path.exists(path) else {}
    if rest[0] not in data:
        sys.exit(1)
    value = data[rest[0]]
    print(int(value) if isinstance(value, bool) else value)
elif verb == "write":
    if rest[0] == os.environ.get("FAIL_KEY"):
        sys.exit(1)
    with open(os.environ["CALLS"], "a") as handle:
        handle.write("write " + domain + " " + rest[0] + "\n")
    if len(rest) == 2:
        value = plistlib.loads(('<plist version="1.0">' + rest[1] + "</plist>").encode())
    else:
        value = {"-bool": lambda text: text == "true", "-int": int, "-string": str}[rest[1]](rest[2])
    data[rest[0]] = value
    with open(path, "wb") as handle:
        plistlib.dump(data, handle)
PY
for name in killall activateSettings brew colima pgrep pkill open osascript xattr sleep; do
	printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$name" > "$WORK/stubs/$name"
done

cat > "$WORK/stubs/brew" <<'SH'
#!/bin/sh
[ "$1" = --prefix ] && { echo "$WORK/prefix"; exit 0; }
echo "brew $*" >> "$CALLS"
[ "$1 $2" = "services list" ] && printf 'Name Status User File\n%s\n' "$BREW_SERVICE"
exit 0
SH
printf '#!/bin/sh\necho "launchctl $*" >> "$CALLS"\n[ "$FAIL_CMD" != "$1" ]\n' > "$WORK/stubs/launchctl"
printf '#!/bin/sh\necho "pgrep $*" >> "$CALLS"\nexit ${PGREP_STATUS:-0}\n' > "$WORK/stubs/pgrep"
# The fake disk image is mounted at $WORK/Volumes/image and holds App.app.
cat > "$WORK/stubs/hdiutil" <<'SH'
#!/bin/sh
echo "hdiutil $1" >> "$CALLS"
[ "$1" = attach ] && [ "$FAIL_CMD" = hdiutil ] && exit 1
[ "$1" = detach ] || printf '/dev/disk9\tApple_HFS\t%s\n' "$WORK/Volumes/image"
SH
printf '#!/bin/sh\n[ "$FAIL_CMD" = ditto ] && exit 1\ncp -R "$1" "$2"\n' > "$WORK/stubs/ditto"
printf '#!/bin/sh\necho "codesign" >> "$CALLS"\n[ "$FAIL_CMD" != codesign ]\n' > "$WORK/stubs/codesign"
cat > "$WORK/stubs/mv" <<'SH'
#!/bin/sh
case "$FAIL_CMD:$1:$2" in
	mv:*:*.app.new) mkdir -p "$2/half-copied"; exit 1 ;;
	rename:*.app.new:* | aside:*:*.app.old) exit 1 ;;
esac
exec /bin/mv "$@"
SH
printf '#!/bin/sh\ncase "$FAIL_CMD:$*" in rm:*.app.old) exit 1 ;; esac\nexec /bin/rm "$@"\n' > "$WORK/stubs/rm"
chmod +x "$WORK/stubs"/*

# mac_run <commands>: runs them with setup.sh's functions loaded, the stubs first on PATH and an empty call log.
mac_run() {
	: > "$CALLS"
	env -u XDG_STATE_HOME HOME="$WORK/home" PATH="$WORK/stubs:$PATH" REPO_DIR="$REPO_DIR" WORK="$WORK" DOCKER_DESKTOP_APP="${DOCKER_DESKTOP_APP:-$WORK/none}" bash -c '
		set -e -o pipefail
		OS=darwin
		source "$REPO_DIR/setup/lib/core.sh"; source "$REPO_DIR/setup/lib/fonts.sh"; source "$REPO_DIR/setup/steps/mac.sh"
		ACTIVATE_SETTINGS="$WORK/stubs/activateSettings" APPLICATIONS="$WORK/Applications"
		download_checked() { [[ "${FAIL_CMD:-}" != download ]] && : > "$2"; }
		make_run_dir; trap "rm -rf \"\$RUN_DIR\"" EXIT
		'"$1" 2>&1
}
value() { python3 -I -c 'import plistlib, sys
data = plistlib.load(open(sys.argv[1], "rb"))
print(eval(sys.argv[2], {"d": data}))' "$STORE/$1.plist" "$2"; }

python3 -I - "$STORE" <<'PY'
import plistlib, sys
layout = {"InputSourceKind": "Keyboard Layout", "KeyboardLayout ID": 0, "KeyboardLayout Name": "U.S."}
off = {"enabled": True, "value": {"type": "standard", "parameters": [1, 2, 3]}}
for domain, data in {
    "NSGlobalDomain": {"AppleInterfaceStyleSwitchesAutomatically": True},
    "com.apple.symbolichotkeys": {"AppleSymbolicHotKeys": {"999": off, "60": off}},
    "com.apple.HIToolbox": {"AppleEnabledInputSources": [layout], "AppleCurrentKeyboardLayoutInputSourceID": "x"},
    "com.apple.dock": {"persistent-apps": [{"tile-type": "file-tile"}], "tilesize": 64},
}.items():
    with open(f"{sys.argv[1]}/{domain}.plist", "wb") as handle:
        plistlib.dump(data, handle)
PY

mac_run 'DRY_RUN=1; step_mac_defaults' > "$WORK/dry"
check "a dry run writes nothing" '[[ ! -s "$CALLS" ]] && grep -q "dry-run. defaults write com.apple.dock tilesize" "$WORK/dry" && grep -q "dry-run. killall -KILL Dock" "$WORK/dry"'

mac_run step_mac_defaults > "$WORK/first"
check "the first run writes settings and restarts the Dock" 'grep -q "^write com.apple.dock tilesize" "$CALLS" && grep -q "^killall -KILL Dock" "$CALLS" && ! grep -q failed "$WORK/first"'
check "new keyboard shortcuts are loaded" 'grep -q "^activateSettings -u" "$CALLS"'
check "both screenshot folder keys are written" 'grep -qx "write com.apple.screencapture location" "$CALLS" && grep -qx "write com.apple.screencapture location-screenshot" "$CALLS"'
check "the trackpad is not touched" '! grep -iE "trackpad|tapBehavior" "$CALLS"'
check "the Dock is empty, small and never shows" '[[ "$(value com.apple.dock "d[\"persistent-apps\"] == [] and d[\"persistent-others\"] == [] and d[\"tilesize\"] == 16 and d[\"autohide\"] and d[\"autohide-delay\"] == 1000")" == True ]]'
check "shortcuts that are not in the repo are kept" '[[ "$(value com.apple.symbolichotkeys "d[\"AppleSymbolicHotKeys\"][\"999\"][\"enabled\"]")" == True ]]'
check "shortcuts in the repo replace the current ones" '[[ "$(value com.apple.symbolichotkeys "d[\"AppleSymbolicHotKeys\"][\"60\"][\"enabled\"]")" == False ]]'
check "keyboard layouts are added after the current ones" '[[ "$(value com.apple.HIToolbox "[s[\"KeyboardLayout Name\"] for s in d[\"AppleEnabledInputSources\"]]")" == "['"'U.S.', 'Brazilian-ABNT2', 'USInternational-PC', 'ABC'"']" ]]'

check "dark mode does not switch automatically" '[[ "$(value NSGlobalDomain "d[\"AppleInterfaceStyleSwitchesAutomatically\"] is False and d[\"AppleInterfaceStyle\"] == \"Dark\"")" == True ]]'
check "macOS leaves a double click on a title bar to Rectangle" '[[ "$(value NSGlobalDomain "d[\"AppleActionOnDoubleClick\"]")" == None ]]'
check "the input menu is shown" '[[ "$(value com.apple.TextInputMenu "d[\"visible\"]")" == True ]]'

BACKUPS="$WORK/home/.local/state/dotfiles"
check "the old Dock settings are saved before the first change" 'python3 -I -c "import plistlib, sys; data = plistlib.load(open(sys.argv[1], \"rb\")); sys.exit(data != {\"persistent-apps\": [{\"tile-type\": \"file-tile\"}], \"tilesize\": 64})" "$BACKUPS"/com.apple.dock.backup-*.plist'
mac_run 'step_mac_defaults; cat "$RUN_DIR/manual"' > "$WORK/notes"
check "the summary says when DockDoor or Flameshot is missing" 'grep -q "DockDoor, which" "$WORK/notes" && grep -q "but Flameshot is not installed" "$WORK/notes"'
check "the saved settings are private" '[[ -z "$(find "$BACKUPS" -name "*.backup-*.plist" -perm -040)" ]]'
backups_before="$(ls "$BACKUPS")"

mac_run step_mac_defaults > "$WORK/second"
check "a second run saves no settings" '[[ "$(ls "$BACKUPS")" == "$backups_before" ]]'
check "a second run changes nothing" '[[ ! -s "$CALLS" ]] && grep -q "ok: all defaults already set" "$WORK/second"'

DEFAULTS_BROKEN=1 mac_run 'apply_defaults com.apple.symbolichotkeys' > "$WORK/broken"
check "settings that cannot be read are an error, and nothing is written" '[[ ! -s "$CALLS" ]] && grep -q "could not apply the settings" "$WORK/broken"'

mac_run 'app_settings com.knollsoft.Rectangle Rectangle' > /dev/null
check "a running app is restarted when its settings changed" 'grep -qx "pkill -U $(id -u) -x Rectangle" "$CALLS" && grep -qx "open -g -a Rectangle" "$CALLS"'
mac_run 'app_settings com.knollsoft.Rectangle Rectangle' > /dev/null
check "an app is left alone when its settings are the same" '[[ ! -s "$CALLS" ]]'

rm "$STORE/com.apple.dock.plist" "$STORE/com.apple.symbolichotkeys.plist"
FAIL_KEY=autohide mac_run 'set +e; run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a failed setting in a file does not stop the others, and the step fails" 'grep -q "^write com.apple.dock tilesize" "$CALLS" && grep -q "^write com.apple.symbolichotkeys" "$CALLS" && grep -q "^killall" "$CALLS" && grep -q "FAILED mac-defaults" "$WORK/partial"'
FAIL_KEY=autohide mac_run 'set +e; run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a run where the only change fails does not say that all is set" '[[ ! -s "$CALLS" ]] && ! grep -q "already set" "$WORK/partial"'
rm "$STORE/NSGlobalDomain.plist" "$STORE/com.apple.finder.plist" "$STORE/com.apple.dock.plist"
FAIL_KEY=AppleInterfaceStyle mac_run 'set +e; run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a failed setting in the script does not stop the others, and the step fails" 'grep -q "^write com.apple.finder ShowPathbar" "$CALLS" && grep -q "^write com.apple.dock tilesize" "$CALLS" && grep -q "could not write NSGlobalDomain AppleInterfaceStyle" "$WORK/partial" && grep -q "FAILED mac-defaults" "$WORK/partial"'
rm "$STORE/com.knollsoft.Rectangle.plist"
FAIL_KEY=launchOnLogin mac_run 'part app_settings com.knollsoft.Rectangle Rectangle; echo "failed=${failed:-0}"' > "$WORK/partial"
check "an app with one failed setting is restarted, and the step fails" 'grep -q "^pkill -U [0-9]* -x Rectangle" "$CALLS" && grep -q "failed=1" "$WORK/partial"'

mac_run open_rectangle > /dev/null
check "Rectangle is not opened again while it runs" '! grep -q "^open" "$CALLS"'
PGREP_STATUS=1 mac_run open_rectangle > /dev/null
check "only this user's apps count as running" 'grep -q "^pgrep -U $(id -u) " "$CALLS"'
check "Rectangle is opened when it does not run" 'grep -q "^open -g -a Rectangle" "$CALLS"'

# app_plist <app> <short version> [bundle version]
app_plist() { mkdir -p "$1/Contents" && python3 -I -c 'import plistlib, sys
keys = dict(zip(["CFBundleShortVersionString", "CFBundleVersion"], sys.argv[2:]))
plistlib.dump(keys, open(sys.argv[1] + "/Contents/Info.plist", "wb"))' "$@"; }
INSTALL='install_dmg_app App 17.0.0 url sha'
app_plist "$WORK/Volumes/image/App.app" 17.0 17.0.0
app_plist "$WORK/Applications/App.app" 16.0 16.0.0
export PGREP_STATUS=1
for command in ditto codesign mv aside rename; do
	FAIL_CMD=$command mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
	check "when $command fails, the old app stays and the disk image is ejected" 'grep -q "failed=1" "$WORK/install" && grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist" && grep -q "hdiutil detach" "$CALLS" && [[ "$(ls -A "$WORK/Applications")" == App.app ]]'
done
FAIL_CMD=hdiutil mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
check "a disk image that does not open is reported" 'grep -q "failed=1" "$WORK/install" && grep -q "could not open the disk image" "$WORK/install"'
PGREP_STATUS=0 mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
check "an app that does not quit is kept" 'grep -q "failed=1" "$WORK/install" && grep -q "still running" "$WORK/install" && grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist"'
FAIL_CMD=download mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
check "when the download fails, the old app stays and nothing is opened" 'grep -q "failed=1" "$WORK/install" && grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist" && [[ ! -s "$CALLS" ]]'
mv "$WORK/Applications/App.app" "$WORK/Applications/.App.app.old"
FAIL_CMD=download mac_run "part $INSTALL" > /dev/null
check "an app left under its temporary name by an interrupted run is put back" 'grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist"'
mac_run "$INSTALL" > /dev/null
check "the next run signs the new app, quits the old one and installs the new one" 'grep -q "^osascript -e quit app \"App\"" "$CALLS" && grep -q "^xattr -dr com.apple.quarantine" "$CALLS" && grep -q codesign "$CALLS" && grep -q 17.0.0 "$WORK/Applications/App.app/Contents/Info.plist" && [[ ! -e "$WORK/Applications/.App.app.old" ]]'
mkdir "$WORK/Applications/.App.app.old" "$WORK/Applications/.App.app.new"
mac_run "$INSTALL" > "$WORK/install"
check "an app with the version only in CFBundleVersion (CopyQ) is not installed again" '[[ ! -s "$CALLS" && "$(ls -A "$WORK/Applications")" == App.app ]] && grep -q "ok: App 17.0.0" "$WORK/install"'
mkdir "$WORK/Applications/.App.app.old"
FAIL_CMD="rm" mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
check "an old copy that cannot be deleted is only a warning" 'grep -q "could not delete" "$WORK/install" && grep -q "failed=0" "$WORK/install"'
rmdir "$WORK/Applications/.App.app.old"
app_plist "$WORK/Applications/App.app" 17.0.0
mac_run "$INSTALL" > "$WORK/install"
check "an app without CFBundleVersion (qBittorrent) is not installed again" '[[ ! -s "$CALLS" ]] && grep -q "ok: App 17.0.0" "$WORK/install"'
app_plist "$WORK/Applications/App.app" 17.0 17.0.1
mac_run "$INSTALL" > "$WORK/install"
check "a newer app is kept" '[[ ! -s "$CALLS" ]] && grep -q "ok: App 17.0.1" "$WORK/install"'
app_plist "$WORK/Applications/App.app" 9.10.0 4000
mac_run "$INSTALL" > "$WORK/install"
check "a build number does not count as a version" 'grep -q 17.0.0 "$WORK/Applications/App.app/Contents/Info.plist"'
newer() { mac_run "version_at_least '$1' '$2' && echo yes || echo no"; }
check "versions are compared as numbers" '[[ "$(newer 17.0 17.0.0) $(newer 5.10.0 5.9.0) $(newer 5.9.0 5.10.0) $(newer 17.0.0-beta 16.0.0) $(newer "" 1.0)" == "yes yes no yes no" ]]'
unset PGREP_STATUS

mkdir "$WORK/Applications/UnnaturalScrollWheels.app"
mac_run 'brew() { return 1; }; DRY_RUN=1; remove_unnatural_scroll_wheels' > "$WORK/wheels"
check "a dry run does not quit or remove UnnaturalScrollWheels" '[[ ! -s "$CALLS" && -d "$WORK/Applications/UnnaturalScrollWheels.app" ]] && grep -q "dry-run. osascript" "$WORK/wheels"'
mac_run 'brew() { return 1; }; remove_unnatural_scroll_wheels' > /dev/null
check "UnnaturalScrollWheels is quit and removed" 'grep -q "^osascript" "$CALLS" && [[ ! -e "$WORK/Applications/UnnaturalScrollWheels.app" ]]'

app_plist "$WORK/Applications/CopyQ.app" 17.0 17.0.0
mac_run install_copyq > /dev/null
check "a missing copyq command is linked without a new install" '[[ "$(readlink "$WORK/prefix/bin/copyq")" == "$WORK/Applications/CopyQ.app/Contents/MacOS/CopyQ" ]]'

mac_run 'launch_agent com.dotfiles.login-apps; launch_agent com.dotfiles.capslock-escape; : > "$CALLS"; launch_agent com.dotfiles.login-apps; launch_agent com.dotfiles.capslock-escape' > /dev/null
check "login apps that do not run are opened again on a rerun" 'grep -q "^launchctl kickstart gui/[0-9]*/com.dotfiles.login-apps" "$CALLS" && ! grep -q "kickstart.*capslock" "$CALLS"'
mac_run "PGREP_STATUS=1 python3 -I -c 'import plistlib, subprocess, sys; subprocess.run(plistlib.load(open(sys.argv[1], \"rb\"))[\"ProgramArguments\"])' '$REPO_DIR/setup/mac/com.dotfiles.login-apps.plist'" > /dev/null
check "the login job opens each app by path, unless this user runs it" 'grep -qx "pgrep -U $(id -u) -xiq Hidden Bar" "$CALLS" && grep -qx "open -g /Applications/Hidden Bar.app" "$CALLS" && ! grep -q "^open -g -a" "$CALLS"'
rm "$WORK/home/Library/LaunchAgents/com.dotfiles.login-apps.plist"
FAIL_CMD=bootstrap mac_run 'failed=0; part launch_agent com.dotfiles.login-apps; echo failed=$failed' > "$WORK/job"
check "a login job that does not load is a failure" 'grep -q "could not load com.dotfiles.login-apps" "$WORK/job" && grep -q "failed=1" "$WORK/job"'

OLD_COPYQ_JOB="$WORK/home/Library/LaunchAgents/com.dotfiles.copyq.plist"
mac_run 'failed=0; part remove_old_copyq_job; echo failed=$failed' > "$WORK/job"
check "without the old CopyQ job there is nothing to remove" '[[ ! -s "$CALLS" ]] && grep -q "failed=0" "$WORK/job"'
: > "$OLD_COPYQ_JOB"
mac_run 'DRY_RUN=1; remove_old_copyq_job' > "$WORK/job"
check "a dry run prints the commands and keeps the old CopyQ job" 'grep -q "dry-run. launchctl bootout" "$WORK/job" && grep -q "dry-run. rm -f" "$WORK/job" && [[ ! -s "$CALLS" && -e "$OLD_COPYQ_JOB" ]]'
# Only the removal is tested here, and configure_copyq would run the real copyq.
OTHER_PARTS_REPLACED='for name in install_copyq configure_copyq install_flameshot install_qbittorrent link_file remove_unnatural_scroll_wheels colima_docker app_settings open_rectangle; do
	eval "$name() { :; }"
done; put_file() { cat > /dev/null; }'
mac_run "$OTHER_PARTS_REPLACED; step_mac_apps" > /dev/null
check "the mac-apps step unloads and deletes the old CopyQ job" 'grep -qx "launchctl bootout gui/[0-9]*/com.dotfiles.copyq" "$CALLS" && [[ ! -e "$OLD_COPYQ_JOB" ]]'
rm -f "$WORK/home/Library/LaunchAgents/com.dotfiles.login-apps.plist"
check "the mac-apps step fails when a login job does not load" '! FAIL_CMD=bootstrap mac_run "$OTHER_PARTS_REPLACED; step_mac_apps" > /dev/null'
: > "$OLD_COPYQ_JOB"
FAIL_CMD=bootout mac_run 'failed=0; part remove_old_copyq_job; echo failed=$failed' > "$WORK/job"
check "an old CopyQ job that is not loaded is deleted too" 'grep -q "failed=0" "$WORK/job" && [[ ! -e "$OLD_COPYQ_JOB" ]]'

DOCKER_DESKTOP_APP="$WORK/Docker.app" mac_run colima_docker > "$WORK/docker"
check "Docker Desktop is left alone" '[[ "$(cat "$CALLS")" == "brew services list" && ! -e "$WORK/home/.docker" ]] && grep -q "Docker Desktop is installed" "$WORK/docker"'
DOCKER_DESKTOP_APP="$WORK/Docker.app" BREW_SERVICE="colima started me file" mac_run 'colima_docker; cat "$RUN_DIR/manual"' > "$WORK/docker"
check "Colima running next to Docker Desktop is reported" 'grep -q "brew services stop colima" "$WORK/docker" && [[ "$(cat "$CALLS")" == "brew services list" ]]'
mac_run colima_docker > /dev/null
check "Colima is started without Docker Desktop" 'grep -qx "brew services restart colima" "$CALLS"'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
