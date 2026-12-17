#!/bin/bash
# Builds the test VM's base disk (tests/.vm/base.qcow2) without needing root:
# a container is provisioned, exported as a tar stream, and written straight
# into an ext4 image.
set -euo pipefail
cd "$(dirname "$0")"
V=$PWD/.vm
mkdir -p "$V"
[ -f "$V/id_lab" ] || ssh-keygen -q -t ed25519 -N '' -C gnome-artix-test -f "$V/id_lab"
name=gnome-artix-base-$$
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
docker run --name "$name" \
  -v "$PWD/mirrorlist:/etc/pacman.d/mirrorlist:ro" \
  -v "$PWD/provision-base.sh:/provision-base.sh:ro" \
  -v "$V/id_lab.pub:/key.pub:ro" \
  artixlinux/artixlinux:base-dinit /provision-base.sh
docker cp "$name:/boot/vmlinuz-linux" "$V/vmlinuz-linux"
docker cp "$name:/boot/initramfs-linux-fallback.img" "$V/initramfs-linux-fallback.img"
chmod 644 "$V/vmlinuz-linux" "$V/initramfs-linux-fallback.img"
rm -f "$V/base.raw" "$V/base.qcow2"
# mke2fs can populate a filesystem from a tar stream; use the Artix container's
# copy so this does not depend on the host's e2fsprogs version.
docker export "$name" | docker run --rm -i -u "$(id -u):$(id -g)" -v "$V:/v" \
  artixlinux/artixlinux:base-dinit mke2fs -q -t ext4 -L labroot -d - /v/base.raw 24G
qemu-img convert -O qcow2 "$V/base.raw" "$V/base.qcow2"
rm -f "$V/base.raw"
ls -lh "$V/base.qcow2"
