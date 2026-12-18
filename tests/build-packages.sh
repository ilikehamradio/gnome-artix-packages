#!/bin/bash
# Builds the packages under packages/ in a clean Artix container and writes
# them, plus the pacman repo database (gnome-artix), to out/:
#   gnome-session-sysvinit, gdm-artix-support, and Artix's gdm and
#   gnome-remote-desktop rebuilt so that remote login works
#
#   LEADER_DIR=<checkout>  build the session leader from a local working tree
#                          (uncommitted changes included) instead of the pinned commit
#   ONLY="<package>..."    build only these; the others are kept from out/
#   released/<file>        a package file already published under the same name; it
#                          replaces the fresh build, so a version is never shipped
#                          as two different files (pacman would reject the second)
#   NEXT=1                 also build GDM's main branch (tests/gdm-next) into
#                          out/next/, for "run.sh <init> <variant> next"
# Source checkouts are kept in tests/.vm/src between runs.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p out tests/.vm/src released
leader=()
[ -z "${LEADER_DIR:-}" ] || leader=(-v "$(cd "$LEADER_DIR" && pwd):/leader:ro")
docker run --rm \
  -v "$PWD/tests/mirrorlist:/etc/pacman.d/mirrorlist:ro" \
  -v "$PWD/packages:/packages:ro" \
  -v "$PWD/tests/gdm-next:/gdm-next:ro" \
  -v "$PWD/tests/.vm/src:/src" \
  -v "$PWD/out:/out" \
  -v "$PWD/released:/released:ro" \
  "${leader[@]}" \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" -e ONLY="${ONLY:-}" -e NEXT="${NEXT:-}" \
  artixlinux/artixlinux:base-devel bash -euxc '
    all="gnome-session-sysvinit gdm-artix-support gdm gnome-remote-desktop"
    build=${ONLY:-$all}
    trap "chown -R $HOST_UID:$HOST_GID /out /src" EXIT
    pacman -Syu --noconfirm --needed base-devel git meson namcap
    useradd -m builder
    cp -r /packages /home/builder/packages
    cp -r /gdm-next /home/builder/packages/gdm-next
    if [ -d /leader ]; then
      # A throwaway repository, so a working tree can be built without committing it.
      cp -r /leader /home/builder/leader-src
      rm -rf /home/builder/leader-src/.git /home/builder/leader-src/build
      git -C /home/builder/leader-src init -q
      git -C /home/builder/leader-src add -A
      git -C /home/builder/leader-src -c user.name=local -c user.email=local@localhost commit -qm "local working tree"
      sed -i "s|^source=.*|source=(\"\$pkgname::git+file:///home/builder/leader-src\")|" \
        /home/builder/packages/gnome-session-sysvinit/PKGBUILD
      rm -rf /src/gnome-session-sysvinit
    fi
    # A cached checkout left by a LEADER_DIR build is not the published source.
    if [ ! -d /leader ] && [ -d /src/gnome-session-sysvinit ] && ! git -C /src/gnome-session-sysvinit config remote.origin.url | grep -q "^https:"; then
      rm -rf /src/gnome-session-sysvinit
    fi
    chown -R builder: /home/builder /src
    git config --system --add safe.directory "*"
    echo "SRCDEST=/src" >> /etc/makepkg.conf

    # What the packages need to build, as far as Artix has it. Names that only
    # our own packages provide are skipped; makepkg runs with --nodeps.
    deps=$(for p in $build ${NEXT:+gdm-next}; do
             ( . "/home/builder/packages/$p/PKGBUILD"; printf "%s\n" "${depends[@]}" "${makedepends[@]}" "${checkdepends[@]}" )
           done | sed "s/[<>=].*//" | sort -u)
    wanted=$(for d in $deps; do pacman -Si "$d" >/dev/null 2>&1 && echo "$d"; done)
    pacman -S --noconfirm --needed $wanted

    # The version bound a package carries has to fit the GNOME it is built and
    # tested with here; otherwise the tests would pass for a pairing pacman
    # refuses to install. watch.yml raises the bound when Artix moves.
    fits() { # <Artix package> <at least> <below> <our package>
      v=$(pacman -Q "$1" | cut -d" " -f2)
      if [ "$(vercmp "$v" "$2")" -lt 0 ] || [ "$(vercmp "$v" "$3")" -ge 0 ]; then
        echo "ERROR: Artix has $1 $v, but $4 is bound to >=$2 and <$3" >&2; exit 1
      fi
    }
    case " $build " in *" gdm "*)
      ( . /home/builder/packages/gdm/PKGBUILD; fits gnome-shell "$_shell_min" "$_shell_max" gdm ) ;;
    esac
    case " $build " in *" gnome-session-sysvinit "*)
      ( . /home/builder/packages/gnome-session-sysvinit/PKGBUILD; fits gnome-session "$_session_min" "$_session_max" gnome-session-sysvinit ) ;;
    esac

    make() { # <package directory> <where its packages go>
      su builder -c "cd /home/builder/packages/$1 && makepkg --nodeps --noconfirm --cleanbuild"
      cd "/home/builder/packages/$1"
      # Same file name as a published package: ship the published bytes.
      for f in *.pkg.tar.zst; do
        if [ -f "/released/$f" ]; then echo "== $f is already published; reusing that file"; cp "/released/$f" "$f"; fi
      done
      for f in *.pkg.tar.zst; do
        echo "== $f"
        # Nothing we ship may link against libsystemd.
        if bsdtar -xOf "$f" 2>/dev/null | strings | grep -q "libsystemd\.so"; then
          echo "ERROR: $f references libsystemd" >&2; exit 1
        fi
        namcap "$f" || true
      done
      # Replace this package there, whatever version it was.
      mkdir -p "$2"
      ( . ./PKGBUILD; for n in "${pkgname[@]}"; do rm -f "$2/$n"-[0-9]*.pkg.tar.zst; done )
      cp *.pkg.tar.zst "$2/"
    }
    for p in $build; do make "$p" /out; done

    rm -f /out/gnome-artix*.db* /out/gnome-artix*.files*
    names() { for p in "$@"; do ( . "/home/builder/packages/$p/PKGBUILD"; printf "%s\n" "${pkgname[@]}" ); done; }
    files() { for n in $(names "$@"); do ls /out/"$n"-[0-9]*.pkg.tar.zst; done; }
    repo-add -q /out/gnome-artix.db.tar.gz $(files $all)

    if [ -n "$NEXT" ]; then
      make gdm-next /out/next
      rm -f /out/next/gnome-artix-next.*
      repo-add -q /out/next/gnome-artix-next.db.tar.gz /out/next/*.pkg.tar.zst
    fi
  '
ls -l out/
