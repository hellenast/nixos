# The scripts' own tests: fresh-install.sh's functions, and `deploy`,
# `nixos-updates`, `nixos-pull` and `deploy-from-bar` as the desktop's
# system has them, run against stand-ins for everything they would
# change (tests/scripts/*.bats; helpers.bash says how). Nothing is built,
# switched, pulled from GitHub or asked a password.
#
#   nix build .#checks.x86_64-linux.scripts -L
{ pkgs, tools }:

pkgs.runCommand "scripts-test"
  {
    nativeBuildInputs = with pkgs; [
      bats
      git
      jq
      age
      rsync
      util-linux
      coreutils
      findutils
      diffutils
      gnugrep
      gnused
      # iconv, for the keys saved as UTF-16.
      glibc.bin
    ];
    FRESH_INSTALL = ../fresh-install.sh;
    # What the module picker reads from the repo: the two module lists,
    # their descriptions, and every machine's variables.
    REPO = pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [
        ../variables.nix
        ../hosts
        ../modules/default.nix
        ../modules/home/default.nix
        ../docs/modules.md
      ];
    };
    TOOL_DEPLOY = "${tools.deploy}/bin/deploy";
    TOOL_UPDATES = "${tools.nixosUpdates}/bin/nixos-updates";
    TOOL_PULL = "${tools.nixosPull}/bin/nixos-pull";
    TOOL_BAR = "${tools.deployFromBar}/bin/deploy-from-bar";
  }
  ''
    bats --print-output-on-failure ${./scripts}
    touch $out
  ''
