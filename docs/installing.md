# Installing from scratch (full-disk encryption)

My machine was originally installed without disk encryption; `modules/system/disko.nix` describes the encrypted layout it should have going forward (plaintext ESP + one LUKS2 partition holding a btrfs volume). Since LUKS reformats the partition it lives on, getting there means backing up and reinstalling — there's no in-place upgrade. Once done, this only needs repeating if the disk is ever wiped again.

**The age-key wrinkle.** `system/secrets.nix` and `network/protonvpn.nix` need the age private key at `/var/lib/sops-nix/key.txt` to decrypt `secrets/secrets.yaml` ([secrets.md](secrets.md)), and a fresh install doesn't have it. Left enabled without it, `nixos-install` fails during activation. So the key goes on the install stick along with the repo: `fresh-install.sh` finds it and puts it in place before installing. Without it, both modules are left out of the first install and added back afterwards ([Adding the secrets back](#adding-the-secrets-back)).

## Before you start

1. **Back up everything that isn't rebuilt by Nix:**
   - `/home` — real data.
   - `/var/lib/libvirt/images` — the Windows VM disk ([virtualisation.md](virtualisation.md)).
   - `/var/lib/waydroid/data` — Waydroid's Android `/data`: installed apps, their data, signed-in accounts. (`/var/lib/waydroid/images` and `rootfs` aren't worth it — `waydroid init` downloads them again.)
   - `/var/lib/sops-nix/key.txt` — the age private key. Without it, `secrets/secrets.yaml` can't be read after the reinstall and you'll have to generate a new key and re-encrypt ([secrets.md](secrets.md)).

   Copy them somewhere separate, or plan to reinstall Windows / regenerate the key / redo Waydroid apps from scratch.

   The nightly backup ([backups.md](backups.md)) already holds the home folder's own files, the age key and the Beeper bridges' data, but by design not games, downloads, the Windows VM's disk or Waydroid: check what it leaves out before relying on it for a reinstall, and that the backup's password is somewhere outside this machine.
2. **Make the install stick** (below): the live ISO — this system itself, to look around in, with a window that installs it — plus this repo and a copy of the age key. From Linux (NixOS or not) or from Windows; for a virtual machine, two ISO files instead ([In a virtual machine](#in-a-virtual-machine)).
3. Boot the machine from it, in UEFI mode.

## Making the install stick: `prepare-usb.sh`

With the stick plugged into a machine that has this repo (a stick of 8 GB or more: the live ISO is about 6; everything on it is erased):

```
sudo bash ~/succubi-os/prepare-usb.sh
```

It asks which USB drive to use (or takes it as an argument, e.g. `/dev/sdb`), then:

1. Gets the ISO. There are two, and the first is the default:
   - **The live ISO** (`nix build .#installer-iso`, from `installer/live.nix`): this config's own desktop, running from the stick, with the install window ([below](#the-install-window)). It holds the core system of every machine in `hosts/`, so installing copies it from the stick: a few minutes, with no internet. With Nix around (any Linux can have it) it's built here: what the machine's own system doesn't already have is downloaded, up to some 15 GiB, and packing the ISO takes about ten minutes. Without Nix, or with `--release`, it's downloaded instead from the repo's releases on GitHub, where a workflow publishes it in parts (`.github/workflows/release-iso.yml`); each part is checked against its SHA-256, then the whole. That one was built from the commit the release names: when the repo on the stick has moved on since, an install downloads what changed.
   - **The minimal ISO** (`--minimal`; `nix build .#installer-iso-minimal`, from `installer/iso.nix`): NixOS's text installer plus a `fresh-install` command, ~1.5 GB. For a machine with too little RAM to run a desktop from a stick (under 8 GB), or a small stick. It downloads everything it installs. Without Nix (or with `--download`) it's NixOS's own minimal ISO, of the release the flake follows, checked against its published SHA-256; that one has no `fresh-install` command ([below](#in-a-terminal-fresh-installsh) for what to type instead).

   Downloads are kept in `~/.cache/nixos-installer` for the next stick.
2. Writes it to the start of the stick, and makes the rest of the stick, whatever its size, a FAT32 partition labelled `NIXCFG`.
3. Copies the repo there as it is now (working tree and `.git`, uncommitted changes included), with the age key from `/var/lib/sops-nix/key.txt` next to `flake.nix` (`--key FILE` takes it from elsewhere: a system that isn't this config doesn't have that file). Anyone holding the stick can read the key, so keep it safe; `--no-key` leaves it off.
4. Makes an empty `personal-secrets/` folder next to it, for the tokens of whoever the machine is for (below).

After changing the repo, `sudo bash prepare-usb.sh --config-only` refreshes just `NIXCFG` — no new ISO needed, since the ISO runs the `fresh-install.sh` it finds there. The repo is in `succubi-os/` there; a stick from when that folder was `nixos/` gets it renamed by the same refresh (until then, it's `/mnt/nixos/fresh-install.sh` in the commands below). `--iso FILE` writes another ISO instead of building one, such as NixOS's own (see below for how to start the install from it). On a Linux that isn't NixOS it needs a few common tools — `sfdisk`, `mkfs.vfat`, `curl` — and names the package of any that's missing.

### From Windows: `prepare-usb.ps1`

From a clone of this repo (or its downloaded zip), in PowerShell:

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1
```

It asks for administrator rights, lists the USB drives, and makes the same stick: the live ISO from the repo's releases (downloaded in parts and checked like above, and kept in `%LOCALAPPDATA%\nixos-installer`; Windows can't build it), or NixOS's own minimal ISO when no live one is published or with `-Minimal`; then `NIXCFG` with the repo, the age key and `personal-secrets/`. It asks where the age key is (`-AgeKey FILE` says so up front, `-NoKey` goes without), and reads what it wrote back from the stick. The differences from the Linux one:

- `NIXCFG` stops at 31 GiB, the largest FAT32 partition Windows itself makes. The rest of a bigger stick stays unused.
- It formats nothing through Windows: `NIXCFG`'s filesystem is made by the script and written like the ISO, since Windows often won't mount a partition on a stick that holds one (the reason `-ConfigOnly` can find no `NIXCFG` on a stick that has it: without `-ConfigOnly`, the whole stick is written again).
- A clone made by Git for Windows has Windows line endings (`CRLF`) unless told otherwise, and bash can't run scripts that have them: the copy on the stick gets Unix ones back. (`.gitattributes` keeps new clones Unix-style.)
- `-Iso FILE` writes another ISO, such as the repo's own built on a Linux machine (a relative path is fine: it's made absolute before the script starts again as administrator); `-ConfigOnly` refreshes `NIXCFG` on a stick made before.
- With NixOS's own ISO, what it prints at the end leads with the short way below (fetch `fresh-install.sh` with `curl`, a `loadkeys` first on an ABNT2 keyboard), and the loop-device mount for installing offline. A fork changes `$ScriptUrl` at the top of the script to its own repo.

`Get-Help .\prepare-usb.ps1 -Detailed` lists the options.

### Only the ISO

Someone who just wants the ISO file, for Ventoy, another ISO writer or a virtual machine, doesn't need the repo. A release holds it in parts (GitHub takes no file over 2 GiB), and next to them `Get-SuccubiOS-ISO.cmd`: saved into a folder with 12 GB free and double-clicked on Windows, it downloads the parts, checks each, joins them and checks the result, leaving `succubios-live-x86_64-linux.iso` there. It runs `prepare-usb.ps1 -IsoOnly`, which with the repo at hand is also a command (`-Release` names a release other than the workflow's `live-iso`):

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -IsoOnly C:\Users\me\Downloads
```

On Linux or macOS the parts are joined with `cat`, as the release's notes show. An ISO installed this way, with no `NIXCFG` stick next to it, installs the copy of the repo it was built from.

### Files in a folder instead

To put things on sticks some other way — a favourite ISO writer, a stick the script can't partition, a copy made on another machine — both scripts write the files to a folder instead, formatting nothing:

```
bash ~/succubi-os/prepare-usb.sh --folder ~/succubi-os-install
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -Folder C:\succubi-os-install
```

The folder gets the installer ISO (built or downloaded, as for a stick), `succubi-os/` (the repo with the age key; `sudo` only to read it, as for a VM) and `personal-secrets/`. The folder can't be inside the repo. Then:

1. Write the ISO to a stick with any tool that writes ISOs: `dd`, GNOME Disks, balenaEtcher, Rufus (in DD mode).
2. Copy `succubi-os/` and `personal-secrets/` to the top of a second stick, FAT32 or exFAT, labelled `NIXCFG`.
3. Boot the first stick with both plugged in, and start the install as from a prepared stick: the install window with the live ISO, `sudo fresh-install` with the repo's minimal one, `sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh` with NixOS's own (the second stick isn't held by the ISO, so a plain mount works).

The label is what the `fresh-install` command and the mount look for; `fresh-install.sh` itself searches every stick whatever its label. `--config-only` (`-ConfigOnly`) refreshes just `succubi-os/` in the folder.

**Tokens from the system being replaced.** The install erases the disk, and with it the tokens that only exist there (a private npm registry's, GitHub's, ...). While the old system still runs, plug the stick in and fill the two files in `NIXCFG`'s `personal-secrets/` folder: `npmrc`, a copy of `~/.npmrc`, and `env`, one `KEY=value` per line (its `README.txt` has where to look for them). The install carries them into the new home, and `secrets init` there encrypts them after the first login ([secrets.md](secrets.md#your-own-secrets-homesecretsnix)). They stay on the stick in plain text until you empty the two files again; `--config-only` keeps what's in them.

## The install window

The live stick starts the desktop itself: the same Hyprland session and caelestia shell an installed machine has, with the browser, the file manager and a terminal. Nothing on the machine is touched, and what's changed there is gone at the next start, so it's also the way to see the system before deciding on it. It wants 8 GB of RAM.

A window comes up at the start (and is in the launcher afterwards, as **Install SuccubiOS**). **Try it first** closes it; **Install** asks, a page at a time, what the terminal installer asks below, and nothing is written to any disk before the summary's last button:

1. **Machine.** The machines in `hosts/`, with the one closest to this computer picked; or a new one, named here, that starts with a copy of that one's settings.
2. **You.** Username, name, time zone and language (type part of either to search), and whether the repo's SSH keys may log in.
3. **Keyboard.** A list of common layouts; picking one switches the session to it, so the passwords are typed on the keyboard they'll be typed on later.
4. **Disk.** The disk to erase, and the passphrase it's encrypted with.
5. **Modules.** Every module that can be left out, with its description, by group. The ones that aren't part of the core are marked: they come after the first login.
6. **Password**, for the user and (the same, unless said otherwise) root.
7. **Summary**, a switch that says the disk may be erased, and the button.

Then it shows the step it's on and how far along the copy is, and at the end offers to restart. If it stops, it says why and shows what was printed. **Try again** is there when the disk was already set up: it carries on from that point with nothing erased or asked again, keeping what was copied (`--resume`, below). **Back to the answers** starts over with other choices; the disk the stopped install was on can be picked again.

The window is a front for the script below: it runs `fresh-install --describe` to learn what there is to choose from and `fresh-install --answers FILE` with what was chosen (`installer/wizard`). On a stick without a `NIXCFG` partition (the ISO written by another tool) it installs the copy of the repo the ISO was built from.

**The core first, the rest after the first login.** An install puts the machine's core on the disk: the modules in `installer/core-modules.nix`, which are the ones needed to boot plus the desktop, the browser and a few small tools — some 14 GiB. From the live stick that's a copy of what the stick holds plus a few small builds particular to the machine (its name, its user, its disk), so it takes minutes and no internet. The other modules picked (Steam, the VM, the heavier apps: `installer/first-boot.nix`) come with the machine's first deploy, which starts by itself a little after the first login, once the machine is online, with no password asked that one time. The bar's update icon shows it ("Finishing the install..."), a notification says when it's done, and until then the popout's Deploy button starts it by hand. `sudo fresh-install --full` installs everything before the first boot instead, as it always did: an hour or more of downloads and builds.

## In a terminal: `fresh-install.sh`

Booted from either stick (the minimal one logs in automatically as `nixos`; on the live one, open a terminal), run:

```
sudo fresh-install
```

That finds the stick's `NIXCFG` partition and runs the `fresh-install.sh` on it (or, on a stick without one, the copy built into the ISO); options go through, e.g. `sudo fresh-install --dry-run`.

**From a stock NixOS ISO** (the one `prepare-usb.sh` downloads without Nix, and `prepare-usb.ps1` always) — best avoided on machines with little RAM: the repo's ISO carries disko and every tool the partitioning uses, while a stock one downloads them into its RAM-backed store at that step (hundreds of MiB, compiler included), and can run out of space there. There's no `fresh-install` command either: mount the stick with the repo and run the script from it. With the repo on a separate stick, that's `sudo mount /dev/sdX1 /mnt && sudo bash /mnt/succubi-os/fresh-install.sh`. With it on a partition of the stick the ISO itself booted from, a plain mount fails with "Can't open blockdev" — the running ISO holds the stick's whole disk — so it has to go through a loop device over the disk, at the partition's offset. The first line does that for whichever partition is labelled `NIXCFG` (both scripts print it at the end, too):

```
sudo bash -c 'p=$(blkid -L NIXCFG); n=${p##*/}; d=$(basename $(readlink -f /sys/class/block/$n/..)); mount -o ro,loop,offset=$((512 * $(cat /sys/class/block/$n/start))) /dev/$d /mnt'
sudo bash /mnt/succubi-os/fresh-install.sh
```

(The script's own search of the sticks, and the `fresh-install` command, do that by themselves.)

Shorter to type, with the machine online: fetch the script from GitHub and let it find the stick by itself. It's the same search, so the copy on the stick (with its edits) is the one installed; only the script comes from `main`, so push first.

```
curl -LO https://raw.githubusercontent.com/hellenast/succubi-os/main/fresh-install.sh
sudo bash fresh-install.sh
```

On a non-US keyboard, `sudo loadkeys <keymap>` first (`br-abnt2` for ABNT2): the ISO's console starts in US, where `/` and `:` are elsewhere.

It asks everything up front and writes nothing to any disk until you type YES:

1. **Network.** Checks it's online, and offers to join a Wi-Fi network if not (through NetworkManager, which the installer ISO has; `nmtui` works too).
2. **The config.** Mounts every USB stick read-only and searches it for this repo, then the other drives if no stick has it. With more than one copy, it shows each one's last commit (or last change) and asks which. The copy goes to RAM, so the stick can come out afterwards.
3. **The machine.** Lists the machines in `hosts/` ([machines.md](machines.md)) and suggests the one matching the hardware it finds (laptop or not, CPU, GPUs) — or sets up a new one from a copy of another. It asks whether this is a laptop, and brings the machine's `cpu`, `vendor` (a laptop's maker), `gpus` and NVIDIA bus IDs in line with the hardware.
4. **Who uses it.** Shows who the machine would be installed for (username, name, time zone and language, from `user.json`) and asks whether that's right: yes by default for a machine already in `hosts/`, no for a new one. On a no it asks for each, checking the time zone and the language against the ones that exist, and they become the machine's own `hosts/<name>/user.json` ([machines.md](machines.md#where-the-settings-are)): only this machine changes, and the shared `user.json` stays as it came. After the install, `succubi-settings` changes all but the username ([machines.md](machines.md#changing-who-uses-a-machine)).
5. **Remote access.** On a machine whose `sshAuthorizedKeys` lists any key (every machine but the desktop, by default: the desktop's key, from the shared `user.json`), it names the keys and asks whether they may log in over SSH, as the user and as root ([modules.md](modules.md), `system/ssh.nix`). Yes by default for a machine already in `hosts/`, which `deploy-laptops` needs; no for a new one, which may be someone else's. No (or `--no-ssh`) sets the machine's own `sshAuthorizedKeys = [ ];`, so it runs no SSH server.
6. **The keyboard.** On a machine with a non-US keyboard (the laptops' ABNT2), it switches the ISO's console to that keymap, so the passwords and passphrase typed next are the ones the installed system expects. (It can't from a graphical ISO's terminal; then it says to switch the desktop's layout by hand.)
7. **The age key.** Checks every key it came across against the one `secrets/secrets.yaml` is encrypted for, and keeps the match. None: it asks for a path, or goes on without the secrets. It also picks up the tokens collected in the stick's `personal-secrets/` folder, and says which it found.
8. **The disk.** Lists every disk with its size, model and current partitions, marks the machine's current `disk`, and asks which to install on. Disks in use, like the live ISO's own stick, can't be picked. The choice becomes the machine's `disk`, as its `/dev/disk/by-id` path.
9. **Hardware.** Runs `nixos-generate-config` for the machine's `hardware-configuration.nix`: written straight away for a new machine or a placeholder (the laptops before their first install), and otherwise, if it differs, after showing the diff and asking.
10. **Modules.** Lists every module in `modules/default.nix` and `modules/home/default.nix`, with its description from [modules.md](modules.md), one group at a time (System, Desktop session, Apps, …) so the list fits on small screens, to toggle by number (`b` goes back a group, Enter moves on), starting from what the machine has. Dependencies follow along (leaving out `gaming/steam` leaves out `gaming/vr` too, for instance), and the core ones — boot, disk, GPU, power, the desktop itself — are always installed. The result goes into the machine's `disabledModules`.
11. **Passwords** for your user and root (the same, by default).
12. **Evaluation.** Evaluates the whole configuration, so a module combination that doesn't work shows up before anything is wiped.

Then a summary, and it asks you to type YES. From there, the only thing left to type is the LUKS passphrase: disko partitions, encrypts and mounts the disk, asking for it twice — pick one you're happy typing on every boot. Then it installs the age key and the system: its core ([above](#the-install-window)), copied from the live stick in minutes or, from the minimal ISO, downloaded (a few GiB, with the caelestia shell and quickshell built from source). With `--full` it's everything at once — several GiB more of downloads plus Millennium and others built from source, so on a laptop allow an hour or more. Nix's status line keeps moving, Alt+F2 opens another console to look around, and on machines with under 16 GB of RAM it builds fewer things at once. Then it sets the passwords, and:

- puts the tokens from the stick, if it had any, in `~/.config/sops/incoming`, readable by you only: `secrets init` after the first login encrypts them and removes the plain copies (every terminal says so until then);
- puts the whole repo in `~/succubi-os`, where `git status` and `git diff` show exactly what it changed (the machine's variables and hardware config, or a whole new machine) — commit or revert as you like. New files are marked for git as to be added, so the first `deploy` builds them too ([deploying.md](deploying.md));
- carries over network connections made in the ISO, and makes the new install the next boot, so a stick left in doesn't boot the ISO again.

It offers to reboot at the end.

**When `nixos-install` fails.** What each attempt printed is kept on the new disk, in `/var/log/fresh-install` (`nixos-install-<n>.log`, and `kernel-<n>.log` for what the kernel reported meanwhile), so it's still there after the reboot. On a failure, the script shows the first error again — on screen it's long gone, behind one more error for every package that needed the failed one — along with the kernel's errors, and tries once more without asking: most failures are a download that stalled, or a build killed for lack of memory, and for that one the next try builds one package at a time. After that it asks. Ctrl+C always asks.

The boot partition gets its own check, since a broken one is a machine that doesn't start. If its filesystem is damaged — the kernel says `FAT-fs ... error` and makes it read-only, and the boot loader's installation fails; or, after an install with no error, `fsck` finds something — the script makes the filesystem again and has `nixos-install` write it again. Nothing is lost, as the boot loader, kernels and initrds are all it ever holds, and nothing is rebuilt. The first time it does this without asking; the summary at the end says it happened. A healthy machine doesn't damage a filesystem minutes after it was made, so take it as a reason to test the memory: boot the stick again and pick **Memtest86+** in its menu, for a few hours.

**A machine with little RAM.** Building the system means evaluating the configuration and compiling a few packages inside the live ISO, which keeps its own files in RAM too: with 4 GB that froze the machine for good, twice. Below 6 GB the script asks whether another machine should build it (or `--build-elsewhere` says so up front). Then it sets up the disk as usual and waits, showing its address; on a machine that has this repo:

```
bash installer/build-for.sh ADDRESS
```

That logs in to the live ISO as `nixos` (give that user a password there first: `passwd`, on another console), fetches the config the installer patched for the machine, builds its system, and copies it into the new disk's store; what the public cache has, the machine being installed downloads by itself. The waiting installer notices and carries on: it only has to put the system in place. For the desktop that's a minute or two of building, since the compiled packages are already there. It can be started early: it waits for the disk to be ready.

`sudo bash fresh-install.sh --help` lists the options: `--dry-run` goes through all of the above and stops before touching any disk (it also works without root on an installed system, to try a change to the repo); `--full` installs every module before the first boot; `--host`, `--disk` and `--age-key` answer those questions up front, and `--no-ssh` the remote access one (no); `--resume` carries on with an install stopped after the disk was set up (in the same live session, no questions or wipe; running the installer from the start instead offers that disk again, to be erased like any other); and a path or git URL instead of searching the sticks.

**With nobody at the keyboard.** `--answers FILE` takes every answer from a JSON file and asks nothing; a question the file has no answer for takes its default, and one that can't (the disk, the passwords) stops the install before anything is erased. It's what the install window runs. The file holds passwords: keep it readable by root only; it's deleted once read.

```json
{
  "host": "hyena-lt-intel",
  "disk": "/dev/nvme0n1",
  "luksPassphrase": "typed at every boot",
  "password": "the user's",
  "user": { "username": "maria", "name": "Maria Silva", "timeZone": "America/Sao_Paulo", "locale": "pt_BR" },
  "keyboard": { "layout": "br", "variant": "", "model": "abnt2", "console": "br-abnt2" },
  "modules": ["gaming/steam.nix", "desktop/flatpak.nix"],
  "ssh": false,
  "reboot": true
}
```

The script's header lists every key (`newHost` for a machine that isn't in `hosts/` yet, `rootPassword`, `ageKey`, `full`, ...). `modules` names the ones wanted among those that can be left out; without it the machine gets what the repo gives it. `--describe` prints, as JSON and without changing anything, what such a file chooses from: the repo's machines and modules, this machine's hardware and disks.

After the first boot, restore `/home` and (if kept) the Windows VM disk and Waydroid's data. For Waydroid, the order matters: run `sudo waydroid init -s GAPPS` first so `/var/lib/waydroid` exists, stop it (`sudo systemctl stop waydroid-container`), then put the backed-up `data` directory into `/var/lib/waydroid/` before starting a session. That's what brings apps and accounts back instead of a blank Android.

### In a virtual machine

No stick needed: the VM gets two ISO files as CD/DVD drives, the installer and a small disc with what `NIXCFG` would hold. From Linux:

```
sudo bash ~/succubi-os/prepare-usb.sh --vm ~/succubi-os-vm
```

and from Windows:

```
powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -VM C:\succubi-os-vm
```

Both put the installer ISO (the live one, or with `--minimal`/`-Minimal` the small one, as for a stick) and `nixcfg.iso` in that folder, and a `personal-secrets/` folder to fill in before making it, if the tokens are wanted. sudo is only for reading the age key (`--no-key` or `--key FILE` don't need it). `nixcfg.iso` holds the key, so it's readable by you only; delete it once the VM is installed. After changing the repo, `--config-only` (`-ConfigOnly`) makes just `nixcfg.iso` again.

The VM needs:

- **UEFI firmware**, since the config boots with systemd-boot: in Hyper-V a generation 2 VM with Secure Boot off; in VirtualBox, Settings → System → Enable EFI; in virt-manager, the OVMF firmware (Customize configuration before install → Overview → Firmware).
- **8 GB of RAM or more**: the live ISO keeps everything in RAM, the desktop included, and the evaluation alone takes 2 GB.
- **A disk of 64 GB or more** (it asks before using a smaller one).
- **Two CD/DVD drives**: the installer ISO first, so the VM boots it, and `nixcfg.iso` second.

Then, with the live ISO, the install window, as on a machine; with the repo's minimal one, `sudo fresh-install`. With NixOS's own, the disc mounts like any other:

```
sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh
```

`fresh-install.sh` searches discs labelled `NIXCFG` along with the sticks, and leaves the CD drives out of the disks it offers to install on. A virtio disk has no `/dev/disk/by-id` link unless the VM gives it a serial number; it says so and uses the `by-path` one.

### Adding the secrets back

Only needed if it installed without the age key:

1. Restore `/var/lib/sops-nix/key.txt` from the backup (or generate a new keypair and re-encrypt — [secrets.md](secrets.md)).
2. Remove `"system/secrets.nix"` and `"network/protonvpn.nix"` from the machine's `disabledModules`, in `~/succubi-os/hosts/<name>/variables.nix`.
3. Deploy ([deploying.md](deploying.md)).

## The manual way

Same result, one step at a time — useful to see or adjust each step, or when the script doesn't fit.

1. Clone the repo in the live environment: `nix-shell -p git --run "git clone <this repo's url> ~/succubi-os"`.
2. Check the machine's `hosts/<name>/variables.nix` ([machines.md](machines.md)): its `disk` against `ls /dev/disk/by-id/`, its `gpus` (and for NVIDIA PRIME, `gpuBusIds`) against `lspci -D`. A laptop's `hardware-configuration.nix` is a placeholder until generated: `nixos-generate-config --show-hardware-config --no-filesystems > ~/succubi-os/hosts/<name>/hardware-configuration.nix`.
3. Partition, LUKS-format, create the btrfs subvolumes and mount everything at `/mnt`, in one step, with the disko version pinned in `flake.lock`:
   ```
   sudo nix run --inputs-from ~/succubi-os disko -- --mode destroy,format,mount --flake ~/succubi-os#<hostname>
   ```
   It asks for the LUKS passphrase twice — pick one you're happy typing on every boot. On a machine with a non-US `consoleKeyMap` (the laptops' `br-abnt2`), run `sudo loadkeys <that keymap>` first: the initrd reads the passphrase with it (`modules/system/base.nix`), and the passwords typed later should match too.
4. If you have the old age key, restore it now so secrets decrypt on first boot: `sudo install -D -m 0400 -o root -g root <age-key-file> /mnt/var/lib/sops-nix/key.txt`. If not, add `"system/secrets.nix"` and `"network/protonvpn.nix"` to the machine's `disabledModules` (what `fresh-install.sh` does too) and add them back after the first boot ([Adding the secrets back](#adding-the-secrets-back)).
5. Install, from a copy of the config without `.git` (what `fresh-install.sh` builds from too: with it, only the files git tracks would be built, and root can be refused a checkout that isn't its own):
   ```
   cp -r ~/succubi-os /tmp/succubi-os && rm -rf /tmp/succubi-os/.git
   sudo nixos-install --root /mnt --flake /tmp/succubi-os#<hostname>
   ```
   It asks for a root password — anything works; it's a fallback console login, not what's used day to day (greetd logs straight into Hyprland).
6. Put the repo in the new home, where `deploy` builds from ([deploying.md](deploying.md)), and hand it to its user:
   ```
   sudo mkdir -p /mnt/home/<user> && sudo cp -r ~/succubi-os /mnt/home/<user>/
   sudo nixos-enter --root /mnt -c 'chown -R <user>: /home/<user> && chmod 700 /home/<user>'
   ```
   A file git doesn't know yet (a new machine's `hosts/<name>/`) needs a `git add` there before the first `deploy`, which builds what git has.
7. Reboot and remove the USB stick. The firmware boots the plaintext ESP, systemd-boot loads the kernel/initrd, and the initrd asks for the LUKS passphrase before anything else starts.
8. Restore the backups, as after the easy way (including the Waydroid order).

No `cryptsetup`/`mkfs`/subvolume/`mount` commands anywhere: `disko.nix` is the single source of truth for the disk layout, the way the variables files are for identity, hardware and preferences.
