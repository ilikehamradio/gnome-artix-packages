# Handoff: three limitations + all inits (2026-12-17)

Work in progress, parked on a side branch so it can be picked up on another
computer. Nothing here is on `main`, and nothing has been published.
Delete this file before merging.

## Where the code is

| Repository | Branch | Holds |
|---|---|---|
| `ilikehamradio/gnome-artix-packages` | `wip/limitations-all-inits` | packages, tests, CI, README |
| `ilikehamradio/gnome-session-sysvinit` | `wip/limitations-all-inits` | session leader changes (based on `artix-gdm`) |

`packages/gnome-session-sysvinit/PKGBUILD` still pins the old leader commit.
Tests build the leader from the checkout instead (`LEADER_DIR=`, below).

## Picking it up

```sh
mkdir -p ~/Documents/Code && cd ~/Documents/Code
git clone -b wip/limitations-all-inits https://github.com/ilikehamradio/gnome-artix-packages
git clone -b wip/limitations-all-inits https://github.com/ilikehamradio/gnome-session-sysvinit
cd gnome-artix-packages
NEXT=1 LEADER_DIR=../gnome-session-sysvinit tests/build-packages.sh   # about 15 minutes
tests/run.sh s6 none remote                                           # about 25 minutes per run
```

Needs Docker, QEMU with KVM, `socat`, `dosfstools`. VM images are built on the
first run of each init. `LAB_INSTANCE=1` (2, ...) with `LAB_MEM=4G` runs VMs
side by side. If gitlab.gnome.org is down the first build fails; retry later
(afterwards sources are cached in `tests/.vm/src`).

## What was done

1. **GDM crash**: logging in at the restarted GDM's login screen returns to the
   surviving desktop, unlocked; logging out afterwards cleans up. A PAM hook
   (`gdm-artix-support`, `recover`) plus a small exit hook in the leader.
2. **Remote login**: works over RDP through GDM. Needs rebuilt `gdm` (one
   patch) and `gnome-remote-desktop` (remote login service on elogind, service
   files and an enable helper for all four inits), kept in a second, opt-in
   repo database, `gnome-artix-remote`. **That name was my choice; confirm or
   rename it.** The leader starts the handover and desktop sharing daemons.
3. **GNOME 52 login screen account**: `gdm-artix-support` detects a GDM that
   allocates its own accounts, removes the static ones and adds `elogind` to
   `/etc/nsswitch.conf`; also runs from a pacman hook when `gdm` is upgraded.
4. **All inits**: the harness now takes `run.sh <init> <user services> [flavour]`
   for dinit, OpenRC, runit and s6. CI matrix, `watch.yml` (follows Artix's
   `gdm`/`gnome-remote-desktop` versions) and both READMEs are updated.

## Test results with the final packages

| Run | Result |
|---|---|
| `dinit userspawn remote` | 68 / 68 passed |
| `openrc turnstile remote` | 68 / 68 passed |
| `dinit userspawn next` (GNOME 52 upgrade) | 51 / 51 passed |
| `runit none remote` | 67 / 68; failed "remote: logging in again returns to it" (item 1 below) |
| `s6 none remote` | stopped at 54 / 68 with 0 failed, in the middle of the RDP checks |

The `remote` flavour includes every core check, the ten GDM-crash checks, the
remote login checks and desktop sharing. A first s6 run failed the remote
login checks because the s6 service files were missing from the
`gnome-remote-desktop` package; that is fixed, and in the stopped re-run the
service started and the client got its login screen.

Earlier in the day the *old* published packages passed the original 41 checks
on dinit+userspawn, OpenRC (none and turnstile) and runit (none).

## Still to do, in order

1. **runit, reconnect check**: "remote: logging in again returns to it" failed
   once (67/68). The following checks passed (client connected to the desktop,
   no login screen left behind), so it looks like the check ran before the
   remote login screen had closed; give it a wait loop in `tests/battery.sh`
   and re-run `tests/run.sh runit none remote`.
2. Re-run `tests/run.sh s6 none remote` to the end.
3. Runs not started yet: `dinit turnstile`, `dinit userspawn hostlike`,
   `dinit userspawn toolbox`, `dinit userspawn toolbox-old`, `openrc none`,
   `runit userspawn`, and `next` on another init or two (`remote-next` at least once).
4. `packages/gnome-remote-desktop/PKGBUILD` has `b2sums` all `SKIP`; fill in
   the local files' sums.
5. Check two README statements that were not tested: that removing
   `gdm-artix-support` takes `elogind` out of nsswitch again, and the
   "at most four clients at the login screen" figure.
6. The CI workflow changes have never run on GitHub.
7. Publish: push the leader to `artix-gdm`; set `_commit`, `pkgver`, `pkgrel`
   in `packages/gnome-session-sysvinit/PKGBUILD` to that commit; merge this
   branch to `main`. CI then publishes to `staging`; `stable` is by hand.

## Things that cost time

- The `next` flavour upgrades only `gdm`/`libgdm`; a full `-Syu` in the VM hit
  an unrelated Artix conflict (`geocode-glib`).
- The s6 container image has its supervision FIFOs as plain files, so `reboot`
  silently did nothing; `tests/provision-base.sh` repairs them.
- A stale repo database next to new packages of the same version makes pacman
  fail with "Exceeded the maximum allowed file size".
