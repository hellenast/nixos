# Deploying and updating

## Deploying

A machine's system is built from its config repo, `~/.succubi-os` ([getting-started.md](getting-started.md)), with the SuccubiOS commit that repo's `flake.lock` names. The `deploy` command (`modules/system/nix.nix`) builds it, switches to it, and then lists the packages that were added, removed or changed version:

```
deploy              # build and switch to it now
deploy boot         # build, and use it from the next boot
deploy test         # switch now, but boot the old one next time
deploy dry-build    # only show what would be built
```

Run it as your own user. The build runs as you, with no password; only the switch needs root. `deploy` asks for the password itself, right away, before building: `sudo`'s prompt in a terminal, polkit's dialog without one (the bar's icon, below). Then the build runs unattended and the switch follows it; cancelling the prompt builds nothing. Both run the same root half, `deploy-system`, which makes the built system the boot default and switches to it, as `nixos-rebuild` does.

- **`deploy` doesn't update anything**: it builds the config repo as it is, with the OS commit already in `flake.lock`. Moving to the latest SuccubiOS is the bar's Deploy button (below), or `nix flake update succubi-os` in `~/.succubi-os` before a `deploy`.
- **The wallpapers follow Proton Drive**: after switching, `deploy` runs `drive-sync`, which downloads files new or changed in the Drive's Wallpapers folder and removes the ones deleted there ([theming.md](theming.md#wallpapers-proton-drive-drive-sync)). Skipped, with a note, on a machine not signed in to Proton.
- **Only what git has is built**: committed files, plus uncommitted changes to files git already tracks. A new file is left out until it's `git add`ed; `deploy` lists the ones it leaves out. Building from git is what makes the same commits give the same system on every machine.
- The config repo's commit goes into the system: `nixos-version --configuration-revision` shows it, with `-dirty` after it when the build included uncommitted changes. The OS's commit is in `/etc/succubios/os-rev`. The bar's count starts from the two.
- It builds the `nixosConfigurations` entry named after the machine's hostname: its folder in `hosts/` ([machines.md](machines.md)).
- A config repo with no `.git` is built from a copy of the folder, without what `.gitignore` lists or any file holding an age key: what's built goes into the Nix store, which every user can read. If a build that worked updated `flake.lock`, the new one is copied back.
- **Where the OS is worked on** (`osCheckout` in the config repo's `variables.nix`, [getting-started.md](getting-started.md#working-on-the-os-itself)), `deploy` builds the OS as it is in that clone, uncommitted changes to tracked files included, and says so. The config's commit can't be recorded in a system built that way, so `deploy` writes it down instead (`~/.local/state/succubi-updates/deployed`).

By hand, which also works on a machine whose `deploy` is broken:

```
nixos-rebuild switch --flake ~/.succubi-os# --elevate sudo
```

`--elevate sudo` builds as you and only uses `sudo` for the switch. Run as root instead (`sudo nixos-rebuild ...`), git can refuse the repo, which belongs to your user.

After the first deploy on a new machine, log out and back in once: group memberships (`docker`, `libvirtd`, `wheel`, ...) only take effect on the next login.

### What's not deployed yet

Every machine counts the commits it isn't running yet: SuccubiOS's new ones on GitHub, since the commit of the OS the running system was built with, and the ones in its own config repo, made there or pulled, since the commit that system was built from. The bar shows the count as a badge on an icon, the last of the status icons (under the Bluetooth ones); with nothing to deploy, the icon stays, without the badge. Hovering it lists the newest commits, or says "Up to date!", with a **Check now** button that checks GitHub right away instead of waiting for the timer. After a check the popout says when it ran ("Checked at 13:39"), or that it failed. When GitHub can't be reached, it says "Couldn't reach GitHub" instead of "Up to date!", because the count is then only as good as the last fetch.

**Clicking it deploys them**: `deploy-from-bar` pulls the config repo, if it has somewhere to pull from (`succubi-pull`, below), moves `flake.lock` to the latest SuccubiOS (`nix flake update succubi-os`) and commits that ("SuccubiOS abc1234 to def5678"), then runs `deploy`, which asks for the password in polkit's dialog, the same one NetworkManager and GNOME Disks use. The icon is a different one while it runs (two arrows, then a ring that fills: below), and a notification from SuccubiOS, with the system's logo, says how it went; the icon goes back, the buttons come back and "Deployed" is said only once the badge and the list are gone. The output goes to the journal: `journalctl --user -t deploy-from-bar`. A pull that can't go through (local changes that conflict) or a GitHub that can't be reached stops it before anything is built, and the notification says which.

**How far it has got**: while a deploy started from the bar downloads and builds, the icon is a ring, as full as the share of packages that have started, and the popout has a bar, the count ("312 of 1840 packages, 6.2 GiB to download in all") and the package it's on; before that it says "Working out what's needed...", and after, "Switching to the new system..." and "Finishing up...". The settings window's Updates page says the same. `deploy` reads it off Nix as it builds: without a terminal Nix first says how many packages it will build and fetch, and how big the download is, then names each one as it starts. It writes that to `~/.local/state/succubi-updates/progress.json`, at most once a second, which the shell watches. The count is of packages, not of bytes, so one big download holds it still for a while; the name under it says which. A `deploy` in a terminal has Nix's own status line and writes none of this. A new machine's first deploy, which brings everything beyond the core ([installing.md](installing.md)), is where it matters most.

**Files on Proton Drive count too**: the same check asks Proton Drive what `drive-sync` would do ([theming.md](theming.md#wallpapers-proton-drive-drive-sync)), without downloading anything. Wallpapers added, changed or deleted in the Drive's Wallpapers folder add to the badge, and the popout says how many. With only those waiting (no commit to deploy), Deploy just brings them down: no rebuild, no password.

- `succubi-updates` (`modules/system/nix.nix`) counts them: every two hours from a user timer (it fetches from GitHub first), and at the end of each `deploy`, which waits for the count: when the prompt comes back, the badge is already gone. **Check now**, or `systemctl --user start succubi-updates`, counts now.
- The OS's commits are counted in a copy of this repo's history kept for that, commits only (a few MiB, `~/.local/state/succubi-updates/os.git`), which the first check that reaches GitHub makes. Where the OS is worked on (`osCheckout`), they're counted in that clone instead, so commits made there and not pushed count too, and Deploy pulls the clone and leaves `flake.lock` alone.
- It counts from what the running system was built from, so booting an older generation or deploying another way counts right too. An install builds from a copy without `.git`, so its first system names no commit: `fresh-install.sh` writes down the one it installed in the same place `deploy` does (`~/.local/state/succubi-updates/deployed`), and the count starts there until the first `deploy`.
- Uncommitted changes aren't counted, only commits. When the running system was built with some, the popout says "Running uncommitted changes".
- The icon is a patch to the shell (`modules/home/caelestia.nix`, its QML in `modules/home/caelestia-succubi-updates/`), not a `statusIcons` entry in shell.json, so machines with an existing shell.json get it too.

The shell's settings window has all of this on its **Updates** page (under System), with the same two buttons, **Check now** and **Deploy**: the whole list of commits waiting, the wallpaper changes, and what the computer runs now (the commit of SuccubiOS, of its own config when the system names one, NixOS's version, and when it was last deployed, as which generation). The page is a patch to the shell (`modules/home/caelestia.nix`, its QML in `modules/home/caelestia-succubi-updates/`), which had a "Page under construction" there; the Plugins page, another of those, is taken out.

### When a repo's history is rewritten

Rewording or squashing commits that were already pushed (and force-pushing them) leaves every clone with the old commits, and a plain `git pull --ff-only` then refuses for good. The Deploy button pulls with `succubi-pull` instead (`modules/system/nix.nix`), which also works by hand (`succubi-pull`, or `succubi-pull <folder>` for another clone):

- Behind its remote: a fast-forward, as usual.
- Both sides moved: the local commits are rebased onto the remote's. Commits whose changes are already there are dropped, which after a rewrite is every old copy, and commits that exist only on that machine are kept on top. Uncommitted changes are stashed and put back. So are the files git only knows as to be added, which would otherwise stop the stash.
- A conflict: the rebase is undone, nothing changes, and it says so; `git rebase origin/main` in the folder sorts it out by hand.

The bar's count copes too: when the running system's commit is gone from the history after a rewrite, the commit with the same files stands in for it, and commits that were only reworded don't show as not deployed.

### Machines from before config repos

A machine installed when its settings still lived in this repo has a clone of it, with its machine inside, as `~/succubi-os` (or `~/nixos`, the repo's first name). Every command here looks in `~/.succubi-os` first and in those two when it doesn't exist (`modules/system/repo-dir.nix`), so such a machine goes on working as it is, up to the last commit of this repo that still had its folder. [migrating.md](migrating.md) moves it to a config repo, which is what brings it up to date again.

## Checking a change to the OS

This part is for work on SuccubiOS itself, in a clone of this repo ([getting-started.md](getting-started.md#working-on-the-os-itself)); the commands below are run in that clone.

`deploy` only builds the machine it runs on. Whether a change still works for everyone else's is checked on GitHub at every push to main and on every pull request (`.github/workflows/check.yml`, the "Check" run on the commit), on the example machines: `hosts/example` (a desktop with AMD graphics and the modules a new machine starts with), `example-laptop-intel`, `example-laptop-nvidia`, and `example-everything`, the desktop with every module on. A red cross on a commit names the machine and the step that failed. It runs these jobs:

- **Evaluate every machine** (a few minutes): works out each machine's whole system without building any of it, which catches a typo, a missing file or option, a package that no longer exists, a failed assertion.
- **Build \<machine\>** (one per machine, side by side, so one failure doesn't hide another's): builds the whole system, as `deploy` would. This catches a package that no longer compiles and the repo's patches that no longer apply after an update (the `--replace-fail` patches fail the build on purpose when upstream changes the line they patch). Each job first clears the runner's preinstalled toolchains to make room ([nothing-but-nix](https://github.com/wimpysworld/nothing-but-nix): about 115-120 GiB for the store, against the 14 GB GitHub promises), and its summary says how big the system came out (with every module on, about 35 GiB). Almost everything downloads from cache.nixos.org; unfree packages and this repo's own build there.
- **Boot the desktop in a VM**: the boot test below.
- **Test the scripts** (a minute or two): the scripts' tests below, and how much of the scripts they cover, the test of the links Millennium is loaded through (`tests/millennium-links.nix`), the one of what's written into Zen's profile (`tests/zen-spaces.nix`), and the one of a new machine's first deploy (`tests/first-boot.nix`: the step that finishes an install starts it, and it has to get to its end though that end removes the step).
- **Evaluate random machines** (a few minutes): the random machines below.
- **Mutation-test the scripts** (about a quarter of an hour): a sample of the mutation tests below.

What a build job has to build itself (this repo's own and patched packages, and the configuration's units and files: everything cache.nixos.org doesn't have) is kept between runs, per machine, so a run only builds what its commit changed (`.github/scripts/nix-built-cache.sh`). The first run after a bump of the inputs builds most of it again.

The same checks for one machine, here, before pushing. The evaluation (about ten seconds):

```
nix eval --raw .#nixosConfigurations.example-laptop-nvidia.config.system.build.toplevel.drvPath
```

It prints a `/nix/store/...drv` path when all is well, and the error otherwise. The build, without switching to it (`example-everything` downloads a lot the first time):

```
nix build --no-link .#nixosConfigurations.example-everything.config.system.build.toplevel
```

Files not yet added to git aren't seen by either: `git add` them first.

### The boot test

`tests/desktop-boot.nix` boots the example desktop with every module on (`example-everything`) in a VM and checks that it gets all the way to the desktop: the system reaches its graphical target, greetd logs in and starts Hyprland, the caelestia shell starts and is still running a minute later, and no systemd unit failed, the system's or the user's. It takes a screenshot of the desktop at the end. A bump can build fine and still leave a black screen (a service that no longer starts, Hyprland refusing the config, the shell crashing at startup); this is what catches that.

The VM boots the same modules a machine with everything on is built from, with only what a VM can't have swapped out: the real disk (disko's LUKS and btrfs layout), the boot splash, and the age key. A real machine's secrets are in its config repo, encrypted for its owner's key; here they're made-up ones under the same names (`tests/secrets/secrets.yaml`, encrypted for a test-only key that's public on purpose, `tests/secrets/test-age-key.txt`), and the services that read them start as usual. A new sops secret in a module needs a stub there too; the test says so if one is missing. The VM has no internet, and the units that can't work in it are listed in the test's `allowed_failures`, each with the reason: smartd (a virtual disk has no SMART data), NixVirt (the Windows VM's definition wants the macro pad's USB receiver plugged in) and the two Flatpak installs (no Flathub without internet). Anything else that fails fails the test.

To run it here (it needs KVM; the first run builds that whole system, later ones only what changed; the test itself takes about two and a half minutes):

```
nix build .#checks.x86_64-linux.desktop-boot -L
```

`-L` shows the VM's console and the test's steps as they go. When it passes, `result/` has the screenshot (`desktop.png`). When it fails, the log ends with what was wrong: the failed units, with their journal, or the step that timed out. To get the screenshots of a failed run too, build the test's driver and run it directly, as GitHub does:

```
nix build .#checks.x86_64-linux.desktop-boot.driver -o /tmp/boot-test
mkdir -p /tmp/boot-test-output
/tmp/boot-test/bin/nixos-test-driver --output_directory /tmp/boot-test-output
```

On GitHub, the screenshots are an artifact of the run ("desktop-boot-screenshots", at the bottom of the run's page), whether it passed or not.

### The scripts' tests

`tests/scripts/*.bats` test the scripts that are easy to break and awkward to try by hand: `fresh-install.sh`'s functions (which files hold an age key, the file modes it restores, what it does with a `.git` that points elsewhere, the key it picks, its options, the edits it makes to a machine's `variables.nix`, and the module picker: the dependencies it follows, a config repo's own modules, and the `disabledModules` it writes), the installer as a whole on a made-up machine (under Coverage, below), and `deploy`, `succubi-updates`, `succubi-pull`, `deploy-from-bar`, `steam-gamemode` (the watcher that turns GameMode on for Steam's games, with a made-up process table) and `succubi-settings` (every value it takes or refuses, and the `user.json` it writes) as the example machine's system has them, and `prepare-usb.sh --folder` (what it writes for `NIXCFG`, and what it does with a copy of the repo under its old name, `nixos/`). Each test runs in a folder of its own, with a made-up repo in a made-up home folder and stand-ins for everything a script would change or reach: `nix`, the password prompt and the root half, GitHub (a bare repo next to it), Proton Drive, the notifications. Nothing is built, switched or asked a password, so it takes seconds.

To run them here:

```
nix build .#checks.x86_64-linux.scripts -L
```

Each test prints a line, `ok` or `not ok` with what it expected. A script's new behaviour gets a test in the file named after it; `tests/scripts/helpers.bash` explains the stand-ins. The module picker's tests (`fresh-install-modules.bats`) run on the repo's own module lists and machines, so they also fail when those stop agreeing with each other: a module in `modules/default.nix` that `docs/modules.md` doesn't describe, a rule in the installer (`REQUIRED_MODULES`, `MODULE_NEEDS`) naming a module that's gone, a machine whose `disabledModules` leaves out something another of its modules needs.

#### Coverage

Which lines of those scripts the tests reach:

```
nix build .#scripts-coverage -L
xdg-open result/index.html
```

It runs the same tests with bash writing down every command it runs (`tests/coverage.sh`), and `tests/coverage.py` turns that into the report: each script's source with the lines that ran in green and the ones that never did in red, a table of its functions with the least covered first, and `summary.md` with the totals and the functions no test runs. GitHub makes it on every run: the summary is on the run's page, and the whole report is its `scripts-coverage` artifact.

Every line of the five scripts is run by some test, and GitHub's summary shows it if that stops being so. What the number doesn't say: a line that ran isn't a line whose every outcome was tried (`a || b` counts once `a` has run), and the installer's lines ran against a made-up machine, not a real one.

That machine is `tests/scripts/system.bash` and `fakes.bash`: a folder standing in for `/proc`, `/sys` and `/dev/disk`, a table of disks and one of mounts, and stand-ins for every command the installer runs (`lsblk`, `mount`, `nix`, disko, `nixos-install`, `chpasswd`, `reboot`, ...), each of which writes down how it was called and can be told to fail. The installer runs there as a copy with those fixed paths redirected, and nothing else changed. So the tests say that it asks the right questions in the right order, runs the right commands with the right arguments, and does the right thing when one of them fails: a second `nixos-install` after the first one's error, a boot partition made again, `--resume`. `fresh-install-run.bats` runs it whole, from the first check to the reboot, and `fresh-install-unattended.bats` as the live stick's install window runs it: `--describe`, `--answers`, the core install and an install with no network.

`tests/offline-install.sh` is a check of another kind, for the live stick: that what the ISO holds is enough to install a machine it has never seen (another user, disk, keyboard and hardware scan) with no network. It follows the derivations such an install builds down to what's on the ISO and names anything that would be a download. It builds everything the ISO holds, so it isn't part of the checks above: the workflow that publishes the ISO runs it first (`.github/workflows/release-iso.yml`), and `bash tests/offline-install.sh` does here.

Not covered: the root half's actual switch, and whether the real disko, `nixos-install` and firmware do what the installer expects of them, which only a real install shows (the boot test covers the system it installs).

#### Mutation tests

Coverage says a line ran, not that a test would notice it doing something else. The mutation tests check that: they change the scripts a little, one change at a time (`==` to `!=`, `&&` to `||`, a condition negated, a `<` to `<=`, a command left out), and run the tests that reach the changed line against each changed copy, a mutant. A test failing means the tests check what that line does; all of them passing means the mutant survived.

```
tests/mutation.sh              # a sample of 100 mutants, a new seed each time
tests/mutation.sh -n 300       # a bigger one
tests/mutation.sh -s SEED      # the sample a run with that seed tried
tests/mutation.sh -o '^deploy:'   # every mutant of one script, or of some lines (--help)
tests/mutation.sh --all        # all of them: a few hours
tests/mutation.sh -j 6         # six mutants at a time, not a quarter of the cores
```

The report is `result-mutation/summary.md`: the share of mutants killed, by script and by kind of change, and every survivor with the line it changed. A survivor is one of two things: a change that makes no difference (`set -o pipefail` left out of a script whose pipelines don't fail), or a line whose purpose no test checks (a message nobody reads back, a boundary no test sits on). The second kind is what to write a test for; then `-o` with that line shows it killed.

It runs as a Nix build, like the tests: a mutant is the installer with a line changed, and in the build's sandbox whatever that line now does with `rm` or `chmod` reaches nothing of this machine's. Only code is changed, not what's inside quotes (messages, the awk and sed programs) or here-documents.

GitHub tries 150 mutants on every run, a different sample each time (the run's number is the seed), so over the runs all of them come up: the score and the survivors are on the run's summary page, and the report is its `scripts-mutation` artifact. Like the coverage, a number to read: survivors don't fail the run.

### The linters

Two linters read every `.nix` file (`tests/lint.nix`): deadnix, for what's declared and never used (an argument in a module's header, a `let` binding an edit left behind), and statix, for code Nix has a plainer way to write. Nothing is evaluated or built, so it takes seconds:

```
nix build .#checks.x86_64-linux.lint -L
```

It prints each finding with its file and line. `statix.toml` turns two of statix's checks off, with the reason for each, and both leave out the `hardware-configuration.nix` files, which `nixos-generate-config` writes. Neither reformats anything: the files stay laid out as typed. GitHub runs it in the same job as the scripts' tests.

### Random machines

The example machines only ever try a few selections of modules, and the installer's picker allows any other. `tests/random-machine.sh` makes up machines the way the installer sets up a new one (through its own functions), each in a config repo of its own made from the template: it starts from one of the example machines' settings, picks the hardware at random (laptop or not, CPU, GPUs, with or without the age key), tosses a coin for every module the picker offers, keeping the picker's dependencies, and evaluates the whole system, as the installer does before it wipes a disk. Every module is on in about half of the machines and off in the other half, next to a different set of others each time, so over the runs each one gets tried with and without each of the others. It catches a module that only evaluates with another one on, or only on a laptop, or only with the secrets there. Nothing is built: a machine takes about half a minute.

```
tests/random-machine.sh          # four machines
tests/random-machine.sh -n 20    # twenty
tests/random-machine.sh 2003     # the machine with seed 2003, again
```

Each machine is named by its seed, and the same seed makes the same machine as long as the repo's modules and machines haven't changed. One that doesn't evaluate prints the end of the error, its `variables.nix` and the command that makes it again; on GitHub, when one fails, the run's machines (each one's `variables.nix` and evaluation log) are an artifact of the run ("random-machines"). The fix is usually one of two: make the module work without the other (an `or` default, a `lib.mkIf`), or, when it can't, say that it needs it, in `MODULE_NEEDS` in `fresh-install.sh` and next to its line in `modules/default.nix`.

## Flake input bumps

Every Monday (`.github/workflows/update-flake.yml`, also by hand from the Actions page: "Update flake inputs" > "Run workflow"), GitHub runs `nix flake update` and, if anything moved, runs all of the checks above on the new `flake.lock`: every machine's build and the boot test. Then it opens a pull request named "Bump flake inputs", or updates last week's if it's still open. Its description lists every input that moved, from which commit and date to which (with a link to the changes on GitHub), and how each check went, with a link to the run. Its commit has a check, "Flake update: build + boot test", green or red.

The checks run before the pull request exists, in the same run, rather than on the pull request: a pull request opened by a workflow doesn't start other workflows, so "Check" wouldn't run on it by itself. This way needs no personal access token in the repo.

**A green pull request** is safe to merge: every example machine's system builds, and the desktop boots to the shell. Merging it is what gives every machine out there the new versions, at its next Deploy. Merging also runs "Check" again on main.

**A red one** (its title ends in "(checks failed)") means the bump breaks something: don't merge it as it is. The description says which check failed; its log has the error, and for the boot test the screenshots show where it stopped. Usually it's one of:

- A package that doesn't build on the new nixpkgs (an upstream problem; often fixed within days), or a patch here whose line upstream changed (`--replace-fail`, "pattern doesn't match"): the patch needs redoing against the new source.
- An option that was renamed or removed: the evaluation's error names it.
- In the boot test: a unit that fails, or the shell not starting. The log lists the failed units with their journal.

Fix it on main (an update to one input on its own is `nix flake update <input>` in the clone, then `deploy` on a machine built from it, to try it). Next Monday's run starts from main again and replaces the pull request's branch, so fixes made on the branch itself would be lost. Or just wait: when it's upstream's problem, a later bump usually goes green by itself. "Run workflow" on the Actions page runs a new bump right away.

Two settings on GitHub make this work (Settings > Actions > General): **"Allow GitHub Actions to create and approve pull requests"** must be on, or the run fails at opening the pull request. And GitHub turns off scheduled workflows after 60 days without a commit to the repo; the "Update flake inputs" page then has an "Enable workflow" button.

## Staying updated

**Flatpaks update themselves** via nix-flatpak's timers — no action needed:
- System-wide apps (Sober, Amazfish): daily, plus a catch-up on every boot except with `lowMemory`, where the daily run (which catches up at boot after a missed midnight) is all (`modules/desktop/flatpak.nix`). Sober refuses to launch on a stale build, hence the frequency.

**Everything else** (nixpkgs, home-manager, caelestia-shell/cli, browsers, NixVirt, ...) is pinned by SuccubiOS: a machine runs the versions the OS commit in its `flake.lock` was tested with, and gets newer ones when the bar's Deploy moves it to a newer commit. In this repo they move once a week: every Monday GitHub opens a pull request with the bump, already built and boot-tested ([Flake input bumps](#flake-input-bumps)). By hand, `update-flake.sh` (installed to `~/.local/bin`) moves a machine's `flake.lock` to the latest SuccubiOS and shows the diff, without deploying: run `deploy` afterwards.

**Manually pinned sources** move only when their rev/hash is edited by hand, after reading the new version — `nix flake update` leaves them alone, because the rev is in the `.nix` file itself rather than only in `flake.lock`:

- Millennium (`flake.nix`, the `millennium-package` input's URL) and the Steam Material theme (`modules/gaming/steam.nix`)
- CaelestiaZen (`modules/home/apps/zen.nix`)
- Spotube 6 (`modules/home/apps/spotube.nix`)
- the macro pad's configurator (`modules/desktop/macropad/package.nix`)
- PipeWire Soundpad (`modules/desktop/soundpad/package.nix`)
- `huami-token` (`modules/apps/amazfit.nix`)

**VSCodium extensions** update themselves inside VSCodium; the versions in nixpkgs are only what a new install starts with (`modules/home/apps/vscodium.nix`).

**Firmware**: `fwupdmgr refresh && fwupdmgr update`, by hand (`modules/system/hardware.nix`).

Old generations are garbage-collected daily, keeping a week's worth, and once a week identical files in the store are linked to one copy (`modules/system/nix.nix`).

**Disk checks** run by themselves too (`modules/system/disk-health.nix`): a btrfs scrub once a month, and smartd watching the drive all the time. Neither needs anything unless it reports a problem: `sudo btrfs scrub status /` shows the last scrub, `journalctl -u smartd` what the drive said.
