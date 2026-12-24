# Moving a machine to a config repo

For a machine installed while the machines' settings lived inside the OS's own repo: it has that repo in `~/succubi-os` (or `~/nixos`), with its own folder in `hosts/`. Its settings now belong in a small repo of their own, `~/.succubi-os`, which has the OS as an input ([machines.md](machines.md)). An update then moves one line of `flake.lock` and never has to merge with what you changed.

A machine with a `~/.succubi-os` already is done: this isn't for it.

Nothing is reinstalled and no file of yours is touched. It's a few commands and a deploy, and until the deploy the machine goes on as before.

**Don't pull `~/succubi-os` first.** The OS's repo no longer has anyone's machines in it, and on a machine whose folder was committed there, a pull takes the folder away. (If that already happened: `git -C ~/succubi-os checkout ORIG_HEAD -- hosts user.json` right after the pull brings it back.)

## 1. Make the config repo

```
mkdir ~/.succubi-os && cd ~/.succubi-os
nix flake init -t github:hellenast/succubi-os
mkdir hosts
cp -r ~/succubi-os/hosts/$(hostname) hosts/
```

The first two lines give it its `flake.nix`, from the OS's template. The last one brings the machine's own folder: its `variables.nix`, its hardware scan and, when the installer was told who uses it, its `user.json`.

If `hosts/$(hostname)/user.json` isn't there, the machine was using the one at the top of the old repo. Bring that one, so the username stays what it is:

```
[ -f hosts/$(hostname)/user.json ] || cp ~/succubi-os/user.json hosts/$(hostname)/
```

Then make it a git repo, which is what `deploy` builds from:

```
git init -b main
git add -A
git -c user.name="$USER" -c user.email="$USER@localhost" commit -m "$(hostname), moved to its own repo"
```

## 2. Deploy from it

```
nixos-rebuild switch --flake ~/.succubi-os# --elevate sudo
```

This once, by hand: a `deploy` from before config repos only knows the old folder. It builds the machine from `~/.succubi-os`, with the latest SuccubiOS, and writes which commit that was to `flake.lock`. Then commit that file, so the repo is whole:

```
cd ~/.succubi-os && git add flake.lock
git -c user.name="$USER" -c user.email="$USER@localhost" commit -m "SuccubiOS, as first deployed"
```

From here on it's `deploy` and the bar's Deploy button again: they build from `~/.succubi-os`, and the button updates the OS by moving that line of `flake.lock`, committing it for you.

## 3. Remove the old repo

Once the machine has restarted fine from the new one:

```
rm -rf ~/succubi-os
```

Anything you had changed in there outside your machine's folder (a module edited by hand, say) is gone with it: `git -C ~/succubi-os status` shows whether there is any, before you remove it.

## Keeping a copy

`~/.succubi-os` only exists on the machine. Its `README.md` has how to push it to a private repo of your own, which is also how a second machine, or this one installed again, gets the same settings ([installing.md](installing.md)).

## Giving the machine another name on the way

The machine's name is its folder's name in `hosts/`. To change it while moving, copy the folder under the new name in step 1, and tell the running system the new name before step 2, so the build picks that one:

```
cp -r ~/succubi-os/hosts/$(hostname) hosts/newname
sudo hostname newname
```

`sudo hostname` only lasts until a restart; the deploy makes it the machine's name for good.

## If something goes wrong

Until step 3, going back is removing the new folder: `rm -rf ~/.succubi-os`, then `nixos-rebuild switch --flake ~/succubi-os# --elevate sudo`, which builds from the old one again. An earlier system is also in the boot menu, as after any deploy ([recovery.md](recovery.md)).
