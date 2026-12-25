# Machines

The repo describes several machines, one folder each in `hosts/`. A folder's name is that machine's hostname, and `flake.nix` builds one `nixosConfigurations` entry per folder, so `nixos-rebuild switch --flake .#` (no name after `#`) picks the right one on each machine.

| Machine | What it is |
|---|---|
| `hyena` | The desktop: AMD CPU, AMD graphics (a Radeon RX 9060 XT, plus the CPU's own), two monitors, US keyboard with dead keys. |
| `hyena-lt-intel` | The home laptop: Intel CPU and its integrated graphics, ABNT2 keyboard. |
| `hyena-lt-ryzen-nvidia` | The work laptop, an ASUS TUF Gaming A15: AMD Ryzen CPU without integrated graphics, so an NVIDIA RTX 2050 runs everything, ABNT2 keyboard. |

## Where the settings are

- **`user.json`** — who uses the machines: `username`, `userDescription` (the name shown for it), `timeZone`, `defaultLocale` and `sshAuthorizedKeys`. JSON, so that a tool can write it; `variables.nix` reads it. These are mine, and the default for every machine.
- **`hosts/<name>/user.json`** — optional: the same settings for that one machine, each replacing the default's. This is where someone else's machine says who they are: a file that exists only in their copy, so pulling my changes never conflicts with it. Only those five settings are read from it.
- **`variables.nix`** — what else every machine shares: cursor theme, first wallpaper.
- **`hosts/<name>/variables.nix`** — what makes each machine different (below). It's merged over `variables.nix` and both `user.json`s, so it can also override anything there.
- **`hosts/<name>/hardware-configuration.nix`** — `nixos-generate-config` output for that machine (kernel modules, CPU microcode). The laptops start with placeholders; `fresh-install.sh` replaces them with the real thing when it installs them.

Both variables files reach every module as plain arguments (`specialArgs`), like `isLaptop` or `gpus` in a module's `{ ... }:` header. Every machine has to set every variable in the table below; a missing one fails the build with "called without required argument".

## Changing who uses a machine

`fresh-install.sh` asks who the machine is for when installing it ([installing.md](installing.md#in-a-terminal-fresh-install)). Afterwards, `succubi-settings` (`modules/system/settings.nix`) changes the name, time zone, language and SSH keys without opening a file:

```sh
succubi-settings                              # a menu
succubi-settings show                         # what's saved, and what isn't deployed yet
succubi-settings name "Maria Silva"
succubi-settings timezone Europe/Lisbon       # `succubi-settings timezones` lists them
succubi-settings locale pt_BR                 # `succubi-settings locales` lists them; only en_US is supported so far
succubi-settings ssh-key add 'ssh-ed25519 AAAA... me@laptop'
succubi-settings ssh-key remove 1             # the first key `show` lists
```

The shell's settings window has the same on its **This computer** page (under System): a field each for the name, the time zone and the language, the SSH keys with one to add, and a Deploy button that says what's saved and not on the machine yet. A field saves when it's left, and a value that's refused says why under it. The language's field only shows it: only English (United States) is supported at the moment, so neither the page nor the installer changes it (the command still does, for whoever wants to try another). The page is a patch to the shell (`modules/home/caelestia.nix`, its QML in `modules/home/caelestia-settings/`) that runs `succubi-settings`, so the rules below are the same in both.

- Each value is checked first: a time zone or language that doesn't exist is refused, with the ones close to what was typed.
- It saves into `~/succubi-os/hosts/<this machine>/user.json`, so only this machine changes, and nothing is committed: on someone else's machine the file stays out of what they pull from me. `--all` (`succubi-settings --all timezone ...`) saves into the shared `user.json` instead, for every machine without a value of its own.
- Nothing changes on the machine until the next `deploy`; `show` says what's waiting for one, and so does the page, whose Deploy button rebuilds even with no commit waiting (`deploy-from-bar --rebuild`). A new language reaches the desktop at the next login.
- The username isn't offered: the home folder and everything in it are named after it, so it's chosen once, when installing.
- A setting the machine's `variables.nix` sets itself (the desktop's empty `sshAuthorizedKeys`) is changed there.
- To go back to the shared values, delete the machine's `user.json`.

## The machine's variables

| Variable | What it does |
|---|---|
| `isLaptop` | `true`: suspend on lid close, battery and power-profile support, and brightness and the battery icon in the shell (see [Laptops](#laptops)). `false`: the machine never sleeps on its own. |
| `vendor` | The machine's maker, for its own platform controls: `"asus"` turns on asusd and a battery charge limit (see [Laptops](#laptops)); `""` for none. Only laptops have one (a desktop built on an ASUS motherboard stays `""`). `fresh-install.sh` reads the maker from the firmware and offers to correct it, so a machine set up from a copy of another doesn't keep that one's. |
| `cpu` | `"amd"` or `"intel"`. Turns on Intel's thermal daemon on Intel laptops. (Microcode and KVM come from `hardware-configuration.nix`.) |
| `gpus` | Every GPU vendor in the machine: `"amd"`, `"intel"` and/or `"nvidia"`. Drives `modules/system/gpu.nix`: the driver loaded in the initrd for a native-resolution boot screen, Intel's video decoding, the NVIDIA driver, and PRIME when NVIDIA sits next to integrated graphics. |
| `gpuBusIds` | For NVIDIA PRIME only: the PCI address of each GPU, e.g. `{ amd = "PCI:6:0:0"; nvidia = "PCI:1:0:0"; }` (decimal; `lspci -D` shows them in hex). `fresh-install.sh` detects them. `{ }` elsewhere. |
| `disk` | The disk `fresh-install.sh` installs on, as a `/dev/disk/by-id/...` path; it sets this to the disk picked during the install. Only formatting uses it (the filesystems are found by partition label afterwards), so it can't break a running system. |
| `consoleKeyMap` | TTY keymap (`localectl list-keymaps`). A non-US one (the laptops' `br-abnt2`) is also loaded in the initrd, so the LUKS passphrase is typed the way the keys say (`modules/system/base.nix`). |
| `keyboardLayout`, `keyboardVariant`, `keyboardModel` | Hyprland's XKB layout, variant and model: `us`/`intl`/`""` on the desktop, `br`/`""`/`abnt2` on the laptops. `""` means none. |
| `monitors` | Hyprland outputs (`hyprctl monitors`) in order: `output`, `mode`, `position`, and optionally `scale` (default 1, or `"auto"`) and `transform` (0 = normal, 1 = 90°, 2 = 180°, 3 = 270°). Outputs not listed, like a laptop's external monitor, are laid out automatically at their preferred mode. The laptops list only the built-in screen, `eDP-1`, at `"preferred"` mode and `"auto"` scale. |
| `sshAuthorizedKeys` | Optional; the default, in the shared `user.json`, is the desktop's public key. Who may log in to the machine over SSH, as the user and as root (`modules/system/ssh.nix`), keys only. The desktop is the master: every other machine lets it in, and its own list is `[ ]`, so it runs no SSH server. The cloud server and the Raspberry Pi list the same key in their own `variables.nix`. `fresh-install.sh` asks whether to keep the keys ([installing.md](installing.md#in-a-terminal-fresh-install)); a no sets the machine's own list to `[ ]`. |
| `sshHostKey` | The machine's SSH host key (`/etc/ssh/ssh_host_ed25519_key.pub`), or `null`. The desktop's `deploy-laptops` and plain `ssh` from the desktop only accept a machine answering with this key (`modules/system/ssh.nix`). `fresh-install.sh` makes the key during the install and sets it; after a reinstall without it, update it by hand. `null` on the desktop, which runs no SSH server; a laptop left at `null` is skipped by `deploy-laptops`. |
| `lowMemory` | Optional; `false` unless the machine sets it (the default is in the shared `variables.nix`). `true` on a machine with little RAM (`hyena-lt-intel`, 3.5 GiB): zram as large as RAM instead of half of it, and earlyoom stepping in once about 1 GiB has gone past zram on to the disk swapfile, rather than when nearly all swap is used, and no systemd-oomd, which watches nothing here (`modules/system/memory.nix`), fwupd's daemon exiting after a minute idle and its firmware list refreshed daily instead of hourly (`modules/system/hardware.nix`), `/tmp` left on the disk instead of in RAM (`modules/system/base.nix`), and Hyprland set up like the shell's game mode, permanently: no animations, blur, shadows, gaps or rounded corners, and tearing allowed for games (`modules/home/hyprland.nix`), the shell's own game mode always on, with no toggle for it in the utilities panel, and its GIFs (power menu, media player) hidden (`modules/home/caelestia.nix`), kitty's background opaque like every window there (`modules/home/terminal.nix`), and GTK's animations setting off, so Zen and other apps that follow it cut their animations too (`modules/home/caelestia.nix`). |
| `environments` | Optional; none unless the machine sets it (the default is in the shared `variables.nix`). Jobs kept apart from everything else: per name, the `folders` inside which that job's own tokens, npm registries, Claude account and cloud sign-ins are in use. The work laptop has `company-a`. See [environments.md](environments.md). |
| `disabledModules` | Files in `modules/` this machine leaves out, e.g. `"gaming/vr.nix"` or `"home/apps/spotube.nix"` (the `home/` ones are home-manager modules). Every other module in `modules/default.nix` and `modules/home/default.nix` is installed. `fresh-install.sh`'s module picker writes this list. |

The laptops leave out the Windows VM and its virtual mic (`virtualisation/windows-vm.nix`, `virtualisation/audio-routing.nix`): both are built around the desktop's USB mic, and the VM starts at boot. They also leave out CrossMacro (`gaming/crossmacro.nix`): its daemon runs all the time for macros that stay with the desktop, so the laptops have no Roblox anti-AFK toggle either. `hyena-lt-intel` leaves out Input Remapper and OpenRazer (`gaming/input-remapper.nix`, `gaming/openrazer.nix`) too, since the Razer keypad and mouse never go there; `hyena-lt-ryzen-nvidia` keeps them, since they are sometimes plugged in there. `hyena-lt-intel` also leaves out VR (`gaming/vr.nix`), which integrated graphics can't render, Waydroid (`virtualisation/waydroid.nix`), since Android doesn't fit in its 3.5 GiB of RAM, Tor (`network/tor.nix`), whose daemon holds 88 MiB all the time for the "Vesktop (Tor)" launcher alone, and Heroic (`gaming/heroic.nix`); ProtonPlus stays, for Steam's games. It leaves out the soundboard (`desktop/soundpad.nix`) as well, daemon and virtual microphone included. `hyena-lt-ryzen-nvidia` also leaves out the macro pad (`desktop/macropad.nix`), VR (its RTX 2050 is below what SteamVR needs), Waydroid and the Beeper bridges, which run on one machine at a time ([beeper-bridges.md](beeper-bridges.md)).

## Laptops

With `isLaptop = true`:

- **Suspend.** Closing the lid suspends, unless an external monitor is connected ("docked"). caelestia-shell suspends after 10 idle minutes too, locking first; the dots' sleep bind (Super+Shift+L) and four-finger swipe down suspend as well (`modules/system/power.nix`, `modules/home/hyprland.nix`).
- **No hibernation.** Resuming would need the swapfile's offset inside the encrypted btrfs volume, which isn't set up, so hibernation is disabled outright, and "suspend then hibernate" falls back to plain suspend.
- **Battery and power.** UPower feeds the shell's battery icon and low-battery warnings; power-profiles-daemon adds the power saver / balanced / performance switch to the shell's dashboard; Intel CPUs get thermald.
- **The shell.** The battery icon, the brightness OSD and changing brightness by scrolling on the bar are on (`modules/home/caelestia.nix`). These are in the shell's initial `~/.config/caelestia/shell.json`, which is only written once, the first time home-manager runs on the machine: switching an installed machine to `isLaptop = true` later needs `rm ~/.config/caelestia/shell.json` and a rebuild to pick them up.

- **ASUS** (`vendor = "asus"`, `hyena-lt-ryzen-nvidia`). asusd, ASUS's own daemon: the Silent / Balanced / Performance fan profiles follow the shell's power-profile switch, and `asusctl` and the ROG Control Center app control the keyboard backlight and the rest. Charging stops at 80%, which keeps far more of the battery's capacity over years on the charger; `asusctl battery oneshot` charges to full once, until the next boot (`modules/system/power.nix`).
- **Sleep on the TUF A15** (`hyena-lt-ryzen-nvidia`). Suspending froze it for good until no device was allowed to be cut off from power entirely while asleep (PCI D3cold); a udev rule for that model sets it (`modules/system/power.nix`, which also says how to check whether a firmware update has made it unnecessary).

Touchpad, gestures and the brightness keys need nothing here: the caelestia dots' Hyprland config already handles them.

## NVIDIA (`hyena-lt-ryzen-nvidia`)

Its Ryzen 7 7435HS has no integrated graphics, so `gpus = [ "nvidia" ]` and the NVIDIA GPU drives the desktop and the built-in screen itself: no PRIME, no `gpuBusIds`, no `nvidia-offload` (`modules/system/gpu.nix`):

- Hyprland runs on NVIDIA with the session variables its wiki asks for: VA-API through `nvidia-vaapi-driver`, and NVIDIA's GLX.
- Dynamic Boost (`nvidia-powerd`) moves power between the CPU and the GPU toward whichever is busy.
- The driver uses NVIDIA's open kernel modules, their recommendation for Turing (GTX 16xx, RTX 20xx) and newer, which the RTX 2050 is. On an older card, set `hardware.nvidia.open = false` in `gpu.nix`.
- Plymouth's splash stays at the firmware's resolution, since NVIDIA's driver isn't loaded in the initrd.

A machine with NVIDIA next to integrated graphics (`gpus = [ "amd" "nvidia" ]` or `[ "intel" "nvidia" ]`) gets PRIME render offload instead: the integrated GPU runs the desktop, the NVIDIA one only what's started with `nvidia-offload <command>` (`nvidia-offload %command%` in a Steam game's launch options), and powers off the rest of the time. PRIME needs both GPUs' PCI addresses in `gpuBusIds`, which `fresh-install.sh` detects.

### Built-in microphone

The built-in mic is an analog one on the Realtek codec (the webcam has none). In the sound settings it's "Ryzen HD Audio Controller Analog Stereo", port "Internal Microphone" (`wpctl status`, under Sources). At 100% its gain is about 60 dB and it records only clipped noise: around 30% is right, and WirePlumber remembers the level. A Bluetooth headset, once connected, becomes the default input instead.

## Adding a machine

The easy way: run `fresh-install.sh` on it and pick "a new machine" ([installing.md](installing.md)). It asks for a name, starts from a copy of the closest existing machine's settings, fills in its hardware, and generates its `hardware-configuration.nix`. For a new machine its remote access question defaults to no: answer yes for one of yours that the desktop's `deploy-laptops` should reach. Commit the new `hosts/<name>/` from `~/succubi-os` afterwards.

By hand:

1. Copy a machine's folder in `hosts/` to one named after the new hostname, and edit its `variables.nix`.
2. Generate its `hardware-configuration.nix` on the machine: `nixos-generate-config --show-hardware-config --no-filesystems > hosts/<name>/hardware-configuration.nix` (the filesystems come from `modules/system/disko.nix`).
3. Deploy ([deploying.md](deploying.md)), or install it from scratch ([installing.md](installing.md)).

## Shared between machines

- **The age key.** `secrets/secrets.yaml` is encrypted for one age key, so every machine needs that same key at `/var/lib/sops-nix/key.txt` ([secrets.md](secrets.md)). With a copy on the install stick, `fresh-install.sh` puts it there.
- **The repo.** Every machine has all of `hosts/` in its `~/succubi-os`, but builds only its own.
