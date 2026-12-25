"""Writes the spaces declared in zen.nix, and their essentials, into a Zen profile.

    zen-spaces.py <profile directory> <declared spaces, as JSON> <lsof>

Three files in the profile:

- containers.json: the containers.
- zen-sessions.jsonlz4: the spaces and every tab, essentials included.
- nix-spaces.json: this script's own notes, which space and which essential
  of the profile each declared one is. Zen doesn't read it.

Each machine's profile has its own IDs for its spaces and its own numbers for
their containers, and cookies are stored under the container's number. So a
space that's already there is kept as it is, with its tabs and logins, and
only told apart; nothing is renumbered.

Which space of the profile a declared one is:

1. the one the notes say;
2. the one with the declared ID: a space this script made;
3. on a profile this script has never written to, the one at the same place
   in the sidebar: a space made by hand, first for first, second for second;
4. none: it's added, with a new container.

From then on the notes hold, so reordering the spaces in Zen changes nothing.
A space found gets its name and icon set, and its container's name, colour
and icon. Its own colours are left as they are.

Which essential of a space's container a declared address is:

1. the one this script added for it;
2. the one the notes say;
3. one on the same site, whose address starts with the declared one: an
   essential made by hand;
4. none: it's added, after the other essentials.

An essential found is left as it is. Spaces, containers, essentials and tabs
that aren't declared are never touched.

Zen keeps these files in memory and writes them back, so nothing is written
while it runs: zen.nix runs this at every activation and every time Zen is
started. Nothing is written either when nothing would change, or when no
space is declared: the profile is then Zen's own.
"""

import copy
import json
import os
import subprocess
import sys
import uuid
from urllib.parse import urlsplit

import lz4.block

# What Zen puts in front of the compressed data of a .jsonlz4 file.
MAGIC = b"mozLz40\0"

# containers.json as Zen writes it for a profile without containers: only the
# two it keeps for itself.
NO_CONTAINERS = {
    "version": 8,
    "lastUserContextId": 5,
    "identities": [
        {"userContextId": 5, "public": False, "icon": "", "color": "",
         "name": "userContextIdInternal.thumbnail", "accessKey": ""},
        {"userContextId": 4294967295, "public": False, "icon": "", "color": "",
         "name": "userContextIdInternal.webextStorageLocal", "accessKey": ""},
    ],
}

# The look Zen gives a new space.
NEW_SPACE_THEME = {
    "type": "gradient",
    "gradientColors": [],
    "opacity": 0.5,
    "texture": 0,
    "textureType": "grain",
}


def read_json(path):
    if not os.path.exists(path):
        return None
    with open(path, "rb") as file:
        return json.load(file)


def read_jsonlz4(path):
    if not os.path.exists(path):
        return None
    with open(path, "rb") as file:
        data = file.read()
    if data[:8] != MAGIC:
        raise SystemExit(f"{path}: not a .jsonlz4 file")
    return json.loads(lz4.block.decompress(data[8:]))


def to_json(value):
    # Escaped rather than UTF-8: tab titles can hold halves of characters,
    # which can't be written as UTF-8.
    return json.dumps(value, separators=(",", ":")).encode("ascii")


def write(path, data):
    with open(path + ".tmp", "wb") as file:
        file.write(data)
    os.replace(path + ".tmp", path)


def site(url):
    host = (urlsplit(url).hostname or "").lower()
    return host.removeprefix("www.")


def is_at(tab, url):
    """Whether an essential is on the declared address: the address it was
    pinned at, or the one it's on now."""
    pinned = ((tab.get("_zenPinnedInitialState") or {}).get("entry") or {}).get("url")
    entries = tab.get("entries") or []
    current = None
    if entries:
        current = entries[min(max(tab.get("index", 1), 1), len(entries)) - 1].get("url")
    path = urlsplit(url).path or "/"
    return any(
        have and site(have) == site(url) and (urlsplit(have).path or "/").startswith(path)
        for have in (pinned, current)
    )


def new_essential(sync_id, url, container):
    entry = {"url": url, "title": url}
    return {
        "entries": [dict(entry, charset="UTF-8", ID=0, persist=True)],
        "index": 1,
        "lastAccessed": 0,
        "pinned": True,
        "hidden": False,
        "zenWorkspace": None,
        "zenSyncId": sync_id,
        "zenEssential": True,
        "zenDefaultUserContextId": "true",
        "zenPinnedIcon": None,
        "zenIsEmpty": False,
        "zenHasStaticIcon": False,
        "zenGlanceId": None,
        "zenIsGlance": False,
        "_zenPinnedInitialState": {"entry": entry},
        "searchMode": None,
        "userContextId": container,
        "attributes": {},
    }


def main():
    profile, declared_path, lsof = sys.argv[1:4]
    containers_path = os.path.join(profile, "containers.json")
    sessions_path = os.path.join(profile, "zen-sessions.jsonlz4")
    notes_path = os.path.join(profile, "nix-spaces.json")

    with open(declared_path, "rb") as file:
        declared = json.load(file)

    # Nothing declared: the profile is Zen's own. Writing these files, even
    # with nothing in them, would start a new profile with a session of no
    # spaces in place of the one Zen makes.
    if not declared:
        return

    old_containers = read_json(containers_path)
    old_sessions = read_jsonlz4(sessions_path)
    old_notes = read_json(notes_path)

    # Without its session file, Zen starts from the newest of its own copies
    # of it. A new one written here would take that copy's place.
    backups = os.path.join(profile, "zen-sessions-backup")
    if old_sessions is None and os.path.isdir(backups) and os.listdir(backups):
        print("Zen's session file is missing but its backups aren't: its spaces are left for Zen to restore.")
        return

    containers = copy.deepcopy(old_containers or NO_CONTAINERS)
    sessions = copy.deepcopy(old_sessions or {})
    known = old_notes or {"spaces": {}, "essentials": {}}
    notes = {"spaces": {}, "essentials": {}}
    said = []

    spaces = sessions.setdefault("spaces", [])
    tabs = sessions.setdefault("tabs", [])
    identities = containers["identities"]

    by_uuid = {space["uuid"]: space for space in spaces}
    by_hand = list(spaces)
    declared_uuids = {"{%s}" % want["id"] for want in declared}
    taken_spaces = set()

    essentials = {tab["zenSyncId"]: tab for tab in tabs if tab.get("zenEssential") and "zenSyncId" in tab}
    taken_essentials = {sync_id for sync_id in known["essentials"].values() if sync_id in essentials}

    for place, want in enumerate(declared):
        own_uuid = "{%s}" % want["id"]

        space = by_uuid.get(known["spaces"].get(want["id"])) or by_uuid.get(own_uuid)
        if (
            space is None
            and old_notes is None
            and place < len(by_hand)
            and by_hand[place]["uuid"] not in declared_uuids | taken_spaces
        ):
            space = by_hand[place]
            said.append(f"Zen: space {place + 1}, \"{space.get('name')}\", is now {want['name']}.")
        if space is None:
            space = {
                "uuid": own_uuid,
                "containerTabId": 0,
                "theme": copy.deepcopy(NEW_SPACE_THEME),
                "hasCollapsedPinnedTabs": False,
            }
            spaces.append(space)
            by_uuid[own_uuid] = space
            said.append(f"Zen: added the space {want['name']}.")

        taken_spaces.add(space["uuid"])
        notes["spaces"][want["id"]] = space["uuid"]
        space["name"] = want["name"]
        space["icon"] = want["icon"]

        identity = next(
            (
                identity
                for identity in identities
                if identity.get("public") and identity["userContextId"] == space.get("containerTabId")
            ),
            None,
        )
        if identity is None:
            number = containers.get("lastUserContextId", 0) + 1
            while any(identity["userContextId"] == number for identity in identities):
                number += 1
            containers["lastUserContextId"] = number
            identity = {"userContextId": number, "public": True}
            identities.append(identity)
            space["containerTabId"] = number
        identity["name"] = want["name"]
        identity["color"] = want["container"]["color"]
        identity["icon"] = want["container"]["icon"]
        container = identity["userContextId"]

        # Found first, so that an essential made by hand goes to the declared
        # address closest to its own, then added in the declared order.
        found = {}
        for url in sorted(want["essentials"], key=lambda url: -len(urlsplit(url).path)):
            key = f"{want['id']} {url}"
            own_id = "{%s}" % uuid.uuid5(uuid.NAMESPACE_URL, key)
            if own_id in essentials:
                found[url] = own_id
            elif known["essentials"].get(key) in essentials:
                found[url] = known["essentials"][key]
            else:
                found[url] = next(
                    (
                        sync_id
                        for sync_id, tab in essentials.items()
                        if sync_id not in taken_essentials
                        and tab.get("userContextId", 0) == container
                        and is_at(tab, url)
                    ),
                    None,
                )
            if found[url]:
                taken_essentials.add(found[url])

        for url in want["essentials"]:
            key = f"{want['id']} {url}"
            if not found[url]:
                found[url] = "{%s}" % uuid.uuid5(uuid.NAMESPACE_URL, key)
                tab = new_essential(found[url], url, container)
                last = max((at for at, other in enumerate(tabs) if other.get("zenEssential")), default=-1)
                tabs.insert(last + 1, tab)
                essentials[found[url]] = tab
                taken_essentials.add(found[url])
                said.append(f"Zen: added the essential {url} to {want['name']}.")
            notes["essentials"][key] = found[url]

    changed = {
        containers_path: containers != old_containers and to_json(containers),
        sessions_path: sessions != old_sessions and MAGIC + lz4.block.compress(to_json(sessions)),
        notes_path: notes != old_notes and to_json(notes),
    }
    if not any(changed.values()):
        return

    # Zen holds its profile's .parentlock open for as long as it runs.
    lock = os.path.join(profile, ".parentlock")
    if subprocess.run([lsof, lock], capture_output=True).returncode == 0:
        print("Zen is running: its spaces are updated the next time it's started.")
        return

    os.makedirs(profile, exist_ok=True)
    for path, data in changed.items():
        if data:
            write(path, data)
    for line in said:
        print(line)


main()
