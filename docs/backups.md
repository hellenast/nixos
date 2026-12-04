# Backups

`modules/system/backup.nix` backs the machine up to Proton Drive every night at 04:00 (or at the next boot, if it was off).

It works in two steps. [restic](https://restic.net) takes a snapshot of the folders below into a repository on this disk, `~/.local/state/backup/restic-<hostname>`: encrypted, compressed, and storing only what changed since the last one. Then Proton's own command-line client uploads the repository's new files to `Backups/restic-<hostname>` in the Drive. What's on the Drive is therefore a second copy of the repository, not folders you can browse: files come back out through restic.

Why not restic straight to Proton Drive: that needs rclone's Proton backend, which is reverse-engineered, and its logins and uploads kept breaking. Proton's client is the supported way in, and a restic repository suits it: its files never change once written, so each night is "upload what's missing".

## Setting it up

Once per machine, after deploying:

1. Sign in: `proton-drive auth login`. It opens the browser; sign in there with the account whose Drive gets the backups.
2. Run the first backup: `backup now`. It asks for `sudo` and shows the log as it goes. The first one uploads everything (about 3 GB took 11 minutes here); later ones take two or three minutes.
3. **Keep a copy of the repository's password outside this machine**: `backup password` prints it. Put it in Bitwarden. Without it the backup can't be read by anyone, you included, and the only other copy is on the disk the backup exists to replace.

Until step 1 is done on a machine, its nightly run does nothing.

## What's in it

- The home folder, **without** what can be downloaded or rebuilt again: the `Downloads` folder, disk images (`~/isos`), caches, installed games and the Wine/Proton builds that run them, Flatpak apps, `node_modules` and build folders in projects.
- Game saves and settings are kept: Steam's `userdata`, and every Wine/Proton prefix minus its copy of Windows and `Program Files`.
- The age key (`/var/lib/sops-nix`), and the Beeper bridges' and transcriber's data (`/var/lib/beeper-bridges`, `/var/lib/beeper-transcriber`).

**Not in it**: the Windows VM's disk (`/var/lib/libvirt/images`, about 40 GB) and Waydroid's data. To add something, put its path in `paths` at the top of `backup.nix`; to leave something out, add a line to `excludes` there. Both lists say what each entry is.

Anything kept in `Downloads` is not backed up. Move what matters out of it.

Snapshots are kept for a week (one a day), then a month (one a week), then half a year (one a month). Once a week the ones past that are removed, on this disk and on the Drive.

## Looking at it

```
backup snapshots                 # every snapshot, with its date
backup restic ls latest /home/hyena/Documents
backup restic stats              # how much the snapshots hold
journalctl -u backup             # the nightly runs
```

`backup restic <anything>` runs restic on the repository, so everything in [restic's manual](https://restic.readthedocs.io) applies. A run that fails shows a desktop notification.

## Getting files back

```
backup restore ~/Documents/report.odt        # comes back as report.restored.odt, next to the original
backup restore ~/Pictures/Wallpapers         # a folder: Wallpapers.restored
backup restore --from cdee0238 ~/notes.txt   # from an older snapshot (backup snapshots lists them)
backup restore --to /tmp/out ~/.ssh ~/notes.txt
backup restore --in-place ~/Pictures/Wallpapers
```

- By default nothing current is touched: the file or folder comes back as a copy beside the original, with `.restored` in its name (`.restored-2` if that's taken). It works the same when the original is gone.
- `--to FOLDER` puts it in that folder instead, under its own name.
- `--in-place` puts it back where it was. Files that changed since the snapshot are replaced with the backed-up version and missing ones come back; files added since are left alone. There's no undo, so restore a copy first if in doubt.
- Paths can be relative. If a path isn't in the snapshot, it says so; `backup restic find '<name>'` searches every snapshot for it.
- It restores from the repository on this disk, so it works offline and takes seconds.
- Files your user can't write to (the age key, the bridges' data under `/var/lib`) go through `--to` into a folder of yours, then `sudo cp -a` from there.

`backup restic mount /tmp/snapshots` shows every snapshot as a folder to browse instead (Ctrl+C to unmount), and `backup restic restore ...` is restic's own restore, for anything this doesn't cover.

## After losing the disk

On the reinstalled machine (or any Linux machine with `restic` and Proton's client):

1. `proton-drive auth login`.
2. Download the repository: `proton-drive filesystem download /my-files/Backups/restic-<hostname> ~/.local/state/backup` (that creates `~/.local/state/backup/restic-<hostname>`).
3. Restore from it, with the password from Bitwarden when asked:
   ```
   restic -r ~/.local/state/backup/restic-<hostname> restore latest --target /
   ```
   or `--target /tmp/restore` and copy over what's wanted. Files under `/var/lib` need `sudo`.
4. To go on with the same repository, put the password back before the next run: `proton-drive filesystem list /` once (it makes the store), then `echo '<password>' | PASSWORD_STORE_DIR=~/.local/share/proton-drive/password-store GNUPGHOME=~/.local/share/proton-drive/gnupg pass insert -e backup/restic-password` (`nix shell nixpkgs#pass` has `pass`). Without that, the next run makes a new password, which doesn't open the downloaded repository.

A restore of the age key (`/var/lib/sops-nix/key.txt`) is what lets a fresh install decrypt the secrets ([secrets.md](secrets.md)).

## Where things are

- `~/.local/state/backup/` — the repository, the list of its files already on the Drive, and the date of the last clean-up. Deleting it starts over with a full backup and a new repository.
- `~/.local/share/proton-drive/` — Proton's session and the repository's password, in a `pass` store with a GPG key of its own. The key has no passphrase, so the nightly run can read it; like the SSH key, it's protected by the disk's encryption. Proton's client would normally use the desktop's keyring, which this desktop doesn't run.
- If the session ever expires, the run fails with "Not signed in": `proton-drive auth login` again.
- `proton-drive` is the full client, for anything else on the Drive too: `proton-drive filesystem list /my-files`, `proton-drive help`.

## Limits

- It's one copy, online. A backup on a second disk at home would make it two.
- Proton's client is new (0.9 in October 2026) and its commands may still change. If an update breaks the upload, the snapshots on this disk are unaffected and the upload catches up once it's fixed.
- The repository on this disk takes about as much space as the backup itself.
