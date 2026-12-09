{
  # The Raspberry Pi's settings (docs/raspberry-pi.md). Separate from
  # variables.nix and hosts/, like the cloud server's: it shares none of the
  # desktop/laptop modules.

  hostname = "hyena-pi-3b";

  # SSH public keys allowed to log in as root. They're written into the SD
  # card image, so the Pi can be reached from its first boot without a
  # screen or keyboard, and deploys run over SSH from the desktop. The
  # contents of ~/.ssh/id_ed25519.pub.
  sshAuthorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGeUQOthXZXxpWrYU3YEvR/iqO2MZeP3RT3IymS8XZj2 hyena@hyena"
  ];

  # Where Pi-hole sends the queries it doesn't block. Quad9.
  dnsUpstreams = [ "9.9.9.9" "149.112.112.112" ];

  # The blocklists Pi-hole downloads, and refreshes every night. More can be
  # added here, or by hand in the dashboard (Lists).
  #
  # Pi-hole blocks whole domain names and nothing finer, so these are the
  # domain-level counterparts of the lists enabled in uBlock Origin in Zen,
  # plus what a browser extension never sees: the TV and the apps on it.
  # uBlock's cookie-notice, annoyance and social-widget lists have no
  # counterpart: they hide parts of pages, which DNS can't do.
  blocklists = [
    # --- The TV and apps ---
    {
      # Ads, trackers and telemetry across apps, phones and TVs, worldwide,
      # including the streaming services' own analytics hosts. The strict
      # edition; if it breaks something that matters, the plain one is the
      # same address with pro.txt.
      url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/pro.plus.txt";
      description = "HaGeZi Multi PRO++ (ads, tracking, telemetry; apps and TVs)";
    }
    {
      # LG's own ad, viewing-recognition and telemetry servers, every
      # country's. Pro++ already carries them; listed so they stay blocked
      # if that one is ever swapped out.
      url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/native.lgwebos.txt";
      description = "HaGeZi LG webOS tracker list (the TV's own ads and telemetry)";
    }
    {
      url = "https://raw.githubusercontent.com/Perflyst/PiHoleBlocklist/master/SmartTV.txt";
      description = "Perflyst's Smart-TV blocklist";
    }

    # --- uBlock Origin's lists, as domains ---
    {
      # AdGuard's own DNS build of: AdGuard Base, Mobile Ads, Tracking
      # Protection and Social Media, EasyList and EasyPrivacy.
      url = "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt";
      description = "AdGuard DNS filter (EasyList, EasyPrivacy, AdGuard base/mobile/tracking/social)";
    }
    {
      url = "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=0&mimetype=plaintext";
      description = "Peter Lowe's ad and tracking server list";
    }
    {
      url = "https://someonewhocares.org/hosts/zero/hosts";
      description = "Dan Pollock's hosts file";
    }
    {
      url = "https://malware-filter.gitlab.io/malware-filter/urlhaus-filter-hosts.txt";
      description = "URLhaus malicious URL blocklist";
    }
    {
      url = "https://malware-filter.gitlab.io/malware-filter/phishing-filter-hosts.txt";
      description = "Phishing URL blocklist";
    }
    # The next four are the browser lists themselves. Pi-hole takes the
    # rules in them that block a whole domain (a few hundred) and skips
    # the rest, so the dashboard shows them as partly invalid.
    {
      url = "https://ublockorigin.github.io/uAssetsCDN/filters/filters.min.txt";
      description = "uBlock filters (whole-domain rules only)";
    }
    {
      url = "https://ublockorigin.github.io/uAssetsCDN/filters/badware.min.txt";
      description = "uBlock filters - Badware risks (whole-domain rules only)";
    }
    {
      url = "https://ublockorigin.github.io/uAssetsCDN/filters/privacy.min.txt";
      description = "uBlock filters - Privacy (whole-domain rules only)";
    }
    {
      url = "https://filters.adtidy.org/extension/ublock/filters/9.txt";
      description = "AdGuard Spanish/Portuguese (whole-domain rules only)";
    }
  ];
}
