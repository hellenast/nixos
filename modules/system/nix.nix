{ pkgs, ... }:

# Nix itself: flakes, unfree packages, store cleanup and deduplication,
# running non-Nix binaries, building for ARM, and the `deploy` command.
let
  # `deploy`: copies the repo from ~/nixos into /etc/nixos and rebuilds from
  # there, then lists what changed (docs/deploying.md has the same steps by
  # hand, for a machine that doesn't have this command yet).
  #
  #   deploy              rebuild and switch to it now
  #   deploy boot         rebuild, and use it from the next boot
  #   deploy test         switch now, but boot the old one next time
  #   deploy dry-build    only show what would be built
  deploy = pkgs.writeShellApplication {
    name = "deploy";
    # nvd lists the packages added, removed and changed between two systems.
    runtimeInputs = [ pkgs.nvd ];
    text = ''
      repo="$HOME/nixos"
      action="''${1:-switch}"

      case "$action" in
        switch|boot|test|dry-build) ;;
        -h|--help)
          echo "Usage: deploy [switch|boot|test|dry-build]"
          echo "Copies ~/nixos to /etc/nixos and runs nixos-rebuild there (default: switch)."
          exit 0
          ;;
        *)
          echo "deploy: unknown action '$action' (switch, boot, test or dry-build)" >&2
          exit 2
          ;;
      esac

      if [ "$(id -u)" -eq 0 ]; then
        echo "deploy: run it as your own user; it asks for sudo itself." >&2
        exit 1
      fi
      if [ ! -f "$repo/flake.nix" ]; then
        echo "deploy: $repo/flake.nix not found." >&2
        exit 1
      fi

      before=$(readlink -f /run/current-system)

      # modules/ and hosts/ are cleared first, so a module or machine deleted
      # or renamed in the repo doesn't linger in the copy. flake.lock goes
      # along, so the rebuild uses the input versions locked in the repo.
      sudo rm -rf /etc/nixos/modules /etc/nixos/hosts
      sudo mkdir -p /etc/nixos
      sudo cp -r "$repo"/*.nix "$repo/flake.lock" "$repo/modules" "$repo/hosts" "$repo/secrets" /etc/nixos/

      cd /etc/nixos
      # No name after `#`: the configuration matching this machine's hostname.
      sudo nixos-rebuild "$action" --flake .#

      case "$action" in
        switch|test) after=$(readlink -f /run/current-system) ;;
        boot) after=$(readlink -f /nix/var/nix/profiles/system) ;;
        *) after=$before ;;
      esac
      if [ "$after" != "$before" ]; then
        echo
        nvd diff "$before" "$after"
      fi
    '';
  };
in
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nixpkgs.config.allowUnfree = true;

  # Every system and home-manager generation keeps its whole closure in the
  # store until something collects it, and frequent flake updates pile them
  # up fast. A daily sweep keeps a week of generations — enough to roll back
  # a bad rebuild from a few days ago.
  nix.gc = {
    automatic = true;
    dates = "daily";
    options = "--delete-older-than 7d";
  };

  # The store holds many identical files (the same library or licence text
  # in package after package, every version of a package that barely
  # changed). Once a week this replaces the duplicates with links to one
  # copy, which typically gives back a quarter of the store's size and
  # costs nothing afterwards. As a weekly pass rather than
  # `auto-optimise-store`, which does the same after each build and makes
  # every build a little slower for it.
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  # Lets prebuilt, dynamically linked binaries (downloaded tools, npm
  # packages with native bits, ...) find a loader and common libraries
  # instead of failing with "No such file or directory".
  programs.nix-ld.enable = true;

  # Lets this machine build and run 64-bit ARM software, through QEMU: the
  # Raspberry Pi is too small to build its own system, so it's built here
  # and copied over (docs/raspberry-pi.md). Almost everything comes
  # prebuilt from the cache; only what's specific to the Pi runs emulated.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  environment.systemPackages = [ deploy ];
}
