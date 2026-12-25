# SuccubiOS

<img width="2560" height="1440" alt="Screenshot_2026-08-17_14-31-32" src="https://github.com/user-attachments/assets/b71220f4-7a07-47f7-8b13-44e40ff8364f" />

[NixOS](https://nixos.org) + [Hyprland](https://hypr.land) + [caelestia-shell](https://github.com/caelestia-dots/shell) + mods.

It's an operating system you install from a USB stick and keep up to date from the bar: a whole desktop, with the apps, the gaming setup and the theming already wired together. It's declarative except for a handful of things that genuinely can't be (accounts, pairing, stateful data), all listed in the docs.

## Installing

Make the install stick (`prepare-usb.sh` on Linux, `prepare-usb.ps1` on Windows), boot it, and its install window asks the rest: [docs/installing.md](docs/installing.md).

Or take the ISO alone from the [releases](https://github.com/hellenast/succubi-os/releases), where its notes say what to expect and how to join its parts, and write it to a stick with any tool, Ventoy included. It's a pre-alpha: installing erases the disk it's given.

## How a machine is set up

The OS is this repo. A machine's own settings aren't in it: they're in a small **config repo** on the machine, `~/.succubi-os`, which the installer makes. It holds the machine's hardware, who uses it and which modules it leaves out, and names this repo as the OS it's built with:

```
~/.succubi-os/
  flake.nix            "my machines, built with SuccubiOS"
  flake.lock           the SuccubiOS commit this machine runs
  hosts/<name>/        each machine: variables.nix, user.json, hardware-configuration.nix
```

The settings window changes those files, and the bar's Deploy button moves the machine to the latest SuccubiOS. Several machines can share one config repo, which can also hold modules, secrets and settings of its own ([docs/getting-started.md](docs/getting-started.md)).

## Layout of this repo

```
flake.nix            inputs, what a config repo's machines are built from (lib.mkFlake), the install stick's ISOs, the tests
variables.nix        the defaults of every setting a machine has
hosts/               the example machines: what a new machine starts from, and what the ISO and the tests are built from
templates/config/    what a config repo starts as
prepare-usb.sh       makes the install stick: the live ISO, and a machine's own config repo with its age key when there is one (or, with --vm, two ISOs for a VM; with --folder, the files in a folder)
prepare-usb.ps1      the same, from Windows
fresh-install.sh     from-scratch install, run from that stick: by its install window, or `sudo fresh-install`
installer/           the stick's ISOs: the live desktop with its install window (nix build .#installer-iso), and a minimal text one
modules/
  default.nix        the list of system modules
  system/            disk, boot, name and logo, GPU, hardware, users, nix (+ the deploy command), the settings command, memory, CPU scheduler, power, disk health, snapshots, SSH, secrets, backups
  desktop/           Hyprland session, audio, caelestia (system side), Thunar, GNOME Disks, Mission Center, Flatpak, macro pad, soundboard
  apps/              dev tooling, Claude Code, Amazfit watch
  gaming/            Steam (+ Millennium theme), Heroic (+ caelestia theme), ProtonPlus, Minecraft, Roblox (+ anti-AFK), CrossMacro, Input Remapper, OpenRazer, trainers, VR, VRChat avatar tools, Niflheim
  virtualisation/    Windows VM + its virtual mic, Waydroid
  network/           ProtonVPN split tunnel, Tor, Tailscale
  home/              home-manager: caelestia, Hyprland config, terminal, your own secrets, environments, apps
tests/               the boot test, the scripts' tests, the linters (docs/deploying.md)
.github/             the checks GitHub runs on every push, the weekly input bump, the ISO's release
docs/
```

## Docs

- [Installing](docs/installing.md) — the install stick, the install window, and what ends up on the disk
- [Getting started](docs/getting-started.md) — your machine's config repo: changing it, adding machines, modules of your own
- [Machines](docs/machines.md) — every setting a machine has, laptops, NVIDIA
- [Modules](docs/modules.md) — what every module does
- [Deploying and updating](docs/deploying.md) — the `deploy` command and the bar's Deploy button, and, for work on the OS, the checks on GitHub and the weekly input bump
- [Backups](docs/backups.md) — nightly, encrypted, to Proton Drive; restoring
- [When something breaks](docs/recovery.md) — going back to an earlier system, from the desktop, the boot menu or the install stick
- [Keyboard shortcuts](docs/keybinds.md) — every shortcut of the desktop, and which ones SuccubiOS changes
- [Moving a machine to a config repo](docs/migrating.md) — for a machine installed when its settings still lived in this repo
- [Manual setup](docs/manual-setup.md) — everything a rebuild can't do for you
  - [Secrets](docs/secrets.md) — sops-nix and the age key
  - [Environments](docs/environments.md) — a job's tokens, Claude account and cloud sign-ins, kept to its own folders
  - [ProtonVPN](docs/protonvpn.md) — WireGuard config, per-app VPN
  - [Caelestia theming](docs/theming.md) — Spotube, Vesktop, VSCodium, Zen, Helium, ZapZap, Beeper, qBittorrent, Steam, Heroic
  - [Gaming](docs/gaming.md) — Steam/GameMode, MangoHud, Heroic, ProtonPlus, Minecraft (both editions), Roblox anti-AFK / CrossMacro, Tartarus Pro keys and lighting, trainers, VR, Niflheim
  - [VMs and containers](docs/virtualisation.md) — Windows VM / Dubbing AI, Waydroid
  - [Macro pad](docs/macropad.md) — soundboard, app and desktop profiles, flashing the pad
  - [Soundboard](docs/soundpad.md) — PipeWire Soundpad: sounds into a virtual microphone, from its window or a key

## Deploying

```
deploy
```

It builds the system from the machine's config repo, `~/.succubi-os`, with the SuccubiOS commit its `flake.lock` names (as you, without a password), switches to it (that part asks for the password) and lists what changed. The bar's Deploy button does the same after moving to the latest SuccubiOS. See [docs/deploying.md](docs/deploying.md).

## License

Copyright (C) 2026 HyenaFromHell.

This repo is free software under the [GNU Affero General Public License, version 3](LICENSE) (AGPL-3.0-only). You may use, change and share it; a changed version you pass on, or let others use over a network, has to come with its source, under the same license. It comes with no warranty.

That covers what's written here: the Nix modules, the scripts, the tests and the docs. The software the modules install and the flake's inputs keep their own licenses.
