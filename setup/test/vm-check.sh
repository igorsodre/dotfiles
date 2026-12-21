#!/usr/bin/env bash
# Checks the vm-share step against libvirt's test driver, which keeps its VMs in memory: no real VM changes.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/vm-check.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAILS=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }

mkdir -p "$WORK/home" "$WORK/stubs"
printf '#!/bin/sh\nwhile [ "${1#-}" != "$1" ]; do shift; done; [ $# -gt 0 ] && exec "$@"; exit 0\n' > "$WORK/stubs/sudo"
chmod +x "$WORK/stubs/sudo"
virsh -c test:///default dumpxml test > "$WORK/plain.xml"
python3 - "$WORK/plain.xml" "$WORK/shared.xml" <<'PY'
import sys
xml = open(sys.argv[1]).read()
xml = xml.replace("</devices>", "<filesystem type='mount' accessmode='passthrough'><driver type='virtiofs'/>"
                  "<source dir='/x/Shared'/><target dir='Shared'/></filesystem></devices>")
xml = xml.replace("<memory ", "<memoryBacking><source type='memfd'/><access mode='shared'/></memoryBacking><memory ", 1)
open(sys.argv[2], "w").write("<node>" + xml + "</node>")
PY

vm_share() {
	env HOME="$WORK/home" PATH="$WORK/stubs:$PATH" LIBVIRT_URI="$1" bash "$REPO_DIR/setup.sh" vm-share "$2" < /dev/null > "$WORK/out" 2>&1
}

vm_share test:///default test
status=$?
check "a VM without the share gets it" '[[ $status == 0 ]] && grep -q "+ virt-xml .*--memorybacking source.type=memfd,access.mode=shared" "$WORK/out" && grep -q "+ virt-xml .*target.dir=Shared" "$WORK/out" || { cat "$WORK/out"; false; }'
check "the shared folder is created" '[[ -d "$WORK/home/Shared" ]]'
check "the summary says to restart the VM" 'grep -q "the VM test" "$WORK/out"'

vm_share "test://$WORK/shared.xml" test
status=$?
check "a VM that has the share is left alone" '[[ $status == 0 ]] && ! grep -q "+ virt-xml" "$WORK/out" || { cat "$WORK/out"; false; }'

vm_share test:///default missing-vm
status=$?
check "an unknown VM fails the step" '[[ $status != 0 ]] && grep -q "no VM named missing-vm" "$WORK/out"'

vm_share test:///default ""
status=$?
check "no VM name prints the usage" '[[ $status != 0 ]] && grep -q "usage: ./setup.sh vm-share" "$WORK/out"'

echo "$FAILS failed"
[[ $FAILS == 0 ]]
