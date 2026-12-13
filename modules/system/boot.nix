{ pkgs, ... }:

let
  # A Plymouth theme in caelestia's "hard" dark scheme colours
  # (~/.local/state/caelestia/scheme.json -> background/primary). The assets
  # (lock icon, password dots, keyboard/capslock indicators, spinner) are
  # catppuccin-plymouth's mocha set, driven by Plymouth's built-in `two-step`
  # plugin; only the .plymouth ini with my colours is new.
  #
  # A static snapshot, not derived from the live scheme: if caelestia's
  # scheme changes, update the hex values below by hand.
  caelestiaPlymouthTheme = pkgs.runCommand "caelestia-hard-plymouth-theme" { } ''
    themeDir=$out/share/plymouth/themes/caelestia-hard
    mkdir -p "$themeDir"
    cp ${pkgs.catppuccin-plymouth.override { variant = "mocha"; }}/share/plymouth/themes/catppuccin-mocha/*.png "$themeDir"/

    cat > "$themeDir"/caelestia-hard.plymouth <<EOF
    [Plymouth Theme]
    Name=caelestia-hard
    Description=Matches caelestia-shell's "hard" dark scheme
    ModuleName=two-step

    [two-step]
    Font=JetBrainsMono Nerd Font 12
    TitleFont=JetBrainsMono Nerd Font 30
    ImageDir=$themeDir
    DialogHorizontalAlignment=.5
    DialogVerticalAlignment=.5
    TitleHorizontalAlignment=.5
    TitleVerticalAlignment=.5
    HorizontalAlignment=.5
    VerticalAlignment=.5
    WatermarkHorizontalAlignment=.5
    WatermarkVerticalAlignment=.5
    Transition=none
    TransitionDuration=0.0
    BackgroundStartColor=0x020305
    BackgroundEndColor=0x020305
    ProgressBarBackgroundColor=0x090b0f
    ProgressBarForegroundColor=0xb4c7ed
    MessageBelowAnimation=true

    [boot-up]
    UseEndAnimation=false

    [shutdown]
    UseEndAnimation=false

    [reboot]
    UseEndAnimation=false
    EOF
  '';
in
{
  # systemd-boot on UEFI. On a legacy-BIOS machine, replace these two lines
  # with:
  #   boot.loader.grub.enable = true;
  #   boot.loader.grub.device = "/dev/sda";
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # At most 10 generations in the boot menu. Each one's kernel and initrd
  # sit on the 512M EFI partition (disko.nix), and the garbage collection's
  # week (nix.nix) is no limit there: a busy week of deploys across kernel
  # updates could fill it, and a full /boot fails the switch halfway. Older
  # generations stay in the store for `nixos-rebuild --rollback` until the
  # collection takes them; they just leave the menu.
  boot.loader.systemd-boot.configurationLimit = 10;

  # No editing the kernel command line from the boot menu (`e`). With it,
  # anyone at the keyboard can boot with `init=/bin/sh` or into an
  # emergency shell as root. Picking an older generation still works; to
  # boot with different parameters, add them in boot.kernelParams and
  # deploy.
  boot.loader.systemd-boot.editor = false;

  # The initrd is systemd-based, which is what lets Plymouth draw the LUKS
  # passphrase prompt (disko.nix): systemd-ask-password talks to Plymouth
  # directly. That's the only kind NixOS has now — the classic scripted
  # initrd, which asked as plain console text before Plymouth started, was
  # removed, and with it the boot.initrd.systemd.enable switch.

  # Themed splash + LUKS unlock screen. No NixOS logo watermark: Plymouth
  # only wires that up for the stock catppuccin theme names, not a custom
  # one. For the splash to render at native resolution from the first frame,
  # the GPU driver is also loaded in the initrd (gpu.nix).
  #
  # The font is the terminal's (kitty, home/terminal.nix), so the unlock
  # screen's text matches what's on the desktop once it's up. The initrd
  # holds this one font file and nothing else, so it's what every line of
  # text uses, the theme's TitleFont included; a family the theme names
  # but the initrd doesn't have falls back to it anyway.
  boot.plymouth = {
    enable = true;
    theme = "caelestia-hard";
    themePackages = [ caelestiaPlymouthTheme ];
    font = "${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono/JetBrainsMonoNerdFont-Regular.ttf";
  };
}
