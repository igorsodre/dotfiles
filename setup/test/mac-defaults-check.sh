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
SH
printf '#!/bin/sh\necho "launchctl $*" >> "$CALLS"\n[ "$FAIL_CMD" != "$1" ]\n' > "$WORK/stubs/launchctl"
printf '#!/bin/sh\necho "pgrep $*" >> "$CALLS"\nexit ${PGREP_STATUS:-0}\n' > "$WORK/stubs/pgrep"
# The fake disk image holds $WORK/image/App.app.
cat > "$WORK/stubs/hdiutil" <<'SH'
#!/bin/sh
echo "hdiutil $1" >> "$CALLS"
[ "$1" = detach ] || printf '/dev/disk9\tApple_HFS\t%s\n' "$WORK/Volumes/image"
SH
printf '#!/bin/sh\n[ "$FAIL_CMD" = ditto ] && exit 1\ncp -R "$1" "$2"\n' > "$WORK/stubs/ditto"
printf '#!/bin/sh\necho "codesign" >> "$CALLS"\n[ "$FAIL_CMD" != codesign ]\n' > "$WORK/stubs/codesign"
chmod +x "$WORK/stubs"/*

# mac_run <commands>: runs them with setup.sh's functions loaded, the stubs first on PATH and an empty call log.
mac_run() {
	: > "$CALLS"
	env HOME="$WORK/home" PATH="$WORK/stubs:$PATH" REPO_DIR="$REPO_DIR" WORK="$WORK" DOCKER_DESKTOP_APP="${DOCKER_DESKTOP_APP:-$WORK/none}" bash -c '
		set -e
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
check "a dry run writes nothing" '[[ ! -s "$CALLS" ]] && grep -q "dry-run. defaults write com.apple.dock tilesize" "$WORK/dry"'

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

mac_run step_mac_defaults > "$WORK/second"
check "a second run changes nothing" '[[ ! -s "$CALLS" ]] && grep -q "ok: all defaults already set" "$WORK/second"'

DEFAULTS_BROKEN=1 mac_run 'apply_defaults com.apple.symbolichotkeys' > "$WORK/broken"
check "settings that cannot be read are an error, and nothing is written" '[[ ! -s "$CALLS" ]] && grep -q "could not apply the settings" "$WORK/broken"'

mac_run 'app_settings com.knollsoft.Rectangle Rectangle' > /dev/null
check "a running app is restarted when its settings changed" 'grep -qx "pkill -x Rectangle" "$CALLS" && grep -qx "open -g -a Rectangle" "$CALLS"'
mac_run 'app_settings com.knollsoft.Rectangle Rectangle' > /dev/null
check "an app is left alone when its settings are the same" '[[ ! -s "$CALLS" ]]'

rm "$STORE/com.apple.dock.plist" "$STORE/com.apple.symbolichotkeys.plist"
FAIL_KEY=autohide mac_run 'run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a failed setting in a file does not stop the others, and the step fails" 'grep -q "^write com.apple.dock tilesize" "$CALLS" && grep -q "^write com.apple.symbolichotkeys" "$CALLS" && grep -q "^killall" "$CALLS" && grep -q "FAILED mac-defaults" "$WORK/partial"'
FAIL_KEY=autohide mac_run 'run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a run where the only change fails does not say that all is set" '[[ ! -s "$CALLS" ]] && ! grep -q "already set" "$WORK/partial"'
rm "$STORE/NSGlobalDomain.plist" "$STORE/com.apple.finder.plist" "$STORE/com.apple.dock.plist"
FAIL_KEY=AppleInterfaceStyle mac_run 'run_step mac-defaults; echo "${STEP_RESULTS[*]}"' > "$WORK/partial"
check "a failed setting in the script does not stop the others, and the step fails" 'grep -q "^write com.apple.finder ShowPathbar" "$CALLS" && grep -q "^write com.apple.dock tilesize" "$CALLS" && grep -q "could not write NSGlobalDomain AppleInterfaceStyle" "$WORK/partial" && grep -q "FAILED mac-defaults" "$WORK/partial"'
rm "$STORE/com.knollsoft.Rectangle.plist"
FAIL_KEY=launchOnLogin mac_run 'part app_settings com.knollsoft.Rectangle Rectangle; echo "failed=${failed:-0}"' > "$WORK/partial"
check "an app with one failed setting is restarted, and the step fails" 'grep -q "^pkill -x Rectangle" "$CALLS" && grep -q "failed=1" "$WORK/partial"'

mac_run open_rectangle > /dev/null
check "Rectangle is not opened again while it runs" '! grep -q "^open" "$CALLS"'
PGREP_STATUS=1 mac_run open_rectangle > /dev/null
check "Rectangle is opened when it does not run" 'grep -q "^open -g -a Rectangle" "$CALLS"'

# app_plist <app> <short version> [bundle version]
app_plist() { mkdir -p "$1/Contents" && python3 -I -c 'import plistlib, sys
keys = dict(zip(["CFBundleShortVersionString", "CFBundleVersion"], sys.argv[2:]))
plistlib.dump(keys, open(sys.argv[1] + "/Contents/Info.plist", "wb"))' "$@"; }
INSTALL='install_dmg_app App 17.0.0 url sha'
app_plist "$WORK/Volumes/image/App.app" 17.0 17.0.0
app_plist "$WORK/Applications/App.app" 16.0 16.0.0
for command in ditto codesign; do
	FAIL_CMD=$command mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
	check "when $command fails, the old app stays and the disk image is ejected" 'grep -q "failed=1" "$WORK/install" && grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist" && grep -q "hdiutil detach" "$CALLS"'
done
FAIL_CMD=download mac_run "failed=0; part $INSTALL; echo failed=\$failed" > "$WORK/install"
check "when the download fails, the old app stays and nothing is opened" 'grep -q "failed=1" "$WORK/install" && grep -q 16.0.0 "$WORK/Applications/App.app/Contents/Info.plist" && [[ ! -s "$CALLS" ]]'
mac_run "$INSTALL" > /dev/null
check "the next run signs and installs the new app" 'grep -q codesign "$CALLS" && grep -q 17.0.0 "$WORK/Applications/App.app/Contents/Info.plist"'
mac_run "$INSTALL" > "$WORK/install"
check "an app with the version only in CFBundleVersion (CopyQ) is not installed again" '[[ ! -s "$CALLS" ]] && grep -q "ok: App 17.0.0" "$WORK/install"'
app_plist "$WORK/Applications/App.app" 17.0.0
mac_run "$INSTALL" > "$WORK/install"
check "an app without CFBundleVersion (qBittorrent) is not installed again" '[[ ! -s "$CALLS" ]] && grep -q "ok: App 17.0.0" "$WORK/install"'

app_plist "$WORK/Applications/CopyQ.app" 17.0 17.0.0
mac_run install_copyq > /dev/null
check "a missing copyq command is linked without a new install" '[[ "$(readlink "$WORK/prefix/bin/copyq")" == "$WORK/Applications/CopyQ.app/Contents/MacOS/CopyQ" ]]'

mac_run 'launch_agent com.dotfiles.login-apps; launch_agent com.dotfiles.capslock-escape; : > "$CALLS"; launch_agent com.dotfiles.login-apps; launch_agent com.dotfiles.capslock-escape' > /dev/null
check "login apps that do not run are opened again on a rerun" 'grep -q "^launchctl kickstart gui/[0-9]*/com.dotfiles.login-apps" "$CALLS" && ! grep -q "kickstart.*capslock" "$CALLS"'

OLD_COPYQ_JOB="$WORK/home/Library/LaunchAgents/com.dotfiles.copyq.plist"
mac_run 'failed=0; part remove_old_copyq_job; echo failed=$failed' > "$WORK/job"
check "without the old CopyQ job there is nothing to remove" '[[ ! -s "$CALLS" ]] && grep -q "failed=0" "$WORK/job"'
: > "$OLD_COPYQ_JOB"
mac_run 'DRY_RUN=1; remove_old_copyq_job' > /dev/null
check "a dry run keeps the old CopyQ job" '[[ ! -s "$CALLS" && -e "$OLD_COPYQ_JOB" ]]'
# The other parts are replaced, because they use the real copyq and /Applications.
mac_run 'for name in install_copyq configure_copyq install_flameshot install_qbittorrent link_file remove_unnatural_scroll_wheels put_file colima_docker app_settings open_rectangle launch_agent; do
	eval "$name() { :; }"
done; step_mac_apps' > /dev/null
check "the mac-apps step unloads and deletes the old CopyQ job" 'grep -qx "launchctl bootout gui/[0-9]*/com.dotfiles.copyq" "$CALLS" && [[ ! -e "$OLD_COPYQ_JOB" ]]'
: > "$OLD_COPYQ_JOB"
FAIL_CMD=bootout mac_run 'failed=0; part remove_old_copyq_job; echo failed=$failed' > "$WORK/job"
check "an old CopyQ job that is not loaded is deleted too" 'grep -q "failed=0" "$WORK/job" && [[ ! -e "$OLD_COPYQ_JOB" ]]'

DOCKER_DESKTOP_APP="$WORK/Docker.app" mac_run colima_docker > "$WORK/docker"
check "Docker Desktop is left alone" '[[ ! -s "$CALLS" && ! -e "$WORK/home/.docker" ]] && grep -q "Docker Desktop is installed" "$WORK/docker"'
mac_run colima_docker > /dev/null
check "Colima is started without Docker Desktop" 'grep -qx "brew services restart colima" "$CALLS"'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
