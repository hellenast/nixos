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

- The home folder, **without** what can be downloaded or rebuilt again: the `Downloads` folder, disk images (`~/isos`), caches, installed games and the Wine/Proton builds that run them, Flatpak apps, language toolchains (mise's, rustup's) and npm/cargo download caches, `node_modules` and build folders in projects.
- Game saves and settings are kept: Steam's `userdata`, and every Wine/Proton prefix minus its copy of Windows and `Program Files`.
- The age key (`/var/lib/sops-nix`), the Beeper bridges' and transcriber's data (`/var/lib/beeper-bridges`, `/var/lib/beeper-transcriber`), and Claude's shared memory (`/var/lib/ai-memory`, [ai-memory.md](ai-memory.md)).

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

### The bar's health icon

The shield in the bar, just above the deploy icon, sums up whether this machine is safe to lose: the last backup, the hourly snapshots, each drive's own health report and btrfs's error counters. On a laptop it also shows the battery's health: how much a full charge holds now, as a percentage of what it held new. It's dimmed when all of it is fine, in full colour when something is worth a look, and red when something needs doing. A cloud means a backup is running. Hovering it lists each check and what it found, with two buttons: **Check now** and **Back up now** (no password; both only do what their timers already do).

It turns red when:

- the last backup finished more than 36 hours ago, the last run failed, or the monthly check found damage
- the last snapshot of `/home` is more than two hours old (once the machine has been up that long)
- a drive says it's failing, or an NVMe drive raises a critical warning
- btrfs has counted read, write or checksum errors, or the last scrub found some

It's in full colour, but not red, for a backup that couldn't read some files, a drive past 90% of its rated wear, a battery down to less than 60% of its original capacity, or a machine that has never finished a backup. A machine that isn't signed in to Proton Drive shows backups as "not set up", which doesn't colour the icon.

The checks run every half hour, two minutes after boot, and when a backup starts and ends (`system-health` in `modules/system/disk-health.nix`, which writes `/run/system-health/status.json`). `sudo system-health` runs them by hand.

## Checking it

Once a month the nightly run also checks the repository, since nothing else ever reads it back. restic verifies that every file of every snapshot is still accounted for, and reads a tenth of the stored data (a different, random tenth each time) to compare it with its checksums. That's what notices a bad block on the disk or a file cut short before a restore runs into it.

```
backup check                           # the same check, now
backup restic check --read-data        # read all of it back, not a tenth
```

### When the check fails

A "Backup repository damaged" notification, and a run that ends in failure every night until it's dealt with. Snapshots keep being taken and uploaded meanwhile. `journalctl -u backup` names what's wrong, usually pack files (`data/...`) or the index.

1. Run `backup restic check --read-data` for the full list. An error that appeared out of nowhere is often the disk: look at `journalctl -u smartd` and `sudo btrfs scrub status /` too.
2. Copy the repository aside before repairing anything: `cp -a ~/.local/state/backup/restic-<hostname> ~/restic-before-repair`.
3. For damaged pack files, `backup restic repair packs <the IDs the check listed>` keeps what's still readable in them. Then `backup restic repair index`, then `backup now`: a new snapshot stores again whatever was lost and is still on this disk as files, which is most of it.
4. `backup check` again. If snapshots still point at data that's gone, `backup restic repair snapshots --forget` rewrites them without the files that can't be read anymore.

[restic's troubleshooting page](https://restic.readthedocs.io/en/stable/077_troubleshooting.html) goes through each step. The copy on the Drive may still have an undamaged version of a broken file: its name there is the same as on this disk.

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

## The last few days

Besides the nightly backup, `/home` has a snapshot on the disk itself every hour (`modules/system/snapshots.nix`, snapper): the last 24 hours hour by hour, and one a day for the week before. They're instant to get files from and need no network, but they're on the same disk, so they don't replace the backup.

```
snapper -c home list                                    # the snapshots, numbered, with their dates
ls /home/.snapshots/42/snapshot/hyena/Documents         # browse one: read-only, as it was then
cp -a /home/.snapshots/42/snapshot/hyena/notes.txt ~/notes.restored.txt
snapper -c home status 42..0                            # what changed since snapshot 42 (0 is now)
snapper -c home undochange 42..0 /home/hyena/notes.txt  # put that file back as it was in 42
```

No sudo needed for any of these. `undochange` overwrites the current file, so copying it out first is the safer habit.

Space: a snapshot only costs what changed after it, but something deleted keeps its space until the last snapshot holding it expires, up to a week. To free it now (after deleting a game, say), delete the snapshots: `sudo snapper -c home delete 30-45` (numbers from `snapper -c home list`).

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

- `~/.local/state/backup/` — the repository, the list of its files already on the Drive, and the dates of the last clean-up and the last check. Deleting it starts over with a full backup and a new repository.
- `~/.local/share/proton-drive/` — Proton's session and the repository's password, in a `pass` store with a GPG key of its own. The key has no passphrase, so the nightly run can read it; like the SSH key, it's protected by the disk's encryption. Proton's client would normally use the desktop's keyring, which this desktop doesn't run.
- If the session ever expires, the run fails with "Not signed in": `proton-drive auth login` again.
- `proton-drive` is the full client, for anything else on the Drive too: `proton-drive filesystem list /my-files`, `proton-drive help`.

## Limits

- It's one copy, online. A backup on a second disk at home would make it two.
- The cloud server isn't in it. Once the Beeper bridges move there, their data is backed up only by the copy brought back by hand ([beeper-bridges.md](beeper-bridges.md#moving-over-from-the-desktop)).
- Proton's client is new (0.9 in October 2026) and its commands may still change. If an update breaks the upload, the snapshots on this disk are unaffected and the upload catches up once it's fixed.
- The repository on this disk takes about as much space as the backup itself.
- The monthly check reads the repository on this disk, not the copy on the Drive. Each night's upload compares the two by file name and uploads whatever is missing there, but nothing reads the Drive's files back.
