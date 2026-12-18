#!/bin/bash
# gnome-bound.sh <Artix's gnome-shell version> <Artix's gnome-session version>
# Run from the top of the repository. When Artix has moved to a new GNOME major
# version, raises the bound our packages put on it (see _shell_min in
# packages/gdm/PKGBUILD) and gives the package a new pkgrel, so it is rebuilt,
# tested against the new major and published. Prints what it raised, as words
# for a commit title; prints nothing when the bounds already fit.
#   GDM_MOVED=1   gdm's version was changed in the same run; keep its pkgrel
set -eu

# raise <PKGBUILD> <variable prefix> <package> <Artix version> <how to count pkgrel up>
raise() {
  local file=$1 var=$2 pkg=$3 ver=$4 rel=$5 epoch= rest major cur curmajor new
  case "$ver" in *:*) epoch=${ver%%:*}: ;; esac
  rest=${ver#*:}; major=${rest%%.*}
  case "$major" in ''|*[!0-9]*) echo "gnome-bound: cannot read a major version from '$ver'" >&2; exit 1 ;; esac
  cur=$(sed -n "s/^${var}_min=//p" "$file"); curmajor=${cur#*:}
  [ "$epoch$major" != "$cur" ] || return 0
  # Only upwards: a mirror that is behind must not lower the bound again.
  [ "$epoch" != "${cur%"$curmajor"}" ] || [ "$major" -gt "$curmajor" ] || return 0
  sed -i "s/^${var}_min=.*/${var}_min=$epoch$major/; s/^${var}_max=.*/${var}_max=$epoch$((major + 1))/" "$file"
  if [ "$rel" != keep ]; then
    cur=$(sed -n 's/^pkgrel=//p' "$file")
    case "$rel" in
      whole) new=$((cur + 1)) ;;
      # Ours is Artix's release with ".N" added; count N up.
      point) new=${cur%.*}.$(( ${cur##*.} + 1 )) ;;
    esac
    sed -i "s/^pkgrel=.*/pkgrel=$new/" "$file"
  fi
  printf ' %s-%s' "$pkg" "$major"
}

[ -z "${GDM_MOVED:-}" ] && gdmrel=point || gdmrel=keep
raise packages/gdm/PKGBUILD _shell gnome-shell "$1" "$gdmrel"
raise packages/gnome-session-sysvinit/PKGBUILD _session gnome-session "$2" whole
