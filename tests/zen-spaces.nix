# modules/home/apps/zen-spaces.py: what it writes into a Zen profile, in a
# stand-in for ~/.config/zen's profile folder.
#
#   nix build .#checks.x86_64-linux.zen-spaces -L
#
# The OS lists no spaces, and a new install's browser has to be as Zen
# ships it. So this checks that with none declared the profile isn't
# touched, new or not, and that with one declared it's written, once.
{ pkgs }:

let
  python = pkgs.python3.withPackages (ps: [ ps.lz4 ]);
  none = pkgs.writeText "no-spaces.json" (builtins.toJSON [ ]);
  one = pkgs.writeText "one-space.json" (builtins.toJSON [
    {
      name = "Mail";
      icon = "📬";
      id = "11111111-2222-4333-8444-555555555555";
      container = { color = "yellow"; icon = "fingerprint"; };
      essentials = [ "https://mail.example.org/" ];
    }
  ]);
  # Stands in for lsof, asked whether Zen holds the profile's lock: "no".
  closed = pkgs.writeShellScript "lsof" "exit 1";
  # Reads a profile's session file: its spaces' names and its essentials.
  read = pkgs.writeText "read-session.py" ''
    import json, sys
    import lz4.block
    data = open(sys.argv[1], "rb").read()
    assert data[:8] == b"mozLz40\0", "not a .jsonlz4 file"
    session = json.loads(lz4.block.decompress(data[8:]))
    print(" ".join(space["name"] for space in session["spaces"]))
    print(sum(1 for tab in session["tabs"] if tab.get("zenEssential")))
  '';
in
pkgs.runCommand "zen-spaces-test" { nativeBuildInputs = [ python pkgs.jq ]; } ''
  spaces() { python3 ${../modules/home/apps/zen-spaces.py} "$1" "$2" ${closed}; }
  fail() { echo "FAIL: $*" >&2; exit 1; }

  # No spaces, and no profile yet: not even its folder is made.
  said=$(spaces "$PWD/new" ${none})
  [ -z "$said" ] || fail "with no spaces it said: $said"
  [ ! -e new ] || fail "with no spaces a profile was made: $(ls -A new)"

  # No spaces, and a profile Zen has made: nothing added to it.
  mkdir fresh
  echo '{}' > fresh/prefs.js
  spaces "$PWD/fresh" ${none}
  [ "$(ls -A fresh)" = prefs.js ] || fail "with no spaces these were written: $(ls -A fresh)"

  # One space: it, its container and its essential are written.
  said=$(spaces "$PWD/new" ${one})
  [[ $said == *"added the space Mail"* ]] || fail "the space wasn't said to be added: $said"
  [ "$(python3 ${read} new/zen-sessions.jsonlz4)" = "Mail"$'\n'"1" ] \
    || fail "the session file has: $(python3 ${read} new/zen-sessions.jsonlz4)"
  [ "$(jq -r '[.identities[] | select(.name == "Mail") | .color] | join(" ")' new/containers.json)" = yellow ] \
    || fail "no yellow container called Mail: $(cat new/containers.json)"
  [ -s new/nix-spaces.json ] || fail "the script's notes weren't written"

  # Run again: nothing to change, nothing said.
  before=$(sha256sum new/*)
  said=$(spaces "$PWD/new" ${one})
  [ -z "$said" ] || fail "the second run said: $said"
  [ "$(sha256sum new/*)" = "$before" ] || fail "the second run changed the profile"

  # The spaces taken off the list: what's in the profile stays.
  spaces "$PWD/new" ${none}
  [ "$(sha256sum new/*)" = "$before" ] || fail "with no spaces, the ones in the profile were changed"

  touch $out
''
