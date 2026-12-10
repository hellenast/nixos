{ config, pkgs, ... }:

# Nix itself: flakes, unfree packages, store cleanup and deduplication,
# running non-Nix binaries, building for ARM, the `deploy` command, and the
# count of commits not deployed yet that the bar shows (and deploys on a
# click).
let
  # Where `deploy` writes the commit it deployed, and `nixos-updates` the
  # count of commits since then (read by the bar, home/caelestia.nix).
  updatesState = "\${XDG_STATE_HOME:-$HOME/.local/state}/nixos-updates";

  # `deploy`'s root half: the copy into /etc/nixos and the rebuild, as one
  # command so it takes one password: through sudo from a terminal, and
  # through polkit (pkexec, whose password dialog is the session's polkit
  # agent) from the bar, which has no terminal to ask in.
  deploySystem = pkgs.writeShellApplication {
    name = "deploy-system";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      repo="$1"
      action="$2"
      case "$action" in
        switch|boot|test|dry-build) ;;
        *) echo "deploy-system: unknown action '$action'" >&2; exit 2 ;;
      esac
      # pkexec starts it with an almost empty PATH.
      PATH="$PATH:/run/current-system/sw/bin"

      # modules/ and hosts/ are cleared first, so a module or machine deleted
      # or renamed in the repo doesn't linger in the copy. flake.lock goes
      # along, so the rebuild uses the input versions locked in the repo.
      rm -rf /etc/nixos/modules /etc/nixos/hosts
      mkdir -p /etc/nixos
      cp -r "$repo"/*.nix "$repo/flake.lock" "$repo/modules" "$repo/hosts" "$repo/secrets" /etc/nixos/

      cd /etc/nixos
      # No name after `#`: the configuration matching this machine's hostname.
      nixos-rebuild "$action" --flake .#
    '';
  };

  # What the polkit dialog says when the bar deploys, instead of "run
  # /nix/store/...-deploy-system as the super user".
  deployPolkitAction = pkgs.writeTextDir "share/polkit-1/actions/org.nixos.deploy.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
      <action id="org.nixos.deploy">
        <description>Deploy ~/nixos</description>
        <message>Deploying ~/nixos to this machine needs your password</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${deploySystem}/bin/deploy-system</annotate>
      </action>
    </policyconfig>
  '';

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
    runtimeInputs = [ pkgs.nvd pkgs.git ];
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

      # The password: sudo's prompt in a terminal, polkit's dialog without
      # one (deploy-from-bar).
      if [ -t 0 ]; then
        sudo ${deploySystem}/bin/deploy-system "$repo" "$action"
      else
        /run/wrappers/bin/pkexec ${deploySystem}/bin/deploy-system "$repo" "$action"
      fi

      case "$action" in
        switch|test) after=$(readlink -f /run/current-system) ;;
        boot) after=$(readlink -f /nix/var/nix/profiles/system) ;;
        *) after=$before ;;
      esac
      if [ "$after" != "$before" ]; then
        echo
        nvd diff "$before" "$after"
      fi

      # What's deployed now, for the bar's count (nixos-updates, below).
      case "$action" in
        switch|boot|test)
          state="${updatesState}"
          mkdir -p "$state"
          git -C "$repo" rev-parse HEAD > "$state/deployed" 2> /dev/null || true
          systemctl --user start --no-block nixos-updates.service 2> /dev/null || true
          ;;
      esac
    '';
  };

  # `nixos-updates`: counts the commits in ~/nixos that this machine hasn't
  # deployed yet: the ones on GitHub (fetched first) and the local ones
  # alike, since the commit `deploy` last recorded. Writes the count and the
  # newest subjects to status.json, which the bar's icon shows. Run every 10
  # minutes by the user timer below, and by `deploy` when it's done.
  nixosUpdates = pkgs.writeShellApplication {
    name = "nixos-updates";
    runtimeInputs = [ pkgs.git pkgs.jq pkgs.coreutils pkgs.util-linux ];
    text = ''
      repo="$HOME/nixos"
      state="${updatesState}"
      mkdir -p "$state"

      # deploy-from-bar holds this lock while it runs; the bar shows it.
      deploying=false
      if [ -e "$state/deploy.lock" ] && ! flock -n "$state/deploy.lock" true; then
        deploying=true
      fi

      status=$(jq -cn --argjson deploying "$deploying" '{count: 0, commits: [], deploying: $deploying}')
      if [ -d "$repo/.git" ]; then
        # Offline: counts against what was fetched last time.
        GIT_TERMINAL_PROMPT=0 git -C "$repo" fetch --quiet origin 2> /dev/null || true

        deployed=$(cat "$state/deployed" 2> /dev/null || true)
        if [ -z "$deployed" ] || ! git -C "$repo" cat-file -e "$deployed^{commit}" 2> /dev/null; then
          # Never deployed with this script around: take the checkout as
          # what's deployed, and remember it, so a later pull counts.
          deployed=$(git -C "$repo" rev-parse HEAD)
          echo "$deployed" > "$state/deployed"
        fi

        refs=(HEAD)
        if upstream=$(git -C "$repo" rev-parse --verify --quiet '@{upstream}'); then
          refs+=("$upstream")
        fi
        count=$(git -C "$repo" rev-list --count "^$deployed" "''${refs[@]}")
        status=$(git -C "$repo" log --format='%h %s' -n 10 "^$deployed" "''${refs[@]}" \
          | jq -R . | jq -cs --argjson count "$count" --argjson deploying "$deploying" \
            '{count: $count, commits: ., deploying: $deploying}')
      fi

      # Written in place, and only when it changed: the bar watches the file.
      if [ "$(cat "$state/status.json" 2> /dev/null)" != "$status" ]; then
        echo "$status" > "$state/status.json"
      fi
    '';
  };

  # `deploy-from-bar`: what clicking the bar's count runs. `git pull`, then
  # `deploy`, which asks for the password through polkit's dialog, since
  # there's no terminal. Says how it went in a notification; the output goes
  # to the journal (journalctl --user -t deploy-from-bar). Started by the
  # shell itself rather than as a systemd unit, so it's inside the graphical
  # session and polkit knows which agent should ask.
  deployFromBar = pkgs.writeShellApplication {
    name = "deploy-from-bar";
    runtimeInputs = [ deploy nixosUpdates pkgs.git pkgs.libnotify pkgs.util-linux pkgs.coreutils config.systemd.package ];
    text = ''
      repo="$HOME/nixos"
      state="${updatesState}"
      mkdir -p "$state"
      exec > >(systemd-cat -t deploy-from-bar) 2>&1

      exec 9> "$state/deploy.lock"
      if ! flock -n 9; then
        echo "Already deploying."
        exit 0
      fi
      # Released first, so the last count no longer says it's deploying.
      trap 'exec 9>&-; nixos-updates || true' EXIT
      nixos-updates || true

      if ! out=$(git -C "$repo" pull --ff-only 2>&1); then
        echo "$out"
        notify-send -a NixOS -u critical "Deploy: git pull failed" "$out"
        exit 1
      fi
      echo "$out"

      if deploy switch < /dev/null; then
        notify-send -a NixOS -i system-software-update "Deployed" "This machine runs the latest ~/nixos."
      else
        notify-send -a NixOS -u critical "Deploy failed or cancelled" "journalctl --user -t deploy-from-bar shows why."
        exit 1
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

  environment.systemPackages = [ deploy nixosUpdates deployFromBar deployPolkitAction ];

  systemd.user.services.nixos-updates = {
    description = "Count the ~/nixos commits not deployed on this machine";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${nixosUpdates}/bin/nixos-updates";
    };
  };
  systemd.user.timers.nixos-updates = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "1min";
      OnUnitActiveSec = "10min";
    };
  };
}
