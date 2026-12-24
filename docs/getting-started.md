# Getting started

Installing SuccubiOS ([installing.md](installing.md)) leaves a machine with a small folder of its own, `~/.succubi-os`: its **config repo**. This page is about that folder: what's in it, how to change the machine through it, and what else it can hold. A machine set up before config repos existed moves to one with [migrating.md](migrating.md).

## What's in it

| File | What it holds |
|---|---|
| `hosts/<name>/variables.nix` | The machine: laptop or desktop, graphics, disk, keyboard, monitors, and the modules it leaves out (`disabledModules`). [machines.md](machines.md) has every setting. |
| `hosts/<name>/user.json` | Who uses it: username, name, time zone, language, the SSH keys let in. |
| `hosts/<name>/hardware-configuration.nix` | What the installer detected. |
| `flake.nix` | Says the machines here are built with SuccubiOS. |
| `flake.lock` | The SuccubiOS commit this machine runs. |

The OS itself isn't there: `flake.nix` names this repo as an input, and `flake.lock` pins the commit. It's a git repository with one commit, made by the installer; committing after that is up to you.

## Changing the machine

Most changes need no file opened: the settings window's **This computer** page changes who uses the machine ([machines.md](machines.md#changing-who-uses-a-machine)), and the bar's Deploy button updates it ([deploying.md](deploying.md)).

For the rest, edit `hosts/<name>/variables.nix` and run `deploy`:

- **A module on or off**: take its line out of `disabledModules`, or add one. [modules.md](modules.md) says what each module is, and which ones need an account or a device of yours first.
- **Monitors, keyboard**: `monitors`, `keyboardLayout` and the rest ([machines.md](machines.md#the-machines-variables)).

`deploy` builds what git knows about, so a new file needs a `git add` first. Then work through [manual-setup.md](manual-setup.md) for what a rebuild can't do on its own (accounts, pairing).

## More than one machine

One config repo can hold all of your machines, a folder each in `hosts/`. Install the next one from a stick that has the repo on it (`prepare-usb.sh` puts `~/.succubi-os` there by default) and pick "a new machine": the installer adds its folder, starting from a copy of one you already have ([installing.md](installing.md)). Push the repo somewhere private of your own (`git remote add origin <url>`, `git push -u origin main`) and each machine's Deploy pulls it before building.

What all of them share goes at the top of the repo instead of in each machine's folder:

- `user.json` — who uses the machines, for every machine without one of its own.
- `variables.nix` — any other setting, over SuccubiOS's defaults (cursor theme, first wallpaper, the browser's spaces, extra folders to back up: this repo's `variables.nix` lists them all).

## Modules, secrets and inputs of your own

- **Modules.** A `modules/default.nix` (and `modules/home/default.nix` for home-manager ones) with an `imports` list, laid out like this repo's, adds your own modules to SuccubiOS's on every machine in the repo. A machine leaves one out by name in `disabledModules`, the same way, and the installer's module picker offers them next to the OS's: the comment above a module's line is its description there, and `# needs: system/secrets.nix` after the line says what it can't be installed without. They get every variable as an argument, like the OS's modules, plus `configInputs` (your flake's inputs) and `configRoot` (the repo's folder).
- **Secrets.** `secrets/secrets.yaml` and `.sops.yaml`, encrypted for an age key of yours ([secrets.md](secrets.md)). A new config has none, so `system/secrets.nix` and what needs it start out left out.
- **Inputs and outputs.** `flake.nix` is yours: add inputs next to `succubi-os`, and merge more outputs into what `lib.mkFlake` returns (a server's configuration, packages).

## Your own wallpapers

They come from a `Wallpapers` folder in your Proton Drive, which every deploy brings to `~/Pictures/Wallpapers`. None come with the OS: without that folder the picker starts empty ([theming.md](theming.md#wallpapers-proton-drive-drive-sync)).

## Working on the OS itself

Changing SuccubiOS (a module, the installer) is done in a clone of this repo, anywhere you like. To build your machine with that clone instead of the commit `flake.lock` pins, say where it is in your config repo's `variables.nix`:

```nix
{ osCheckout = "~/succubi-os"; }
```

`deploy` then builds the OS as it is in that folder, uncommitted changes to tracked files included, and the bar counts the commits made there. Its Deploy button pulls that clone instead of moving `flake.lock`. [deploying.md](deploying.md#checking-a-change-to-the-os) has the checks to run before pushing.
