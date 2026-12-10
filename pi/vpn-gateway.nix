{ lib, pkgs, ... }:

# The Pi as a second way out of the home network: devices that use it as
# their gateway can be sent through a ProtonVPN tunnel, one by one or all
# together, with the `vpn` command (vpn.sh). Setup and use:
# docs/raspberry-pi.md.
#
# Nothing here says which devices or which ProtonVPN server: both are
# chosen with the command and kept on the Pi (/var/lib/vpn-gateway), along
# with the WireGuard configs, which hold a private key and so stay out of
# this repo. With no server and no device chosen, the Pi just passes on
# what's sent to it, to the router.
let
  wg = "wg-proton";
  # The routing table of the devices on the VPN. Any free number.
  table = "51820";
  # Pi-hole's API, on the dashboard's port (services.pihole-web.ports in
  # default.nix). From the Pi itself it asks for no password.

  # ProtonVPN's DNS server, reachable only through the tunnel; the same
  # address in every config they hand out (its DNS line).
  vpnDns = "10.2.0.1";
  # Where the resolver for the devices on the VPN listens. Port 53 is
  # Pi-hole's.
  dnsPort = 5354;

  vpn = pkgs.writeShellApplication {
    name = "vpn";
    runtimeInputs = with pkgs; [
      iproute2
      wireguard-tools
      conntrack-tools
      iptables
      iputils
      procps
      util-linux
      curl
      jq
      gawk
      gnused
      gnugrep
      coreutils
    ];
    text = ''
      WG=${wg}
      TABLE=${table}
      STATE=/var/lib/vpn-gateway
      PIHOLE=http://127.0.0.1/api
      VPN_DNS=${vpnDns}
      DNS_PORT=${toString dnsPort}
    '' + builtins.readFile ./vpn.sh;
  };
in
{
  environment.systemPackages = [
    vpn
    pkgs.wireguard-tools # wg, for `wg show`
  ];

  # At startup: the routing rules, the tunnel, and Pi-hole's part.
  systemd.services.vpn-gateway = {
    description = "VPN gateway: routing rules and the ProtonVPN tunnel";
    after = [ "network-online.target" "pihole-ftl.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${lib.getExe vpn} start";
    };
  };

  # The resolver of the devices on the VPN: their lookups are turned to it
  # by the `vpn` command's rules, and it asks ProtonVPN's DNS through the
  # tunnel, so the names resolve as seen from the tunnel's country, not
  # from here. It hands out no IPv6 addresses (the Pi passes no IPv6 on).
  # Pi-hole's blocking doesn't apply to these lookups; ProtonVPN's own
  # (NetShield, chosen when a config is made) does. With the tunnel down it
  # has nobody to ask, like the devices themselves.
  systemd.services.vpn-dns = {
    description = "VPN gateway: DNS through the tunnel";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.dnsmasq}/bin/dnsmasq"
        "--keep-in-foreground"
        "--port=${toString dnsPort}"
        "--no-resolv"
        "--no-hosts"
        "--server=${vpnDns}"
        # Every IPv6 lookup is answered "::", an address nothing can
        # connect to. Not left empty (--filter-AAAA): the TV's Netflix app
        # doesn't take an empty answer, and asks again without end.
        "--address=/#/::"
        "--cache-size=2000"
        "--pid-file="
        "--user=nobody"
        "--group=nogroup"
      ];
      Restart = "always";
      RestartSec = 2;
    };
  };

  networking.firewall = {
    allowedUDPPorts = [ dnsPort ];
    allowedTCPPorts = [ dnsPort ];
    # Answers from the internet arrive through the tunnel, while the Pi's
    # own way to those addresses is the router. The strict check would
    # drop them for coming in "the wrong way".
    checkReversePath = "loose";

    extraCommands = ''
      # Nothing is offered to the tunnel's side: not SSH, not the dashboard,
      # not DNS. Only answers come in.
      iptables -w -I nixos-fw 1 -i ${wg} -m conntrack ! --ctstate RELATED,ESTABLISHED -j nixos-fw-refuse

      iptables -w -N vpn-gateway 2> /dev/null || iptables -w -F vpn-gateway
      iptables -w -A vpn-gateway -i ${wg} -m conntrack ! --ctstate RELATED,ESTABLISHED -j DROP
      iptables -w -C FORWARD -j vpn-gateway 2> /dev/null || iptables -w -A FORWARD -j vpn-gateway

      # ProtonVPN knows one address, the tunnel's: what the devices send
      # leaves under it.
      iptables -w -t nat -N vpn-gateway 2> /dev/null || iptables -w -t nat -F vpn-gateway
      iptables -w -t nat -A vpn-gateway -o ${wg} -j MASQUERADE
      iptables -w -t nat -C POSTROUTING -j vpn-gateway 2> /dev/null || iptables -w -t nat -A POSTROUTING -j vpn-gateway

      # The tunnel carries smaller packets than the network (1420 bytes
      # against 1500). Connections are told so as they open, not left to
      # find out from packets that don't arrive.
      iptables -w -t mangle -N vpn-gateway 2> /dev/null || iptables -w -t mangle -F vpn-gateway
      iptables -w -t mangle -A vpn-gateway -o ${wg} -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
      iptables -w -t mangle -A vpn-gateway -i ${wg} -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
      iptables -w -t mangle -C FORWARD -j vpn-gateway 2> /dev/null || iptables -w -t mangle -A FORWARD -j vpn-gateway
    '';
    extraStopCommands = ''
      iptables -w -D FORWARD -j vpn-gateway 2> /dev/null || true
      iptables -w -F vpn-gateway 2> /dev/null || true
      iptables -w -X vpn-gateway 2> /dev/null || true
      iptables -w -t nat -D POSTROUTING -j vpn-gateway 2> /dev/null || true
      iptables -w -t nat -F vpn-gateway 2> /dev/null || true
      iptables -w -t nat -X vpn-gateway 2> /dev/null || true
      iptables -w -t mangle -D FORWARD -j vpn-gateway 2> /dev/null || true
      iptables -w -t mangle -F vpn-gateway 2> /dev/null || true
      iptables -w -t mangle -X vpn-gateway 2> /dev/null || true
    '';
  };
}
