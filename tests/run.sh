#!/bin/bash
# End-to-end test of the packages in out/ on a fresh Artix dinit VM.
#   run.sh <userspawn|turnstile> [hostlike|toolbox|toolbox-old]
#   KEEP=1 leaves the VM running afterwards, for a look around (vmctl.sh ssh / stop)
set -euo pipefail
cd "$(dirname "$0")"
variant=${1:?usage: run.sh <userspawn|turnstile> [hostlike|toolbox|toolbox-old]}; flavour=${2:-}
label=$variant${flavour:+-$flavour}
ls ../out/*.pkg.tar.zst >/dev/null
[ -f .vm/base.qcow2 ] || ./build-image.sh
./vmctl.sh stop 2>/dev/null || true
rm -f .vm/run.qcow2
trap './vmctl.sh ssh "tail -n 300 /var/log/everything.log" > ".vm/$label-syslog.txt" 2>/dev/null || true; [ -n "${KEEP:-}" ] || ./vmctl.sh stop || true' EXIT
./vmctl.sh start
./vmctl.sh wait 300
./vmctl.sh ssh 'mkdir -p /var/lib/lab/repo'
./vmctl.sh push ../out/. /var/lib/lab/repo/
./vmctl.sh push insess /var/lib/lab/insess
./vmctl.sh push fixtures /var/lib/lab/fixtures
./vmctl.sh push provision-vm.sh /var/lib/lab/provision-vm.sh
./vmctl.sh ssh "bash /var/lib/lab/provision-vm.sh $variant $flavour" > ".vm/$label-provision.log" 2>&1 || { tail -n 40 ".vm/$label-provision.log"; exit 1; }
./vmctl.sh reboot 300
./battery.sh "$label" | tee ".vm/$label-battery.log"
