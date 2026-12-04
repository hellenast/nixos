{ pkgs, username, ... }:

# Mission Center, a graphical system monitor: CPU (per core), memory, disks,
# network and GPU graphs (usage, video memory, temperature, encode/decode),
# fans, and the apps and processes with what each one is using, which can be
# stopped from there. A libadwaita app like GNOME Calculator, so
# caelestia's GTK theming (home/apps/calculator.nix explains it) colours it
# too. btop stays as the terminal one, behind the dots' sysmon key
# (home/terminal.nix).
#
# Its "Run Additional Setup" button (first start, and About System later)
# can't work on NixOS: it writes a script to /tmp that starts with
# #!/bin/bash, which doesn't exist here ("Error executing
# /tmp/missioncenter-magpie-setup: No such file or directory"), and what
# the script does wouldn't stick anyway: setcap on a binary in the
# read-only store, a rules file in /etc/udev/rules.d. So what it sets up is
# declared below instead, and the button is never needed.
{
  home-manager.users.${username}.home.packages = [ pkgs.mission-center ];

  # Per-process network usage (the Network columns of the Apps page).
  # Mission Center gets it by running `nethogs` from PATH, which may only
  # capture packets as root or with these capabilities. /run/wrappers/bin
  # comes before every other PATH entry, so this wrapper is the one found.
  # The capabilities are the ones the script gives it.
  security.wrappers.nethogs = {
    owner = "root";
    group = "root";
    capabilities = "cap_net_admin,cap_net_raw,cap_dac_read_search,cap_sys_ptrace+pe";
    source = "${pkgs.nethogs}/bin/nethogs";
  };

  # CPU power draw (the CPU page). It comes from the package energy counter
  # in /sys/class/powercap (intel-rapl, which AMD CPUs use too), readable
  # by root alone since 2020: sampled fast enough, it leaks what other
  # programs are computing (the PLATYPUS attack). The script opens every
  # intel-rapl counter to all users; this opens only the package one, the
  # only one Mission Center reads.
  services.udev.extraRules = ''
    SUBSYSTEM=="powercap", KERNEL=="intel-rapl:*", ATTR{name}=="package-*", RUN+="${pkgs.coreutils}/bin/chmod a+r /sys/%p/energy_uj"
  '';

  # The script's third step, `sensors-detect --auto`, looks for hardware
  # monitoring chips and has their kernel modules loaded at boot. Nothing
  # to declare for it: the CPU, GPU, NVMe and RAM sensors load on their
  # own. A board whose fan controller needs a module loaded by hand would
  # get it through boot.kernelModules.
}
