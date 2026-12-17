#!/bin/bash
# Runs inside the freshly booted test VM as root. Turns the minimal base image
# into a GNOME desktop that uses the packages under test.
#   provision-vm.sh <userspawn|turnstile> [hostlike|toolbox|toolbox-old]
set -euxo pipefail
variant=${1:?variant}; flavour=${2:-}

cp /var/lib/lab/mirrorlist /etc/pacman.d/mirrorlist
echo labvm > /etc/hostname
printf '127.0.0.1 localhost labvm\n::1 localhost\n' > /etc/hosts

# A container export drops file capabilities and some ownership; reinstalling
# what is there restores a faithful system.
pacman -Sy --noconfirm
pacman -Qnq | pacman -S --noconfirm - >/dev/null

# Our repo sits above Artix's so the leader replaces the galaxy package of the same name.
if ! grep -q '^\[gnome-artix\]' /etc/pacman.conf; then
  sed -i '/^\[system\]/i [gnome-artix]\nSigLevel = Optional TrustAll\nServer = file:///var/lib/lab/repo\n' /etc/pacman.conf
fi
pacman -Sy --noconfirm

pacman -S --noconfirm --needed \
  gdm gdm-dinit gnome-shell gnome-session gnome-settings-daemon gnome-control-center \
  gnome-console nautilus gnome-text-editor gnome-keyring xdg-desktop-portal-gnome xdg-user-dirs \
  mesa xorg-xwayland xorg-xeyes \
  pipewire pipewire-pulse wireplumber pipewire-dinit pipewire-pulse-dinit wireplumber-dinit dbus-dinit-user \
  networkmanager networkmanager-dinit esettingsd rtkit power-profiles-daemon power-profiles-daemon-dinit \
  udisks2 gvfs sound-theme-freedesktop syslog-ng syslog-ng-dinit dosfstools \
  gnome-session-sysvinit gdm-artix-support

pacman -Qi gnome-session-sysvinit | grep -E '^(Repository|Version|Packager)' || true
[ "$(pacman -Sl gnome-artix | wc -l)" -ge 2 ]

case "$variant" in
  userspawn) pacman -S --noconfirm --needed userspawn userspawn-dinit ;;
  turnstile) pacman -S --noconfirm --needed turnstile turnstile-dinit ;;
  *) echo "unknown variant $variant" >&2; exit 2 ;;
esac

# Stock syslog-ng.conf logs nothing on Artix; the tests read this file.
printf '@version: 4.13\nsource s { unix-dgram("/dev/log"); internal(); };\ndestination d { file("/var/log/everything.log"); };\nlog { source(s); destination(d); };\n' > /etc/syslog-ng/syslog-ng.conf
sed -i 's/^#Enable=true/Enable=true/' /etc/gdm/custom.conf

# One account, so the greeter's user list has a single, predictable entry.
for u in tester; do
  id "$u" >/dev/null 2>&1 || useradd -m -G wheel,video,audio "$u"
  echo "$u:lab" | chpasswd
done
install -d -o tester -g tester /home/tester/.config/autostart
printf '[Desktop Entry]\nType=Application\nName=marker\nExec=touch /tmp/autostart-marker\n' > /home/tester/.config/autostart/marker.desktop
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

install -m755 /var/lib/lab/insess /usr/local/bin/insess

# Switch boot services by symlink so nothing starts or stops under this script.
rm -f /etc/dinit.d/boot.d/dhcpcd
svcs="syslog-ng NetworkManager power-profiles-daemon gdm"
case "$variant" in userspawn) svcs="$svcs userspawn" ;; turnstile) svcs="$svcs turnstiled" ;; esac
for s in $svcs; do [ -e "/etc/dinit.d/$s" ] && ln -sf "../$s" "/etc/dinit.d/boot.d/$s"; done
ls /etc/dinit.d/boot.d
sync
