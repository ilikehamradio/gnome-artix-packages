#!/bin/bash
# Checks the GNOME version bound of our gdm and gnome-session-sysvinit with
# pacman itself, against a pretend Artix repository in a scratch root:
#   - a minor GNOME update goes through
#   - a new GNOME major, before our build for it exists, is refused whole
#   - once our build for it exists, the same update goes through
# The dependency lines come from the real PKGBUILDs; "our build for the new
# major" is what .github/scripts/gnome-bound.sh makes of them, as in watch.yml.
# Needs pacman, repo-add and bsdtar; fakeroot when not run as root. Downloads
# and installs nothing real.
#   bound-test.sh [directory for the messages pacman printed]
set -euo pipefail
top=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
msgs=${1:-$W/msgs}; mkdir -p "$msgs"
[ "$(id -u)" = 0 ] && fr= || fr=fakeroot

# pkg <repo> <name> <version> [dependency...]: an empty package with that metadata
pkg() {
  local repo=$1 name=$2 ver=$3 d; shift 3
  mkdir -p "$W/$repo" "$W/b"
  { printf 'pkgname = %s\npkgver = %s\npkgdesc = test\nbuilddate = 0\nsize = 0\narch = any\n' "$name" "$ver"
    for d in "$@"; do printf 'depend = %s\n' "$d"; done; } > "$W/b/.PKGINFO"
  bsdtar -C "$W/b" --zstd -cf "$W/$repo/$name-${ver/:/_}-any.pkg.tar.zst" .PKGINFO
}
# publish <repo>: (re)write its database from the newest file of each package
publish() { rm -f "$W/$1/$1".db* "$W/$1/$1".files*; repo-add -q "$W/$1/$1.db.tar.gz" "$W/$1"/*.pkg.tar.zst >/dev/null; }
# ours <tree>: our two packages as that tree's PKGBUILDs describe them
ours() {
  local p
  for p in gdm gnome-session-sysvinit; do
    ( . "$1/packages/$p/PKGBUILD"
      mapfile -t deps < <(printf '%s\n' "${depends[@]}" | grep -E '^gnome-(shell|session)[<>=]')
      [ "${#deps[@]}" = 2 ] || { echo "bound-test: $p carries no version bound" >&2; exit 1; }
      rm -f "$W/ours/$p"-*.pkg.tar.zst; pkg ours "$p" "$pkgver-$pkgrel" "${deps[@]}" )
  done
  publish ours
}
artix() { rm -f "$W"/artix/*.pkg.tar.zst; pkg artix gnome-shell "$1"; pkg artix gnome-session "$2"; publish artix; }
newroot() {
  R=$W/root$1; mkdir -p "$R/var/lib/pacman" "$R/cache"
  # Ours above Artix's, as the README has users set it up.
  printf '[options]\nArchitecture = auto\nSigLevel = Never\n[ours]\nServer = file://%s/ours\n[artix]\nServer = file://%s/artix\n' "$W" "$W" > "$R/pacman.conf"
}
# -Syy throughout: the pretend repositories change faster than their timestamps.
pm() { LC_ALL=C $fr pacman --root "$R" --dbpath "$R/var/lib/pacman" --cachedir "$R/cache" --config "$R/pacman.conf" --noconfirm "$@"; }
has() { pm -Q "$1" | grep -qx "$1 $2" || { echo "FAIL  $3 -- $(pm -Q "$1")"; exit 1; }; }
ok() { echo "PASS  $1"; }

# Where things stand today, from the PKGBUILDs.
smin=$(sed -n 's/^_shell_min=//p' "$top/packages/gdm/PKGBUILD"); epoch=${smin%"${smin#*:}"}; major=${smin#*:}
next=$((major + 1))

newroot 1
artix "$epoch$major.1-1" "$major.0-1"; ours "$top"
pm -Sy gdm gnome-session-sysvinit >/dev/null
has gnome-shell "$epoch$major.1-1" "install"; ok "our packages install next to GNOME $major"

artix "$epoch$major.2-1" "$major.1-1"
pm -Syyu >/dev/null
has gnome-shell "$epoch$major.2-1" "minor update"; has gnome-session "$major.1-1" "minor update"
ok "a minor GNOME update goes through"

artix "$epoch$next.0-1" "$next.0-1"
if pm -Syyu > "$msgs/major-refused.txt" 2>&1; then echo "FAIL  GNOME $next was installed next to our build for $major"; cat "$msgs/major-refused.txt"; exit 1; fi
grep -q "breaks dependency 'gnome-shell<$epoch$next' required by gdm" "$msgs/major-refused.txt" &&
grep -q "breaks dependency 'gnome-session<$next' required by gnome-session-sysvinit" "$msgs/major-refused.txt" ||
  { echo "FAIL  pacman refused GNOME $next, but not for the bound"; cat "$msgs/major-refused.txt"; exit 1; }
has gnome-shell "$epoch$major.2-1" "refusal changed something"; has gnome-session "$major.1-1" "refusal changed something"
ok "GNOME $next before our build for it: pacman refuses and changes nothing"

# Our build for the new major, made the way watch.yml makes it.
mkdir -p "$W/tree"; cp -r "$top/packages" "$top/.github" "$W/tree/"
raised=$(cd "$W/tree" && .github/scripts/gnome-bound.sh "$epoch$next.0-1" "$next.0-1")
[ "$raised" = " gnome-shell-$next gnome-session-$next" ] || { echo "FAIL  gnome-bound.sh raised: '$raised'"; exit 1; }
ours "$W/tree"
pm -Syyu >/dev/null
has gnome-shell "$epoch$next.0-1" "update with our new build"; has gnome-session "$next.0-1" "update with our new build"
newgdm=$( . "$W/tree/packages/gdm/PKGBUILD"; echo "$pkgver-$pkgrel" ); has gdm "$newgdm" "update with our new build"
ok "GNOME $next with our build for it: the same update goes through"

# The other way round: our new build is out, the user's Artix mirror is behind.
newroot 2
artix "$epoch$major.2-1" "$major.1-1"; ours "$top"
pm -Sy gdm gnome-session-sysvinit >/dev/null
ours "$W/tree"
if pm -Syyu > "$msgs/mirror-behind.txt" 2>&1; then echo "FAIL  our build for $next was installed next to GNOME $major"; exit 1; fi
grep -q "unable to satisfy dependency 'gnome-shell>=$epoch$next' required by gdm" "$msgs/mirror-behind.txt" ||
  { echo "FAIL  pacman refused, but not for the bound"; cat "$msgs/mirror-behind.txt"; exit 1; }
has gnome-shell "$epoch$major.2-1" "refusal changed something"
ok "our build for $next on a mirror still at $major: pacman refuses and changes nothing"

# Leaving GNOME: the bound adds no new dependency, so this is as before.
pm -R gdm gnome-session-sysvinit gnome-shell gnome-session >/dev/null
ok "our packages and GNOME can be removed together"
echo "== messages pacman printed are in $msgs"
