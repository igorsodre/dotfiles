#!/usr/bin/env bash
# Runs zsh/apt-mirror.py in an Ubuntu container with TUXEDO OS's sources and a Linux Mint style .list (needs Docker and network).
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
exec docker run --rm --label dotfiles-test=apt-mirror -v "$REPO_DIR:/r:ro" ubuntu:24.04 bash -c "$(cat <<'INNER'
set -uo pipefail
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }
apt-get update -qq >/dev/null && apt-get install -y -qq python3 ca-certificates tzdata curl zsh language-pack-pt-base >/dev/null 2>&1 || exit 2
export LANG=pt_BR.UTF-8
ln -sf /usr/share/zoneinfo/America/Sao_Paulo /etc/localtime
D=/etc/apt/sources.list.d A=/r/zsh/apt-mirror.py TUX=https://mirrors.tuxedocomputers.com/ubuntu/mirror
rm -f $D/ubuntu.sources
printf 'Types: deb\nURIs: %s/archive.ubuntu.com/ubuntu\nSuites: noble noble-updates\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n\nTypes: deb\nURIs: %s/security.ubuntu.com/ubuntu\nSuites: noble-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' $TUX $TUX > $D/tuxedo-ubuntu-mirrors.sources
printf 'Types: deb\nURIs: https://txos.tuxedocomputers.com/ubuntu-plasma\nSuites: noble noble-updates\nComponents: main\nTrusted: yes\n' > $D/tuxedo.sources
printf '# deb http://archive.ubuntu.com/ubuntu noble-backports main\ndeb [arch=amd64] http://archive.ubuntu.com/ubuntu noble-backports main\n' > $D/mint-style.list
cp -a $D /tmp/before

python3 $A --dry-run > /tmp/dry 2>&1
check "the built-in speed test ranks mirrors without rate-mirrors" 'grep -q "MB/s" /tmp/dry'
check "a dry run names the change and writes nothing" 'grep -q "tuxedo-ubuntu-mirrors.sources: $TUX/archive" /tmp/dry && diff -r /tmp/before $D >/dev/null'

(
	source /r/setup/lib/core.sh && source /r/setup/lib/os.sh && source /r/setup/lib/fonts.sh && source /r/setup/steps/linux.sh
	OS=linux DRY_RUN=0 RUN_DIR=$(mktemp -d)
	install_rate_mirrors >/tmp/install-rm 2>&1
) && ln -sf /root/.local/bin/rate-mirrors /usr/local/bin/rate-mirrors
check "install_rate_mirrors installs the checked release" '[[ -x /root/.local/bin/rate-mirrors ]] || { cat /tmp/install-rm; false; }'
python3 $A > /tmp/run1 2>&1;
uri() { awk -v f="$1" '/^URIs:/ { n++; if (n == f) print $2 }' $D/tuxedo-ubuntu-mirrors.sources; }
check "a run with rate-mirrors finishes and apt-get update passes" 'grep -q "^done" /tmp/run1 && ! grep -q "built-in\|MB/s" /tmp/run1 || { tail /tmp/run1; false; }'
check "the archive entry moves to a Brazilian mirror" '[[ "$(uri 1)" != "$TUX/archive.ubuntu.com/ubuntu" ]] && grep -qF "$(uri 1)" <(curl -s http://mirrors.ubuntu.com/BR.txt)'
check "the security entry and TUXEDO's own repository stay" '[[ "$(uri 2)" == "$TUX/security.ubuntu.com/ubuntu" ]] && cmp -s /tmp/before/tuxedo.sources $D/tuxedo.sources'
check "a .list entry moves, its options and the commented line stay" 'grep -q "^deb \[arch=amd64\] $(uri 1) noble-backports main" $D/mint-style.list && grep -q "^# deb http://archive.ubuntu.com/ubuntu noble-backports" $D/mint-style.list'
check "the old files are kept outside sources.list.d" 'compgen -G "/var/backups/dotfiles-apt-mirror/*/etc/apt/sources.list.d/tuxedo-ubuntu-mirrors.sources" >/dev/null && ! ls $D | grep -q bak'
first=$(uri 1)/
python3 - > /tmp/keep 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.rank = lambda *a: ["http://archive.ubuntu.com/ubuntu/", "https://ubuntu.letscloud.io/ubuntu/", "$(uri 1)/", "$TUX/archive.ubuntu.com/ubuntu/"]
sys.argv = ["apt-mirror.py", "--dry-run"]; m.main()
PYTEST
check "a run keeps the current mirror while it ranks in the top three" 'grep -q "^ok: the archive already uses $(uri 1)/" /tmp/keep'
python3 - > /tmp/keep4 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.rank = lambda *a: ["http://archive.ubuntu.com/ubuntu/", "https://ubuntu.letscloud.io/ubuntu/", "$TUX/archive.ubuntu.com/ubuntu/", "$(uri 1)/"]
sys.argv = ["apt-mirror.py", "--dry-run"]; m.main()
PYTEST
check "a current mirror ranked fourth is replaced" 'grep -q "> http://archive.ubuntu.com/ubuntu$" /tmp/keep4'
printf 'deb http://localhost:3142/archive.ubuntu.com/ubuntu noble main\n' > $D/cache.list
printf 'Types: deb\nURIs:http://archive.ubuntu.com/ubuntu\nSuites: noble-proposed\nComponents: main\nEnabled: yes\n' > $D/nospace.sources
python3 $A --country US > /tmp/run3 2>&1
check "a later run with another country still finds the mirror it chose" 'grep -q "^done" /tmp/run3 && [[ "$(awk "/^URIs:/ { sub(/^URIs: ?/, \"\"); print }" $D/nospace.sources)" == "$(uri 1)" ]]'
check "a local cache URI with a port stays" 'grep -q "localhost:3142" $D/cache.list'
check "URIs: without a space is rewritten" '! grep -q "archive.ubuntu.com" $D/nospace.sources'
rm -f $D/cache.list
cp $D/nospace.sources /tmp/before/nospace.sources.later
python3 $A --restore > /tmp/restore 2>&1
cmp -s $D/nospace.sources <(printf 'Types: deb\nURIs:http://archive.ubuntu.com/ubuntu\nSuites: noble-proposed\nComponents: main\nEnabled: yes\n') && rm $D/nospace.sources /tmp/before/nospace.sources.later
check "--restore puts back each file as it was before the first run, also one first changed later" 'diff -r /tmp/before $D'
printf 'deb http://unreachable.invalid/ubuntu noble main\n' > $D/dead.list
python3 - > /tmp/dead 2>&1 <<PYTEST
import importlib.util
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print("verdict", m.apt_update("http://unreachable.invalid/ubuntu/"))
PYTEST
rm -f $D/dead.list
check "under a Portuguese locale an unreachable mirror still counts as failed" 'grep -q "verdict False" /tmp/dead && grep -q "^Err:" /tmp/dead'
check "a full restore removes the backups" '! compgen -G "/var/backups/dotfiles-apt-mirror/*" >/dev/null'
check "an unknown country fails with a message" '! python3 $A --country ZZ > /tmp/zz 2>&1 && grep -q "cannot get the Ubuntu mirror list for ZZ" /tmp/zz'
printf 'Types: deb\nURIs: http://archive.ubuntu.com/ubuntu\nSuites: noble\nComponents: main\nEnabled: no\n' > $D/disabled.sources
check "a disabled entry is left alone" 'python3 $A --dry-run > /tmp/dis 2>&1; grep -q "tuxedo-ubuntu-mirrors.sources:" /tmp/dis && ! grep -q disabled.sources /tmp/dis'
python3 - > /tmp/stale 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.rank = lambda *a: ["$TUX/archive.ubuntu.com/ubuntu/", "http://archive.ubuntu.com/ubuntu/"]
m.updates_date = lambda mirror, codename: 1e9 - (5 * 86400 if mirror.startswith("$TUX") else 0)
sys.argv = ["apt-mirror.py", "--dry-run"]; m.main()
PYTEST
check "a mirror days behind archive.ubuntu.com is skipped" 'grep -q "^skipped $TUX/archive.ubuntu.com/ubuntu/: 5 days behind" /tmp/stale && grep -q "> http://archive.ubuntu.com/ubuntu$" /tmp/stale'
python3 - > /tmp/inject 2>&1 <<'PYTEST'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "/r/zsh/apt-mirror.py"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
bad = "http://evil.example/ubuntu?x=\\nTrusted:yes"
listed = m.fetch
m.fetch = lambda url, timeout=15: listed(url, timeout) + bad + "\n" if "mirrors.ubuntu.com" in url else listed(url, timeout)
seen = []
m.rank = lambda candidates, *a: seen.extend(candidates) or ["http://archive.ubuntu.com/ubuntu/"]
sys.argv = ["apt-mirror.py", "--dry-run"]
m.main()
print("candidate", any("evil" in uri for uri in seen))
open("/tmp/one.sources", "w").write("Types: deb\nURIs: http://archive.ubuntu.com/ubuntu\nSuites: noble\n")
print("replaced", repr(m.replace_uris("/tmp/one.sources", {"http://archive.ubuntu.com/ubuntu"}, "http://x.example/a\\nTrusted:yes")))
PYTEST
check "a mirror list line that is not a plain URL is skipped" 'grep -q "skipped a mirror list line" /tmp/inject && grep -q "^candidate False" /tmp/inject'
check "a backslash in the new URI is written as it is" 'grep -qF "URIs: http://x.example/a\\\\nTrusted:yes" /tmp/inject || { cat /tmp/inject; false; }'
mv $D/mint-style.list /tmp/mint-style.list
python3 - > /tmp/https 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
calls = []
m.rank = lambda candidates, codename, arch, protocols: calls.append(protocols) or ["https://ubuntu.letscloud.io/ubuntu/"]
m.updates_date = lambda *a: 1e9
sys.argv = ["apt-mirror.py", "--dry-run"]; m.main()
print("protocols", calls)
PYTEST
mv /tmp/mint-style.list $D/mint-style.list
check "https entries are ranked against https mirrors only" 'grep -qF "protocols [['"'https'"']]" /tmp/https || { cat /tmp/https; false; }'
cp -a $D /tmp/before-fail
python3 - > /tmp/fail 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.rank = lambda *a: ["https://ubuntu.letscloud.io/ubuntu/"]
m.updates_date = lambda *a: 1e9
real = m.apt_update
m.apt_update = lambda mirror=None: False if mirror else real()
sys.argv = ["apt-mirror.py"]; m.main()
PYTEST
check "a failed run puts the files back and keeps no backup or chosen mirror" 'grep -q "did not reach" /tmp/fail && diff -r /tmp/before-fail $D >/dev/null && ! compgen -G "/var/backups/dotfiles-apt-mirror/*" >/dev/null || { cat /tmp/fail; ls -R /var/backups/dotfiles-apt-mirror; false; }'
mv $D/mint-style.list /tmp/mint-style.list
python3 - > /tmp/fallback 2>&1 <<PYTEST
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
calls = []
def rank(candidates, codename, arch, protocols):
    calls.append(protocols)
    return ["https://stale.example/ubuntu/"] if protocols == ["https"] else ["https://stale.example/ubuntu/", "http://fresh.example/ubuntu/"]
m.rank = rank
m.updates_date = lambda mirror, codename: 1e9 - (5 * 86400 if "stale" in mirror else 0)
sys.argv = ["apt-mirror.py", "--dry-run"]; m.main()
print("protocols", calls)
PYTEST
mv /tmp/mint-style.list $D/mint-style.list
check "with no fresh https mirror, http mirrors are tested too" 'grep -qF "protocols [['"'https'"'], ['"'https'"', '"'http'"']]" /tmp/fallback && grep -q "no https mirror is fast and up to date" /tmp/fallback && grep -q "> http://fresh.example/ubuntu$" /tmp/fallback || { cat /tmp/fallback; false; }'
python3 - > /tmp/keys 2>&1 <<PYTEST
import importlib.util
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.mirror_key("https://Mirror.Example.br:443/Ubuntu") == m.mirror_key("https://mirror.example.br/Ubuntu/"),
      m.mirror_key("http://a.example:8080/ubuntu/") != m.mirror_key("http://a.example/ubuntu/"),
      bool(m.MIRROR_URL.match("http://mirror.vcu.edu/pub/gnu+linux/ubuntu/")))
PYTEST
check "rate-mirrors lines match candidates by host case and default port, and a + path is a plain URL" 'grep -qx "True True True" /tmp/keys || { cat /tmp/keys; false; }'
cp -a $D /tmp/before-stuck
python3 - > /tmp/stuck 2>&1 <<PYTEST
import importlib.util, subprocess, sys
spec = importlib.util.spec_from_file_location("m", "$A"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.rank = lambda *a: ["https://ubuntu.letscloud.io/ubuntu/"]
m.updates_date = lambda *a: 1e9
m.apt_update = lambda mirror=None: False
real = m.sudo
def sudo(*command, **kwargs):
    if command[0] == "install" and "/var/backups/" in command[3]:
        raise subprocess.CalledProcessError(1, command)
    return real(*command, **kwargs)
m.sudo = sudo
sys.argv = ["apt-mirror.py"]; m.main()
PYTEST
check "a failed put-back names the backup and shows no traceback" 'grep -q "putting back the old files did not finish; they are in /var/backups/dotfiles-apt-mirror/" /tmp/stuck && ! grep -q Traceback /tmp/stuck || { cat /tmp/stuck; false; }'
python3 $A --restore > /tmp/restore2 2>&1
check "--restore recovers after a failed put-back" 'diff -r /tmp/before-stuck $D >/dev/null || { cat /tmp/restore2; false; }'
zone() { ln -sf "/usr/share/zoneinfo/$1" /etc/localtime; python3 -c "import importlib.util; s = importlib.util.spec_from_file_location('m', '$A'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); print(m.country_from_timezone())"; }
check "the country comes from the zone name, also for a linked zone and an old name" '[[ "$(zone Europe/Bratislava) $(zone Asia/Calcutta) $(zone America/Sao_Paulo)" == "SK IN BR" ]] || { zone Europe/Bratislava; zone Asia/Calcutta; false; }'
DOTFILES=/r zsh -fc "source /r/zsh/functions.zsh; update-mirrors --country ZZ" > /tmp/zsh-out 2>&1
check "update-mirrors runs apt-mirror.py on Ubuntu" 'grep -q "mirror list for ZZ" /tmp/zsh-out || { cat /tmp/zsh-out; false; }'
[[ $FAILS == 0 ]]
INNER
)"
