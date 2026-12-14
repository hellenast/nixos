# modules/gaming/bun-steady.nix: the two links `bun install` leaves out
# now and then are put back, whichever is missing, and nothing else is
# touched. A stand-in for Bun makes the dependencies' folders as Bun
# does, without the links $MISSING names.
#
#   nix build .#checks.x86_64-linux.bun-steady -L
#
# Each time the Millennium build failed on GitHub with "hash mismatch",
# it was one of these: first the link in update-browserslist-db, then,
# with that one fixed, the one in browserslist.
{ pkgs }:

let
  fakeBun = pkgs.writeShellScriptBin "bun" ''
    echo "bun $*" >>"$CALLS"
    if [ "$1" = fail ]; then exit 7; fi
    if [ "$1" != install ]; then exit 0; fi
    a=node_modules/.bun/update-browserslist-db@1.2.3+abc/node_modules
    b=node_modules/.bun/browserslist@4.28.2+def/node_modules
    mkdir -p "$a/browserslist" "$a/update-browserslist-db" "$b/browserslist" "$b/update-browserslist-db" "$b/.bin"
    touch "$a/browserslist/cli.js" "$b/update-browserslist-db/cli.js"
    # A link Bun always makes, next to the one it sometimes doesn't.
    ln -s ../browserslist/cli.js "$b/.bin/browserslist"
    case " $MISSING " in *" a "*) ;; *) mkdir -p "$a/.bin"; ln -s ../browserslist/cli.js "$a/.bin/browserslist" ;; esac
    case " $MISSING " in *" b "*) ;; *) ln -s ../update-browserslist-db/cli.js "$b/.bin/update-browserslist-db" ;; esac
  '';
  bun = import ../modules/gaming/bun-steady.nix { inherit pkgs; bun = fakeBun; };
in
pkgs.runCommand "bun-steady-test" { nativeBuildInputs = [ bun ]; } ''
  export CALLS=$PWD/calls
  links() { (cd "$1" && find . -type l -printf '%p -> %l\n' | sort); }

  # What Bun leaves when nothing is missing: what every case has to end as.
  mkdir whole && (cd whole && MISSING="" bun install)
  [ "$(links whole | wc -l)" -eq 3 ]

  for missing in "a" "b" "a b"; do
    dir="case-$(echo $missing | tr -d ' ')"
    mkdir "$dir" && (cd "$dir" && MISSING="$missing" bun install)
    if [ "$(links "$dir")" != "$(links whole)" ]; then
      echo "With '$missing' missing, the links aren't the whole set:"
      links "$dir"
      exit 1
    fi
  done

  # Only after `install`, and the arguments go through as they are.
  mkdir other && (cd other && MISSING="a b" bun run build --flag)
  [ -z "$(find other -mindepth 1)" ]
  grep -qx 'bun run build --flag' "$CALLS"

  # Bun failing is the wrapper failing, with the same status.
  status=0
  bun fail || status=$?
  [ "$status" -eq 7 ]

  touch $out
''
