# When something breaks

What to do when a deploy leaves the machine worse than it was, or it doesn't start at all. For files that were deleted or overwritten, and for a lost disk, see [backups.md](backups.md).

## A deploy that fails

Nothing to undo. `deploy` builds the whole system first and only switches to it once the build worked ([deploying.md](deploying.md)), so a build error leaves the machine exactly as it was. Fix what the error names and deploy again.

To try a change without committing the machine to it: `deploy test` switches now, and the next boot is the old system again.

## A deploy that worked, and broke something

Every deploy is a *generation*: a whole system, kept next to the ones before it. Going back is switching to an earlier one.

```
nixos-rebuild list-generations            # the generations, newest first: date, and the commit each was built from
sudo nixos-rebuild switch --rollback      # the one before the current one, now and at every boot
```

Further back than one:

```
sudo nix-env -p /nix/var/nix/profiles/system --switch-generation 57
sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch
```

- The apps, the desktop's config and everything home-manager writes are part of the system, so they go back with it. Files in the home folder don't: those are what the snapshots are for ([backups.md](backups.md#the-last-few-days)).
- Generations are kept for a week (`modules/system/nix.nix`'s garbage collection), so that's how far back this reaches.
- The repo still has the change that broke things, and the bar's icon now counts it as not deployed. Before the next `deploy`: `git revert <commit>`, or fix it. For a flake input bump, `git checkout <commit before the bump> -- flake.lock` goes back to the old versions alone.

## The machine doesn't reach the desktop

The boot menu shows for five seconds before it starts the newest generation. It lists the last ten, newest first: pick the one before, with the arrow keys and Enter.

Once it's up, that choice was for this boot only. To keep it, `sudo nixos-rebuild switch --rollback` (or the two commands above, for one further back), then sort out the repo as above.

If the desktop is what's broken and the system under it works, Ctrl+Alt+F2 gives a text console to log in on and run the same commands. Ctrl+Alt+F1 goes back.

## Nothing boots

From the install stick ([installing.md](installing.md)), without installing anything. Boot it, then open the disk and enter the installed system:

```
sudo loadkeys br-abnt2        # on an ABNT2 keyboard, so the passphrase is typed as the keys say
sudo cryptsetup open /dev/disk/by-partlabel/disk-main-luks crypted
sudo mount -o subvol=root /dev/mapper/crypted /mnt
sudo mount -o subvol=nix  /dev/mapper/crypted /mnt/nix
sudo mount -o subvol=home /dev/mapper/crypted /mnt/home
sudo mount -o subvol=log  /dev/mapper/crypted /mnt/var/log
sudo mount /dev/disk/by-partlabel/disk-main-ESP /mnt/boot
sudo nixos-enter --root /mnt
```

Those names are the ones `modules/system/disko.nix` gives the partitions and subvolumes, the same on every machine. Inside, it's a root shell in the installed system:

```
nix-env -p /nix/var/nix/profiles/system --list-generations
nix-env -p /nix/var/nix/profiles/system --switch-generation 57
NIXOS_INSTALL_BOOTLOADER=1 /nix/var/nix/profiles/system/bin/switch-to-configuration boot
```

The last line writes the boot menu again, with that generation as the default, and installs the boot loader again with it, for a boot partition that lost its files. Then `exit` and `reboot`.

The same shell is where a forgotten password is set again: `passwd <username>`.

If the disk itself is gone, or won't open: [backups.md](backups.md#after-losing-the-disk).

## Before anything breaks: the disk's header

The encrypted partition starts with a header that holds the key the passphrase unlocks. If those few megabytes are ever overwritten or go bad, the passphrase opens nothing and everything on the disk is lost, however healthy the rest of it is. A copy of the header, made once, is what brings it back:

```
sudo cryptsetup luksHeaderBackup /dev/disk/by-partlabel/disk-main-luks --header-backup-file ~/luks-header-$(hostname).img
```

Keep it somewhere that isn't this disk (Bitwarden takes it as an attachment). It's no use to anyone without the passphrase. Make a new one after changing the passphrase; the old copy would still open the disk with the old one.

To put it back, from the install stick: `sudo cryptsetup luksHeaderRestore /dev/disk/by-partlabel/disk-main-luks --header-backup-file <the file>`.
