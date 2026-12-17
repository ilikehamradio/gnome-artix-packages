# gnome-artix-packages

GNOME with the GDM login screen on [Artix Linux](https://artixlinux.org), without systemd.

Artix already builds current GNOME and GDM against elogind in its `[world]` repository. Installed on their own they do not give you a working login: GDM has no account to run its login screen as, and nothing starts the desktop's components, because GNOME's own session starter needs systemd. This repository provides the two small packages that fill those gaps, and tests them against every Artix update.

The desktop itself is not rebuilt or patched; it comes unmodified from Artix. The one exception is optional: [remote login](#remote-login) needs GDM and gnome-remote-desktop built differently from Artix's, and those two builds are kept in a separate repository that you add only if you want it.

**Status:** tested on all four inits Artix offers: dinit, OpenRC, runit and s6.

## The packages

| Package | What it does |
|---|---|
| `gnome-session-sysvinit` | The session leader: starts the shell, settings daemons, autostart entries and audio. Built from [our fork](https://github.com/ilikehamradio/gnome-session-sysvinit) of fulalas' leader. Replaces the Artix `[galaxy]` package of the same name, which cannot be installed alongside GDM. |
| `gdm-artix-support` | Provides the accounts GDM's login screens run as, gives the desktop its own session bus, and takes you back to your running desktop when GDM was restarted underneath it. |

Each init's user service manager is supported, and so is having none: `userspawn` and `turnstile` on dinit, `turnstile` on OpenRC, `userspawn` on runit.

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

Then install GNOME, GDM with the service for your init, and `gdm-artix-support`, which pulls in the session leader. Disable any other display manager first.

| Init | Install | Enable |
|---|---|---|
| dinit | `sudo pacman -Syu gnome gdm gdm-dinit gdm-artix-support` | `sudo dinitctl enable gdm` |
| OpenRC | `sudo pacman -Syu gnome gdm gdm-openrc gdm-artix-support` | `sudo rc-update add gdm default` |
| runit | `sudo pacman -Syu gnome gdm gdm-runit gdm-artix-support` | `sudo ln -s /etc/runit/sv/gdm /run/runit/service/` |
| s6 | `sudo pacman -Syu gnome gdm gdm-s6 gdm-artix-support` | `sudo s6 set enable gdm && sudo s6 set commit && sudo s6 live install` |

The packages and the databases are signed in CI with a key used for nothing else. `stable` holds builds that passed the automated tests and were then promoted by hand; `staging` (same URL, ending in `staging`) holds every build that passed the tests, as soon as it did.

### If you start your own session bus from a profile script

A script in `/etc/profile.d` that starts or replaces the D-Bus session bus will break GDM logins: GNOME's session launcher runs a login shell, so the script replaces the bus after the session has connected to it. Make such a script skip GDM sessions, for example by wrapping it in `[ -z "$GDMSESSION" ]`.

## Remote login

GNOME's remote login lets you connect with an RDP client to a machine nobody is logged in to, get GDM's login screen, and log in to a desktop that runs without a monitor. Artix builds gnome-remote-desktop without this, because upstream ties it to systemd, and Artix's GDM can run only one login screen at a time.

A second repository holds the two packages rebuilt so that it works:

| Package | What differs from Artix's |
|---|---|
| `gnome-remote-desktop` | Built with the remote login service, against elogind, with a service for each init. Where GNOME asks systemd to start or enable a service, it runs a small script that does it on the init in use. |
| `gdm` | One patch: a GDM built for elogind may run more than one login screen, as a remote login needs. |

Both follow Artix's versions; a workflow proposes the update when Artix moves. To use them, add this **above** `[gnome-artix]`:

```ini
[gnome-artix-remote]
SigLevel = Required
Server = https://github.com/ilikehamradio/gnome-artix-packages/releases/download/stable
```

Then, as described in [gnome-remote-desktop's documentation](https://gitlab.gnome.org/GNOME/gnome-remote-desktop#headless-multi-user), give the service a certificate and the credentials RDP clients connect with, and enable it. `enable` also starts the service and enables it at boot, on any of the four inits. GNOME Settings (System, Remote Desktop, Remote Login) does the same.

```sh
sudo pacman -Syu gdm gnome-remote-desktop
sudo -u gnome-remote-desktop sh -c '
  mkdir -p ~/.local/share/gnome-remote-desktop && cd ~/.local/share/gnome-remote-desktop &&
  openssl req -new -newkey rsa:4096 -days 720 -nodes -x509 -subj /CN=$(hostname) -out tls.crt -keyout tls.key'
sudo grdctl --system rdp set-tls-key ~gnome-remote-desktop/.local/share/gnome-remote-desktop/tls.key
sudo grdctl --system rdp set-tls-cert ~gnome-remote-desktop/.local/share/gnome-remote-desktop/tls.crt
sudo grdctl --system rdp set-credentials <rdp user> <rdp password>
sudo grdctl --system rdp enable
```

Restart GDM (or reboot) after installing the rebuilt `gdm`. A client then connects to port 3389 with the RDP credentials and logs in at the login screen with an account's own password.

Desktop sharing (Settings, System, Remote Desktop, Desktop Sharing) needs none of this; it works with Artix's own packages, and the session leader starts its service at login.

Not set up: smart card redirection over RDP, which needs `pcscd` configured for the service.

## What is tested

Every change, and every update to Artix's GNOME stack, boots fresh Artix VMs, installs these packages on top of Artix's, and runs a battery of 51 checks, 68 with remote login. The runs cover each init with each of its user service managers: dinit with `userspawn` (also with user-enabled bus and audio services) and with `turnstile`, OpenRC with none and with `turnstile`, runit with none and with `userspawn`, and s6.

- the login screen appears; password login, lock and unlock, logout, logging in again
- settings daemons, Xwayland and an X11 app, portals, keyring unlocked at login
- autostart entries run and the home folders are created
- audio: one PipeWire per user, and playback reaches the sound card
- polkit treats the desktop as active (restart, network control)
- a USB stick auto-mounts, is writable, and ejects
- suspend and resume, with the session locked afterwards
- killing the shell returns to the login screen with nothing left running
- killing GDM while logged in: the desktop survives, logging in at the new login screen returns to it, unlocked, and logging out afterwards leaves nothing behind
- remote login, on each init: an RDP client gets a login screen, logs in to a desktop, disconnects, and reaches the same desktop again; desktop sharing starts and stops with its setting

Not covered by the VM: GPU drivers, laptop lid and backlight, Wi-Fi, Bluetooth, fingerprint readers, multiple monitors.

### When GDM is restarted

On these inits a desktop outlives the GDM that started it, where systemd would end it. The restarted GDM knows nothing of that desktop and shows a login screen. Log in there as the same user: instead of starting a second desktop, or offering to stop the first, the login switches back to the running one and unlocks it. Logging out of it later returns to the login screen as usual.

### GNOME 52

From GNOME 52, GDM no longer uses accounts from `/etc/passwd` for its login screens. It makes them up while it runs and expects the system to look them up through userdb, which elogind provides. `gdm-artix-support` handles the change when the `gdm` package is upgraded: it removes the `gdm-greeter` accounts and adds `elogind` to the `passwd`, `group` and `shadow` lines of `/etc/nsswitch.conf` (removing the package takes it out again). It also makes sure the directory GDM answers those lookups in exists before GDM starts. This was tested on all four inits with GDM built from its development branch, as an upgrade from GNOME 51, including remote login; it will be tested again when Artix ships GNOME 52.

### Known limitations

- A desktop that outlived a GDM restart is found again only by logging in as its user. Until then it keeps running where it was (Ctrl+Alt+F7, or the next number, shows it).
- Remote login: smart card redirection is not set up, and at most four clients can be at the login screen at the same time on GNOME 51. Clients that have logged in do not count.

## How it stays current

| Workflow | When | What |
|---|---|---|
| `build-test.yml` | every push and pull request | builds the packages in a clean Artix container, runs the VM battery on every init, publishes to `staging` when everything passes on `main` |
| `watch.yml` | hourly | opens a pull request when the leader fork moves, or when Artix moves `gdm` or `gnome-remote-desktop`; re-runs the battery when Artix updates GNOME, GDM, elogind, an init and related packages, and opens an issue if that breaks |
| `promote.yml` | by hand | copies `staging` to `stable` |

The leader fork merges its own upstream hourly.

## Running the tests yourself

Needs Docker, QEMU (KVM strongly recommended), `socat` and `dosfstools`. No root.

```sh
tests/build-packages.sh              # packages and repo databases into out/
tests/run.sh dinit userspawn         # run.sh <init> <user services> [flavour]
tests/run.sh openrc turnstile remote
```

| Init | User services | Flavours |
|---|---|---|
| `dinit` | `userspawn`, `turnstile`, `none` | `hostlike`, `toolbox`, `toolbox-old` (session bus setups found on real machines), `remote`, `next` |
| `openrc` | `turnstile`, `none` | `remote`, `next` |
| `runit` | `userspawn`, `none` | `remote`, `next` |
| `s6` | `none` | `remote`, `next` |

`remote` installs the remote login packages and adds the RDP checks, driven by a client in a container. `next` upgrades to GDM's development branch first; build it with `NEXT=1 tests/build-packages.sh`. `remote-next` does both.

The VMs run headless. Screenshots and logs end up in `tests/.vm/`. `LAB_INSTANCE=1` (2, 3, ...) runs a VM next to another one; `KEEP=1` leaves it up for a look around with `tests/vmctl.sh ssh`.

## Layout

```
packages/gnome-session-sysvinit/   PKGBUILD pinned to a commit of the leader fork
packages/gdm-artix-support/        login screen accounts, PAM helpers, pacman hooks, udev rule
packages/gdm/                      Artix's GDM plus one patch          (gnome-artix-remote)
packages/gnome-remote-desktop/     with the remote login service       (gnome-artix-remote)
tests/                             VM image build, provisioning, battery, RDP client
tests/gdm-next/                    GDM's development branch, for testing only
.github/workflows/                 build-test, watch, promote
```

## License

GPL-2.0-or-later, the same as the session leader and the two rebuilt packages. See [LICENSE](LICENSE).
