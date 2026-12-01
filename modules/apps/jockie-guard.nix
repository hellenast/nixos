{ config, pkgs, lib, ... }:

# jockie-guard: keeps the bots of the "Rei do céu" Discord server on exactly
# the roles and permissions they need. People there keep handing them more on
# purpose (Jockie Music first of all); every 10 seconds this looks at each bot
# listed in `bots` below and puts back whatever was changed: its roles, the
# permissions of its own role, and its permissions in every channel and
# category. It also keeps slash commands to the command channels.
# jockie-guard/jockie-guard.py explains how, and covers setting the guard up
# on Discord's side.
#
# It acts as its own Discord bot, "Jockie Guard", which needs Administrator
# and a role above the ones it hands out. Its token is the one secret in
# secrets/jockie-guard.yaml, decrypted by sops-nix (system/secrets.nix) —
# docs/secrets.md.
#
# Starts at boot and runs for as long as the machine is on, so only one
# machine needs it: the laptops leave it out.
let
  # Roles go by id, not by name: someone who can edit a bot's roles can
  # probably rename a role too, or make another one with the same name.
  guild = "1342862457839812608";     # Rei do céu
  robo = "1496995566272643093";      # the ROBÔ role: every bot gets it
  security = "1378404297846296596";  # the Security role, ranked high, for the bots that kick and ban

  # Channels and categories go by id and by name, either one matching.
  # People there have deleted a channel and made it again, which gives it a
  # new id; the name alone would stop matching when it's renamed.
  cmds = [ "1498782128664740011" "「👾」cmds" ];  # where bot commands go
  cmdsMusica = [ "🎵・cmds-musica" ];  # made again on 2026-11-30: its new id isn't known here
  musicas = [ "🎶・Musicas" ];     # the voice channel whose chat also takes music commands; made again too
  info = [ "1498449703459749949" "➣   .com" ];      # category: welcome, leaving, rules, levels, ...
  suporte = [ "1515672678617448448" "➣  SUPORTE" ];  # category: where tickets are opened
  diversao = [ "1518296889420677341" "Diversão🎡" ]; # category: one channel per game bot
  mudae = [ "1573700100029554808" "🎰-mudae" ];
  poketwo = [ "1518297743704064000" "🐰poketwo" ];
  akinator = [ "1518306637788610580" "🧞‍♂️akinator🧞‍♂️" ];
  gachableach = [ "1574115902922948619" "🔄-gachableach" ];

  # The same permissions in each of these places (lists like the ones above).
  inPlaces = places: permissions: lib.genAttrs (lib.concatLists places) (_: permissions);

  # Enough to read commands in a channel and answer them.
  text = [ "VIEW_CHANNEL" "SEND_MESSAGES" "EMBED_LINKS" "READ_MESSAGE_HISTORY" "USE_EXTERNAL_EMOJIS" ];
  # Enough to join a voice channel and play.
  voice = [ "VIEW_CHANNEL" "CONNECT" "SPEAK" "USE_VAD" ];
  # What a game bot gets in its own channel.
  game = text ++ [ "ADD_REACTIONS" "ATTACH_FILES" ];

  # The permissions that are about writing in a channel, and the ones that
  # only exist server-wide (a channel can't grant or deny those).
  speaking = [
    "SEND_MESSAGES" "SEND_MESSAGES_IN_THREADS" "SEND_TTS_MESSAGES" "SEND_VOICE_MESSAGES" "SEND_POLLS"
    "CREATE_PUBLIC_THREADS" "CREATE_PRIVATE_THREADS"
  ];
  serverWide = [
    "KICK_MEMBERS" "BAN_MEMBERS" "ADMINISTRATOR" "MANAGE_GUILD" "VIEW_AUDIT_LOG" "VIEW_GUILD_INSIGHTS"
    "CHANGE_NICKNAME" "MANAGE_NICKNAMES" "MANAGE_GUILD_EXPRESSIONS" "MODERATE_MEMBERS"
    "VIEW_CREATOR_MONETIZATION_ANALYTICS" "CREATE_GUILD_EXPRESSIONS"
  ];

  # A bot that works all over the server (moderation, tickets, welcome
  # messages): its own role holds exactly `needs`, without Administrator. In
  # every channel it keeps the part of `needs` that isn't about writing, so
  # it still sees and moderates everything, but it can only write — and so
  # only answer commands — in `speaksIn` (channels or whole categories).
  utility = { name, id, needs, speaksIn ? [ cmds ], extraRoles ? [ ] }: {
    inherit name id;
    roles = [ robo ] ++ extraRoles;
    own_role = needs;
    everywhere = lib.subtractLists (speaking ++ serverWide) needs;
    channels = inPlaces speaksIn (lib.intersectLists speaking needs);
  };

  # What each bot should have, and nothing more. A key left out is left
  # alone (the script's header lists them all). `roles` are the ones besides
  # the bot's own role, which Discord makes anew every time the bot is
  # invited and which nobody can take away.
  bots = [
    # --- Music and games: one channel each, and nothing anywhere else. Their
    # own role is kept empty; the channel entries give them all they have.
    {
      # Every Jockie Music there is ("Jockie Music", "Jockie Music (1)", ...),
      # whichever of them is in the server, as soon as it's invited.
      name = "Jockie Music";
      match = "Jockie Music";
      roles = [ robo ];
      channels = inPlaces [ cmdsMusica musicas ] text;
      inherit voice;
      own_role = [ ];
    }
    {
      name = "Mudae";
      id = "432610292342587392";
      roles = [ robo ];
      channels = inPlaces [ mudae ] (game ++ [ "MANAGE_MESSAGES" ]);
      own_role = [ ];
    }
    {
      name = "Pokétwo";
      id = "716390085896962058";
      roles = [ robo ];
      channels = inPlaces [ poketwo ] (game ++ [ "MANAGE_MESSAGES" ]);
      own_role = [ ];
    }
    {
      name = "Poké-Name";
      id = "874910942490677270";
      roles = [ robo ];
      channels = inPlaces [ poketwo ] (game ++ [ "MANAGE_MESSAGES" ]);
      own_role = [ ];
    }
    {
      name = "Aki";
      id = "356065937318871041";
      roles = [ robo ];
      channels = inPlaces [ akinator ] (game ++ [ "MANAGE_MESSAGES" ]);
      own_role = [ ];
    }
    {
      name = "Bleach Bot";
      id = "1305590342015516703";
      roles = [ robo ];
      channels = inPlaces [ gachableach ] game;
      own_role = [ ];
    }

    # --- Moderation and utility. These four were invited as Administrator;
    # they now hold what each one needs instead.
    (utility {
      name = "Dyno";
      id = "155149108183695360";
      # The list in Dyno's FAQ for running it without Administrator
      # (docs.dyno.gg/en/faq), plus seeing channels, reactions, emojis, files,
      # and the audit log, which its action log reads.
      needs = game ++ [
        "SEND_MESSAGES_IN_THREADS" "CREATE_PUBLIC_THREADS" "CREATE_PRIVATE_THREADS" "MANAGE_MESSAGES"
        "MANAGE_THREADS" "MANAGE_WEBHOOKS" "MANAGE_NICKNAMES" "KICK_MEMBERS" "BAN_MEMBERS"
        "MODERATE_MEMBERS" "MANAGE_ROLES" "MANAGE_CHANNELS" "VIEW_AUDIT_LOG"
      ];
    })
    (utility {
      name = "Tickets v2";
      id = "1325579039888511056";
      # The bot's own list: docs.tickets.bot/miscellaneous/permissions-explained.
      needs = game ++ [
        "MANAGE_CHANNELS" "MANAGE_ROLES" "MANAGE_WEBHOOKS" "MANAGE_THREADS" "SEND_TTS_MESSAGES"
        "SEND_MESSAGES_IN_THREADS" "CREATE_PUBLIC_THREADS" "CREATE_PRIVATE_THREADS" "PIN_MESSAGES"
        "MENTION_EVERYONE" "USE_APPLICATION_COMMANDS" "USE_EXTERNAL_STICKERS" "SEND_VOICE_MESSAGES"
      ];
      speaksIn = [ cmds suporte ];
    })
    (utility {
      name = "Sapphire";
      id = "678344927997853742";
      # Sapphire publishes no list: this is what its invite asks for,
      # without Administrator.
      needs = game ++ [
        "KICK_MEMBERS" "BAN_MEMBERS" "MODERATE_MEMBERS" "MANAGE_NICKNAMES" "CHANGE_NICKNAME" "MANAGE_ROLES"
        "MANAGE_CHANNELS" "MANAGE_GUILD" "MANAGE_WEBHOOKS" "MANAGE_GUILD_EXPRESSIONS" "MANAGE_MESSAGES"
        "VIEW_AUDIT_LOG" "MENTION_EVERYONE" "MUTE_MEMBERS"
      ];
    })
    (utility {
      name = "Loritta";
      id = "297153970613387264";
      # Loritta publishes no list either: this is what she was invited with,
      # without Administrator and without what she has no use for here
      # (muting and moving people in voice, text-to-speech, threads, ...).
      needs = game ++ [
        "KICK_MEMBERS" "BAN_MEMBERS" "MODERATE_MEMBERS" "MANAGE_NICKNAMES" "CHANGE_NICKNAME" "MANAGE_ROLES"
        "MANAGE_CHANNELS" "MANAGE_GUILD" "MANAGE_WEBHOOKS" "MANAGE_GUILD_EXPRESSIONS" "MANAGE_MESSAGES"
        "VIEW_AUDIT_LOG"
      ];
      # She writes the welcome, leaving and level-up messages.
      speaksIn = [ cmds info ];
    })

    # --- These two never had Administrator; same treatment.
    (utility {
      name = "DISBOARD";
      id = "302050872383242240";
      needs = text ++ [ "CREATE_INSTANT_INVITE" ];
    })
    (utility {
      name = "Captcha.bot";
      id = "512333785338216465";
      extraRoles = [ security ];
      needs = game ++ [ "KICK_MEMBERS" "BAN_MEMBERS" "MANAGE_ROLES" "MANAGE_CHANNELS" "MANAGE_MESSAGES" ];
    })

    # --- These three stay Administrator, so only their roles are pinned:
    # RaidProtect's documentation asks for it (raidprotect.bot/en/docs), and
    # it's all the roles of the other two hold. An Administrator can't be
    # limited to any channel.
    { name = "RaidProtect"; id = "466578580449525760"; roles = [ robo security ]; }
    { name = "Security"; id = "651095740390834176"; roles = [ robo security ]; }
    { name = "GS Defender"; id = "1037108339538153584"; roles = [ robo security ]; }
  ];

  # People whose roles are kept the same way, found by their Discord
  # username. The guard can only give and take roles ranked below its own
  # highest one: a role above that is left as it is, and the log says so.
  people = [
    {
      name = "Hellena";
      user = "hellenastinger";
      roles = [
        "1342872474374901770"  # DESENVOLVEDORES
        "1495544698964807720"  # Membro
      ];
      # Left as they are, with or without: DONO, and the level roles, which
      # a bot hands out as she chats and would hand out again.
      ignore = [
        "1503156514574176388"  # DONO
        "1517184150723887226"  # ♱ Novato perdido ♰️
        "1517184151587917977"  # ✧ Astronauta ✧
        "1517184150270902543"  # ✭ Servo Galáctico ✭
        "1517184149612396655"  # ✘ Divindade Suprema ✘
        "1517184148471550132"  # ༒ Guardião Celestial ༒
        "1517184147456786613"  # ❦ Deus Cósmico ❦
      ];
    }
  ];

  settings = pkgs.writeText "jockie-guard.json" (builtins.toJSON {
    inherit guild;
    bots = bots ++ people;
    interval = 10;
    # Slash commands, whichever bot's, only work here.
    commands_only_in = lib.concatLists [ cmds cmdsMusica musicas diversao suporte ];
  });
in
{
  sops.secrets."discord-jockie-guard-token" = {
    sopsFile = ../../secrets/jockie-guard.yaml;
    restartUnits = [ "jockie-guard.service" ];
  };

  systemd.services.jockie-guard = {
    description = "Keep the Rei do céu bots on the roles and permissions they need";
    wantedBy = [ "multi-user.target" ];
    # Not network-online.target: the script retries until Discord answers,
    # and waiting for the network would only slow the boot down.
    after = [ "network.target" ];

    environment.PYTHONUNBUFFERED = "1";

    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${./jockie-guard/jockie-guard.py} ${settings}";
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
