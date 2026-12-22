# The links Millennium is loaded through in the folders of Steam's older
# client, as shell that runs on every Steam launch (steam.nix adds it to
# Steam's profile). nixpkgs' wrapper makes the one for the current client,
# steamrt64/libXtst.so.6, and leaves these two alone:
#
#   ubuntu12_64/libXtst.so.6  the older client's web helper: pointed at
#                             this Millennium, as upstream's own installer
#                             does, so that a machine still on that client
#                             doesn't run an older Millennium's half there.
#   ubuntu12_32/libXtst.so.6  the 32-bit client. Millennium 3.6 linked it
#                             and nixpkgs' Millennium has no 32-bit half,
#                             so the link is taken away: left there, it
#                             points at a Millennium that the next garbage
#                             collection deletes.
#
# Only a link into a Millennium in the Nix store is taken away, and never
# a file: anything else there is Steam's own, or somebody's on purpose.
#
# tests/millennium-links.nix runs it against a stand-in for Steam's folder.
{ millennium }:

''
  if [ -d "$HOME/.local/share/Steam/ubuntu12_64" ]; then
    ln -sf ${millennium}/lib/libmillennium_bootstrap_hhx64.so "$HOME/.local/share/Steam/ubuntu12_64/libXtst.so.6"
  fi
  case "$(readlink "$HOME/.local/share/Steam/ubuntu12_32/libXtst.so.6" 2>/dev/null)" in
    /nix/store/*millennium*) rm -f "$HOME/.local/share/Steam/ubuntu12_32/libXtst.so.6" ;;
  esac
''
