# gnome-artix-packages

GNOME with the GDM login screen on [Artix Linux](https://artixlinux.org), without systemd.

Artix already builds current GNOME and GDM against elogind in its `[world]` repository. Installed on their own they do not give you a working login: GDM has no account to run its greeter as, and nothing starts the desktop's components, because GNOME's own session starter needs systemd. This repository provides the two small packages that fill those gaps, and tests them against every Artix update.

It does not rebuild or patch GNOME. Everything else comes unmodified from Artix.

**Status:** dinit only for now. OpenRC, runit and s6 are untested.

## The packages

| Package | What it does |
|---|---|
| `gnome-session-sysvinit` | The session leader: starts the shell, settings daemons, autostart entries and audio. Built from [our fork](https://github.com/ilikehamradio/gnome-session-sysvinit) of fulalas' leader. Replaces the Artix `[galaxy]` package of the same name, which cannot be installed alongside GDM. |
| `gdm-artix-support` | Creates the `gdm-greeter` account and adds one line to GDM's login stacks so the desktop gets its own session bus. |

Both `userspawn` (Artix's default user service manager) and `turnstile` are supported, as is having neither.

## Installing

Trust the key the packages are signed with (`gnome-artix.asc` in this repository):

```sh
curl -fsSLO https://raw.githubusercontent.com/ilikehamradio/gnome-artix-packages/main/gnome-artix.asc
sudo pacman-key --add gnome-artix.asc
sudo pacman-key --lsign-key 95344B0F9B714C4C41178FCCC43771DEC5DBD0EF
```

Then add the repository **above** `[system]` in `/etc/pacman.conf`, so its session leader takes precedence over the one in `[galaxy]`:

```ini
[gnome-artix]
SigLevel = Required
Server = https://github.com/ilikehamradio/gnome-artix-packages/releases/download/stable
```

Then:

```sh
sudo pacman -Syu gnome gdm gdm-dinit gdm-artix-support
sudo dinitctl enable gdm
```

`gdm-artix-support` pulls in the session leader. Disable any other display manager first (for example `sudo dinitctl disable sddm`).

The packages and the database are signed in CI with a key used for nothing else. `stable` holds builds that passed the automated tests and were then promoted by hand; `staging` (same URL, ending in `staging`) holds every build that passed the tests, as soon as it did.

### If you start your own session bus from a profile script

A script in `/etc/profile.d` that starts or replaces the D-Bus session bus will break GDM logins: GNOME's session launcher runs a login shell, so the script replaces the bus after the session has connected to it. Make such a script skip GDM sessions, for example by wrapping it in `[ -z "$GDMSESSION" ]`.

## What is tested

Every change, and every update to Artix's GNOME stack, boots a fresh Artix dinit VM, installs these packages on top of Artix's, and runs a battery of about 40 checks, once for each of `userspawn`, `userspawn` with user-enabled bus and audio services, and `turnstile`:

- the greeter appears; password login, lock and unlock, logout, logging in again
- settings daemons, Xwayland and an X11 app, portals, keyring unlocked at login
- autostart entries run and the home folders are created
- audio: one PipeWire per user, and playback reaches the sound card
- polkit treats the desktop as active (restart, network control)
- a USB stick auto-mounts, is writable, and ejects
- suspend and resume, with the session locked afterwards
- killing the shell returns to the greeter with nothing left running

Not covered by the VM: GPU drivers, laptop lid and backlight, Wi-Fi, Bluetooth, fingerprint readers, multiple monitors.

### Known limitations

- If GDM itself crashes while you are logged in, your session survives but the new greeter does not return you to it. Ctrl+Alt+F7 does.
- Remote login, headless sessions and the Remote Desktop system service depend on systemd and do not work.
- GNOME 52 changes how GDM allocates its greeter account. That is not handled yet.

## How it stays current

| Workflow | When | What |
|---|---|---|
| `build-test.yml` | every push and pull request | builds the packages in a clean Artix container, runs the VM battery, publishes to `staging` when everything passes on `main` |
| `watch.yml` | hourly | opens a pull request when the leader fork moves; re-runs the battery when Artix updates GNOME, GDM, elogind and related packages, and opens an issue if that breaks |
| `promote.yml` | by hand | copies `staging` to `stable` |

The leader fork merges its own upstream hourly.

## Running the tests yourself

Needs Docker, QEMU (KVM strongly recommended), `socat` and `dosfstools`. No root.

```sh
tests/build-packages.sh        # packages and repo database into out/
tests/run.sh userspawn         # or: turnstile, userspawn hostlike, userspawn toolbox, userspawn toolbox-old
```

The VM runs headless. Screenshots and logs end up in `tests/.vm/`.

## Layout

```
packages/gnome-session-sysvinit/   PKGBUILD pinned to a commit of the leader fork
packages/gdm-artix-support/        greeter account, PAM helper and pacman hook
tests/                             VM image build, provisioning, battery
.github/workflows/                 build-test, watch, promote
```

## License

GPL-2.0-or-later, the same as the session leader. See [LICENSE](LICENSE).
