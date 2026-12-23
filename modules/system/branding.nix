{ pkgs, ... }:

# What the system calls itself: SuccubiOS, with a succubus symbol
# (./branding/succubus.svg) as its logo in place of the NixOS snowflake.
#
# LOGO in /etc/os-release names it, as an icon installed system-wide.
# That's where caelestia-shell gets the distro logo it shows in the bar, the
# dashboard and the lock screen (recoloured to the scheme), and so does
# anything else that reads os-release.
#
# Deliberately not on the boot splash or the LUKS prompt (boot.nix): no
# logo there at all.
let
  # The SVG is black; this is caelestia's "hard" dark primary, so it reads
  # on a dark background in anything that doesn't recolour it.
  accent = "#b4c7ed";

  succubusIcon = pkgs.runCommand "succubus-icon" { } ''
    dir=$out/share/icons/hicolor/scalable/apps
    mkdir -p "$dir"
    sed 's/"#000"/"${accent}"/g' ${./branding/succubus.svg} > "$dir/succubus.svg"
  '';
in
{
  environment.systemPackages = [ succubusIcon ];

  # The name: NAME and PRETTY_NAME in /etc/os-release ("SuccubiOS 26.11
  # (Zokor)"), which is what fastfetch, the boot menu's entries and the
  # console's login banner show. ID stays "nixos": it's what programs
  # check to know how the system works (apps/dev.nix has two that do),
  # and it still works that way.
  system.nixos.distroName = "SuccubiOS";

  # Internal, but it's the only way to change os-release's other fields;
  # it's merged over the defaults, so this replaces LOGO="nix-snowflake"
  # and the links that would send someone with a problem here to NixOS.
  system.nixos.extraOSReleaseArgs = {
    LOGO = "succubus";
    HOME_URL = "https://github.com/hellenast/succubi-os";
    DOCUMENTATION_URL = "https://github.com/hellenast/succubi-os/tree/main/docs";
    BUG_REPORT_URL = "https://github.com/hellenast/succubi-os/issues";
  };
}
