{ config, lib, pkgs, username, sshAuthorizedKeys, ... }:

# The desktop is the master machine: it can log in to every other one over
# SSH, and nothing logs in to it. The keys allowed in are the machine's
# sshAuthorizedKeys: the desktop's, from the shared variables.nix, on every
# machine but the desktop itself, whose own variables.nix empties the list.
# (The cloud server and the Raspberry Pi have their own lists, in
# server/variables.nix and pi/variables.nix, with the same key.)
#
# With an empty list, there's no SSH server at all. Otherwise, keys only:
# no passwords, so the port being open on a café's Wi-Fi only lets in the
# desktop. The key logs in both as the user, for a shell, and as root, so
# the desktop can also deploy to the machine the way it does to the Pi:
#   nixos-rebuild switch --flake path:$HOME/nixos#<name> --target-host root@<name>
#
# The desktop (empty list) gets `deploy-laptops` instead, below.
let
  # `deploy-laptops [name...]`: updates the other machines in hosts/ (all of
  # them, or the ones named): `git pull` in their ~/nixos, then the pulled
  # commit's system is built here, copied over and switched to as root,
  # through the same key, with no password asked. A laptop with little
  # memory (hyena-lt-intel) never builds a big system itself. It's the
  # same system the laptop's own `deploy` would build from that commit
  # (both build it from git), so a laptop already running it is skipped.
  deployLaptops = pkgs.writeShellApplication {
    name = "deploy-laptops";
    runtimeInputs = [ config.nix.package pkgs.git pkgs.openssh pkgs.iproute2 pkgs.coreutils pkgs.gnused ];
    text = ''
      repo="$HOME/nixos"
      user="${username}"
      self=$(cat /proc/sys/kernel/hostname)

      case "''${1:-}" in
        -h|--help)
          echo "Usage: deploy-laptops [machine...]"
          echo "git pull on the other machines in ~/nixos/hosts (default: all of them),"
          echo "then their system built here, copied over and switched to."
          exit 0
          ;;
      esac

      if [ "$#" -gt 0 ]; then
        machines=("$@")
      else
        machines=()
        for dir in "$repo"/hosts/*/; do
          name=$(basename "$dir")
          [ "$name" = "$self" ] || machines+=("$name")
        done
      fi

      ssh_opts=(-o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=accept-new)
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # The laptops get their addresses by DHCP and nothing on the network
      # knows their names, so look for them: every address on this
      # machine's /24 with SSH open is asked for its hostname.
      src=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')
      net=''${src%.*}
      echo "Looking for ''${machines[*]} on $net.0/24..."
      for i in $(seq 1 254); do
        (
          if timeout 1 bash -c "echo > /dev/tcp/$net.$i/22" 2> /dev/null; then
            if name=$(ssh "''${ssh_opts[@]}" "root@$net.$i" cat /proc/sys/kernel/hostname 2> /dev/null); then
              echo "$net.$i" > "$tmp/host-$name"
            fi
          fi
        ) &
      done
      wait

      # The laptops pull from GitHub; fetching here too means the commit
      # they end up on is known to this repo, so it can be built here.
      git -C "$repo" fetch --quiet origin || echo "git fetch failed here; the machines may build for themselves."

      failed=()
      for machine in "''${machines[@]}"; do
        echo
        echo "=== $machine"
        if [ ! -f "$tmp/host-$machine" ]; then
          echo "Not found on the network (off, asleep, or on another network)."
          failed+=("$machine")
          continue
        fi
        addr=$(cat "$tmp/host-$machine")
        echo "At $addr."

        if ! ssh "''${ssh_opts[@]}" "$user@$addr" 'git -C ~/nixos pull --ff-only'; then
          echo "git pull failed there (local changes or commits?); skipped."
          failed+=("$machine")
          continue
        fi
        rev=$(ssh "''${ssh_opts[@]}" "$user@$addr" 'git -C ~/nixos rev-parse HEAD')

        if ! git -C "$repo" cat-file -e "$rev^{commit}" 2> /dev/null; then
          echo "Commit ''${rev:0:7} isn't in this repo (not pushed?); skipped. Its own deploy can do it."
          failed+=("$machine")
          continue
        fi

        echo "Building $machine's system here (''${rev:0:7})..."
        # allRefs: the commit can be on origin/main without being in this
        # checkout's history yet.
        if ! out=$(nix build --no-link --print-out-paths \
          "git+file://$repo?rev=$rev&allRefs=1#nixosConfigurations.$machine.config.system.build.toplevel"); then
          echo "Building failed; skipped."
          failed+=("$machine")
          continue
        fi

        if [ "$(ssh "''${ssh_opts[@]}" "root@$addr" readlink -f /run/current-system)" = "$out" ]; then
          echo "$machine already runs it."
          continue
        fi

        # --no-check-sigs: what's built here has no signature (only
        # cache.nixos.org's downloads do), and the machine would refuse
        # it. It accepts the flag from root, which it trusts.
        # Then what `deploy` does there (its deploy-system): the boot
        # entry, and switch-to-configuration as a unit, so it finishes even
        # if the switch restarts the network under this connection.
        # $out is meant to expand here, before the command goes over.
        # shellcheck disable=SC2029
        if nix copy --no-check-sigs --to "ssh-ng://root@$addr" "$out" \
          && ssh "''${ssh_opts[@]}" "root@$addr" \
            "nix-env -p /nix/var/nix/profiles/system --set $out && systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration $out/bin/switch-to-configuration switch"; then
          echo "Switched $machine."
          # If someone's logged in: its bar restarts if it has a new version
          # (system/nix.nix), and its count follows right away.
          ssh "''${ssh_opts[@]}" "$user@$addr" '/run/current-system/sw/bin/restart-shell-if-changed; systemctl --user start --no-block nixos-updates.service' 2> /dev/null || true
        else
          echo "Switching $machine failed."
          failed+=("$machine")
        fi
      done

      echo
      if [ "''${#failed[@]}" -gt 0 ]; then
        echo "Not updated: ''${failed[*]}"
        exit 1
      fi
      echo "Updated: ''${machines[*]}"
    '';
  };
in
lib.mkMerge [
  (lib.mkIf (sshAuthorizedKeys != [ ]) {
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };

    users.users.${username}.openssh.authorizedKeys.keys = sshAuthorizedKeys;
    users.users.root.openssh.authorizedKeys.keys = sshAuthorizedKeys;
  })

  (lib.mkIf (sshAuthorizedKeys == [ ]) {
    environment.systemPackages = [ deployLaptops ];
  })
]
