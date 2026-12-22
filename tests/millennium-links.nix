# modules/gaming/millennium-links.nix: the links Millennium is loaded
# through in the older Steam client's folders, in a stand-in for
# ~/.local/share/Steam.
#
#   nix build .#checks.x86_64-linux.millennium-links -L
#
# It runs on every Steam launch and deletes a file in Steam's own folder,
# so this checks what it deletes: an older Millennium's 32-bit link, and
# nothing else that can be at that name.
{ pkgs }:

let
  millennium = "/nix/store/00000000000000000000000000000000-millennium-9.9.9";
  links = pkgs.writeText "millennium-links.sh" (import ../modules/gaming/millennium-links.nix { inherit millennium; });
in
pkgs.runCommand "millennium-links-test" { } ''
  old=/nix/store/11111111111111111111111111111111-millennium-3.6.3/lib
  new=${millennium}/lib/libmillennium_bootstrap_hhx64.so

  # A new home with LINK32 as ubuntu12_32/libXtst.so.6 (a link's target,
  # "file" for a real file, "" for nothing there), then the profile run in
  # it the way Steam's wrapper does.
  run() {
    export HOME=$PWD/home-$1
    steam=$HOME/.local/share/Steam
    mkdir -p "$steam/ubuntu12_32"
    [ "$3" = no64 ] || mkdir -p "$steam/ubuntu12_64"
    case "$2" in
      "") ;;
      file) echo steam > "$steam/ubuntu12_32/libXtst.so.6" ;;
      *) ln -s "$2" "$steam/ubuntu12_32/libXtst.so.6" ;;
    esac
    ( set -eu; . ${links} )
  }
  fail() { echo "FAIL: $*" >&2; exit 1; }
  l32() { echo "$steam/ubuntu12_32/libXtst.so.6"; }
  l64() { echo "$steam/ubuntu12_64/libXtst.so.6"; }

  # What Millennium 3.6 left behind: the 32-bit link goes, the 64-bit one
  # moves to this Millennium.
  run upgrade "$old/libmillennium_bootstrap_x86.so"
  ln -sf "$old/libmillennium_bootstrap_hhx64.so" "$(l64)"
  ( set -eu; . ${links} )
  [ ! -L "$(l32)" ] || fail "an older Millennium's 32-bit link was left there"
  [ "$(readlink "$(l64)")" = "$new" ] || fail "the 64-bit link still points at the older Millennium"

  # Nothing there: nothing made for the 32-bit client, the 64-bit link made.
  run clean ""
  [ ! -e "$(l32)" ] || fail "a 32-bit link was made"
  [ "$(readlink "$(l64)")" = "$new" ] || fail "the 64-bit link wasn't made"

  # Run again: the same.
  ( set -eu; . ${links} )
  [ "$(readlink "$(l64)")" = "$new" ] || fail "the 64-bit link changed on the second run"

  # A real file, and a link to somewhere else: neither is Millennium's.
  run file file
  [ "$(cat "$(l32)")" = steam ] || fail "a real file was deleted"
  run other /usr/lib/libXtst.so.6
  [ "$(readlink "$(l32)")" = /usr/lib/libXtst.so.6 ] || fail "a link that isn't Millennium's was deleted"
  run other-store /nix/store/22222222222222222222222222222222-libxtst-1.2.5/lib/libXtst.so.6
  [ -L "$(l32)" ] || fail "a link to another package in the store was deleted"

  # No older client's folder (Steam never installed it): none is made.
  run no64 "" no64
  [ ! -e "$steam/ubuntu12_64" ] || fail "ubuntu12_64 was made"

  touch $out
''
