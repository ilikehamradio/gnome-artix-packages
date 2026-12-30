#!/bin/bash
# Controls a headless test VM.
#   start [init] | stop | wait [seconds] | ssh [cmd] | push <file> <remote> | reboot
#   shot <name> | key <qemu-key> | type <text> | qmp <json> | status
# LAB_INSTANCE (default 0) selects one of several VMs that can run side by side;
# each has its own disk, sockets and forwarded ports (SSH 22630+n, RDP 33890+n).
# LAB_REBOOT_READY_TIMEOUT (default 90 seconds) bounds SSH readiness before reboot.
# LAB_WRITE_LIMIT (bytes per second) caps what a VM writes to its disk, for hosts
# whose drive cannot keep up with several VMs installing packages at once.
# tests/.vm/local.env, if there is one, sets this machine's own defaults for the
# LAB_ variables (it is not in git); what the caller exports still wins.
D="$(cd "$(dirname "$0")" && pwd)"; V="$D/.vm"
[ ! -f "$V/local.env" ] || . "$V/local.env"
I=${LAB_INSTANCE:-0}
PORT=$((22630 + I)); RDP=$((33890 + I))
SSHOPTS=(-q -i "$V/id_lab" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o LogLevel=ERROR)
qmp() { { echo '{"execute":"qmp_capabilities"}'; cat; sleep 0.5; } | socat - UNIX-CONNECT:"$V/qmp-$I.sock"; }
hmp() { echo "{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"$1\"}}" | qmp >/dev/null; }
# Readiness probes have a wall-clock budget, even when SSH connects but stalls.
# Preserve the last probe error alongside the per-instance serial log.
probe() {
  local limit=$1 rc; shift
  (( limit > 0 )) || return 1
  (( limit > 8 )) && limit=8
  timeout --kill-after=1s "${limit}s" ssh "${SSHOPTS[@]:1}" -o BatchMode=yes \
    -p "$PORT" root@127.0.0.1 "$@" 2>"$V/ssh-$I.log"
  rc=$?
  if (( rc != 0 )); then
    printf 'SSH probe exited %s (limit %ss)\n' "$rc" "$limit" >> "$V/ssh-$I.log"
  fi
  return "$rc"
}
boot_id() {
  local id
  id=$(probe "$1" cat /proc/sys/kernel/random/boot_id) || return 1
  if [[ ! $id =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
    echo "Invalid boot ID returned by guest" > "$V/ssh-$I.log"
    return 1
  fi
  printf '%s\n' "$id"
}
diagnose() {
  echo "vmctl: $1 (instance $I, SSH port $PORT)" >&2
  if [ -f "$V/qemu-$I.pid" ] && kill -0 "$(cat "$V/qemu-$I.pid")" 2>/dev/null; then
    echo "vmctl: QEMU process is alive" >&2
  else
    echo "vmctl: QEMU process is not running or PID is unavailable" >&2
  fi
  if [ -s "$V/ssh-$I.log" ]; then
    echo "vmctl: last SSH probe error:" >&2
    tail -n 20 "$V/ssh-$I.log" >&2
  fi
  if [ -f "$V/serial-$I.log" ]; then
    echo "vmctl: last serial output:" >&2
    tail -n 40 "$V/serial-$I.log" >&2
  fi
}
valid_timeout() {
  [[ $1 =~ ^[1-9][0-9]*$ ]] || { echo "vmctl: invalid timeout: $1" >&2; return 1; }
}
pause_until() {
  local remaining=$(( $1 - SECONDS ))
  (( remaining > 3 )) && remaining=3
  if (( remaining > 0 )); then sleep "$remaining"; fi
}
wait_ready() {
  local budget=$1 stage=$2 kind=$3 deadline out
  valid_timeout "$budget" || return 2
  deadline=$((SECONDS + budget))
  while (( SECONDS < deadline )); do
    if [[ $kind = boot ]]; then
      if out=$(boot_id "$((deadline - SECONDS))"); then printf '%s\n' "$out"; return 0; fi
    elif probe "$((deadline - SECONDS))" true; then
      return 0
    fi
    pause_until "$deadline"
  done
  diagnose "$stage: SSH not ready after ${budget}s"
  return 1
}
case "$1" in
start)
  init=${2:-$(cat "$V/init-$I" 2>/dev/null || echo dinit)}; echo "$init" > "$V/init-$I"
  [ -f "$V/run-$I.qcow2" ] || qemu-img create -q -f qcow2 -b "base-$init.qcow2" -F qcow2 "$V/run-$I.qcow2"
  if [ -w /dev/kvm ]; then accel=(-enable-kvm -cpu host); else accel=(-accel tcg,thread=multi -cpu max); echo "vmctl: no KVM, using slow emulation" >&2; fi
  : > "$V/audio-$I.wav"
  qemu-system-x86_64 -name "gnome-artix-test-$I" "${accel[@]}" -smp "${LAB_CPUS:-4}" -m "${LAB_MEM:-6G}" \
    -kernel "$V/vmlinuz-$init" -initrd "$V/initramfs-$init.img" \
    -append "root=/dev/vda rw console=tty0 console=ttyS0 loglevel=4" \
    -drive file="$V/run-$I.qcow2",if=virtio,format=qcow2,cache=unsafe${LAB_WRITE_LIMIT:+,throttling.bps-write=$LAB_WRITE_LIMIT} \
    -device virtio-vga -display none \
    -device intel-hda -device hda-output,audiodev=snd -audiodev wav,id=snd,path="$V/audio-$I.wav" \
    -device qemu-xhci,id=xhci \
    -device virtio-keyboard-pci -device virtio-tablet-pci \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$PORT-:22,hostfwd=tcp:127.0.0.1:$RDP-:3389 \
    -serial file:"$V/serial-$I.log" -qmp unix:"$V/qmp-$I.sock",server,nowait \
    -pidfile "$V/qemu-$I.pid" -daemonize ;;
stop) [ -f "$V/qemu-$I.pid" ] && kill "$(cat "$V/qemu-$I.pid")" 2>/dev/null; rm -f "$V/qemu-$I.pid" ;;
wait) wait_ready "${2:-180}" "initial boot" ssh ;;
ssh) shift; ssh "${SSHOPTS[@]}" -p "$PORT" root@127.0.0.1 "$@" ;;
push) scp "${SSHOPTS[@]}" -P "$PORT" -r "$2" "root@127.0.0.1:$3" ;;
# Waits until the VM answers with a new boot id: an SSH answer alone can come
# from the system that was asked to reboot and has not gone down yet, or never
# did because the reboot was lost with the SSH session that asked for it.
reboot)
  t=${2:-240}; valid_timeout "$t" || exit 2
  # Provisioning can leave the network temporarily unavailable. Do not attempt
  # to reboot until a valid old boot ID has been obtained.
  old=$(wait_ready "${LAB_REBOOT_READY_TIMEOUT:-90}" "before reboot" boot) || exit $?
  deadline=$((SECONDS + t)); next_request=$SECONDS; cur=$old
  while (( SECONDS < deadline )); do
    if [[ $cur = "$old" ]] && (( SECONDS >= next_request )); then
      next_request=$((SECONDS + 60))
      # A lost SSH connection is expected during a reboot; only a different
      # guest boot ID below is sufficient evidence of success.
      probe "$((deadline - SECONDS))" 'sync; setsid sh -c "sleep 1; reboot" >/dev/null 2>&1 </dev/null &' || true
    fi
    pause_until "$deadline"
    (( SECONDS < deadline )) || break
    if cur=$(boot_id "$((deadline - SECONDS))"); then
      [[ $cur = "$old" ]] || exit 0
    else
      cur=
    fi
  done
  diagnose "after reboot: no new boot ID after ${t}s (old boot ID: $old)"
  exit 1 ;;

shot) mkdir -p "$V/shots"; echo "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$V/shots/$2.png\",\"format\":\"png\"}}" | qmp >/dev/null; echo "$V/shots/$2.png" ;;
key) hmp "sendkey $2" ;;
type) for ((i=0;i<${#2};i++)); do c="${2:i:1}"; case "$c" in ' ') c=spc;; '-') c=minus;; '.') c=dot;; '/') c=slash;; [A-Z]) c="shift-${c,,}";; esac; hmp "sendkey $c"; done ;;
qmp) echo "$2" | qmp ;;
status) echo '{"execute":"query-status"}' | qmp | grep -o '"status": *"[a-z-]*"' | cut -d'"' -f4 ;;
rdpport) echo "$RDP" ;;
*) sed -n '2,6p' "$0"; exit 2 ;;
esac
