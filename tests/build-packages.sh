#!/bin/bash
# Builds every package under packages/ in a clean Artix container and writes
# the results, plus a pacman repo database, to out/.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p out
docker run --rm \
  -v "$PWD/tests/mirrorlist:/etc/pacman.d/mirrorlist:ro" \
  -v "$PWD/packages:/packages:ro" \
  -v "$PWD/out:/out" \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
  artixlinux/artixlinux:base-devel bash -euxc '
    pacman -Syu --noconfirm --needed base-devel git meson glib2 elogind namcap
    useradd -m builder
    cp -r /packages /home/builder/packages
    chown -R builder: /home/builder/packages
    for p in gnome-session-sysvinit gdm-artix-support; do
      su builder -c "cd /home/builder/packages/$p && makepkg --nodeps --noconfirm --cleanbuild"
    done
    cd /home/builder/packages
    for f in */*.pkg.tar.zst; do
      echo "== $f"
      # Nothing we ship may link against libsystemd.
      if bsdtar -xOf "$f" 2>/dev/null | strings | grep -q "libsystemd\.so"; then
        echo "ERROR: $f references libsystemd" >&2; exit 1
      fi
      namcap "$f" || true
    done
    rm -f /out/*.pkg.tar.zst /out/gnome-artix.db* /out/gnome-artix.files*
    cp */*.pkg.tar.zst /out/
    repo-add -q /out/gnome-artix.db.tar.gz /out/*.pkg.tar.zst
    chown -R "$HOST_UID:$HOST_GID" /out
  '
ls -l out/
