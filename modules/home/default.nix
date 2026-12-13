{ pkgs, lib, username, cursorTheme, cursorSize, ... }:

# The user's home-manager config, entry point. Imported from flake.nix.
# Everything that's user-level only lives under here; features that also
# need system-level config keep both halves together in one NixOS module
# instead (desktop/thunar.nix, gaming/steam.nix, apps/amazfit.nix).
let
  # The cursor theme with a hyprcursor version next to its XCursor one.
  #
  # XCursor themes are bitmaps at a few fixed sizes, and Hyprland scales the
  # nearest one to whatever size a monitor needs, which comes out soft:
  # most of all at fractional scales, and on the desktop's rotated second
  # monitor. A hyprcursor theme is drawn from SVGs, so Hyprland renders each
  # cursor at exactly the size it needs. nixpkgs has no hyprcursor build of
  # Bibata, so it comes from a release of LOSEARDES77/Bibata-Cursor-hyprcursor,
  # which has one for each of Bibata's six variants.
  #
  # Both go in one theme folder: Hyprland finds manifest.hl and hyprcursors/
  # there and uses them, and everything else (GTK, X11 and Electron apps)
  # finds the XCursor files in cursors/ as before. With a cursorTheme from
  # bibata-cursors that isn't one of the six, the theme is plain XCursor.
  hyprcursorHashes = {
    Bibata-Modern-Amber = "sha256-8Y3Og2db2S1OUqLjVQ9XlO2xWjf2UWSRuDOjw80HFMk=";
    Bibata-Modern-Classic = "sha256-62TM34Dva021paPpBLLrfAOXXCZZM0d7IFKzGetwT24=";
    Bibata-Modern-Ice = "sha256-1fgSRHnNOrZ6toVHqiMTpnzY2laoZgSV9fVHu6PS0QI=";
    Bibata-Original-Amber = "sha256-vIZDbU93oVsveSmPA30sEtdpRZcxYfu4RKQoNoWFQsY=";
    Bibata-Original-Classic = "sha256-MYArIbcc7ZFqY+FrOFemJL2NMtQqEUGHeZ5XX2bCohM=";
    Bibata-Original-Ice = "sha256-cb2hNbLIP1Gc59GoV0yFYvmqTZytVR2CNTmDDp8kB8Q=";
  };
  cursorPackage =
    if hyprcursorHashes ? ${cursorTheme} then
      pkgs.runCommand "${lib.toLower cursorTheme}-with-hyprcursor" { } ''
        theme=$out/share/icons/${cursorTheme}
        mkdir -p "$theme"
        cp -r --no-preserve=mode ${pkgs.bibata-cursors}/share/icons/${cursorTheme}/. "$theme"/
        tar -xzf ${pkgs.fetchurl {
          url = "https://github.com/LOSEARDES77/Bibata-Cursor-hyprcursor/releases/download/v1.1/hypr_${cursorTheme}.tar.gz";
          hash = hyprcursorHashes.${cursorTheme};
        }} -C "$theme" ./manifest.hl ./hyprcursors
      ''
    else
      pkgs.bibata-cursors;
in
{
  imports = [
    ./caelestia.nix
    ./hyprland.nix
    ./terminal.nix
    ./secrets.nix
    ./environments.nix

    ./apps/zen.nix
    ./apps/helium.nix
    ./apps/vscodium.nix
    ./apps/vesktop.nix
    ./apps/spotify.nix
    ./apps/spotube.nix
    ./apps/zapzap.nix
    ./apps/beeper.nix
    ./apps/media.nix
    ./apps/qbittorrent.nix
    ./apps/calculator.nix
  ];

  home.username = username;
  home.homeDirectory = "/home/${username}";
  # The home-manager release first used on this machine. Like the system's
  # stateVersion, don't bump it on upgrades.
  home.stateVersion = "26.11";

  # Writes ~/.config/user-dirs.dirs and creates the folders (Pictures,
  # Documents, Downloads, ...). Some apps, caelestia's wallpaper picker
  # included, look up the Pictures folder through this file and fail
  # without it.
  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    # A home-manager extra (not a real XDG dir) that would otherwise create
    # ~/Projects on every activation.
    projects = null;
  };

  # Which app opens which kind of file (~/.config/mimeapps.list). Switched
  # on here; each default is declared by the module of the app that gets it
  # (videos in apps/media.nix, folders in desktop/thunar.nix, ...). Without a
  # declared default, the first installed app that says it can open the type
  # wins, which is how folders ended up opening in VSCodium and text files
  # in the browser.
  xdg.mimeApps.enable = true;

  # Cursor theme, from variables.nix. Bibata, because the dots' default
  # ("sweet-cursors") isn't packaged in nixpkgs. This covers GTK/X11 and icon
  # lookup; Hyprland/hyprcursor get it from hypr-user.lua
  # (home/hyprland.nix). The package has the hyprcursor version too (see
  # cursorPackage above).
  home.pointerCursor = {
    enable = true;
    package = cursorPackage;
    name = cursorTheme;
    size = cursorSize;
    gtk.enable = true;
    x11.enable = true;
  };

  home.packages = with pkgs; [
    cursorPackage      # cursor theme (home.pointerCursor above)
    bitwarden-desktop  # password manager
    rustdesk-flutter   # remote desktop (into this machine or out of it)
    deskflow           # shares this keyboard and mouse with another computer
    tesseract          # OCR: text out of images and scans

    # Microsoft's core fonts (Arial, Times New Roman, Verdana, ...) and
    # Chinese/Japanese/Korean, so documents and pages that ask for them
    # render as intended.
    corefonts
    noto-fonts-cjk-sans

    # Wine prefix manager, for Windows apps and games without a Linux build
    # (Rave, Niflheim, ...). Each app gets its own isolated prefix. The
    # 32-bit graphics and audio support Wine needs is already on for Steam
    # (system/hardware.nix, desktop/audio.nix).
    #
    # removeWarningPopup: upstream only supports its Flatpak, so the nixpkgs
    # build otherwise shows an "Unsupported Environment" dialog on every
    # launch. It's only a warning; this build works fine.
    (bottles.override { removeWarningPopup = true; })
  ];

  # Makes the fonts installed above visible to apps.
  fonts.fontconfig.enable = true;

  # --- Keyboard: ' + c gives ç ---
  # Dead acute + c gives ć by default, on the desktop's US intl layout and
  # the laptops' ABNT2 alike (ABNT2 has its own ç key too). `include "%L"`
  # keeps every other sequence for the locale (á, ã, ü, ...) and overrides
  # just this one. Read by libxkbcommon on both X11 and Wayland.
  #
  # Known gap: Electron apps (VSCodium, Vesktop, Spotify) ignore
  # ~/.XCompose — they use a compose table built in from the standard locale
  # data — so they still give ć. Fixing that would need an input method
  # daemon (ibus/fcitx), which isn't worth it for one key.
  home.file.".XCompose".text = ''
    include "%L"

    <dead_acute> <c> : "ç" U00E7
    <dead_acute> <C> : "Ç" U00C7
  '';

  # Updates flake.lock (nixpkgs, home-manager, caelestia, browsers, ...) and
  # shows what changed. Deliberately doesn't deploy: a bad bump is worth
  # reviewing first, and deploying needs sudo anyway. Flatpaks update on
  # their own (desktop/flatpak.nix, home/apps/spotify.nix).
  home.file.".local/bin/update-flake.sh" = {
    executable = true;
    text = ''
      #!/usr/bin/env bash
      set -euo pipefail
      cd "$HOME/nixos"

      echo "Updating flake inputs..."
      nix flake update

      if [ -d .git ]; then
        echo
        echo "=== flake.lock changes ==="
        git --no-pager diff -- flake.lock || true
      fi

      echo
      echo "Review the changes above, then run: deploy   (see docs/deploying.md)"
    '';
  };
}
