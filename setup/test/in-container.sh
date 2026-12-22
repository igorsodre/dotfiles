#!/usr/bin/env bash
# Runs inside a test container as root: prepares a sudo user, runs setup.sh twice and a dry run, and prints ok/FAIL lines.
set -uo pipefail

if command -v pacman >/dev/null; then
	pacman -Sy --noconfirm --needed sudo >/dev/null
elif command -v apt-get >/dev/null; then
	apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo curl ca-certificates >/dev/null
elif command -v dnf >/dev/null; then
	dnf install -y -q sudo >/dev/null
elif command -v zypper >/dev/null; then
	zypper --non-interactive -q install --force-resolution sudo shadow gawk >/dev/null
fi
useradd -m -s /bin/bash tester
printf 'Defaults:tester verifypw=any\ntester ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/tester
chmod 440 /etc/sudoers.d/tester
cp -a /repo /home/tester/dotfiles && chown -R tester: /home/tester/dotfiles

as_tester() { sudo -u tester -H bash -lc "cd ~/dotfiles && FORCE_DESKTOP=1 FORCE_PLASMA=1 DOTFILES_TEST_SKIP_FLATPAK=1 $*"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fi; }

as_tester ./setup.sh --only "$STEPS" > /out/run1.log 2>&1
run1=$?
as_tester ./setup.sh --only "$STEPS" > /out/run2.log 2>&1
run2=$?
snapshot() {
	find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /dev -o -path /run -o -path /out -o -path /var/log -o -path /var/cache \
		-o -path /home/tester/.local/state -o -path /home/tester/.cache \) -prune -o -printf '%p %s %T@ %C@\n' 2>/dev/null | sort
}
snapshot > /tmp/before-dry-run
as_tester ./setup.sh --dry-run --only "$STEPS" > /out/dry.log 2>&1
snapshot > /tmp/after-dry-run
changed="$(diff /tmp/before-dry-run /tmp/after-dry-run | grep '^[<>]' | head)"

check "first run has no failed step" '[[ $run1 == 0 ]]'
check "second run has no failed step" '[[ $run2 == 0 ]]'
# Commands that refresh or check run every time; anything else in the second run is a change.
repeated="$(grep -E '^  \+ ' /out/run2.log | grep -vE 'pacman -Syu|apt-get update|zypper .*refresh|rpm --import|git -C .* pull|rustup component add|mise install|vscode/install.sh' || true)"
check "second run changes nothing" '[[ -z "$repeated" ]] || { echo "$repeated" | head; false; }'
check "dry run changes no file" '[[ -z "$changed" ]] || { echo "$changed"; false; }'
check "dry run has no failed step" 'grep -q "^  ok " /out/dry.log && ! grep -q "FAILED" /out/dry.log'
check "the home .zshrc links into the repo" '[[ "$(readlink /home/tester/.zshrc)" == /home/tester/dotfiles/.zshrc ]]'
check "no nested links inside the repo" '[[ -z "$(find /home/tester/dotfiles -type l)" ]]'

# A package that does not exist must fail only the packages step, and the summary must name it.
sed -i '/^dev|gh|/i dev|missing|dotfiles-no-such-package|dotfiles-no-such-package|dotfiles-no-such-package|dotfiles-no-such-package' /home/tester/dotfiles/setup/packages.txt
as_tester ./setup.sh --only packages,git > /out/bad.log 2>&1
bad=$?
check "a missing package fails only the packages step" '[[ $bad == 2 ]] && grep -q "FAILED packages" /out/bad.log && grep -q "ok     git" /out/bad.log'
check "the summary names the missing package" 'sed -n "/summary ===/,\$p" /out/bad.log | grep -q dotfiles-no-such-package'
grep -A20 'summary ===' /out/run1.log | sed 's/^/  /'
