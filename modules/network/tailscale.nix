{ config, lib, ... }:

# Tailscale: a private network between this machine and the people it's
# shared with, with nothing opened to the internet. Its first use is the
# Private Ragnarok test server (its own repo,
# github.com/hellenast/niflheim-ragnarok; README, "Playing with friends"):
# friends accept a share of this machine and reach the game ports below on
# its Tailscale address. Log in once with `sudo tailscale up`.
let
  # The ports open to the tailnet: the Ragnarok ones below, and nothing
  # else.
  firewall = config.networking.firewall;
  tailnet = firewall.interfaces.tailscale0;
  chain = "nixos-fw-tailscale";
  # The rules below end in built-in targets (ACCEPT, LOG, DROP, REJECT),
  # never in the NixOS firewall's own chains (nixos-fw-accept,
  # nixos-fw-log-refuse). The firewall deletes and recreates those each
  # time it loads, which fails while another chain points at them; only
  # the stop commands below empty this one first. A generation without
  # them (a rollback to before this module, or one that leaves it out)
  # would fail to load and end with the firewall off.
  accept = proto: ports: lib.concatMapStrings (port: ''
    "$iptables" -w -A ${chain} -p ${proto} --dport ${toString port} -j ACCEPT
  '') ports;
  # What nixos-fw-log-refuse does: a log line for new TCP connections,
  # then dropped, or rejected where the firewall is set to.
  refuse = lib.optionalString firewall.logRefusedConnections ''
    "$iptables" -w -A ${chain} -p tcp --syn -j LOG --log-level info --log-prefix "refused connection: "
  '' + (if firewall.rejectPackets then ''
    "$iptables" -w -A ${chain} -p tcp ! --syn -j REJECT --reject-with tcp-reset
    "$iptables" -w -A ${chain} -j REJECT
  '' else ''
    "$iptables" -w -A ${chain} -j DROP
  '');
in
{
  services.tailscale = {
    enable = true;
    # UDP 41641, so peers connect directly instead of through Tailscale's
    # relays.
    openFirewall = true;
    # tailscaled leaves the firewall to NixOS. By default it adds rules of
    # its own ahead of the NixOS firewall, and the first accepts everything
    # that arrives through Tailscale: every friend the machine is shared
    # with could reach every service listening on it, whatever the firewall
    # below says. The cost: no subnet routing or exit node from here,
    # which this machine doesn't do.
    extraSetFlags = [ "--netfilter-mode=off" ];
  };

  # The Ragnarok test server's login, char and map ports, on the tailnet
  # only. The server is a VM (that repo's local/ folder) that forwards
  # them from the host.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 6900 6121 5121 ];

  # And only those. The ports other modules open for every network
  # (ALVR's, Steam's) would otherwise be open over Tailscale too. Checked
  # first: what arrives through Tailscale is answered (replies to this
  # machine's own connections), let in on the ports above, or refused.
  networking.firewall.extraCommands = ''
    for iptables in iptables ip6tables; do
      "$iptables" -w -N ${chain} 2> /dev/null || "$iptables" -w -F ${chain}
      "$iptables" -w -A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
      ${accept "tcp" tailnet.allowedTCPPorts}${accept "udp" tailnet.allowedUDPPorts}
      ${refuse}
      "$iptables" -w -I nixos-fw 1 -i tailscale0 -j ${chain}
    done
  '';
  networking.firewall.extraStopCommands = ''
    for iptables in iptables ip6tables; do
      "$iptables" -w -F ${chain} 2> /dev/null || true
    done
  '';
}
