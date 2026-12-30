#!/usr/bin/env bash
# Checks the macOS config files and the setup scripts without a Mac. A check whose tool is missing prints "skip".
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }
skip() { echo "skip $1 ($2 is not installed)"; }

if command -v ruby >/dev/null; then
	check "Brewfile is valid Ruby" 'ruby -c "$REPO_DIR/setup/Brewfile" >/dev/null'
else skip "Brewfile is valid Ruby" ruby; fi
check "the Brewfile reads only HOMEBREW_ variables, the only ones brew passes on" '! grep -oE "ENV\\[\"[A-Z_]+" "$REPO_DIR/setup/Brewfile" | grep -v "ENV\\[\"HOMEBREW_"'
WORK_PACKAGES="slack figma zoom drawio openconnect"
if command -v ruby >/dev/null; then
	packages() { HOMEBREW_DOTFILES_WORK="$1" ruby -e 'def tap(*) end; def brew(name, *) puts name end; def cask(name, *) puts name end; load ARGV[0]' "$REPO_DIR/setup/Brewfile"; }
	for package in $WORK_PACKAGES; do
		check "$package is in the Brewfile only with --work" '! packages 0 | grep -qx "$package" && packages 1 | grep -qx "$package"'
	done
else skip "the work apps are in the Brewfile only with --work" ruby; fi

for plist in "$REPO_DIR"/setup/mac/*.plist "$REPO_DIR"/setup/mac/defaults/*.plist; do
	if command -v python3 >/dev/null; then
		check "${plist##*/} parses" 'python3 -c "import plistlib, sys; plistlib.load(open(sys.argv[1], \"rb\"))" "$plist"'
	else skip "${plist##*/} parses" python3; fi
done

check "the settings files have no user folder, email or token" '! grep -rniE "/Users/|/home/|@[a-z]|token" "$REPO_DIR/setup/mac"'

check "Rectangle's welcome window, which resets its shortcuts, is skipped" 'grep -A1 "<key>wasWelcomeDisplayed</key>" "$REPO_DIR/setup/mac/defaults/com.knollsoft.Rectangle.plist" | grep -q "<true/>"'
check "Ghostty starts at login, because its new window shortcut needs it" 'grep -q "<string>Ghostty</string>" "$REPO_DIR/setup/mac/com.dotfiles.login-apps.plist"'

if command -v uvx >/dev/null; then
	check "linearmouse.json matches its schema" 'uvx -q check-jsonschema --schemafile "$(python3 -c "import json, sys; print(json.load(open(sys.argv[1]))[\"\$schema\"])" "$REPO_DIR/config/linearmouse/linearmouse.json")" "$REPO_DIR/config/linearmouse/linearmouse.json" >/dev/null'
else skip "linearmouse.json matches its schema" uvx; fi

if command -v ghostty >/dev/null; then
	check "Ghostty config is valid" 'ghostty +validate-config --config-file="$REPO_DIR/config/ghostty/config.ghostty"'
else skip "Ghostty config is valid" ghostty; fi

if command -v shellcheck >/dev/null; then
	check "shellcheck finds no warnings" '(cd "$REPO_DIR" && shellcheck -s bash -x -S warning setup.sh setup/lib/*.sh setup/steps/*.sh \
		&& shellcheck -s bash -x -S warning -e SC2034 setup/test/*.sh)'
else skip "shellcheck finds no warnings" shellcheck; fi

echo "$FAILS failed"
[[ $FAILS == 0 ]]
