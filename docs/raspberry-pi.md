# The Raspberry Pi (`hyena-pi-3b`)

A Raspberry Pi 3B on the home network, running [Pi-hole](https://pi-hole.net): the DNS server the other devices ask, which answers ad and tracker names with nothing. Its whole system is `pi/` (`default.nix`, and its settings in `variables.nix`); like the cloud server it shares none of the desktop's modules.

The Pi has 1 GB of RAM, so it never builds anything. The desktop builds its system, as ARM software run through emulation (`boot.binfmt.emulatedSystems` in `modules/system/nix.nix`), and copies the result over SSH. Nearly all of it is downloaded prebuilt; the emulation only puts the configuration together.

## Installing

No screen or keyboard is needed: the SD card image is the Pi's finished system, with SSH on and the keys from `pi/variables.nix` (`sshAuthorizedKeys`) already in it.

1. Build the image, from `~/succubi-os` (`path:` so files not yet in git are included). The desktop needs the emulation first: `deploy` once after it was added.
   ```
   nix build path:.#pi-sd-image -o result-pi
   ```
2. Put the SD card in and find its device name (`/dev/sdX`, or `/dev/mmcblkN` in a built-in reader). **Everything on it is erased**, so check the size and model:
   ```
   lsblk -dpo NAME,SIZE,MODEL,TRAN
   ```
3. Write the image to the whole card, not to a partition of it:
   ```
   sudo dd if=result-pi/sd-image/hyena-pi-3b.img of=/dev/sdX bs=4M conv=fsync status=progress
   ```
4. Card into the Pi, network cable to the router, then power. The first boot takes a couple of minutes: it grows the system to fill the card and makes its SSH host keys.
5. Find its address. Many routers know it by name, so try `ssh root@hyena-pi-3b` first. Otherwise it's in the router's list of connected devices, or, from the desktop (a Pi 3B's hardware address starts with `b8:27:eb`):
   ```
   nix shell nixpkgs#nmap -c nmap -sn 192.168.1.0/24 >/dev/null; ip neigh | grep -i b8:27:eb
   ```
6. `ssh root@ADDRESS`.

## Using Pi-hole

1. **Give the Pi a fixed address**: in the router's DHCP settings, reserve the address it has now for it. A DNS server that changes address takes the whole network's name lookups with it.
2. **Check it answers**. A blocked name comes back as `0.0.0.0`:
   ```
   nix run nixpkgs#dig -- @ADDRESS doubleclick.net +short
   ```
3. **Make the network use it**: in the router's DHCP settings, set the DNS server it hands out to the Pi's address, and only that one (a second, ordinary one lets ads through whenever a device picks it). Devices switch as they reconnect.
4. **Do the same for IPv6**, if the connection has it: otherwise the router also hands out the provider's IPv6 DNS servers, and devices that pick one skip the Pi. Use the Pi's own IPv6 address, the one built from its hardware address (`ip -6 addr` on the Pi; the global one with `ff:fe` in the middle), as the only IPv6 DNS server. Routers hand it out in two ways, and both need it: DHCPv6 (often "DNS Delegate Type", set to manual) and router advertisements (often taken from a separate DNS page's IPv6 fields). On a device, `nmcli dev show` lists what it got: only the Pi's two addresses means it's done. The IPv6 address includes the prefix the provider assigned, so if the provider changes it, the router's IPv6 DNS needs the new one; until then devices fall back to the IPv4 one.

The dashboard is at `http://ADDRESS/`, without a password; it's only reachable from the home network. Pi-hole's own settings are fixed in `pi/default.nix` and read-only in the dashboard. Lists, allowed and blocked names, and per-device rules can also be edited in the dashboard, and those live on the Pi (`/var/lib/pihole`). A list removed from `pi/variables.nix` after the Pi has loaded it has to be deleted in the dashboard too.

- If the Pi is off, devices that only know its address can't look anything up. Putting the router's DNS setting back is the quick way out.
- A device on a VPN (the desktop's ProtonVPN apps, a VPN app on the TV) asks the VPN's DNS instead, and isn't filtered. A VPN set up on the router is different: the devices still ask the Pi. So is the Pi's own [VPN gateway](#the-vpn-gateway).

### What's blocked

`blocklists` in `pi/variables.nix`, downloaded again every night (`pihole-gravity-update`):

- **The lists enabled in uBlock Origin in Zen, as domains**: AdGuard's DNS filter (its DNS build of EasyList, EasyPrivacy and AdGuard's base, mobile, tracking and social lists), Peter Lowe's, Dan Pollock's, URLhaus and the phishing list, and the whole-domain rules of uBlock's own lists and of AdGuard Spanish/Portuguese.
- **For the TV and apps**: HaGeZi's Pro++ (ads, tracking and telemetry in apps and devices, any country), its LG webOS list (LG's ad, viewing-recognition and telemetry servers) and Perflyst's Smart-TV list.

Pi-hole blocks a whole domain name or nothing, which sets two limits:

- **uBlock's cookie-notice, annoyance and social-widget lists have no counterpart**: they hide parts of pages. The browser still needs uBlock.
- **Ads inside the streams stay**: Netflix, Disney+, YouTube, Prime Video and the like send their ads from the same servers as the video, so blocking one blocks the other. What goes away on the TV is LG's own ads and recommendations on the home screen, its viewing tracking, and the apps' analytics.

If an app stops working, the dashboard's Query Log filtered to the TV shows what was blocked for it; allowing a name there (Domains) is kept on the Pi.

## The VPN gateway

The Pi is also a second way out of the network. A device that uses the Pi as its gateway can be sent through ProtonVPN and back with one command on the Pi, without touching the device again. `pi/vpn-gateway.nix` sets it up; the command is `pi/vpn.sh`.

The desktop's ProtonVPN ([protonvpn.md](protonvpn.md)) picks apps. This one picks whole devices, including those that can't run a VPN app, like the TV.

### Setting it up

1. **Get a WireGuard config for the Pi** from ProtonVPN, one per country wanted: the steps are in [protonvpn.md](protonvpn.md#1-get-a-wireguard-config-from-protonvpn), with "Router" as the platform. Not the desktop's config: a config is one key, and two machines using the same one cut each other off. The one in use counts as a device on the ProtonVPN plan.
2. **Store it on the Pi** under a short name, then delete the download (it holds the private key):
   ```
   ssh root@ADDRESS vpn import us < ~/Downloads/THE-FILE.conf
   ```
   The first one stored is put to use at once. The configs live on the Pi only (`/var/lib/vpn-gateway/servers`, readable by root), not in this repo.
3. **Check the tunnel**. This prints the address and country it comes out at:
   ```
   ssh root@ADDRESS vpn test
   ```
4. **Make the device use the Pi as its gateway.** In the device's network settings, switch from automatic to manual and enter: the address it already has, the mask `255.255.255.0`, and the Pi's address as both gateway and DNS. Then reserve that address for the device in the router's DHCP settings, so nothing else is given it.
5. **Give it a name and switch it on**:
   ```
   ssh root@ADDRESS vpn name tv 192.168.1.60
   ssh root@ADDRESS vpn on tv
   ```
   On the device, [ip.me](https://ip.me) should now show ProtonVPN's address.

A device with the Pi as gateway that isn't switched on uses the normal connection, through the Pi and then the router.

**The whole network** needs every device to have the Pi as its gateway, which is the DHCP server's doing. Some routers let the gateway they hand out be changed; otherwise Pi-hole can be the DHCP server in the router's place (`dhcp` in its settings, not set up here). Until then `vpn on all` only reaches the devices set by hand.

### The command

On the Pi, as root (`ssh root@ADDRESS vpn ...` from the desktop):

| | |
|---|---|
| `vpn` | What goes through the VPN, and whether the tunnel is connected. |
| `vpn on NAME` or `vpn on 192.168.1.60` | Send that device through the VPN. |
| `vpn on all` | Send every device that uses the Pi as its gateway. |
| `vpn off NAME`, `vpn off 192.168.1.60` | Back to the normal connection. |
| `vpn off all` | The same for everything. |
| `vpn name NAME ADDRESS`, `vpn forget NAME` | Remember a device's address under a name, or forget it. |
| `vpn server` | The stored ProtonVPN servers; `*` marks the one in use. |
| `vpn server NAME` | Switch the tunnel to that one (another country). |
| `vpn import NAME < FILE`, `vpn remove NAME` | Store or delete a WireGuard config. |
| `vpn test` | The address and country the tunnel comes out at. |

Everything it's told is kept on the Pi (`/var/lib/vpn-gateway`) and applied again at startup. A switch takes effect at once; connections already open are cut, so they open again the new way.

### What to know

- **A switched-on device never falls back to the normal connection.** If the tunnel is down, or no server was chosen, it has no internet until the tunnel is back or it's switched off.
- **IPv6 is kept out of it.** The Pi only passes IPv4 on, while every device also has an IPv6 connection straight through the router, which would skip the VPN for any site that has IPv6. So a switched-on device is never given a usable IPv6 address for a name: its lookups are answered with one nothing can connect to, and it falls back to IPv4.
- **Name lookups go through the tunnel too**, to ProtonVPN's DNS, whichever DNS server the device or an app on it meant to ask (the TV's apps ask Google's). A streaming service that sees a viewer in Japan looking its names up from Brazil takes that for a proxy. The cost: Pi-hole's blocking doesn't apply to a device while it's switched on; ProtonVPN's own (NetShield, chosen when a config is made) does. Only encrypted lookups (DNS over HTTPS or TLS, which some browsers and phones use) can't be caught: for those, turn IPv6 off on the device.
- **Streaming services may still refuse it.** Netflix recognised ProtonVPN's Japanese addresses as a VPN (the catalogue changed, playing was refused) with lookups, traffic and IPv6 all in order. Which servers a service accepts changes; ProtonVPN's support knows the current ones.
- **Speed**: everything a switched-on device sends and receives passes through the Pi 3B, whose network port tops out at 100 Mbit/s and whose processor does the encryption. Fine for a stream; not the full line speed.
- **If the Pi is off**, the devices with it as gateway are offline, switched on or not.

## Deploying changes

From the desktop; it builds there and copies to the Pi:

```
nixos-rebuild switch --no-reexec --flake path:$HOME/succubi-os#hyena-pi-3b --target-host root@ADDRESS
```

(`--no-reexec`: otherwise it first builds the Pi's own copy of `nixos-rebuild` and runs that one, emulated.)

The SD image is only for the first install. A new card (or a dead one) is the same steps again, plus the dashboard's own edits, which are in `/var/lib/pihole/gravity.db`.

## What else could run on it

With 1 GB of RAM, not much of what `server/` holds:

- **The Beeper bridges** ([beeper-bridges.md](beeper-bridges.md)) might fit next to Pi-hole. Their patched builds would compile under emulation on the desktop, slowly.
- **The voice transcriber** doesn't: its Whisper model alone is about the size of the Pi's memory.
