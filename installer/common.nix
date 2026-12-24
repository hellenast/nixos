{ pkgs, inputs, ... }:

# What both of the install stick's ISOs have (iso.nix, live.nix): the
# `fresh-install` command, which carries the OS it installs, and everything
# partitioning takes. Nothing of anyone's machine is baked in: a config repo and its
# age key come on the stick's NIXCFG partition, when there are any, and a
# machine without them gets a new config repo (templates/config).
let
  # disko as fresh-install.sh runs it (`nix run .#disko`, built from this
  # flake's nixpkgs, the same as the ISOs'), plus everything its
  # partitioning script uses: the layout's own list (disko reports it —
  # including a cryptsetup wrapper it builds), and what wiping the old disk
  # takes. With all of it on the ISO, the partitioning step downloads and
  # builds nothing: into a live ISO's RAM-backed store, disko's download
  # (hundreds of MiB, plus a compiler) is what ran out of space.
  anyMachine = builtins.head (builtins.attrValues inputs.self.nixosConfigurations);
  diskoTools = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.disko ]
    ++ anyMachine.config.disko.devices._packages pkgs
    ++ (with pkgs; [ util-linux e2fsprogs mdadm lvm2 bash jq gnused gawk coreutils-full ])
    # What building the script itself takes: it's a plain text file, but
    # nixpkgs' script writer lists a binary-wrapper hook as a build tool,
    # and that brings a C compiler along. On the stick, it costs RAM nothing.
    ++ [ pkgs.stdenvNoCC ] ++ anyMachine.config.system.build.destroyFormatMount.nativeBuildInputs;

  # The installer and the OS it installs, as they were when the ISO was
  # built (flake.nix's `fresh-install` package).
  freshInstall = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.fresh-install;
in
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # The live system keeps everything in RAM and has no swap, while
  # evaluating the configuration takes about 2 GB more: on a laptop with
  # little RAM that crawls for hours instead of failing. Compressed swap in
  # RAM gives it room (fresh-install.sh adds the same on stock ISOs).
  zramSwap.enable = true;

  environment.systemPackages = [
    freshInstall
    pkgs.age   # age-keygen, to check the age key without downloading it
    pkgs.rsync # copying the repo around
    pkgs.jq    # fresh-install.sh's --describe and --answers, which the install window uses
    pkgs.git   # the new machine's config is a git repo from the start
  ];

  # The OS these ISOs install: the repo they were built from, to look at.
  # (The installer has its own way to it, in the package.)
  environment.etc."succubios/repo".source = inputs.self.outPath;

  # On the ISO, not installed: as installed packages, the disko wrapper's
  # bin/cryptsetup lost to the ISO's own cryptsetup when the system's
  # packages were merged, nothing referenced the wrapper anymore, and it
  # was left out of the image — so disko built it again, with a compiler.
  system.extraDependencies = diskoTools;

  # For the install window and anything else that starts it (live.nix).
  system.build.freshInstall = freshInstall;
}
