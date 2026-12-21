#!/usr/bin/env bash
# Links this repo's VS Code and Neovim config into place on Linux or macOS.
# Usage: vscode/install.sh [--skip-extensions] [--no-install]
# Run it as your own user. It calls sudo only for the package manager and the ripgrep link.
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
FONT_FAMILIES=("FiraCode Nerd Font Propo" "FiraCode Nerd Font")
FONT_REPO_DIR="$REPO_DIR/f/FiraCodeNerdFont"
if [[ "$OS" == darwin ]]; then
	FONT_DIR="$HOME/Library/Fonts"
else
	FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/FiraCodeNerdFont"
fi
NVIM_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
NVIM_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
source "$VSCODE_DIR/bob-dir.sh"
BOB_DIR="$(bob_dir)"
BOB_NVIM="$BOB_DIR/nvim-bin/nvim"
PINNED_NVIM="$(tr -d '[:space:]' < "$NVIM_REPO_DIR/.nvim-version")"
CODE_BIN="${CODE_BIN:-code}"
if [[ -z "${TODO_TREE_RG:-}" ]]; then
	TODO_TREE_RG="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("todo-tree.ripgrep.ripgrep", ""))' "$VSCODE_DIR/settings.json" 2>/dev/null || true)"
	TODO_TREE_RG="${TODO_TREE_RG:-/usr/local/bin/rg}"
fi
OS_RELEASE_FILE="${OS_RELEASE_FILE:-/etc/os-release}"

LOCAL_BIN="$HOME/.local/bin"
CARGO_BIN="$HOME/.cargo/bin"
ORIGINAL_PATH="$PATH"
PATH="$LOCAL_BIN:$CARGO_BIN:$PATH"

SUDO=sudo
if ! command -v sudo >/dev/null 2>&1 && command -v doas >/dev/null 2>&1; then
	SUDO=doas
fi

TMP_DIR="$(mktemp -d)"
STAGED_FILE=""
trap 'rm -rf "$TMP_DIR"; [[ -z "$STAGED_FILE" ]] || rm -f "$STAGED_FILE"' EXIT

# nvim-treesitter's pinned commit needs tree-sitter-cli 0.26.1 or later.
TREE_SITTER_MIN=0.26.1
TREE_SITTER_VERSION=0.26.9
TREE_SITTER_GLIBC=2.39
TREE_SITTER_SHA256_X64=9ce82137caa65864e7ca8b869fd391cef88c9bd2a01c4371b9c4dd26c2585efb
TREE_SITTER_SHA256_ARM64=c8feeb32115958cb44442ca4d68f6d66cf7605dbd65681e62342181ebdd6db3b
BOB_VERSION=4.3.0
BOB_GLIBC_X64=2.38
BOB_GLIBC_ARM64=2.39
BOB_SHA256_X64=5c8fa75c47d53062d121284be6fe0c6ede37ad722722170411b0056b991b62e0
BOB_SHA256_ARM64=63d541d4f2d68d6e68e9ff61e5c995c699fe9392ac6105efdb9a41a87e421c2d

TREE_SITTER_FAILURE=""
BOB_FAILURE=""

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
	local id ids=() args=()
	while IFS= read -r id; do
		[[ -z "$id" || "$id" == \#* ]] && continue
		ids+=("$id")
		args+=(--install-extension "$id")
	done < "$VSCODE_DIR/extensions.txt"
	if (( ${#ids[@]} )); then
		if "$CODE_BIN" "${args[@]}" >/dev/null 2>&1; then
			info "ok: ${#ids[@]} extensions from extensions.txt"
		else
			for id in "${ids[@]}"; do
				"$CODE_BIN" --install-extension "$id" >/dev/null 2>&1 && info "ok: $id" || problem "Could not install extension $id (run: $CODE_BIN --install-extension $id)"
			done
		fi
	fi
	if ! python3 -I "$VSCODE_DIR/extension/pack.py" "$VSCODE_DIR/extension/jb-services" "$TMP_DIR/jb-services.vsix"; then
		problem "Could not pack the local Services extension. Run: python3 $VSCODE_DIR/extension/pack.py $VSCODE_DIR/extension/jb-services /tmp/jb-services.vsix"
	elif "$CODE_BIN" --install-extension "$TMP_DIR/jb-services.vsix" --force >/dev/null 2>&1; then
		info "ok: sodre.jb-services (local)"
	else
		problem "Could not install the local Services extension. Run this script again; if it fails, run: $CODE_BIN --install-extension <the .vsix that pack.py writes>"
	fi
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

has_font() {
	local families name
	if [[ "$OS" == linux ]] && command -v fc-list >/dev/null 2>&1; then
		families="$(fc-list : family 2>/dev/null || true)"
		for name in "${FONT_FAMILIES[@]}"; do
			grep -E "(^|,)$name(,|\$)" <<<"$families" >/dev/null || return 1
		done
	elif [[ "$OS" == linux ]]; then
		ls "$FONT_DIR"/FiraCodeNerdFontPropo-*.ttf >/dev/null 2>&1
	else
		ls "$FONT_DIR"/FiraCodeNerdFontPropo-*.ttf >/dev/null 2>&1 || ls /Library/Fonts/FiraCodeNerdFontPropo-*.ttf >/dev/null 2>&1
	fi
}

install_font() {
	echo "Font"
	if has_font; then
		info "ok: FiraCode Nerd Font"
	elif ! ls "$FONT_REPO_DIR"/*.ttf >/dev/null 2>&1; then
		problem "FiraCode Nerd Font is missing, and so is its folder in this repo ($FONT_REPO_DIR). Restore the folder with git, then run this script again."
	elif [[ "$INSTALL_PACKAGES" == 1 ]] && mkdir -p "$FONT_DIR" && cp "$FONT_REPO_DIR"/*.ttf "$FONT_DIR/"; then
		if command -v fc-cache >/dev/null 2>&1; then fc-cache -f "$FONT_DIR" || true; fi
		info "copied FiraCode Nerd Font to $FONT_DIR. Restart VS Code to use it."
	else
		problem "FiraCode Nerd Font, which settings.json uses, is missing: mkdir -p '$FONT_DIR' && cp '$FONT_REPO_DIR'/*.ttf '$FONT_DIR/'"
	fi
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
	local nvim_bin=""
	if [[ -x "$BOB_NVIM" ]]; then
		nvim_bin="$BOB_NVIM"
	elif ! bob_neovim_runs_here; then
		info "bob's Neovim needs glibc, so this system uses its own Neovim package"
	elif has_tool bob -; then
		problem "bob has no Neovim yet. Run: bob use $PINNED_NVIM"
	else
		problem "The pinned Neovim is missing. Install bob (see its item in this list), then run: bob use $PINNED_NVIM"
	fi
	if [[ -z "$nvim_bin" ]] && command -v nvim >/dev/null 2>&1; then
		nvim_bin="$(command -v nvim)"
		info "using $nvim_bin"
	fi
	if [[ -z "$nvim_bin" ]]; then
		bob_neovim_runs_here || problem "Neovim is missing. Install it with your package manager, then run this script again."
		return
	fi
	local version
	version="$(nvim_version_of "$nvim_bin")"
	if [[ -z "$version" ]]; then
		problem "$nvim_bin --version fails. Reinstall Neovim ${PINNED_NVIM}, then run this script again."
		return
	fi
	[[ "$nvim_bin" == "$BOB_NVIM" ]] && set_nvim_path_setting
	if [[ "$version" != "$PINNED_NVIM" ]]; then
		if bob_neovim_runs_here; then
			problem "Neovim $version is not the pinned $PINNED_NVIM. Run: bob use $PINNED_NVIM"
		else
			info "Neovim $version is not the pinned $PINNED_NVIM"
		fi
	fi
	"$nvim_bin" --headless "+Lazy! restore" +qa >/dev/null 2>&1 || problem "Plugin restore failed. Open nvim and run :Lazy restore, then :checkhealth lazy"
	build_parsers "$nvim_bin"
	local startup
	startup="$("$nvim_bin" --headless -c 'lua io.stdout:write(vim.v.errmsg)' +qa 2>&1 || true)"
	if [[ -n "$startup" ]]; then
		problem "Neovim prints errors on startup: $startup  Fix: open nvim, run :Lazy restore and :checkhealth. If a plugin broke, pin it in $NVIM_REPO_DIR/lazy-lock.json."
	else
		info "nvim $version starts without errors"
	fi
}

# lazy.nvim runs a plugin's build step only when it installs or updates the plugin.
build_parsers() {
	has_tool tree-sitter - || return 0
	local output
	output="$("$1" --headless "+Lazy! build nvim-treesitter" +qa 2>&1 || echo "not built")"
	if [[ "$output" == *"not built"* ]] || ! ls "$NVIM_DATA_DIR"/site/parser/*.so >/dev/null 2>&1; then
		problem "The treesitter parsers were not built. Run: $1 --headless '+Lazy! build nvim-treesitter' +qa"
	fi
}

os_release_field() {
	[[ -r "$OS_RELEASE_FILE" ]] || return 0
	sed -nE "s/^$1=[\"']?([^\"']*)[\"']?\$/\\1/p" "$OS_RELEASE_FILE" | head -n 1
}

detect_package_manager() {
	if [[ "$OS" == darwin ]]; then
		echo brew
		return
	fi
	local word
	for word in $(os_release_field ID) $(os_release_field ID_LIKE); do
		case "$word" in
			arch | manjaro | endeavouros | cachyos) echo pacman; return ;;
			debian | ubuntu | linuxmint | pop) echo apt; return ;;
			fedora | rhel | centos | rocky | almalinux) echo dnf; return ;;
			opensuse* | suse | sles) echo zypper; return ;;
			alpine) echo apk; return ;;
		esac
	done
	local manager
	for manager in pacman apt-get dnf zypper apk; do
		command -v "$manager" >/dev/null 2>&1 && { echo "${manager%-get}"; return; }
	done
	echo none
}

has_os_id() {
	[[ " $(os_release_field ID) $(os_release_field ID_LIKE) " == *" $1 "* ]]
}

glibc_version() {
	{ getconf GNU_LIBC_VERSION 2>/dev/null || true; } | sed -nE 's/^glibc ([0-9.]+).*/\1/p'
}

bob_neovim_runs_here() {
	[[ "$OS" == darwin || -n "$(glibc_version)" ]]
}

install_command() {
	case "$1" in
		pacman) echo "$SUDO pacman -S --needed" ;;
		apt) echo "$SUDO apt-get install -y" ;;
		dnf) echo "$SUDO dnf install -y" ;;
		zypper) echo "$SUDO zypper --non-interactive install" ;;
		apk) echo "$SUDO apk add" ;;
		brew) echo "brew install" ;;
	esac
}

# Each line: command|what needs it|pacman|apt|dnf|zypper|apk|Homebrew package.
# "-" means the manager has no package (or only old ones), so the script downloads the tool into ~/.local/bin.
# "clt" means Apple's Command Line Tools.
REQUIRED_TOOLS=(
	"git|lazy.nvim, to download the Neovim plugins|git|git|git|git|git|clt"
	"python3|this script, to pack the Services extension|python|python3|python3|python3|python3|clt"
	"cc|tree-sitter, to build the syntax parsers|base-devel|build-essential|gcc|gcc|build-base|clt"
	"node|the language servers in terminal Neovim|nodejs|nodejs|nodejs|nodejs-default|nodejs|node"
	"npm|Mason, to install the TypeScript, ESLint and JSON language servers|npm|npm|npm|npm-default|npm|node"
	"curl|Mason and bob, to download tools|curl|curl|curl|curl|curl|curl"
	"unzip|Mason, to unpack some language servers|unzip|unzip|unzip|unzip|unzip|unzip"
	"fd|file search in terminal Neovim|fd|fd-find|fd-find|fd|fd|fd"
	"rg|text search in terminal Neovim and Todo Tree in VS Code|ripgrep|ripgrep|ripgrep|ripgrep|ripgrep|ripgrep"
	"tree-sitter|the treesitter parsers in terminal Neovim|tree-sitter-cli|-|tree-sitter-cli|tree-sitter|tree-sitter-cli|tree-sitter-cli"
	"bob|installing the pinned Neovim|bob|-|-|-|-|bob"
)

package_for() {
	local line="$1" manager="$2" name purpose pacman apt dnf zypper apk brew
	IFS='|' read -r name purpose pacman apt dnf zypper apk brew <<<"$line"
	case "$manager" in
		pacman) echo "$pacman" ;;
		apt) echo "$apt" ;;
		dnf) echo "$dnf" ;;
		zypper) echo "$zypper" ;;
		apk) echo "$apk" ;;
		brew) echo "$brew" ;;
		*) echo - ;;
	esac
}

chromium_package() {
	case "$PACKAGE_MANAGER" in
		apt) if has_os_id ubuntu && ! has_os_id linuxmint; then echo chromium-browser; else echo chromium; fi ;;
		none | brew) echo - ;;
		*) echo chromium ;;
	esac
}

version_at_least() {
	local IFS=.
	local -a have=($1) need=($2)
	local i
	for i in 0 1 2; do
		(( 10#${have[i]:-0} > 10#${need[i]:-0} )) && return 0
		(( 10#${have[i]:-0} < 10#${need[i]:-0} )) && return 1
	done
	return 0
}

tree_sitter_version() {
	{ tree-sitter --version 2>/dev/null || true; } | sed -nE '1s/^tree-sitter ([0-9.]+).*/\1/p'
}

has_chrome() {
	if [[ "$OS" == darwin ]]; then
		[[ -d "/Applications/Google Chrome.app" ]]
	else
		local name
		for name in google-chrome-stable google-chrome chromium chromium-browser; do
			command -v "$name" >/dev/null 2>&1 && return 0
		done
		return 1
	fi
}

# /usr/bin/git and friends exist on every Mac, but they only open an installer until the Command Line Tools are installed.
has_tool() {
	local name="$1" mac_package="$2"
	if [[ "$OS" == darwin && "$mac_package" == clt ]]; then
		xcode-select -p >/dev/null 2>&1
	elif [[ "$name" == tree-sitter ]]; then
		local version
		version="$(tree_sitter_version)"
		[[ -n "$version" ]] && version_at_least "$version" "$TREE_SITTER_MIN"
	elif [[ "$name" == bob ]]; then
		bob --version >/dev/null 2>&1
	else
		command -v "$name" >/dev/null 2>&1
	fi
}

missing_packages() {
	local line name package
	bob_neovim_runs_here || command -v nvim >/dev/null 2>&1 || echo neovim
	for line in "${REQUIRED_TOOLS[@]}"; do
		name="${line%%|*}"
		package="$(package_for "$line" "$PACKAGE_MANAGER")"
		[[ "$package" == - || "$package" == clt ]] && continue
		if [[ "$name" == rg && "$OS" == linux && ! -x "$TODO_TREE_RG" ]]; then
			safe_rg_source >/dev/null && continue
		elif has_tool "$name" "$(package_for "$line" brew)"; then
			continue
		fi
		[[ "$name" == tree-sitter && "$OS" == linux ]] && command -v tree-sitter >/dev/null 2>&1 && continue
		[[ "$name" == fd ]] && command -v fdfind >/dev/null 2>&1 && continue
		echo "$package"
	done | sort -u
}

machine_arch() {
	case "$(uname -m)" in
		x86_64 | amd64) echo x64 ;;
		aarch64 | arm64) echo arm64 ;;
		*) echo other ;;
	esac
}

# download_blocker <glibc version>: prints why a release binary cannot run here, or nothing.
download_blocker() {
	local have
	have="$(glibc_version)"
	if [[ "$(machine_arch)" == other ]]; then
		echo "it has no release for $(uname -m)"
	elif [[ -z "$have" ]]; then
		echo "its releases need glibc, which this system does not have"
	elif ! version_at_least "$have" "$1"; then
		echo "its releases need glibc $1 and this system has $have"
	fi
}

bob_glibc() {
	if [[ "$(machine_arch)" == arm64 ]]; then echo "$BOB_GLIBC_ARM64"; else echo "$BOB_GLIBC_X64"; fi
}

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d ' ' -f 1
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$1" | cut -d ' ' -f 1
	else
		python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
	fi
}

# install_release <name> <glibc version> <url> <sha256> <path in the zip, or "-" for a gzipped binary>
# On failure it sets RELEASE_FAILURE. Status 2 means the checksum did not match.
install_release() {
	local name="$1" url="$3" sha="$4" member="$5"
	local dir="$TMP_DIR/$name" binary
	RELEASE_FAILURE="$(download_blocker "$2")"
	[[ -z "$RELEASE_FAILURE" ]] || return 1
	mkdir -p "$dir"
	info "downloading $name into $LOCAL_BIN"
	if ! curl -fsSL --retry 2 --connect-timeout 15 --speed-limit 1024 --speed-time 30 -o "$dir/download" "$url"; then
		RELEASE_FAILURE="the download failed"
		return 1
	fi
	if [[ "$(sha256_of "$dir/download")" != "$sha" ]]; then
		RELEASE_FAILURE="the download did not match its expected checksum and was discarded"
		return 2
	fi
	if [[ "$member" == - ]]; then
		binary="$dir/$name"
		gzip -dc "$dir/download" > "$binary" || { RELEASE_FAILURE="gzip could not unpack the download"; return 1; }
	else
		binary="$dir/$member"
		unzip -q "$dir/download" -d "$dir" || { RELEASE_FAILURE="unzip could not unpack the download"; return 1; }
	fi
	if ! { mkdir -p "$LOCAL_BIN" && STAGED_FILE="$(mktemp "$LOCAL_BIN/.$name.XXXXXX")" && cp "$binary" "$STAGED_FILE" && chmod 755 "$STAGED_FILE"; }; then
		RELEASE_FAILURE="$LOCAL_BIN is not writable"
		return 1
	fi
	# Test it here, because /tmp can be mounted noexec.
	if ! "$STAGED_FILE" --version >/dev/null 2>&1; then
		rm -f "$STAGED_FILE"
		STAGED_FILE=""
		RELEASE_FAILURE="the downloaded program does not run on this system"
		return 1
	fi
	mv "$STAGED_FILE" "$LOCAL_BIN/$name"
	STAGED_FILE=""
}

install_tree_sitter_release() {
	local arch sha="$TREE_SITTER_SHA256_X64"
	arch="$(machine_arch)"
	[[ "$arch" == arm64 ]] && sha="$TREE_SITTER_SHA256_ARM64"
	install_release tree-sitter "$TREE_SITTER_GLIBC" \
		"https://github.com/tree-sitter/tree-sitter/releases/download/v$TREE_SITTER_VERSION/tree-sitter-linux-$arch.gz" "$sha" -
}

install_bob_release() {
	local asset=bob-linux-x86_64 sha="$BOB_SHA256_X64"
	[[ "$(machine_arch)" == arm64 ]] && { asset=bob-linux-arm; sha="$BOB_SHA256_ARM64"; }
	install_release bob "$(bob_glibc)" \
		"https://github.com/MordechaiHadad/bob/releases/download/v$BOB_VERSION/$asset.zip" "$sha" "$asset/bob"
}

# release_or_cargo <function> <crate> <version>: never falls back to cargo after a checksum mismatch.
release_or_cargo() {
	local status=0
	"$1" || status=$?
	(( status == 0 )) && return 0
	info "$2: $RELEASE_FAILURE"
	(( status == 2 )) && return 1
	command -v cargo >/dev/null 2>&1 || return 1
	info "cargo install $2 --version $3 --locked"
	cargo install "$2" --version "$3" --locked && return 0
	RELEASE_FAILURE="$RELEASE_FAILURE, and cargo install failed too"
	return 1
}

install_fallbacks() {
	if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
		mkdir -p "$LOCAL_BIN" && ln -sfn "$(command -v fdfind)" "$LOCAL_BIN/fd" &&
			info "linked $LOCAL_BIN/fd to $(command -v fdfind)" || info "could not write $LOCAL_BIN/fd"
	fi
	if ! has_tool tree-sitter -; then
		release_or_cargo install_tree_sitter_release tree-sitter-cli "$TREE_SITTER_VERSION" || TREE_SITTER_FAILURE="$RELEASE_FAILURE"
	fi
	if bob_neovim_runs_here && ! has_tool bob -; then
		release_or_cargo install_bob_release bob-nvim "$BOB_VERSION" || BOB_FAILURE="$RELEASE_FAILURE"
	fi
	hash -r
}

# root_owned_target <file>: prints the real path of an rg that only root can replace.
root_owned_target() {
	python3 -I - "$1" <<'PY' 2>/dev/null
import os, sys
target = path = os.path.realpath(sys.argv[1])
if os.path.basename(target) != "rg":
    sys.exit(1)
while True:
    info = os.stat(path)
    if info.st_uid != 0 or info.st_mode & 0o002 or (info.st_mode & 0o020 and info.st_gid != 0):
        sys.exit(1)
    if path == "/":
        break
    path = os.path.dirname(path)
print(target)
PY
}

# Linux: only an rg that root owns, because root may run the link. macOS: only Homebrew's, which your user owns.
safe_rg_source() {
	local rg prefix=""
	if [[ "$OS" == darwin ]]; then
		prefix="$(brew --prefix 2>/dev/null)" || return 1
	fi
	while IFS= read -r rg; do
		if [[ "$OS" == darwin ]]; then
			[[ "$rg" == "$prefix/bin/rg" ]] && { echo "$rg"; return 0; }
		else
			root_owned_target "$rg" && return 0
		fi
	done < <(type -aP rg)
	return 1
}

# One unknown package name makes apt, dnf and apk refuse the whole list, so a failed batch is retried one by one.
install_batch() {
	local command package
	command="$(install_command "$PACKAGE_MANAGER")"
	info "$command $*"
	$command "$@" && return 0
	info "$PACKAGE_MANAGER failed (see above)"
	[[ "$PACKAGE_MANAGER" == pacman || $# == 1 ]] && return 0
	if [[ "$SUDO" == sudo ]] && ! sudo -v; then return 0; fi
	for package in "$@"; do
		info "$command $package"
		$command "$package" || info "could not install $package"
	done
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
	elif [[ "$PACKAGE_MANAGER" == none ]]; then
		info "No supported package manager found (pacman, apt, dnf, zypper or apk). Install the tools listed under Needs attention by hand."
	else
		has_chrome || [[ "$(chromium_package)" == - ]] || packages+=("$(chromium_package)")
		if (( ${#packages[@]} )) && ! command -v "$SUDO" >/dev/null 2>&1; then
			problem "sudo is missing, so this script could not install any package. Install sudo (or doas) as root, then run this script again."
		elif (( ${#packages[@]} )); then
			if [[ "$PACKAGE_MANAGER" == apt ]]; then
				info "$SUDO apt-get update"
				$SUDO apt-get update || info "apt-get update failed (see above)"
			fi
			install_batch "${packages[@]}"
		fi
	fi
	if [[ "$OS" == linux ]]; then install_fallbacks; fi
	if bob_neovim_runs_here && has_tool bob - && [[ "$(nvim_version_of "$BOB_NVIM")" != "$PINNED_NVIM" ]]; then
		info "bob use $PINNED_NVIM"
		bob use "$PINNED_NVIM" || info "bob use $PINNED_NVIM failed (see above)"
	fi
	local rg
	if [[ ! -x "$TODO_TREE_RG" ]] && rg="$(safe_rg_source)"; then
		info "linking $TODO_TREE_RG to $rg for Todo Tree ($SUDO)"
		$SUDO mkdir -p "$(dirname "$TODO_TREE_RG")" && $SUDO ln -sfn "$rg" "$TODO_TREE_RG" || info "could not create $TODO_TREE_RG"
	fi
}

# release_hint <crate> <version> <glibc version> <failure of this run, or "">
release_hint() {
	local build="cargo install $1 --version $2 --locked" blocker
	blocker="$(download_blocker "$3")"
	if [[ -n "$blocker" ]]; then
		echo "$blocker, so build it with Rust: $build"
	elif [[ -n "$4" ]]; then
		echo "$4. Run this script again, or build it with Rust: $build"
	else
		echo "run this script without --no-install; it downloads version $2 into $LOCAL_BIN"
	fi
}

missing_tool_hint() {
	local line="$1" name="$2"
	local package mac_package
	package="$(package_for "$line" "$PACKAGE_MANAGER")"
	mac_package="$(package_for "$line" brew)"
	if [[ "$OS" == darwin && "$mac_package" == clt ]]; then
		echo "xcode-select --install"
	elif [[ "$name" == fd ]] && command -v fdfind >/dev/null 2>&1; then
		echo "mkdir -p $LOCAL_BIN && ln -s $(command -v fdfind) $LOCAL_BIN/fd"
	elif [[ "$name" == tree-sitter && "$OS" == linux ]] && { [[ "$package" == - || -n "$TREE_SITTER_FAILURE" ]] || command -v tree-sitter >/dev/null 2>&1; }; then
		release_hint tree-sitter-cli "$TREE_SITTER_VERSION" "$TREE_SITTER_GLIBC" "$TREE_SITTER_FAILURE"
	elif [[ "$name" == bob && "$package" == - ]]; then
		release_hint bob-nvim "$BOB_VERSION" "$(bob_glibc)" "$BOB_FAILURE"
	elif [[ "$package" == - || "$PACKAGE_MANAGER" == none ]]; then
		echo "install it with your package manager"
	else
		echo "$(install_command "$PACKAGE_MANAGER") $package$(epel_note "$package")"
	fi
}

epel_note() {
	[[ "$PACKAGE_MANAGER" == dnf && "$(os_release_field ID)" != fedora ]] || return 0
	case "$1" in
		fd-find | ripgrep | tree-sitter-cli | chromium) ;;
		*) return 0 ;;
	esac
	case "$(os_release_field ID)" in
		rhel) echo " (if dnf cannot find it, enable EPEL first: https://docs.fedoraproject.org/en-US/epel/getting-started/)" ;;
		*) echo " (if dnf cannot find it, enable EPEL first: $SUDO dnf install epel-release)" ;;
	esac
}

# Prints the tools that only resolve through a folder this script added to PATH.
tools_off_path() {
	local name file
	for name in fd tree-sitter bob; do
		file="$(type -P "$name")" || continue
		[[ "$name" != tree-sitter ]] && PATH="$ORIGINAL_PATH" type -P "$name" >/dev/null && continue
		case "$file" in
			"$LOCAL_BIN"/* | "$CARGO_BIN"/*) ;;
			*) continue ;;
		esac
		case ":$ORIGINAL_PATH:" in
			*":${file%/*}:"* | *":${file%/*}/:"*) ;;
			*) echo "$file" ;;
		esac
	done
}

tool_line() {
	printf '%s\n' "${REQUIRED_TOOLS[@]}" | grep "^$1|"
}

check_tools() {
	echo "Other tools"
	local line name purpose version
	for line in "${REQUIRED_TOOLS[@]}"; do
		IFS='|' read -r name purpose _ <<<"$line"
		[[ "$name" == bob ]] && ! bob_neovim_runs_here && continue
		if has_tool "$name" "$(package_for "$line" brew)"; then
			info "ok: $name"
		elif [[ "$name" == tree-sitter ]] && version="$(tree_sitter_version)" && [[ -n "$version" ]]; then
			problem "tree-sitter $version is older than $TREE_SITTER_MIN (needed by $purpose): $(missing_tool_hint "$line" "$name")"
		else
			problem "$name is missing (needed by $purpose): $(missing_tool_hint "$line" "$name")"
		fi
	done
	local off_path
	off_path="$(tools_off_path | tr '\n' ' ')"
	if [[ -n "$off_path" ]]; then
		problem "These tools are not on your PATH: ${off_path% }. Add their folder to PATH in your shell's startup file."
	fi
	# Todo Tree cannot find the ripgrep that ships inside VS Code, so settings.json points it at this path on both systems.
	local rg
	if [[ -x "$TODO_TREE_RG" ]]; then
		info "ok: ripgrep for Todo Tree at $TODO_TREE_RG"
	elif rg="$(safe_rg_source)"; then
		problem "Todo Tree needs ripgrep at $TODO_TREE_RG: $SUDO mkdir -p $(dirname "$TODO_TREE_RG") && $SUDO ln -sfn $rg $TODO_TREE_RG"
	elif command -v rg >/dev/null 2>&1 && [[ "$OS" == darwin ]]; then
		problem "Todo Tree needs ripgrep at $TODO_TREE_RG. The rg on your PATH ($(command -v rg)) is not Homebrew's. Run: brew install ripgrep, then run this script again."
	elif command -v rg >/dev/null 2>&1; then
		problem "Todo Tree needs ripgrep at $TODO_TREE_RG. The rg on your PATH ($(command -v rg)) is not owned by root, so this script will not link it. Install your system's ripgrep: $(missing_tool_hint "$(tool_line rg)" rg), then run this script again."
	else
		problem "Todo Tree needs ripgrep at $TODO_TREE_RG. Install ripgrep first (see above), then run this script again."
	fi
	if [[ "$OS" == linux && "${XDG_CURRENT_DESKTOP:-}" == *KDE* ]] && ! grep -Eqs 'caps:(escape|swapescape)' "${XDG_CONFIG_HOME:-$HOME/.config}/kxkbrc"; then
		problem "Caps Lock is not set to Escape yet (see Manual steps above)."
	fi
}

check_browser() {
	echo "Browser for React debugging"
	if has_chrome; then
		info "Chrome/Chromium found"
	elif [[ "$OS" == darwin ]]; then
		problem "Google Chrome is missing; VS Code's debugger needs it for the Vite apps: brew install --cask google-chrome"
	elif [[ "$(chromium_package)" == - ]]; then
		problem "Chrome/Chromium is missing; VS Code's debugger needs it for the Vite apps. Install Google Chrome or Chromium."
	else
		problem "Chrome/Chromium is missing; VS Code's debugger needs it for the Vite apps: $(install_command "$PACKAGE_MANAGER") $(chromium_package)$(epel_note chromium)"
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

PACKAGE_MANAGER="$(detect_package_manager)"
if [[ "$INSTALL_PACKAGES" == 1 ]]; then install_packages; fi
install_vscode_files
install_font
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
