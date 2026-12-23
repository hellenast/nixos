{ pkgs, username, ... }:

# Heroic Games Launcher: the Epic Games, GOG and Amazon Prime Gaming
# libraries, and any other Windows game added by hand, without Steam.
# Signing in to the stores and installing games happen inside it — see
# docs/gaming.md.
{
  environment.systemPackages = [
    # Heroic runs in an environment of its own, like Steam's, and looks in
    # there for what a game's settings can turn on: GameMode
    # (`gamemoderun`), MangoHud and gamescope. Without them in it, those
    # three switches do nothing. GameMode's service, and MangoHud's
    # settings and its Super+H, are gaming/steam.nix's.
    #
    # Wine and Proton are Heroic's own to fetch (its Wine Manager, or
    # gaming/protonplus.nix), into ~/.config/heroic/tools: nothing of them
    # is installed here.
    (pkgs.heroic.override {
      extraPkgs = pkgs: [ pkgs.gamemode pkgs.mangohud pkgs.gamescope ];
    })
  ];

  # --- Caelestia theme ---
  # Heroic's own custom themes: every .css file in the folder its settings
  # name is a theme, and the chosen one is put in the page with <body>'s
  # class set to the file's name. caelestia.css there is the template below,
  # rendered from the current scheme. Heroic reads it when it starts, so a
  # new scheme shows the next time it is opened.
  home-manager.users.${username} = { config, lib, pkgs, ... }: let
    # Which of the scheme's colours each of Heroic's variables takes. A
    # custom theme starts from nothing: Heroic's built-in themes each set
    # this whole list, and anything left out has no colour at all.
    roles = {
      surface = [ "neutral-01" "body-background" ];
      surfaceContainerLow = [ "background-darker" ];
      surfaceContainer = [ "neutral-02" "background" "modal-background" "icons-background" "navbar-background" ];
      surfaceContainerHigh = [ "neutral-03" "background-lighter" "background-light" "input-background" "search-bar-background" ];
      surfaceContainerHighest = [ "background-secondary" "background-hover" "disabled-button" ];
      inverseSurface = [ "neutral-08" ];
      outline = [ "status-denied" "text-quartenary" "disabled-button-overlay" "icon-disabled" "anticheat-unknown" ];
      outlineVariant = [ "neutral-04" "search-bar-border" "modal-border" "border-color" "divider" "osk-button-border" "icon-disabled-overlay" ];

      onSurface = [ "brand-text-01" "neutral-06" "neutral-07" "status-default-hover" "text-default" "text-primary" "text" "text-title" "text-gametitle" "action-icon-active" ];
      onSurfaceVariant = [ "brand-text-02" "neutral-05" "status-default" "base-06" "text-secondary" "text-muted" "navbar-inactive" "action-icon" "anticheat-running" ];
      # Heroic's name for the text on a filled button, whatever its colour.
      onPrimary = [ "text-tertiary" ];

      primary = [ "brand-primary" "brand-text-03" "accent" "text-hover" "link-highlight" "navbar-accent" "primary" "primary-button" "play-button" "install-button" "download-button" "button-stroke" "action-icon-hover" ];
      primaryFixedDim = [ "brand-primary-hover" "primary-hover" "accent-overlay" "primary-button-hover" "install-button-hover" "download-button-overlay" ];
      primaryFixed = [ "primary-active" ];
      secondary = [ "brand-secondary" "brand-text-05" "status-info" "secondary" "secondary-button" ];
      secondaryFixedDim = [ "brand-secondary-hover" "secondary-hover" "secondary-button-overlay" ];
      secondaryFixed = [ "secondary-active" ];
      secondaryContainer = [ "navbar-active-background" ];
      onSecondaryContainer = [ "navbar-active" ];

      # Warnings are the tertiary colour, not the scheme's `yellow`: the
      # named hues follow the wallpaper too (yellow can come out a pale
      # green, a shade off the text), and a warning has to stand apart
      # from both the text and the accent.
      tertiary = [ "brand-text-04" "status-warning" "text-warning" "text-log" "text-pause-cancel" "tertiary-button" "warning" "anticheat-planned" ];
      tertiaryFixedDim = [ "tertiary-button-overlay" ];
      success = [ "status-success" "success-button" "success" "anticheat-supported" ];
      error = [ "status-danger" "text-danger" "stop-button" "cancel-button" "danger" "error" "anticheat-broken" ];
      errorContainer = [ "anticheat-denied" ];
    };

    # A colour at an opacity, and the hovered shade of a status colour: a
    # step towards the text colour, so lighter in dark mode and darker in
    # light. (The scheme has no hover shade for these, and its `red` or
    # `green` are other hues altogether.)
    alpha = colour: opacity: "rgb({{ ${colour}.red }} {{ ${colour}.green }} {{ ${colour}.blue }} / ${opacity})";
    hover = colour: "color-mix(in srgb, #{{ ${colour}.hex }} 85%, #{{ onSurface.hex }})";

    heroicTemplate = ''
      body.caelestia {
      ${lib.concatStrings (lib.mapAttrsToList (colour: variables:
        lib.concatMapStrings (variable: "  --${variable}: #{{ ${colour}.hex }};\n") variables
      ) roles)}
        --status-success-hover: ${hover "success"};
        --status-warning-hover: ${hover "tertiary"};
        --status-danger-hover: ${hover "error"};
        --status-info-hover: ${hover "secondary"};
        --success-hover: ${hover "success"};
        --warning-hover: ${hover "tertiary"};
        --danger-hover: ${hover "error"};
        --cancel-button-overlay: ${hover "error"};
        --cancel-button-hover: ${hover "error"};
        --danger-rgb: {{ error.red }}, {{ error.green }}, {{ error.blue }};

        --accent-02: ${alpha "primary" "0.35"};
        --eighty-percent-black: ${alpha "scrim" "0.8"};
        --sixty-percent-black: ${alpha "scrim" "0.6"};
        --modal-backdrop: ${alpha "scrim" "0.6"};
        --background-darker-80: ${alpha "surface" "0.8"};
        --gamecard-title-color: ${alpha "surface" "0.85"};
        --gradient-gamecard: linear-gradient(180deg, ${alpha "surface" "0.4"} 1.8%, var(--gamecard-title-color) 45%);
        --gradient-01: linear-gradient(270.36deg, #{{ tertiary.hex }} 1.57%, #{{ primary.hex }} 96.46%);
        --gradient-02: linear-gradient(270.36deg, #{{ primary.hex }} 1.57%, #{{ secondary.hex }} 96.46%);
        /* One flat page: no glow behind the library. */
        --gradient-body-background: linear-gradient(90deg, var(--body-background) 0%, var(--body-background) 100%);

        --current-background: var(--body-background);
        --bg-primary: var(--background);
        --controller-hints-background: transparent;
        --osk-background: var(--body-background);
        --osk-button-background: var(--input-background);

        /* Scrollbars, form controls and the like in the mode's own look. */
        color-scheme: {{ mode }};
      }

      /* What Heroic colours without asking its variables. */
      body.caelestia ::-webkit-scrollbar-thumb { background: #{{ outline.hex }}; }
      body.caelestia ::-webkit-scrollbar-thumb:hover { background: #{{ onSurfaceVariant.hex }}; }
      body.caelestia ::-webkit-scrollbar-thumb:active { background: #{{ primary.hex }}; }
      body.caelestia hr { border-color: #{{ outlineVariant.hex }}; }
      body.caelestia .defaults-hint { background: #{{ secondaryContainer.hex }}; color: #{{ onSecondaryContainer.hex }}; }
      body.caelestia .gameConfigContainer .mainInfo,
      body.caelestia .gameConfigContainer .extraInfo { outline-color: #{{ outlineVariant.hex }}; }
      body.caelestia .gameConfigContainer .wikiLink,
      body.caelestia .gameConfigContainer .wikiLink a { color: #{{ onPrimary.hex }}; }
      body.caelestia .progressDialog.log-box,
      body.caelestia .errorDialog.error-box,
      body.caelestia .logs-wrapper .setting.log-box { background-color: #{{ surfaceContainerLowest.hex }}; }
      body.caelestia .log-error { color: #{{ error.hex }}; }
      body.caelestia .log-info { color: #{{ onSurfaceVariant.hex }}; }
      body.caelestia .errorDialog .Dialog__headerTitle,
      body.caelestia .errorDialog.contentHeader { color: #{{ error.hex }}; }
      body.caelestia .tableFieldWrapper .Field.error input { border-color: #{{ error.hex }}; }
      body.caelestia .HelpButton { color: #{{ onSurface.hex }}; border-color: #{{ outline.hex }}; background-color: #{{ surfaceContainerHighest.hex }}; }
      body.caelestia .HelpContent button { background-color: #{{ primary.hex }}; color: #{{ onPrimary.hex }}; }
      body.caelestia .heroic-tour-highlight { background-color: ${alpha "primary" "0.1"}; }
      body.caelestia .dlcItem,
      body.caelestia .gameListItem { border-bottom-color: #{{ outlineVariant.hex }}; }
      body.caelestia .appName { color: #{{ outline.hex }}; }
      body.caelestia .wineManager .wineList .gameListHeader span { color: #{{ onSurface.hex }}; }
      body.caelestia .gamescore .circle.green,
      body.caelestia .howLongToBeat .circle.green { border-color: #{{ success.hex }}; }
      body.caelestia .gamescore .circle.yellow,
      body.caelestia .howLongToBeat .circle.yellow { border-color: #{{ tertiary.hex }}; }
      body.caelestia .gamescore .circle.red,
      body.caelestia .howLongToBeat .circle.red { border-color: #{{ error.hex }}; }
      body.caelestia .discountFilters__viewButton:hover:not(.discountFilters__viewButton--active),
      body.caelestia .discountFilters__toggle:hover,
      body.caelestia .discountFilters__segment:hover:not(.discountFilters__segment--active),
      body.caelestia .discountsScreen__storeTab:hover:not(.discountsScreen__storeTab--active) { background-color: ${alpha "onSurface" "0.06"}; }
      body.caelestia .discountFilters__labelMeta,
      body.caelestia .discountsScreen__regionCurrency { background-color: ${alpha "onSurface" "0.08"}; }

      /* Text on a filled shape, where Heroic writes it in the page's text
         colour or a fixed near-black: the warning banner (on the error
         container), the glyph in the round play, download and cancel
         icons, and Console Mode's hovered quit buttons and its badge. */
      body.caelestia .WarningMessage { color: #{{ onErrorContainer.hex }}; }
      body.caelestia :is(.playIcon, .downIcon, .cancelIcon, .installIcon, .notAvailableIcon) circle + path { fill: #{{ onPrimary.hex }}; }
      body.caelestia .consoleQuitButton:is(:hover, :focus-visible) { color: #{{ onError.hex }}; }
      body.caelestia .consoleTitleBar { color: #{{ onTertiary.hex }}; }
    '';

    # What config.json starts as where Heroic has never run. Heroic fills
    # in every setting a config.json leaves out with its default, except
    # these two: left out, they are saved as nothing, and new games get no
    # Wine prefix. They are Heroic's own defaults.
    firstConfig = pkgs.writeText "heroic-first-config.json" (builtins.toJSON {
      version = "v0";
      defaultSettings = let
        prefixes = "${config.home.homeDirectory}/Games/Heroic/Prefixes";
      in {
        defaultWinePrefixDir = prefixes;
        winePrefix = "${prefixes}/shared";
      };
    });
  in {
    # Rendered into ~/.local/state/caelestia/theme on every scheme change
    # (see home/caelestia.nix), and linked into the themes folder.
    xdg.configFile."caelestia/templates/heroic.css".text = heroicTemplate;
    xdg.configFile."heroic/themes/caelestia.css".source =
      config.lib.file.mkOutOfStoreSymlink "${config.xdg.stateHome}/caelestia/theme/heroic.css";

    # Heroic owns its settings (its own screens write them), so this only
    # merges in the two the theme needs, on every activation: the themes
    # folder in config.json, and the theme chosen in store/config.json.
    #
    # The theme is chosen only once its file is rendered (after
    # renderCaelestiaTemplates; there is none before the first scheme): with
    # the class on <body> and no CSS behind it, Heroic is white with white
    # text. For the same reason it is un-chosen if the file has gone.
    home.activation.configureHeroicTheme = lib.hm.dag.entryAfter [ "renderCaelestiaTemplates" ] ''
      heroic="${config.xdg.configHome}/heroic"
      cfg="$heroic/config.json"
      store="$heroic/store/config.json"
      $DRY_RUN_CMD mkdir -p "$heroic/store"

      [ -s "$cfg" ] || $DRY_RUN_CMD cp --no-preserve=mode ${firstConfig} "$cfg"
      $DRY_RUN_CMD ${pkgs.jq}/bin/jq --arg themes "$heroic/themes" \
        '.defaultSettings.customThemesPath = $themes' "$cfg" > "$cfg.tmp" \
        && $DRY_RUN_CMD mv "$cfg.tmp" "$cfg"

      if [ -s "${config.xdg.stateHome}/caelestia/theme/heroic.css" ]; then
        theme='.theme = "caelestia.css"'
      else
        theme='if .theme == "caelestia.css" then del(.theme) else . end'
      fi
      [ -s "$store" ] || $DRY_RUN_CMD cp --no-preserve=mode ${pkgs.writeText "heroic-empty.json" "{}"} "$store"
      $DRY_RUN_CMD ${pkgs.jq}/bin/jq --tab "$theme" "$store" > "$store.tmp" \
        && $DRY_RUN_CMD mv "$store.tmp" "$store"
    '';
  };
}
