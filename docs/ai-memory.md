# Shared AI memory (ai-memory)

`modules/apps/ai-memory.nix` gives Claude Code and Antigravity CLI (`agy`) one long-term memory for all the machines, instead of a separate one on each. It's [ai-memory](https://github.com/akitaonrails/ai-memory): a server that keeps the memory as a Markdown wiki (versioned with git) plus a SQLite search index, and, on every machine, Claude Code hooks and MCP tools that talk to it.

- **The server runs on the desktop** (`aiMemoryServer` in `variables.nix`), as the `ai-memory` system service, with its data in `/var/lib/ai-memory`. It's reachable from the home network only (`192.168.1.0/24`); the module opens its port, 49374, for nothing else.
- **The laptops find it as `hyena.local`**, over mDNS (Avahi): the desktop's address comes from DHCP, and nothing on the network knows the machines' names. The desktop itself talks to it over `127.0.0.1`.
- **Away from home**, or with the desktop off, a laptop's hooks queue what they capture (in `~/.local/share/ai-memory`) and send it once the server answers again. Searching the memory needs the server, so a laptop away from home works without it until then.
- **Every request carries a bearer token**, kept in `secrets/ai-memory.yaml` (sops, the shared machine key, like `secrets/secrets.yaml`; see [secrets.md](secrets.md)). It's decrypted to `/run/secrets/ai-memory-env` for the server and `/run/secrets/ai-memory-token` for the user's client. ai-memory's installers also keep owner-only copies in `~/.local/share/ai-memory` (`auth-token`, `auth-header`).

## What each machine gets

Every home-manager activation runs ai-memory's own installers, which leave files alone when they're already right:

- **Hooks** in `~/.claude/settings.json`: each session's prompts, tool calls and ends are sent to the server, sanitized. When a session ends, the server writes it up as a page, and the next session in the same project starts with a handoff (where the last one left off).
- **An MCP server** in `~/.claude.json` (`ai-memory`): a local bridge to the server, with tools such as `memory_query`, `memory_write_page` and `memory_recent`.
- **Agent Skills** in `~/.claude/skills/ai-memory-*`, and a short block in `~/.claude/CLAUDE.md` (between `<!-- ai-memory:start -->` and `<!-- ai-memory:end -->`) pointing at them: when to look things up, and where to save what should be remembered.
- **Claude Code's built-in memory turned off** (`"autoMemoryEnabled": false` in `~/.claude/settings.json`). It kept notes per machine; with both on, half of what's learned would stay on one machine again. Its old folders (`~/.claude/projects/*/memory`) are still there, untouched; their notes were imported into ai-memory on 2026-12-10.

Antigravity CLI gets the same, in `~/.gemini`, so both AIs share one memory and each can pick up where the other left off:

- **Hooks** in `~/.gemini/config/hooks.json`, and an ai-memory status line in `~/.gemini/antigravity-cli/settings.json`. Antigravity has no session-end event: each finished turn updates the session's write-up, and a new session in the same project gets its handoff once the conversation has been quiet for 10 minutes. `ai-memory finalize-session --agent antigravity-cli` hands it over at once.
- **The MCP server** in `~/.gemini/config/mcp_config.json`. Unlike Claude's, it can't tell the server which session is asking, so the instructions tell Antigravity to name the project on every call.
- **The skills** in `~/.gemini/config/skills` and `~/.gemini/antigravity-cli/skills`, and the same block in `~/.gemini/GEMINI.md`, Antigravity's global rules file.

Only the personal Claude config (`~/.claude`) is wired up. An environment's Claude ([environments.md](environments.md)) has its own config folder and isn't, so work sessions never reach this memory.

## How the memory is organised

- **Per project**: a git checkout is a project, named after its `origin` remote, so `~/nixos` is the same project on every machine. This repo's `.ai-memory.toml` keeps it under the name it had on GitHub before it was renamed, `hellenast/nixos`, where its memory already is. A folder that isn't a checkout is named after the folder.
- **The profile**: preferences that hold in every project (commit authorship, words that never go in a public repo, the shell being fish...). It's shown to Claude at the start of every session.
- Memory ages: pages nobody uses fade from search results over time, more slowly the more they're used. Pages saved as pinned never fade, and nothing is ever deleted outright.
- No LLM is configured on the server, so it uses no API key and costs nothing. Session write-ups are built without one: a bit more literal than an LLM's summary would be.

## Using it

Nothing to do in Claude Code: sessions are captured, and Claude looks things up and saves them through the skills. To save something on purpose, tell Claude to remember it.

From a terminal, on any machine (`ai-memory` is installed everywhere):

- `ai-memory status`: whether the server answers, how many pages and sessions it holds, and what's waiting in this machine's queue.
- `ai-memory search <words>`: search the wiki.
- `ai-memory recent`: the latest pages for the current folder's project (`--global` for all of them).

On the desktop, the wiki is browsable at `http://localhost:49374/web` (log in with the token: `cat /run/secrets/ai-memory-token`). The login only works over `localhost`, so it can't be opened from the laptops.

## Backups

The wiki and its index live in `/var/lib/ai-memory` on the desktop, which the nightly backup takes along ([backups.md](backups.md)). The wiki's own git history also keeps every earlier version of each page (`ai-memory restore-page` brings one back). If the index is ever damaged, `sudo -u ai-memory ai-memory --data-dir /var/lib/ai-memory reindex` rebuilds it from the wiki, with the service stopped.

## Changing the token

On any machine with this repo:

```fish
cd ~/nixos
set t (openssl rand -hex 32)
printf 'ai-memory-env: AI_MEMORY_AUTH_TOKEN=%s\nai-memory-token: %s\n' $t $t > /tmp/aim.yaml
sops --filename-override secrets/ai-memory.yaml -e /tmp/aim.yaml > secrets/ai-memory.yaml
rm /tmp/aim.yaml; set -e t
```

(Encrypting needs only the public key in `.sops.yaml`, so this works without the machine key.)

Then deploy every machine, and on each one delete the copies the installers keep (`rm ~/.local/share/ai-memory/auth-{token,header}`). The next activation writes new ones.

## Moving the server to another machine

Set `aiMemoryServer` in `variables.nix` to that machine's hostname, copy `/var/lib/ai-memory` over (with the service stopped on both machines), and deploy every machine. ai-memory allows only one server per data folder: never run two copies of the same data at once.
