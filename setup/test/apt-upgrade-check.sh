#!/usr/bin/env bash
# Runs doupgrade's apt path in an Ubuntu container while other processes hold apt's lock (needs Docker and network).
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
exec docker run --rm --label dotfiles-test=apt-upgrade -v "$REPO_DIR:/r:ro" ubuntu:24.04 bash -c "$(cat <<'INNER'
set -uo pipefail
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }
apt-get update -qq >/dev/null && apt-get install -y -qq python3 zsh psmisc procps sudo >/dev/null 2>&1 || exit 2
# hold <name> <seconds>: a process called <name> holds apt's lists lock for <seconds>.
hold() {
	rm -f /tmp/held; cp /usr/bin/python3 "/usr/local/bin/$1"
	"/usr/local/bin/$1" -c 'import fcntl, os, sys, time
fd = os.open("/var/lib/apt/lists/lock", os.O_RDWR | os.O_CREAT); fcntl.lockf(fd, fcntl.LOCK_EX)
open("/tmp/held", "w").close(); time.sleep(float(sys.argv[1]))' "$2" &
	until [[ -e /tmp/held ]]; do sleep 0.1; done
}
printf '#!/bin/sh\n[ "$*" = "stop packagekit" ] && pkill -x packagekitd\n' > /usr/local/bin/systemctl; chmod +x /usr/local/bin/systemctl
waitlocks() { DOTFILES=/r zsh -fc "source /r/zsh/functions.zsh; $1 apt-wait-for-locks"; }

check "no holder: it returns at once" 'timeout 5 zsh -fc "source /r/zsh/functions.zsh; apt-wait-for-locks"'
hold packagekitd 600
waitlocks "" > /tmp/pk 2>&1; rc=$?
check "PackageKit holding the lock is stopped and the wait ends" '[[ $rc == 0 ]] && grep -q "PackageKit holds" /tmp/pk && ! pgrep -x packagekitd >/dev/null'
hold dpkg-helper 7
s=$SECONDS; waitlocks "" > /tmp/wait 2>&1; rc=$?
check "another holder is waited for until it lets go" '[[ $rc == 0 ]] && (( SECONDS - s >= 5 )) && grep -q "Waiting for dpkg-helper" /tmp/wait'
hold stuck-apt 600
waitlocks "sleep() { :; };" > /tmp/stuck 2>&1; rc=$?
check "a holder that never lets go fails and names its pid and the kill command" '[[ $rc == 1 ]] && grep -q "stuck-apt (pid [0-9]*) still holds" /tmp/stuck && grep -q "sudo kill" /tmp/stuck'
pkill -x stuck-apt
printf '#!/bin/sh\necho "apt-fast $*" >> /tmp/apt-fast.log\nexec apt-get "$@"\n' > /usr/local/bin/apt-fast; chmod +x /usr/local/bin/apt-fast
DOTFILES=/r zsh -fc "source /r/zsh/functions.zsh; doupgrade" > /tmp/up 2>&1; rc=$?
check "doupgrade upgrades through apt-fast when it is installed" '[[ $rc == 0 ]] && grep -qx "apt-fast upgrade --with-new-pkgs -y" /tmp/apt-fast.log || { tail -5 /tmp/up; false; }'
rm /usr/local/bin/apt-fast /tmp/apt-fast.log
DOTFILES=/r zsh -fc "source /r/zsh/functions.zsh; doupgrade" > /tmp/up2 2>&1; rc=$?
check "doupgrade uses apt-get without apt-fast" '[[ $rc == 0 && ! -e /tmp/apt-fast.log ]] || { tail -5 /tmp/up2; false; }'
[[ $FAILS == 0 ]]
INNER
)"
