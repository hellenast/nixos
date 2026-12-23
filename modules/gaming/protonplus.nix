{ pkgs, ... }:

# ProtonPlus: downloads and removes the Proton and Wine builds from outside
# Valve (GE-Proton, Proton-CachyOS, ...) for the launchers it finds — see
# docs/gaming.md.
{
  environment.systemPackages = [
    # Steam's go in ~/.local/share/Steam/compatibilitytools.d, where Steam
    # finds them at its next start, and Heroic's in ~/.config/heroic/tools,
    # the folder its own Wine Manager uses. They're the builds their makers
    # publish, which run in the launchers' own environments: none of them
    # is built or pinned here, so neither `deploy` nor the weekly input
    # bump updates one.
    #
    # A libadwaita app, like GNOME Calculator: caelestia's GTK theming
    # gives it the scheme's colours (home/apps/calculator.nix says how).
    pkgs.protonplus
  ];
}
