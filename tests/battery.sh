#!/bin/bash
# GNOME-on-Artix smoke battery.
# Expects the test VM freshly booted and sitting at the GDM greeter.
#   battery.sh <label>        exit status 0 only if every check passes
cd "$(dirname "$0")"; L=${1:-run}; V=./vmctl.sh; pass=0; fail=0
SLOW=${LAB_SLOW:-1}                       # raise on slow runners (no KVM)
nap()  { sleep $(( $1 * SLOW )); }
ok()   { echo "PASS  $1"; pass=$((pass+1)); }
bad()  { echo "FAIL  $1${2:+  -- $2}"; fail=$((fail+1)); }
r()    { $V ssh "$@"; }
chk()  { local n=$1; shift; local out; if out=$("$@" 2>&1); then ok "$n"; else bad "$n" "$(echo "$out" | tail -n1 | cut -c1-160)"; fi; }
# waitfor <seconds> <remote command>: poll until it succeeds
waitfor() { local t=$(( $1 * SLOW )); shift; until r "$@" >/dev/null 2>&1; do t=$((t-2)); [ "$t" -le 0 ] && return 1; sleep 2; done; }
password() { $V key ret; nap 2; $V type lab; $V key ret; }
login()  { password; waitfor 90 '[ $(pgrep -u tester -c -f "/usr/lib/gsd-") -ge 12 ]'; nap 8; }
locked() { r "insess gdbus call --session -d org.gnome.ScreenSaver -o /org/gnome/ScreenSaver -m org.gnome.ScreenSaver.GetActive | grep -q $1"; }
greeter_up='pgrep -u gdm-greeter -x gnome-shell && [ $(pgrep -u gdm-greeter -c -f "/usr/lib/gsd-") -ge 12 ]'
user_gone='[ $(ps -u tester -o pid= | wc -l) = 0 ]'
same_session='[ "$(cat /proc/$(pgrep -u tester -x %s | head -n1)/cgroup)" = "$(cat /proc/$(pgrep -u tester -x gnome-shell)/cgroup)" ]'

waitfor 180 "$greeter_up"; nap 4
chk "greeter: gnome-shell running as gdm-greeter"      r 'pgrep -u gdm-greeter -x gnome-shell'
chk "greeter: logind session class=greeter on seat0"   r 'loginctl list-sessions --no-legend | grep -q "gdm-greeter *seat0.*greeter"'
chk "greeter: account comes from the package"          r 'pacman -Qo /usr/lib/sysusers.d/gdm-artix-support.conf && id -nG gdm-greeter | grep -qw gdm'
$V shot "$L-1-greeter" >/dev/null
login || { bad "login: desktop did not come up"; $V shot "$L-login-failed" >/dev/null; echo "== $L: $pass passed, $fail failed (stopped: no session to test)"; exit 1; }
chk "login: gnome-shell running for tester"            r 'pgrep -u tester -x gnome-shell'
chk "login: session active on seat0"                   r 'S=$(loginctl list-sessions --no-legend | awk "\$3==\"tester\"&&\$4==\"seat0\"{print \$1}"); [ "$(loginctl show-session $S -p Active --value)" = yes ]'
chk "session: SessionManager running"                  r 'insess gdbus call --session -d org.gnome.SessionManager -o /org/gnome/SessionManager -m org.gnome.SessionManager.IsSessionRunning | grep -q true'
chk "session: bus daemon inside login session"         r 'insess sh -c "p=\$(dbus-send --session --dest=org.freedesktop.DBus --print-reply=literal /org/freedesktop/DBus org.freedesktop.DBus.GetConnectionUnixProcessID string:org.freedesktop.DBus); [ \"\$(cat /proc/\${p##* }/cgroup)\" = \"\$(cat /proc/self/cgroup)\" ]"'
chk "session: gvfs disk monitor inside login session"  r "$(printf "$same_session" gvfs-udisks2-vo)"
chk "session: settings daemons running (>=12)"         r '[ $(pgrep -u tester -c -f "/usr/lib/gsd-") -ge 12 ]'
chk "session: X11 settings daemon alive"               r 'pgrep -u tester -x gsd-xsettings'
chk "session: Xwayland running"                        r 'pgrep -u tester -x Xwayland'
chk "session: portal answers"                          r 'insess gdbus call --session -d org.freedesktop.portal.Desktop -o /org/freedesktop/portal/desktop -m org.freedesktop.DBus.Properties.Get org.freedesktop.portal.Settings version'
chk "session: login keyring unlocked"                  r 'insess gdbus call --session -d org.freedesktop.secrets -o /org/freedesktop/secrets/collection/login -m org.freedesktop.DBus.Properties.Get org.freedesktop.Secret.Collection Locked | grep -q false'
chk "autostart: user entry ran"                        r 'ls /tmp/autostart-marker'
chk "autostart: KDE-only entry skipped"                r '! ls /tmp/autostart-WRONG'
chk "autostart: xdg user dirs exist"                   r '[ -d /home/tester/Downloads ]'
chk "audio: pipewire + wireplumber + pulse running"    r 'pgrep -u tester -x pipewire && pgrep -u tester -x wireplumber && pgrep -u tester -x pipewire-pulse'
chk "audio: exactly one pipewire per user"             r '[ $(pgrep -u tester -c -x pipewire) = 1 ]'
chk "audio: hardware sink visible"                     r 'insess wpctl status | grep -q "Built-in Audio Analog"'
s0=$(stat -c %s .vm/audio.wav 2>/dev/null || echo 0)
r 'insess wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0; insess pw-play /usr/share/sounds/freedesktop/stereo/bell.oga' >/dev/null 2>&1; nap 3
[ "$(tail -c +$((s0+1)) .vm/audio.wav | tr -d '\0' | wc -c)" -gt 2000 ] && ok "audio: sound reaches the sound card" || bad "audio: sound reaches the sound card"
chk "polkit: reboot allowed for desktop session"       r 'insess sh -c "pkcheck --action-id org.freedesktop.login1.reboot --process \$\$"'
chk "polkit: network control allowed"                  r 'insess nmcli general permissions | grep -q "network-control *yes"'
chk "apps: Files launches inside the session"          r "insess gapplication launch org.gnome.Nautilus; sleep $((5*SLOW)); $(printf "$same_session" nautilus)"
chk "apps: Settings launches"                          r "insess gapplication launch org.gnome.Settings; sleep $((5*SLOW)); pgrep -u tester -x gnome-control-c"
chk "apps: X11 client connects"                        r 'insess sh -c "export \$(tr \"\\0\" \"\\n\" < /proc/\$(pgrep -u tester -x gsd-xsettings)/environ | grep -E \"^(DISPLAY|XAUTHORITY)=\" | xargs); (xeyes >/dev/null 2>&1 &) ; sleep 3; pgrep -x xeyes"'
rm -f .vm/usb.fat; truncate -s 64M .vm/usb.fat; mkfs.vfat -n LABFAT .vm/usb.fat >/dev/null
$V qmp "{\"execute\":\"blockdev-add\",\"arguments\":{\"driver\":\"raw\",\"node-name\":\"fat$$\",\"file\":{\"driver\":\"file\",\"filename\":\"$PWD/.vm/usb.fat\"}}}" >/dev/null
$V qmp "{\"execute\":\"device_add\",\"arguments\":{\"driver\":\"usb-storage\",\"id\":\"s$$\",\"drive\":\"fat$$\",\"bus\":\"xhci.0\",\"removable\":true}}" >/dev/null
waitfor 30 'findmnt -rn /run/media/tester/LABFAT'
chk "usb: stick auto-mounts on plug"                   r 'findmnt -rn /run/media/tester/LABFAT'
chk "usb: user can write to it"                        r 'insess touch /run/media/tester/LABFAT/hello'
chk "usb: eject works"                                 r 'insess gio mount -e /run/media/tester/LABFAT'
$V qmp "{\"execute\":\"device_del\",\"arguments\":{\"id\":\"s$$\"}}" >/dev/null
r 'insess gdbus call --session -d org.gnome.ScreenSaver -o /org/gnome/ScreenSaver -m org.gnome.ScreenSaver.Lock' >/dev/null; nap 4
chk "lock: screen locks"                               locked true
password; nap 5
chk "lock: password unlocks"                           locked false
r '(sleep 1; loginctl suspend) >/dev/null 2>&1 &'; nap 8
[ "$($V status)" = suspended ] && ok "suspend: machine sleeps" || bad "suspend: machine sleeps" "status=$($V status)"
$V qmp '{"execute":"system_wakeup"}' >/dev/null; $V wait 60; nap 6
chk "resume: shell survives"                           r 'pgrep -u tester -x gnome-shell'
chk "resume: session locked"                           locked true
waitfor 30 'nmcli -t dev | grep -q ":ethernet:connected"'
chk "resume: network back"                             r 'nmcli -t dev | grep -q ":ethernet:connected"'
password; nap 5
$V shot "$L-2-session" >/dev/null
r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
waitfor 60 "$greeter_up && $user_gone"; nap 4
chk "logout: greeter returns"                          r 'pgrep -u gdm-greeter -x gnome-shell'
chk "logout: no processes left for user"               r "$user_gone || { ps -u tester -o pid=,args= | tr '\\n' ';'; false; }"
login
chk "relogin: second login works"                      r 'pgrep -u tester -x gnome-shell'
chk "relogin: audio back, single instance"             r '[ $(pgrep -u tester -c -x pipewire) = 1 ] && insess wpctl status | grep -q "Built-in Audio Analog"'
r 'pkill -9 -u tester -x gnome-shell'
waitfor 60 "$greeter_up && $user_gone"; nap 4
chk "crash: greeter returns after shell is killed"     r 'pgrep -u gdm-greeter -x gnome-shell'
chk "crash: no processes left for user"                r "$user_gone || { ps -u tester -o pid=,args= | tr '\\n' ';'; false; }"
chk "no core dumps"                                    r '! ls /home/*/core.* /var/lib/gdm-greeter/core.* 2>/dev/null | grep -q .'
$V shot "$L-3-end" >/dev/null
echo "== $L: $pass passed, $fail failed"
[ "$fail" = 0 ]
