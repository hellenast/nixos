{ pkgs, ... }:

# The system's logo: a succubus symbol (./branding/succubus.svg) in place of
# the NixOS snowflake.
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

  # Internal, but it's the only way to change os-release's fields; it's
  # merged over the defaults, so this replaces LOGO="nix-snowflake".
  system.nixos.extraOSReleaseArgs.LOGO = "succubus";
}
