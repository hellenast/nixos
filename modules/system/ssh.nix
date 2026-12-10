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
  # them, or the ones named) the way they'd update themselves: `git pull`
  # in their ~/nixos, then their own `deploy`, which asks for the machine's
  # sudo password. Before that, the desktop builds the pulled commit's
  # system and copies it over, so `deploy` there finds it already built: a
  # laptop with little memory (hyena-lt-intel) never has to build a big
  # system itself. If that build fails here, the machine builds it itself.
  deployLaptops = pkgs.writeShellApplication {
    name = "deploy-laptops";
    runtimeInputs = [ config.nix.package pkgs.git pkgs.openssh pkgs.iproute2 pkgs.gnutar pkgs.coreutils pkgs.gnused ];
    text = ''
      repo="$HOME/nixos"
      user="${username}"
      self=$(cat /proc/sys/kernel/hostname)

      case "''${1:-}" in
        -h|--help)
          echo "Usage: deploy-laptops [machine...]"
          echo "git pull + deploy on the other machines in ~/nixos/hosts (default: all of them),"
          echo "with their system built here first."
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

        if git -C "$repo" cat-file -e "$rev^{commit}" 2> /dev/null; then
          echo "Building $machine's system here (''${rev:0:7})..."
          copy="$tmp/src-$rev"
          if [ ! -d "$copy" ]; then
            mkdir "$copy"
            git -C "$repo" archive "$rev" | tar -x -C "$copy"
          fi
          # --no-check-sigs: what's built here has no signature (only
          # cache.nixos.org's downloads do), and the machine would refuse
          # it. It accepts the flag from root, which it trusts.
          if out=$(nix build --no-link --print-out-paths "path:$copy#nixosConfigurations.$machine.config.system.build.toplevel") \
            && nix copy --no-check-sigs --to "ssh-ng://root@$addr" "$out"; then
            echo "Copied to $machine."
          else
            echo "Building here failed; $machine's deploy will build it itself."
          fi
        else
          echo "Commit ''${rev:0:7} isn't in this repo; $machine's deploy will build it itself."
        fi

        # -t: deploy's sudo asks for the machine's password.
        if ! ssh -t -o ConnectTimeout=3 "$user@$addr" deploy; then
          echo "deploy failed on $machine."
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
