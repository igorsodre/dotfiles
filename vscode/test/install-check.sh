#!/usr/bin/env bash
# Runs install.sh against a temporary home with a fake `code` command and checks what it did.
# Usage: install-check.sh <vscode-dir> <temp-home>
set -uo pipefail

VSCODE_DIR="$1"
FAKE_HOME="$2"
REPO_DIR="$(dirname "$VSCODE_DIR")"
failed=0

check() {
	if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi
}

rm -rf "$FAKE_HOME"
mkdir -p "$FAKE_HOME/bin"
case "$(uname -s)" in
	Darwin) USER_DIR="$FAKE_HOME/Library/Application Support/Code/User" ;;
	*) USER_DIR="$FAKE_HOME/.config/Code/User" ;;
esac
mkdir -p "$USER_DIR" "$FAKE_HOME/.local/share/nvim/lazy/lsp-zero.nvim"
echo '{"old": true}' > "$USER_DIR/settings.json"

cat > "$FAKE_HOME/bin/code" <<'FAKE'
#!/bin/sh
echo "$@" >> "$HOME/code-calls.log"
FAKE
chmod +x "$FAKE_HOME/bin/code"

settings_before="$(cat "$VSCODE_DIR/settings.json")"
output="$(env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
	HOME="$FAKE_HOME" CODE_BIN="$FAKE_HOME/bin/code" bash "$VSCODE_DIR/install.sh" 2>&1)"
status=$?
echo "$output" | sed 's/^/    | /'

check "install.sh exits with 0 (all good) or 2 (needs attention)" '[[ $status == 0 || $status == 2 ]]'
check "settings.json links to the repo" '[[ "$(readlink "$USER_DIR/settings.json")" == "$VSCODE_DIR/settings.json" ]]'
check "keybindings.json links to the repo" '[[ "$(readlink "$USER_DIR/keybindings.json")" == "$VSCODE_DIR/keybindings.json" ]]'
check "the old settings.json is kept in a dated backup" 'grep -q "\"old\": true" "$USER_DIR"/backup-*/settings.json'
check "the Neovim config links to the repo" '[[ "$(readlink "$FAKE_HOME/.config/nvim")" == "$REPO_DIR/nvim" ]]'
check "old Neovim plugin data is moved aside, not deleted" 'ls -d "$FAKE_HOME"/.local/share/nvim.backup-*/lazy/lsp-zero.nvim >/dev/null 2>&1'
for id in $(grep -v '^#' "$VSCODE_DIR/extensions.txt"); do
	check "extension requested: $id" 'grep -q -- "--install-extension $id" "$FAKE_HOME/code-calls.log"'
done
check "the local Services extension is installed from a VSIX" 'grep -q -- "--install-extension .*jb-services.vsix --force" "$FAKE_HOME/code-calls.log"'
check "manual steps mention Settings Sync and Caps Lock" 'grep -q "Settings Sync: Turn Off" <<<"$output" && grep -q "Caps Lock" <<<"$output"'
check "the repo settings.json is unchanged without bob" '[[ "$(cat "$VSCODE_DIR/settings.json")" == "$settings_before" ]]'

second="$(env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
	HOME="$FAKE_HOME" CODE_BIN="$FAKE_HOME/bin/code" bash "$VSCODE_DIR/install.sh" --skip-extensions 2>&1)"
check "a second run sees the links and makes no new backup" 'grep -q "already linked: $USER_DIR/settings.json" <<<"$second" && [[ $(ls -d "$USER_DIR"/backup-* | wc -l) -eq 1 ]]'

exit $failed
