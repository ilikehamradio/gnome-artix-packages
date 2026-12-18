#!/bin/bash
# End-to-end test of the packages in out/ on a fresh Artix VM.
#   run.sh <dinit|openrc|runit|s6> <userspawn|turnstile|none> [hostlike|toolbox|toolbox-old|remote|next|remote-next]
#   KEEP=1 leaves the VM running afterwards, for a look around (vmctl.sh ssh / stop)
#   LAB_INSTANCE=n runs alongside other instances
set -euo pipefail
cd "$(dirname "$0")"
usage='usage: run.sh <dinit|openrc|runit|s6> <userspawn|turnstile|none> [hostlike|toolbox|toolbox-old|remote|next|remote-next]'
init=${1:?$usage}; variant=${2:?$usage}; flavour=${3:-}
label=$init-$variant${flavour:+-$flavour}
ls ../out/*.pkg.tar.zst >/dev/null
[ -f ".vm/base-$init.qcow2" ] || ./build-image.sh "$init"
./vmctl.sh stop 2>/dev/null || true
rm -f ".vm/run-${LAB_INSTANCE:-0}.qcow2"
trap './vmctl.sh ssh "tail -n 30000 /var/log/everything.log" > ".vm/$label-syslog.txt" 2>/dev/null || true; ./vmctl.sh ssh "tail -n 30000 /var/log/grd-system.log" > ".vm/$label-grd.txt" 2>/dev/null || true; [ -n "${KEEP:-}" ] || { ./vmctl.sh stop; ./rdp.sh down; } || true' EXIT
./vmctl.sh start "$init"
./vmctl.sh wait 300
./vmctl.sh ssh 'mkdir -p /var/lib/lab/repo'
./vmctl.sh push ../out/. /var/lib/lab/repo/
for f in insess fixtures provision-vm.sh svc.sh; do ./vmctl.sh push "$f" "/var/lib/lab/$f"; done
./vmctl.sh ssh "bash /var/lib/lab/provision-vm.sh $init $variant $flavour" > ".vm/$label-provision.log" 2>&1 || { tail -n 40 ".vm/$label-provision.log"; exit 1; }
./vmctl.sh reboot 300
./battery.sh "$label" | tee ".vm/$label-battery.log"
