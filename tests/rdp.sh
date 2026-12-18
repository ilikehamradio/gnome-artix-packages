#!/bin/bash
# Drives an RDP client against the test VM, from a container of its own, so
# the remote login tests need nothing installed on the host but Docker.
#   rdp.sh up                 create the client container (once per instance)
#   rdp.sh connect            start a client (user rdpuser, password rdppass)
#   rdp.sh alive              is the client still connected?
#   rdp.sh type <text> | key <xdotool key> | shot <name> | log | disconnect | down
# The client gets an empty Kerberos configuration. With the container's stock
# krb5.conf it asks a KDC on the internet for a ticket before it falls back to
# NTLM, and where that gets no answer the service gives up on the client (30
# seconds) first: a client that connects and never gets a login screen.
cd "$(dirname "$0")"
I=${LAB_INSTANCE:-0}; C=gnome-artix-rdp-$I; PORT=$(./vmctl.sh rdpport)
# The containers share the host network, and with it X11's abstract sockets,
# so each instance needs a display number of its own.
X=$((90 + I))
x() { docker exec -e DISPLAY=:$X -e KRB5_CONFIG="${LAB_KRB5:-/dev/null}" "$C" "$@"; }
case "$1" in
up)
  docker inspect "$C" >/dev/null 2>&1 && exit 0
  docker run -d --name "$C" --network host -v "$PWD/mirrorlist:/etc/pacman.d/mirrorlist:ro" \
    artixlinux/artixlinux:base-dinit sleep infinity >/dev/null
  docker exec "$C" pacman -Sy --noconfirm --needed freerdp xorg-server-xvfb xorg-xwd xdotool imagemagick >/dev/null ;;
connect)
  x sh -c "pkill -x xfreerdp3; pkill -x Xvfb; sleep 0.5; rm -f /tmp/.X$X-lock
           (Xvfb :$X -screen 0 1280x800x24 >/tmp/xvfb.log 2>&1 &); sleep 1
           (xfreerdp3 /v:127.0.0.1:$PORT /u:rdpuser /p:rdppass /cert:ignore /size:1280x800 /log-level:INFO -clipboard >/tmp/rdp.log 2>&1 &)" ;;
alive) x pgrep -x xfreerdp3 >/dev/null ;;
type) x xdotool type --delay 80 "$2" ;;
key) x xdotool key "$2" ;;
shot) mkdir -p .vm/shots; x sh -c 'xwd -root -silent | magick xwd:- png:-' > ".vm/shots/$2.png"; echo ".vm/shots/$2.png" ;;
log) x sh -c 'grep -vE "Kerberos|keycode|DANGER|cliprdr|fuse" /tmp/rdp.log | tail -n 15 | cut -c1-220' ;;
disconnect) x sh -c 'pkill -x xfreerdp3; pkill -x Xvfb; true' ;;
down) docker rm -f "$C" >/dev/null 2>&1 ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
