# Where this repo is on a machine, for the commands that work on it
# (deploy and the rest of system/nix.nix, succubi-settings, deploy-laptops,
# update-flake.sh). Not a module: two pieces of shell they paste in.
#
# ~/succubi-os. A machine installed while the repo was still called nixos
# has it as ~/nixos, and stays that way until someone moves the folder
# (`mv ~/nixos ~/succubi-os`, docs/deploying.md): the commands look there
# when there's no ~/succubi-os, so nothing stops working in between.
{
  # Sets $repo.
  find = ''
    repo="$HOME/succubi-os"
    if [ ! -e "$repo" ] && [ -e "$HOME/nixos" ]; then repo="$HOME/nixos"; fi
  '';

  # Sets $where, the folder as messages name it: "~/succubi-os". After
  # `find`.
  name = ''
    # shellcheck disable=SC2088 # shown, not expanded
    where="~/''${repo##*/}"
  '';
}
