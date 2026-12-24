# The core: the modules a fresh install puts on the disk before the first
# boot, as paths under modules/. It's the desktop itself (Hyprland, the
# caelestia shell, the terminal, sound, files, a browser), and it's what the
# install stick's live session runs, so the stick already holds it: the
# install copies it from there, without the internet and without compiling
# anything (installer/live.nix).
#
# Everything else a machine has (games, development tools, virtual machines,
# the other apps, backups, ...) is downloaded after the first login, by a
# `deploy` that starts by itself (installer/first-boot.nix). A machine's
# disabledModules still apply: a core module it leaves out stays out.
#
# The first twelve are the ones fresh-install.sh never offers to leave out
# (REQUIRED_MODULES there): keep the two lists in step.
[
  "system/disko.nix"
  "system/boot.nix"
  "system/gpu.nix"
  "system/base.nix"
  "system/nix.nix"
  "system/settings.nix"
  "system/power.nix"
  "desktop/session.nix"
  "desktop/caelestia.nix"
  "home/caelestia.nix"
  "home/hyprland.nix"
  "home/terminal.nix"

  # Not required, but small, and a first boot without them isn't the
  # system yet: its name and logo, Bluetooth, what it does when memory
  # runs out.
  "system/branding.nix"
  "system/hardware.nix"
  "system/memory.nix"

  # Enough of a desktop to look around in and to get online with.
  "desktop/audio.nix"
  "desktop/thunar.nix"
  "desktop/system-monitor.nix"
  "home/apps/zen.nix"
  "home/apps/calculator.nix"
]
