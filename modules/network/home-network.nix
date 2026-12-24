{ config, lib, pkgs, configRoot, isLaptop, ... }:

# Laptops: the few ports they open are open on the home network only. A
# laptop joins any network, a café's or a hotel's included, and there it
# accepts nothing and doesn't announce itself.
#
# At home, on that Wi-Fi's interface only:
#   - SSH, for the desktop's deploy-laptops (system/ssh.nix)
#   - mDNS (Avahi), so the laptop is <name>.local and finds hyena.local
#     (system/base.nix, apps/ai-memory.nix)
#   - Steam's local discovery (UDP 27036), so the desktop shows up in
#     Remote Play (gaming/steam.nix)
# Anywhere else all three are closed, and Avahi doesn't run at all: closing
# its port would only stop it answering, not announcing the hostname.
#
# Home is a connection to one of the Wi-Fi names in secrets/home-network.yaml
# (sops, so the names stay out of this public repo; docs/secrets.md shows
# how to add one), protected by a password (WPA2/WPA3). The laptop only
# joins its saved profile for that name, which holds the password, so a
# network that merely copies the name doesn't count. Anything it can't
# tell (no secret, NetworkManager not up yet, a cable) counts as away.
#
# NetworkManager runs the check each time a connection comes up or goes
# down, and the firewall runs it whenever it's (re)loaded, which empties
# the rules. `sudo home-network-firewall` runs it by hand; the journal
# (`journalctl -u NetworkManager-dispatcher`) says what it decided.
#
# The desktop never leaves home: there this module does nothing, and its
# ports stay as the other modules set them. Needs system/secrets.nix.
let
  # The firewall chain the home rules go in, checked before the final
  # refusal.
  chain = "nixos-fw-home";
  secret = config.sops.secrets.home-wifi.path;

  # Straight to ACCEPT, not the firewall's own nixos-fw-accept chain: it
  # deletes and recreates that one each time it loads, which fails while
  # this chain points at it, unless the stop commands below emptied it
  # first. A generation without them (a rollback to before this module)
  # would fail to load and end with the firewall off.
  homeRules = lib.concatMapStrings (rule: ''
    "$iptables" -w -A ${chain} -i "$device" ${rule} -j ACCEPT
  '') (
    map (port: "-p tcp --dport ${toString port}") config.services.openssh.ports
    ++ [
      "-p udp --dport 5353"   # mDNS
      "-p udp --dport 27036"  # Steam's local discovery
    ]
  );

  apply = pkgs.writeShellApplication {
    name = "home-network-firewall";
    runtimeInputs = [ pkgs.iptables pkgs.networkmanager config.systemd.package pkgs.util-linux pkgs.gnugrep pkgs.coreutils ];
    text = ''
      # From NetworkManager: <interface> <event>. Only connections coming
      # and going matter. From the firewall or by hand: no arguments.
      case "''${2:-up}" in
        up|down) ;;
        *) exit 0 ;;
      esac

      exec 9> /run/home-network.lock
      flock -w 30 9

      # The interfaces whose active connection is a home Wi-Fi with a
      # password.
      home=()
      if [ -r ${secret} ]; then
        while IFS=: read -r device type uuid; do
          [ "$type" = 802-11-wireless ] || continue
          security=$(nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2> /dev/null || true)
          case "$security" in
            wpa-psk|sae) ;;
            *) continue ;;
          esac
          ssid=$(nmcli -g 802-11-wireless.ssid connection show uuid "$uuid" 2> /dev/null || true)
          if [ -n "$ssid" ] && grep -qxF -- "$ssid" ${secret}; then
            home+=("$device")
          fi
        done < <(nmcli -t -f DEVICE,TYPE,UUID connection show --active 2> /dev/null || true)
      fi

      # The chain only exists while the firewall is up; when it comes up,
      # it runs this again.
      for iptables in iptables ip6tables; do
        "$iptables" -w -F ${chain} 2> /dev/null || continue
        for device in "''${home[@]}"; do
          ${homeRules}
        done
      done

      if [ "''${#home[@]}" -gt 0 ]; then
        echo "Home network on ''${home[*]}: SSH, mDNS and Steam discovery open there."
        systemctl start --no-block avahi-daemon.service
      else
        echo "Not on the home network: SSH, mDNS and Steam discovery closed, Avahi stopped."
        systemctl stop --no-block avahi-daemon.service avahi-daemon.socket
      fi
    '';
  };
in
{
  config = lib.mkIf isLaptop {
    sops.secrets.home-wifi.sopsFile = configRoot + "/secrets/home-network.yaml";

    # Closed everywhere by default; the home rules open them.
    services.openssh.openFirewall = false;
    # system/base.nix opens mDNS for every machine.
    services.avahi.openFirewall = lib.mkForce false;

    # Avahi starts at home only (above), not at boot. Its socket would
    # otherwise start it again on the first .local lookup anywhere.
    systemd.services.avahi-daemon.wantedBy = lib.mkForce [ ];
    systemd.sockets.avahi-daemon.wantedBy = lib.mkForce [ ];

    networking.firewall.extraCommands = ''
      for iptables in iptables ip6tables; do
        "$iptables" -w -N ${chain} 2> /dev/null || "$iptables" -w -F ${chain}
        "$iptables" -w -A nixos-fw -j ${chain}
      done
      ${apply}/bin/home-network-firewall || true
    '';
    networking.firewall.extraStopCommands = ''
      for iptables in iptables ip6tables; do
        "$iptables" -w -F ${chain} 2> /dev/null || true
      done
    '';

    networking.networkmanager.dispatcherScripts = [
      { source = "${apply}/bin/home-network-firewall"; type = "basic"; }
    ];

    environment.systemPackages = [ apply ];

    assertions = [{
      assertion = !config.networking.nftables.enable;
      message = "network/home-network.nix writes iptables rules; with nftables it needs rewriting.";
    }];
  };
}
