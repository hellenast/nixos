{ pkgs, inputs, username, isLaptop, ... }:

# Steam (with the Millennium client-modding framework and a caelestia-themed
# skin), gamescope and GameMode.
let
  # Millennium, from nixpkgs' recipe at a fixed commit (the
  # millennium-package input, see flake.nix), built against this system's
  # nixpkgs.
  millennium = pkgs.callPackage inputs.millennium-package { };

  # Steam starts every game under its `reaper` process
  # (`reaper SteamLaunch AppId=<id> -- <the game>`), and the same way the
  # install scripts it runs before a game's first launch, with Install=1.
  # This hands each game's processes to GameMode as Steam starts them, so
  # every game gets it without `gamemoderun %command%` in its launch
  # options. The whole tree under reaper is registered, looked at again
  # every few seconds: a Proton game's .exe only appears after Proton,
  # its wineserver and a launcher or two, and the nice level GameMode
  # sets isn't passed on to processes started before it was set.
  #
  # GameMode lets go of a process once it exits, and ends when none are
  # left. A game that asks for GameMode itself (gamemoderun, or linking
  # libgamemode) is simply refused the second time, which is harmless.
  # MangoHud's settings, ~/.config/MangoHud/MangoHud.conf: what the
  # overlay shows, and that it starts hidden. First the frame rate and
  # frame time with their graph, which is what stutter shows up in, then
  # load and temperature for the GPU and CPU, and how much video memory
  # and RAM are in use. Video memory is the one to watch on a card with
  # 4 GiB of it: full, a game starts moving textures to RAM and hitches.
  #
  # MangoHud's own shortcuts are all turned off (an empty value: no
  # keys). It doesn't take the keys it watches, the game gets them too,
  # and with the layer in every game they'd all be live: Right Shift +
  # F12 for the overlay (F12 is Steam's screenshot key), and Left Shift,
  # which games use to run, with F1 to F4, one of which starts writing a
  # log of every frame to the disk and two of which upload such logs to
  # MangoHud's site.
  #
  # no_display is last, on a line of its own: mangohud-toggle (below)
  # takes that line out and puts it back.
  mangohudConf = pkgs.writeText "MangoHud.conf" ''
    fps
    frametime
    frame_timing
    gpu_stats
    gpu_temp
    vram
    cpu_stats
    cpu_temp
    ram
    position=top-left
    font_size=20
    background_alpha=0.4
    toggle_hud=
    toggle_hud_position=
    toggle_preset=
    toggle_fps_limit=
    toggle_logging=
    reload_cfg=
    upload_log=
    upload_logs=
    reset_fps_metrics=
    no_display
  '';

  # Shows or hides MangoHud's overlay in every game that has it: Super+H
  # runs this (the bind is in the home-manager half below). MangoHud
  # watches its settings file and reads it again when it changes, so
  # this takes `no_display` out of the file, or puts it back, and every
  # game follows within a moment. Written in place, never replaced: what
  # MangoHud watches is the file itself, not its name.
  #
  # Not through MangoHud's `control` socket, which was the first try: a
  # game can make several Vulkan instances (Far Far West makes three),
  # the socket goes to whichever is first, and only the one that draws
  # ever reads it.
  #
  # With no game using MangoHud, nothing is changed: a stray Super+H
  # would otherwise leave the overlay on for the next game.
  mangohudToggle = pkgs.writeShellApplication {
    name = "mangohud-toggle";
    runtimeInputs = [ pkgs.gnugrep pkgs.coreutils pkgs.libnotify ];
    text = ''
      conf="''${XDG_CONFIG_HOME:-$HOME/.config}/MangoHud/MangoHud.conf"

      # Its library is only in processes that draw with Vulkan under
      # MANGOHUD=1: games, not Steam itself. Other users' processes
      # can't be read, and don't matter (-s).
      if ! grep -qs libMangoHud /proc/[0-9]*/maps; then
        notify-send -a MangoHud -u low -i applications-games "MangoHud" \
          "No game running with it. A game from a Steam started before MangoHud was set up needs Steam restarted." || true
        exit 0
      fi

      if grep -qx no_display "$conf"; then
        settings=$(grep -vx no_display "$conf" || true)
      else
        settings=$(cat "$conf"; echo no_display)
      fi
      printf '%s\n' "$settings" > "$conf"
    '';
  };

  steamGamemodeWatcher = pkgs.writeShellApplication {
    name = "steam-gamemode";
    runtimeInputs = [ pkgs.procps pkgs.systemd pkgs.coreutils ];
    text = ''
      declare -A registered=()

      while true; do
        declare -A children=()
        roots=()
        while read -r pid ppid exe args; do
          children[$ppid]+=" $pid"
          if [[ "$exe" == */reaper && "$args" == "SteamLaunch AppId="* \
                && "$args" != *"Install=1"* ]]; then
            roots+=("$pid")
          fi
        done < <(ps -eo pid=,ppid=,args=)

        # Everything under each reaper, reaper included.
        queue=("''${roots[@]}")
        while [ ''${#queue[@]} -gt 0 ]; do
          pid=''${queue[0]}
          queue=("''${queue[@]:1}")
          # shellcheck disable=SC2206 # the list is space-separated pids
          queue+=(''${children[$pid]:-})
          [ -n "''${registered[$pid]:-}" ] && continue
          if busctl --user call com.feralinteractive.GameMode \
               /com/feralinteractive/GameMode com.feralinteractive.GameMode \
               RegisterGameByPID ii $$ "$pid" >/dev/null 2>&1; then
            echo "Registered $pid ($(ps -o comm= -p "$pid" || true))"
          fi
          # Tried once, whether it took or not (it may have exited already).
          registered[$pid]=1
        done

        # Forget processes that are gone, so a reused pid is tried again.
        for pid in "''${!registered[@]}"; do
          kill -0 "$pid" 2>/dev/null || unset "registered[$pid]"
        done
        sleep 3
      done
    '';
  };
in
{
  programs.steam = {
    enable = true;
    # Steam with Millennium injected, through nixpkgs' wrapper: it adds
    # Millennium's libraries to Steam's FHS env and, on every launch,
    # symlinks ~/.local/share/Steam/steamrt64/libXtst.so.6 to Millennium's
    # bootstrap library, which is how Steam loads it. millennium-links.nix
    # looks after the same link in the older client's two folders. Only
    # the client UI is affected, not games.
    #
    # If Millennium is ever removed, delete those links by hand
    # (~/.local/share/Steam/{steamrt64,ubuntu12_64}/libXtst.so.6), or Steam
    # keeps trying to load a library that no longer exists.
    package = pkgs.steamWithMillennium.override {
      inherit millennium;
      extraProfile = import ./millennium-links.nix { inherit millennium; };
      # MangoHud's layer (below) in every game Steam starts: games get
      # Steam's environment, and the layer loads where this is set.
      extraEnv.MANGOHUD = "1";
    };
    # Remote Play's ports (for streaming games from this machine) and the
    # ones for hosting game servers: on a desktop only. A laptop joins
    # any network, a café's included, and would offer them there too.
    # Joining a server or streaming from a desktop connects outward. What
    # a laptop lacks is the local discovery port (UDP 27036), which finds
    # the desktop for Remote Play: a module of the config repo's own can
    # open it on the networks it trusts.
    remotePlay.openFirewall = !isLaptop;
    dedicatedServer.openFirewall = !isLaptop;
    # A "Steam (gamescope)" session where gamescope is the only compositor.
    # -f: games always run fullscreen, since there's no window manager to
    # un-fullscreen into.
    gamescopeSession = {
      enable = true;
      args = [ "-f" "--adaptive-sync" ];
    };
  };

  # capSysNice is off because its setuid wrapper breaks gamescope when
  # launched from a game's Launch Options (`gamescope ... -- %command%`):
  # Steam sets no_new_privs on that process chain, the kernel then refuses
  # the wrapper's file capability, and gamescope exits with "failed to
  # inherit capabilities: Operation not permitted". GameMode (below) already
  # renices games, so per-game gamescope matters more.
  programs.gamescope = {
    enable = true;
    capSysNice = false;
  };

  # GameMode applies performance tweaks (CPU governor, I/O priority,
  # niceness) while a game runs. Steam doesn't turn it on by itself, and
  # Proton games never ask for it: the watcher above (steamGamemodeWatcher)
  # does it for every Steam game. Anything outside Steam needs
  # `gamemoderun <command>`.
  programs.gamemode = {
    enable = true;
    settings = {
      general = {
        renice = 10; # nice level applied to the game process
      };
    };
  };

  # The governor and split-lock changes are made as root, through polkit,
  # which allows them without a password only for the gamemode group.
  # Outside it, each one was refused ("Not authorized") and skipped.
  users.users.${username}.extraGroups = [ "gamemode" ];

  # The watcher, for its tests to get at (tests/scripts.nix).
  system.build.steamGamemode = steamGamemodeWatcher;

  # Always running, from login on: it waits for Steam to start a game.
  systemd.user.services.steam-gamemode = {
    description = "Turn on GameMode for every game Steam starts";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${steamGamemodeWatcher}/bin/steam-gamemode";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # ntsync: the kernel's own version of Windows' locks and events
  # (mutexes, semaphores, waiting on several at once), which a Windows
  # game's threads use all the time. Without it Wine imitates them with
  # futexes (fsync), close but not exact, and each wait is more work.
  # Proton uses /dev/ntsync by itself when it's there (checked in
  # Experimental 11.0's wineserver; PROTON_NO_NTSYNC=1 in a game's launch
  # options turns it off for that game), and the kernel has had the
  # module since 6.14, but nothing loads it: it's no device's driver.
  boot.kernelModules = [ "ntsync" ];

  # MangoHud: an overlay with the frame rate, frame times, and how busy
  # and how hot the CPU and GPU are, drawn over a game by a Vulkan layer.
  # The layer is in every game Steam starts (MANGOHUD=1 in Steam's
  # environment, above; the package in that environment too, where the
  # games' container looks for layers), hidden until Super+H
  # (mangohudConf and mangohudToggle above). Steam and
  # its web helper are on MangoHud's own list of programs it stays out
  # of. `DISABLE_MANGOHUD=1 %command%` in a game's launch options keeps
  # it out of that game.
  #
  # Vulkan only, which is every Proton game (DXVK and VKD3D draw through
  # it). A native OpenGL game needs `mangohud %command%`, and anything
  # outside Steam `mangohud <command>`: the wrapper preloads the OpenGL
  # half.
  programs.steam.extraPackages = [ pkgs.mangohud ];
  environment.systemPackages = [ pkgs.mangohud mangohudToggle ];

  # --- Caelestia theme for the Steam client ---
  # The Material theme for Millennium, with its "Matugen" colour option fed
  # from the current caelestia scheme. That option re-reads its colour file
  # every 1.5s, so Steam follows scheme changes live, without a restart.
  home-manager.users.${username} = { config, lib, pkgs, ... }: let
    # Pinned by rev + hash (not a flake input) because it runs JavaScript
    # inside the Steam client: bumping it should mean reading the new
    # version first. Its colour file css/main/colors/matugen.css is replaced
    # with a symlink to the copy the caelestia CLI renders from the template
    # below.
    steamMaterialTheme = pkgs.runCommand "steam-material-theme-caelestia" { } ''
      cp -r --no-preserve=mode ${pkgs.fetchFromGitHub {
        owner = "kuska1";
        repo = "Material-Theme";
        rev = "114522b6db129a6f87eb4eb89195ef277656ac20";
        hash = "sha256-Ss4D+xIvJUKX62QDqpzww4NCicG3ljwMFa5S97QAL8c=";
      }} $out
      ln -sf ${config.xdg.stateHome}/caelestia/theme/steam-material.css $out/css/main/colors/matugen.css
      ${lib.concatStrings (lib.mapAttrsToList (was: now: ''
        files=$(grep -rlF -- ${lib.escapeShellArg was} $out) || {
          echo "steam.nix: the theme no longer has the class ${was} (steamClassRenames)" >&2
          exit 1
        }
        sed -i ${lib.escapeShellArg "s/${was}/${now}/g"} $files
      '') steamClassRenames)}
      cat ${storeHeaderCss} >> $out/css/main/web/store.css
    '';

    # Steam renamed all its client's CSS classes in its update of 20
    # December 2026. The theme is written with the old names, and
    # Millennium turns them into the new ones as it serves the theme, from
    # a table of its own. A class missing from that table keeps its old
    # name, matches nothing, and that part of Steam stays stock. These are
    # the ones found missing, old name to new, replaced in the theme's
    # files here. The build fails when the theme no longer has an old name,
    # which is when to look whether its entry is still needed.
    #
    # To find a new name: the stock colour or size that shows, searched for
    # in ~/.local/share/Steam/steamui/css/, gives the class.
    steamClassRenames = {
      # The library's right-hand side (home, collections): its background
      # stayed Steam's blue-grey gradient.
      "_2gSXCB6PbOlMxslr8hm6dm" = "_4jbG0oe2QO4-";
    };

    # The store's header bar (Browse, Recommendations, ..., search) stayed
    # Steam-blue: the theme only rounds its search form, and its colour
    # rules for the search button are for older class names. These recolour
    # the bar, the shadow strip under it, the search field and the search
    # button with the theme's own variables. Steam's class names are hashes
    # that change when it rebuilds its store (the theme collects several
    # generations of them), so if the bar turns blue again, the names below
    # need refreshing; data-featuretarget="store-menu-v7" is the stable
    # element the header renders into.
    storeHeaderCss = pkgs.writeText "steam-store-header.css" ''

      /* caelestia: store header colours (modules/gaming/steam.nix) */
      body .XLbP8xOkCYw- {
          background: var(--md-sys-color-surface-container);
      }
      body [data-featuretarget="store-menu-v7"] .hjG2apu1gQc- {
          background: unset;
      }
      body form.Tx-rbJxeMFs- {
          background: var(--md-sys-color-surface-container-highest);
      }
      body form.Tx-rbJxeMFs- .A42lZ-U1dhI- {
          border-style: none;
          box-shadow: unset;
          background: unset;
          color: var(--md-sys-color-on-surface-variant);
      }
    '';

    # Every --md-sys-color-* variable the theme reads, in caelestia's
    # camelCase scheme names (the template converts them to kebab-case).
    # The theme's own matugen.css uses rgb(...) values, which is what the
    # CLI's `.rgb` produces.
    steamMaterialColours = [
      "background" "error" "errorContainer" "inverseOnSurface" "inversePrimary" "inverseSurface"
      "onBackground" "onError" "onErrorContainer" "onPrimary" "onPrimaryContainer" "onPrimaryFixed"
      "onPrimaryFixedVariant" "onSecondary" "onSecondaryContainer" "onSecondaryFixed"
      "onSecondaryFixedVariant" "onSurface" "onSurfaceVariant" "onTertiary" "onTertiaryContainer"
      "onTertiaryFixed" "onTertiaryFixedVariant" "outline" "outlineVariant" "primary"
      "primaryContainer" "primaryFixed" "primaryFixedDim" "scrim" "secondary" "secondaryContainer"
      "secondaryFixed" "secondaryFixedDim" "shadow" "surface" "surfaceBright" "surfaceContainer"
      "surfaceContainerHigh" "surfaceContainerHighest" "surfaceContainerLow" "surfaceContainerLowest"
      "surfaceDim" "surfaceTint" "surfaceVariant" "tertiary" "tertiaryContainer" "tertiaryFixed"
      "tertiaryFixedDim"
    ];
    steamMaterialTemplate = let
      kebab = name: lib.concatMapStrings (c: if c != lib.toLower c then "-${lib.toLower c}" else c) (lib.stringToCharacters name);
    in ''
      /* Rendered by the caelestia CLI on every scheme change — see
         modules/gaming/steam.nix in SuccubiOS. */
      :root {
        --theme-color: "Matugen";
        /* The theme hue-rotates a few of its images by this; its built-in
           colour presets all sit at roughly (preset hue - 215deg). */
        --hue-rotate: calc({{ primary.hue }}deg - 215deg);
        --md-sys-color-source-color: {{ primary_paletteKeyColor.rgb }};
      ${lib.concatMapStrings (n: "  --md-sys-color-${kebab n}: {{ ${n}.rgb }};\n") steamMaterialColours}}

      /* Light/dark follows the scheme too, overriding the theme's own
         Appearance option: the same variables its appearance/{dark,light}.css
         set, with the doubled :root winning on specificity whichever order
         Millennium injects the two in. --ON/--OFF are the theme's own
         space-toggle values, picked per mode through --caelestia-*-if-<mode>. */
      :root:root {
        color-scheme: only {{ mode }} !important;
        --scheme: {{ mode }};
        --caelestia-light-if-light: var(--ON);
        --caelestia-light-if-dark: var(--OFF);
        --caelestia-dark-if-light: var(--OFF);
        --caelestia-dark-if-dark: var(--ON);
        --scheme-light: var(--caelestia-light-if-{{ mode }});
        --scheme-dark: var(--caelestia-dark-if-{{ mode }});
        --caelestia-colour-if-light: white;
        --caelestia-colour-if-dark: black;
        --scheme-color: var(--caelestia-colour-if-{{ mode }});
        --caelestia-inverse-if-light: black;
        --caelestia-inverse-if-dark: white;
        --scheme-color-inverse: var(--caelestia-inverse-if-{{ mode }});
      }
    '';
  in {
    # MangoHud's settings (mangohudConf above), as a file of its own
    # rather than a link into the Nix store: Super+H's mangohud-toggle
    # writes to it. Put back at every activation, so the overlay starts
    # hidden after a login or a deploy and a change to the settings gets
    # here. Written in place when it's already there, for the same reason
    # as in mangohud-toggle; the `rm` is for the link an earlier version
    # of this left (home-manager's programs.mangohud).
    home.activation.mangohudConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      conf="${config.xdg.configHome}/MangoHud/MangoHud.conf"
      $DRY_RUN_CMD mkdir -p "$(dirname "$conf")"
      if [ -L "$conf" ]; then $DRY_RUN_CMD rm -f "$conf"; fi
      if [ -z "''${DRY_RUN_CMD:-}" ]; then cat ${mangohudConf} > "$conf"; fi
    '';

    # Super+H ("HUD"): MangoHud's overlay on and off, a Hyprland bind
    # like every other shortcut here, so Hyprland takes the key and the
    # game never sees it. It was free: the dots, the shell, the macro pad
    # and this repo's own binds don't use H with any modifier.
    #
    # Appended to home/hyprland.nix's hypr-user.lua (`text` merges as lines).
    xdg.configFile."caelestia/hypr-user.lua".text = lib.mkAfter ''

      -- MangoHud's overlay on/off, in whatever game is running
      -- (gaming/steam.nix).
      hl.bind("SUPER + H", hl.dsp.exec_cmd("${mangohudToggle}/bin/mangohud-toggle"))
    '';

    # Where Millennium looks for themes.
    xdg.dataFile."Steam/millennium/themes/Material-Theme".source = steamMaterialTheme;
    # Rendered into ~/.local/state/caelestia/theme on every scheme change
    # (see home/caelestia.nix).
    xdg.configFile."caelestia/templates/steam-material.css".text = steamMaterialTemplate;

    # Millennium owns its config.json (its settings UI writes there), so
    # this only merges in what the theme needs, on every activation:
    # Material as the active theme, its colour option set to Matugen, and
    # update checks off — Millennium and the theme are pinned here, so their
    # in-app update prompts would point at versions Nix won't install.
    home.activation.configureMillennium = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      cfg="${config.xdg.configHome}/millennium/config.json"
      $DRY_RUN_CMD mkdir -p "$(dirname "$cfg")"
      [ -s "$cfg" ] || $DRY_RUN_CMD cp --no-preserve=mode ${pkgs.writeText "millennium-empty.json" "{}"} "$cfg"
      $DRY_RUN_CMD ${pkgs.jq}/bin/jq '
        .themes.activeTheme = "Material-Theme"
        | .themes.conditions["Material-Theme"].Color = "Matugen"
        | .general.checkForMillenniumUpdates = false
        | .general.checkForPluginAndThemeUpdates = false
      ' "$cfg" > "$cfg.tmp" \
        && $DRY_RUN_CMD mv "$cfg.tmp" "$cfg"
    '';
  };
}
