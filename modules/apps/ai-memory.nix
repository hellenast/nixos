{ config, lib, pkgs, inputs, configRoot, hostname, username, aiMemoryServer, ... }:

# ai-memory (github.com/akitaonrails/ai-memory): long-term memory for
# Claude Code and Antigravity CLI that every machine shares, instead of each one keeping its
# own. One machine, aiMemoryServer in variables.nix (the desktop), runs the
# server, which keeps the memory as a git-versioned Markdown wiki plus a
# SQLite index in /var/lib/ai-memory. Every machine, that one included, is
# a client: each AI's hooks send it what each session does, and its MCP
# tools search and write the memory. See docs/ai-memory.md.
#
# The server is reachable from the home network only: away from home, a
# laptop's hooks queue what they capture and send it once it's back. The
# laptops find the desktop as hyena.local (mDNS), since its address comes
# from DHCP and nothing on the network knows the machines' names.
#
# Needs system/secrets.nix: the bearer token every request carries is in
# secrets/ai-memory.yaml, encrypted for the shared machine key.
let
  isServer = hostname == aiMemoryServer;
  port = 49374;
  serverHost = "${aiMemoryServer}.local";

  # The home network, the only one the server's port is open to. The
  # router's LAN (docs/raspberry-pi.md).
  lan = "192.168.1.0/24";

  package = config.services.ai-memory.package;
in
{
  imports = [ inputs.ai-memory.nixosModules.default ];

  # The bearer token, twice: as the server's environment
  # (AI_MEMORY_AUTH_TOKEN=...), and bare, for the user's client to read.
  sops.secrets = {
    "ai-memory-token" = {
      sopsFile = configRoot + "/secrets/ai-memory.yaml";
      owner = username;
      mode = "0400";
    };
  } // lib.optionalAttrs isServer {
    "ai-memory-env" = {
      sopsFile = configRoot + "/secrets/ai-memory.yaml";
      owner = config.services.ai-memory.user;
      mode = "0400";
      restartUnits = [ "ai-memory.service" ];
    };
  };

  # The CLI, on every machine: the hooks and the MCP bridge run it.
  # The NixOS module only adds it where the server runs.
  environment.systemPackages = [ package ];

  # <server>.local comes from mDNS, which system/base.nix turns on for
  # every machine.

  services.ai-memory = lib.mkIf isServer {
    enable = true;
    inherit port;
    bind = "0.0.0.0";
    sopsSecret = "ai-memory-env";
    # The wiki in a browser, at http://localhost:49374/web on the desktop.
    # Its login only works over loopback (HTTP elsewhere would expose the
    # session cookie), so it's the desktop's alone.
    enableWeb = true;
    settings = {
      # Requests must name the server the way the clients do; anything else
      # (a DNS rebinding attack, for one) gets 403.
      allowed_hosts = [ serverHost "localhost" "127.0.0.1" "::1" ];
      # Several Claude Code sessions at once (one per machine, or two on
      # one), each in its own project: key the active project by session.
      auto_scope.mode = "per_session";
      # The profile (preferences for every project) is shown in full at the
      # start of every session, like Claude Code's own memory index was. The
      # default budget, 3000 bytes, cut it to half the rules.
      profile.digest_max_bytes = 8000;
    };
  };

  # The port, for the home network only: not the VPN, Tailscale or the
  # VMs' networks. openFirewall would open it everywhere.
  networking.firewall.extraCommands = lib.mkIf isServer ''
    iptables -A nixos-fw -p tcp -s ${lan} --dport ${toString port} -j nixos-fw-accept
  '';

  home-manager.users.${username} = { lib, ... }: {
    # The client's own settings, in its data directory: where the server is
    # and where the token is. The desktop talks to itself over loopback, so
    # it works even when mDNS doesn't.
    xdg.dataFile."ai-memory/config.toml".text = ''
      server_url = "http://${if isServer then "127.0.0.1" else serverHost}:${toString port}"

      [auth]
      bearer_token_file = "${config.sops.secrets."ai-memory-token".path}"
    '';

    # Claude Code's side, through ai-memory's own installers, on every
    # activation (each one leaves the files alone when they're already
    # right, and none needs the server to be reachable):
    #  - the hooks in ~/.claude/settings.json, which capture each session;
    #  - the MCP server in ~/.claude.json: a local bridge to the server that
    #    tells it which session is asking;
    #  - its Agent Skills in ~/.claude/skills, and a short block in
    #    ~/.claude/CLAUDE.md pointing at them, so Claude knows when to look
    #    things up and where to save them.
    # Only the personal Claude config (~/.claude): an environment's own
    # (docs/environments.md) is left out, so work never reaches this
    # memory.
    #
    # Claude Code's built-in memory (a folder of notes per project, per
    # machine) is turned off in the same file: what it held is in
    # ai-memory now (docs/ai-memory.md), and with both on, half of what's
    # learned would again stay on one machine.
    #
    # Antigravity CLI (apps/ai.nix) gets the same four, in ~/.gemini, so
    # both AIs share one memory and can pick up each other's handoffs:
    #  - hooks in ~/.gemini/config/hooks.json, and an ai-memory status line
    #    in ~/.gemini/antigravity-cli/settings.json;
    #  - the MCP server in ~/.gemini/config/mcp_config.json. Unlike Claude's,
    #    it can't say which session is asking, so the instructions tell
    #    Antigravity to name the project on every call;
    #  - the skills in ~/.gemini/config/skills and
    #    ~/.gemini/antigravity-cli/skills, and the block in
    #    ~/.gemini/GEMINI.md, its global rules file.
    # Antigravity has no session-end event: a conversation's handoff is
    # ready once it has been quiet for 10 minutes.
    home.activation.aiMemory = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      aim=${lib.getExe package}
      export RUST_LOG=warn
      aimWarn() { echo "ai-memory: $1 failed; $2 may be missing its memory until the next activation." >&2; }
      run $aim install-hooks --agent claude-code --apply > /dev/null || aimWarn "install-hooks" "Claude Code"
      run $aim install-mcp --client claude-code --session-aware --apply > /dev/null || aimWarn "install-mcp" "Claude Code"
      run $aim install-skills --scope global --agent claude-code > /dev/null || aimWarn "install-skills" "Claude Code"
      run $aim install-instructions --compact --no-skills --target "$HOME/.claude/CLAUDE.md" > /dev/null || aimWarn "install-instructions" "Claude Code"

      run $aim install-hooks --agent antigravity-cli --apply > /dev/null || aimWarn "install-hooks" "Antigravity"
      run $aim install-mcp --client antigravity-cli --apply > /dev/null || aimWarn "install-mcp" "Antigravity"
      run $aim install-skills --scope global --agent antigravity > /dev/null || aimWarn "install-skills" "Antigravity"
      run $aim install-instructions --compact --no-skills --target "$HOME/.gemini/GEMINI.md" > /dev/null || aimWarn "install-instructions" "Antigravity"

      settings="$HOME/.claude/settings.json"
      # install-hooks also writes a hook for "Interrupt", an event Claude
      # Code doesn't have: it is ignored, with a warning at every start.
      # Drop the del() once ai-memory stops writing it.
      if [ -f "$settings" ] && [ "$(${lib.getExe pkgs.jq} '.autoMemoryEnabled != false or ((.hooks // {}) | has("Interrupt"))' "$settings")" != false ]; then
        tmp=$(mktemp "$settings.XXXXXX")
        ${lib.getExe pkgs.jq} '.autoMemoryEnabled = false | del(.hooks.Interrupt)' "$settings" > "$tmp" && chmod 600 "$tmp" && run mv "$tmp" "$settings" || { rm -f "$tmp"; aimWarn "fixing settings.json" "Claude Code"; }
      fi
    '';
  };
}
