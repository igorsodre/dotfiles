#!/usr/bin/env bash
# Tests the VS Code + Neovim config without touching your real VS Code or Neovim data.
# Usage: vscode/test.sh [--quick]   (--quick skips the install.sh run and the keystroke suite)
set -euo pipefail

VSCODE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$VSCODE_DIR")"
TEST_DIR="$VSCODE_DIR/test"
CACHE_DIR="${DOTFILES_TEST_CACHE:-$HOME/.cache/dotfiles-vscode-test}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-vscode-test.XXXXXX")"
QUICK=0
[[ "${1:-}" == "--quick" ]] && QUICK=1
FAILED=()

cleanup() { [[ -n "${KEEP_WORK_DIR:-}" ]] || rm -rf "$WORK_DIR"; }
trap cleanup EXIT

case "$(uname -s)" in
	Darwin)
		OS=darwin
		CODE_APP="/Applications/Visual Studio Code.app/Contents"
		CODE_EXE="${CODE_EXE:-$CODE_APP/MacOS/Code}"
		[[ -x "$CODE_EXE" ]] || CODE_EXE="$CODE_APP/MacOS/Electron"
		CODE_CLI="${CODE_CLI:-$CODE_APP/Resources/app/bin/code}"
		;;
	Linux)
		OS=linux
		CODE_EXE="${CODE_EXE:-/usr/share/code/code}"
		CODE_CLI="${CODE_CLI:-$(command -v code || true)}"
		;;
esac
CODE_CLI="$(command -v "$CODE_CLI" || true)"
if [[ -n "${VSCODE_IPC_HOOK_CLI:-}" ]]; then
	echo "Run this in a normal terminal: in a VS Code remote window, 'code' ignores --extensions-dir and would change your real extensions." >&2
	exit 1
fi
[[ -n "$CODE_CLI" ]] || { echo "VS Code's 'code' command was not found. Install VS Code, or set CODE_CLI." >&2; exit 1; }
# bob's nvim-bin/nvim is a proxy that reads bob's files from XDG_DATA_HOME, which the tests replace, so use the real binary.
source "$VSCODE_DIR/bob-dir.sh"
BOB_DIR="$(bob_dir)"
BOB_NVIM=""
[[ -r "$BOB_DIR/used" ]] && BOB_NVIM="$BOB_DIR/$(tr -d '[:space:]' < "$BOB_DIR/used")/bin/nvim"
if [[ -z "${NVIM_BIN:-}" ]]; then
	if [[ -n "$BOB_NVIM" && -x "$BOB_NVIM" ]]; then NVIM_BIN="$BOB_NVIM"; else NVIM_BIN="$(command -v nvim || true)"; fi
fi
NVIM_BIN="$(command -v "$NVIM_BIN" || true)"
[[ -n "$NVIM_BIN" ]] || { echo "Neovim was not found. Run vscode/install.sh, or set NVIM_BIN." >&2; exit 1; }

stage() { printf '\n== %s\n' "$1"; }
fail() { FAILED+=("$1"); printf 'FAIL %s\n' "$1"; }

export XDG_CONFIG_HOME="$WORK_DIR/config"
export XDG_DATA_HOME="$CACHE_DIR/nvim-data"
export XDG_STATE_HOME="$WORK_DIR/nvim-state"
export XDG_CACHE_HOME="$CACHE_DIR/nvim-cache"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$CACHE_DIR/extensions"
ln -s "$REPO_DIR/nvim" "$XDG_CONFIG_HOME/nvim"

stage "Static checks"
node "$TEST_DIR/static.mjs" "$VSCODE_DIR" || fail "static checks"

stage "Services extension unit tests"
node --test "$TEST_DIR/unit/" || fail "unit tests"

stage "Neovim ($NVIM_BIN)"
nvim_version="$({ "$NVIM_BIN" --version 2>/dev/null || true; } | sed -nE '1s/^NVIM v?([0-9.]+).*/\1/p')"
pinned_version="$(tr -d '[:space:]' < "$REPO_DIR/nvim/.nvim-version")"
[[ "$nvim_version" == "$pinned_version" ]] || echo "warn Neovim $nvim_version is not the pinned $pinned_version"
"$NVIM_BIN" --headless "+Lazy! restore" +qa >"$WORK_DIR/lazy-restore.log" 2>&1 || { cat "$WORK_DIR/lazy-restore.log"; fail "Lazy restore (log printed above)"; }
echo "Building the syntax parsers (without a network this can take about two minutes)"
"$NVIM_BIN" --headless "+Lazy! build nvim-treesitter" +qa >"$WORK_DIR/parsers.log" 2>&1 || true
if grep -q "not built" "$WORK_DIR/parsers.log"; then echo "warn the syntax parsers were not built, so some checks are skipped: $(grep -m1 "not built" "$WORK_DIR/parsers.log")"; fi
startup_status=0
startup_output="$("$NVIM_BIN" --headless +qa 2>&1)" || startup_status=$?
if [[ -n "$startup_output" || "$startup_status" != 0 ]]; then fail "Neovim startup (exit $startup_status): $startup_output"; else echo "ok   Neovim starts without printing anything"; fi
"$NVIM_BIN" --headless -c "luafile $TEST_DIR/nvim/check.lua" -c "cquit 1" -- "$TEST_DIR/fixtures/monorepo/packages/shared/src/sample.ts" 2>&1 || fail "Neovim checks"

stage "Fixture monorepo"
FIXTURE="$WORK_DIR/monorepo"
cp -R "$TEST_DIR/fixtures/monorepo" "$FIXTURE"
git -C "$FIXTURE" init -q
git -C "$FIXTURE" add .
git -C "$FIXTURE" -c user.email=test@example.com -c user.name=test -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm fixture
echo "ok"

stage "VS Code extensions (cached in $CACHE_DIR/extensions)"
EXTENSIONS_DIR="$CACHE_DIR/extensions"
EXPECTED=()
INSTALLED="$("$CODE_CLI" --extensions-dir "$EXTENSIONS_DIR" --list-extensions 2>/dev/null || true)"
# An extension that left extensions.txt must leave the cache too, or the tests run with it. VS Code keeps the ones others need.
while IFS= read -r id; do
	[[ -z "$id" || "$id" == sodre.jb-services ]] && continue
	grep -qix "$id" "$VSCODE_DIR/extensions.txt" || "$CODE_CLI" --extensions-dir "$EXTENSIONS_DIR" --uninstall-extension "$id" >/dev/null 2>&1 || true
done <<<"$INSTALLED"
INSTALLED="$("$CODE_CLI" --extensions-dir "$EXTENSIONS_DIR" --list-extensions 2>/dev/null || true)"
while IFS= read -r id; do
	[[ -z "$id" || "$id" == \#* ]] && continue
	EXPECTED+=("$id")
	if ! grep -qix "$id" <<<"$INSTALLED"; then
		"$CODE_CLI" --extensions-dir "$EXTENSIONS_DIR" --install-extension "$id" >/dev/null || fail "install $id"
	fi
done < "$VSCODE_DIR/extensions.txt"
python3 -I "$VSCODE_DIR/extension/pack.py" "$VSCODE_DIR/extension/jb-services" "$WORK_DIR/jb-services.vsix"
"$CODE_CLI" --extensions-dir "$EXTENSIONS_DIR" --install-extension "$WORK_DIR/jb-services.vsix" --force >/dev/null || fail "install local Services extension"
echo "ok (${#EXPECTED[@]} from extensions.txt + jb-services)"

prepare_user_dir() {
	local user_dir="$1/User"
	mkdir -p "$user_dir"
	python3 -I - "$VSCODE_DIR/settings.json" "$WORK_DIR/settings-under-test.json" "$OS" "$NVIM_BIN" <<'PY'
import json, sys
source, target, os_name, nvim = sys.argv[1:5]
with open(source, encoding="utf-8") as handle:
    settings = json.load(handle)
settings.update({
    "security.workspace.trust.enabled": False,
    "extensions.autoUpdate": False,
    "extensions.autoCheckUpdates": False,
    "update.mode": "none",
    "workbench.tips.enabled": False,
    "workbench.welcomePage.walkthroughs.openOnInstall": False,
    f"vscode-neovim.neovimExecutablePaths.{os_name}": nvim,
})
with open(target, "w", encoding="utf-8") as handle:
    json.dump(settings, handle, indent="\t")
PY
	ln -sf "$WORK_DIR/settings-under-test.json" "$user_dir/settings.json"
	cp "$VSCODE_DIR/keybindings.json" "$user_dir/keybindings.json"
}

run_code() {
	PATH="$TEST_DIR/bin:$PATH" "$CODE_EXE" --user-data-dir "$1" --extensions-dir "$EXTENSIONS_DIR" \
		--disable-gpu --skip-welcome --skip-release-notes --disable-workspace-trust --new-window "${@:2}"
}

stage "VS Code host suite"
prepare_user_dir "$WORK_DIR/ud-host"
export HOST_RESULT_FILE="$WORK_DIR/host-results.json" WORK_DIR REPO_SETTINGS="$VSCODE_DIR/settings.json"
export USER_SETTINGS_FILE="$WORK_DIR/ud-host/User/settings.json"
EXPECTED_EXTENSIONS="$(IFS=,; echo "${EXPECTED[*]}")"
export EXPECTED_EXTENSIONS
run_code "$WORK_DIR/ud-host" --extensionDevelopmentPath="$TEST_DIR/host" --extensionTestsPath="$TEST_DIR/host/suite.js" "$FIXTURE" >"$WORK_DIR/host-code.log" 2>&1 || true
node "$TEST_DIR/report.mjs" "$HOST_RESULT_FILE" || fail "VS Code host suite"

if [[ "$QUICK" == 0 ]]; then
	stage "Keystroke suite"
	prepare_user_dir "$WORK_DIR/ud-keys"
	git -C "$FIXTURE" checkout -q -- . && git -C "$FIXTURE" clean -qfdx -e .vscode
	KEYS_RESULT_FILE="$WORK_DIR/keys-results.json" OS="$OS" CODE_EXE="$CODE_EXE" EXTENSIONS_DIR="$EXTENSIONS_DIR" \
		USER_DIR="$WORK_DIR/ud-keys" FIXTURE="$FIXTURE" TEST_DIR="$TEST_DIR" \
		node "$TEST_DIR/keys/run.mjs" || true
	node "$TEST_DIR/report.mjs" "$WORK_DIR/keys-results.json" || fail "keystroke suite"

	stage "install.sh in a temporary home"
	bash "$TEST_DIR/install-check.sh" "$VSCODE_DIR" "$WORK_DIR/install-home" || fail "install.sh check"
fi

echo
if (( ${#FAILED[@]} )); then
	echo "FAILED: ${FAILED[*]}"
	echo "Logs kept in $WORK_DIR"
	KEEP_WORK_DIR=1
	exit 1
fi
echo "All tests passed."
