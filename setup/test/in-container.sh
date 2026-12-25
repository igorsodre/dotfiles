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
	zypper --non-interactive -q install --force-resolution sudo shadow gawk findutils diffutils >/dev/null
fi
useradd -m -s /bin/bash tester
printf 'Defaults:tester verifypw=any\ntester ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/tester
chmod 440 /etc/sudoers.d/tester
cp -a /repo /home/tester/dotfiles && chown -R tester: /home/tester/dotfiles

# An apt machine set up by hand before: VS Code's repository with another key file, which setup must keep and not duplicate.
if command -v apt-get >/dev/null; then
	curl -fsSL -o /usr/share/keyrings/microsoft-old.asc https://packages.microsoft.com/keys/microsoft.asc
	echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/microsoft-old.asc] https://packages.microsoft.com/repos/code stable main" > /etc/apt/sources.list.d/vscode.list
fi

as_tester() { sudo -u tester -H bash -lc "cd ~/dotfiles && FORCE_DESKTOP=1 FORCE_PLASMA=1 DOTFILES_TEST_SKIP_FLATPAK=1 $*"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fi; }

# Files that exist and their sizes, without the folders that refresh commands rewrite on every run.
file_list() {
	find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /dev -o -path /run -o -path /out -o -path /var/log -o -path /var/cache \
		-o -path /var/lib/pacman/sync -o -path /var/lib/apt/lists -o -path /var/lib/rpm -o -path /usr/lib/sysimage -o -path /var/lib/dnf -o -path /var/lib/zypp \
		-o -path /home/tester/.local/state -o -path /home/tester/.cache -o -path /home/tester/.rustup -o -path '/home/tester/.local/share/mise/*' \
		-o -name .git \) -prune -o -printf '%p %y %s\n' 2>/dev/null | sort
}
as_tester ./setup.sh --only "$STEPS" > /out/run1.log 2>&1
run1=$?
file_list > /tmp/before-run2
as_tester ./setup.sh --only "$STEPS" > /out/run2.log 2>&1
run2=$?
file_list > /tmp/after-run2
run2_files="$(comm -3 /tmp/before-run2 /tmp/after-run2 | head -n 20)"
snapshot() {
	find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var/tmp -o -path /dev -o -path /run -o -path /out -o -path /var/log -o -path /var/cache \
		-o -path /home/tester/.local/state -o -path /home/tester/.cache \) -prune -o -printf '%p %s %T@ %C@\n' 2>/dev/null | sort
}
snapshot > /tmp/before-dry-run
as_tester ./setup.sh --dry-run --only "$STEPS" > /out/dry.log 2>&1
snapshot > /tmp/after-dry-run
changed="$(comm -3 /tmp/before-dry-run /tmp/after-dry-run | head)"

check "first run has no failed step" '[[ $run1 == 0 ]]'
check "second run has no failed step" '[[ $run2 == 0 ]]'
# Commands that refresh or check run every time; anything else in the second run is a change.
repeated="$(grep -E '^  \+ ' /out/run2.log | grep -vE 'pacman -Sy --needed --noconfirm archlinux-keyring|pacman -Su |apt-get update|apt-get upgrade|dnf upgrade|zypper .*(refresh|dist-upgrade|update$)|rpm --import|git -C .* pull|rustup component add|mise install|vscode/install.sh' || true)"
check "second run runs no change command" '[[ -z "$repeated" ]] || { echo "$repeated" | head; false; }'
check "second run adds, removes or resizes no file" '[[ -s /tmp/before-run2 && -z "$run2_files" ]] || { echo "$run2_files"; false; }'
if command -v apt-get >/dev/null; then
	check "apt keeps an existing VS Code source and still updates" '[[ ! -e /etc/apt/sources.list.d/vscode.sources ]] && apt-get update -qq >/dev/null 2>&1'
fi
check "dry run changes no file" '[[ -s /tmp/before-dry-run && -z "$changed" ]] || { echo "$changed"; false; }'
check "dry run has no failed step" 'grep -q "^  ok " /out/dry.log && ! grep -q "FAILED" /out/dry.log'
check "Claude Code is installed" 'as_tester "PATH=\$HOME/.local/bin:\$PATH claude --version" >/dev/null 2>&1'
check "Albert is installed" 'command -v albert >/dev/null'
check "the home .zshrc links into the repo" '[[ "$(readlink /home/tester/.zshrc)" == /home/tester/dotfiles/.zshrc ]]'
check "no nested links inside the repo" '[[ -z "$(find /home/tester/dotfiles -type l)" ]]'

# A package that does not exist must fail only the packages step, and the summary must name it.
sed -i '/^dev|gh|/i dev|missing|dotfiles-no-such-package|dotfiles-no-such-package|dotfiles-no-such-package|dotfiles-no-such-package' /home/tester/dotfiles/setup/packages.txt
as_tester ./setup.sh --only packages,git > /out/bad.log 2>&1
bad=$?
check "a missing package fails only the packages step" '[[ $bad == 2 ]] && grep -q "FAILED packages" /out/bad.log && grep -q "ok     git" /out/bad.log'
check "the summary names the missing package" 'sed -n "/summary ===/,\$p" /out/bad.log | grep -q dotfiles-no-such-package'
sed -i '/^dev|missing|/d' /home/tester/dotfiles/setup/packages.txt

# A package this system does not have comes from its mise or uv alternative instead, once.
sed -i '/^dev|gh|/i dev|alt-mise|dotfiles-no-such-package/mise:lazygit|dotfiles-no-such-package/mise:lazygit|dotfiles-no-such-package/mise:lazygit|dotfiles-no-such-package/mise:lazygit\ndev|alt-uv|dotfiles-no-such-package/uv:ranger-fm|dotfiles-no-such-package/uv:ranger-fm|dotfiles-no-such-package/uv:ranger-fm|dotfiles-no-such-package/uv:ranger-fm' /home/tester/dotfiles/setup/packages.txt
as_tester ./setup.sh --only packages > /out/alt1.log 2>&1
alt1=$?
as_tester ./setup.sh --only packages > /out/alt2.log 2>&1
alt2=$?
check "a missing package with an alternative comes from mise or uv" '[[ $alt1 == 0 ]] && grep -q "no system package" /out/alt1.log && as_tester "PATH=\$HOME/.local/bin:\$PATH mise where lazygit" >/dev/null 2>&1 && as_tester "PATH=\$HOME/.local/bin:\$PATH uv tool list" | grep -q "^ranger-fm " || { grep -E "alternative|no system package|mise|uv tool|FAILED" /out/alt1.log | head; false; }'
check "a second run leaves the alternatives as they are" '[[ $alt2 == 0 ]] && ! grep -E "^  \+ (mise use|uv tool install)" /out/alt2.log && grep "(no system package)" /out/alt2.log | grep "mise:lazygit" | grep -q "uv:ranger-fm" || { grep -E "mise|uv tool|no system package" /out/alt2.log | head; false; }'
sed -i '/^dev|alt-/d' /home/tester/dotfiles/setup/packages.txt

# The remove group removes a package nothing needs, and keeps one that others need.
if command -v pacman >/dev/null; then pacman -S --noconfirm --needed bc >/dev/null; libc=glibc
elif command -v apt-get >/dev/null; then DEBIAN_FRONTEND=noninteractive apt-get install -y -qq bc >/dev/null; libc=libc6
elif command -v dnf >/dev/null; then dnf install -y -q bc >/dev/null; libc=glibc
else zypper --non-interactive -q install bc >/dev/null; libc=glibc; fi
printf 'remove|test-free|bc|bc|bc|bc\nremove|test-needed|glibc|libc6|glibc|glibc\n' >> /home/tester/dotfiles/setup/packages.txt
as_tester ./setup.sh --only packages > /out/rm1.log 2>&1
rm1=$?
as_tester ./setup.sh --only packages > /out/rm2.log 2>&1
rm2=$?
check "the remove group removes a package nothing needs and keeps a needed one" '[[ $rm1 == 0 ]] && ! command -v bc >/dev/null && grep -q "$libc stays installed" /out/rm1.log || { grep -E "bc|stays|remove" /out/rm1.log | head; false; }'
check "a second run removes nothing" '[[ $rm2 == 0 ]] && ! grep -E "^  \+ .*(pacman -Rns|apt-get remove|dnf remove|zypper --non-interactive remove)" /out/rm2.log'
sed -i '/^remove|test-/d' /home/tester/dotfiles/setup/packages.txt

if command -v apt-get >/dev/null; then
	# dpkg -s also succeeds for a removed package.
	installed_deb() { [[ "$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" == "install ok installed" ]]; }
	check "apt-fast comes from its PPA" 'installed_deb apt-fast && grep -q "^URIs: https://ppa.launchpadcontent.net/apt-fast/stable/ubuntu/" /etc/apt/sources.list.d/apt-fast.sources'
	# setup.sh runs with pipefail, which a pipe into grep -q can break.
	if grep -q '^ID=ubuntu' /etc/os-release; then
		check "Ubuntu gets Compose v2 and buildx" 'installed_deb docker-compose-v2 && installed_deb docker-buildx'
	fi
	# Rust from the distro's packages, as on a machine set up before: only apt_rustup may replace it.
	DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rustc cargo >/dev/null 2>&1
	as_tester ./setup.sh --only packages > /out/rust.log 2>&1
	rust=$?
	check "apt_rustup replaces the distro's rustc and cargo" '[[ $rust == 0 ]] && installed_deb rustup && ! installed_deb rustc && ! installed_deb cargo || { grep -iE "rust|FAILED" /out/rust.log | head; false; }'
	# podman-docker conflicts with docker.io, so setup keeps Podman and says so.
	DEBIAN_FRONTEND=noninteractive apt-get install -y -qq podman-docker >/dev/null 2>&1
	as_tester ./setup.sh --only packages,services > /out/podman.log 2>&1
	podman=$?
	check "podman-docker skips Docker with a note" '[[ $podman == 0 ]] && installed_deb podman-docker && grep -q "podman-docker is installed" /out/podman.log || { grep -iE "docker|FAILED" /out/podman.log | head; false; }'
fi
grep -A20 'summary ===' /out/run1.log | sed 's/^/  /'
