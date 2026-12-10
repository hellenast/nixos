# Modules

What each file does. Paths are relative to `modules/`. System modules are listed in `default.nix`; home-manager modules in `home/default.nix`. `fresh-install.sh` shows these descriptions in its module picker, so keep each entry's ``- **`file.nix`** — description`` shape.

**Where things go.** A feature that's purely user-level lives under `home/`. A feature that needs system-level config keeps both halves in one NixOS module under the matching folder, using a `home-manager.users.<name>` block for the user half (`desktop/thunar.nix`, `gaming/steam.nix`, `apps/amazfit.nix`), so dropping that one file removes the whole feature. Modules that need another flake's NixOS/home-manager module import it themselves.

## Top level

- **`../flake.nix`** — Inputs: nixpkgs-unstable, home-manager, nix-flatpak, caelestia-shell/cli (with Quickshell from its GitHub mirror, so its author's git server being down doesn't stop every evaluation), the caelestia dots repo (a plain source, not a flake; pieces of it are used directly, some patched), Zen, Helium, NixVirt, sops-nix, disko, bedrock-on-linux and Millennium. Builds one configuration per machine in `hosts/`: merges `variables.nix` with the machine's own, passes the result to every module as `specialArgs`, and leaves out the machine's `disabledModules`.
- **`../variables.nix`** — What every machine shares: username/description, timezone/locale, cursor theme.
- **`../hosts/<name>/variables.nix`** — Each machine's own: laptop or not, CPU, GPUs (+ NVIDIA PRIME bus IDs), install disk, keyboard, monitors, modules left out. See [machines.md](machines.md).
- **`../hosts/<name>/hardware-configuration.nix`** — Each machine's `nixos-generate-config` output: initrd kernel modules and CPU microcode. **Not portable.** No disk layout — that's `system/disko.nix`. The laptops' are placeholders until `fresh-install.sh` installs them.
- **`default.nix`** — The list of system modules, with dependencies between them noted. Every machine gets all of them, minus its `disabledModules`.

## `system/`

- **`disko.nix`** — Declarative disk layout: plaintext EFI partition, then one LUKS2 partition with a btrfs volume (root/home/nix/log subvolumes, compressed with zstd, + a swapfile subvolume). Applied once during install ([installing.md](installing.md)); on normal rebuilds it supplies `fileSystems`/`swapDevices`/LUKS config. The disk is the machine's `disk` (by id); only formatting uses it.
- **`boot.nix`** — systemd-boot, the systemd-based initrd (NixOS's only kind now; it's what lets Plymouth draw the LUKS prompt), and a Plymouth splash/unlock screen in caelestia's "hard" dark colours.
- **`gpu.nix`** — From the machine's `gpus`: graphics (+32-bit), amdgpu/i915 in the initrd so the splash runs at native resolution, Intel's VA-API driver, and the NVIDIA driver — open kernel modules, and on a hybrid laptop PRIME render offload (`nvidia-offload`) with the NVIDIA GPU powered off when unused. With NVIDIA alone (`hyena-lt-ryzen-nvidia`), the session variables Hyprland needs to run on it, and on a laptop Dynamic Boost.
- **`hardware.nix`** — Bluetooth + blueman, a udev rule keeping drivers off the desktop's unusable onboard MediaTek Bluetooth, fwupd.
- **`base.nix`** — Hostname, NetworkManager, timezone/locale/console keymap (also loaded in the initrd for non-US keymaps, for the LUKS passphrase), the user account (fish as shell), basic CLI tools (git, wget, curl, lsusb, jq, file), `system.stateVersion`.
- **`nix.nix`** — Flakes, unfree packages, daily garbage collection (keeps a week), a weekly pass that links identical files in the store to one copy, nix-ld for prebuilt binaries, emulation for building 64-bit ARM software (the Raspberry Pi's system, [raspberry-pi.md](raspberry-pi.md)), and the `deploy` command ([deploying.md](deploying.md)).
- **`memory.nix`** — zram as compressed in-RAM swap ahead of the disk swapfile, the kernel's swap settings tuned for it, and earlyoom to kill runaway processes before the desktop freezes.
- **`power.nix`** — From the machine's `isLaptop`. Desktop: sleep, suspend and hibernate disabled outright; lid switch ignored. Laptop: suspend on lid close (unless docked), no hibernation, UPower, power-profiles-daemon, and thermald on Intel. ASUS laptops (`vendor = "asus"`): asusd (fan profiles, keyboard backlight, ROG Control Center) and an 80% battery charge limit.
- **`disk-health.nix`** — A monthly btrfs scrub (reads the whole disk against its checksums, repairs what it can and logs the rest) and smartd, which watches the drive's own error counters and temperature and shows a desktop notification when one turns bad.
- **`ssh.nix`** — The desktop as the master machine: an SSH server, keys only, that lets the desktop's key (the machine's `sshAuthorizedKeys`) in as the user and as root, on every machine but the desktop, which has none. Root is for deploying to a laptop from the desktop with `nixos-rebuild --target-host`, and for copying it a system built on the desktop. The desktop gets `deploy-laptops` instead of a server: `git pull` and `deploy` on every laptop, with their systems built on the desktop first ([deploying.md](deploying.md#the-laptops-from-the-desktop)). See [machines.md](machines.md).
- **`secrets.nix`** — sops-nix: decrypts `secrets/secrets.yaml` into root-only files under `/run/secrets/` at activation. Currently holds the ProtonVPN WireGuard config. Also installs `sops` and `age`, for editing the secrets. See [secrets.md](secrets.md).
- **`backup.nix`** — Nightly backups to Proton Drive: restic snapshots (encrypted, a week of dailies, a month of weeklies, half a year of monthlies) of the home folder without games, downloads and caches, plus the age key and the Beeper bridges' data, uploaded with Proton's own client. The repository is checked for damage once a month. Adds the `backup` command (run one now, list snapshots, `backup restore <path>` to get a file or folder back, `backup check`) and `proton-drive`, Proton's client. Needs a one-time sign-in. See [backups.md](backups.md).

## `desktop/`

- **`session.nix`** — Hyprland, greetd logging straight into it (no greeter — LUKS already gates boot), xdg-desktop-portals, polkit (its GUI agent starts from `home/hyprland.nix`).
- **`audio.nix`** — PipeWire with ALSA (+32-bit) and PulseAudio compatibility.
- **`caelestia.nix`** — System-side support for caelestia-shell: its fonts, dconf (for GTK theme writes), and a passwordless sudo rule for the `papirus-folders` call caelestia makes on every scheme change.
- **`thunar.nix`** — Thunar with the archive plugin, gvfs (trash, network locations), engrampa + zip/unzip/p7zip, the dots' Thunar config with kitty as "Open Terminal Here", and Thunar as what folders open in.
- **`disks.nix`** — GNOME Disks (format, partition, encrypt, SMART, benchmark, disk images) and the udisks2 daemon behind it; themed by caelestia's GTK theming.
- **`system-monitor.nix`** — Mission Center, a graphical system monitor: CPU, memory, disk, network and GPU graphs, and the running apps and processes; themed by caelestia's GTK theming. Also what its own setup script can't do on NixOS: a `nethogs` allowed to capture packets (per-process network usage) and read access to the CPU's energy counter (CPU power draw).
- **`flatpak.nix`** — System-wide Flatpak (nix-flatpak) with Flathub, daily auto-updates plus an update on every boot. Apps are declared by the modules that use them.
- **`macropad.nix`** — The 12-key, 2-knob macro pad (USB `514c:8850`): what each key and knob does on each of its three profiles (Dubbing AI soundboard, app launcher, desktop controls) as Hyprland binds that only apply to the pad, the key layout written to the pad itself, the helper that presses Dubbing AI's keybinds inside the VM and lets a sound be heard on the host while it plays, an open-source configurator app ("Macro Pad") with the `macropad` command, and the udev rule that lets them open the pad. See [macropad.md](macropad.md).

## `apps/`

- **`dev.nix`** — Version managers instead of fixed language versions: mise (Node, Python, Go, Bun, pnpm, Java, .NET, ... per project, from its mise.toml or `.nvmrc`/`.node-version`/`.python-version`; Node LTS, Python 3, Bun and pnpm by default) with its shims on the session's PATH (and `mise activate` in interactive fish, for a project's `[env]` variables), and rustup for Rust; gcc/make/openssl for native builds; Prisma's engines (`prisma-engines`) and mongodb-memory-server's MongoDB pointed at builds that run under nix-ld. Docker (socket-activated, not started at boot) with registry logins kept in pass (gpg-agent), a Rancher server container (started by hand), kubectl/helm/rancher CLI, kubelogin, Tilt, Azure CLI, envsubst, docker-compose/buildx, gh, sonar-scanner, Cypress, Beekeeper Studio, MongoDB Compass/mongosh/mongodb-tools, Insomnia, git's GitHub credentials through gh, a global gitignore, and the libraries the browsers Playwright and Puppeteer download need under nix-ld. Databases run per project through docker-compose, or remotely.
- **`ai.nix`** — Claude Code, mainly for `claude rc` (remote control from phone/browser).
- **`amazfit.nix`** — Amazfish (Flatpak) for an Amazfit GTR2e watch, a packaged `huami-token`, and `amazfit-get-key.sh` to fetch the watch's pairing key.
- **`beeper-bridges.nix`** — Beeper's bridges (WhatsApp, 2× Discord, LinkedIn, Signal) self-hosted, so their accounts don't count against Beeper's account limit, with every Discord server and channel bridged without being asked for (a patch to the bridge), and voice message transcription with a local Whisper (GPU when there is one) that shows in the Beeper apps. One machine at a time: the laptops leave it out. See [beeper-bridges.md](beeper-bridges.md).

## `gaming/`

- **`steam.nix`** — Steam with Millennium injected (client modding), Remote Play/dedicated-server firewall rules, a gamescope session, gamescope, GameMode — and the caelestia-themed Material skin for the Steam client (the home-manager half).
- **`minecraft.nix`** — Prism Launcher (Java Edition) and bedrock-on-linux (Bedrock Edition: the Windows GDK build under Proton).
- **`roblox.nix`** — Sober (Roblox) from Flathub, with its audio on PipeWire directly and the frame rate cap raised from 60 to 165 FPS.
- **`crossmacro.nix`** — CrossMacro, a GUI macro recorder/player and autoclicker that works on Wayland (its input daemon, uinput, polkit rules, `crossmacro` group), plus a Roblox anti-AFK toggle on Super+Alt+A that presses Space every 2 minutes while Roblox is focused.
- **`input-remapper.nix`** — Input Remapper, a GUI for changing what each key or button of a specific device does (made for the Razer Tartarus Pro keypad): its root daemon, presets loaded at login and when the device is plugged back in, the presets kept in `gaming/input-remapper-presets/` (the Tartarus layout, and FLATS's) copied into place when missing, and a user service that switches the keypad's preset by the Roblox game being played.
- **`openrazer.nix`** — OpenRazer (kernel drivers + per-user daemon, `openrazer` group) and Polychromatic, its GUI, for Razer device lighting (the Tartarus Pro's), with the daemon started at login so saved lighting comes back.
- **`trainers.nix`** — A `trainer` command for running Windows game trainers (Cheat Happens, FLiNG, Cheat Engine...) inside a Steam game's own Proton session: `trainer %command%` as a game's Launch Options starts the `.exe` in its `~/Games/Trainers/<game>/` folder along with it, and `trainer run <exe>` starts one by hand.
- **`vr.nix`** — ALVR server + firewall ports, streaming SteamVR to a standalone headset.
- **`vrchat-avatars.nix`** — The tools for making VRChat avatars: Unity Hub, ALCOM and `vrc-get` (VRChat SDK projects; the official Creator Companion is Windows-only), and Blender.
- **`niflheim.nix`** — The libraries Niflheim's native Linux client loads at runtime (X11/Wayland, GL/Vulkan, sound, fonts, ICU), added to nix-ld. The client itself is installed and updated by Niflheim's own script, in `~/Niflheim`.

## `virtualisation/`

- **`windows-vm.nix`** — A libvirt/KVM Windows 10 VM ("dubbingai-win10") declared with NixVirt, for the Windows-only Dubbing AI voice changer: USB mic passthrough by id (with udev rules so the host never grabs the mic), SPICE for display/audio, an activation script that creates the disk image if missing, in a folder without btrfs copy-on-write.
- **`audio-routing.nix`** — A PipeWire virtual mic (null sink + remapped monitor source, set as the default input) that the VM's processed voice is routed into, so any host app can use it. Plus pavucontrol and qpwgraph.
- **`waydroid.nix`** — A real Android container for Android apps without a Linux build. Uses the nftables package variant, since this kernel has no `ip_tables`.

## `network/`

- **`protonvpn.nix`** — Per-app ProtonVPN: a network namespace whose only connection is its WireGuard tunnel (no tunnel, no network), a `protonvpn-run` wrapper, and a "<Name> (VPN)" launcher for each app in its `apps` list. See [protonvpn.md](protonvpn.md).
- **`tor.nix`** — The Tor daemon (SOCKS on `127.0.0.1:9050`) and a "Vesktop (Tor)" launcher using Chromium's `--proxy-server`.
- **`tailscale.nix`** — Tailscale, with the Ragnarok test server's game ports (6900, 6121, 5121) open on the tailnet only, so friends who accept a share of the machine can play. Log in once with `sudo tailscale up`. The test server itself is in its own repo, [Private Ragnarok](https://github.com/hellenast/niflheim-ragnarok).

## `home/` (home-manager)

- **`default.nix`** — Entry point: identity, XDG user dirs, default apps switched on (each app's module declares its own), cursor theme, Bitwarden, Bottles, RustDesk, Deskflow, tesseract, Microsoft core fonts and CJK fonts, the `' + c → ç` compose override, and `update-flake.sh` (updates the flake's inputs and shows what moved).
- **`caelestia.nix`** — caelestia-shell + CLI: a patched shell package (working "Keep awake" toggle), CLI theme settings, shell.json seeded once (so its settings GUI can save; brightness and the battery icon on for laptops), a writable Papirus copy for folder recolouring, rendering user templates on every activation, and the `caelestia.postHooks` option other modules use to run commands on scheme changes.
- **`hyprland.nix`** — The dots' Hyprland config (with `rules.lua` patched to keep Vesktop out of the communication scratchpad, and `execs.lua` to start the polkit agent from the Nix store), `hypr-user.lua` overrides (keyboard and monitors from the machine's variables, cursor, env vars, kitty, screenshot binds), the dots' sleep bind switched to plain suspend on laptops, and the screenshot scripts.
- **`secrets.nix`** — The user's own secrets (tokens for registries, code hosting, CI, cloud CLIs), sops-encrypted for an age key only this user holds, both kept in `~/.config/sops` rather than in this repo. Decrypted at login into a tmpfs: `env` (KEY=value lines exported in every fish shell) and `npmrc` (linked as `~/.npmrc`), and the same two for each environment, read only by it. The `secrets` command makes the key and file (`secrets init`), edits them (`secrets edit`) and prints the key for safekeeping (`secrets key`). Does nothing until `secrets init`. See [secrets.md](secrets.md#your-own-secrets-homesecretsnix).
- **`environments.nix`** — Environments (`environments` in a machine's variables): a job's folders, inside which its own tokens, npm registries, Claude account, Azure sign-in and Kubernetes clusters are in use, and outside which none of them are. fish enters and leaves one as the folder changes, and `claude` picks its account by folder. `environments-lib.nix`, next to it, is what it shares with `secrets.nix` and `apps/vscodium.nix`. See [environments.md](environments.md).
- **`terminal.nix`** — kitty, fish with the dots' config and the tools it uses (starship, eza as `ls`, zoxide as `cd`, lazygit), fastfetch with a custom logo, btop, and direnv with nix-direnv (a project's own tools, loaded when the shell enters its folder).
- **`apps/zen.nix`** — Zen browser, default browser, live-themed through the CaelestiaZen Sine mod, plus the dots' `userChrome.css`, and the extensions every install starts with (uBlock Origin, Bitwarden, Proton VPN, Dark Reader, Violentmonkey, the YouTube ones, ...), installed and updated from addons.mozilla.org, and the spaces every install starts with (Personal, Hyena, Work), each with its own container and essentials; `apps/zen-spaces.py` writes those into the profile, taking over spaces made by hand.
- **`apps/helium.nix`** — Helium browser, themed with a Chrome theme generated from the scheme.
- **`apps/vscodium.nix`** — VSCodium with the dots' settings and theme extension, its theme synced before each launch and on scheme changes, the extensions a new install starts with (Nix IDE, Claude Code, Vue, Biome, SonarLint, GitLens, Containers, Makefile Tools, Draw.io, Excel Viewer), VSCodium as what text, source and config files open in, and a second instance per environment, which that environment's folders open in ([environments.md](environments.md)).
- **`apps/vesktop.nix`** — Vesktop (Discord), caelestia theme, kept out of the scratchpad toggle and un-maximized on every activation.
- **`apps/spotify.nix`** — Spotify as a user-scope Flatpak, spicetify with the caelestia theme, re-applied on scheme changes, and the music scratchpad toggle.
- **`apps/spotube.nix`** — Spotube 6 (open-source music client, packaged here until nixpkgs has it), run from a copy of its binary with the scheme's colours patched in, light/dark following the scheme live.
- **`apps/zapzap.nix`** — ZapZap (WhatsApp): WhatsApp Web CSS and a patched Qt palette, both from the scheme.
- **`apps/beeper.nix`** — Beeper (one inbox for WhatsApp, Telegram, Signal, Discord, ...), themed through its own custom CSS file, rendered from the scheme.
- **`apps/media.nix`** — VLC (default for video/audio), Loupe (default for images), Krita, Drawing, Webcamoid, OBS Studio.
- **`apps/qbittorrent.nix`** — qBittorrent, coloured from the scheme through its own copy of qtengine + the Darkly style. Magnet links and `.torrent` files open in the "qBittorrent (VPN)" launcher where `network/protonvpn.nix` is installed, in plain qBittorrent elsewhere.
- **`apps/calculator.nix`** — GNOME Calculator, themed by caelestia's GTK theming as a libadwaita app, with the TLS module its currency rates need.

The manual steps each of these needs are in [manual-setup.md](manual-setup.md) and the pages it links.
