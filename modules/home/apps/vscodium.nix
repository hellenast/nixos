{ pkgs, lib, inputs, ... }:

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
    jnoortheen.nix-ide     # Nix syntax, formatting and errors for this repo
    anthropic.claude-code  # Claude Code's panel in the editor

    vue.volar                       # Vue
    biomejs.biome                   # Biome: JS/TS linter and formatter
    sonarsource.sonarlint-vscode    # Sonar's rules while editing (connected mode for SonarQube/SonarCloud)
    eamodio.gitlens                 # git blame/history inline
    ms-azuretools.vscode-containers # Dockerfiles, compose files, running containers
    ms-vscode.makefile-tools        # Makefile projects
    hediet.vscode-drawio            # draw.io diagrams inside the editor
    grapecity.gc-excelviewer        # CSV/Excel files as tables
  ];

  # What the activation step needs from each: its id (the name of its
  # folder, lowercase, before the version) and its .vsix, which is what
  # nixpkgs' package is unpacked from.
  extensionInstalls = lib.concatMapStringsSep "\n" (ext:
    "installExtension ${lib.escapeShellArg (lib.toLower ext.vscodeExtUniqueId)} ${ext.src}"
  ) extensions;

  dots = inputs.caelestia-dots-src;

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

  # VSCodium with the theme synced right before every launch. Its .desktop
  # entry runs plain `codium`, so launcher starts are covered too.
  vscodiumCaelestia = pkgs.symlinkJoin {
    name = "vscodium-caelestia";
    paths = [ pkgs.vscodium ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = "wrapProgram $out/bin/codium --run ${vscodeThemeSync}";
  };
in
{
  home.packages = [ vscodiumCaelestia ];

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
  xdg.configFile."VSCodium/User/settings.json".source = "${dots}/vscode/settings.json";
  xdg.configFile."VSCodium/User/keybindings.json".source = "${dots}/vscode/keybindings.json";
  xdg.configFile."codium-flags.conf".source = "${dots}/vscode/flags.conf";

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
    ${extensionInstalls}
  '';
}
