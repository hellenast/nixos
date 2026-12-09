{ lib, pkgs, isLaptop, cpu, vendor, ... }:

# How the machine sleeps and handles power, from isLaptop in its
# hosts/<name>/variables.nix: the desktop never sleeps on its own; laptops
# suspend, and get battery and power-profile support for the shell; ASUS
# laptops (vendor) also get asusd and a battery charge limit.
{
  config = lib.mkMerge [
    (lib.mkIf (!isLaptop) {
      # Disabling the sleep targets outright blocks every path into them — a
      # stray `systemctl suspend`, the power button, the lid switch — not just
      # the idle timeout. (Idle/lock is handled by caelestia-shell, not
      # hypridle — see home/hyprland.nix.)
      systemd.targets.sleep.enable = false;
      systemd.targets.suspend.enable = false;
      systemd.targets.hibernate.enable = false;
      systemd.targets.hybrid-sleep.enable = false;

      # logind reacts to the lid switch by itself, separately from the targets
      # above, so it needs telling too.
      services.logind.settings.Login = {
        HandleLidSwitch = "ignore";
        HandleLidSwitchExternalPower = "ignore";
        HandleLidSwitchDocked = "ignore";
      };
    })

    (lib.mkIf isLaptop {
      # Closing the lid suspends, unless an external monitor is connected
      # (what logind calls docked). caelestia-shell also suspends after 10
      # idle minutes, and locks before any suspend.
      services.logind.settings.Login = {
        HandleLidSwitch = "suspend";
        HandleLidSwitchExternalPower = "suspend";
        HandleLidSwitchDocked = "ignore";
      };

      # No hibernation: resuming would need the swapfile's offset inside the
      # encrypted btrfs volume (disko.nix), which isn't set up. Disabled
      # outright so nothing tries; the shell's "suspend then hibernate"
      # sees that and suspends instead (and so does the dots' sleep bind,
      # through home/hyprland.nix).
      systemd.targets.hibernate.enable = false;
      systemd.targets.hybrid-sleep.enable = false;
      systemd.targets.suspend-then-hibernate.enable = false;

      # Battery level and charging state, for the shell's bar icon and
      # low-battery warnings.
      services.upower.enable = true;
      # Power saver / balanced / performance profiles, switchable from the
      # shell's dashboard.
      services.power-profiles-daemon.enable = true;
      # Intel's thermal daemon keeps the CPU from overheating or throttling
      # hard under sustained load. Intel CPUs only.
      services.thermald.enable = cpu == "intel";

      # ASUS TUF Gaming A15 FA506NFR (hyena-lt-ryzen-nvidia): suspending
      # froze the machine for good, with a black screen that only holding
      # the power button got out of. The firmware can cut some devices off
      # from power entirely while asleep (PCI "D3cold": the graphics card's
      # slot, the SSD, the USB and audio controllers), and one of them
      # never comes back. With that off they stay in the lighter D3hot,
      # and it sleeps and wakes: 8.5 s in the deepest hardware state on
      # the test, woken by a key. Which device it is wasn't narrowed down;
      # every wrong guess is one more forced power-off.
      #
      # The rule names the model, so it does nothing on any other machine.
      # "change" as well as "add", so a deploy applies it without a reboot.
      # Seen with firmware FA506NFR.304 and kernel 6.18; worth trying
      # without after a firmware update:
      #   echo 1 | sudo tee /sys/bus/pci/devices/*/d3cold_allowed
      #   sudo sh -c 'echo platform > /sys/power/pm_test' && systemctl suspend
      # comes back by itself after 5 seconds if it's fixed (then
      # `echo none` into pm_test), and freezes if it isn't.
      services.udev.extraRules = ''
        ACTION=="add|change", SUBSYSTEM=="pci", ATTR{[dmi/id]product_name}=="ASUS TUF Gaming A15 FA506NFR*", ATTR{d3cold_allowed}="0"
      '';
    })

    # ASUS laptops (vendor = "asus"): asusd, ASUS's own daemon for their
    # platform controls — the Silent / Balanced / Performance fan profiles
    # (through power-profiles-daemon, so the shell's switch drives them),
    # keyboard backlight, and the battery's charge limit. `asusctl` and the
    # ROG Control Center app come with it.
    (lib.mkIf (isLaptop && vendor == "asus") {
      services.asusd.enable = true;

      # Stops charging at 80%: a laptop that lives on its charger keeps much
      # more of its battery's capacity over the years. Set through asusctl
      # once asusd is up, rather than in asusd.ron, whose format changes
      # between asusctl versions; asusd would otherwise restore its own
      # saved limit at every start. For a full charge before a trip:
      # `asusctl battery oneshot` (until the next boot).
      systemd.services.asus-charge-limit = {
        description = "Battery charge limit (asusctl)";
        after = [ "asusd.service" ];
        requires = [ "asusd.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.asusctl}/bin/asusctl battery limit 80";
        };
      };
    })
  ];
}
