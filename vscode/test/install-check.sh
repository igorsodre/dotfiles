#!/usr/bin/env bash
# Runs install.sh against a temporary home with fake `code`, sudo and package managers, and checks what it did.
# Usage: install-check.sh <vscode-dir> <temp-home>
set -uo pipefail

VSCODE_DIR="$1"
FAKE_HOME="$2"
REPO_DIR="$(dirname "$VSCODE_DIR")"
failed=0

TEMP_ROOT="$(cd "${TMPDIR:-/tmp}" && pwd -P)" || exit 1
[[ -n "$TEMP_ROOT" && "$TEMP_ROOT" != / ]] || { echo "TMPDIR must be a real temporary folder" >&2; exit 1; }
case "$(cd "$(dirname "$FAKE_HOME")" 2>/dev/null && pwd -P)/" in
	"$TEMP_ROOT"/*) ;;
	*) echo "install-check.sh deletes <temp-home>, so it must be inside $TEMP_ROOT: $FAKE_HOME" >&2; exit 1 ;;
esac

check() {
	if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi
}

# sorted_words "<text>": one word per line, sorted, so two package lists compare as sets.
sorted_words() { tr ' ' '\n' <<<"$1" | sed '/^$/d' | LC_ALL=C sort; }

logged_install_line() {
	grep -E "^sudo ($1) " "$FAKE_HOME/root-calls.log" | tail -n 1 | sed -E "s/^sudo ($1) //"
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
	printf '#!/bin/sh\n[ "$1" = --version ] || echo "%s $*" >> "$HOME/root-calls.log"\n' "$fake" > "$FAKE_HOME/bin/$fake"
done
# The first pass runs with the real tools, so downloads are refused and logged instead.
printf '#!/bin/sh\necho "curl $*" >> "$HOME/first-pass-curl.log"\nexit 22\n' > "$FAKE_HOME/bin/curl"
mkdir -p "$FAKE_HOME/root-bin"
printf '#!/bin/sh\necho 0\n' > "$FAKE_HOME/root-bin/id"
chmod +x "$FAKE_HOME"/bin/* "$FAKE_HOME/root-bin/id"
RG_LINK="$FAKE_HOME/rg-link/rg"

run_install() {
	env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
		HOME="$FAKE_HOME" CODE_BIN="$FAKE_HOME/bin/code" TODO_TREE_RG="$RG_LINK" "$@"
}

settings_before="$(cat "$VSCODE_DIR/settings.json")"
output="$(run_install PATH="$FAKE_HOME/bin:$PATH" bash "$VSCODE_DIR/install.sh" 2>&1)"
status=$?
echo "$output" | sed 's/^/    | /'

check "install.sh exits with 0 (all good) or 2 (needs attention)" '[[ $status == 0 || $status == 2 ]]'
check "settings.json links to the repo" '[[ "$(readlink "$USER_DIR/settings.json")" == "$VSCODE_DIR/settings.json" ]]'
check "keybindings.json links to the repo" '[[ "$(readlink "$USER_DIR/keybindings.json")" == "$VSCODE_DIR/keybindings.json" ]]'
check "the old settings.json is kept in a dated backup" 'grep -q "\"old\": true" "$USER_DIR"/backup-*/settings.json'
check "the Neovim config links to the repo" '[[ "$(readlink "$FAKE_HOME/.config/nvim")" == "$REPO_DIR/nvim" ]]'
check "old Neovim plugin data is moved aside, not deleted" 'ls -d "$FAKE_HOME"/.local/share/nvim.backup-*/lazy/lsp-zero.nvim >/dev/null 2>&1'
for id in $(grep -v '^#' "$VSCODE_DIR/extensions.txt"); do
	check "extension requested: $id" 'grep -qE -- "--install-extension $id( |\$)" "$FAKE_HOME/code-calls.log"'
done
check "extensions.txt is installed with one code call" '[[ $(grep -c -- "--install-extension" "$FAKE_HOME/code-calls.log") == 2 ]]'
check "the local Services extension is installed from a VSIX" 'grep -q -- "--install-extension .*jb-services.vsix --force" "$FAKE_HOME/code-calls.log"'
check "manual steps mention Settings Sync and Caps Lock" 'grep -q "Settings Sync: Turn Off" <<<"$output" && grep -q "Caps Lock" <<<"$output"'
check "it runs bob use with the pinned version when bob has no Neovim" 'grep -qx "bob use $(tr -d "[:space:]" < "$REPO_DIR/nvim/.nvim-version")" "$FAKE_HOME/root-calls.log"'
ROOT_RG="$(command -v rg 2>/dev/null || true)"
[[ -n "$ROOT_RG" ]] && ROOT_RG="$(python3 -I -c 'import os, sys; real = os.path.realpath(sys.argv[1]); print(real if os.stat(real).st_uid == 0 else "")' "$ROOT_RG")"
if [[ -n "$ROOT_RG" ]]; then
	check "it links the Todo Tree ripgrep path to a root-owned rg with sudo" 'grep -qx "sudo ln -sfn $ROOT_RG $RG_LINK" "$FAKE_HOME/root-calls.log"'
else
	echo "skip the ripgrep link check: no root-owned rg on PATH"
fi
check "the repo settings.json is unchanged without bob's Neovim" '[[ "$(cat "$VSCODE_DIR/settings.json")" == "$settings_before" ]]'

printf '#!/bin/sh\necho "ripgrep 0.0.0"\n' > "$FAKE_HOME/bin/rg"
chmod +x "$FAKE_HOME/bin/rg"
: > "$FAKE_HOME/root-calls.log"
run_install PATH="$FAKE_HOME/bin:$PATH" bash "$VSCODE_DIR/install.sh" --skip-extensions >/dev/null 2>&1
if [[ -n "$ROOT_RG" ]]; then
	check "a user-owned rg first on PATH does not hide the root-owned one" 'grep -qx "sudo ln -sfn $ROOT_RG $RG_LINK" "$FAKE_HOME/root-calls.log"'
fi
check "it never links the Todo Tree path to an rg the user owns" '! grep -q "ln -sfn $FAKE_HOME" "$FAKE_HOME/root-calls.log"'
rm -f "$FAKE_HOME/bin/rg"

calls_before="$(cat "$FAKE_HOME/root-calls.log" 2>/dev/null)"
second="$(run_install PATH="$FAKE_HOME/bin:$PATH" bash "$VSCODE_DIR/install.sh" --skip-extensions --no-install 2>&1)"
check "--no-install runs no sudo, bob, pacman or brew" '[[ "$(cat "$FAKE_HOME/root-calls.log" 2>/dev/null)" == "$calls_before" ]]'
as_root="$(run_install PATH="$FAKE_HOME/root-bin:$FAKE_HOME/bin:$PATH" bash "$VSCODE_DIR/install.sh" 2>&1)"
root_status=$?
check "it refuses to run as root" '[[ $root_status == 1 ]] && grep -q "without sudo" <<<"$as_root"'
check "a second run sees the links and makes no new backup" 'grep -q "already linked: $USER_DIR/settings.json" <<<"$second" && [[ $(ls -d "$USER_DIR"/backup-* | wc -l) -eq 1 ]]'

if [[ "$(uname -s)" != Linux ]]; then
	echo "skip the distro checks: they need Linux"
	exit $failed
fi

# Distro runs: only basic utilities on PATH, so git, cc, node, npm, fd, rg, tree-sitter and bob are missing.
SYS_BIN="$FAKE_HOME/sys-bin"
mkdir -p "$SYS_BIN"
for tool in bash sh env id uname date dirname basename readlink tr sed head tail sort mktemp mkdir mv ln rm cp touch chmod gzip ls cat cut grep python3 wc tar xz; do
	ln -s "$(command -v "$tool")" "$SYS_BIN/$tool"
done
pinned() { sed -nE "s/^$1=(.*)/\1/p" "$VSCODE_DIR/install.sh"; }
nerd_sha() { (source "$REPO_DIR/setup/lib/fonts.sh" && nerd_font_sha256 "$1"); }
case "$(uname -m)" in aarch64 | arm64) SHA_ARCH=ARM64 ;; *) SHA_ARCH=X64 ;; esac

# run_distro <name> <ID> <ID_LIKE> [command=output...]
# CURL_MODE: fail, tampered, good or broken (a program that exits with 1). REJECT: a package name the manager does not know.
run_distro() {
	local name="$1" os_id="$2" os_like="$3"
	shift 3
	local fakes="$FAKE_HOME/fakes-$name"
	rm -rf "$fakes" "$FAKE_HOME/.local/bin"
	mkdir -p "$fakes"
	if [[ -n "${OLD_TREE_SITTER:-}" ]]; then
		mkdir -p "$FAKE_HOME/.local/bin"
		printf '#!/bin/sh\necho "tree-sitter 0.25.0"\n' > "$FAKE_HOME/.local/bin/tree-sitter"
		chmod +x "$FAKE_HOME/.local/bin/tree-sitter"
	fi
	for fake in pacman apt-get dnf zypper apk; do
		printf '#!/bin/sh\nexit 0\n' > "$fakes/$fake"
	done
	cat > "$fakes/sudo" <<'FAKE'
#!/bin/sh
echo "sudo $*" >> "$HOME/root-calls.log"
case " $* " in *" ${REJECT:-no-package} "*) exit 1 ;; esac
FAKE
	cat > "$fakes/curl" <<'FAKE'
#!/bin/sh
echo "curl $*" >> "$HOME/root-calls.log"
while [ "$1" != -o ]; do shift; done
[ "$CURL_MODE" = fail ] && exit 22
code=0; [ "$CURL_MODE" = broken ] && code=1
case "$3" in
	*/nerd-fonts/*) d="$(mktemp -d)"; touch "$d/FiraCodeNerdFontPropo-Regular.ttf"; tar -cJf "$2" -C "$d" .; rm -rf "$d" ;;
	*/tree-sitter/*) printf '#!/bin/sh\necho "tree-sitter 0.26.9"\nexit %s\n' "$code" | gzip > "$2" ;;
	*) printf '#!/bin/sh\n[ "$1" = --version ] || echo "bob $*" >> "$HOME/root-calls.log"\nexit %s\n' "$code" > "$2" ;;
esac
FAKE
	cat > "$fakes/unzip" <<'FAKE'
#!/bin/sh
for asset in bob-linux-x86_64 bob-linux-arm; do mkdir -p "$4/$asset" && cp "$2" "$4/$asset/bob"; done
FAKE
	cat > "$fakes/sha256sum" <<FAKE
#!/bin/sh
[ "\$CURL_MODE" = tampered ] && { echo "0000  \$1"; exit; }
case "\$1" in
	*/font.tar.xz) echo "$(nerd_sha FiraCode)  \$1" ;;
	*/tree-sitter/*) echo "$(pinned "TREE_SITTER_SHA256_$SHA_ARCH")  \$1" ;;
	*) echo "$(pinned "BOB_SHA256_$SHA_ARCH")  \$1" ;;
esac
FAKE
	printf '#!/bin/sh\necho "glibc 2.42"\n' > "$fakes/getconf"
	printf "NAME=\"%s\"\nID=%s\nID_LIKE=\"%s\"\n" "$name" "$os_id" "$os_like" > "$FAKE_HOME/os-release-$name"
	local extra
	for extra in "$@"; do
		printf '#!/bin/sh\necho "%s"\n' "${extra#*=}" > "$fakes/${extra%%=*}"
	done
	if [[ -n "${WITH_CARGO:-}" ]]; then printf '#!/bin/sh\necho "cargo $*" >> "$HOME/root-calls.log"\n' > "$fakes/cargo"; fi
	chmod +x "$fakes"/*
	: > "$FAKE_HOME/root-calls.log"
	distro_output="$(run_install PATH="$fakes:$SYS_BIN" OS_RELEASE_FILE="$FAKE_HOME/os-release-$name" \
		CURL_MODE="${CURL_MODE:-fail}" REJECT="${REJECT:-}" bash "${INSTALL_SH:-$VSCODE_DIR/install.sh}" --skip-extensions 2>&1)"
}

expect_packages() {
	local label="$1" managers="$2" expected="$3"
	check "$label installs: $expected" '[[ "$(sorted_words "$(logged_install_line "$managers")")" == "$(sorted_words "$expected")" ]]'
}

called() { grep -q -- "$1" "$FAKE_HOME/root-calls.log"; }
said() { grep -qF -- "$1" <<<"$distro_output"; }

TS_URL="https://github.com/tree-sitter/tree-sitter/releases/download/"
BOB_URL="https://github.com/MordechaiHadad/bob/releases/download/"
BOB_CARGO="cargo install bob-nvim --version $(pinned BOB_VERSION) --locked"
LOCAL_TOOLS="$FAKE_HOME/.local/bin"
FONTS="$FAKE_HOME/.local/share/fonts/FiraCodeNerdFont"
PINNED_NVIM="$(tr -d '[:space:]' < "$REPO_DIR/nvim/.nvim-version")"

run_distro ubuntu ubuntu debian fdfind=fd-find
expect_packages "Ubuntu (apt)" "apt-get install -y --no-remove" "build-essential git nodejs npm ripgrep chromium-browser"
check "Ubuntu runs apt-get update first" 'called "^sudo apt-get update$"'
check "Ubuntu links fd to fdfind in ~/.local/bin" '[[ "$(readlink "$LOCAL_TOOLS/fd")" == "$FAKE_HOME/fakes-ubuntu/fdfind" ]]'
check "Ubuntu asks GitHub for tree-sitter and bob" 'called "curl .*$TS_URL" && called "curl .*$BOB_URL"'
check "a failed download is named in the hint" 'said "the download failed"'
check "a failed font download is reported" '[[ ! -e "$FONTS" ]] && said "setup.sh --only packages"'
check "Ubuntu hints never mention pacman" '! said pacman'

rm -rf "$FONTS"
run_distro debian debian "" "tree-sitter=tree-sitter 0.22.6" "fc-list=FiraCode Nerd Font Propo,FiraCode Nerd Font Propo Light
FiraCode Nerd Font"
expect_packages "Debian (apt)" "apt-get install -y --no-remove" "build-essential fd-find git nodejs npm ripgrep chromium"
check "an installed Nerd Font is left alone" '[[ ! -e "$FONTS" ]] && said "ok: FiraCode Nerd Font"'
check "Debian reports tree-sitter 0.22.6 as too old" 'said "tree-sitter 0.22.6 is older than 0.26.1"'
check "Debian asks GitHub for tree-sitter when the installed one is old" 'called "curl .*$TS_URL"'

run_distro mint linuxmint "ubuntu debian"
expect_packages "Linux Mint (apt)" "apt-get install -y --no-remove" "build-essential fd-find git nodejs npm ripgrep chromium"

run_distro fedora fedora ""
expect_packages "Fedora (dnf)" "dnf install -y" "fd-find gcc git nodejs npm ripgrep tree-sitter-cli chromium"
check "Fedora gets no EPEL hint" '! said epel-release'

run_distro opensuse opensuse-tumbleweed "opensuse suse"
expect_packages "openSUSE (zypper)" "zypper --non-interactive install" "fd gcc git nodejs-default npm-default ripgrep tree-sitter chromium"
check "openSUSE asks GitHub for bob" 'called "curl .*$BOB_URL"'

run_distro arch arch ""
expect_packages "Arch (pacman)" "pacman -S --needed" "base-devel bob fd git nodejs npm ripgrep tree-sitter-cli chromium"

run_distro single-quotes "'rocky'" ""
expect_packages "single-quoted ID=rocky" "dnf install -y" "fd-find gcc git nodejs npm ripgrep tree-sitter-cli chromium"

run_distro derivative some-new-distro "rhel fedora"
expect_packages "an unknown ID with ID_LIKE fedora (dnf)" "dnf install -y" "fd-find gcc git nodejs npm ripgrep tree-sitter-cli chromium"
check "a Fedora relative gets the EPEL hint" 'said "epel-release"'

run_distro alpine alpine "" getconf=
expect_packages "Alpine (apk)" "apk add" "build-base fd git neovim nodejs npm ripgrep tree-sitter-cli chromium"
check "Alpine does not ask for bob" '! called bob && ! said "bob is missing"'

REJECT=fd-find run_distro reject rocky "rhel centos fedora"
check "after a rejected list, the other packages are installed one by one" 'called "^sudo dnf install -y git$" && called "^sudo dnf install -y gcc$"'
check "a rejected package is named" 'said "could not install fd-find"'

CURL_MODE=good run_distro good ubuntu debian "fc-list=FiraCode Nerd Font Propo"
check "a font family that is missing is downloaded" 'ls "$FONTS"/FiraCodeNerdFontPropo-Regular.ttf >/dev/null 2>&1 && said "installed FiraCode Nerd Font"'
check "no staged download is left behind" '! ls "$LOCAL_TOOLS"/.*.?????? >/dev/null 2>&1'
check "verified downloads end up in ~/.local/bin" '[[ -x "$LOCAL_TOOLS/tree-sitter" && -x "$LOCAL_TOOLS/bob" ]]'
check "the downloaded bob installs the pinned Neovim" 'called "^bob use $PINNED_NVIM$"'
check "it warns that ~/.local/bin is not on PATH" 'said "not on your PATH: $LOCAL_TOOLS/tree-sitter $LOCAL_TOOLS/bob"'

rm -rf "$FONTS"
CURL_MODE=tampered WITH_CARGO=1 run_distro tampered ubuntu debian
check "a download with a wrong checksum is not installed" '[[ ! -e "$LOCAL_TOOLS/tree-sitter" && ! -e "$LOCAL_TOOLS/bob" ]]'
check "a font with a wrong checksum is not installed" '! ls "$FONTS"/*.ttf >/dev/null 2>&1'
check "a wrong checksum is reported and does not start cargo" 'said "did not match its expected checksum" && ! called "^cargo"'

CURL_MODE=broken OLD_TREE_SITTER=1 run_distro broken ubuntu debian
check "a download that does not run leaves the old tool in place" 'grep -q 0.25.0 "$LOCAL_TOOLS/tree-sitter" && [[ ! -e "$LOCAL_TOOLS/bob" ]] && said "does not run on this system"'
check "a download that does not run is not left behind" '! ls "$LOCAL_TOOLS"/.*.?????? >/dev/null 2>&1'

WITH_CARGO=1 run_distro cargo ubuntu debian
check "cargo builds the pinned bob when the download fails" 'called "^$BOB_CARGO$"'

run_distro old-glibc ubuntu debian "getconf=glibc 2.35"
check "an old glibc skips both downloads and is named in the hints" '! called "curl .*$TS_URL" && ! called "curl .*$BOB_URL" && said "need glibc 2.39 and this system has 2.35"'

run_distro user-rg ubuntu debian "rg=ripgrep 0.0.0"
check "with only a user-owned rg it installs ripgrep and links nothing" 'called "apt-get install .*ripgrep" && ! called "ln -sfn" && said "is not owned by root"'

# These runs write settings.json, so they use a copy of the repo.
mkdir -p "$FAKE_HOME/repo" "$FAKE_HOME/.local/share/bob/nvim-bin"
cp -R "$VSCODE_DIR" "$REPO_DIR/nvim" "$REPO_DIR/setup" "$FAKE_HOME/repo/"
INSTALL_COPY="$FAKE_HOME/repo/$(basename "$VSCODE_DIR")/install.sh"
bob_nvim_prints() {
	local other="${2:-}"
	printf '#!/bin/sh\nif [ "$1" = --version ]; then echo "NVIM v%s"; else case "$*" in *build*) echo "%s" ;; esac; fi\n' "$1" "$other" > "$FAKE_HOME/.local/share/bob/nvim-bin/nvim"
	chmod +x "$FAKE_HOME/.local/share/bob/nvim-bin/nvim"
}
bob_nvim_prints 0.1.0
CURL_MODE=good INSTALL_SH="$INSTALL_COPY" run_distro bob-old ubuntu debian
check "it runs bob use when bob's Neovim is another version" 'called "^bob use $PINNED_NVIM$"'
check "it reports treesitter parsers that were not built" 'said "parsers were not built"'
bob_nvim_prints "$PINNED_NVIM"
CURL_MODE=good INSTALL_SH="$INSTALL_COPY" run_distro bob-current ubuntu debian
check "it does not run bob use when the version matches" '! called "^bob use"'
SETTINGS_COPY="$(dirname "$INSTALL_COPY")/settings.json"
NVIM_PATH_ENTRY="\"vscode-neovim.neovimExecutablePaths.linux\": \"$FAKE_HOME/.local/share/bob/nvim-bin/nvim\""
other_settings() { grep -v '"vscode-neovim.neovimExecutablePaths.linux"' "$1"; }
check "setting Neovim's path changes only its own line of settings.json" 'grep -qF "$NVIM_PATH_ENTRY" "$SETTINGS_COPY" && diff <(other_settings "$VSCODE_DIR/settings.json") <(other_settings "$SETTINGS_COPY")'
without_path="$(other_settings "$VSCODE_DIR/settings.json")"
printf '%s\n' "$without_path" > "$SETTINGS_COPY"
CURL_MODE=good INSTALL_SH="$INSTALL_COPY" run_distro nvim-path-added ubuntu debian
with_path="$(printf '%s,\n\t%s\n}' "$(sed '$d' <<<"$without_path")" "$NVIM_PATH_ENTRY")"
check "a missing Neovim path is added at the end of settings.json, and the rest keeps its formatting" '[[ "$(cat "$SETTINGS_COPY")" == "$with_path" ]]'
mkdir -p "$FAKE_HOME/.local/share/nvim/site/parser"
touch "$FAKE_HOME/.local/share/nvim/site/parser/lua.so"
CURL_MODE=good INSTALL_SH="$INSTALL_COPY" run_distro parsers-ok ubuntu debian
check "built parsers are not reported" '! said "parsers were not built"'
bob_nvim_prints "$PINNED_NVIM" "some syntax parsers were not built"
CURL_MODE=good INSTALL_SH="$INSTALL_COPY" run_distro parsers-partly ubuntu debian
check "it reports a parser build that failed partly" 'said "parsers were not built"'
rm -rf "$FAKE_HOME/.local/share/bob"

: > "$FAKE_HOME/root-calls.log"
rm -rf "$LOCAL_TOOLS"
hints="$(run_install PATH="$FAKE_HOME/fakes-ubuntu:$SYS_BIN" OS_RELEASE_FILE="$FAKE_HOME/os-release-ubuntu" \
	bash "$VSCODE_DIR/install.sh" --skip-extensions --no-install 2>&1)"
check "--no-install on Ubuntu prints apt hints and calls nothing" 'grep -q "sudo apt-get install -y --no-remove ripgrep" <<<"$hints" && [[ ! -s "$FAKE_HOME/root-calls.log" ]]'

exit $failed
