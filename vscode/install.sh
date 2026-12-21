#!/usr/bin/env bash
# Links this repo's VS Code and Neovim config into place on Linux or macOS.
# Usage: vscode/install.sh [--skip-extensions] [--no-install]
# Run it as your own user. It calls sudo only for pacman and the ripgrep link.
set -euo pipefail

if [[ "$(id -u)" == 0 ]]; then
	echo "Run this script as your own user, without sudo. It asks for your password when it needs root." >&2
	exit 1
fi

VSCODE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$VSCODE_DIR")"
NVIM_REPO_DIR="$REPO_DIR/nvim"
STAMP="$(date +%Y%m%d-%H%M%S)"
SKIP_EXTENSIONS=0
INSTALL_PACKAGES=1
for arg in "$@"; do
	case "$arg" in
		--skip-extensions) SKIP_EXTENSIONS=1 ;;
		--no-install) INSTALL_PACKAGES=0 ;;
		*) echo "Unknown option: $arg" >&2; exit 1 ;;
	esac
done

case "$(uname -s)" in
	Darwin) OS=darwin; USER_DIR="$HOME/Library/Application Support/Code/User" ;;
	Linux) OS=linux; USER_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User" ;;
	*) echo "Unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac
NVIM_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
NVIM_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
BOB_NVIM="${XDG_DATA_HOME:-$HOME/.local/share}/bob/nvim-bin/nvim"
PINNED_NVIM="$(tr -d '[:space:]' < "$NVIM_REPO_DIR/.nvim-version")"
CODE_BIN="${CODE_BIN:-code}"
TODO_TREE_RG="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("todo-tree.ripgrep.ripgrep", ""))' "$VSCODE_DIR/settings.json" 2>/dev/null || true)"
TODO_TREE_RG="${TODO_TREE_RG:-/usr/local/bin/rg}"

PROBLEMS=()
problem() { PROBLEMS+=("$1"); }
info() { printf '  %s\n' "$1"; }

link_into_place() {
	local source="$1" target="$2" backup_dir="$3"
	if [[ -L "$target" && "$(readlink "$target")" == "$source" ]]; then
		info "already linked: $target"
		return
	fi
	if [[ -e "$target" || -L "$target" ]]; then
		mkdir -p "$backup_dir"
		mv "$target" "$backup_dir/"
		info "backed up $target to $backup_dir/"
	fi
	mkdir -p "$(dirname "$target")"
	ln -s "$source" "$target"
	info "linked $target -> $source"
}

install_vscode_files() {
	echo "VS Code settings"
	local backup="$USER_DIR/backup-$STAMP"
	link_into_place "$VSCODE_DIR/settings.json" "$USER_DIR/settings.json" "$backup"
	link_into_place "$VSCODE_DIR/keybindings.json" "$USER_DIR/keybindings.json" "$backup"
}

install_extensions() {
	echo "VS Code extensions"
	if ! command -v "$CODE_BIN" >/dev/null 2>&1; then
		problem "The 'code' command is missing. macOS: open VS Code, run 'Shell Command: Install code command in PATH', then run this script again."
		return
	fi
	local id
	while IFS= read -r id; do
		[[ -z "$id" || "$id" == \#* ]] && continue
		"$CODE_BIN" --install-extension "$id" >/dev/null 2>&1 && info "ok: $id" || problem "Could not install extension $id (run: $CODE_BIN --install-extension $id)"
	done < "$VSCODE_DIR/extensions.txt"
	local vsix_dir
	vsix_dir="$(mktemp -d)"
	if ! python3 -I "$VSCODE_DIR/extension/pack.py" "$VSCODE_DIR/extension/jb-services" "$vsix_dir/jb-services.vsix"; then
		problem "Could not pack the local Services extension. Run: python3 $VSCODE_DIR/extension/pack.py $VSCODE_DIR/extension/jb-services /tmp/jb-services.vsix"
	elif "$CODE_BIN" --install-extension "$vsix_dir/jb-services.vsix" --force >/dev/null 2>&1; then
		info "ok: sodre.jb-services (local)"
	else
		problem "Could not install the local Services extension. Run this script again; if it fails, run: $CODE_BIN --install-extension <the .vsix that pack.py writes>"
	fi
	rm -rf "$vsix_dir"
}

# A VS Code started from the Dock or a desktop menu does not see bob's PATH entry, so the path goes into settings.json.
# This edits the repo file; commit the change so the other machine keeps its own value.
set_nvim_path_setting() {
	python3 -I - "$VSCODE_DIR/settings.json" "vscode-neovim.neovimExecutablePaths.$OS" "$BOB_NVIM" <<'PY' || problem "Could not set vscode-neovim.neovimExecutablePaths.$OS in $VSCODE_DIR/settings.json (is it valid JSON without comments?). Set it to $BOB_NVIM in VS Code's settings."
import json, sys
path, key, value = sys.argv[1:4]
with open(path, encoding="utf-8") as handle:
    settings = json.load(handle)
if settings.get(key) != value:
    settings[key] = value
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(json.dumps(settings, indent="\t", ensure_ascii=False) + "\n")
    print(f"  set {key} = {value} in {path} (commit this change)")
PY
}

install_nvim() {
	echo "Neovim"
	if [[ -d "$NVIM_DATA_DIR/lazy/lsp-zero.nvim" ]]; then
		mv "$NVIM_DATA_DIR" "$NVIM_DATA_DIR.backup-$STAMP"
		info "moved the old plugin data to $NVIM_DATA_DIR.backup-$STAMP"
	fi
	link_into_place "$NVIM_REPO_DIR" "$NVIM_CONFIG_DIR" "$NVIM_CONFIG_DIR.backup-$STAMP"
}

nvim_version_of() {
	{ "$1" --version 2>/dev/null || true; } | sed -nE '1s/^NVIM v?([0-9.]+).*/\1/p'
}

check_nvim() {
	echo "Neovim check"
	local bob_install="sudo pacman -S bob"
	[[ "$OS" == darwin ]] && bob_install="brew install bob"
	local nvim_bin=""
	if [[ -x "$BOB_NVIM" ]]; then
		nvim_bin="$BOB_NVIM"
	elif ! command -v bob >/dev/null 2>&1; then
		problem "bob (Neovim version manager) is missing. Install it: $bob_install && bob use $PINNED_NVIM"
	else
		problem "bob has no Neovim yet. Run: bob use $PINNED_NVIM"
	fi
	if [[ -z "$nvim_bin" ]] && command -v nvim >/dev/null 2>&1; then
		nvim_bin="$(command -v nvim)"
		info "using $nvim_bin until bob is set up"
	fi
	if [[ -z "$nvim_bin" ]]; then
		problem "No Neovim found. Install bob as above, then: bob use $PINNED_NVIM"
		return
	fi
	local version
	version="$(nvim_version_of "$nvim_bin")"
	if [[ -z "$version" ]]; then
		problem "$nvim_bin --version fails. Run: bob use $PINNED_NVIM"
		return
	fi
	[[ "$nvim_bin" == "$BOB_NVIM" ]] && set_nvim_path_setting
	if [[ "$version" != "$PINNED_NVIM" ]]; then
		problem "Neovim $version is not the pinned $PINNED_NVIM. Run: bob use $PINNED_NVIM"
	fi
	"$nvim_bin" --headless "+Lazy! restore" +qa >/dev/null 2>&1 || problem "Plugin restore failed. Open nvim and run :Lazy restore, then :checkhealth lazy"
	local startup
	startup="$("$nvim_bin" --headless -c 'lua io.stdout:write(vim.v.errmsg)' +qa 2>&1 || true)"
	if [[ -n "$startup" ]]; then
		problem "Neovim prints errors on startup: $startup  Fix: open nvim, run :Lazy restore and :checkhealth. If a plugin broke, pin it in $NVIM_REPO_DIR/lazy-lock.json."
	else
		info "nvim $version starts without errors"
	fi
}

# Each line: command|what needs it|pacman package|Homebrew package ("clt" = Apple's Command Line Tools)
REQUIRED_TOOLS=(
	"git|lazy.nvim, to download the Neovim plugins|git|clt"
	"python3|this script, to pack the Services extension|python|clt"
	"cc|tree-sitter, to build the syntax parsers|base-devel|clt"
	"node|the language servers in terminal Neovim|nodejs|node"
	"npm|Mason, to install the TypeScript, ESLint and JSON language servers|npm|node"
	"curl|Mason and bob, to download tools|curl|curl"
	"unzip|Mason, to unpack some language servers|unzip|unzip"
	"fd|file search in terminal Neovim|fd|fd"
	"rg|text search in terminal Neovim and Todo Tree in VS Code|ripgrep|ripgrep"
	"tree-sitter|the treesitter parsers in terminal Neovim|tree-sitter-cli|tree-sitter-cli"
	"bob|installing the pinned Neovim|bob|bob"
)

has_chrome() {
	if [[ "$OS" == darwin ]]; then
		[[ -d "/Applications/Google Chrome.app" ]]
	else
		command -v google-chrome-stable >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1 || command -v google-chrome >/dev/null 2>&1
	fi
}

# /usr/bin/git and friends exist on every Mac, but they only open an installer until the Command Line Tools are installed.
has_tool() {
	local name="$1" mac_package="$2"
	if [[ "$OS" == darwin && "$mac_package" == clt ]]; then
		xcode-select -p >/dev/null 2>&1
	else
		command -v "$name" >/dev/null 2>&1
	fi
}

missing_packages() {
	local line name purpose arch_package mac_package
	for line in "${REQUIRED_TOOLS[@]}"; do
		IFS='|' read -r name purpose arch_package mac_package <<<"$line"
		has_tool "$name" "$mac_package" && continue
		if [[ "$OS" == darwin ]]; then
			[[ "$mac_package" == clt ]] || echo "$mac_package"
		else
			echo "$arch_package"
		fi
	done | sort -u
}

install_packages() {
	echo "Installing missing tools"
	local packages=()
	local package
	while IFS= read -r package; do
		[[ -n "$package" ]] && packages+=("$package")
	done < <(missing_packages)
	if [[ "$OS" == darwin ]]; then
		if ! xcode-select -p >/dev/null 2>&1; then
			xcode-select --install >/dev/null 2>&1 || true
			info "macOS opened the Command Line Tools installer. Finish it, then run this script again."
		fi
		if ! command -v brew >/dev/null 2>&1; then
			info "Homebrew is missing, so nothing else can be installed. See https://brew.sh"
			return
		fi
		(( ${#packages[@]} )) && { brew install "${packages[@]}" || info "brew install failed (see above)"; }
		has_chrome || brew install --cask google-chrome || info "brew install --cask google-chrome failed (see above)"
	elif command -v pacman >/dev/null 2>&1; then
		has_chrome || packages+=(chromium)
		if (( ${#packages[@]} )); then
			info "sudo pacman -S --needed ${packages[*]}"
			sudo pacman -S --needed "${packages[@]}" || info "pacman failed (see above)"
		fi
	else
		info "No pacman or Homebrew found. Install the tools listed under Needs attention by hand."
	fi
	if command -v bob >/dev/null 2>&1 && [[ -z "$(nvim_version_of "$BOB_NVIM")" ]]; then
		info "bob use $PINNED_NVIM"
		bob use "$PINNED_NVIM" || info "bob use $PINNED_NVIM failed (see above)"
	fi
	if [[ ! -x "$TODO_TREE_RG" ]] && command -v rg >/dev/null 2>&1; then
		info "linking $TODO_TREE_RG to $(command -v rg) for Todo Tree (sudo)"
		sudo mkdir -p "$(dirname "$TODO_TREE_RG")" && sudo ln -sfn "$(command -v rg)" "$TODO_TREE_RG" || info "could not create $TODO_TREE_RG"
	fi
}

check_tools() {
	echo "Other tools"
	local line name purpose arch_package mac_package
	for line in "${REQUIRED_TOOLS[@]}"; do
		IFS='|' read -r name purpose arch_package mac_package <<<"$line"
		if has_tool "$name" "$mac_package"; then
			info "ok: $name"
		elif [[ "$OS" == darwin && "$mac_package" == clt ]]; then
			problem "$name is missing (needed by $purpose): xcode-select --install"
		elif [[ "$OS" == darwin ]]; then
			problem "$name is missing (needed by $purpose): brew install $mac_package"
		else
			problem "$name is missing (needed by $purpose): sudo pacman -S $arch_package"
		fi
	done
	# Todo Tree cannot find the ripgrep that ships inside VS Code, so settings.json points it at this path on both systems.
	if [[ ! -x "$TODO_TREE_RG" ]]; then
		if command -v rg >/dev/null 2>&1; then
			problem "Todo Tree needs ripgrep at $TODO_TREE_RG: sudo mkdir -p $(dirname "$TODO_TREE_RG") && sudo ln -sfn $(command -v rg) $TODO_TREE_RG"
		else
			problem "Todo Tree needs ripgrep at $TODO_TREE_RG. Install ripgrep first (see above), then run this script again."
		fi
	else
		info "ok: ripgrep for Todo Tree at $TODO_TREE_RG"
	fi
	if [[ "$OS" == linux && "${XDG_CURRENT_DESKTOP:-}" == *KDE* ]] && ! grep -Eqs 'caps:(escape|swapescape)' "${XDG_CONFIG_HOME:-$HOME/.config}/kxkbrc"; then
		problem "Caps Lock is not set to Escape yet (see Manual steps above)."
	fi
}

check_browser() {
	echo "Browser for React debugging"
	if [[ "$OS" == darwin ]]; then
		[[ -d "/Applications/Google Chrome.app" ]] && info "Google Chrome found" || problem "Google Chrome is missing; VS Code's debugger needs it for the Vite apps: brew install --cask google-chrome"
	else
		if command -v google-chrome-stable >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1 || command -v google-chrome >/dev/null 2>&1; then
			info "Chrome/Chromium found"
		else
			problem "Chrome/Chromium is missing; VS Code's debugger needs it for the Vite apps: sudo pacman -S chromium"
		fi
	fi
}

print_manual_steps() {
	cat <<STEPS

Manual steps (once per machine)
  1. Turn off Settings Sync in VS Code: Command Palette > "Settings Sync: Turn Off". This repo owns the settings now.
STEPS
	if [[ "$OS" == darwin ]]; then
		cat <<'STEPS'
  2. Caps Lock as Escape: System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys.
     Pick each keyboard in the "Select keyboard" list (built-in and the Brazilian one) and set Caps Lock to Escape.
  3. Key repeat for hjkl in VS Code:
       defaults write com.microsoft.VSCode ApplePressAndHoldEnabled -bool false
     Then restart VS Code.
STEPS
	else
		cat <<'STEPS'
  2. Caps Lock as Escape (KDE): System Settings > Keyboard > Key Bindings > "Caps Lock behavior" > "Make Caps Lock an additional Esc".
     Or from a shell: kwriteconfig6 --file kxkbrc --group Layout --key Options caps:escape   (then log out and back in)
STEPS
	fi
}

if [[ "$INSTALL_PACKAGES" == 1 ]]; then install_packages; fi
install_vscode_files
if [[ "$SKIP_EXTENSIONS" == 0 ]]; then install_extensions; fi
install_nvim
check_nvim
check_tools
check_browser
print_manual_steps

if (( ${#PROBLEMS[@]} )); then
	echo
	echo "Needs attention:"
	for item in "${PROBLEMS[@]}"; do echo "  - $item"; done
	exit 2
fi
echo
echo "All checks passed."
