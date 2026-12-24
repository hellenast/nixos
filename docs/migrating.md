# Moving a machine to a config repo

For a machine installed while the machines' settings lived inside the OS's own repo: it has that repo in `~/succubi-os` (or `~/nixos`), with its own folder in `hosts/`. Its settings now belong in a small repo of their own, `~/.succubi-os`, which has the OS as an input ([machines.md](machines.md)). An update then moves one line of `flake.lock` and never has to merge with what you changed.

A machine with a `~/.succubi-os` already is done: this isn't for it.

Nothing is reinstalled and no file of yours is touched. It's a few commands and a deploy, and until the deploy the machine goes on as before.

## 1. Bring it up to date first

The commands that know about config repos came with an update. Get it, the way the machine always did, with the bar's **Deploy** button or:

```
cd ~/succubi-os && git pull && deploy
```

## 2. Make the config repo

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

## 3. Deploy

```
deploy
```

It builds the machine from `~/.succubi-os` now, with the latest SuccubiOS, and writes which commit that was to `flake.lock`. The system that comes out should be the one you had: `deploy` lists what changed between the two, and it's a short list.

From here on, the bar's Deploy button and `deploy` update the OS by moving that line of `flake.lock`, and commit it in `~/.succubi-os` for you.

## 4. Remove the old repo

Once the machine has restarted fine from the new one:

```
rm -rf ~/succubi-os
```

Anything you had changed in there outside your machine's folder (a module edited by hand, say) is gone with it: `git -C ~/succubi-os status` shows whether there is any, before you remove it.

## Keeping a copy

`~/.succubi-os` only exists on the machine. Its `README.md` has how to push it to a private repo of your own, which is also how a second machine, or this one installed again, gets the same settings ([installing.md](installing.md)).

## Giving the machine another name on the way

The machine's name is its folder's name in `hosts/`. To change it while moving, copy the folder under the new name in step 2, and tell the running system the new name before step 3, so `deploy` builds that one:

```
cp -r ~/succubi-os/hosts/$(hostname) hosts/newname
sudo hostname newname
```

`sudo hostname` only lasts until a restart; the deploy makes it the machine's name for good.

## If something goes wrong

Until step 4, going back is removing the new folder: `rm -rf ~/.succubi-os`, then `deploy`, which builds from `~/succubi-os` again. An earlier system is also in the boot menu, as after any deploy ([recovery.md](recovery.md)).
