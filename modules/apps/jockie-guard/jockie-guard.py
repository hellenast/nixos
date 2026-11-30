#!/usr/bin/env python3
"""Keep a Discord server's bots on exactly the roles and permissions they need.

In the "Rei do céu" server people keep handing bots (Jockie Music first of
all) roles and permissions on purpose. Every `interval` seconds this looks
at each bot in its config and puts back whatever was changed:

  Roles        exactly the bot's `roles`, plus the role Discord made for it
               (its own role), which nobody can give or take away. Roles in
               `ignore` are left as they are, given or not.

  Channels     the bot gets a permission entry of its own on every channel
               and category ("folder"), which says yes to what it needs there
               and no to everything else:
                 - `channels`: the permissions it gets in each channel named
                   (naming a category means every channel in it);
                 - `voice`: the ones it gets in every voice and stage channel;
                 - `everywhere`: the ones it gets in every channel;
                 - anywhere else: nothing, it can't even see the channel.
               A member's own entry is the last thing Discord applies, so it
               wins over whatever the bot's roles or @everyone are given in
               that channel. An entry that was edited or removed is rewritten.
               A category gets what most of its channels get, so those
               stay in sync with it.

  Its own role the role Discord made for the bot may hold at most `own_role`:
               anything else is taken off it. With channel entries doing the
               work that's usually nothing at all.

  Other roles  `role_limits` does the same for any other role, for instance
               one all bots share. Careful: everyone with the role loses the
               permissions, not only the bots.

  Commands     with `commands_only_in`, slash commands only work in the
               channels (or categories) listed: everywhere else @everyone is
               denied "Use Application Commands", which is what Discord
               checks for the person typing the command, whichever bot it
               belongs to. Only that one permission of @everyone's entry is
               touched. It can't tell bots apart (limiting one bot's slash
               commands to one channel is Server Settings -> Integrations),
               and Administrators are never limited.

What it can't undo, it reports: channel entries can't take away a
permission that works outside channels (ban, kick, manage roles,
Administrator, ...), so when @everyone or one of a bot's roles grants one
that its `own_role` doesn't list, the log names the role.

Each of a bot's keys is optional, and what isn't there is left alone: a
moderation bot can have its roles and own role pinned while its channel
permissions stay as they are.

Who a rule is for is one of: `id`, that one member; `match`, every bot whose
username starts with it ("Jockie Music" also covers "Jockie Music (2)");
`user`, the person with exactly that username, whose `roles` are then kept
the same way. Everyone is looked up again on every round, so a bot that was
kicked and invited back — which gives it a new own role, and drops its
channel entries — is put right again within a round, and so is a bot of the
family that joins for the first time.

This runs as a *bot*, not as a logged-in user. Driving it from a personal
account token is self-botting (against Discord's ToS and a way to get the
account flagged), so it needs a real bot application:

  1. https://discord.com/developers/applications -> New Application -> Bot.
     Copy the bot token. Turn on "Server Members Intent" there, which
     --survey uses to find every bot.
  2. Invite it to the server with the Administrator permission:
     https://discord.com/oauth2/authorize?client_id=<APP_ID>&scope=bot&permissions=8
     (Manage Roles alone is enough for the roles, but Discord only lets a
     bot set channel permissions it has itself, and it has to see private
     channels to fix them.)
  3. Server Settings -> Roles: drag the bot's own role ABOVE every role it
     has to hand out or edit. A bot can only touch roles below its highest.

The token is read from, in order: $DISCORD_BOT_TOKEN_FILE, the systemd
credential "token" ($CREDENTIALS_DIRECTORY/token, how the NixOS service in
../jockie-guard.nix passes it), $DISCORD_BOT_TOKEN.

Usage: jockie-guard.py CONFIG.json [--once] [--dry-run] [--survey]

  --once      check a single time and exit.
  --dry-run   only log what would be changed.
  --survey    first log, for every bot in the server, what it can do now.

The config, with roles and channels named by id (which keeps working when
someone renames them) or by name, and permissions by Discord's names:

  {
    "guild": "1342862457839812608",
    "interval": 10,
    "role_limits": { "ROBÔ": ["VIEW_CHANNEL", "SEND_MESSAGES"] },
    "commands_only_in": ["cmds", "cmds-musica"],
    "bots": [
      {
        "name": "Jockie Music",
        "match": "Jockie Music",
        "roles": ["ROBÔ"],
        "channels": { "cmds-musica": ["VIEW_CHANNEL", "SEND_MESSAGES"] },
        "voice": ["VIEW_CHANNEL", "CONNECT", "SPEAK"],
        "own_role": []
      }
      { "name": "Hellena", "user": "hellenastinger", "roles": ["DONO", "Membro"] }
    ]
  }
"""

import argparse
import copy
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://discord.com/api/v10"
UA = "DiscordBot (jockie-guard, 2.0)"

# Discord's permission bits (docs: topics/permissions).
PERMISSIONS = {
    "CREATE_INSTANT_INVITE": 0, "KICK_MEMBERS": 1, "BAN_MEMBERS": 2,
    "ADMINISTRATOR": 3, "MANAGE_CHANNELS": 4, "MANAGE_GUILD": 5,
    "ADD_REACTIONS": 6, "VIEW_AUDIT_LOG": 7, "PRIORITY_SPEAKER": 8,
    "STREAM": 9, "VIEW_CHANNEL": 10, "SEND_MESSAGES": 11,
    "SEND_TTS_MESSAGES": 12, "MANAGE_MESSAGES": 13, "EMBED_LINKS": 14,
    "ATTACH_FILES": 15, "READ_MESSAGE_HISTORY": 16, "MENTION_EVERYONE": 17,
    "USE_EXTERNAL_EMOJIS": 18, "VIEW_GUILD_INSIGHTS": 19, "CONNECT": 20,
    "SPEAK": 21, "MUTE_MEMBERS": 22, "DEAFEN_MEMBERS": 23, "MOVE_MEMBERS": 24,
    "USE_VAD": 25, "CHANGE_NICKNAME": 26, "MANAGE_NICKNAMES": 27,
    "MANAGE_ROLES": 28, "MANAGE_WEBHOOKS": 29, "MANAGE_GUILD_EXPRESSIONS": 30,
    "USE_APPLICATION_COMMANDS": 31, "REQUEST_TO_SPEAK": 32,
    "MANAGE_EVENTS": 33, "MANAGE_THREADS": 34, "CREATE_PUBLIC_THREADS": 35,
    "CREATE_PRIVATE_THREADS": 36, "USE_EXTERNAL_STICKERS": 37,
    "SEND_MESSAGES_IN_THREADS": 38, "USE_EMBEDDED_ACTIVITIES": 39,
    "MODERATE_MEMBERS": 40, "VIEW_CREATOR_MONETIZATION_ANALYTICS": 41,
    "USE_SOUNDBOARD": 42, "CREATE_GUILD_EXPRESSIONS": 43, "CREATE_EVENTS": 44,
    "USE_EXTERNAL_SOUNDS": 45, "SEND_VOICE_MESSAGES": 46,
    "SET_VOICE_CHANNEL_STATUS": 48, "SEND_POLLS": 49, "USE_EXTERNAL_APPS": 50,
    "PIN_MESSAGES": 51, "BYPASS_SLOWMODE": 52,
}


def bits(names):
    """"A, B" or ["A", "B"] -> the permission integer."""
    if isinstance(names, str):
        names = [n.strip() for n in names.split(",") if n.strip()]
    out = 0
    for n in names:
        if n.upper() not in PERMISSIONS:
            sys.exit(f"Unknown permission {n!r}. Known: {', '.join(PERMISSIONS)}")
        out |= 1 << PERMISSIONS[n.upper()]
    return out


def names(value):
    """The permission integer as readable names."""
    known = [n for n, b in PERMISSIONS.items() if value >> b & 1]
    rest = value & ~bits(list(PERMISSIONS))
    return ", ".join(known + ([hex(rest)] if rest else [])) or "nothing"


ALL = bits(list(PERMISSIONS))
ADMINISTRATOR = bits("ADMINISTRATOR")
VIEW_CHANNEL = bits("VIEW_CHANNEL")
# Permissions that only exist server-wide: a channel entry can't hold them.
GUILD_ONLY = bits(
    "KICK_MEMBERS, BAN_MEMBERS, ADMINISTRATOR, MANAGE_GUILD, VIEW_AUDIT_LOG,"
    "VIEW_GUILD_INSIGHTS, CHANGE_NICKNAME, MANAGE_NICKNAMES,"
    "MANAGE_GUILD_EXPRESSIONS, MODERATE_MEMBERS,"
    "VIEW_CREATOR_MONETIZATION_ANALYTICS, CREATE_GUILD_EXPRESSIONS")
# Everything a channel entry can say yes or no to.
CHANNEL_PERMISSIONS = ALL & ~GUILD_ONLY
# Permissions that (also) work outside any channel, so denying them in every
# channel doesn't take them away. CHANGE_NICKNAME is left out as harmless.
OUTSIDE_CHANNELS = (GUILD_ONLY & ~bits("CHANGE_NICKNAME")) | bits(
    "MANAGE_CHANNELS, MANAGE_ROLES, MANAGE_WEBHOOKS, MANAGE_EVENTS, CREATE_EVENTS")
# Channel permissions worth pointing out in --survey.
POWERFUL = OUTSIDE_CHANNELS | bits(
    "MANAGE_MESSAGES, MENTION_EVERYONE, MANAGE_THREADS, MUTE_MEMBERS,"
    "DEAFEN_MEMBERS, MOVE_MEMBERS")

TEXT_LIKE, VOICE, CATEGORY, STAGE = (0, 5), 2, 4, 13


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


_said = {}


def say_once(key, msg):
    """Log msg unless it's what was last said about key; None forgets it.

    A problem that can't be fixed is seen again on every round; this keeps
    it to one line in the log instead of one every round.
    """
    if msg is None:
        _said.pop(key, None)
    elif _said.get(key) != msg:
        _said[key] = msg
        log(msg)


class ApiError(RuntimeError):
    def __init__(self, method, path, status, payload):
        self.status = status
        try:
            body = json.loads(payload)
            detail = f"{body.get('message')} (code {body.get('code')})"
        except Exception:
            detail = repr(payload[:200])
        super().__init__(f"{method} {path} -> {status}: {detail}")


def token():
    f = os.environ.get("DISCORD_BOT_TOKEN_FILE")
    cred = os.environ.get("CREDENTIALS_DIRECTORY")
    if not f and cred and os.path.exists(os.path.join(cred, "token")):
        f = os.path.join(cred, "token")
    if f:
        return open(f).read().strip()
    t = os.environ.get("DISCORD_BOT_TOKEN", "").strip()
    if not t:
        sys.exit("Set DISCORD_BOT_TOKEN or DISCORD_BOT_TOKEN_FILE (see header).")
    return t


TOKEN = None
DRY_RUN = False


def req(method, path, body=None, reason=None):
    """One REST call, retrying on 429 and transient 5xx."""
    url = API + path
    data = json.dumps(body).encode() if body is not None else None
    headers = {
        "Authorization": "Bot " + TOKEN,
        "User-Agent": UA,
        "Content-Type": "application/json",
    }
    if reason:
        headers["X-Audit-Log-Reason"] = urllib.parse.quote(reason)
    while True:
        r = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(r, timeout=20) as resp:
                raw = resp.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            payload = e.read()
            if e.code == 429:
                try:
                    wait = float(json.loads(payload).get("retry_after", 1))
                except Exception:
                    wait = 1.0
                time.sleep(wait + 0.1)
                continue
            if 500 <= e.code < 600:
                log(method, path, "->", e.code, "(server error, retrying)")
                time.sleep(2)
                continue
            raise ApiError(method, path, e.code, payload)
        except urllib.error.URLError as e:
            log("network error:", e, "- retrying in 5s")
            time.sleep(5)


def change(what, method, path, body, reason):
    """Make one change to the server, or only log it under --dry-run."""
    if DRY_RUN:
        log("would fix:", what)
        return
    log("fixing:", what)
    return req(method, path, body=body, reason=reason)


def find(things, wanted):
    """The role or channel named `wanted`, by id or by name; None if gone."""
    return next((t for t in things if wanted in (t["id"], t["name"])), None)


# --- Discord's permission rules --------------------------------------------

def base_permissions(roles, gid, member_roles):
    """What a member's roles add up to server-wide. @everyone's id is the
    server's."""
    by_id = {r["id"]: int(r["permissions"]) for r in roles}
    out = by_id.get(gid, 0)
    for rid in member_roles:
        out |= by_id.get(rid, 0)
    return out


def channel_permissions(base, channel, gid, member_roles, uid):
    """What a member can do in a channel: Discord's own order — @everyone's
    entry, then the member's roles' entries together, then the member's."""
    if base & ADMINISTRATOR:
        return ALL
    entries = {o["id"]: (int(o["allow"]), int(o["deny"]))
               for o in channel.get("permission_overwrites", [])}
    out = base
    allow, deny = entries.get(gid, (0, 0))
    out = out & ~deny | allow
    allow = deny = 0
    for rid in member_roles:
        a, d = entries.get(rid, (0, 0))
        allow |= a
        deny |= d
    out = out & ~deny | allow
    allow, deny = entries.get(uid, (0, 0))
    out = out & ~deny | allow
    return out if out & VIEW_CHANNEL else 0


# --- The config: what each bot should have ----------------------------------

def channel_bits(value, where):
    out = bits(value)
    if out & ~CHANNEL_PERMISSIONS:
        sys.exit(f"{where}: not a channel permission: {names(out & ~CHANNEL_PERMISSIONS)}")
    return out


def like_most_below(category, channels, wanted, default):
    """What most of a category's channels get: a channel whose entries equal
    its category's stays in sync with it. On a tie, the least."""
    below = [wanted(c) for c in channels if c.get("parent_id") == category["id"]]
    return max(sorted(set(below)), key=below.count) if below else default


class Bot:
    def __init__(self, raw):
        self.id = str(raw["id"]) if "id" in raw else None
        self.match = raw.get("match")
        self.user = raw.get("user")
        if sum(x is not None for x in (self.id, self.match, self.user)) != 1:
            sys.exit(f"{raw.get('name', raw)}: give exactly one of id, match, user")
        self.name = raw.get("name", self.id or self.match or self.user)
        self.roles = raw.get("roles")
        self.ignore = raw.get("ignore", [])
        self.own_role = bits(raw["own_role"]) if "own_role" in raw else None
        self.has_entries = any(k in raw for k in ("channels", "voice", "everywhere"))
        self.channels = {k: channel_bits(v, f"{self.name}, {k}")
                         for k, v in raw.get("channels", {}).items()}
        self.voice = channel_bits(raw.get("voice", []), f"{self.name}, voice")
        self.everywhere = channel_bits(raw.get("everywhere", []), f"{self.name}, everywhere")
        unknown = set(raw) - {"id", "match", "user", "name", "roles", "ignore", "own_role", "channels", "voice", "everywhere"}
        if unknown:
            sys.exit(f"{self.name}: unknown keys in the config: {sorted(unknown)}")

    def in_channel(self, channel, channels):
        """The permissions the bot should end up with in this channel."""
        if channel["type"] == CATEGORY:
            return like_most_below(channel, channels, lambda c: self.in_channel(c, channels), 0)
        out = self.everywhere
        parent = find(channels, channel.get("parent_id")) or {"id": None, "name": None}
        for key, value in self.channels.items():
            if key in (channel["id"], channel["name"], parent["id"], parent["name"]):
                out |= value
        if channel["type"] in (VOICE, STAGE):
            out |= self.voice
        return out


class Config:
    def __init__(self, path):
        raw = json.load(open(path))
        self.guild = str(raw["guild"])
        self.interval = float(raw.get("interval", 10))
        self.role_limits = {k: bits(v) for k, v in raw.get("role_limits", {}).items()}
        self.commands_only_in = raw.get("commands_only_in")
        self.bots = [Bot(b) for b in raw.get("bots", [])]


def label(channel, channels):
    parent = next((c["name"] for c in channels if c["id"] == channel.get("parent_id")), None)
    kind = {CATEGORY: "category ", VOICE: "voice ", STAGE: "stage "}.get(channel["type"], "#")
    return f"{kind}{channel['name']}" + (f" (in {parent})" if parent else "")


# --- Who the rules are for ---------------------------------------------------

_usernames = {}  # bot user id -> username, for the bots already looked up
_people = {}     # username -> user id
_refused = {}    # user id -> roles Discord wouldn't take away


def member_of(gid, uid):
    """The member with this id, or None when they aren't in the server."""
    try:
        return req("GET", f"/guilds/{gid}/members/{uid}")
    except ApiError as e:
        if e.status != 404:
            raise
        return None


def search(gid, query):
    """Members whose username or nickname starts with `query`; None when the
    bot isn't allowed to search."""
    try:
        found = req("GET", f"/guilds/{gid}/members/search?query={urllib.parse.quote(query)}&limit=100")
        say_once("search", None)
        return found
    except ApiError as e:
        say_once("search", f"can't search the members: {e}")
        return None


def who(cfg, gid, roles):
    """The config's rules as (rule, member) pairs, for whoever they apply to
    and is in the server right now.

    A rule with an `id` is for that one member. One with `match` is for every
    bot whose username starts with it ("Jockie Music" also covers
    "Jockie Music (2)"), found again on every round, so a bot that was kicked
    and invited back, or a new one of the family, gets the rule as soon as it
    is in. One with `user` is for the person with exactly that username.
    """
    out, pinned = [], {rule.id for rule in cfg.bots if rule.id}
    for rule in cfg.bots:
        if rule.id:
            member = member_of(gid, rule.id)
            say_once("member " + rule.id, None if member else f"{rule.name}: not in the server")
            if member:
                out.append((rule, member))
        elif rule.user:
            uid = _people.get(rule.user)
            if not uid:
                found = [m for m in search(gid, rule.user) or []
                         if m["user"]["username"] == rule.user and not m["user"].get("bot")]
                say_once("user " + rule.user, None if found
                         else f"{rule.name}: nobody with the username {rule.user!r} in the server")
                if not found:
                    continue
                uid = _people[rule.user] = found[0]["user"]["id"]
                log(f"{rule.name} is {rule.user} ({uid})")
            member = member_of(gid, uid)
            say_once("member " + uid, None if member else f"{rule.name}: not in the server")
            if member:
                one = copy.copy(rule)
                one.id = uid
                out.append((one, member))
        else:
            found = {m["user"]["id"]: m for m in search(gid, rule.match) or []
                     if m["user"].get("bot") and m["user"]["username"].startswith(rule.match)}
            # A bot with a role of its own is found even where searching
            # isn't allowed. Looked up once: after that only the ones that
            # match are asked for again.
            for uid in {r["tags"]["bot_id"] for r in roles if r.get("tags", {}).get("bot_id")} - set(found):
                if uid in _usernames and not _usernames[uid].startswith(rule.match):
                    continue
                member = member_of(gid, uid)
                if member:
                    _usernames[uid] = member["user"]["username"]
                    if _usernames[uid].startswith(rule.match):
                        found[uid] = member
            say_once("match " + rule.match, None if set(found) - pinned
                     else f"{rule.name}: no bot named {rule.match!r}... in the server")
            for uid, member in sorted(found.items()):
                if uid not in pinned:
                    one = copy.copy(rule)
                    one.id, one.name = uid, member["user"]["username"]
                    out.append((one, member))
    return out


# --- One round ---------------------------------------------------------------

def check(cfg, me):
    """Look at every bot once and put back what was changed. Returns how many
    channel entries it rewrote. `me` is this bot's own user id."""
    gid = cfg.guild
    roles = req("GET", f"/guilds/{gid}/roles")
    channels = req("GET", f"/guilds/{gid}/channels")
    by_id = {r["id"]: r for r in roles}
    # A bot can only hand out or take away roles ranked below its highest.
    mine = req("GET", f"/guilds/{gid}/members/{me}")["roles"]
    reach = max((by_id[r]["position"] for r in mine if r in by_id), default=0)

    # What each role may hold at most: role_limits, and each bot's own role.
    limits = {}
    for key, limit in cfg.role_limits.items():
        role = find(roles, key)
        say_once("limit " + key, None if role else f"warning: no role {key!r} in the server (role_limits)")
        if role:
            limits[role["id"]] = limit

    present = {}  # bot id -> the roles it has, or is being given back
    bots = []
    for bot, member in who(cfg, gid, roles):
        bots.append(bot)
        have = set(member["roles"])
        present[bot.id] = have
        own = [r["id"] for r in roles if r.get("tags", {}).get("bot_id") == bot.id]
        if bot.own_role is not None:
            for rid in own:
                limits[rid] = limits.get(rid, ALL) & bot.own_role

        if bot.roles is None:
            continue
        found = {key: find(roles, key) for key in bot.roles}
        gone = sorted(key for key, role in found.items() if not role)
        say_once("gone " + bot.id, f"warning: {bot.name}: no role {gone} in the server" if gone else None)
        target = {role["id"] for role in found.values() if role}
        # Roles Discord manages itself (a bot's own role, the boosters') can't
        # be given or taken away by anyone: whoever has one keeps it. A bot
        # that is kicked and invited back gets a new own role, so that one
        # is never named in the config.
        managed = {r["id"] for r in roles if r.get("managed")}
        # The same goes for the rule's `ignore`: with or without, as it is.
        managed |= {role["id"] for role in (find(roles, key) for key in bot.ignore) if role}
        target = target - managed | have & managed
        stuck = {r for r in have - target if r in by_id and by_id[r]["position"] >= reach}
        say_once("stuck " + bot.id, None if not stuck else (
            f"warning: can't take {sorted(by_id[r]['name'] for r in stuck)} away from {bot.name}: "
            "it ranks above this bot's highest role"))
        beyond = {r for r in target - have if by_id[r]["position"] >= reach}
        say_once("beyond " + bot.id, None if not beyond else (
            f"warning: can't give {sorted(by_id[r]['name'] for r in beyond)} back to {bot.name}: "
            "it ranks above this bot's highest role"))
        target = target - beyond | stuck | _refused.get(bot.id, set()) & have
        present[bot.id] = target
        if have != target:
            extra = sorted(by_id[r]["name"] if r in by_id else r for r in have - target)
            missing = sorted(by_id[r]["name"] for r in target - have)
            what = f"{bot.name}'s roles:" + (f" taking away {extra}" if extra else "") + (
                f" giving back {missing}" if missing else "")
            try:
                now = change(what, "PATCH", f"/guilds/{gid}/members/{bot.id}", {"roles": sorted(target)},
                             "jockie-guard: only " + " + ".join(by_id[r]["name"] for r in sorted(target)))
                say_once("roles " + bot.id, None)
                # Discord answers with the member as it is now. A role still
                # there was refused without an error; don't ask again.
                kept = set(now["roles"]) - target if now else set()
                if kept:
                    _refused[bot.id] = _refused.get(bot.id, set()) | kept
                    log(f"warning: Discord left {sorted(by_id[r]['name'] if r in by_id else r for r in kept)} "
                        f"on {bot.name}; not trying again")
            except ApiError as e:
                say_once("roles " + bot.id, f"can't fix {bot.name}'s roles: {e}")

    for rid, limit in limits.items():
        role, current = by_id[rid], int(by_id[rid]["permissions"])
        if current & ~limit:
            what = f"role {role['name']}: taking away {names(current & ~limit)}"
            try:
                change(what, "PATCH", f"/guilds/{gid}/roles/{rid}", {"permissions": str(current & limit)},
                       "jockie-guard: this role shouldn't grant that")
                say_once("role " + rid, None)
                if not DRY_RUN:
                    role["permissions"] = str(current & limit)
            except ApiError as e:
                say_once("role " + rid, f"can't fix role {role['name']}: {e}")

    # What still reaches a bot from outside channels, where no entry helps.
    for bot in bots:
        if bot.id not in present or (bot.own_role is None and not bot.has_entries):
            continue
        for rid in [gid] + sorted(present[bot.id]):
            left = int(by_id[rid]["permissions"]) & OUTSIDE_CHANNELS & ~(bot.own_role or 0) if rid in by_id else 0
            say_once(f"grants {bot.id} {rid}", None if not left else (
                f"warning: role {by_id[rid]['name']} gives {bot.name} {names(left)}, which "
                "channel permissions can't take away" + (
                    " — with Administrator it can do everything everywhere"
                    if left & ADMINISTRATOR else "")))

    # Channels: the bot's own entry on each, yes to what it needs there and
    # no to every other channel permission.
    fixed = 0
    for bot in bots:
        if bot.id not in present or not bot.has_entries:
            continue
        for key in bot.channels:
            say_once(f"channel {bot.id} {key}", None if find(channels, key)
                     else f"warning: {bot.name}: no channel {key!r} in the server")
        for channel in sorted(channels, key=lambda c: (c["type"] != CATEGORY, c.get("position", 0))):
            allow = bot.in_channel(channel, channels)
            deny = CHANNEL_PERMISSIONS & ~allow
            entry = next((o for o in channel.get("permission_overwrites", []) if o["id"] == bot.id), None)
            key = f"entry {bot.id} {channel['id']}"
            if entry and (int(entry["allow"]), int(entry["deny"])) == (allow, deny):
                say_once(key, None)
                continue
            was = names(int(entry["allow"])) if entry else "no entry of its own"
            what = f"{bot.name} in {label(channel, channels)}: {names(allow)} (was: {was})"
            try:
                change(what, "PUT", f"/channels/{channel['id']}/permissions/{bot.id}",
                       {"type": 1, "allow": str(allow), "deny": str(deny)},
                       "jockie-guard: only what the bot needs here")
                say_once(key, None)
                fixed += 1
            except ApiError as e:
                say_once(key, f"can't fix {bot.name} in {label(channel, channels)}: {e}")

    # Slash commands: @everyone may use them in the listed channels only.
    if cfg.commands_only_in is not None:
        for key in cfg.commands_only_in:
            say_once("commands " + key, None if find(channels, key)
                     else f"warning: no channel {key!r} in the server (commands_only_in)")
        use = bits("USE_APPLICATION_COMMANDS")

        def off(channel):  # should commands be denied here?
            if channel["type"] == CATEGORY:
                return like_most_below(channel, channels, off, channel["id"] not in open_ids)
            return channel["id"] not in open_ids and channel.get("parent_id") not in open_ids

        open_ids = {c["id"] for c in channels if {c["id"], c["name"]} & set(cfg.commands_only_in)}
        for channel in sorted(channels, key=lambda c: (c["type"] != CATEGORY, c.get("position", 0))):
            entry = next((o for o in channel.get("permission_overwrites", []) if o["id"] == gid), None)
            allow, deny = (int(entry["allow"]), int(entry["deny"])) if entry else (0, 0)
            want = (allow & ~use, deny | use) if off(channel) else (allow, deny & ~use)
            key = f"commands {channel['id']}"
            if (allow, deny) == want:
                say_once(key, None)
                continue
            what = f"slash commands {'off' if off(channel) else 'back on'} in {label(channel, channels)}"
            try:
                change(what, "PUT", f"/channels/{channel['id']}/permissions/{gid}",
                       {"type": 0, "allow": str(want[0]), "deny": str(want[1])},
                       "jockie-guard: commands only in the command channels")
                say_once(key, None)
                fixed += 1
            except ApiError as e:
                say_once(key, f"can't fix slash commands in {label(channel, channels)}: {e}")
    return fixed


# --- --survey ----------------------------------------------------------------

def server_bots(gid, roles, cfg):
    """Every bot in the server, as member objects. Listing members needs the
    Server Members Intent; without it, the bots that have a role of their
    own (and the ones in the config) are still found."""
    try:
        out, after = [], "0"
        while True:
            page = req("GET", f"/guilds/{gid}/members?limit=1000&after={after}")
            out += [m for m in page if m["user"].get("bot")]
            if len(page) < 1000:
                return out
            after = page[-1]["user"]["id"]
    except ApiError as e:
        log(f"can't list the members ({e}); looking the bots up by their own roles instead")
    ids = {r["tags"]["bot_id"] for r in roles if r.get("tags", {}).get("bot_id")} | {b.id for b in cfg.bots if b.id}
    out = []
    for uid in sorted(ids):
        try:
            out.append(req("GET", f"/guilds/{gid}/members/{uid}"))
        except ApiError:
            pass
    return out


def survey(cfg):
    """Log what every bot in the server can do right now."""
    gid = cfg.guild
    roles = req("GET", f"/guilds/{gid}/roles")
    channels = req("GET", f"/guilds/{gid}/channels")
    by_id = {r["id"]: r for r in roles}
    real = [c for c in channels if c["type"] != CATEGORY]
    log(f"survey: {len(real)} channels in {len(channels) - len(real)} categories; "
        f"@everyone has {names(int(by_id[gid]['permissions']))}")
    for member in sorted(server_bots(gid, roles, cfg), key=lambda m: m["user"]["username"].lower()):
        uid, held = member["user"]["id"], member["roles"]
        base = base_permissions(roles, gid, held)
        log(f"survey: bot {member['user']['username']} ({uid})")
        for rid in held:
            role = by_id.get(rid, {"name": rid, "permissions": "0"})
            own = " (its own)" if role.get("tags", {}).get("bot_id") == uid else ""
            log(f"survey:   role {role['name']}{own} ({rid}): {names(int(role['permissions']) & ~int(by_id[gid]['permissions']))}")
        log("survey:   Administrator: it can do everything, everywhere" if base & ADMINISTRATOR
            else f"survey:   outside channels: {names(base & OUTSIDE_CHANNELS)}")
        can = {c["id"]: channel_permissions(base, c, gid, held, uid) for c in real}
        write = [c["name"] for c in real if c["type"] in TEXT_LIKE and can[c["id"]] & bits("SEND_MESSAGES")]
        see = sum(1 for c in real if can[c["id"]])
        join = sum(1 for c in real if c["type"] in (VOICE, STAGE) and can[c["id"]] & bits("CONNECT"))
        voices = sum(1 for c in real if c["type"] in (VOICE, STAGE))
        log(f"survey:   sees {see} of {len(real)} channels, can join {join} of {voices} voice channels, "
            f"can write in {len(write)} text channels" + (f": {', '.join(write)}" if 0 < len(write) <= 12 else ""))
        strong = {}
        for c in real if not base & ADMINISTRATOR else []:  # Administrator says it all
            for name in names(can[c["id"]] & POWERFUL & CHANNEL_PERMISSIONS).split(", "):
                if name != "nothing":
                    strong.setdefault(name, []).append(c["name"])
        for name, where in strong.items():
            log(f"survey:   {name} in " + ("every channel" if len(where) == len(real) else
                                             f"{len(where)} channels" + (f": {', '.join(where)}" if len(where) <= 8 else "")))
        entries = [c["name"] for c in channels if any(o["id"] == uid for o in c.get("permission_overwrites", []))]
        if entries:
            log(f"survey:   has an entry of its own on {len(entries)} channels and categories"
                + (f": {', '.join(entries)}" if len(entries) <= 8 else ""))


def main():
    global TOKEN, DRY_RUN
    args = argparse.ArgumentParser(description="Keep a server's bots on the roles and permissions they need.")
    args.add_argument("config")
    args.add_argument("--once", action="store_true")
    args.add_argument("--dry-run", action="store_true")
    args.add_argument("--survey", action="store_true")
    args = args.parse_args()
    cfg = Config(args.config)
    DRY_RUN = args.dry_run
    TOKEN = token()

    me = req("GET", "/users/@me")
    log(f"logged in as {me['username']} ({me['id']}), guild {cfg.guild}, "
        f"watching {', '.join(b.name for b in cfg.bots) or 'no bots'}")
    roles = req("GET", f"/guilds/{cfg.guild}/roles")
    mine = req("GET", f"/guilds/{cfg.guild}/members/{me['id']}")
    if not base_permissions(roles, cfg.guild, mine["roles"]) & ADMINISTRATOR:
        log("warning: this bot isn't Administrator here. Discord only lets it set "
            "channel permissions it has itself, in channels it can see, so some "
            "fixes may fail.")

    if args.survey:
        survey(cfg)
    while True:
        started = time.monotonic()
        try:
            fixed = check(cfg, me["id"])
            if fixed > 1:
                log(f"{fixed} channel entries put back")
            say_once("error", None)
        except ApiError as e:
            say_once("error", f"error: {e}")
        if args.once:
            return
        # A round starts every `interval` seconds, however long the last took.
        time.sleep(max(1.0, cfg.interval - (time.monotonic() - started)))


if __name__ == "__main__":
    main()
