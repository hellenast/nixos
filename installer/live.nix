{ config, lib, pkgs, inputs, modulesPath, username, defaultWallpaper, offlineContents, offlineSystems, ... }:

# The install stick's ISO (`nix build .#installer-iso`, which prepare-usb.sh
# writes): this config's own desktop, running from the stick, to look around
# in before deciding to install anything, and a window that installs it
# (./wizard). flake.nix builds it from the same modules as a machine's
# core (core-modules.nix) and live-variables.nix; this file is what makes
# that a live system instead of an installed one.
#
# The install is quick and needs no internet, because what it installs is
# already here: every machine's core system and what the rest is built
# with (offlineContents, worked out in default.nix).
let
  # The live session's wallpaper, and so its colour scheme: the logo
  # (system/branding.nix) on a dark gradient. The machines' own wallpapers
  # come from Proton Drive (system/backup.nix), which a stick can't sign in
  # to.
  wallpaper = pkgs.runCommand "succubios-wallpaper.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    sed 's/"#000"/"#b4c7ed"/g' ${../modules/system/branding/succubus.svg} > logo.svg
    magick -size 3840x2160 radial-gradient:'#1a2440'-'#04060b' \
      \( -background none -density 1800 logo.svg -resize 1100x1100 \) \
      -gravity center -composite -depth 8 $out
  '';

  # The install window. Built on the very shell package the session runs
  # (the one home/caelestia.nix patches), whose components it uses.
  wizard = pkgs.callPackage ./wizard {
    shell = config.home-manager.users.${username}.programs.caelestia.package;
    inherit (config.system.build) freshInstall;
  };
in
{
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-base.nix")
    ./common.nix
  ];

  # Only the file's name; the volume label the ISO finds itself by at boot
  # stays the stock one.
  image.baseName = lib.mkForce "succubios-live-${pkgs.stdenv.hostPlatform.system}";
  isoImage.edition = "live";
  isoImage.appendToMenuLabel = " Live";

  # What an install copies and builds from, next to the live system itself.
  isoImage.storeContents = offlineContents;

  # How fresh-install.sh knows it runs from this stick, and so that the
  # install needs no internet. What the file says is how many store paths
  # the largest of the core systems has: what the install window's
  # progress bar counts the paths landing on the new disk against.
  # The repo this stick was built from: what's installed when no other
  # copy is around (a stick with a NIXCFG partition has a newer one,
  # prepare-usb.sh), so the ISO alone is enough.
  environment.etc."succubios/repo".source = inputs.self.outPath;
  # The commit it was built from. The copy above is a plain folder, without
  # .git: an install from it writes this down, and the new machine's first
  # check for updates makes ~/succubi-os a checkout of GitHub at this commit
  # (succubi-updates, system/nix.nix). Empty for a stick built from a folder
  # that isn't a git checkout.
  environment.etc."succubios/repo-rev".text = lib.removeSuffix "-dirty" (inputs.self.rev or inputs.self.dirtyRev or "");

  environment.etc."succubios/offline-install".source =
    pkgs.runCommand "offline-install" {
      closures = map (system: "${pkgs.closureInfo { rootPaths = [ system ]; }}/store-paths") offlineSystems;
    } ''
      for closure in $closures; do wc -l < "$closure"; done | sort -n | tail -1 > $out
    '';

  # --- Not an installed machine ---

  # system/disko.nix describes the disk of a machine being installed; here
  # the ISO's own filesystems stand. The module stays, for the tools its
  # layout lists (common.nix).
  disko.enableConfig = false;

  # The installer profile turns these on, for an ISO to install plain
  # NixOS from: the options manual (system/base.nix has why not), a copy
  # of nixpkgs as a channel (everything here is a flake), ZFS.
  documentation.nixos.enable = lib.mkForce false;
  system.installer.channel.enable = false;
  boot.supportedFilesystems.zfs = lib.mkForce false;

  # No collecting garbage in a store that's gone at power-off
  # (system/nix.nix).
  nix.gc.automatic = lib.mkForce false;

  # An install must not be put to sleep halfway: no suspend at all, the lid
  # ignored (system/power.nix, a laptop's), and below, none of the shell's
  # idle timeouts.
  systemd.targets.sleep.enable = false;
  systemd.targets.suspend.enable = false;
  services.logind.settings.Login = {
    HandleLidSwitch = lib.mkForce "ignore";
    HandleLidSwitchExternalPower = lib.mkForce "ignore";
  };

  # No password anywhere: the live user has none (sudo is already open,
  # from the installer profile), so polkit's dialogs (NetworkManager,
  # GNOME Disks, ...) would ask for one that doesn't exist.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (subject.isInGroup("wheel")) return polkit.Result.YES;
    });
  '';

  environment.systemPackages = [ wizard ];
  # For building it alone (flake.nix, installerSystems).
  system.build.installWindow = wizard;

  services.getty.helpLine = lib.mkAfter ''

    The desktop is on the first console (Ctrl+Alt+F1). To install from
    here instead:
      sudo fresh-install
  '';

  # --- The session ---
  home-manager.users.${username} = { lib, ... }: {
    # The wallpaper the first start picks (home/hyprland.nix).
    home.file."Pictures/Wallpapers/${defaultWallpaper}".source = wallpaper;

    # The install window, at every start of the session. It's in the
    # launcher too ("Install SuccubiOS"), for after it's been closed.
    xdg.configFile."caelestia/hypr-user.lua".text = lib.mkAfter ''

      -- The live session (installer/live.nix): the install window, which
      -- floats in the middle like a dialog instead of being tiled.
      hl.window_rule({ match = { title = "^Install SuccubiOS$" }, float = true, center = true })
      hl.on("hyprland.start", function()
        hl.exec_cmd("${wizard}/bin/succubi-installer")
      end)
    '';

    # The shell locks the screen after three idle minutes, turns it off
    # after five and suspends after ten: none of that here, where the
    # password is empty and an install may be running.
    home.activation.liveShellNeverIdles = lib.hm.dag.entryAfter [ "seedCaelestiaShellConfig" ] ''
      dest="$HOME/.config/caelestia/shell.json"
      if [ -f "$dest" ]; then
        tmp=$(mktemp "$dest.XXXXXX")
        if ${pkgs.jq}/bin/jq -c '.general.idle.timeouts = []' "$dest" > "$tmp"; then
          $DRY_RUN_CMD mv "$tmp" "$dest"
        fi
        rm -f "$tmp"
      fi
    '';
  };
}
