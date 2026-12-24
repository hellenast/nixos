{ pkgs, ... }:

# Bazaar, a graphical store for Flathub: browse, install, update and
# remove Flatpak apps without a terminal. Needs desktop/flatpak.nix, which
# sets up Flatpak and the Flathub remote.
#
# What it installs is left alone by deploys: nix-flatpak only removes the
# apps it installed itself (uninstallUnmanaged is off). System-wide
# installs update with desktop/flatpak.nix's timers; per-user ones only
# from Bazaar's own update list.
{
  environment.systemPackages = [ pkgs.bazaar ];
}
