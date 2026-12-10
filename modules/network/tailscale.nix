{ ... }:

# Tailscale: a private network between this machine and the people it's
# shared with, with nothing opened to the internet. Its first use is the
# Private Ragnarok test server (its own repo,
# github.com/hellenast/niflheim-ragnarok; README, "Playing with friends"):
# friends accept a share of this machine and reach the game ports below on
# its Tailscale address. Log in once with `sudo tailscale up`.
{
  services.tailscale = {
    enable = true;
    # UDP 41641, so peers connect directly instead of through Tailscale's
    # relays.
    openFirewall = true;
  };

  # The Ragnarok test server's login, char and map ports, on the tailnet
  # only. The server is a VM (~/.local/share/private-ragnarok) that forwards
  # them from the host.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 6900 6121 5121 ];
}
