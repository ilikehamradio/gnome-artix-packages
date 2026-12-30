#!/bin/bash
# Exercise the controller with a fake SSH client, without requiring a VM.
set -euo pipefail
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cp "$(dirname "$0")/vmctl.sh" "$T/"
mkdir -p "$T/.vm" "$T/bin"
export PATH="$T/bin:$PATH" MOCK_STATE="$T/state" LAB_INSTANCE=0
export LAB_REBOOT_READY_TIMEOUT=6
cat > "$T/bin/ssh" <<'MOCK'
#!/bin/bash
case "${*: -1}" in
  true)
    if [[ $MOCK_MODE = stalled ]]; then sleep 30; fi
    if [[ $MOCK_MODE = offline ]]; then echo 'Connection refused' >&2; exit 255; fi
    exit 0 ;;
  /proc/sys/kernel/random/boot_id)
    n=$(cat "$MOCK_STATE" 2>/dev/null || echo 0)
    echo "$((n+1))" > "$MOCK_STATE"
    if [[ $MOCK_MODE = offline || ( $MOCK_MODE = transient && $n = 0 ) ]]; then
      echo 'Connection refused' >&2; exit 255
    fi
    if [[ $MOCK_MODE = invalid ]]; then echo garbage; exit 0; fi
    if [[ $MOCK_MODE = transient && -f "$MOCK_STATE.reboot" ]]; then
      echo 22222222-2222-2222-2222-222222222222
    else
      echo 11111111-1111-1111-1111-111111111111
    fi ;;
  *reboot*) touch "$MOCK_STATE.reboot"; exit 255 ;;
  *) exit 99 ;;
esac
MOCK
chmod +x "$T/bin/ssh"
run() { bash "$T/vmctl.sh" "$@"; }
fail() { if run "$@" >"$T/out" 2>&1; then echo "Expected failure: $*" >&2; exit 1; fi; }
export MOCK_MODE=transient
run wait 2
run reboot 8
test -f "$MOCK_STATE.reboot"
rm -f "$MOCK_STATE" "$MOCK_STATE.reboot"
export MOCK_MODE=offline LAB_REBOOT_READY_TIMEOUT=1
fail reboot 5
grep -q 'before reboot: SSH not ready' "$T/out"
grep -q 'Connection refused' "$T/out"
test ! -e "$MOCK_STATE.reboot"
fail wait 1
grep -q 'initial boot: SSH not ready' "$T/out"
export MOCK_MODE=invalid
fail reboot 5
grep -q 'Invalid boot ID' "$T/out"
export MOCK_MODE=unchanged
fail reboot 4
grep -q 'after reboot: no new boot ID' "$T/out"
export MOCK_MODE=stalled
start=$SECONDS
fail wait 1
(( SECONDS - start < 5 ))
grep -q 'SSH probe exited 124' "$T/out"
echo 'vmctl readiness tests passed'
