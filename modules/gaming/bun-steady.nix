# Bun, with `bun install` made to come out the same every time, for
# Millennium's packaging (steam.nix), which downloads its TypeScript
# dependencies with it in a build whose result has to match a hash it
# pins.
#
# Bun 1.4.2 doesn't always give the same result. browserslist and
# update-browserslist-db depend on each other, and each gets a link to
# the other's command in its own node_modules/.bin, or doesn't,
# depending on which of the two arrives first:
#
#   update-browserslist-db@*/node_modules/.bin/browserslist
#   browserslist@*/node_modules/.bin/update-browserslist-db
#
# With both links there, the result is the one the pinned hash expects.
# On GitHub's runners the first is missing nearly every time (a fast
# connection), and now and then the second instead: either way the build
# stops at "hash mismatch" before anything of Millennium is compiled.
# Which link was missing was found each time by taking it out of a good
# result and getting the failed build's hash exactly.
#
# This is that Bun, with either link put back after `bun install` when
# it's missing. It changes nothing in what gets built, and anything else
# Bun ever does differently still fails the hash, as it should. To drop
# once Millennium's packaging no longer depends on it.
#
# tests/bun-steady.nix tries it with every combination of the two
# missing.
{ pkgs, bun }:

pkgs.writeShellScriptBin "bun" ''
  ${bun}/bin/bun "$@" || exit $?
  if [ "''${1-}" = install ]; then
    # link OF IN: the command of package OF, in package IN's .bin.
    link() {
      local dir
      for dir in node_modules/.bun/"$2"@*/node_modules; do
        if [ -e "$dir/$1/cli.js" ] && [ ! -e "$dir/.bin/$1" ]; then
          mkdir -p "$dir/.bin"
          ln -s "../$1/cli.js" "$dir/.bin/$1"
        fi
      done
    }
    link browserslist update-browserslist-db
    link update-browserslist-db browserslist
  fi
''
