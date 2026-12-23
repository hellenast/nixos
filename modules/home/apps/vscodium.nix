{ pkgs, lib, inputs, config, environments, lowMemory, ... }:

# VSCodium with the caelestia dots' settings, the dots' theme extension
# (caelestia-vscode-integration), which generates a "Caelestia" colour theme
# from the current scheme, and the extensions in `extensions` below.
let
  # Extensions every install starts with, from nixpkgs (`pkgs.vscode-extensions`
  # has the list). They are installed the way the Extensions panel would,
  # into ~/.vscode-oss/extensions, and only when missing: after that
  # VSCodium updates them itself, like one installed by hand, and removing
  # one from here doesn't uninstall it. Not nixpkgs' read-only extensions
  # folder (vscode-with-extensions): the theme extension below has to write
  # inside its own.
  extensions = with pkgs.vscode-extensions; [
    jnoortheen.nix-ide     # Nix syntax, and errors and completion through nixd (settings, below)
    anthropic.claude-code  # Claude Code's panel in the editor

    vue.volar                       # Vue
    biomejs.biome                   # Biome: JS/TS linter and formatter
    ms-azuretools.vscode-containers # Dockerfiles, compose files, running containers
    ms-vscode.makefile-tools        # Makefile projects
    hediet.vscode-drawio            # draw.io diagrams inside the editor
    grapecity.gc-excelviewer        # CSV/Excel files as tables
  ] ++ lib.optionals (!lowMemory) heavyExtensions;

  # Left out with little RAM (lowMemory in the machine's variables.nix):
  # SonarLint's language server is a Java program that held about 500 MiB
  # all the time on hyena-lt-intel's 3.5 GiB, and GitLens is the heaviest
  # of the rest. VSCodium's own git support (inline blame included) covers
  # most of what GitLens does.
  heavyExtensions = with pkgs.vscode-extensions; [
    sonarsource.sonarlint-vscode    # Sonar's rules while editing (connected mode for SonarQube/SonarCloud)
    eamodio.gitlens                 # git blame/history inline
  ];

  # Installing only adds what's missing, so on a lowMemory machine that
  # already had them, they're uninstalled (activation below).
  extensionRemovals = lib.optionalString lowMemory (lib.concatMapStringsSep "\n" (ext:
    "uninstallExtension ${lib.escapeShellArg (lib.toLower ext.vscodeExtUniqueId)}"
  ) heavyExtensions);

  # What the activation step needs from each: its id (the name of its
  # folder, lowercase, before the version) and its .vsix, which is what
  # nixpkgs' package is unpacked from.
  extensionInstalls = lib.concatMapStringsSep "\n" (ext:
    "installExtension ${lib.escapeShellArg (lib.toLower ext.vscodeExtUniqueId)} ${ext.src}"
  ) extensions;

  dots = inputs.caelestia-dots-src;

  # The dots' settings, plus what the extensions above need on this system.
  # Read as plain JSON: if the dots ever put comments in theirs, this stops
  # evaluating and they have to be stripped first.
  settings = builtins.fromJSON (builtins.readFile "${dots}/vscode/settings.json") // lib.optionalAttrs (!lowMemory) {
    # SonarQube for IDE's language server is a Java program (21 or newer),
    # and the extension from nixpkgs is the build without a JRE inside.
    # Without this it can't start, and offers to download a JRE that
    # wouldn't run here. Only the extension uses this one: Java for
    # projects comes from mise (apps/dev.nix).
    "sonarlint.ls.javaHome" = pkgs.jre_headless.home;

    # Nix IDE with nixd behind it: errors as they're typed, what an option
    # or a package is on hover, completion, go to definition. Without a
    # language server the extension only colours the syntax. nixd
    # evaluates nixpkgs to answer, a gigabyte or so of RAM while a .nix
    # file is open, which is why it's in this block.
    "nix.enableLanguageServer" = true;
    "nix.serverPath" = "${pkgs.nixd}/bin/nixd";
  } // {
    # The dots format every file on save, and for Nix that would be nixd
    # reflowing the whole file in nixfmt's style at the first save. This
    # repo's .nix files are laid out by hand: they're left as typed.
    "[nix]"."editor.formatOnSave" = false;

    # The Biome extension adds its site to the domains JSON schemas may be
    # downloaded from (for biome.json's) when it isn't listed, by writing
    # to this file. It can't, the file being read-only in the nix store,
    # and VSCodium then opens it on every start with that change unsaved.
    # Listed here, the extension leaves it alone. VSCodium's own trusted
    # domains still apply: this adds to them.
    "json.schemaDownload.trustedDomains"."https://biomejs.dev" = true;
  };
  settingsFile = name: values: (pkgs.formats.json { }).generate name values;

  # --- Environments ---
  # Each environment (variables.nix, home/environments.nix) gets a
  # VSCodium instance of its own: a second folder of VSCodium's own data
  # (open windows, recent folders, extensions' state and sign-ins), with
  # the same settings. Everything in that instance runs with the
  # environment's variables: terminals, tasks, extensions. The extensions
  # themselves are shared (~/.vscode-oss/extensions).
  #
  # An instance and not a setting per project, because the Claude Code
  # extension reads its login and history itself, from one folder per
  # instance, and the setting that names that folder
  # (claudeCode.environmentVariables) can't be set per project. It's set
  # here anyway, next to the variable: it's what the extension documents.
  envs = import ../environments-lib.nix { inherit lib pkgs config environments; };
  environmentSettings = name: settings // {
    "claudeCode.environmentVariables" = [
      { name = "CLAUDE_CONFIG_DIR"; value = (envs.variables name).CLAUDE_CONFIG_DIR; }
    ];
  };

  # Run by `codium` before it starts. A file or folder inside one of an
  # environment's folders opens in that environment's instance, which
  # covers the terminal (`codium .`) and the file manager; so does its
  # launcher entry (below), which names the instance. Either way the
  # environment is entered first, so the instance starts with its
  # variables.
  #
  # Not covered: File > Open Folder from a window of the main instance.
  # That window stays in the main instance, outside the environment.
  enterInstance = name: ''
    set -- --user-data-dir ${lib.escapeShellArg (envs.vscodium name)} "$@"
          . ${envs.enter name}
          break'';
  pickInstance = pkgs.writeText "vscodium-instance-by-folder.sh" ''
    case " $* " in
      ${lib.concatStrings (lib.mapAttrsToList (name: _: ''
        *" --user-data-dir "${lib.escapeShellArg (envs.vscodium name)}" "*)
          . ${envs.enter name}
          ;;
      '') environments)}
      *" --user-data-dir"*) ;;
      *)
        for arg in "$@"; do
          case "$arg" in -*) continue ;; esac
          target=$(${pkgs.coreutils}/bin/realpath -m -- "$arg" 2>/dev/null) || continue
          case "$target/" in
            ${envs.byFolder enterInstance}
          esac
        done
        ;;
    esac
  '';

  # The extension ships as a versioned .vsix in the dots repo. Found by
  # suffix so a new version doesn't need a hand-edited name, and the
  # installed extension's directory name is derived from it.
  vscodeIntegrationDir = "${dots}/vscode/caelestia-vscode-integration";
  vscodeIntegrationVsixName = lib.findFirst (n: lib.hasSuffix ".vsix" n) null (builtins.attrNames (builtins.readDir vscodeIntegrationDir));
  vscodeIntegrationVsix = "${vscodeIntegrationDir}/${vscodeIntegrationVsixName}";
  vscodeIntegrationExtensionDir = "soramanew.${lib.removeSuffix ".vsix" vscodeIntegrationVsixName}";

  # Regenerates the extension's themes/caelestia.json from the current
  # scheme with the extension's own generator (out/theme.js), exactly as its
  # activate() does. The extension itself only does that once VSCodium has
  # started, after the window was already painted from the old file, so the
  # first launch after a scheme change showed stale colours. Running this
  # before every launch (wrapper below) and on every scheme change
  # (postHooks) keeps the file current before VSCodium reads it.
  vscodeThemeSync = pkgs.writeShellScript "caelestia-vscode-theme-sync" ''
    ext="$HOME/.vscode-oss/extensions/${vscodeIntegrationExtensionDir}"
    scheme="''${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/scheme.json"
    [ -f "$ext/out/theme.js" ] && [ -f "$scheme" ] || exit 0
    ${pkgs.nodejs}/bin/node -e '
      const fs = require("fs"), path = require("path");
      const [ext, schemePath] = process.argv.slice(1);
      const mod = require(path.join(ext, "out", "theme.js"));
      const scheme = JSON.parse(fs.readFileSync(schemePath, "utf8"));
      const colours = Object.fromEntries(Object.entries(scheme.colours).map(([n, c]) => [n, "#" + c]));
      const out = JSON.stringify((mod.default || mod)(colours));
      const file = path.join(ext, "themes", "caelestia.json");
      // Only write on change: the theme file is watched while VSCodium runs.
      if (!fs.existsSync(file) || fs.readFileSync(file, "utf8") !== out) fs.writeFileSync(file, out);
    ' "$ext" "$scheme" || true
  '';

  # VSCodium with the theme synced right before every launch, and the
  # instance picked by what's being opened (pickInstance, above). Its
  # .desktop entry runs plain `codium`, so launcher starts are covered too.
  vscodiumCaelestia = pkgs.symlinkJoin {
    name = "vscodium-caelestia";
    paths = [ pkgs.vscodium ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''wrapProgram $out/bin/codium --run ${vscodeThemeSync} --run ". ${pickInstance}"'';
  };
in
{
  home.packages = [
    vscodiumCaelestia
    # The Biome extension runs a project's own Biome (node_modules) inside
    # that project, and for any other file the `biome` on PATH. Without
    # one it asks for a global install on every start.
    pkgs.biome
  ];

  # Text, source and config files open here; undeclared, they opened in
  # the browser. text/plain alone is enough for Thunar and other GTK apps:
  # they fall back from a type to the one it's a kind of, and all of these
  # are kinds of text. `xdg-open` (links in the terminal, "open file" in
  # Electron apps) doesn't, so each type is named. The last five would
  # otherwise go to whichever app claims them: JSON and XML to a browser,
  # .csv to Krita, .ts and .tsx (which the type database takes for Qt
  # translations and Tiled maps) to a browser too.
  xdg.mimeApps.defaultApplications = lib.genAttrs [
    "text/plain"
    "text/markdown"
    "text/x-nix"
    "text/x-python"
    "text/x-csrc"
    "text/x-chdr"
    "text/x-c++src"
    "text/x-c++hdr"
    "text/rust"
    "text/x-go"
    "text/x-lua"
    "text/x-java"
    "text/x-kotlin"
    "text/x-qml"
    "text/css"
    "text/javascript"
    "text/x-shellscript"
    "application/x-fishscript"
    "text/x-makefile"
    "text/x-patch"
    "text/x-log"
    "application/toml"
    "application/yaml"
    "application/sql"
    "application/json"
    "application/xml"
    "text/csv"
    "text/vnd.trolltech.linguist"
    "application/x-tiled-tsx"
  ] (_: [ "codium.desktop" ]);

  # The dots' settings already select the "Caelestia" colour theme, so
  # there's nothing to pick by hand once the extension is installed.
  xdg.configFile = {
    "VSCodium/User/settings.json".source = settingsFile "vscodium-settings.json" settings;
    "VSCodium/User/keybindings.json".source = "${dots}/vscode/keybindings.json";
    "codium-flags.conf".source = "${dots}/vscode/flags.conf";
  };

  # The environments' instances (above): the same settings, plus the
  # environment's Claude account.
  xdg.dataFile = lib.concatMapAttrs (name: _: {
    "environments/${name}/vscodium/User/settings.json".source =
      settingsFile "vscodium-settings-${name}.json" (environmentSettings name);
    "environments/${name}/vscodium/User/keybindings.json".source = "${dots}/vscode/keybindings.json";
  }) environments;

  # A launcher entry per environment, for its instance without a folder
  # to open: its last windows come back, like the main one's.
  xdg.desktopEntries = lib.concatMapAttrs (name: _: {
    "codium-${name}" = {
      name = "VSCodium (${name})";
      genericName = "Text Editor";
      comment = "VSCodium in the ${name} environment";
      exec = "codium --user-data-dir ${envs.vscodium name} %F";
      icon = "vscodium";
      categories = [ "Utility" "TextEditor" "Development" "IDE" ];
      settings.StartupWMClass = "vscodium";
    };
  }) environments;

  caelestia.postHooks = [ "${vscodeThemeSync}" ];

  # Installs the extension only if it isn't there yet.
  # `codium --install-extension` with a local .vsix always reinstalls,
  # wiping the extension's generated themes/caelestia.json on every rebuild.
  # A version bump therefore means deleting
  # ~/.vscode-oss/extensions/soramanew.caelestia-vscode-integration-* by
  # hand so it reinstalls.
  home.activation.caelestiaVscodeIntegration = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -d "$HOME/.vscode-oss/extensions/${vscodeIntegrationExtensionDir}" ]; then
      $DRY_RUN_CMD ${pkgs.vscodium}/bin/codium $VERBOSE_ARG --install-extension "${vscodeIntegrationVsix}" || true
    fi
  '';

  # The `extensions` list, each one only if no version of it is installed
  # (its folder is <id>-<version>, with the platform after it for some).
  home.activation.vscodiumExtensions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    installExtension() {
      for dir in "$HOME/.vscode-oss/extensions/$1"-*; do
        [ -d "$dir" ] && return 0
      done
      $DRY_RUN_CMD ${pkgs.vscodium}/bin/codium $VERBOSE_ARG --install-extension "$2" || true
    }
    uninstallExtension() {
      for dir in "$HOME/.vscode-oss/extensions/$1"-*; do
        [ -d "$dir" ] || continue
        $DRY_RUN_CMD ${pkgs.vscodium}/bin/codium $VERBOSE_ARG --uninstall-extension "$1" || true
        return 0
      done
    }
    ${extensionInstalls}
    ${extensionRemovals}
  '';
}
