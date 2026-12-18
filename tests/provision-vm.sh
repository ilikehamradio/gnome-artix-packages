#!/bin/bash
# Runs inside the freshly booted test VM as root. Turns the minimal base image
# into a GNOME desktop that uses the packages under test.
#   provision-vm.sh <dinit|openrc|runit|s6> <userspawn|turnstile|none> [hostlike|toolbox|toolbox-old|remote|next|remote-next]
set -euxo pipefail
init=${1:?init}; variant=${2:?variant}; flavour=${3:-}
. /var/lib/lab/svc.sh

cp /var/lib/lab/mirrorlist /etc/pacman.d/mirrorlist
echo labvm > /etc/hostname
printf '127.0.0.1 localhost labvm\n::1 localhost\n' > /etc/hosts

# The VM boots the kernel the base image was built with (vmctl.sh passes it to
# QEMU). A newer linux package installed here would replace that kernel's
# modules, and the VM would come back without sound or USB storage.
grep -q '^IgnorePkg *= *linux$' /etc/pacman.conf || sed -i '/^\[options\]/a IgnorePkg = linux' /etc/pacman.conf

# A container export drops file capabilities and some ownership; reinstalling
# what is there restores a faithful system.
pacman -Sy --noconfirm
pacman -Qnq | grep -vx linux | pacman -S --noconfirm - >/dev/null

# Our repo sits above Artix's so its packages replace those of the same name.
if ! grep -q '^\[gnome-artix\]' /etc/pacman.conf; then
  sed -i '/^\[system\]/i [gnome-artix]\nSigLevel = Optional TrustAll\nServer = file:///var/lib/lab/repo\n' /etc/pacman.conf
fi
pacman -Sy --noconfirm

# Service packages Artix has for this init.
case "$init" in
  dinit)  extra="pipewire-dinit pipewire-pulse-dinit wireplumber-dinit dbus-dinit-user" ;;
  openrc) extra="pipewire-openrc pipewire-pulse-openrc wireplumber-openrc" ;;
  *)      extra="" ;;
esac
case "$init-$variant" in
  *-none)           usersvc="" ;;
  dinit-userspawn)  extra="$extra userspawn userspawn-dinit";   usersvc=userspawn ;;
  runit-userspawn)  extra="$extra userspawn userspawn-runit";   usersvc=userspawn ;;
  dinit-turnstile)  extra="$extra turnstile turnstile-dinit";   usersvc=turnstiled ;;
  openrc-turnstile) extra="$extra turnstile turnstile-openrc";  usersvc=turnstile ;;
  *) echo "Artix has no $variant for $init" >&2; exit 2 ;;
esac
case "$flavour" in *remote*) extra="$extra gnome-remote-desktop openssl" ;; esac

# shellcheck disable=SC2086
pacman -S --noconfirm --needed \
  gdm "gdm-$init" gnome-shell gnome-session gnome-settings-daemon gnome-control-center \
  gnome-console nautilus gnome-text-editor gnome-keyring xdg-desktop-portal-gnome xdg-user-dirs \
  mesa xorg-xwayland xorg-xeyes \
  pipewire pipewire-pulse wireplumber \
  networkmanager "networkmanager-$init" esettingsd rtkit power-profiles-daemon "power-profiles-daemon-$init" \
  udisks2 gvfs sound-theme-freedesktop syslog-ng "syslog-ng-$init" dosfstools \
  gnome-session-sysvinit gdm-artix-support $extra

pacman -Qi gnome-session-sysvinit | grep -E '^(Repository|Version|Packager)' || true
[ "$(pacman -Sl gnome-artix | wc -l)" -ge 2 ]
# GDM is ours too: Artix's with the patch remote login needs.
pacman -Sl gnome-artix | grep -q "^gnome-artix gdm .*installed"

# Stock syslog-ng.conf logs nothing on Artix; the tests read this file.
printf '@version: 4.13\nsource s { unix-dgram("/dev/log"); internal(); };\ndestination d { file("/var/log/everything.log"); };\nlog { source(s); destination(d); };\n' > /etc/syslog-ng/syslog-ng.conf
sed -i 's/^#Enable=true/Enable=true/' /etc/gdm/custom.conf

# One account, so the greeter's user list has a single, predictable entry.
for u in tester; do
  id "$u" >/dev/null 2>&1 || useradd -m -G wheel,video,audio "$u"
  echo "$u:lab" | chpasswd
  # Not a test of the keyboard: mistyped passwords from the harness must not lock the account.
  sed -i "s/^#* *deny *=.*/deny = 0/" /etc/security/faillock.conf; grep -q "^deny = 0" /etc/security/faillock.conf || echo "deny = 0" >> /etc/security/faillock.conf
done
install -d -o tester -g tester /home/tester/.config/autostart
printf '[Desktop Entry]\nType=Application\nName=marker\nExec=sh -c "echo ran >> /tmp/autostart-marker"\n' > /home/tester/.config/autostart/marker.desktop
printf '[Desktop Entry]\nType=Application\nName=marker-skip\nExec=sh -c "echo ran >> /tmp/autostart-marker-skip"\nX-systemd-skip=true\n' > /home/tester/.config/autostart/marker-skip.desktop
printf '[Desktop Entry]\nType=Application\nName=kde-only\nOnlyShowIn=KDE;\nExec=touch /tmp/autostart-WRONG\n' > /home/tester/.config/autostart/kde.desktop
chown -R tester:tester /home/tester/.config

if [ "$flavour" = hostlike ]; then
  # A user who has enabled their own bus and audio services, as on a typical
  # userspawn desktop.
  install -d -o tester -g tester /home/tester/.config/dinit.d/boot.d
  cp /etc/xdg/userspawn/dinit.d/boot /home/tester/.config/dinit.d/
  for s in dbus pipewire wireplumber pipewire-pulse; do ln -sf "/etc/dinit.d/user/$s" "/home/tester/.config/dinit.d/boot.d/$s"; done
  chown -R tester:tester /home/tester/.config/dinit.d
fi

if [ "$flavour" = toolbox ] || [ "$flavour" = toolbox-old ]; then
  # The session-bus setup the Artix Linux Toolbox installs: a profile hook
  # starts the bus inside the login session, and the user's dinit "dbus"
  # service only waits for it. Files are copies from that project. "toolbox-old"
  # is the hook from before it learned to stand down under GDM.
  hook=dbus-user-bus.sh; [ "$flavour" = toolbox-old ] && hook=dbus-user-bus-old.sh
  install -m644 /var/lib/lab/fixtures/toolbox/$hook /etc/profile.d/dbus-user-bus.sh
  install -Dm755 /var/lib/lab/fixtures/toolbox/wait-session-bus /usr/local/lib/wait-session-bus
  install -d -o tester -g tester /home/tester/.config/dinit.d/boot.d
  cp /etc/xdg/userspawn/dinit.d/boot /home/tester/.config/dinit.d/
  install -m644 /var/lib/lab/fixtures/toolbox/dbus.dinit /home/tester/.config/dinit.d/dbus
  for s in pipewire wireplumber pipewire-pulse; do ln -sf "/etc/dinit.d/user/$s" "/home/tester/.config/dinit.d/boot.d/$s"; done
  ln -sf ../dbus /home/tester/.config/dinit.d/boot.d/dbus
  chown -R tester:tester /home/tester/.config/dinit.d
fi

case "$flavour" in *next*)
  # The step to the next GNOME release, as an upgrade: GDM from its main
  # branch replaces the one just installed.
  sed -i "0,/^\[gnome-artix/s//[gnome-artix-next]\nSigLevel = Optional TrustAll\nServer = file:\/\/\/var\/lib\/lab\/repo\/next\n\n[gnome-artix/" /etc/pacman.conf
  pacman -Sy --noconfirm gdm libgdm
  pacman -Q gdm | grep -q " 52"
  ! grep -q "^gdm-greeter" /etc/passwd
  grep -q "^passwd:.* elogind" /etc/nsswitch.conf ;;
esac

case "$flavour" in *remote*)
  # Remote login, set up the way its documentation says: a certificate, the
  # RDP credentials, and "enable", which has to enable and start the service
  # on whatever init this is.
  pacman -Qi gdm gnome-remote-desktop | grep -E "^(Name|Version)"
  [ "$(pacman -Sl gnome-artix | grep -c installed)" -ge 4 ]
  d=/var/lib/gnome-remote-desktop/.local/share/gnome-remote-desktop
  install -d -o gnome-remote-desktop -g gnome-remote-desktop /var/lib/gnome-remote-desktop/.local /var/lib/gnome-remote-desktop/.local/share "$d"
  setpriv --reuid gnome-remote-desktop --regid gnome-remote-desktop --init-groups \
    openssl req -new -newkey rsa:2048 -days 30 -nodes -x509 -subj /CN=labvm -out "$d/tls.crt" -keyout "$d/tls.key"
  grdctl --system rdp set-tls-key "$d/tls.key"
  grdctl --system rdp set-tls-cert "$d/tls.crt"
  grdctl --system rdp set-credentials rdpuser rdppass
  grdctl --system rdp enable
  # The daemon's own messages, for the test logs: no init keeps them by default.
  sed -i "s|^exec setpriv|exec >>/var/log/grd-system.log 2>\&1 setpriv|; s|PATH=/usr/local/bin:/usr/bin |PATH=/usr/local/bin:/usr/bin G_MESSAGES_DEBUG=all |" /usr/lib/gnome-remote-desktop-system
  grep -q "grd-system.log" /usr/lib/gnome-remote-desktop-system
  grdctl --system status ;;
esac

install -m755 /var/lib/lab/insess /usr/local/bin/insess

# Enable boot services without starting anything under this script.
svc_disable "$init" dhcpcd
# shellcheck disable=SC2086
svc_enable "$init" syslog-ng NetworkManager power-profiles-daemon gdm $usersvc
svc_commit "$init" live
sync
