#!/bin/bash
# Controls a headless test VM.
#   start [init] | stop | wait [seconds] | ssh [cmd] | push <file> <remote> | reboot
#   shot <name> | key <qemu-key> | type <text> | qmp <json> | status
# LAB_INSTANCE (default 0) selects one of several VMs that can run side by side;
# each has its own disk, sockets and forwarded ports (SSH 22630+n, RDP 33890+n).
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
wait) t=${2:-180}; until ssh "${SSHOPTS[@]}" -p "$PORT" root@127.0.0.1 true 2>/dev/null; do t=$((t-3)); [ "$t" -le 0 ] && { echo "vmctl: VM did not answer over SSH" >&2; exit 1; }; sleep 3; done ;;
ssh) shift; ssh "${SSHOPTS[@]}" -p "$PORT" root@127.0.0.1 "$@" ;;
push) scp "${SSHOPTS[@]}" -P "$PORT" -r "$2" "root@127.0.0.1:$3" ;;
# Waits until the VM answers with a new boot id: an SSH answer alone can come
# from the system that was asked to reboot and has not gone down yet, or never
# did because the reboot was lost with the SSH session that asked for it.
reboot) rs() { ssh "${SSHOPTS[@]}" -p "$PORT" root@127.0.0.1 "$@" 2>/dev/null; }
  old=$(rs cat /proc/sys/kernel/random/boot_id) || { echo "vmctl: VM did not answer over SSH" >&2; exit 1; }
  t=${2:-240}; n=0
  while :; do
    cur=$(rs cat /proc/sys/kernel/random/boot_id) || cur=
    [ -z "$cur" ] || [ "$cur" = "$old" ] || break
    # Asked again every minute for as long as the old system still answers.
    [ -z "$cur" ] || [ $((n % 20)) -ne 0 ] || rs 'sync; setsid sh -c "sleep 1; reboot" >/dev/null 2>&1 </dev/null &' || true
    [ "$t" -gt 0 ] || { echo "vmctl: VM did not come back from the reboot" >&2; exit 1; }
    sleep 3; n=$((n+1)); t=$((t-3))
  done ;;
shot) mkdir -p "$V/shots"; echo "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$V/shots/$2.png\",\"format\":\"png\"}}" | qmp >/dev/null; echo "$V/shots/$2.png" ;;
key) hmp "sendkey $2" ;;
type) for ((i=0;i<${#2};i++)); do c="${2:i:1}"; case "$c" in ' ') c=spc;; '-') c=minus;; '.') c=dot;; '/') c=slash;; [A-Z]) c="shift-${c,,}";; esac; hmp "sendkey $c"; done ;;
qmp) echo "$2" | qmp ;;
status) echo '{"execute":"query-status"}' | qmp | grep -o '"status": *"[a-z-]*"' | cut -d'"' -f4 ;;
rdpport) echo "$RDP" ;;
*) sed -n '2,6p' "$0"; exit 2 ;;
esac
