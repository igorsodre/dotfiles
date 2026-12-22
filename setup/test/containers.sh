#!/usr/bin/env bash
# Runs setup.sh in throwaway containers (Arch, Ubuntu 26.04, Fedora, openSUSE Tumbleweed) and checks the results.
# Usage: setup/test/containers.sh [--steps a,b] [distro...]     distros: arch ubuntu fedora opensuse
# Needs Docker. Each run downloads packages inside its container; nothing on this machine changes except the output folder.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/../.." && pwd)"
STEPS="system,packages,devtools,asdf-migrate,shell,git,services"
DISTROS=()
while [[ $# -gt 0 ]]; do
	case "$1" in
		--steps) STEPS="$2"; shift ;;
		*) DISTROS+=("$1") ;;
	esac
	shift
done
[[ ${#DISTROS[@]} -gt 0 ]] || DISTROS=(arch ubuntu fedora opensuse)
RUN_LABEL="dotfiles-setup-$$"
OUT="${OUT_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-containers.XXXXXX")}"
mkdir -p "$OUT"
echo "output: $OUT"

image_of() {
	case "$1" in
		arch) echo archlinux:latest ;;
		ubuntu) echo ubuntu:26.04 ;;
		fedora) echo fedora:45 ;;
		opensuse) echo opensuse/tumbleweed:latest ;;
	esac
}

# The copy keeps the repo's files but not .git or the large wallpaper folder; links may point at missing files.
REPO_COPY="$OUT/repo"
rm -rf "$REPO_COPY" && mkdir -p "$REPO_COPY"
(cd "$REPO_DIR" && tar --exclude=./.git --exclude=./f/Wallpapers -cf - .) | tar -xf - -C "$REPO_COPY"

run_distro() {
	local distro="$1" image
	image="$(image_of "$distro")"
	mkdir -p "$OUT/$distro"
	docker run --rm --label claude-probe=dotfiles-setup --label "dotfiles-run=$RUN_LABEL" -v "$REPO_COPY:/repo:ro" -v "$OUT/$distro:/out" \
		-e STEPS="$STEPS" "$image" bash /repo/setup/test/in-container.sh > "$OUT/$distro/console.log" 2>&1
	echo "$distro: exit $? ($(tail -n 1 "$OUT/$distro/console.log"))"
}

# Background jobs ignore Ctrl-C, so the containers of this run are removed here.
stop_containers() {
	local ids
	local pid
	for pid in $(jobs -p); do pkill -TERM -P "$pid"; kill "$pid"; done 2>/dev/null
	ids="$(docker ps -aq --filter "label=dotfiles-run=$RUN_LABEL")"
	[[ -z "$ids" ]] || docker rm -f $ids >/dev/null
	exit 130
}
trap stop_containers INT TERM
for distro in "${DISTROS[@]}"; do run_distro "$distro" & done
wait
for distro in "${DISTROS[@]}"; do
	echo "== $distro"
	grep -E '^(ok|FAIL) ' "$OUT/$distro/console.log"
done
! grep -q '^FAIL ' "$OUT"/*/console.log
