{ config, lib, pkgs, inputs, lowMemory, ... }:

# The terminal: kitty, fish (with the caelestia dots' config) and the tools
# that config uses (starship, eza, zoxide, lazygit), delta for diffs,
# fastfetch with a custom logo, btop, direnv for per-project tools, and
# comma, with the hint that leads to it when a command isn't installed.
let
  dots = inputs.caelestia-dots-src;

  # Which nixpkgs package has which command: the nix-index-database
  # input's weekly index (flake.nix), the small one, which lists only
  # what's in a package's bin/. Looking a command up in it takes a
  # twentieth of a second; in the full index, four seconds.
  nixIndex = import inputs.nix-index-database { inherit pkgs; };

  # What fish runs for a command that doesn't exist (the conf.d file
  # below). fish's own line first, then, when a package in nixpkgs has a
  # command of that name, which one and how to run it. A typo gets the one
  # line, as before.
  commandNotFound = pkgs.writeShellScript "command-not-found" ''
    cmd=$1
    echo "fish: Unknown command: $cmd" >&2
    case "$cmd" in
      "" | *[!A-Za-z0-9._+-]*) exit 127 ;;
    esac
    mapfile -t packages < <(${nixIndex.nix-index-with-small-db}/bin/nix-locate \
      --minimal --no-group --type x --type s --whole-name --at-root "/bin/$cmd" 2> /dev/null \
      | ${pkgs.gnused}/bin/sed 's/\.out$//' | ${pkgs.coreutils}/bin/sort -u)
    count=''${#packages[@]}
    if [ "$count" -eq 0 ]; then exit 127; fi
    shown=$(printf '%s, ' "''${packages[@]:0:3}")
    shown=''${shown%, }
    if [ "$count" -gt 3 ]; then shown="$shown and $((count - 3)) more"; fi
    echo "Not installed. nixpkgs has it in $shown: \`, $cmd\` runs it once, without installing it." >&2
    exit 127
  '';

  # delta's colours, from the caelestia scheme: a git config file with just
  # a [delta] section, which git includes (programs.git.includes below).
  # Written again on every scheme change (caelestia.postHooks) and on every
  # activation, so it exists from the first deploy.
  #
  # A script rather than a caelestia template: the backgrounds of removed
  # and added lines are the scheme's error and success colours faded into
  # its surface, and templates can only paste a colour in, not mix two.
  # Faded a quarter of the way for a whole changed line and almost half
  # for the words that changed in it, so the code on top stays readable
  # in both dark and light schemes.
  deltaColoursFile = "${config.xdg.stateHome}/caelestia/delta.gitconfig";
  deltaColours = pkgs.writers.writePython3 "caelestia-delta-colours" { } ''
    import json
    import os
    import sys

    state = os.environ.get("XDG_STATE_HOME")
    state = state or os.path.expanduser("~/.local/state")
    try:
        with open(os.path.join(state, "caelestia", "scheme.json")) as f:
            scheme = json.load(f)
    except (OSError, ValueError):
        sys.exit(0)  # no scheme yet: delta keeps its own colours
    c = scheme["colours"]


    def mix(colour, base, amount):
        a = [int(c[colour][i:i + 2], 16) for i in (0, 2, 4)]
        b = [int(c[base][i:i + 2], 16) for i in (0, 2, 4)]
        return "#" + "".join(
            f"{round(x * amount + y * (1 - amount)):02x}" for x, y in zip(a, b)
        )


    def hex(colour):
        return "#" + c[colour][:6]


    lines = {
        "dark": "true" if scheme.get("mode") != "light" else "false",
        "minus-style": f'syntax "{mix("error", "surface", 0.25)}"',
        "minus-emph-style": f'syntax "{mix("error", "surface", 0.45)}"',
        "plus-style": f'syntax "{mix("success", "surface", 0.25)}"',
        "plus-emph-style": f'syntax "{mix("success", "surface", 0.45)}"',
        "line-numbers-minus-style": f'"{hex("error")}"',
        "line-numbers-plus-style": f'"{hex("success")}"',
        "line-numbers-zero-style": f'"{hex("outline")}"',
        "line-numbers-left-style": f'"{hex("outlineVariant")}"',
        "line-numbers-right-style": f'"{hex("outlineVariant")}"',
        "file-style": f'bold "{hex("primary")}"',
        "file-decoration-style": f'"{hex("primary")}" ul',
        "hunk-header-style": f'file line-number "{hex("onSurfaceVariant")}"',
        "hunk-header-decoration-style": f'"{hex("outlineVariant")}" box',
        "hunk-header-file-style": f'"{hex("tertiary")}"',
        "hunk-header-line-number-style": f'"{hex("secondary")}"',
        "commit-decoration-style": f'"{hex("tertiary")}" box',
    }
    out = "[delta]\n" + "".join(f"\t{k} = {v}\n" for k, v in lines.items())

    path = sys.argv[1]
    try:
        with open(path) as f:
            if f.read() == out:
                sys.exit(0)
    except OSError:
        pass
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w") as f:
        f.write(out)
    os.replace(path + ".tmp", path)
  '';

  # Custom fastfetch logo — a horned, winged figure — instead of the NixOS
  # one.
  demonLogo = ''
    ⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢀⣄⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢸⣿⡄⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣿⣿⠅⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣀⣀⣤⠤⠤⢴⣿⣿⣀⣀⣀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣰⠆
    ⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢀⣤⡶⠟⡩⠟⠉⠀⠀⠀⣠⣿⣿⣿⡇⠀⠀⠙⣶⣄⡀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣼⡿⠀
    ⠀⠀⠀⠀⠀⠀⠀⢀⣤⣀⣠⣤⣤⠖⢡⠊⣠⠎⠀⠀⠀⠀⣠⠞⣼⣿⣿⣿⠀⠀⠀⠀⠘⣿⡌⠳⣄⡀⠀⠀⠀⠀⠀⠀⣀⣼⣿⠃⠀
    ⠀⠀⠀⠀⢀⣠⠚⣡⠞⣿⣿⣿⠁⠀⢠⣾⠃⠀⠀⠀⠀⣰⠃⣰⣿⣷⣿⡏⠀⠀⠀⠀⠀⣿⣿⠀⢳⣉⢢⠀⠀⢀⣀⣼⣿⣿⠋⠀⠀
    ⠀⠀⠈⢉⣽⠁⢰⣿⢟⣿⡟⠀⠀⢀⣿⠏⠀⠀⠀⠀⣰⠁⣰⠋⠈⠊⢻⠇⠀⠀⠀⠀⠀⣿⣿⠐⢠⡋⣈⠴⣾⣿⣿⢿⡿⠃⠀⠀⠀
    ⠀⠀⢀⣾⡏⠀⣼⣿⣿⡼⠀⠀⠀⣸⡿⠀⠀⠀⠀⢰⠃⢠⠇⠀⠀⠀⡾⠀⠀⠀⠀⠀⢀⣿⡟⠀⢸⠏⠁⠀⠀⠻⣥⠞⠀⠀⠀⠀⠀
    ⠀⢀⡞⠁⠀⣸⠿⣿⣿⠇⡀⠀⠀⣿⡇⠀⠀⠀⠀⡟⢀⡏⠀⠀⣀⠜⣇⣠⣴⠂⠀⠀⣾⠟⠀⠀⡾⠀⠀⢀⣠⠾⠁⠀⠀⠀⠀⠀⠀
    ⠀⢸⠁⠀⢀⢿⣶⡇⣿⠀⣇⠀⠀⣿⡇⠀⠀⠀⠀⣿⣻⠒⠒⠛⠋⠉⣉⣩⠀⠀⣠⠞⢹⠉⢳⣴⠃⢶⠒⠉⢹⡄⠀⠀⠀⠀⠀⠀⠀
    ⠀⠁⠀⠀⣸⠀⠻⡇⢸⠀⠸⡄⠀⠻⣧⣄⡀⢀⣠⣿⣿⣿⠿⠿⠿⡷⣿⣏⣠⣾⠁⠀⠀⢠⡿⠋⠓⢼⡄⠀⢸⡇⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⠀⠀⣿⠀⢸⣇⠘⣧⠀⠱⡀⠀⣯⢻⠙⠓⢿⡟⠉⠀⠀⠐⢿⣿⣧⠉⢱⣇⣠⣴⢠⡿⣿⡷⣶⣼⣞⠁⣸⣇⠀⠀⠀⠀⠀⠀⠀
    ⠀⠄⠀⠀⡇⠀⠘⡿⣄⣻⣧⠀⠁⢠⠘⣎⣇⠀⡿⢷⣀⣀⣀⡯⠼⠿⠼⠇⠈⠁⠴⠛⢁⣀⣿⣿⡏⠻⣿⢤⣿⡿⠀⠀⠀⠀⠀⠀⠀
    ⠀⢠⠀⠀⡇⣠⠴⡿⠿⠷⠶⢵⢤⣈⣣⣈⣻⣦⣣⣠⠒⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣿⠟⠻⢧⣰⣏⣹⠟⠁⠀⠀⠀⠀⠀⠀⠀
    ⠀⠘⡄⠀⣷⠘⢾⡢⠀⢢⢦⠉⠉⢾⡏⠩⣄⣳⡈⠇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠁⠀⠀⠀⣽⣿⡯⣷⡄⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⢻⠀⢹⡄⠀⢹⡦⣄⠻⣷⣀⡀⢳⠀⣇⠈⠉⠀⠀⠀⠀⠀⢀⣀⣠⣄⣀⡀⢰⣧⠀⠀⠀⠀⠀⠀⢸⣷⡿⡆⠀⠀⠀⠀⠀⠀⠀
    ⠀⠀⣼⠆⠸⡷⢄⢸⠀⡇⠳⣄⠀⣉⣻⣆⣻⠀⠀⠀⠀⠀⠀⠀⣾⣿⣦⣿⣷⣯⡿⠹⡦⣄⡀⠀⠀⠀⡼⢸⠀⣧⠀⠀⠀⠀⠀⠀⠀
    ⠀⢠⢿⠀⠀⣧⠈⡻⣴⠇⠀⣿⡗⠛⢾⣷⡟⠷⠄⠀⠀⠀⠀⠀⢧⠈⠙⠟⢿⣿⣿⡀⠘⢏⠀⠀⢀⣼⠁⢸⠀⢸⡄⠀⠀⠀⠀⠀⠀
    ⡰⣧⣾⠀⠀⣿⢰⣷⣹⠀⠀⢻⣧⣤⣾⣻⠙⣦⡀⠀⠀⠀⠀⠀⠈⠓⠤⣀⡀⣿⣀⠷⡀⠀⠳⣤⣿⡾⠒⢺⡀⠀⢷⠀⠀⠀⠀⠀⠀
    ⢅⠇⡟⠀⠀⣿⣼⠀⣿⡆⠀⠀⠈⢉⡏⡏⠀⢹⡈⠓⠆⠀⠀⠀⠀⠀⠀⠀⠉⠉⠁⠀⠙⣦⡜⢁⡞⠀⠀⡴⠳⣄⡌⠣⡀⠀⠀⠀⠀
    ⡞⢰⠇⠀⢰⣿⡇⢰⡿⠀⠀⠀⠀⣸⠀⣇⠀⣸⣷⣦⡀⠀⣤⣖⣶⣤⣤⣀⣀⣀⣀⣠⠚⢻⠁⢸⣀⣀⣸⣥⠴⠆⠀⠀⠹⡄⠀⠀⠀
    ⠁⣼⢠⢠⡏⡏⠁⣈⠿⠚⠋⠛⠒⢿⠀⠘⢾⣿⡟⠿⣿⣿⣿⣿⣿⣿⡗⣿⣿⣏⡏⢸⡆⠈⡿⠉⠉⢉⣤⡟⢶⠤⢄⠀⠀⠹⡄⠀⠀
    ⢀⡏⣿⣿⠀⣧⠞⠁⠀⠀⠀⠀⠀⠈⢧⡀⠀⠙⢳⡖⠀⠉⠡⣙⡿⠿⠋⠻⠟⠁⠉⠻⢿⣿⡁⠒⠲⡖⠋⠙⢟⢦⠀⠀⠀⠀⠘⣆⠀
    ⣼⠃⣿⣉⡼⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠉⠛⠋⢹⡇⠀⠀⠀⠀⠉⠢⠄⠀⠀⠀⠠⠒⠋⠉⢧⡀⠈⠀⠀⠀⠈⠻⢆⠀⠀⠀⠀⠘⣆
    ⠻⢇⢹⡿⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣷⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠘⠒⠿⠦⢤⣀⠀⠀⠀⠀⠙⠀⢀⣄⣀⣹
    ⠀⠈⠻⠇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢹⣿⣶⣤⣍⡙⠒⠦⢄⡀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠈⠉⠲⣦⣤⣤⣶⣾⣿⣿⣿
  '';
in
{
  # Font and slight background transparency. kitty is deliberately not
  # tagged "+opaque" in Hyprland (as foot was in the dots): that tag makes
  # the compositor treat the window as fully opaque, which fights with
  # background_opacity. The dots' global window opacity rule (0.95, opaque with
  # lowMemory and in game mode) still applies on top, as a slight fade; background_opacity is what
  # makes the background see-through while text stays fully opaque.
  #
  # Opaque where every window is: with lowMemory always, and in the
  # shell's game mode through game-mode.conf, which the shell writes and
  # removes (kittyGameMode in home/caelestia.nix). kitty only changes its
  # background opacity on a config reload with dynamic_background_opacity
  # on.
  programs.kitty = {
    enable = true;
    font = {
      name = "JetBrainsMono Nerd Font";
      package = pkgs.nerd-fonts.jetbrains-mono;
    };
    settings = {
      background_opacity = if lowMemory then "1.0" else "0.99";
      dynamic_background_opacity = true;

      # Room between the text and the window's edges, so it doesn't run
      # into the rounded corners and borders. In points, on every side.
      window_padding_width = 8;

      # Hyprland tiles kitty, so a remembered size means nothing. Newer
      # kitty (0.51; 0.48 didn't) also remembers through this option whether
      # the last window was maximized (~/.cache/kitty/main.json) and asks
      # for that again at startup: close
      # one maximized window and every new kitty opens maximized, covering
      # the workspace instead of taking its tile, and closes maximized again.
      remember_window_size = "no";
    };
    extraConfig = ''
      globinclude game-mode.conf
    '';
  };

  home.packages = with pkgs; [
    fish       # login shell (enabled system-wide in system/base.nix)
    starship   # shell prompt, started by the dots' fish config
    fastfetch  # system-info banner, run by the dots' fish greeting
    # `, command`: runs a command that isn't installed, from the nixpkgs
    # package that has it, which stays in the store until the next
    # garbage collection and is never added to the system. With several
    # packages to choose from, it asks which. The same index as the hint
    # above.
    nixIndex.comma-with-db
    btop       # resource monitor, behind the sysmon scratchpad (home/caelestia.nix)

    # The dots' fish config uses these (and lazygit, below) when they're
    # installed, and says nothing when they aren't.
    #
    # `ls` becomes eza: icons, folders first, one entry per line (and so do
    # the l, ll, la and lla abbreviations, which are `ls` with flags).
    eza
    # `cd` becomes zoxide's. With a path it's cd as always, and it
    # remembers every folder visited; with a word or two that aren't a path
    # (`cd succubi`, `cd rag db`) it jumps to the most used folder whose path
    # matches them. `cdi` picks from the matches.
    zoxide
  ];

  # A terminal UI for git: stage lines, commit, branch, rebase. The dots'
  # `lg` abbreviation. Its diffs go through delta, like git's (below);
  # --paging=never because lazygit scrolls them itself.
  programs.lazygit = {
    enable = true;
    settings.git.pagers = [ { pager = "delta --paging=never"; } ];
  };

  # delta: git's diffs (git diff, git show, git log -p) with syntax
  # highlighting, line numbers and the words that changed marked within each
  # line, in the caelestia scheme's colours (deltaColours above). The code's
  # own colours come from the terminal's 16 colours ("ansi"), which caelestia
  # already sets from the scheme. Within the diff, n and N jump between
  # files.
  programs.git = {
    enable = true;
    includes = [ { path = deltaColoursFile; } ];
  };
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      navigate = true;
      line-numbers = true;
      syntax-theme = "ansi";
    };
  };
  caelestia.postHooks = [ "${deltaColours} ${lib.escapeShellArg deltaColoursFile}" ];
  home.activation.deltaColours = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${deltaColours} ${lib.escapeShellArg deltaColoursFile} || true
  '';

  # The dots' fish config.
  xdg.configFile."fish" = {
    source = "${dots}/fish";
    recursive = true;
  };

  # The hint for a command that isn't installed (commandNotFound, above).
  # A conf.d file next to the dots' config, as apps/dev.nix's mise.fish is.
  xdg.configFile."fish/conf.d/command-not-found.fish".text = ''
    function fish_command_not_found
        ${commandNotFound} $argv[1]
    end
  '';

  # direnv: entering a project folder that has an .envrc loads that
  # project's environment into the shell, and leaving it unloads it. With
  # nix-direnv the .envrc can be one line, `use nix` (next to a shell.nix)
  # or `use flake`, and the project gets its own tools from Nix: they are
  # cached, so entering the folder is instant after the first time, and
  # kept from the garbage collector. A new or changed .envrc does nothing
  # until `direnv allow` is run in its folder.
  #
  # The dots' fish config already hooks direnv in when it's installed, so
  # home-manager's own fish hook isn't needed (fish isn't a home-manager
  # program here, so it wouldn't be written anyway).
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    # Without the list of every variable it changed on each cd.
    config.global.hide_env_diff = true;
  };

  # A custom config.jsonc replaces fastfetch's module list outright instead
  # of merging with it (a logo-only config shows an empty info panel), so
  # this repeats fastfetch's default modules, from `fastfetch --gen-config`.
  xdg.configFile."fastfetch/config.jsonc".text = builtins.toJSON {
    logo = {
      type = "data";
      source = demonLogo;
    };
    modules = [
      "title"
      "separator"
      "os"
      "host"
      "kernel"
      "uptime"
      "packages"
      "shell"
      "display"
      "de"
      "wm"
      "wmtheme"
      "theme"
      "icons"
      "font"
      "cursor"
      "terminal"
      "terminalfont"
      "cpu"
      "gpu"
      "memory"
      "swap"
      "disk"
      "localip"
      "battery"
      "poweradapter"
      "locale"
      "break"
      "colors"
    ];
  };
}
