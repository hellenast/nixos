{ config, lib, pkgs, configRoot, username, sshAuthorizedKeys, ... }:

# The desktop is the master machine: it can log in to every other one over
# SSH, and nothing logs in to it. The keys allowed in are the machine's
# sshAuthorizedKeys: the desktop's, from the shared variables.nix, on every
# machine but the desktop itself, whose own variables.nix empties the list.
# (The cloud server and the Raspberry Pi have their own lists, in
# server/variables.nix and pi/variables.nix, with the same key.)
#
# With an empty list, there's no SSH server at all. Otherwise, keys only:
# no passwords, so only the desktop gets in. On the laptops the port is
# also open on the home Wi-Fi only (network/home-network.nix). The key
# logs in both as the user, for a shell, and as root, so the desktop can
# also deploy to the machine the way it does to the Pi:
#   nixos-rebuild switch --flake path:$HOME/succubi-os#<name> --target-host root@<name>
#
# The desktop (empty list) gets `deploy-laptops` instead, below.
#
# Each machine with an SSH server has its host key pinned as sshHostKey in
# its hosts/<name>/variables.nix: the desktop only accepts a machine whose
# key is that one, whatever its address or the name it claims.
let
  # Sets $repo, this repo's folder, and $where, as messages name it.
  repoDir = import ./repo-dir.nix;

  # sshHostKey of every machine in hosts/ that has one, as "type key"
  # (without the comment).
  hostsDir = configRoot + "/hosts";
  hostKeys = lib.filterAttrs (_: key: key != null) (lib.mapAttrs
    (name: _: let key = (import (hostsDir + "/${name}/variables.nix")).sshHostKey or null; in
      if key == null then null else lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key)))
    (lib.filterAttrs (_: type: type == "directory") (builtins.readDir hostsDir)));

  # A known_hosts file with them, under each machine's name and
  # <name>.local.
  knownHostsFile = pkgs.writeText "laptops-known-hosts" (lib.concatStrings
    (lib.mapAttrsToList (name: key: "${name},${name}.local ${key}\n") hostKeys));

  # `deploy-laptops [name...]`: updates the other machines in hosts/ (all of
  # them, or the ones named): `git pull` in their ~/succubi-os, then the pulled
  # commit's system is built here, copied over and switched to as root,
  # through the same key, with no password asked. A laptop with little
  # memory (hyena-lt-intel) never builds a big system itself. It's the
  # same system the laptop's own `deploy` would build from that commit
  # (both build it from git), so a laptop already running it is skipped.
  # Its own `deploy` also builds uncommitted changes, which a build here
  # can't see: a laptop that has any is skipped too, and says so.
  deployLaptops = pkgs.writeShellApplication {
    name = "deploy-laptops";
    runtimeInputs = [ config.nix.package pkgs.git pkgs.openssh pkgs.iproute2 pkgs.coreutils pkgs.gnused pkgs.getent ];
    text = ''
      ${repoDir.find}
      ${repoDir.name}
      user="${username}"
      self=$(cat /proc/sys/kernel/hostname)

      case "''${1:-}" in
        -h|--help)
          echo "Usage: deploy-laptops [machine...]"
          echo "git pull on the other machines in $where/hosts (default: all of them),"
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

      # Each machine's pinned host key (sshHostKey in its variables.nix).
      declare -A hostKey=(
        ${lib.concatStrings (lib.mapAttrsToList (name: key: "[${lib.escapeShellArg name}]=${lib.escapeShellArg key}\n        ") hostKeys)}
      )

      # Only those keys, checked against the machine's name rather than
      # its address (HostKeyAlias, set per machine below): one that answers
      # with any other key is refused, whatever it calls itself.
      # ServerAlive: a laptop that stops answering mid-command (asleep, out
      # of range) is given up on after 2 minutes instead of holding up the
      # ones after it.
      ssh_opts=(-o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=yes
        -o ServerAliveInterval=15 -o ServerAliveCountMax=8
        -o UserKnownHostsFile=${knownHostsFile} -o GlobalKnownHostsFile=/dev/null)
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # What's asked of a laptop's own checkout, as its user. Sent as a
      # script for /bin/sh to read, not as a command line: that one goes
      # to the user's login shell, which is fish, and fish has no
      # `if ...; then`. The checkout is found as system/repo-dir.nix finds
      # it, since a laptop may still have it as ~/nixos; and a laptop on
      # a system from before `succubi-pull` pulls with what it has: that
      # command under its old name, or plain git from before either.
      cat > "$tmp/on-laptop" <<'EOF'
      ${repoDir.find}
      bin=/run/current-system/sw/bin
      case "$1" in
        pull)
          for pull in succubi-pull nixos-pull; do
            if [ -x "$bin/$pull" ]; then exec "$bin/$pull" "$repo"; fi
          done
          exec git -C "$repo" pull --ff-only
          ;;
        rev) exec git -C "$repo" rev-parse HEAD ;;
        changes) exec git -C "$repo" status --porcelain --untracked-files=no ;;
        drive-sync)
          if [ -x "$bin/drive-sync" ]; then exec timeout 15m "$bin/drive-sync"; fi
          ;;
      esac
      EOF
      # on_laptop WHAT: one of the above, on the machine in $addr.
      on_laptop() {
        ssh "''${to[@]}" "$user@$addr" /bin/sh -s "$1" < "$tmp/on-laptop"
      }

      failed=()
      pinned=()
      for machine in "''${machines[@]}"; do
        if [ -n "''${hostKey[$machine]:-}" ]; then
          pinned+=("$machine")
        else
          echo "$machine: no host key pinned, so skipped. On it, run"
          echo "  cat /etc/ssh/ssh_host_ed25519_key.pub"
          echo "and put that in hosts/$machine/variables.nix as sshHostKey."
          failed+=("$machine")
        fi
      done
      machines=("''${pinned[@]}")

      # The laptops get their addresses by DHCP. Each one announces its
      # name over mDNS (network/home-network.nix), so it's asked for as
      # <name>.local first, all of them at once. It counts as found when it
      # proves it holds that machine's host key.
      for machine in "''${machines[@]}"; do
        (
          addr=""
          read -r addr _ < <(getent ahostsv4 "$machine.local" 2> /dev/null) || true
          if [ -n "$addr" ] && ssh "''${ssh_opts[@]}" -o "HostKeyAlias=$machine" "root@$addr" true 2> /dev/null; then
            echo "$addr" > "$tmp/host-$machine"
          fi
        ) &
      done
      wait

      # The ones that didn't answer that way (a system from before mDNS,
      # avahi not up yet) are looked for the slow way: every address on
      # this machine's /24 with SSH open is asked for its host key, which
      # says which machine it is.
      missing=()
      for machine in "''${machines[@]}"; do
        [ -f "$tmp/host-$machine" ] || missing+=("$machine")
      done
      if [ "''${#missing[@]}" -gt 0 ]; then
        src=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')
        net=''${src%.*}
        echo "Looking for ''${missing[*]} on $net.0/24..."
        for i in $(seq 1 254); do
          (
            if timeout 1 bash -c "echo > /dev/tcp/$net.$i/22" 2> /dev/null; then
              while read -r _ type key; do
                for machine in "''${missing[@]}"; do
                  if [ "$type $key" = "''${hostKey[$machine]}" ]; then
                    echo "$net.$i" > "$tmp/host-$machine"
                  fi
                done
              done < <(ssh-keyscan -T 2 "$net.$i" 2> /dev/null)
            fi
          ) &
        done
        wait
      fi

      # The laptops pull from GitHub; fetching here too means the commit
      # they end up on is known to this repo, so it can be built here.
      git -C "$repo" fetch --quiet origin || echo "git fetch failed here; the machines may build for themselves."

      for machine in "''${machines[@]}"; do
        echo
        echo "=== $machine"
        if [ ! -f "$tmp/host-$machine" ]; then
          echo "Not found on the network (off, asleep, on another network, or"
          echo "answering with another host key than its pinned one: reinstalled?)."
          failed+=("$machine")
          continue
        fi
        addr=$(cat "$tmp/host-$machine")
        echo "At $addr."
        # Every connection to it checks its pinned key, nix copy's too.
        to=("''${ssh_opts[@]}" -o "HostKeyAlias=$machine")
        export NIX_SSHOPTS="''${to[*]}"

        # succubi-pull (system/nix.nix) copes with GitHub's history being
        # rewritten.
        if ! on_laptop pull; then
          echo "Pulling failed there (local commits that conflict with GitHub's?); skipped."
          failed+=("$machine")
          continue
        fi
        if ! rev=$(on_laptop rev) || [ -z "$rev" ]; then
          echo "Couldn't read which commit its checkout is on; skipped."
          failed+=("$machine")
          continue
        fi

        # What's built here is that commit and nothing else. Its own
        # `deploy` also builds uncommitted changes to tracked files, and
        # switching it to the bare commit would quietly take those out of
        # the running system.
        if ! changes=$(on_laptop changes); then
          echo "Couldn't check its checkout for uncommitted changes; skipped."
          failed+=("$machine")
          continue
        fi
        if [ -n "$changes" ]; then
          echo "Its checkout has uncommitted changes, which a build here would leave out; skipped."
          echo "Commit or discard them there, or run its own deploy."
          failed+=("$machine")
          continue
        fi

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

        if [ "$(ssh "''${to[@]}" "root@$addr" readlink -f /run/current-system)" = "$out" ]; then
          echo "$machine already runs it."
          continue
        fi

        # --no-check-sigs: what's built here has no signature (only
        # cache.nixos.org's downloads do), and the machine would refuse
        # it. It accepts the flag from root, which it trusts.
        # Then what `deploy` does there, with the same deploy-system
        # (system/nix.nix), the one in the system just copied: the boot
        # entry, and switch-to-configuration as a unit, so it finishes even
        # if the switch restarts the network under this connection. It
        # says `ready` (not shown), then takes the system's path on stdin.
        # A commit from before deploy-system was installed (this change
        # not pushed yet, or a revert on GitHub) has none: its commands
        # are run directly then.
        # $out is meant to expand here, before the command goes over.
        # shellcheck disable=SC2029
        if nix copy --no-check-sigs --to "ssh-ng://root@$addr" "$out" && {
          if [ -x "$out/sw/bin/deploy-system" ]; then
            echo "$out" | ssh "''${to[@]}" "root@$addr" "$out/sw/bin/deploy-system switch" > /dev/null
          else
            ssh "''${to[@]}" "root@$addr" \
              "nix-env -p /nix/var/nix/profiles/system --set $out && systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration $out/bin/switch-to-configuration switch"
          fi
        }; then
          echo "Switched $machine."
          # If someone's logged in: its bar restarts if it has a new version
          # (system/nix.nix).
          ssh "''${to[@]}" "$user@$addr" '/run/current-system/sw/bin/restart-shell-if-changed' 2> /dev/null || true
          # Its wallpapers follow their Proton Drive folder (drive-sync,
          # system/backup.nix), on laptops that have the command and are
          # signed in.
          on_laptop drive-sync || true
          # Its bar's count follows, Drive files included, before this
          # machine counts as done: starting the service waits for it, for
          # 3 minutes at most, as the Drive sync above gets 15.
          ssh "''${to[@]}" "$user@$addr" 'timeout 3m systemctl --user start succubi-updates.service' 2> /dev/null || true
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

    # The same pinned keys for any ssh from here, `ssh <name>.local` by
    # hand included: a machine answering with another key gets ssh's
    # host-key-changed refusal.
    programs.ssh.knownHosts = lib.mapAttrs (name: key: {
      hostNames = [ name "${name}.local" ];
      publicKey = key;
    }) hostKeys;
  })
]
