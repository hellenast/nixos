# SuccubiOS

<img width="2560" height="1440" alt="Screenshot_2026-08-17_14-31-32" src="https://github.com/user-attachments/assets/b71220f4-7a07-47f7-8b13-44e40ff8364f" />

[NixOS](https://nixos.org) + [Hyprland](https://hypr.land) + [caelestia-shell](https://github.com/caelestia-dots/shell) + mods.

This is my personal flake config for it, for three machines — a desktop and two laptops — built to be forkable: who uses them (username, time zone, language) lives in `user.json`, what else they share (cursor theme) in `variables.nix`, and what makes each one different (laptop or not, GPUs, keyboard, monitors, modules left out) in its own `hosts/<name>/variables.nix`. It's declarative except for a handful of things that genuinely can't be (accounts, pairing, stateful data), all listed in the docs.

## Layout

```
flake.nix            inputs, and one configuration per machine in hosts/
user.json            who uses the machines: username, name, time zone, language, SSH keys
variables.nix        what else every machine shares: cursor, first wallpaper
hosts/<name>/        each machine: its variables.nix and hardware-configuration.nix
prepare-usb.sh       makes the install stick: the live ISO, and a machine's own config repo with its age key when there is one (or, with --vm, two ISOs for a VM; with --folder, the files in a folder)
prepare-usb.ps1      the same, from Windows
fresh-install.sh     from-scratch install, run from that stick: by its install window, or `sudo fresh-install`
installer/           the stick's ISOs: the live desktop with its install window (nix build .#installer-iso), and a minimal text one
templates/config/    what a machine's own config repo starts as (~/.succubi-os, which the installer makes)
secrets/             sops-encrypted secrets (safe to commit)
modules/
  default.nix        the list of system modules
  system/            disk, boot, name and logo, GPU, hardware, users, nix (+ the deploy command), the settings command, memory, CPU scheduler, power, disk health, snapshots, SSH between the machines, secrets, backups
  desktop/           Hyprland session, audio, caelestia (system side), Thunar, GNOME Disks, Mission Center, Flatpak, macro pad
  apps/              dev tooling, Claude Code and its shared memory, Amazfit watch, self-hosted Beeper bridges
  gaming/            Steam (+ Millennium theme), Heroic (+ caelestia theme), ProtonPlus, Minecraft, Roblox (+ anti-AFK), CrossMacro, Input Remapper, OpenRazer, trainers, VR, VRChat avatar tools, Niflheim
  virtualisation/    Windows VM + its virtual mic, Waydroid
  network/           ProtonVPN split tunnel, Tor, Tailscale, the laptops' home-network-only ports
  home/              home-manager: caelestia, Hyprland config, terminal, your own secrets, environments, apps
server/              the Oracle Cloud server, for the self-hosted Beeper bridges
pi/                  the Raspberry Pi at home: Pi-hole, VPN gateway (nix build path:.#pi-sd-image)
tests/               the boot test, the scripts' tests, the linters (docs/deploying.md)
.github/             the checks GitHub runs on every push, and the weekly input bump
docs/
```

## Docs

- [Getting started](docs/getting-started.md) — adapting this repo to your own machines
- [Machines](docs/machines.md) — the desktop and the laptops, and what each machine's variables do
- [Self-hosted Beeper bridges](docs/beeper-bridges.md) — Beeper's bridges and voice message transcription on the desktop, later an Oracle Cloud VM
- [Shared Claude memory](docs/ai-memory.md) — one long-term memory for Claude Code on every machine, served from the desktop
- [Raspberry Pi](docs/raspberry-pi.md) — Pi-hole for the home network on a Pi 3B, installed from an SD card image that already has SSH
- [Deploying and updating](docs/deploying.md) — the `deploy` command, keeping things up to date, the checks on GitHub (every machine built, the desktop boot-tested) and the weekly input bump
- [Backups](docs/backups.md) — nightly, encrypted, to Proton Drive; restoring
- [When something breaks](docs/recovery.md) — going back to an earlier system, from the desktop, the boot menu or the install stick
- [Keyboard shortcuts](docs/keybinds.md) — every shortcut of the desktop, and which ones this repo changes
- [Installing](docs/installing.md) — the install stick, the install window, and what ends up on the disk
- [Moving a machine to a config repo](docs/migrating.md) — for a machine installed when its settings still lived in this repo
- [Modules](docs/modules.md) — what every module does
- [Manual setup](docs/manual-setup.md) — everything `nixos-rebuild` can't do for you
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

It builds the system straight from the git repo in `~/succubi-os` (as you, without a password), switches to it (that part asks for the password) and lists what changed. See [docs/deploying.md](docs/deploying.md) for what goes into the build, and for the same step by hand on a machine that doesn't have the command yet.

## License

Copyright (C) 2026 HyenaFromHell.

This repo is free software under the [GNU Affero General Public License, version 3](LICENSE) (AGPL-3.0-only). You may use, change and share it; a changed version you pass on, or let others use over a network, has to come with its source, under the same license. It comes with no warranty.

That covers what's written here: the Nix modules, the scripts, the tests and the docs. The software the modules install and the flake's inputs keep their own licenses.
