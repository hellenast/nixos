# Manual setup

Things a plain `nixos-rebuild switch` can't do — either because they're interactive (logins, device pairing, 2FA) or because they involve real stateful data Nix deliberately doesn't touch.

Topic pages:
- [Secrets](secrets.md) — the age key, needed before the first rebuild that decrypts anything
- [ProtonVPN](protonvpn.md) — getting and encrypting the WireGuard config
- [Caelestia theming](theming.md) — one-time steps for Spotify, Spotube, Vesktop, VSCodium, Zen, Helium, ZapZap, Beeper, qBittorrent, Steam
- [Gaming](gaming.md) — GameMode, Minecraft (both editions), Roblox anti-AFK / CrossMacro, Tartarus Pro keys and lighting, trainers, VR headset
- [VMs and containers](virtualisation.md) — Windows VM / Dubbing AI, Waydroid
- [Macro pad](macropad.md) — writing the layout to the pad, the soundboard keybinds in Dubbing AI
- [Self-hosted Beeper bridges](beeper-bridges.md) — bridge and transcriber logins, the Oracle VM
- [Backups](backups.md) — signing in to Proton Drive, keeping a copy of the backup's password

## Every fresh install / new machine

- Generate the machine's `hosts/<name>/hardware-configuration.nix` for the actual hardware (`nixos-generate-config`; `fresh-install.sh` does).
- Check the machine's `hosts/<name>/variables.nix` — laptop or not, GPUs, keyboard, monitor names ([machines.md](machines.md)) — and `variables.nix` for what they all share.
- Put the age private key in place *before* the first rebuild that uses `system/secrets.nix` ([secrets.md](secrets.md)). `fresh-install.sh` does, if the key is on the install stick.
- Log out and back in once after the first deploy — group memberships (`docker`, `libvirtd`, `crossmacro`, `openrazer`, `wheel`, `video`, `audio`) only apply at login.

## Amazfit watch (`apps/amazfit.nix`)

1. Pair and sync the watch at least once in the official Zepp phone app — `huami-token` can't find a device that has never synced.
2. Run `amazfit-get-key.sh` and enter the Zepp account email/password when asked (the password goes straight to `huami-token` and isn't stored).
3. Paste the printed auth key into Amazfish: Settings > Device > Auth Key.
4. Repeat 2–3 whenever the watch is unpaired and re-paired.

## Docker / Rancher (`apps/dev.nix`)

- Neither starts at boot, to avoid idle resource use. Any `docker` command starts the daemon on demand; Rancher needs `systemctl start docker-rancher`.
- The first visit to the Rancher GUI (`https://localhost:8443`) walks through its own admin account setup.

## Claude Code (`apps/ai.nix`)

- Log in once with `claude` → `/login`, with a claude.ai account (remote control needs a subscription login, not an API key). After that, `claude rc` in any project directory starts a session that can be picked up from the Claude app or claude.ai/code.
- Its VSCodium extension comes with `home/apps/vscodium.nix` and uses the same login.

## Project environments (`home/terminal.nix`)

- direnv loads a project's own tools when the shell enters its folder. A project needs an `.envrc` (one line, `use nix` next to a `shell.nix`, or `use flake`), and `direnv allow` run once in that folder, and again whenever the `.envrc` changes.

## System monitor (`desktop/system-monitor.nix`)

- Mission Center's first start shows "Enabling Additional Values", offering to set up CPU power draw, per-process network usage and fan speeds. **Close** it: the module already sets up the first two, fan speeds show for every sensor the kernel loaded on its own, and the **Run Additional Setup** button can't work on NixOS (it fails with "Error executing /tmp/missioncenter-magpie-setup: No such file or directory").

## Bottles (`home/default.nix`)

- Each Windows app (Rave, etc.) needs its own bottle, created in the Bottles GUI, with the app's `.exe` run inside it to install.
- Bottle data (prefixes, installed apps) lives in `~/.local/share/bottles` — covered by backing up `/home`.
