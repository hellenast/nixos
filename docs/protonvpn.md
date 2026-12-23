# ProtonVPN

`modules/network/protonvpn.nix` gives per-app split tunnelling: a dedicated network namespace with its own WireGuard tunnel. Only apps started through a "<Name> (VPN)" launcher (or `protonvpn-run <cmd>`) use the VPN; everything else keeps the normal route.

- Which apps get a VPN launcher is the `apps` list near the top of `protonvpn.nix` (Vesktop and qBittorrent are there already). Edit it and redeploy; each entry gets a "<Name> (VPN)" launcher next to its normal one.
- The tunnel comes up by itself at every boot (`protonvpn-netns` and `protonvpn-wg` are both wanted by `multi-user.target`).
- The tunnel is the namespace's only connection. If it's down, a VPN app has no network at all; it can't fall back to my real address. Nothing links the namespace to the normal network: WireGuard sends its encrypted packets from the host, where the interface is made before it's moved in.
- Name lookups go through the tunnel too, to ProtonVPN's DNS. `protonvpn-run` hides the system's lookup service (nscd) from what it starts: that service runs outside the namespace and would ask my normal connection's DNS, showing my internet provider every site a VPN app looks up.
- Whole devices (the TV, a phone) go through ProtonVPN another way: the Raspberry Pi's gateway, with a config of its own ([raspberry-pi.md](raspberry-pi.md#the-vpn-gateway)).
- The WireGuard config (private key included) lives encrypted in `secrets/secrets.yaml` and is decrypted at activation into `/run/protonvpn/protonvpn.conf` (root-only, gone on reboot) by `modules/system/secrets.nix`. That needs the age private key installed first — see [secrets.md](secrets.md).

The rest of this page is the one-time setup, and how to swap in a new config later.

## 1. Get a WireGuard config from ProtonVPN

1. Log into [account.proton.me](https://account.proton.me) (or the ProtonVPN dashboard) in a browser.
2. Go to **Downloads -> WireGuard configuration**.
3. Set the platform to "Router" or "GNU/Linux" (any generic option works — I'm not using their native app).
4. Choose the country/server you want to route through. Note some locations require a paid plan, not the free tier.
5. Give the config a name if asked, then click **Create**. It downloads a `.conf` file, e.g. `protonvpn-XX-XX-123.conf`.

## 2. Encrypt it into secrets.yaml

```
cd ~/succubi-os
SOPS_AGE_KEY_FILE=/path/to/your/age/private/key sops secrets/secrets.yaml
```

This opens the decrypted contents in `$EDITOR`. Replace the `protonvpn-conf` value with the downloaded file's contents (keep the `|` block-literal form, indented the same as before), save, and quit — `sops` re-encrypts it on write. Delete the downloaded `.conf` file afterwards; it has my private key in plaintext and doesn't need to exist outside `secrets.yaml` once it's in there.

## 3. Deploy

The normal deploy ([deploying.md](deploying.md)) — it copies `secrets/` along with the modules:

```
deploy
```

Swapping in a new config when everything is already deployed still needs this rebuild: sops-nix only decrypts during activation, so copying `secrets.yaml` alone doesn't update `/run/secrets/protonvpn.conf`. Then restart the tunnel (step 4).

## 4. Start (or restart) the tunnel

```
sudo systemctl restart protonvpn-wg
sudo systemctl status protonvpn-netns protonvpn-wg
```

## 5. Verify it's actually working

```
sudo ip netns exec protonvpn wg show
protonvpn-run curl -s ifconfig.me
protonvpn-run id
```

`wg show` should list a "latest handshake" a few seconds or minutes old. `curl` should print the ProtonVPN server's IP, not my real one, and `id` my own user and groups, not root: `protonvpn-run` only borrows root to get into the namespace.

Name lookups: this name answers with the address of whichever DNS server asked for it. Inside the VPN that should be a ProtonVPN address, and differ from the one outside:

```
protonvpn-run getent ahostsv4 whoami.akamai.net | head -1
getent ahostsv4 whoami.akamai.net | head -1
```

To see the tunnel really is the only way out, stop it and try again; the request should fail instead of showing my real IP:

```
sudo systemctl stop protonvpn-wg
protonvpn-run curl -s --max-time 5 ifconfig.me    # fails: no network in there
sudo systemctl start protonvpn-wg
```

## 6. Launch VPN-only apps

Use the "<Name> (VPN)" entries in the app launcher (e.g. "Vesktop (VPN)") instead of the plain ones — those run through `protonvpn-run`. Which apps get one is controlled by the `apps` list near the top of `modules/network/protonvpn.nix`.

Magnet links and `.torrent` files open in "qBittorrent (VPN)" by themselves (`modules/home/apps/qbittorrent.nix` makes it their default handler). The plain "qBittorrent" launcher is still there and does not use the VPN. Only one qBittorrent runs at a time, so a link opened while the plain one is running is handed to that one: close it first.

## Changing server/country later

Repeat step 1 with a different server, then steps 2-4 to re-encrypt and redeploy. Same process if Proton ever rotates keys on me.

## Troubleshooting

- `protonvpn-wg.service` fails immediately, or `/run/secrets/protonvpn.conf` doesn't exist — the secret didn't decrypt. Check `sudo journalctl -u sops-nix` (or look for `setupSecrets` output during activation) and confirm `/var/lib/sops-nix/key.txt` actually exists and is the right key (`age-keygen -y /var/lib/sops-nix/key.txt` should print the public key listed in `.sops.yaml`).
- `protonvpn-netns` or `protonvpn-wg` failed — `sudo journalctl -u protonvpn-netns -u protonvpn-wg` has the actual `ip` or `wg` error. Both clean up after a failed start, so `sudo systemctl restart protonvpn-netns protonvpn-wg` is enough once the cause is fixed. "No Address line" means the `protonvpn-conf` secret isn't a WireGuard config from Proton's dashboard (it needs its `Address = ...` line).
- The tunnel is up but nothing loads inside the namespace — `sudo ip netns exec protonvpn wg show`. No "latest handshake" means Proton's server isn't answering: the key expired or was deleted in the dashboard (get a new config, steps 1-4), or this machine is offline. A handshake but no websites is DNS: the `DNS = ...` line of the config should be the `vpnDns` in `protonvpn.nix`.
- `protonvpn-run` says "couldn't hide nscd" — it refused to start something whose name lookups would have gone around the VPN. `ls -ld /run/nscd /var/empty` should show two folders.
- A VPN launcher does nothing — run its command in a terminal, e.g. `protonvpn-run vesktop`. "a password is required" means sudo's rule doesn't match `protonvpn-run`'s helper: deploy again, then log out and back in if the launcher still runs the old one. "Cannot open network namespace" means `protonvpn-netns` isn't running.
- A VPN-only GUI app looks wrong (huge cursor, missing tray icon, wrong theme) — it gets the environment `protonvpn-run` was started from, so compare with the same app started normally from the same place. `protonvpn-run env | sort` shows what it gets.
