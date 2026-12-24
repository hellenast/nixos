# This machine's config

This folder (`~/.succubi-os`) says what this machine is: its hardware, who uses it, and which parts of SuccubiOS it has. The OS itself isn't here. It comes from [hellenast/succubi-os](https://github.com/hellenast/succubi-os), at the commit `flake.lock` names.

Most of the time you never open this folder: the settings window changes it, and the bar's Deploy button updates the machine.

## What's in it

| File | What it holds |
|---|---|
| `hosts/<name>/variables.nix` | The machine: laptop or desktop, graphics, disk, keyboard, monitors, and the modules it leaves out (`disabledModules`). |
| `hosts/<name>/user.json` | Who uses it: username, name, time zone, language. |
| `hosts/<name>/hardware-configuration.nix` | What the installer detected. Don't edit it by hand. |
| `flake.nix` | Says the machines here are built with SuccubiOS. |
| `flake.lock` | The SuccubiOS commit this machine runs. |

You can also add a `modules/` folder with NixOS modules of your own (`modules/default.nix`, and `modules/home/default.nix` for home-manager ones), and a `variables.nix` or `user.json` at the top for settings every machine here shares.

## Changing the machine

1. Edit a file here, for example take a module out of `disabledModules` to install it. The modules are listed in the OS's [docs/modules.md](https://github.com/hellenast/succubi-os/blob/main/docs/modules.md).
2. Run `deploy` in a terminal.

It's a git repository, and `deploy` builds what git knows about: a new file needs a `git add` first. Committing is up to you; the bar shows commits that aren't deployed yet.

## Updating

The bar's update icon counts the new commits of SuccubiOS. Its Deploy button moves `flake.lock` to the latest one, commits that, and builds.

## Keeping a copy

Nothing here is secret, but it is yours: push it to a private repository of your own (`git remote add origin <url>`, `git push -u origin main`) and a reinstall can start from it. Put the folder on the install stick's `NIXCFG` partition and the installer finds it.
