# Deploying and updating

## Deploying

The system is built straight from the git repo in `~/nixos`. The `deploy` command (`modules/system/nix.nix`) builds it, switches to it, and then lists the packages that were added, removed or changed version:

```
deploy              # build and switch to it now
deploy boot         # build, and use it from the next boot
deploy test         # switch now, but boot the old one next time
deploy dry-build    # only show what would be built
```

Run it as your own user. The build runs as you, with no password; only the switch needs root. `deploy` asks for the password itself, right away, before building: `sudo`'s prompt in a terminal, polkit's dialog without one (the bar's icon, below). Then the build runs unattended and the switch follows it; cancelling the prompt builds nothing. Both run the same root half, `deploy-system`, which makes the built system the boot default and switches to it, as `nixos-rebuild` does.

- **Only what git has is built**: committed files, plus uncommitted changes to files git already tracks. A new file is left out until it's `git add`ed; `deploy` lists the ones it leaves out. Building from git is what makes the same commit give the same system on every machine (`deploy-laptops` relies on it).
- The commit goes into the system: `nixos-version --configuration-revision` shows it, with `-dirty` after it when the build included uncommitted changes. The bar's count starts from it.
- It builds the `nixosConfigurations` entry named after the machine's hostname: its folder in `hosts/` ([machines.md](machines.md)).
- `/etc/nixos` isn't used anymore. Earlier deploys built from a copy there, and the installer still puts one there. It's harmless, and `sudo rm -rf /etc/nixos` clears it.

By hand, which is also how the first deploy goes on a machine that doesn't have the command yet:

```
nixos-rebuild switch --flake ~/nixos# --elevate sudo
```

`--elevate sudo` builds as you and only uses `sudo` for the switch. Run as root instead (`sudo nixos-rebuild ...`), git can refuse the repo, which belongs to your user.

### The laptops, from the desktop

`deploy-laptops` (desktop only, `modules/system/ssh.nix`) updates the laptops without walking over to them, and without their passwords:

```
deploy-laptops                      # every machine in hosts/ but the desktop
deploy-laptops hyena-lt-intel       # only the ones named
```

For each one it runs `git pull` in the laptop's `~/nixos`, builds the pulled commit's system on the desktop, copies it over, and switches the laptop to it as root, through the SSH key the desktop already logs in with ([machines.md](machines.md)). hyena-lt-intel, with its 3.5 GiB, never builds a big system itself. Push first: the laptops pull from GitHub.

- The laptops have no fixed address. Each one announces its name over mDNS, so it's asked for as `<name>.local` first; one that doesn't answer that way is looked for by asking every address on the home network with SSH open for its hostname. A laptop that's off, asleep or on another network is reported and skipped: away from the home Wi-Fi, its SSH port is closed (`modules/network/home-network.nix`).
- It only accepts a laptop that answers with the host key pinned in its `hosts/<name>/variables.nix` (`sshHostKey`), whatever its address or the name it claims. A laptop without one is skipped with the command that prints its key; a reinstalled laptop gets a new key, which `fresh-install.sh` pins by itself (commit, push, deploy the desktop).
- A `git pull` that can't fast-forward (local changes or commits on the laptop) skips that laptop.
- A laptop already running that commit's system is skipped. Both sides build from git, so the laptop's own `deploy` of a commit and `deploy-laptops`' give the same system.
- If the build on the desktop fails, the laptop is skipped; its own `deploy` can still build it.

### What's not deployed yet

Every machine counts the commits in its `~/nixos` that it hasn't deployed: the ones on GitHub and the ones made or pulled locally, since the commit the running system was built from. The bar shows the count as a badge on an icon, the last of the status icons (under the Bluetooth ones); with nothing to deploy, the icon stays, without the badge. Hovering it lists the newest commits, or says "Up to date!", with a **Check now** button that checks GitHub right away instead of waiting for the timer.

**Clicking it deploys them**: `deploy-from-bar` runs `git pull --ff-only`, then `deploy`, which asks for the password in polkit's dialog as soon as the pull is done, the same one NetworkManager and GNOME Disks use. The icon pulses while it runs, and a notification says how it went. The output goes to the journal: `journalctl --user -t deploy-from-bar`. A pull that can't fast-forward (local changes or unpushed commits) stops it, and the notification shows git's message. On the desktop the click deploys only the desktop; `deploy-laptops` is still how the laptops get it from there.

- `nixos-updates` (`modules/system/nix.nix`) counts them: every two hours from a user timer (it fetches from GitHub first), and right after each `deploy`. **Check now**, or `systemctl --user start nixos-updates`, counts now.
- It counts from the commit the running system was built from (`nixos-version --configuration-revision`), so booting an older generation or deploying another way counts right too. A system from before the revision was recorded counts from what the old `deploy` wrote down, else from the checkout.
- Uncommitted changes aren't counted, only commits. When the running system was built with some, the popout says "Running uncommitted changes".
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
