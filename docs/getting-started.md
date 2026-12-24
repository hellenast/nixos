# Getting started

**Installing SuccubiOS on a computer of yours takes none of this any more**: the install stick sets a new machine up with a small config repo of its own, `~/.succubi-os`, which has this repo as an input ([installing.md](installing.md)). A machine set up the way this page describes moves to one with [migrating.md](migrating.md).

What follows is the older way, for changing the OS itself in a fork of this repo.

1. Fork/clone the repo to `~/succubi-os`, which is where `git clone` puts it when run in the home folder. The commands (`deploy` and the rest) look for it there.
2. Put yourself in `user.json`: username, name, time zone, language (locale). (If you'd rather keep pulling from this repo than fork it, leave `user.json` as it is: each of your machines takes a `user.json` of its own in its `hosts/<name>/` folder instead, which `fresh-install.sh` writes from what it asks you, and `succubi-settings` changes afterwards: [machines.md](machines.md#where-the-settings-are).) Replace `sshAuthorizedKeys` there too: it holds my desktop's public key, which every machine but the desktop lets in over SSH, as the user and as root (`system/ssh.nix`). Put your own master machine's key there, or `[]` for no SSH server anywhere. What else all your machines share (cursor theme, first wallpaper) is in `variables.nix`. (`fresh-install.sh` also asks, per machine, whether to let those keys in.)
3. Replace my machines in `hosts/` with yours ([machines.md](machines.md)): one folder per machine, named after its hostname, with a `variables.nix` saying whether it's a laptop, its CPU and GPUs, its disk, keyboard, monitors and the modules it leaves out. Start from a copy of whichever of mine is closest — or let `fresh-install.sh` do it: installing from scratch ([installing.md](installing.md)), it offers to set up "a new machine" from a copy of an existing one, and fills in its hardware, disk and `hardware-configuration.nix` itself.
4. Without `fresh-install.sh`, generate each machine's `hosts/<name>/hardware-configuration.nix` on it (`nixos-generate-config --show-hardware-config --no-filesystems`) — kernel modules and CPU microcode are never portable between machines, and the filesystems come from `modules/system/disko.nix` — and set its `disk` (`ls /dev/disk/by-id/`).
5. Leave out the modules tied to my hardware or apps, by adding them to your machines' `disabledModules` (or deleting their line from `modules/default.nix` / `modules/home/default.nix`, and the file if you like, to drop them everywhere):
   - `apps/amazfit.nix` — a specific smartwatch.
   - `virtualisation/windows-vm.nix` + `virtualisation/audio-routing.nix` — a Windows VM for one Windows-only voice changer, plus the virtual mic that brings its output back to the host. They go together.
   - `gaming/vr.nix` — a specific headset workflow.
   - `desktop/macropad.nix`, `gaming/input-remapper.nix`, `gaming/openrazer.nix` — one macro pad and one Razer keypad, with my layouts.
   - `gaming/niflheim.nix`, `network/tailscale.nix` — the libraries for one game's Linux client, and the private network a test server of it is played over.
   - `apps/beeper-bridges.nix` — bridges for my Beeper account; yours needs its own logins ([beeper-bridges.md](beeper-bridges.md)).
   - `system/backup.nix` — backs up to Proton Drive; its list of what to leave out is written around my home folder ([backups.md](backups.md)).
   - `network/protonvpn.nix` needs your own WireGuard config in `secrets/secrets.yaml` (see [protonvpn.md](protonvpn.md)); its `apps` list and `network/tor.nix`'s launcher are personal choices too.
   - `system/secrets.nix` is encrypted for my age key. Either re-encrypt for your own ([secrets.md](secrets.md)) or leave it out together with `network/protonvpn.nix`, which reads its secret.
6. Your own wallpapers: they come from a `Wallpapers` folder in your Proton Drive, which every deploy brings to `~/Pictures/Wallpapers`. None are in the repo; without them the picker starts empty ([theming.md](theming.md#wallpapers-proton-drive-drive-sync)). The shell's power-menu and media-player GIFs are in `modules/home/caelestia-gifs/` if you want to swap them.
7. Deploy ([deploying.md](deploying.md)), then work through [manual-setup.md](manual-setup.md) for what a rebuild can't do on its own.

Where a module depends on another one, `modules/default.nix` says so next to its line.
