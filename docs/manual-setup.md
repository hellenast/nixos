# Manual setup

Things a plain `nixos-rebuild switch` can't do — either because they're interactive (logins, device pairing, 2FA) or because they involve real stateful data Nix deliberately doesn't touch.

Topic pages:
- [Secrets](secrets.md) — the age key, needed before the first rebuild that decrypts anything; and your own tokens, encrypted with a key only you hold
- [ProtonVPN](protonvpn.md) — getting and encrypting the WireGuard config
- [Caelestia theming](theming.md) — one-time steps for Spotube, Vesktop, VSCodium, Zen, Helium, ZapZap, Beeper, qBittorrent, Steam
- [Gaming](gaming.md) — GameMode, MangoHud, Minecraft (both editions), Roblox anti-AFK / CrossMacro, Tartarus Pro keys and lighting, trainers, VR headset, installing Niflheim
- [VMs and containers](virtualisation.md) — Windows VM / Dubbing AI, Waydroid
- [Macro pad](macropad.md) — writing the layout to the pad, the soundboard keybinds in Dubbing AI
- [Soundboard](soundpad.md) — the sound files, picking its virtual microphone in the apps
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

## Development (`apps/dev.nix`)

- **Languages.** The first activation installs mise's defaults (Node LTS, Python 3, Bun, pnpm) and rustup's stable toolchain, if the network is up; otherwise the next one does. In a project, `mise install` installs the versions it asks for (from its `mise.toml`, `.nvmrc`, `.node-version`, `.python-version`, the `packageManager` in its `package.json`, ...), and `mise use <tool>@<version>` pins one there. `mise use -g` changes the defaults for this user. Rust follows `rust-toolchain.toml` by itself.
- **Tokens.** Keep them in your own encrypted secrets, not in dotfiles: `secrets init`, then `secrets edit` ([secrets.md](secrets.md#your-own-secrets-homesecretsnix)). Private npm registries go in its `npmrc` entry (never a repo's `.npmrc`).
- **GitHub.** Put a token in `secrets edit` as `GH_TOKEN`. git's HTTPS clones and pushes to GitHub already go through gh with it (`dev.nix` sets the credential helper). Skip `gh auth login`: without a keyring, it would write the token to `~/.config/gh/hosts.yml` in plain text. Skip `gh auth setup-git` too: it writes gh's store path into `~/.gitconfig`, which breaks after an update.
- **Prisma.** Prisma (up to 6) has no NixOS build of its engines, so `prisma generate`, often a project's postinstall, fails until they're fetched: run `prisma-engines` in the project before its first `npm install`, and again after a Prisma upgrade. It fetches the Debian builds for the version the project pins, which run under nix-ld; `PRISMA_QUERY_ENGINE_LIBRARY` and `PRISMA_SCHEMA_ENGINE_BINARY` already point at them. mongodb-memory-server needs nothing: `MONGOMS_DISTRO` is set.
- **Docker registry logins in pass.** Create a GPG key (`gpg --full-generate-key`), run `pass init <key id>`, and put `{"credsStore": "pass"}` in `~/.docker/config.json`. After that, `docker login` stores its token encrypted in pass, and gpg-agent asks for the key's passphrase when it's needed.
- **Docker and Rancher.** Neither starts at boot, to avoid idle resource use. Any `docker` command starts the daemon on demand; Rancher needs `systemctl start docker-rancher`. Published container ports listen on `127.0.0.1` only (Docker's ports skip the firewall, so this is what keeps them off other networks); `-p 0.0.0.0:3000:3000` shows one to other devices on purpose. The first visit to the Rancher GUI (`https://localhost:8443`) walks through its own admin account setup.
- **Cloud sign-ins.** `az login`, then `az aks get-credentials ...` and `kubelogin convert-kubeconfig -l azurecli` for an AKS cluster; Tilt picks up the kubeconfig's current context. SonarCloud/SonarQube need a personal token for `sonar-scanner`: `SONAR_TOKEN` in `secrets edit`.
- **Playwright.** Install its browsers with `npx playwright install chromium firefox` (`--with-deps` runs apt, which NixOS doesn't have). WebKit needs more than nix-ld provides; run those tests in Microsoft's image, matching the project's Playwright version: `docker run --rm -it --ipc=host -v "$PWD":/work -w /work mcr.microsoft.com/playwright:v<version>-noble npx playwright test --project=webkit`.

## Claude Code (`apps/ai.nix`)

- Log in once with `claude` → `/login`, with a claude.ai account (remote control needs a subscription login, not an API key). After that, `claude rc` in any project directory starts a session that can be picked up from the Claude app or claude.ai/code.
- Its VSCodium extension comes with `home/apps/vscodium.nix` and uses the same login.
- A machine with environments has one more login per environment, from inside its folders ([environments.md](environments.md#setting-one-up)).

## Shared Claude memory (`apps/ai-memory.nix`)

- Nothing to set up: the token is a sops secret, and every activation wires Claude Code up. Restart any Claude Code session that was open during the deploy, so it loads the hooks and the MCP server.
- `ai-memory status` on a laptop should show the server answering. If it can't reach `hyena.local`, check that the desktop is on and on the home network ([ai-memory.md](ai-memory.md)).

## Tailscale (`network/tailscale.nix`)

- Log in once: `sudo tailscale up`, then open the link it prints.
- tailscaled leaves the firewall to NixOS (`--netfilter-mode=off`, set at every boot), so only the Ragnarok ports are reachable over Tailscale. A later `tailscale up` that complains about non-default flags needs `--netfilter-mode=off` added.
- `sudo tailscale set --operator=$USER` lets `tailscale` commands run without `sudo` from then on.
- While it's connected, the machine's DNS goes through Tailscale's resolver (`/etc/resolv.conf` points at `100.100.100.100`). `sudo tailscale set --accept-dns=false` turns that off.

## Project environments (`home/terminal.nix`)

- direnv loads a project's own tools when the shell enters its folder. A project needs an `.envrc` (one line, `use nix` next to a `shell.nix`, or `use flake`), and `direnv allow` run once in that folder, and again whenever the `.envrc` changes.

## System monitor (`desktop/system-monitor.nix`)

- Mission Center's first start shows "Enabling Additional Values", offering to set up CPU power draw, per-process network usage and fan speeds. **Close** it: the module already sets up the first two, fan speeds show for every sensor the kernel loaded on its own, and the **Run Additional Setup** button can't work on NixOS (it fails with "Error executing /tmp/missioncenter-magpie-setup: No such file or directory").

## Bottles (`home/default.nix`)

- Each Windows app (Rave, etc.) needs its own bottle, created in the Bottles GUI, with the app's `.exe` run inside it to install.
- Bottle data (prefixes, installed apps) lives in `~/.local/share/bottles` — covered by backing up `/home`.
