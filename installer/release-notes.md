**Pre-alpha.** SuccubiOS as an ISO: the desktop itself (Hyprland with the caelestia shell), running from a USB stick so you can look around before deciding anything, with a window that installs it. Built from @SHORT@.

It has had little use so far: earlier builds were installed in virtual machines and on a real computer, and started from Ventoy on others. Expect rough edges, and read the warning before you install.

## Before you install

- **Installing erases the whole disk you pick.** There is no installing next to another system. Looking around ("Try it first") touches nothing on the computer.
- A 64-bit PC (x86_64) that boots in **UEFI** mode, with **8 GB of RAM** or more to run the live desktop.
- The disk is encrypted, and its passphrase is asked at every start. There is no way to recover it.
- English (United States) is the only language so far.

## Getting the ISO

It is @SIZE@, in @PARTS@ parts, because GitHub takes no file over 2 GiB.

**Windows:** download only `Get-SuccubiOS-ISO.cmd`, put it in a folder with 12 GB free, and double-click it. It downloads the parts, joins them, checks the result and leaves `succubios-live-x86_64-linux.iso` in that folder. Windows may show "Windows protected your PC" first: "More info", then "Run anyway". It has been run on Windows and works; if it fails for you, please open an issue with what the window said.

**Linux or macOS:** download the `.part` files into one folder, then join them:

```
cat succubios-live-x86_64-linux.iso.part* > succubios-live-x86_64-linux.iso
sha256sum succubios-live-x86_64-linux.iso
```

The result has to be `@SHA256@`, the ISO's line in the `.sha256` file (the first after the comment).

## Putting it on a stick

**Ventoy works:** copy the ISO to the Ventoy stick. A tester started an earlier build both in Ventoy's normal mode and in GRUB2 mode (Ctrl+R in Ventoy's menu). The Ventoy partition has to be exFAT or NTFS: the file is over 4 GiB.

Any tool that writes an ISO to a USB stick works too (`dd`, Rufus in DD mode, balenaEtcher, GNOME Disks).

## Installing

The window that opens at the start (also in the launcher, as "Install SuccubiOS") asks for a name for the computer, the user, the keyboard, the disk, the modules and a password, and erases nothing before its summary's last button.

The install copies the core of the system from the stick and needs no internet: a few minutes. The other modules you left on download by themselves after the first login, once the computer is online; the update icon in the bar shows how far that has got.

The computer gets a small config of its own in `~/.succubi-os` (its name, its user, its disk, the modules it leaves out), on the system as it was at @SHORT@. After that, the bar's update icon says when there is something new, and its Deploy button installs it. [`docs/getting-started.md`](https://github.com/hellenast/succubi-os/blob/@SHA@/docs/getting-started.md) is about that folder: changing the machine through it, and adding others.

[`docs/installing.md`](https://github.com/hellenast/succubi-os/blob/@SHA@/docs/installing.md) has the rest, including `prepare-usb.sh` and `prepare-usb.ps1`, which write the stick for you and can put a config you already have on it, for installing a machine again.


## Coming from an older build

A machine installed from an earlier ISO doesn't have to be installed again. What changed is where its settings live: they were inside `~/succubi-os`, a copy of this repo, and are now in `~/.succubi-os`, a small folder of the machine's own that names this repo as its OS. On an older build the bar's Deploy button may stop with an error instead of updating (nothing is changed when it does).

Moving is a few commands in a terminal. No file of yours is touched, and until the deploy in step 3 the machine goes on as before.

### 1. Find your machine's folder

```
hostname
ls ~/succubi-os/hosts
```

- **A folder with the machine's name is there.** Whether it's a name you chose or one of this repo's old machines (`hyena`, `hyena-lt-intel`, `hyena-lt-ryzen-nvidia`), go on to step 2.
- **It isn't there, or `~/succubi-os/user.json` is gone.** The Deploy button fetched the new repo, which no longer has them. These two lines bring back only what's missing, and leave alone anything you changed:

```
[ -d ~/succubi-os/hosts/$(hostname) ] || git -C ~/succubi-os checkout b5938b5 -- hosts/$(hostname)
[ -f ~/succubi-os/user.json ] || git -C ~/succubi-os checkout b5938b5 -- user.json
```

### 2. Make the new folder

```
mkdir ~/.succubi-os && cd ~/.succubi-os
nix flake init -t github:hellenast/succubi-os
mkdir hosts
cp -r ~/succubi-os/hosts/$(hostname) hosts/
[ -f hosts/$(hostname)/user.json ] || cp ~/succubi-os/user.json hosts/$(hostname)/
```

The last line is for a machine whose `user.json` was the one at the top of the old folder: it goes inside the machine's folder now. Either way, what you had changed in it comes along. Check that it names the user you log in as:

```
cat hosts/$(hostname)/user.json
```

**Giving the machine a name of your own** (optional, and worth it on a machine that carries one of this repo's old names): rename its folder and tell the running system, now, before step 3.

```
mv hosts/$(hostname) hosts/my-laptop
sudo hostname my-laptop
```

### 3. Deploy from it

```
git init -b main
git add -A
git -c user.name="$USER" -c user.email="$USER@localhost" commit -m "$(hostname), in a folder of its own"
nixos-rebuild switch --flake ~/.succubi-os# --elevate sudo
git add flake.lock
git -c user.name="$USER" -c user.email="$USER@localhost" commit -m "SuccubiOS, as first deployed"
```

`nixos-rebuild` is typed by hand this once: an older `deploy` only knows the old folder. From here on it's `deploy` and the bar's Deploy button again.

If it stops with `Path 'secrets/secrets.yaml' does not exist`, the machine was set up to read secrets it never had. Open `hosts/<name>/variables.nix`, add these two lines inside `disabledModules = [ ... ]`, and run the `nixos-rebuild` line again:

```
    "system/secrets.nix"
    "network/protonvpn.nix"
```

### 4. Remove the old folder

Restart. Once the machine has come back fine:

```
rm -rf ~/succubi-os
```

**Going back:** the system from before the move stays in the boot menu, as after any deploy, and the old folder is untouched until step 4.

[`docs/migrating.md`](https://github.com/hellenast/succubi-os/blob/@SHA@/docs/migrating.md) has the same steps with more on each.
