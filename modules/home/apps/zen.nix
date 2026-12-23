{ config, pkgs, lib, inputs, ... }:

# Zen browser (the default browser), live-themed from the caelestia scheme
# through CaelestiaZen, a community Sine mod, plus the dots' cosmetic
# userChrome.css.
#
# Why a mod: caelestia's official Firefox route (the CaelestiaFox extension
# and native host in the dots' firefox/ dir) pushes colours through
# Firefox's theme API, which Zen mostly ignores, and upstream marks Zen
# theming won't-fix (caelestia-dots/caelestia#148, #424). CaelestiaZen
# instead reads the CLI's scheme.json (~/.local/state/caelestia) from its
# chrome script and injects the colours into Zen's UI, reloading them
# whenever the file changes. Since 2.0 it also restyles Zen as an M3
# Expressive app and follows caelestia's light/dark mode; both can be
# switched off in the mod's Sine settings.
#
# Also the extensions and the spaces every install starts with (`extensions`
# and `spaces` below).
let
  dots = inputs.caelestia-dots-src;

  # Pinned by rev + hash rather than as a flake input, so `nix flake
  # update` leaves it alone: it runs with full browser privileges, so a bump
  # should mean reading the new theme-sync.uc.js first (docs/deploying.md),
  # then editing rev/hash. This is 2.0.0.
  caelestiaZen = pkgs.fetchFromGitHub {
    owner = "dim-ghub";
    repo = "CaelestiaZen";
    rev = "a46830994eef22c2b6d8cc355baea36c7a400afd";
    hash = "sha256-DHLkITD83thWrQ0VQfd1FJ+DLxi3xO+1h/f95hNTYBU=";
  };

  # The profile directory Zen created on its first launch. Declaring the
  # profile below makes home-manager own ~/.config/zen/profiles.ini, so this
  # must match the existing directory exactly, or Zen opens a new, empty
  # profile (the old one stays on disk, unused). On a fresh install
  # home-manager creates this same name, so it isn't tied to this machine.
  zenProfilePath = "kn7ftk1l.Default Profile";
  zenProfileDir = "${config.xdg.configHome}/zen/${zenProfilePath}";

  # Extensions every install starts with: each one's ID (about:support
  # lists them, under Add-ons) and its name in its addons.mozilla.org
  # address. Zen installs the ones that are missing on its next start, from
  # Mozilla's site, and keeps them updated from there like any other: no
  # version is pinned here. They can be switched off in about:addons, but
  # not removed while they're listed. Taking one off this list doesn't
  # uninstall it; it only becomes removable again.
  #
  # Only which extensions: their own settings and data (uBlock's filters,
  # Violentmonkey's scripts, the Bitwarden login, ...) stay in the profile,
  # and the nightly backup has them.
  extensions = {
    "uBlock0@raymondhill.net" = "ublock-origin";                           # ad and tracker blocker
    "{446900e4-71c2-419f-a6a7-df9c091e268b}" = "bitwarden-password-manager";
    "vpn@proton.ch" = "proton-vpn-firefox-extension";                      # VPN for the browser alone
    "addon@darkreader.org" = "darkreader";                                 # dark mode for every site
    "{aecec67f-0d10-4fa7-b7c7-609a2db280cf}" = "violentmonkey";            # userscripts
    "user-agent-switcher@ninetailed.ninja" = "uaswitcher";                 # for sites that turn a browser away by name
    "{b9db16a4-6edc-47ec-a1f4-b86292ed211d}" = "video-downloadhelper";     # saves videos from pages

    # YouTube
    "enhancerforyoutube@maximerf.addons.mozilla.org" = "enhancer-for-youtube";
    "{3c6bf0cc-3ae2-42fb-9993-0d33104fdcaf}" = "youtube-addon";            # Improve YouTube!
    "{762f9885-5a13-4abd-9c77-433dcd38b8fd}" = "return-youtube-dislikes";

    # Games' sites
    "{1be309c5-3e4f-4b99-927d-bb500eb4fa88}" = "augmented-steam";          # prices, history and more on the Steam store
    "btroblox@nrmu.eu" = "rebtroblox";                                     # the same for roblox.com
  };

  # The spaces every install starts with, in sidebar order, and the
  # essentials of each. Each space has a container of the same name, so each
  # keeps its own cookies and logins, and its essentials are the ones of
  # that container.
  #
  # zen-spaces.py, next to this file, writes them into the profile, when Zen
  # isn't running: at every activation and every time Zen is started. It
  # says how: on a new profile they're created before Zen's first start; on
  # one whose spaces were made by hand, the first space there is taken as
  # the first here, the second as the second, and so on, each keeping its
  # tabs and logins. From then on a space is known by what it was, not by its
  # place or its name, so `name`, `icon` and the container's colour and icon
  # can change here freely. `id` is what it's known by: it stays as it is.
  # For a new space, `uuidgen` gives one.
  #
  # An essential is an address. One that's missing from its space is added;
  # one that's there, pinned by hand on that site, is left as it is. So is
  # everything not listed here: spaces, essentials and tabs made in Zen stay,
  # on that machine. An essential taken off this list stays too, until it's
  # removed in Zen; one still on the list comes back.
  #
  # Only addresses, not logins: those stay in the profile, and the nightly
  # backup has them.
  spaces = [
    {
      name = "Personal";
      icon = "🤓";
      id = "882023e4-51d8-4b14-9efe-db286bd2bee8";
      container = { color = "yellow"; icon = "fingerprint"; };
      essentials = [
        "https://mail.proton.me/"
      ];
    }
    {
      name = "Hyena";
      icon = "😈";
      id = "d3ae8a9a-cbad-4ac4-b62c-00bad3c55d37";
      container = { color = "pink"; icon = "pet"; };
      essentials = [
        "https://mail.proton.me/"
      ];
    }
    {
      name = "Work";
      icon = "💼";
      id = "cf3debfd-b1df-4f2b-8f36-b3c5d04ad331";
      container = { color = "violet"; icon = "briefcase"; };
      essentials = [
        "https://mail.google.com/mail/u/0/"
        "https://calendar.google.com/calendar/u/0/r"
        "https://chat.google.com/app/home"
        "https://outlook.cloud.microsoft/mail/"
        "https://outlook.cloud.microsoft/calendar/view/workweek"
        "https://teams.cloud.microsoft/"
      ];
    }
  ];

  # Not the zen-browser flake's `spaces` and `pins` options: whenever one is
  # used, its step sorts every tab in the profile by `index`, which is a
  # tab's place in its own back/forward history, so essentials and tabs
  # changed order at every boot. They also want each machine's spaces and
  # containers to have the same IDs, which ones made by hand don't. Nor
  # home-manager's `containers`, which replaces the whole file with a
  # read-only one and doesn't know Zen's newer colours.
  writeSpaces = lib.escapeShellArgs [
    "${pkgs.python3.withPackages (ps: [ ps.lz4 ])}/bin/python3"
    "${./zen-spaces.py}"
    zenProfileDir
    "${pkgs.writeText "zen-spaces.json" (builtins.toJSON spaces)}"
    "${pkgs.lsof}/bin/lsof"
  ];
in
{
  imports = [ inputs.zen-browser.homeModules.beta ];

  programs.zen-browser = {
    enable = true;
    setAsDefaultBrowser = true;

    # Firefox's enterprise policies, built into the browser's package.
    # "normal_installed": installed without asking, and can be disabled
    # ("force_installed" couldn't even be that).
    policies.ExtensionSettings = lib.mapAttrs (_: slug: {
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
      installation_mode = "normal_installed";
    }) extensions;

    profiles.default = {
      id = 0;
      name = "Default Profile";
      path = zenProfilePath;
      # storeId left unset: the profiles.ini Zen generated itself had no
      # StoreID either, and setting one opts the profile into Firefox's
      # newer profile-groups handling.

      # The dots' zen/userChrome.css. Cosmetic only (its colour section is
      # commented out upstream; colours come from CaelestiaZen): URL bar
      # text centred when unfocused, a pop-in animation for the floating URL
      # bar, rounded search-engine buttons, unloaded tabs in grayscale, a
      # small press animation on buttons/tabs. readFile, because a plain
      # string here is taken as the CSS itself, not a path.
      #
      # Then: when the desktop asks for reduced motion (GTK's animations
      # setting, off in the shell's game mode and always with lowMemory,
      # home/caelestia.nix), Zen cuts its own animations, but the dots'
      # above and a few of Zen's don't check for it. This shortens every
      # animation and transition in the browser's UI to 1 ms: not 0, so
      # the events Zen's scripts wait for at their end still come, and
      # looping ones run once instead of every millisecond. Websites see
      # the same request and decide for themselves.
      userChrome = builtins.readFile "${dots}/zen/userChrome.css" + ''

        @media (prefers-reduced-motion: reduce) {
          *, *::before, *::after {
            animation-duration: 1ms !important;
            animation-delay: 0s !important;
            animation-iteration-count: 1 !important;
            transition-duration: 1ms !important;
            transition-delay: 0s !important;
          }
        }
      '';

      # Sine: the userChrome-JS mod loader CaelestiaZen runs under. The flake
      # installs its bootloader into the Zen package and links its (pinned)
      # engine into the profile's chrome/JS.
      sine.enable = true;

      settings = {
        # Firefox-based browsers ignore userChrome.css without this.
        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

        # Sine updates itself by default, downloading and running an updater
        # that overwrites chrome/JS — files that are Nix-managed and pinned
        # by the zen-browser flake input here. Off, for Sine and for mods
        # (CaelestiaZen is also marked no-updates in registerCaelestiaZen).
        "sine.engine.auto-update" = false;
        "sine.auto-updates" = false;

        # Theme only the browser UI, like caelestia's own Firefox
        # integration. The mod's default ("balanced") also tints every
        # website through Zen Boosts. Set here, it wins over the mod's
        # settings page on every start.
        "caelestia.zen.tint" = "off";
      };
    };
  };

  # The mod's files, straight from the pinned source. Only its own
  # subdirectory is linked, not sine-mods/ itself: Sine writes
  # mods.json/chrome.css/content.css there at runtime, so that directory
  # must stay writable.
  xdg.configFile."zen/${zenProfilePath}/chrome/sine-mods/caelestia-zen".source = caelestiaZen;

  # Sine only loads mods listed in sine-mods/mods.json, which it also edits
  # itself (enable toggles, metadata), so it can't be a read-only symlink.
  # This merges CaelestiaZen's entry into it on every activation.
  # origin = "store" is what lets Sine run the mod's script: it only runs JS
  # from store-installed mods, unless the global sine.allow-unsafe-js pref
  # is on — which would allow JS from any mod.
  home.activation.registerCaelestiaZen = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mods="${zenProfileDir}/chrome/sine-mods/mods.json"
    $DRY_RUN_CMD mkdir -p "$(dirname "$mods")"
    [ -s "$mods" ] || $DRY_RUN_CMD cp --no-preserve=mode ${pkgs.writeText "sine-mods-empty.json" "{}"} "$mods"
    $DRY_RUN_CMD ${pkgs.jq}/bin/jq --slurpfile mod "${caelestiaZen}/theme.json" \
      '.["caelestia-zen"] = ((.["caelestia-zen"] // {}) + $mod[0] + { enabled: true, origin: "store", "no-updates": true })' \
      "$mods" > "$mods.tmp" \
      && $DRY_RUN_CMD mv "$mods.tmp" "$mods"
  '';

  # A failure here mustn't stop the rest of the activation: Zen still works
  # without it.
  home.activation.zenSpaces = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${writeSpaces} \
      || echo "zen.nix: couldn't write Zen's spaces into its profile" >&2
  '';

  # Zen is usually open during a rebuild, and the activation then leaves its
  # spaces alone. So they're also written whenever Zen is started: this
  # `zen-beta` goes in front of the browser's own on the PATH, which is how
  # its launcher entry, links from other apps and the macro pad start it.
  # With Zen already running, or nothing to change, it only passes on to
  # the browser.
  home.packages = [
    (lib.hiPrio (pkgs.writeShellScriptBin "zen-beta" ''
      ${writeSpaces} || true
      exec ${config.programs.zen-browser.finalPackage}/bin/zen-beta "$@"
    ''))
  ];

  # Super+W, the dots' browser key, runs `firefox`, which isn't installed:
  # the key did nothing. Bound again, to Zen, through the `zen-beta`
  # above. Appended to home/hyprland.nix's hypr-user.lua (`text` merges
  # as lines).
  xdg.configFile."caelestia/hypr-user.lua".text = lib.mkAfter ''

    -- The browser: Zen instead of the dots' firefox (home/apps/zen.nix).
    hl.unbind("SUPER + W")
    hl.bind("SUPER + W", hl.dsp.exec_cmd("zen-beta"))
  '';
}
