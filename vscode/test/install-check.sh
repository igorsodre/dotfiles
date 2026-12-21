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
for fake in sudo bob pacman brew; do
	printf '#!/bin/sh\necho "%s $*" >> "$HOME/root-calls.log"\n' "$fake" > "$FAKE_HOME/bin/$fake"
done
mkdir -p "$FAKE_HOME/root-bin"
printf '#!/bin/sh\necho 0\n' > "$FAKE_HOME/root-bin/id"
chmod +x "$FAKE_HOME"/bin/* "$FAKE_HOME/root-bin/id"
TODO_TREE_RG_PRESENT=0
[[ -x /usr/local/bin/rg ]] && TODO_TREE_RG_PRESENT=1

settings_before="$(cat "$VSCODE_DIR/settings.json")"
output="$(env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
	HOME="$FAKE_HOME" PATH="$FAKE_HOME/bin:$PATH" CODE_BIN="$FAKE_HOME/bin/code" bash "$VSCODE_DIR/install.sh" 2>&1)"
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
check "it installs bob's pinned Neovim when bob has none" 'grep -qx "bob use $(tr -d "[:space:]" < "$REPO_DIR/nvim/.nvim-version")" "$FAKE_HOME/root-calls.log"'
if ! command -v rg >/dev/null 2>&1; then
	:
elif [[ "$TODO_TREE_RG_PRESENT" == 1 ]]; then
	check "it leaves an existing /usr/local/bin/rg alone" '! grep -q "ln -sfn" "$FAKE_HOME/root-calls.log"'
else
	check "it links /usr/local/bin/rg for Todo Tree with sudo" 'grep -qx "sudo ln -sfn $(command -v rg) /usr/local/bin/rg" "$FAKE_HOME/root-calls.log"'
fi
check "the repo settings.json is unchanged without bob" '[[ "$(cat "$VSCODE_DIR/settings.json")" == "$settings_before" ]]'

calls_before="$(cat "$FAKE_HOME/root-calls.log" 2>/dev/null)"
second="$(env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
	HOME="$FAKE_HOME" PATH="$FAKE_HOME/bin:$PATH" CODE_BIN="$FAKE_HOME/bin/code" bash "$VSCODE_DIR/install.sh" --skip-extensions --no-install 2>&1)"
check "--no-install runs no sudo, bob, pacman or brew" '[[ "$(cat "$FAKE_HOME/root-calls.log" 2>/dev/null)" == "$calls_before" ]]'
as_root="$(env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
	HOME="$FAKE_HOME" PATH="$FAKE_HOME/root-bin:$FAKE_HOME/bin:$PATH" CODE_BIN="$FAKE_HOME/bin/code" bash "$VSCODE_DIR/install.sh" 2>&1)"
root_status=$?
check "it refuses to run as root" '[[ $root_status == 1 ]] && grep -q "without sudo" <<<"$as_root"'
check "a second run sees the links and makes no new backup" 'grep -q "already linked: $USER_DIR/settings.json" <<<"$second" && [[ $(ls -d "$USER_DIR"/backup-* | wc -l) -eq 1 ]]'

exit $failed
