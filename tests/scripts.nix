# The scripts' own tests: fresh-install.sh's functions, and `deploy`,
# `nixos-updates`, `nixos-pull` and `deploy-from-bar` as the desktop's
# system has them, run against stand-ins for everything they would
# change (tests/scripts/*.bats; helpers.bash says how). Nothing is built,
# switched, pulled from GitHub or asked a password.
#
#   nix build .#checks.x86_64-linux.scripts -L
#
# With `coverage`, the same tests with bash tracing what it runs, and the
# result is the report of which lines of the scripts they reach
# (tests/coverage.sh):
#
#   nix build .#scripts-coverage -L
{ pkgs, tools, coverage ? false }:

pkgs.runCommand (if coverage then "scripts-coverage" else "scripts-test")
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
    ] ++ pkgs.lib.optionals coverage [ python3 ];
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
  (if coverage then ''
    cp ${./coverage.sh} coverage.sh
    cp ${./coverage.py} coverage.py
    bash coverage.sh ${./scripts} $out
  '' else ''
    bats --print-output-on-failure ${./scripts}
    touch $out
  '')
