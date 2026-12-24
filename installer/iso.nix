{ lib, pkgs, modulesPath, ... }:

# The install stick's small ISO, text only (`prepare-usb.sh --minimal`):
# NixOS's minimal installer plus the `fresh-install` command (common.nix),
# so installing is booting the stick and running `sudo fresh-install` — no
# partition to mount by hand. It holds nothing of the system it installs,
# which is all downloaded: the one for a machine with too little RAM to run
# the live desktop (live.nix), which is the stick prepare-usb.sh makes
# otherwise.
{
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
    ./common.nix
  ];

  # Only the file's name; the volume label the ISO finds itself by at boot
  # stays the stock one.
  image.baseName = lib.mkForce "succubios-installer-${pkgs.stdenv.hostPlatform.system}";

  services.getty.helpLine = lib.mkAfter ''

    To install one of the machines in the repo on the NIXCFG partition:
      sudo fresh-install
  '';
}
