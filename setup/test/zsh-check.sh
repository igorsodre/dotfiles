#!/usr/bin/env bash
# Checks zsh/functions.zsh and .zshrc in a temporary home, with stub docker, ip and route commands.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zsh-check.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }

STUBS="$WORK/stubs"
mkdir -p "$STUBS" "$WORK/home"
cat > "$STUBS/docker" <<'SH'
#!/bin/sh
echo "docker $*" >> "$CALLS"
case "$1 $2" in
	"ps -aq") printf 'c1\nc2\n' ;;
	"volume ls") printf 'v1\n' ;;
esac
SH
cat > "$STUBS/sudo" <<'SH'
#!/bin/sh
echo "sudo $* editor=$SUDO_EDITOR" >> "$CALLS"
SH
printf '#!/bin/sh\n' > "$STUBS/code"
cat > "$STUBS/ip" <<'SH'
#!/bin/sh
echo "default via 192.168.15.1 dev enp5s0 proto dhcp metric 100"
SH
printf '#!/bin/sh\nprintf "  gateway: 192.168.15.1\\n"\n' > "$STUBS/route"
chmod +x "$STUBS"/*
export CALLS="$WORK/calls"

zrun() { (cd "$WORK/tree" && env HOME="$WORK/home" PATH="$STUBS:/usr/bin:/bin" CALLS="$CALLS" RM_OUT="${RM_OUT:-}" DOTFILES="$REPO_DIR" zsh -f -c "source '$REPO_DIR/zsh/functions.zsh'; $1"); }

mkdir -p "$WORK/tree/app/node_modules/dep/node_modules" "$WORK/tree/app/dist" "$WORK/tree/src" "$WORK/tree/keep" "$WORK/tree/node_modules/lib/dist" "$WORK/tree/.venv/lib/pkg/dist"
touch "$WORK/tree/src/MyFile.ts" "$WORK/tree/keep/other.txt"

check "find <text> searches names, ignoring case" '[[ "$(zrun "find myfile")" == ./src/MyFile.ts ]]'
check "find <existing folder> lists it" '[[ "$(zrun "find src")" == "$(printf "src\nsrc/MyFile.ts")" ]]'
check "find <missing path with a slash> runs find" '! zrun "find no/such" >/dev/null 2>&1'
check "find with options runs find" '[[ "$(zrun "find . -name other.txt")" == ./keep/other.txt ]]'
check "gateway-ip prints the default gateway" '[[ "$(zrun gateway-ip)" == 192.168.15.1 ]]'
check "clean-build-dirs keeps everything on no" 'zrun "clean-build-dirs" <<< n >/dev/null; [[ -d "$WORK/tree/app/node_modules" && -d "$WORK/tree/app/dist" ]]'
check "clean-build-dirs keeps everything on Enter" 'zrun "clean-build-dirs" <<< "" >/dev/null; [[ -d "$WORK/tree/app/node_modules" && -d "$WORK/tree/node_modules" ]]'
check "clean-build-dirs lists only outer node_modules and dist" '[[ "$(zrun "clean-build-dirs" <<< n | grep -c "^app/\|^node_modules$")" == 3 && -z "$(zrun "clean-build-dirs" <<< n | grep "^node_modules/")" ]]'
check "clean-build-dirs deletes on yes" 'zrun "clean-build-dirs" <<< y >/dev/null; [[ ! -e "$WORK/tree/app/node_modules" && ! -e "$WORK/tree/app/dist" && -d "$WORK/tree/src" ]]'
check "clean-build-dirs leaves hidden folders alone" '[[ -d "$WORK/tree/.venv/lib/pkg/dist" ]]'
: > "$CALLS"
check "docker-nuke stops on a wrong word" '! zrun "docker-nuke" <<< nope >/dev/null && ! grep -q "rm" "$CALLS"'
: > "$CALLS"
check "docker-nuke removes containers and volumes" 'zrun "docker-nuke" <<< nuke >/dev/null && grep -qx "docker rm -f -- c1 c2" "$CALLS" && grep -qx "docker volume rm -- v1" "$CALLS"'

: > "$CALLS"
check "supercode edits through sudo -e with VS Code" 'zrun "supercode /etc/hosts" && grep -qx "sudo -e -- /etc/hosts editor=$STUBS/code --wait" "$CALLS"'
check "supercode replaces an old supercode alias" 'zrun "alias supercode=x; source $REPO_DIR/zsh/functions.zsh; whence -w supercode" | grep -q "supercode: function"'
check "supercode without a file prints the usage" '! zrun supercode 2>/dev/null'

printf '#!/bin/sh\nprintf "%%b" "$RM_OUT"\n' > "$STUBS/rate-mirrors" && chmod +x "$STUBS/rate-mirrors"
printf 'Server = old\n' > "$WORK/mirrorlist"
: > "$CALLS"
check "install-ranked-mirrors changes nothing when rate-mirrors finds no servers" '! RM_OUT="# no mirrors\n" zrun "install-ranked-mirrors $WORK/mirrorlist arch" 2>/dev/null && ! grep -q sudo "$CALLS"'
check "install-ranked-mirrors backs up the list and installs the ranked one" 'RM_OUT="Server = new\n" zrun "install-ranked-mirrors $WORK/mirrorlist arch" && grep -q "^sudo cp $WORK/mirrorlist $WORK/mirrorlist.[0-9-]*.bak" "$CALLS" && grep -q "^sudo install -m 644 .* $WORK/mirrorlist" "$CALLS"'
if grep -qE '^(ID|ID_LIKE)=.*ubuntu' /etc/os-release; then
	echo "skip update-mirrors refuses options off Ubuntu (this system is Ubuntu-based)"
else
	check "update-mirrors refuses options off Ubuntu" 'zrun "update-mirrors --dry-run" 2>/dev/null; [[ $? == 2 ]]'
fi
check "functions.zsh loads with old update-mirrors aliases defined" '[[ "$(zrun "alias update-mirrors=x install-ranked-mirrors=y update-mirrors-eos=z; source $REPO_DIR/zsh/functions.zsh 2>&1; (( \$+functions[doupgrade] && \$+functions[update-mirrors] )) && print loaded")" == loaded ]]'
FUNCTION_NAMES="$(sed -nE 's/^function ([A-Za-z_][A-Za-z0-9_-]*) *\{.*/\1/p; s/^([A-Za-z_][A-Za-z0-9_-]*)\(\).*/\1/p' "$REPO_DIR/zsh/functions.zsh")"
check "every function loads when an alias has its name" '[[ $(wc -w <<<"$FUNCTION_NAMES") -gt 20 && -z "$(env FUNCTION_NAMES="$FUNCTION_NAMES" zsh -f -c "for name in \${=FUNCTION_NAMES}; do alias \$name=\"echo a b\"; done; source \"$REPO_DIR/zsh/functions.zsh\"; for name in \${=FUNCTION_NAMES}; do [[ \$(whence -w \$name) == *function ]] || echo \$name; done" 2>&1)" ]]'

git -C "$WORK/tree" init -q && git -C "$WORK/tree" add keep/other.txt && git -C "$WORK/tree" -c user.name=t -c user.email=t@t commit -qm init
check "git-hide hides a tracked file" 'zrun "git-hide keep/other.txt" && echo x >> "$WORK/tree/keep/other.txt" && [[ -z "$(git -C "$WORK/tree" status --porcelain keep)" && "$(zrun git-hidden)" == keep/other.txt ]]'
check "git-unhide shows it again" 'zrun "git-unhide keep/other.txt" && [[ -n "$(git -C "$WORK/tree" status --porcelain keep)" ]]'

ln -s "$REPO_DIR/.zshrc" "$WORK/home/.zshrc"
zshrc_out="$(env -i HOME="$WORK/home" PATH="/usr/bin:/bin" TERM=dumb ZDOTDIR="$WORK/home" zsh -i -c " alias LL; print \$DOTFILES; (( \$+functions[doupgrade] )) && print has-doupgrade" 2>&1)"
check ".zshrc loads without oh-my-zsh and prints no error" '[[ "$zshrc_out" != *"not found"* && "$zshrc_out" != *rror* ]] || { echo "$zshrc_out"; false; }'
check ".zshrc finds the repo and the functions" '[[ "$zshrc_out" == *"$REPO_DIR"* && "$zshrc_out" == *has-doupgrade* ]]'
check ".zshrc sets the lsd aliases" '[[ "$zshrc_out" == *"LL='"'"'lsd -la --git'"'"'"* ]]'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
