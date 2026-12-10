# Deploying and updating

## Deploying

The repo lives in `~/nixos`; the system is built from a copy in `/etc/nixos`. The `deploy` command (`modules/system/nix.nix`) makes that copy, rebuilds, and then lists the packages that were added, removed or changed version:

```
deploy              # rebuild and switch to it now
deploy boot         # rebuild, and use it from the next boot
deploy test         # switch now, but boot the old one next time
deploy dry-build    # only show what would be built
```

Run it as your own user; it asks for the password itself: `sudo`'s prompt in a terminal, polkit's dialog without one (the bar's icon, below). Both run the same root half, `deploy-system`, which does the copy and the rebuild. By hand, which is also how the first deploy goes on a machine that doesn't have the command yet, it's:

```
sudo rm -rf /etc/nixos/modules /etc/nixos/hosts && sudo cp -r ~/nixos/*.nix ~/nixos/flake.lock ~/nixos/modules ~/nixos/hosts ~/nixos/secrets /etc/nixos/ && cd /etc/nixos && sudo nixos-rebuild switch --flake .#
```

- `*.nix` picks up `flake.nix` and `variables.nix`; `flake.lock` is named on its own; `modules/`, `hosts/` and `secrets/` are copied whole. `secrets/secrets.yaml` is encrypted, so copying it around is fine ([secrets.md](secrets.md)).
- `/etc/nixos/modules` and `/etc/nixos/hosts` are cleared first so a module or machine deleted or renamed in the repo doesn't linger there.
- **`flake.lock` is copied too**, so `/etc/nixos` builds exactly the input versions locked in `~/nixos` — the ones reviewed with `update-flake.sh` (below). Leaving it out makes the rebuild use whatever lock `/etc/nixos` already has: input updates silently don't happen, and module changes that depend on them fail to build.
- `nixos-rebuild switch --flake .#` (no name after `#`) builds the `nixosConfigurations` entry matching the machine's actual hostname: its folder in `hosts/` ([machines.md](machines.md)). The same command works on every machine.

### The laptops, from the desktop

`deploy-laptops` (desktop only, `modules/system/ssh.nix`) updates the laptops the way they'd update themselves, without walking over to them:

```
deploy-laptops                      # every machine in hosts/ but the desktop
deploy-laptops hyena-lt-intel       # only the ones named
```

For each one it runs `git pull` in the laptop's `~/nixos`, builds the pulled commit's system on the desktop and copies it over, then runs the laptop's own `deploy`, which asks for **that laptop's** sudo password and finds everything already built (so hyena-lt-intel, with its 3.5 GiB, never builds a big system itself). Push first: the laptops pull from GitHub.

- The laptops have no fixed address, so it finds them by asking every address on the home network with SSH open for its hostname. A laptop that's off, asleep or on another network is reported and skipped.
- A `git pull` that can't fast-forward (local changes or commits on the laptop) skips that laptop.
- If the build on the desktop fails, the laptop's `deploy` builds it itself.

### What's not deployed yet

Every machine counts the commits in its `~/nixos` that it hasn't deployed: the ones on GitHub and the ones made or pulled locally, since the commit its last `deploy` recorded. The bar shows the count as a badge on an icon, the last of the status icons (under the Bluetooth ones); with nothing to deploy, the icon stays, without the badge. Hovering it lists the newest commits, or says "Up to date!", with a **Check now** button that checks GitHub right away instead of waiting for the timer.

**Clicking it deploys them**: `deploy-from-bar` runs `git pull --ff-only`, then `deploy`, which asks for the password in polkit's dialog, the same one NetworkManager and GNOME Disks use. The icon pulses while it runs, and a notification says how it went. The output goes to the journal: `journalctl --user -t deploy-from-bar`. A pull that can't fast-forward (local changes or unpushed commits) stops it, and the notification shows git's message. On the desktop the click deploys only the desktop; `deploy-laptops` is still how the laptops get it from there.

- `nixos-updates` (`modules/system/nix.nix`) counts them: every 10 minutes from a user timer (it fetches from GitHub first), and right after each `deploy`. **Check now**, or `systemctl --user start nixos-updates`, counts now.
- `deploy` writes the commit it deployed to `~/.local/state/nixos-updates/deployed`. The first count on a machine that doesn't have one yet takes the current checkout as deployed.
- Uncommitted changes aren't counted, only commits.
- The icon is a patch to the shell (`modules/home/caelestia.nix`, its QML in `modules/home/caelestia-nixos-updates/`), not a `statusIcons` entry in shell.json, so machines with an existing shell.json get it too.

The cloud server and the Raspberry Pi deploy differently, over SSH from `~/nixos` ([beeper-bridges.md](beeper-bridges.md#the-cloud-server-hyena-cloud), [raspberry-pi.md](raspberry-pi.md#deploying-changes)).

After the first deploy on a new machine, log out and back in once: group memberships (`docker`, `libvirtd`, `wheel`, ...) only take effect on the next login.

### Moving from the old flat layout

Deploys from before the `modules/` restructure left top-level module files in `/etc/nixos` (`configuration.nix`, `home.nix`, `gaming.nix`, ...). Nothing imports them anymore, so they're harmless, but they can be removed once:

```
cd /etc/nixos && sudo rm -f ai.nix amazfit.nix audio-routing.nix caelestia-system.nix configuration.nix dev.nix disko.nix firmware.nix gaming.nix hardware-configuration.nix home.nix media.nix oom.nix protonvpn.nix secrets.nix tor.nix vr.nix waydroid.nix windows-vm.nix PROTON-VPN-WIREGUARD.md
```

## Checking the other machines

`deploy` only builds the machine it runs on. Whether a change still works for the others (the laptops, the cloud server, the Raspberry Pi) is checked on GitHub at every push (`.github/workflows/check.yml`, the "Check" run on the commit): it evaluates every machine's whole system without building any of it, which catches a typo, a missing file or option, a package that no longer exists. A red cross on a commit names the machine and the error.

The same check for one machine, here, before pushing (about ten seconds):

```
nix eval --raw ~/nixos#nixosConfigurations.hyena-lt-ryzen-nvidia.config.system.build.toplevel.drvPath
```

It prints a `/nix/store/...drv` path when all is well, and the error otherwise. Files not yet added to git aren't seen: `git add` them first.

## Staying updated

**Flatpaks update themselves** via nix-flatpak's timers — no action needed:
- System-wide apps (Sober, Amazfish): daily, plus a catch-up on every boot (`modules/desktop/flatpak.nix`). Sober refuses to launch on a stale build, hence the frequency.
- Spotify (user-scope): weekly (`modules/home/apps/spotify.nix`). An update undoes spicetify's patch until the next `spicetify apply`, which runs on every scheme change — if Spotify looks unthemed right after an update, change the wallpaper once or run `spicetify apply`.

**Everything else** (nixpkgs, home-manager, caelestia-shell/cli, browsers, NixVirt, ...) is pinned in `flake.lock` and does *not* update on its own — a bad bump is worth reviewing, and deploying needs `sudo` anyway. `update-flake.sh` (installed to `~/.local/bin`) runs `nix flake update` in `~/nixos` and shows the `flake.lock` diff; run `deploy` afterwards once it looks fine.

**Manually pinned sources** move only when their rev/hash is edited by hand, after reading the new version — `nix flake update` leaves them alone, because the rev is in the `.nix` file itself rather than only in `flake.lock`:

- Millennium (`flake.nix` input URL) and the Steam Material theme (`modules/gaming/steam.nix`)
- CaelestiaZen (`modules/home/apps/zen.nix`)
- Spotube 6 (`modules/home/apps/spotube.nix`)
- the macro pad's configurator (`modules/desktop/macropad/package.nix`)
- `huami-token` (`modules/apps/amazfit.nix`)
- bbctl, the LinkedIn bridge and the Whisper models (`modules/apps/beeper-bridges/`)

**VSCodium extensions** update themselves inside VSCodium; the versions in nixpkgs are only what a new install starts with (`modules/home/apps/vscodium.nix`).

**Firmware**: `fwupdmgr refresh && fwupdmgr update`, by hand (`modules/system/hardware.nix`).

Old generations are garbage-collected daily, keeping a week's worth, and once a week identical files in the store are linked to one copy (`modules/system/nix.nix`).

**Disk checks** run by themselves too (`modules/system/disk-health.nix`): a btrfs scrub once a month, and smartd watching the drive all the time. Neither needs anything unless it reports a problem: `sudo btrfs scrub status /` shows the last scrub, `journalctl -u smartd` what the drive said.
