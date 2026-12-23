# The repo's .nix files, read by two linters. Nothing is evaluated or
# built: it takes seconds.
#
#   nix build .#checks.x86_64-linux.lint -L
#
# - deadnix: what's declared and never used. An argument in a module's
#   `{ lib, pkgs, ... }:` header that the module doesn't touch, a `let`
#   binding left behind by an edit.
# - statix: code Nix has a plainer way to write (`x == true`, a `let`
#   with nothing in it, a function wrapped around another for nothing).
#   Which of its checks are off, and why, is in statix.toml.
#
# The hardware-configuration.nix files are left out: nixos-generate-config
# writes them, with arguments they may not use, and fresh-install.sh
# writes them again on every install.
{ pkgs }:

let
  inherit (pkgs) lib;
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      (lib.fileset.fileFilter (file: file.hasExt "nix") ../.)
      ../statix.toml
    ];
  };
in
pkgs.runCommand "lint" { nativeBuildInputs = [ pkgs.deadnix pkgs.statix pkgs.findutils ]; } ''
  cd ${src}
  failed=0
  mapfile -t generated < <(find hosts -name hardware-configuration.nix)
  deadnix --fail --exclude "''${generated[@]}" -- . || failed=1
  statix check . || failed=1
  if ((failed)); then
    echo "See tests/lint.nix for what these checks are, and statix.toml for the ones turned off." >&2
    exit 1
  fi
  touch $out
''
