{ config, lib, pkgs, modulesPath, ... }:

# hyena-pi-3b: a Raspberry Pi 3B at home, running Pi-hole for the home
# network — see docs/raspberry-pi.md. Like the cloud server (server/), it
# shares nothing with the desktop and laptop configs (no desktop, no
# home-manager) and is deployed from the desktop over SSH.
#
# It has 1 GB of RAM and four slow cores, so nothing is ever built on it:
# the desktop builds its system (ARM emulation, modules/system/nix.nix) and
# copies the result over. The first install is an SD card image built from
# this same configuration (`nix build path:.#pi-sd-image`), with SSH on and
# the keys below already in it.
let
  vars = import ./variables.nix;
in
{
  imports = [
    # The SD card layout and boot chain for 64-bit Raspberry Pis: the Pi's
    # firmware and U-Boot on a small FAT partition, the system on an ext4
    # one that grows to fill the card on first boot. It also makes
    # `system.build.sdImage`, and has to stay imported after installing:
    # it's what defines the root filesystem and the boot loader.
    "${modulesPath}/installer/sd-card/sd-image-aarch64.nix"
    # Devices sent through ProtonVPN, and the `vpn` command that picks them.
    ./vpn-gateway.nix
  ];

  # The image module pulls in the installer's rescue tools and filesystems
  # (ZFS, btrfs, XFS, ...). Nothing here uses them.
  disabledModules = [ "${modulesPath}/profiles/base.nix" ];
  # It also brings every vendor's firmware (over 1 GB on the card, and sent
  # again at each update). The Pi's Ethernet, USB and SD card need none.
  # Wi-Fi and Bluetooth would: pkgs.raspberrypiWirelessFirmware.
  hardware.enableRedistributableFirmware = lib.mkForce false;

  assertions = [{
    assertion = vars.sshAuthorizedKeys != [ ];
    message = "pi/variables.nix: add an SSH public key to sshAuthorizedKeys, or nobody can log in to the Pi.";
  }];

  nixpkgs.hostPlatform = "aarch64-linux";
  networking.hostName = vars.hostname;
  time.timeZone = (import ../variables.nix).timeZone;
  i18n.defaultLocale = "en_US.UTF-8";
  # The NixOS release first installed here; like the desktop's, never bump it.
  system.stateVersion = "26.11";

  # --- SD card image ---
  # A plain .img, ready for dd. The default compresses it with zstd, which
  # under emulation takes longer than writing the extra bytes.
  sdImage.compressImage = false;
  image.baseName = lib.mkForce vars.hostname;

  # The image module's first-boot step that grows the system to fill the
  # card, with the partition number read right. Its own script takes it
  # from `lsblk -o MAJ:MIN`, which util-linux 2.42 pads with spaces, and
  # sfdisk then refuses it ("failed to parse partition number: '2  '"). The
  # system stayed at the image's 2 GB, completely full: no blocklists, no
  # DNS settings of its own, no clock.
  systemd.services.expand-root-partition = {
    path = with pkgs; [ util-linux parted e2fsprogs ];
    script = lib.mkForce ''
      rootPart=$(findmnt -n -o SOURCE /)
      bootDevice=$(lsblk -npo PKNAME "$rootPart" | tr -d '[:space:]')
      partNum=$(lsblk -npo PARTN "$rootPart" | tr -d '[:space:]')
      echo ",+," | sfdisk -N"$partNum" --no-reread "$bootDevice"
      partprobe
      resize2fs "$rootPart"
    '';
  };

  # --- Network ---
  # The Ethernet port, with an address from the router. A DNS server needs
  # one that never changes: reserve it for the Pi in the router's DHCP
  # settings (docs/raspberry-pi.md). No Wi-Fi: it would need its password
  # in the image, and a wired DNS server is the more reliable one.
  networking.useDHCP = true;
  networking.firewall.enable = true;

  # --- SSH ---
  # Keys only. Root has no password, so there's no logging in at a screen
  # and keyboard either; if SSH is ever lost, the U-Boot menu on HDMI offers
  # the previous generations.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };
  users.users.root.openssh.authorizedKeys.keys = vars.sshAuthorizedKeys;

  # --- Pi-hole ---
  # DNS for the home network, answering blocked names with nothing. The
  # dashboard is at http://<the Pi's address>/, without a password:
  # it's only reachable from the home network. Settings are fixed here
  # (pihole.toml is read-only); lists and per-device rules can also be
  # edited in the dashboard, and live in /var/lib/pihole.
  services.pihole-ftl = {
    enable = true;
    openFirewallDNS = true;
    openFirewallWebserver = true;
    lists = vars.blocklists;
    # The query history is the one thing that keeps growing on the card.
    queryLogDeleter = {
      enable = true;
      age = 30;
    };
    settings = {
      dns.upstreams = vars.dnsUpstreams;
      # Answer every device on the home network, and nothing routed in from
      # elsewhere.
      dns.listeningMode = "LOCAL";
      # No limit on how much one device may ask. The default refuses a
      # device everything once it passes 1000 lookups in a minute, and it
      # stays refused for as long as it keeps asking. The TV's Netflix app
      # got there by itself, re-asking for the IPv6 addresses the VPN
      # gateway withholds, and then couldn't find its video servers.
      dns.rateLimit = {
        count = 0;
        interval = 0;
      };
    };
  };
  services.pihole-web = {
    enable = true;
    ports = [ 80 ];
  };

  # Pi-hole downloads the blocklists when it starts, and the Pi stays on for
  # months. This fetches them again every night (several change daily, the
  # malware and phishing ones above all); DNS keeps answering meanwhile.
  systemd.services.pihole-gravity-update = {
    description = "Refresh Pi-hole's blocklists";
    # After the setup at startup, never alongside it. The Pi has no clock
    # of its own: it boots with the time it last knew, and when the real one
    # arrives past 04:30 this timer fires at once, while the setup is still
    # making the same database. Both then fail on its lock.
    after = [ "network-online.target" "pihole-ftl.service" "pihole-ftl-setup.service" ];
    wants = [ "network-online.target" ];
    requisite = [ "pihole-ftl.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = config.services.pihole-ftl.user;
      Group = config.services.pihole-ftl.group;
      ExecStart = "${lib.getExe config.services.pihole-ftl.piholePackage} -g";
    };
    startAt = "*-*-* 04:30:00";
  };
  systemd.timers.pihole-gravity-update.timerConfig.RandomizedDelaySec = "30min";

  # --- Nix ---
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    # Deploys copy builds in as root over SSH.
    trusted-users = [ "root" ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  # Few generations in the boot menu: each keeps its system on the card.
  boot.loader.generic-extlinux-compatible.configurationLimit = 5;

  # --- Memory and the SD card ---
  # Compressed in-RAM swap, as on the desktop (system/memory.nix): there's
  # 1 GB, and swapping to an SD card wears it out.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
  };
  services.journald.settings.Journal.SystemMaxUse = "100M";
  # The NixOS manual would be rebuilt, under emulation, at every change of
  # an option; nobody reads it on the Pi.
  documentation.enable = false;

  environment.systemPackages = with pkgs; [ htop ];
}
