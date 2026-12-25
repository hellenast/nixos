# Installing

An install erases the disk it's given and puts SuccubiOS on it, encrypted: a plaintext boot partition, and one LUKS2 partition holding a btrfs volume (`modules/system/disko.nix`). There's no installing next to another system on the same disk, and no upgrading one in place.

Two things make an installed machine:

- **The OS**, this repo. It comes with the install stick.
- **The machine's config**, a small repo of its own in `~/.succubi-os`: which machine it is, who uses it, its disk, its hardware, and the modules it leaves out ([machines.md](machines.md)). A new machine gets a new one, made by the installer. A machine that had one before is installed from it again: the stick carries it.

So for a first install, all it takes is the stick. For installing a machine again, or a second machine next to the first, the config repo goes on the stick too.

## Before you start

1. **Copy what isn't rebuilt elsewhere**, when the machine holds anything worth keeping:
   - `/home`: your files.
   - On a machine that already ran SuccubiOS: `~/.succubi-os` (its config, if it isn't pushed anywhere), `/var/lib/sops-nix/key.txt` (the age key, if the config has secrets: without it `secrets/secrets.yaml` can't be read again, [secrets.md](secrets.md)), `/var/lib/libvirt/images` (the Windows VM's disk, [virtualisation.md](virtualisation.md)) and `/var/lib/waydroid/data` (Waydroid's apps and accounts).

   The nightly backup ([backups.md](backups.md)), where it's set up, holds the home folder's own files and the age key, but by design not games, downloads, the VM's disk or Waydroid: check what it leaves out before relying on it, and that its password is somewhere outside the machine.
2. **Make the install stick** (below), from Linux or from Windows. For a virtual machine, two ISO files instead ([In a virtual machine](#in-a-virtual-machine)).
3. Boot the machine from it, in UEFI mode.

## Making the install stick: `prepare-usb.sh`

A stick of 8 GB or more (the live ISO is about 6), and everything on it is erased. On a machine with Nix, which every SuccubiOS machine has:

```
sudo nix run github:hellenast/succubi-os#prepare-usb
```

or, from a clone of this repo, `sudo bash prepare-usb.sh`. It asks which USB drive to use (or takes it as an argument, e.g. `/dev/sdb`), then:

1. Gets the ISO. There are two, and the first is the default:
   - **The live ISO** (`nix build .#installer-iso`, from `installer/live.nix`): the desktop itself, running from the stick, with the install window ([below](#the-install-window)). It holds the system's core, so installing copies it from the stick: a few minutes, with no internet. With Nix around it's built here: what the machine's own system doesn't already have is downloaded, up to some 15 GiB, and packing the ISO takes about ten minutes. Without Nix, or with `--release`, it's downloaded instead from the releases on GitHub, where a workflow publishes it in parts (`.github/workflows/release-iso.yml`); each part is checked against its SHA-256, then the whole.
   - **The minimal ISO** (`--minimal`; `nix build .#installer-iso-minimal`, from `installer/iso.nix`): NixOS's text installer plus a `fresh-install` command, about 1.5 GB. For a machine with too little RAM to run a desktop from a stick (under 8 GB), or a small stick. It downloads everything it installs. Without Nix (or with `--download`) it's NixOS's own minimal ISO, checked against its published SHA-256; that one fetches the installer when it's run ([below](#in-a-terminal-fresh-install)).

   Downloads are kept in `~/.cache/nixos-installer` for the next stick.
2. Writes it to the start of the stick, and makes the rest of the stick, whatever its size, a FAT32 partition labelled `NIXCFG`.
3. Puts your config repo there, in `succubi-os/`, when you have one: `~/.succubi-os` of whoever runs it, as it is now (working tree and `.git`, uncommitted changes included), or the one `--config DIR` names. With it goes the age key from `/var/lib/sops-nix/key.txt`, next to `flake.nix` (`--key FILE` takes it from elsewhere, `--no-key` leaves it off). Anyone holding the stick can read the key, so keep it safe. Without a config repo, or with `--no-config`, the stick installs a new machine.
4. Makes an empty `personal-secrets/` folder next to it, for the tokens of whoever the machine is for (below).

The OS itself isn't on `NIXCFG`: it's in the ISO. After changing the config, `--config-only` refreshes just `NIXCFG`, with no new ISO. `--iso FILE` writes another ISO instead of building one. On a Linux that isn't NixOS, the script from a clone needs a few common tools (`sfdisk`, `mkfs.vfat`, `curl`) and names the package of any that's missing.

A stick made when the machines' settings still lived inside the OS's repo holds a copy of that repo instead of a config. The installer doesn't install from it, and says so; making the stick again (or `--config-only`) takes the copy off. [migrating.md](migrating.md) has how such a machine gets its config repo.

### From Windows: `prepare-usb.ps1`

From a clone of this repo (or its downloaded zip), in PowerShell:

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1
```

It asks for administrator rights, lists the USB drives, and makes the same stick: the live ISO from the releases (downloaded in parts and checked like above, and kept in `%LOCALAPPDATA%\nixos-installer`; Windows can't build it), or NixOS's own minimal ISO when no live one is published or with `-Minimal`; then `NIXCFG`, with `personal-secrets/` and, with `-Config DIR`, that config repo and its age key (it asks where the key is; `-AgeKey FILE` says so up front, `-NoKey` goes without). It reads what it wrote back from the stick. The differences from the Linux one:

- No config repo goes along unless `-Config` names one: a Windows machine has no `~/.succubi-os` to take.
- `NIXCFG` stops at 31 GiB, the largest FAT32 partition Windows itself makes. The rest of a bigger stick stays unused.
- It formats nothing through Windows: `NIXCFG`'s filesystem is made by the script and written like the ISO, since Windows often won't mount a partition on a stick that holds one (the reason `-ConfigOnly` can find no `NIXCFG` on a stick that has it: without `-ConfigOnly`, the whole stick is written again).
- A config repo cloned by Git for Windows has Windows line endings (`CRLF`) unless told otherwise: the copy on the stick gets Unix ones back.
- `-Iso FILE` writes another ISO, such as one built on a Linux machine; `-ConfigOnly` refreshes `NIXCFG` on a stick made before.

`Get-Help .\prepare-usb.ps1 -Detailed` lists the options.

### Only the ISO

Someone who just wants the ISO file, for Ventoy, another ISO writer or a virtual machine, needs nothing else: it's on the [releases page](https://github.com/hellenast/succubi-os/releases). There is one release per version of the OS (`v0.0.1`, a pre-alpha), with notes on what to expect and on moving from an older build; the workflow that builds the ISO replaces its files and notes each time, and it's the one the scripts download too. A release holds it in parts (GitHub takes no file over 2 GiB), and next to them `Get-SuccubiOS-ISO.cmd`: saved into a folder with 12 GB free and double-clicked on Windows, it downloads the parts, checks each, joins them and checks the result, leaving `succubios-live-x86_64-linux.iso` there. It runs `prepare-usb.ps1 -IsoOnly`, which with the script at hand is also a command (`-Release` names a release other than this version's):

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -IsoOnly C:\Users\me\Downloads
```

On Linux or macOS the parts are joined with `cat`, as the release's notes show. An ISO written this way, with no `NIXCFG` next to it, installs a new machine.

### Files in a folder instead

To put things on sticks some other way (a favourite ISO writer, a stick the script can't partition, a copy made on another machine), both scripts write the files to a folder instead, formatting nothing:

```
sudo nix run github:hellenast/succubi-os#prepare-usb -- --folder ~/succubi-os-install
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -Folder C:\succubi-os-install
```

The folder gets the installer ISO (built or downloaded, as for a stick), `personal-secrets/` and, with a config repo, `succubi-os/` (the config with its age key; `sudo` is only for reading the key). The folder can't be inside the OS's repo or the config's. Then:

1. Write the ISO to a stick with any tool that writes ISOs: `dd`, GNOME Disks, balenaEtcher, Rufus (in DD mode).
2. Copy `succubi-os/` and `personal-secrets/` to the top of a second stick, FAT32 or exFAT, labelled `NIXCFG`.
3. Boot the first stick with both plugged in, and start the install as from a prepared stick.

The installer searches every stick whatever its label; the label only matters for a disc ([In a virtual machine](#in-a-virtual-machine)). `--config-only` (`-ConfigOnly`) refreshes just `succubi-os/` in the folder.

**Tokens from the system being replaced.** The install erases the disk, and with it the tokens that only exist there (a private npm registry's, GitHub's, ...). While the old system still runs, plug the stick in and fill the two files in `NIXCFG`'s `personal-secrets/` folder: `npmrc`, a copy of `~/.npmrc`, and `env`, one `KEY=value` per line (its `README.txt` has where to look for them). The install carries them into the new home, and `secrets init` there encrypts them after the first login ([secrets.md](secrets.md#your-own-secrets-homesecretsnix)). They stay on the stick in plain text until you empty the two files again; `--config-only` keeps what's in them.

## The install window

The live stick starts the desktop itself: the same Hyprland session and caelestia shell an installed machine has, with the browser, the file manager and a terminal. Nothing on the machine is touched, and what's changed there is gone at the next start, so it's also the way to see the system before deciding on it. It wants 8 GB of RAM.

A window comes up at the start (and is in the launcher afterwards, as **Install SuccubiOS**). **Try it first** closes it; **Install** asks, a page at a time, what the terminal installer asks below, and nothing is written to any disk before the summary's last button:

1. **Machine.** With no config on the stick: a name for this computer, and whether it's a laptop. With one: its machines, with the one closest to this computer picked; or a new one, named here, that starts with a copy of that one's settings.
2. **You.** Username, name and time zone (type part of a city to search), and, where the config lists SSH keys, whether they may log in. The language is shown and can't be changed: only English (United States) is supported at the moment.
3. **Keyboard.** A list of common layouts; picking one switches the session to it, so the passwords are typed on the keyboard they'll be typed on later.
4. **Disk.** The disk to erase, and the passphrase it's encrypted with.
5. **Modules.** Every module that can be left out, with its description, by group. The ones that aren't part of the core are marked: they come after the first login. A new machine starts with the everyday ones on and the rest off.
6. **Password**, for the user and (the same, unless said otherwise) root.
7. **Summary**, a switch that says the disk may be erased, and the button.

Then it shows the step it's on and how far along the copy is, and at the end offers to restart. If it stops, it says why and shows what was printed. **Try again** is there when the disk was already set up: it carries on from that point with nothing erased or asked again, keeping what was copied (`--resume`, below). **Back to the answers** starts over with other choices; the disk the stopped install was on can be picked again.

The window is a front for the script below: it runs `fresh-install --describe` to learn what there is to choose from and `fresh-install --answers FILE` with what was chosen (`installer/wizard`).

**The core first, the rest after the first login.** An install puts the machine's core on the disk: the modules in `installer/core-modules.nix`, which are the ones needed to boot plus the desktop, the browser and a few small tools, some 14 GiB. From the live stick that's a copy of what the stick holds plus a few small builds particular to the machine (its name, its user, its disk), so it takes minutes and no internet. The other modules picked (Steam, the heavier apps: `installer/first-boot.nix`) come with the machine's first deploy, which starts by itself a little after the first login, once the machine is online, with no password asked that one time. The bar's update icon shows it: a ring that fills as the packages come, and in its popout "Finishing the install...", how many packages of how many, the size of the download and the package it's on ([deploying.md](deploying.md#whats-not-deployed-yet)). A notification says when it's done, and until then the popout's Deploy button starts it by hand. `sudo fresh-install --full` installs everything before the first boot instead: an hour or more of downloads and builds.

## In a terminal: `fresh-install`

Booted from either stick (the minimal one logs in automatically as `nixos`; on the live one, open a terminal), run:

```
sudo fresh-install
```

Options go through, e.g. `sudo fresh-install --dry-run`.

**From any other NixOS installer** (NixOS's own ISO, which `prepare-usb.sh` downloads without Nix and `prepare-usb.ps1` when no live ISO is published) there's no such command, and Nix fetches it instead. It needs the machine online:

```
sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install
```

On a non-US keyboard, `sudo loadkeys <keymap>` first (`br-abnt2` for ABNT2): the ISO's console starts in US, where `/` and `:` are elsewhere. Best avoided on machines with little RAM: this repo's ISOs carry disko and every tool the partitioning uses, while a stock one downloads them into its RAM-backed store at that step (hundreds of MiB), and can run out of space there.

Either way, the OS that's installed is the one the installer came with (the ISO's, or the commit Nix fetched), whatever version a config on the stick last used.

It asks everything up front and writes nothing to any disk until you type YES:

1. **Network.** Checks whether it's online, and offers to join a Wi-Fi network if not (through NetworkManager, which the installer ISO has; `nmtui` works too).
2. **The config.** Mounts every USB stick read-only and searches it for a config repo, then the other drives if no stick has one. With more than one, it shows each one's last commit (or last change) and asks which. With none, it starts a new config, for a new machine. The copy it works on is in RAM, so the stick can come out afterwards.
3. **The machine.** With a new config, it asks for the machine's name; the machine starts from SuccubiOS's standard settings (`hosts/example` in this repo). With a config that has machines, it lists them ([machines.md](machines.md)) and suggests the one matching the hardware it finds (laptop or not, CPU, GPUs), or sets up a new one from a copy of another, or from the standard settings. It asks whether this is a laptop, and brings the machine's `cpu`, `vendor` (a laptop's maker), `gpus` and NVIDIA bus IDs in line with the hardware.
4. **Who uses it.** Shows who the machine would be installed for (username, name, time zone and language) and asks whether that's right: yes by default for a machine the config already has, no for a new one. On a no it asks for the username, the name and the time zone, checking the time zone against the ones that exist, and they become the machine's own `hosts/<name>/user.json` ([machines.md](machines.md#where-the-settings-are)). The language is shown and not asked: only English (United States) is supported at the moment, and a machine whose config says another keeps it. After the install, `succubi-settings` changes all but the username ([machines.md](machines.md#changing-who-uses-a-machine)).
5. **Remote access.** On a machine whose `sshAuthorizedKeys` lists any key, it names the keys and asks whether they may log in over SSH, as the user and as root ([modules.md](modules.md), `system/ssh.nix`). Yes by default for a machine the config already has; no for a new one. No (or `--no-ssh`) sets the machine's own `sshAuthorizedKeys = [ ];`, so it runs no SSH server. A new config lists no keys, and isn't asked.
6. **The keyboard.** On a machine with a non-US keyboard, it switches the ISO's console to that keymap, so the passwords and passphrase typed next are the ones the installed system expects. (It can't from a graphical ISO's terminal; then it says to switch the desktop's layout by hand.)
7. **The age key.** Only for a config with a `secrets/secrets.yaml`: it checks every key it came across against the one the file is encrypted for, and keeps the match. None: it asks for a path, or goes on without the secrets and the modules that need them ([Adding the secrets back](#adding-the-secrets-back)). It also picks up the tokens collected in the stick's `personal-secrets/` folder, and says which it found.
8. **The disk.** Lists every disk with its size, model and current partitions, marks the machine's current `disk`, and asks which to install on. Disks in use, like the live ISO's own stick, can't be picked. The choice becomes the machine's `disk`, as its `/dev/disk/by-id` path.
9. **Hardware.** Runs `nixos-generate-config` for the machine's `hardware-configuration.nix`: written straight away for a new machine or a placeholder, and otherwise, if it differs, after showing the diff and asking.
10. **Modules.** Lists every module that can be left out, the OS's with its description from [modules.md](modules.md) and then the config repo's own, when it has any ([getting-started.md](getting-started.md#modules-secrets-and-inputs-of-your-own)), one group at a time (System, Desktop session, Apps, …) so the list fits on small screens, to toggle by number (`b` goes back a group, Enter moves on), starting from what the machine has. Dependencies follow along (leaving out `gaming/steam` leaves out `gaming/vr` too, for instance), and the core ones (boot, disk, GPU, power, the desktop itself) are always installed. The result goes into the machine's `disabledModules`.
11. **Passwords** for your user and root (the same, by default).
12. **Evaluation.** Evaluates the whole configuration, so a module combination that doesn't work shows up before anything is wiped.

Then a summary, and it asks you to type YES. From there, the only thing left to type is the LUKS passphrase: disko partitions, encrypts and mounts the disk, asking for it twice. Pick one you're happy typing on every boot. Then it installs the age key, if there is one, and the system: its core ([above](#the-install-window)), copied from the live stick in minutes or, from the minimal ISO, downloaded (a few GiB, with the caelestia shell and quickshell built from source). With `--full` it's everything at once: several GiB more of downloads plus a few programs built from source, so on a laptop allow an hour or more. Nix's status line keeps moving, Alt+F2 opens another console to look around, and on machines with under 16 GB of RAM it builds fewer things at once. Then it sets the passwords, and:

- puts the tokens from the stick, if it had any, in `~/.config/sops/incoming`, readable by you only: `secrets init` after the first login encrypts them and removes the plain copies (every terminal says so until then);
- puts the config in `~/.succubi-os`, a git repo. A new one starts with one commit, named after the machine. One that came from the stick keeps its history, and `git status` and `git diff` there show exactly what the install changed (the machine's variables and hardware config, or a whole new machine); new files are marked for git as to be added, so the first `deploy` builds them too ([deploying.md](deploying.md));
- carries over network connections made in the ISO, and makes the new install the next boot, so a stick left in doesn't boot the ISO again.

It offers to reboot at the end. `~/.succubi-os/README.md`, on a new machine, says what's in that folder and how to keep a copy of it.

**When `nixos-install` fails.** What each attempt printed is kept on the new disk, in `/var/log/fresh-install` (`nixos-install-<n>.log`, and `kernel-<n>.log` for what the kernel reported meanwhile), so it's still there after the reboot. On a failure, the script shows the first error again (on screen it's long gone, behind one more error for every package that needed the failed one) along with the kernel's errors, and tries once more without asking: most failures are a download that stalled, or a build killed for lack of memory, and for that one the next try builds one package at a time. After that it asks. Ctrl+C always asks.

The boot partition gets its own check, since a broken one is a machine that doesn't start. If its filesystem is damaged (the kernel says `FAT-fs ... error` and makes it read-only, and the boot loader's installation fails; or, after an install with no error, `fsck` finds something) the script makes the filesystem again and has `nixos-install` write it again. Nothing is lost, as the boot loader, kernels and initrds are all it ever holds, and nothing is rebuilt. The first time it does this without asking; the summary at the end says it happened. A healthy machine doesn't damage a filesystem minutes after it was made, so take it as a reason to test the memory: boot the stick again and pick **Memtest86+** in its menu, for a few hours.

**A machine with little RAM.** Building the system means evaluating the configuration and compiling a few packages inside the live ISO, which keeps its own files in RAM too: with 4 GB that froze a machine for good, twice. Below 6 GB the script asks whether another machine should build it (or `--build-elsewhere` says so up front). Then it sets up the disk as usual and waits, showing its address; on another machine with Nix:

```
nix run github:hellenast/succubi-os#build-for -- ADDRESS
```

That logs in to the live ISO as `nixos` (give that user a password there first: `passwd`, on another console), fetches the config the installer prepared for the machine, builds its system, and copies it into the new disk's store; what the public cache has, the machine being installed downloads by itself. The waiting installer notices and carries on: it only has to put the system in place. It can be started early: it waits for the disk to be ready.

`sudo fresh-install --help` lists the options: `--dry-run` goes through all of the above and stops before touching any disk (it also works without root on an installed system, to try a change); `--full` installs every module before the first boot; `--host`, `--disk` and `--age-key` answer those questions up front, and `--no-ssh` the remote access one (no); `--resume` carries on with an install stopped after the disk was set up (in the same live session, no questions or wipe; running the installer from the start instead offers that disk again, to be erased like any other); and a path or git URL of a config repo instead of searching the sticks.

**With nobody at the keyboard.** `--answers FILE` takes every answer from a JSON file and asks nothing; a question the file has no answer for takes its default, and one that can't (the disk, the passwords) stops the install before anything is erased. It's what the install window runs. The file holds passwords: keep it readable by root only; it's deleted once read.

```json
{
  "newHost": { "name": "box" },
  "disk": "/dev/nvme0n1",
  "luksPassphrase": "typed at every boot",
  "password": "the user's",
  "user": { "username": "maria", "name": "Maria Silva", "timeZone": "America/Sao_Paulo" },
  "keyboard": { "layout": "br", "variant": "", "model": "abnt2", "console": "br-abnt2" },
  "modules": ["gaming/steam.nix", "desktop/flatpak.nix"],
  "reboot": true
}
```

The script's header lists every key (`host` for a machine the config already has, `newHost.from` to start a new one from a copy of another, `rootPassword`, `ageKey`, `ssh`, `full`, ...). `modules` names the ones wanted among those that can be left out; without it the machine gets what its settings give it. `--describe` prints, as JSON and without changing anything, what such a file chooses from: the config's machines, the standard settings, the modules, this machine's hardware and disks.

After the first boot, put back what was kept from the old system. For Waydroid, the order matters: run `sudo waydroid init -s GAPPS` first so `/var/lib/waydroid` exists, stop it (`sudo systemctl stop waydroid-container`), then put the backed-up `data` directory into `/var/lib/waydroid/` before starting a session. That's what brings apps and accounts back instead of a blank Android.

### In a virtual machine

No stick needed: the VM gets two ISO files as CD/DVD drives, the installer and a small disc with what `NIXCFG` would hold. From Linux:

```
sudo nix run github:hellenast/succubi-os#prepare-usb -- --vm ~/succubi-os-vm
```

and from Windows:

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -VM C:\succubi-os-vm
```

Both put the installer ISO (the live one, or with `--minimal`/`-Minimal` the small one, as for a stick) and `nixcfg.iso` in that folder, and a `personal-secrets/` folder to fill in before making it, if the tokens are wanted. `sudo` is only for reading the age key (`--no-key`, `--key FILE` or no config repo don't need it). With the key in it, `nixcfg.iso` is readable by you only; delete it once the VM is installed. After changing the config, `--config-only` (`-ConfigOnly`) makes just `nixcfg.iso` again.

The VM needs:

- **UEFI firmware**, since the system boots with systemd-boot: in Hyper-V a generation 2 VM with Secure Boot off; in VirtualBox, Settings → System → Enable EFI; in virt-manager, the OVMF firmware (Customize configuration before install → Overview → Firmware).
- **8 GB of RAM or more**: the live ISO keeps everything in RAM, the desktop included, and the evaluation alone takes 2 GB.
- **A disk of 64 GB or more** (it asks before using a smaller one).
- **Two CD/DVD drives**: the installer ISO first, so the VM boots it, and `nixcfg.iso` second.

Then the install window with the live ISO, or `sudo fresh-install` with the minimal one, as on a machine. The installer searches discs labelled `NIXCFG` along with the sticks, and leaves the CD drives out of the disks it offers to install on. A virtio disk has no `/dev/disk/by-id` link unless the VM gives it a serial number; it says so and uses the `by-path` one.

### Adding the secrets back

Only needed if a config with secrets was installed without its age key:

1. Restore `/var/lib/sops-nix/key.txt` from the backup (or generate a new keypair and re-encrypt, [secrets.md](secrets.md)).
2. Remove `"system/secrets.nix"`, and the modules that were left out with it, from the machine's `disabledModules`, in `~/.succubi-os/hosts/<name>/variables.nix`.
3. Deploy ([deploying.md](deploying.md)).

## The manual way

Same result, one step at a time: useful to see or adjust each step, or when the script doesn't fit. From any NixOS installer, online; `nix` below stands for `nix --extra-experimental-features 'nix-command flakes'` where those aren't on.

1. Get a config. An existing one: `nix-shell -p git --run "git clone <your config repo's url> ~/config"`. A new one, from the OS's template, with a machine that starts as a copy of the OS's example:
   ```
   mkdir -p ~/config/hosts && cd ~/config
   nix flake init -t github:hellenast/succubi-os
   nix-shell -p git --run "git clone https://github.com/hellenast/succubi-os /tmp/succubi-os"
   cp -r /tmp/succubi-os/hosts/example hosts/<hostname>
   ```
2. Check the machine's `hosts/<hostname>/variables.nix` ([machines.md](machines.md)): its `disk` against `ls /dev/disk/by-id/`, its `cpu` and `gpus` (and for NVIDIA PRIME, `gpuBusIds`) against `lspci -D`; and who uses it, in `hosts/<hostname>/user.json`. Generate its hardware scan: `nixos-generate-config --show-hardware-config --no-filesystems > hosts/<hostname>/hardware-configuration.nix`.
3. Partition, LUKS-format, create the btrfs subvolumes and mount everything at `/mnt`, in one step, with the disko version the OS pins:
   ```
   sudo nix run github:hellenast/succubi-os#disko -- --mode destroy,format,mount --flake ~/config#<hostname>
   ```
   It asks for the LUKS passphrase twice. On a machine with a non-US `consoleKeyMap`, run `sudo loadkeys <that keymap>` first: the initrd reads the passphrase with it (`modules/system/base.nix`), and the passwords typed later should match too.
4. For a config with secrets, put its age key in place so they decrypt on first boot: `sudo install -D -m 0400 -o root -g root <age-key-file> /mnt/var/lib/sops-nix/key.txt`. Without the key, add `"system/secrets.nix"` and the modules that need it to the machine's `disabledModules` (what the installer does too) and add them back after the first boot ([Adding the secrets back](#adding-the-secrets-back)).
5. Install, from a copy of the config without `.git` (what the installer builds from too: with it, only the files git tracks would be built, and root can be refused a repo that isn't its own):
   ```
   cp -r ~/config /tmp/config && rm -rf /tmp/config/.git
   sudo nixos-install --root /mnt --flake /tmp/config#<hostname>
   ```
   It asks for a root password.
6. Put the config in the new home, where `deploy` builds from ([deploying.md](deploying.md)), and hand it to its user:
   ```
   sudo mkdir -p /mnt/home/<user> && sudo cp -r ~/config /mnt/home/<user>/.succubi-os
   sudo nixos-enter --root /mnt -c 'chown -R <user>: /home/<user> && chmod 700 /home/<user>'
   ```
   In a git repo, a file git doesn't know yet (a new machine's `hosts/<hostname>/`) needs a `git add` there before the first `deploy`, which builds what git has.
7. Reboot and remove the USB stick. The firmware boots the plaintext boot partition, systemd-boot loads the kernel and initrd, and the initrd asks for the LUKS passphrase before anything else starts.
8. Put back what was kept, as after the easy way (including the Waydroid order).

No `cryptsetup`, `mkfs`, subvolume or `mount` commands anywhere: `disko.nix` is the single source of truth for the disk layout, the way the variables files are for identity, hardware and preferences.
