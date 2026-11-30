{ config, pkgs, ... }:

# jockie-guard: keeps the Jockie Music bot in the "Rei do céu" Discord server
# on exactly two roles, "ROBÔ" and "Jockie Music". People there keep piling
# other roles onto it on purpose; every 10 seconds this looks at the bot's
# roles and puts them back (jockie-guard/jockie-guard.py, which also covers
# setting the bot up on Discord's side).
#
# It acts as its own Discord bot, "Jockie Guard", which needs Manage Roles
# and a role above the two it hands out. Its token is the one secret in
# secrets/jockie-guard.yaml, decrypted by sops-nix (system/secrets.nix) —
# docs/secrets.md.
#
# Starts at boot and runs for as long as the machine is on, so only one
# machine needs it: the laptops leave it out.
{
  sops.secrets."discord-jockie-guard-token" = {
    sopsFile = ../../secrets/jockie-guard.yaml;
    restartUnits = [ "jockie-guard.service" ];
  };

  systemd.services.jockie-guard = {
    description = "Keep Jockie Music on the ROBÔ and Jockie Music roles";
    wantedBy = [ "multi-user.target" ];
    # Not network-online.target: the script retries until Discord answers,
    # and waiting for the network would only slow the boot down.
    after = [ "network.target" ];

    # Everything by id, not by name: someone who can edit the bot's roles can
    # probably rename the server or a role too, and names would stop
    # matching.
    environment = {
      GUILD_ID = "1342862457839812608";  # Rei do céu
      # ROBÔ, Jockie Music
      ALLOWED_ROLES = "1496995566272643093,1576386425132155013";
      # The Jockie Music bot. A search by name would also find Jockie Guard.
      JOCKIE_USER_ID = "411916947773587456";
      INTERVAL = "10";
      PYTHONUNBUFFERED = "1";
    };

    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${./jockie-guard/jockie-guard.py}";
      Restart = "always";
      RestartSec = 10;

      # A throwaway user that can't read /run/secrets: systemd hands it the
      # token as a credential, which the script picks up from
      # $CREDENTIALS_DIRECTORY.
      DynamicUser = true;
      LoadCredential = "token:${config.sops.secrets."discord-jockie-guard-token".path}";

      # It only ever talks to discord.com.
      ProtectHome = true;
      PrivateDevices = true;
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
    };
  };
}
