#!/bin/bash
# Runs inside an artixlinux/artixlinux:base-dinit container. The container's
# filesystem becomes the test VM's disk, so this only installs what is needed
# to boot and be reached over SSH; the desktop is installed from inside the VM.
set -euxo pipefail
pacman -Syu --noconfirm
pacman -S --noconfirm --needed mkinitcpio
sed -i 's/^MODULES=.*/MODULES=(virtio_blk virtio_pci virtio_net virtio_gpu ext4)/' /etc/mkinitcpio.conf
pacman -S --noconfirm --needed linux base dinit elogind-dinit dbus-dinit openssh-dinit dhcpcd-dinit sudo
ls /boot/initramfs-linux-fallback.img 2>/dev/null ||
  mkinitcpio -k "$(ls /usr/lib/modules | head -n1)" -S autodetect -g /boot/initramfs-linux-fallback.img
echo '/dev/vda / ext4 rw,relatime 0 1' > /etc/fstab
install -d -m700 /root/.ssh
install -m600 /key.pub /root/.ssh/authorized_keys
ssh-keygen -A
echo 'en_US.UTF-8 UTF-8' > /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/locale.conf
# /etc/hosts, hostname, resolv.conf and the mirrorlist are bind mounts in a
# container and export empty, so keep copies to restore on first boot.
install -Dm644 /etc/pacman.d/mirrorlist /var/lib/lab/mirrorlist
mkdir -p /etc/dinit.d/boot.d
for s in dbus elogind sshd dhcpcd; do ln -sf "../$s" "/etc/dinit.d/boot.d/$s"; done
