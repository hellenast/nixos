{ lib, pkgs, ... }:

# Self-hosted Beeper bridges (docs/beeper-bridges.md). Accounts connected
# through them don't count against Beeper's account limit, and they keep
# working in the Beeper apps as usual.
#
# Each bridge runs under Beeper's own bridge manager, `bbctl run`, which
# registers it with the account and writes its config (keeping it current
# with Beeper's template). The bridge binary itself comes from nixpkgs
# instead of the build bbctl would download (--custom-startup-command), so
# bridges update with the flake like everything else. Bridges connect out to
# Beeper over a websocket: nothing listens on the internet.
#
# No Google Chat: its bridge (mautrix-googlechat) hasn't had a release since
# July 2024, and against today's Google Chat it logs in but syncs no chats.
# That account stays on Beeper's own servers instead, within the free plan's
# limit.
let
  home = "/var/lib/beeper-bridges";
  bbctl = pkgs.callPackage ./pkgs/bbctl.nix { };

  # The bridgev2 ones use goolm, mautrix-go's pure-Go Olm, instead of libolm,
  # which nixpkgs marks insecure (its AES and Curve25519 code isn't
  # constant-time). Discord can't: its bridge is the older kind, on a mautrix
  # version whose encryption is libolm-only. It gets a libolm with that mark
  # lifted, for it alone — a global permittedInsecurePackages wouldn't merge
  # with apps/dev.nix's (nixpkgs config lists replace each other) and would
  # allow it system-wide.
  whatsapp = pkgs.mautrix-whatsapp.override { withGoolm = true; };
  signal = pkgs.mautrix-signal.override { withGoolm = true; };
  linkedin = pkgs.callPackage ./pkgs/mautrix-linkedin.nix { };
  olm = pkgs.olm.overrideAttrs (old: { meta = old.meta // { knownVulnerabilities = [ ]; }; });
  # Patched to bridge every server, and every channel in it, on its own: as
  # shipped, each server has to be asked for with a bot command, with no
  # setting for it.
  discord = (pkgs.mautrix-discord.override { inherit olm; }).overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./pkgs/mautrix-discord-all-servers.patch ];
  });

  # The Discord bridge's bridgev2 rewrite, unreleased (pkgs/mautrix-discord-v2.nix),
  # on trial on the second account: the old bridge's token logins there got
  # revoked by Discord within seconds, and its QR login always hit a captcha.
  # bbctl still writes the old bridge's config for type "discord" (and
  # takes the type from the bridge's registration, so another type name
  # wouldn't reach an existing bridge), so v2 bridges run under a bbctl whose
  # Discord template is the bridgev2 one (pkgs/bbctl-discord-v2.tpl.yaml). On
  # its first start the bridge migrates the old bridge's database in place.
  discordV2 = pkgs.callPackage ./pkgs/mautrix-discord-v2.nix { };
  # Older history comes in one batch of 50 messages every 2 minutes instead
  # of bbctl's every 20 seconds, which no setting changes: this bbctl is the
  # v2 Discord bridges' alone, so the shared template is edited.
  bbctlDiscordV2 = bbctl.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      cp ${./pkgs/bbctl-discord-v2.tpl.yaml} bridgeconfig/discord.tpl.yaml
      substituteInPlace bridgeconfig/bridgev2.tpl.yaml \
        --replace-fail "batch_delay: 20" "batch_delay: 120"
    '';
  });

  # One bridge per account type, except Discord: its old bridge takes one
  # login each, so the second Discord account got a second bridge, kept so
  # each account's data stays apart. The bridgev2 ones (WhatsApp, Signal,
  # LinkedIn) take any number of logins. Names are what Beeper shows in its
  # bridge list; bbctl wants them to start with "sh-".
  bridges = {
    sh-whatsapp = { type = "whatsapp"; command = lib.getExe whatsapp; };
    sh-discord = { type = "discord"; command = lib.getExe discord; };
    sh-discord2 = { type = "discord"; command = lib.getExe discordV2; bbctl = bbctlDiscordV2; };
    sh-linkedin = { type = "linkedin"; command = lib.getExe linkedin; };
    sh-signal = { type = "signal"; command = lib.getExe signal; };
  };

  # Written by `beeper-bbctl login`; until then the bridges have no account
  # to register with, so they don't start.
  loginMarker = "${home}/.logged-in";

  # bbctl as the bridges' user, with their data. `beeper-bbctl login` is
  # the one-time setup (docs/beeper-bridges.md); whoami/delete work as usual.
  beeperBbctl = pkgs.writeShellScriptBin "beeper-bbctl" ''
    set -e
    ${pkgs.util-linux}/bin/runuser -u beeper-bridges -- env HOME=${home} ${lib.getExe bbctl} "$@"
    if [ "$1" = login ]; then
      ${pkgs.util-linux}/bin/runuser -u beeper-bridges -- touch ${loginMarker}
      systemctl restart beeper-bridges.target
      echo "Bridges started: systemctl status 'beeper-bridge-*'"
    fi
  '';
in
{
  users.users.beeper-bridges = {
    isSystemUser = true;
    group = "beeper-bridges";
    inherit home;
    createHome = true;
  };
  users.groups.beeper-bridges = { };

  environment.systemPackages = [ beeperBbctl ];

  systemd.targets.beeper-bridges = {
    description = "Self-hosted Beeper bridges";
    wantedBy = [ "multi-user.target" ];
  };

  systemd.services = lib.mapAttrs' (name: bridge: lib.nameValuePair "beeper-bridge-${name}" {
    description = "Beeper bridge ${name} (${bridge.type})";
    wantedBy = [ "beeper-bridges.target" ];
    partOf = [ "beeper-bridges.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.ConditionPathExists = loginMarker;
    # Bridges convert some media (stickers, GIFs, voice) with ffmpeg.
    path = [ pkgs.ffmpeg ];
    environment.HOME = home;
    serviceConfig = {
      User = "beeper-bridges";
      Group = "beeper-bridges";
      WorkingDirectory = home;
      ExecStart = "${lib.getExe (bridge.bbctl or bbctl)} run --type ${bridge.type} --custom-startup-command ${bridge.command} ${name}";
      Restart = "always";
      RestartSec = 30;

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ home ];
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictSUIDSGID = true;
    };
  }) bridges;
}
