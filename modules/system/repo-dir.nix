# Where a machine's repo is, for the commands that work on it (deploy and
# the rest of system/nix.nix, succubi-settings, deploy-laptops,
# update-flake.sh). Not a module: two pieces of shell they paste in.
#
# ~/.succubi-os: the machine's config repo, with its hosts/ folder and
# SuccubiOS as a flake input (flake.nix's machinesOf). Hidden, since the
# settings window and the bar's Deploy are how most people change and
# update a machine.
#
# A machine set up before there were config repos has the OS's own repo,
# with its machine in it, as ~/succubi-os, or as ~/nixos from when the repo
# was called that. The commands look there when there's no ~/.succubi-os,
# so such a machine goes on working until it's moved (docs/deploying.md).
{
  # Sets $repo.
  find = ''
    repo="$HOME/.succubi-os"
    if [ ! -e "$repo" ]; then
      if [ -e "$HOME/succubi-os" ]; then repo="$HOME/succubi-os"
      elif [ -e "$HOME/nixos" ]; then repo="$HOME/nixos"
      fi
    fi
  '';

  # Sets $where, the folder as messages name it: "~/.succubi-os". After
  # `find`.
  name = ''
    # shellcheck disable=SC2088 # shown, not expanded
    where="~/''${repo##*/}"
  '';
}
