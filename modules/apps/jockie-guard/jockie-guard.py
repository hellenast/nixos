#!/usr/bin/env python3
"""Keep the Jockie Music bot pinned to exactly two roles.

Every INTERVAL seconds this fetches the Jockie Music bot's member record in
the "Rei do céu" server and, if its role set is anything other than
{ROBÔ, Jockie Music}, PATCHes it back. Someone keeps adding/removing roles on
the bot on purpose; this undoes that within ~10s.

This runs as a *bot*, not as a logged-in user. Driving it from a personal
account token is self-botting (against Discord's ToS and a way to get the
account flagged), so it needs a real bot application:

  1. https://discord.com/developers/applications -> New Application -> Bot.
     Copy the bot token.
  2. Invite it to the server with the Manage Roles permission, e.g.
     https://discord.com/oauth2/authorize?client_id=<APP_ID>&scope=bot&permissions=268435456
  3. Server Settings -> Roles: drag the bot's own role ABOVE both "ROBÔ" and
     "Jockie Music". A bot can only edit roles below its highest one.

The token is read from, in order: $DISCORD_BOT_TOKEN_FILE, the systemd
credential "token" ($CREDENTIALS_DIRECTORY/token, how the NixOS service in
../jockie-guard.nix passes it), $DISCORD_BOT_TOKEN.

Config via environment:
  GUILD_NAME          default "Rei do céu".
  GUILD_ID            optional; skips name lookup if set.
  ALLOWED_ROLES       default "ROBÔ,Jockie Music" (comma-separated). Each entry
                      is a role name, or a role id (all digits). Ids keep
                      working when someone renames the role.
  JOCKIE_USER_ID      optional; bot user id to guard. Auto-detected otherwise.
  JOCKIE_QUERY        default "Jockie"; name search used for auto-detection.
  INTERVAL            default 10 (seconds).
"""

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://discord.com/api/v10"
UA = "DiscordBot (jockie-guard, 1.0)"


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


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


TOKEN = token()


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
                log("rate limited, waiting", wait, "s")
                time.sleep(wait + 0.1)
                continue
            if 500 <= e.code < 600:
                log(method, path, "->", e.code, "(server error, retrying)")
                time.sleep(2)
                continue
            raise RuntimeError(f"{method} {path} -> {e.code}: {payload[:300]!r}")
        except urllib.error.URLError as e:
            log("network error:", e, "- retrying in 5s")
            time.sleep(5)


def resolve_guild():
    gid = os.environ.get("GUILD_ID", "").strip()
    name = os.environ.get("GUILD_NAME", "Rei do céu")
    if gid:
        return gid
    for g in req("GET", "/users/@me/guilds"):
        if g["name"] == name:
            return g["id"]
    sys.exit(f"Bot is not in a server named {name!r}. Invite it first.")


def resolve_roles(gid, wanted):
    """Map each wanted entry (a role name or id) to its id."""
    roles = req("GET", f"/guilds/{gid}/roles")
    by_name = {r["name"]: r["id"] for r in roles}
    by_id = {r["id"]: r["name"] for r in roles}
    out = {}
    for n in wanted:
        if n.isdigit():
            if n not in by_id:
                sys.exit(f"No role with id {n} in the server.")
            out[by_id[n]] = n
        elif n in by_name:
            out[n] = by_name[n]
        else:
            sys.exit(f"No role named {n!r} in the server. Found: {list(by_name)}")
    return out


def resolve_jockie(gid):
    uid = os.environ.get("JOCKIE_USER_ID", "").strip()
    if uid:
        return uid
    q = os.environ.get("JOCKIE_QUERY", "Jockie")
    try:
        hits = req("GET", f"/guilds/{gid}/members/search?query={urllib.parse.quote(q)}&limit=10")
    except RuntimeError as e:
        sys.exit(f"Member search failed ({e}). Set JOCKIE_USER_ID, or enable "
                 "the Server Members Intent for the bot in the dev portal.")
    bots = [m for m in hits if m["user"].get("bot")]
    if not bots:
        sys.exit(f"No bot matching {q!r} found. Set JOCKIE_USER_ID explicitly.")
    m = bots[0]
    log("guarding", m["user"]["username"], f"({m['user']['id']})")
    return m["user"]["id"]


def main():
    interval = float(os.environ.get("INTERVAL", "10"))
    wanted = [s.strip() for s in os.environ.get("ALLOWED_ROLES", "ROBÔ,Jockie Music").split(",") if s.strip()]

    gid = resolve_guild()
    me = req("GET", "/users/@me")
    log(f"logged in as {me['username']} ({me['id']}), guild {gid}")
    role_ids = resolve_roles(gid, wanted)
    target = set(role_ids.values())
    log("enforcing roles:", role_ids)
    jockie = resolve_jockie(gid)

    while True:
        try:
            member = req("GET", f"/guilds/{gid}/members/{jockie}")
            have = set(member["roles"])
            if have != target:
                added = have - target
                removed = target - have
                log(f"drift detected (extra={added or '-'} missing={removed or '-'}); resetting")
                req("PATCH", f"/guilds/{gid}/members/{jockie}",
                    body={"roles": sorted(target)},
                    reason="jockie-guard: only " + " + ".join(role_ids))
        except RuntimeError as e:
            log("error:", e)
        time.sleep(interval)


if __name__ == "__main__":
    main()
