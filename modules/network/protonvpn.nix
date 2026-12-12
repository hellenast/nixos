{ config, pkgs, lib, username, ... }:

# Per-app ProtonVPN split tunnelling. A dedicated network namespace holds a
# WireGuard tunnel; only apps launched into it (the "<Name> (VPN)" launchers)
# use the VPN, and everything else keeps the normal route. ProtonVPN's own
# Linux client can't do per-app split tunnelling.
#
# The tunnel is the namespace's only way out. An app in there can't reach
# the internet around the VPN: with the tunnel down it has no network at
# all, instead of quietly using my real address.
#
# Needs system/secrets.nix for the WireGuard config. Setup, verification and
# troubleshooting: docs/protonvpn.md.

let
  # --- Constants ---

  netns = "protonvpn";

  # The WireGuard config from ProtonVPN's dashboard, kept encrypted in
  # secrets/secrets.yaml and decrypted by sops-nix (system/secrets.nix) to
  # /run/protonvpn/protonvpn.conf — root-only, on a tmpfs.
  wgConfPath = config.sops.secrets."protonvpn-conf".path;
  # The tunnel's interface, inside the namespace.
  wgInterface = "protonvpn";

  # ProtonVPN's internal DNS resolver, only reachable once the tunnel is
  # up — matches the `DNS = ...` line in configs downloaded from their
  # dashboard. If a downloaded config ever shows a different DNS line,
  # update this to match.
  vpnDns = "10.2.0.1";

  # --- Apps that should go through the VPN ---
  # Each entry gets a "<Name> (VPN)" launcher next to the app's normal one,
  # running the same command inside the namespace. This doesn't install the
  # app: `command` must already be on $PATH (e.g. vesktop, from
  # home/apps/vesktop.nix). `mimeTypes` is for apps that open links or
  # files: the launcher then takes them as arguments and can be set as the
  # handler for those types (home/apps/qbittorrent.nix does).
  apps = [
    { name = "Vesktop"; command = "vesktop"; icon = "vesktop"; }
    {
      name = "qBittorrent"; command = "qbittorrent"; icon = "qbittorrent";
      mimeTypes = [ "x-scheme-handler/magnet" "application/x-bittorrent" ];
    }
  ];

  # --- protonvpn-run ---
  # `protonvpn-run <command>` runs a command inside the namespace, as me,
  # with the environment it was called from. Entering a namespace takes
  # root, so it goes in three steps:
  #
  #  1. protonvpnRun, as me: saves the environment to a file only I can
  #     read, and calls step 2 through sudo.
  #  2. protonvpnEnter and protonvpnInside, as root: enter the namespace
  #     and give root up again, before anything of mine runs.
  #  3. protonvpnResume, as me again: puts the saved environment back and
  #     runs the command.
  #
  # The environment goes through a file because sudo clears it, and without
  # the session's variables (display, D-Bus, cursor, theme, ...) apps come
  # up with a huge cursor and no tray icon. Root never reads the file: it
  # only hands its path on to step 3.

  protonvpnResume = pkgs.writeShellScript "protonvpn-resume" ''
    envFile=$1
    shift
    if [ ! -r "$envFile" ]; then
      echo "protonvpn-run: can't read the saved environment in $envFile" >&2
      exit 1
    fi
    # One NAME=value per entry, ended by a zero byte (`env -0`), so values
    # with spaces or line breaks come back whole. A name the shell can't
    # hold as a variable is skipped.
    while IFS= read -r -d "" entry; do
      export "$entry" 2> /dev/null || true
    done < "$envFile"
    ${pkgs.coreutils}/bin/rm -f "$envFile"
    exec "$@"
  '';

  # Step 2's second half: still root, now inside the namespace, and inside
  # the private set of mounts `ip netns exec` gives whatever it runs.
  #
  # Before giving root up it hides nscd's socket. Programs look names up
  # through nscd when it runs (on NixOS it always does), and nscd is one
  # process outside every namespace: it asks the DNS server of my normal
  # connection. So a VPN app's traffic went through the tunnel while the
  # names of the sites it visits went to my internet provider. With the
  # socket out of sight, each program does its own lookups, from the
  # resolv.conf below: ProtonVPN's DNS, through the tunnel. Only programs
  # started through here see the empty folder; nscd itself isn't touched.
  protonvpnInside = pkgs.writeShellScript "protonvpn-inside" ''
    if [ -d /run/nscd ]; then
      if ! ${pkgs.util-linux}/bin/mount --bind /var/empty /run/nscd; then
        echo "protonvpn-run: couldn't hide nscd, so name lookups would go around the VPN. Not starting." >&2
        exit 1
      fi
    fi
    exec ${pkgs.util-linux}/bin/setpriv --reuid "$SUDO_UID" --regid "$SUDO_GID" --init-groups \
      ${pkgs.coreutils}/bin/env -i ${protonvpnResume} "$@"
  '';

  # The only thing sudo runs without a password (the rule is below), so
  # what matters is what it lets its caller do as root: nothing. As root it
  # runs fixed programs with fixed arguments — `ip`, to enter the
  # namespace, `mount`, to hide nscd (above), and `setpriv`, to become the
  # caller again (SUDO_UID and SUDO_GID are set by sudo itself, to whoever
  # ran it) — and only then the caller's own command. `setpriv` changes the
  # real, effective and saved ids together, so there's no way back to root
  # from there.
  protonvpnEnter = pkgs.writeShellScript "protonvpn-enter" ''
    if [ -z "''${SUDO_UID:-}" ] || [ -z "''${SUDO_GID:-}" ] || [ $# -lt 2 ]; then
      echo "protonvpn-enter: this is protonvpn-run's helper. Use: protonvpn-run <command>" >&2
      exit 2
    fi
    exec ${pkgs.iproute2}/bin/ip netns exec ${netns} ${protonvpnInside} "$@"
  '';

  protonvpnRun = pkgs.writeShellScriptBin "protonvpn-run" ''
    if [ $# -eq 0 ]; then
      echo "Usage: protonvpn-run <command> [arguments]" >&2
      exit 2
    fi
    # mktemp makes it readable by me alone. $XDG_RUNTIME_DIR is in memory
    # and already mine alone; protonvpnResume deletes the file.
    envFile=$(${pkgs.coreutils}/bin/mktemp "''${XDG_RUNTIME_DIR:-/tmp}/protonvpn-run.XXXXXX") || exit 1
    ${pkgs.coreutils}/bin/env -0 > "$envFile"
    exec sudo -n ${protonvpnEnter} "$envFile" "$@"
  '';

  vpnDesktopItems = map (app: pkgs.makeDesktopItem {
    name = "protonvpn-${app.command}";
    desktopName = "${app.name} (VPN)";
    exec = "${protonvpnRun}/bin/protonvpn-run ${app.command}"
      + lib.optionalString (app ? mimeTypes) " %U";
    icon = app.icon or app.command;
    categories = [ "Network" ];
    mimeTypes = app.mimeTypes or [ ];
  }) apps;
in
{
  environment.systemPackages = [
    pkgs.wireguard-tools # wg, also handy for `wg show` troubleshooting
    protonvpnRun          # `protonvpn-run <cmd>`: runs a command inside the VPN namespace
  ] ++ vpnDesktopItems;

  # Passwordless sudo for protonvpnEnter alone (see above for why that
  # gives nothing away). Deliberately not for `ip netns exec ${netns} *`,
  # which this used to be: that rule runs any command as root, and only
  # protonvpn-run's good manners made it step down again.
  security.sudo.extraRules = [
    {
      users = [ username ];
      commands = [
        {
          command = "${protonvpnEnter}";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  # DNS inside the namespace: `ip netns exec` bind-mounts
  # /etc/netns/<name>/* over the matching /etc/* paths for whatever it
  # runs, leaving the host's resolv.conf alone. protonvpnInside (above)
  # makes sure programs really read it instead of asking nscd.
  environment.etc."netns/${netns}/resolv.conf".text = ''
    nameserver ${vpnDns}
  '';

  # The namespace, created once at boot with nothing in it but its own
  # loopback. A unit of its own, so restarting the tunnel (below) leaves
  # the namespace, and the apps running in it, in place.
  systemd.services.protonvpn-netns = {
    description = "ProtonVPN: network namespace";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iproute2 ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ip netns add ${netns}
      ip -n ${netns} link set lo up
    '';
    # Also after a start that failed, so the next one finds nothing in its
    # way.
    postStop = ''
      ip netns del ${netns} 2> /dev/null || true
    '';
  };

  # The tunnel: WireGuard's own way of putting one in a namespace
  # (wireguard.com/netns). The interface is made out here, on the host, and
  # then moved into the namespace. A WireGuard interface keeps sending its
  # encrypted packets from where it was made, so those leave through the
  # normal network, while everything inside the namespace sees just the
  # tunnel. That needs no link between the namespace and the host, and so
  # none of the NAT, forwarding and firewall rules such a link takes.
  #
  # Not wg-quick: it sets a tunnel up for the whole machine it runs on.
  # Only its `strip` is used, which prints the config without the lines
  # that are wg-quick's own (Address, DNS); the addresses are read from the
  # config and set here.
  systemd.services.protonvpn-wg = {
    description = "ProtonVPN: WireGuard tunnel inside network namespace";
    # network-online only matters for a config whose Endpoint is a name,
    # which is looked up once, here. Proton's have an address.
    after = [ "protonvpn-netns.service" "network-online.target" ];
    requires = [ "protonvpn-netns.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iproute2 pkgs.wireguard-tools ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -o pipefail
      conf=${wgConfPath}

      # Left behind by a start that failed halfway.
      ip link del ${wgInterface} 2> /dev/null || true
      ip -n ${netns} link del ${wgInterface} 2> /dev/null || true

      # "Address = 10.2.0.2/32", or several separated by commas.
      addresses=$(sed -E 's/#.*//' "$conf" \
        | sed -nE 's/^[[:space:]]*Address[[:space:]]*=//Ip' \
        | tr ',' '\n' \
        | sed -E 's/[[:space:]]//g; /^$/d')
      if [ -z "$addresses" ]; then
        echo "No Address line in $conf" >&2
        exit 1
      fi

      ip link add ${wgInterface} type wireguard
      wg-quick strip "$conf" | wg setconf ${wgInterface} /dev/stdin
      ip link set ${wgInterface} netns ${netns}

      for address in $addresses; do
        ip -n ${netns} address add "$address" dev ${wgInterface}
      done
      ip -n ${netns} link set ${wgInterface} up
      ip -n ${netns} route add default dev ${wgInterface}
      # IPv6 only if Proton gave the tunnel an IPv6 address. Without one
      # the namespace has no IPv6 at all, so nothing can leave over it.
      case "$addresses" in
        *:*) ip -n ${netns} -6 route add default dev ${wgInterface} ;;
      esac
    '';
    postStop = ''
      ip link del ${wgInterface} 2> /dev/null || true
      ip -n ${netns} link del ${wgInterface} 2> /dev/null || true
    '';
  };
}
