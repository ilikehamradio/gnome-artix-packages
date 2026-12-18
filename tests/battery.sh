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
# Typed keys reach a slow VM garbled now and then, so anything that types the
# password is tried again when it shows no effect. Three wrong passwords would
# lock the account for ten minutes; provision-vm.sh turns that off.
login()  { local n; for n in 1 2 3; do password; waitfor 60 '[ $(pgrep -u tester -c -f "/usr/lib/gsd-") -ge 12 ]' && { nap 8; return 0; }; $V key esc; nap 3; done; return 1; }
locked() { r "insess gdbus call --session -d org.gnome.ScreenSaver -o /org/gnome/ScreenSaver -m org.gnome.ScreenSaver.GetActive | grep -q $1"; }
unlock() { local n; for n in 1 2 3; do password; nap 5; locked false && return 0; $V key esc; nap 3; done; return 1; }
greeter_up='pgrep -u gdm-greeter -x gnome-shell && [ $(pgrep -u gdm-greeter -c -f "/usr/lib/gsd-") -ge 12 ]'
user_gone='[ $(ps -u tester -o pid= | wc -l) = 0 ]'
same_session='[ "$(cat /proc/$(pgrep -u tester -x %s | head -n1)/cgroup)" = "$(cat /proc/$(pgrep -u tester -x gnome-shell)/cgroup)" ]'

waitfor 180 "$greeter_up"; nap 4
chk "greeter: gnome-shell running as gdm-greeter"      r 'pgrep -u gdm-greeter -x gnome-shell'
chk "greeter: logind session class=greeter on seat0"   r 'loginctl list-sessions --no-legend | grep -q "gdm-greeter *seat0.*greeter"'
chk "greeter: account comes from the package"          r 'pacman -Qo /usr/lib/gdm-artix-support/accounts && id -nG gdm-greeter | grep -qw gdm'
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
chk "autostart: user entry ran, once"                  r '[ "$(wc -l < /tmp/autostart-marker)" = 1 ] || { echo "ran $(wc -l < /tmp/autostart-marker 2>/dev/null || echo 0) times"; false; }'
# gnome-session leaves entries with a systemd unit to systemd; the leader starts those.
chk "autostart: entry left to systemd ran, once"      r '[ "$(wc -l < /tmp/autostart-marker-skip)" = 1 ] || { echo "ran $(wc -l < /tmp/autostart-marker-skip 2>/dev/null || echo 0) times"; false; }'
chk "autostart: KDE-only entry skipped"                r '! ls /tmp/autostart-WRONG'
chk "autostart: xdg user dirs exist"                   r '[ -d /home/tester/Downloads ]'
chk "audio: pipewire + wireplumber + pulse running"    r 'pgrep -u tester -x pipewire && pgrep -u tester -x wireplumber && pgrep -u tester -x pipewire-pulse'
chk "audio: exactly one pipewire per user"             r '[ $(pgrep -u tester -c -x pipewire) = 1 ]'
chk "audio: hardware sink visible"                     r 'insess wpctl status | grep -q "Built-in Audio Analog"'
s0=$(stat -c %s .vm/audio-${LAB_INSTANCE:-0}.wav 2>/dev/null || echo 0)
r 'insess wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0; insess pw-play /usr/share/sounds/freedesktop/stereo/bell.oga' >/dev/null 2>&1; nap 3
[ "$(tail -c +$((s0+1)) .vm/audio-${LAB_INSTANCE:-0}.wav | tr -d '\0' | wc -c)" -gt 2000 ] && ok "audio: sound reaches the sound card" || bad "audio: sound reaches the sound card"
chk "polkit: reboot allowed for desktop session"       r 'insess sh -c "pkcheck --action-id org.freedesktop.login1.reboot --process \$\$"'
chk "polkit: network control allowed"                  r 'insess nmcli general permissions | grep -q "network-control *yes"'
chk "apps: Files launches inside the session"          r "insess gapplication launch org.gnome.Nautilus; sleep $((5*SLOW)); $(printf "$same_session" nautilus)"
chk "apps: Settings launches"                          r "insess gapplication launch org.gnome.Settings; sleep $((5*SLOW)); pgrep -u tester -x gnome-control-c"
chk "apps: X11 client connects"                        r 'insess sh -c "export \$(tr \"\\0\" \"\\n\" < /proc/\$(pgrep -u tester -x gsd-xsettings)/environ | grep -E \"^(DISPLAY|XAUTHORITY)=\" | xargs); (xeyes >/dev/null 2>&1 &) ; sleep 3; pgrep -x xeyes"'
rm -f .vm/usb-${LAB_INSTANCE:-0}.fat; truncate -s 64M .vm/usb-${LAB_INSTANCE:-0}.fat; mkfs.vfat -n LABFAT .vm/usb-${LAB_INSTANCE:-0}.fat >/dev/null
$V qmp "{\"execute\":\"blockdev-add\",\"arguments\":{\"driver\":\"raw\",\"node-name\":\"fat$$\",\"file\":{\"driver\":\"file\",\"filename\":\"$PWD/.vm/usb-${LAB_INSTANCE:-0}.fat\"}}}" >/dev/null
$V qmp "{\"execute\":\"device_add\",\"arguments\":{\"driver\":\"usb-storage\",\"id\":\"s$$\",\"drive\":\"fat$$\",\"bus\":\"xhci.0\",\"removable\":true}}" >/dev/null
waitfor 30 'findmnt -rn /run/media/tester/LABFAT'
chk "usb: stick auto-mounts on plug"                   r 'findmnt -rn /run/media/tester/LABFAT'
chk "usb: user can write to it"                        r 'insess touch /run/media/tester/LABFAT/hello'
chk "usb: eject works"                                 r 'insess gio mount -e /run/media/tester/LABFAT'
$V qmp "{\"execute\":\"device_del\",\"arguments\":{\"id\":\"s$$\"}}" >/dev/null
r 'insess gdbus call --session -d org.gnome.ScreenSaver -o /org/gnome/ScreenSaver -m org.gnome.ScreenSaver.Lock' >/dev/null; nap 4
chk "lock: screen locks"                               locked true
unlock
chk "lock: password unlocks"                           locked false
r '(sleep 1; loginctl suspend) >/dev/null 2>&1 &'; nap 8
[ "$($V status)" = suspended ] && ok "suspend: machine sleeps" || bad "suspend: machine sleeps" "status=$($V status)"
$V qmp '{"execute":"system_wakeup"}' >/dev/null; $V wait 60; nap 6
chk "resume: shell survives"                           r 'pgrep -u tester -x gnome-shell'
chk "resume: session locked"                           locked true
waitfor 30 'nmcli -t dev | grep -q ":ethernet:connected"'
chk "resume: network back"                             r 'nmcli -t dev | grep -q ":ethernet:connected"'
unlock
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
# GDM itself dies. On these inits the desktop survives it; the restarted GDM
# must lead the user back to it and must not leave anything of the old one behind.
login
gdm_restarted='p=$(pgrep -o -x gdm) && [ "$p" != "$(cat /tmp/gdm-killed)" ]'
greeter_shown='[ "$(loginctl show-session "$(loginctl list-sessions --no-legend | awk "\$6==\"greeter\"{print \$1}" | head -n1)" -p Active --value)" = yes ]'
desktop_shown='[ "$(loginctl show-session "$(loginctl list-sessions --no-legend | awk "\$3==\"tester\"&&\$4==\"seat0\"{print \$1}" | head -n1)" -p Active --value)" = yes ]'
r 'pgrep -o -x gdm > /tmp/gdm-killed; pkill -9 -x gdm'
waitfor 90 "$gdm_restarted && $greeter_up && $greeter_shown"; nap 4
chk "gdm crash: GDM is restarted and shows a greeter" r "$gdm_restarted && $greeter_shown"
chk "gdm crash: desktop survives"                      r 'pgrep -u tester -x gnome-shell'
$V shot "$L-4-gdm-crash" >/dev/null
for n in 1 2 3; do password; waitfor 30 "$desktop_shown" && break; $V key esc; nap 3; done; nap 4
chk "gdm crash: logging in returns to the desktop"     r "$desktop_shown"
chk "gdm crash: no second desktop was started"         r '[ $(pgrep -u tester -c -x gnome-shell) = 1 ] && [ $(loginctl list-sessions --no-legend | grep -c " tester  *seat0 ") = 1 ]'
chk "gdm crash: desktop is unlocked"                   locked false
r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
waitfor 60 "$greeter_up && $greeter_shown && $user_gone"; nap 4
chk "gdm crash: greeter returns after logout"          r "$greeter_shown"
chk "gdm crash: no processes left for user"            r "$user_gone || { ps -u tester -o pid=,args= | tr '\\n' ';'; false; }"
chk "gdm crash: login session is closed"               r '! loginctl list-sessions --no-legend | grep -q " tester "'
r 'pgrep -o -x gdm > /tmp/gdm-killed; pkill -9 -x gdm'
one_greeter='[ $(loginctl list-sessions --no-legend | grep -c " greeter ") = 1 ] && [ $(pgrep -u gdm-greeter -c -x gnome-shell) = 1 ]'
waitfor 90 "$gdm_restarted && $one_greeter && $greeter_up && $greeter_shown"; nap 4
chk "gdm crash at greeter: old greeter is cleaned up"  r "$gdm_restarted && $one_greeter"
login
chk "gdm crash at greeter: login works"                r "pgrep -u tester -x gnome-shell && $desktop_shown"
r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
waitfor 60 "$greeter_up && $user_gone"; nap 2
if [[ $L == *remote* ]]; then
  # Remote login: an RDP client connects to the system service, gets a login
  # screen of its own from GDM, and is handed over to the desktop it logs in to.
  R=./rdp.sh; $R up
  remote_greeter='loginctl list-sessions --no-legend | awk "\$6==\"greeter\"&&\$4==\"-\"" | grep -q .'
  remote_desktop='for s in $(loginctl list-sessions --no-legend | awk "\$3==\"tester\"{print \$1}"); do [ "$(loginctl show-session $s -p Remote --value)$(loginctl show-session $s -p Class --value)" = yesuser ] && exit 0; done; exit 1'
  # Typing reaches the login screen only once it is ready for it, and how long
  # that takes over RDP varies, so a login is tried until it shows its effect.
  rlogin() { # <remote condition that the login leads to>
    local n; for n in 1 2 3; do
      $R key Return; nap 2; $R type lab; $R key Return
      waitfor 45 "$1" && return 0
      $R shot "$L-remote-login-try$n" >/dev/null; $R key Escape; nap 3
    done; return 1; }
  rconnect() { $R connect; waitfor 90 "$remote_greeter"; nap 12; }
  waitfor 30 'ss -ltn | grep -q ":3389 "'
  chk "remote: service listens for RDP"                r 'pgrep -u gnome-remote-desktop -f "gnome-remote-desktop-daemon --system" && ss -ltn | grep -q ":3389 "'
  rconnect
  chk "remote: client gets a login screen of its own"  r "$remote_greeter"
  r "$remote_greeter" >/dev/null 2>&1 || { $R log; r "date; loginctl list-sessions --no-legend; ps -eo user:20,pid,etimes,args | grep -v \\\\[" ; } > ".vm/$L-remote-fail.txt" 2>&1
  chk "remote: client stays connected"                 $R alive
  chk "remote: local login screen is untouched"        r "$greeter_shown"
  $R shot "$L-5-remote-greeter" >/dev/null
  rlogin "($remote_desktop) && [ \$(pgrep -u tester -c -f '/usr/lib/gsd-') -ge 12 ]"; nap 10
  chk "remote: login starts a desktop"                 r "($remote_desktop) && pgrep -u tester -x gnome-shell"
  chk "remote: client is handed over to it"            $R alive
  chk "remote: its login screen is gone"               r "! ($remote_greeter)"
  chk "remote: SessionManager running"                 r 'insess gdbus call --session -d org.gnome.SessionManager -o /org/gnome/SessionManager -m org.gnome.SessionManager.IsSessionRunning | grep -q true'
  $R shot "$L-6-remote-desktop" >/dev/null
  $R disconnect; nap 6
  chk "remote: desktop keeps running without client"   r 'pgrep -u tester -x gnome-shell'
  rconnect; rlogin "[ \$(pgrep -u tester -c -x gnome-shell) = 1 ] && ! ($remote_greeter)"; nap 6
  chk "remote: logging in again returns to it"         r "[ \$(pgrep -u tester -c -x gnome-shell) = 1 ] && ! ($remote_greeter)"
  chk "remote: client connected to it again"           $R alive
  $R shot "$L-7-remote-again" >/dev/null
  r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
  waitfor 60 "$user_gone"; nap 4
  chk "remote: no processes left after logout"         r "$user_gone || { ps -u tester -o pid=,args= | tr '\\n' ';'; false; }"
  $R disconnect; nap 4
  chk "remote: no login screen left behind"            r "! ($remote_greeter)"
  login
  chk "remote: local login still works"                r "pgrep -u tester -x gnome-shell && $desktop_shown"
  # Desktop sharing: the user's own daemon, which GNOME starts through a
  # systemd user unit. Enabling it starts it; from then on the leader does.
  sharing='pgrep -u tester -f "gnome-remote-desktop-daemon\$"'
  r 'insess sh -c "cd && openssl req -new -newkey rsa:2048 -days 30 -nodes -x509 -subj /CN=labvm -out tls.crt -keyout tls.key 2>/dev/null && grdctl rdp set-tls-key ~/tls.key && grdctl rdp set-tls-cert ~/tls.crt && grdctl rdp set-credentials shareuser sharepass && grdctl rdp enable"' >/dev/null 2>&1; nap 4
  chk "sharing: enabling it starts the daemon"         r "$sharing"
  r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
  waitfor 60 "$greeter_up && $user_gone"; nap 2
  login
  chk "sharing: started again at the next login"       r "$sharing && [ \$(pgrep -u tester -c -f 'gnome-remote-desktop-daemon\$') = 1 ]"
  r 'insess grdctl rdp disable' >/dev/null 2>&1; nap 3
  chk "sharing: disabling it stops the daemon"         r "! $sharing"
  r 'insess gnome-session-quit --logout --no-prompt' >/dev/null
  waitfor 60 "$greeter_up && $user_gone"; nap 2
  # A GDM that dies while a remote client sits at its login screen leaves that
  # login screen behind, holding a greeter account the new GDM hands out again.
  rconnect
  r 'pgrep -o -x gdm > /tmp/gdm-killed; pkill -9 -x gdm'
  waitfor 90 "$gdm_restarted && $greeter_up && $greeter_shown"; nap 4
  chk "gdm crash: remote login screen of the old GDM is ended" r "! ($remote_greeter)"
  $R disconnect; nap 2
  rconnect
  chk "gdm crash: remote clients get a login screen again"     r "$remote_greeter"
  $R disconnect; waitfor 30 "! ($remote_greeter)"
fi
# On failure the line names what dumped core: path, owner, and the program as file(1) reads it.
cores='for c in /home/*/core.* /var/lib/gdm-greeter/core.* /run/gdm/home/*/core.* /var/lib/gnome-remote-desktop/core.*; do [ -e "$c" ] || continue; printf "%s %s %s; " "$c" "$(stat -c "%U %y" "$c" | cut -c1-28)" "$(file -b "$c" 2>/dev/null | grep -o "from .[^,]*" | cut -c1-60)"; done'
chk "no core dumps"                                    r "o=\$($cores); echo \"\$o\"; [ -z \"\$o\" ]"
r "{ $cores; echo; dmesg | tail -n 60; }" > ".vm/$L-cores.txt" 2>&1 || true
$V shot "$L-3-end" >/dev/null
echo "== $L: $pass passed, $fail failed"
[ "$fail" = 0 ]
