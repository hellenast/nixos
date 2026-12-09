{ lib, pkgs, config, environments }:

# What the modules that take part in the environments (variables.nix,
# docs/environments.md) need to know about them: home/environments.nix,
# home/secrets.nix and home/apps/vscodium.nix. Not a module itself; each
# imports it.
rec {
  # Everything an environment keeps on disk is under here.
  dir = name: "${config.xdg.dataHome}/environments/${name}";
  # Its own scripts, on PATH while the environment is entered.
  bin = name: "${dir name}/bin";
  # Its VSCodium instance's data (home/apps/vscodium.nix).
  vscodium = name: "${dir name}/vscodium";

  # Its entries of the user's secrets file, decrypted (home/secrets.nix).
  # sops-nix's default place for a secret, written out so that this works
  # with that module left out: the files just aren't there then.
  secret = name: entry: "${config.xdg.configHome}/sops-nix/secrets/${name}-${entry}";

  # What entering an environment sets, besides the KEY=value lines of its
  # `env` secret. Each is the tool's own variable for where its sign-in
  # and settings are kept, which is what keeps them apart: the same
  # command outside the environment looks in the usual place and finds
  # nothing of the environment's.
  variables = name: {
    # Claude Code: login, settings, skills, memory, history.
    CLAUDE_CONFIG_DIR = "${dir name}/claude";
    # `az login`'s session and its defaults.
    AZURE_CONFIG_DIR = "${dir name}/azure";
    # kubectl, helm, Tilt, kubelogin: clusters and their credentials.
    KUBECONFIG = "${dir name}/kube/config";
    # npm, pnpm and Bun: private registries and their tokens, instead of
    # ~/.npmrc.
    NPM_CONFIG_USERCONFIG = secret name "npmrc";
  };

  # An environment's folders as the patterns of a shell `case`, matched
  # against a folder's path with a "/" after it.
  patterns = name: lib.concatMapStringsSep "|"
    (folder: "${lib.escapeShellArg "${config.home.homeDirectory}/${folder}"}/*")
    environments.${name}.folders;

  # The branches of a shell `case` over a path: for a path inside one of
  # an environment's folders, `body name` runs.
  byFolder = body: lib.concatStrings (lib.mapAttrsToList (name: _: ''
    ${patterns name})
      ${body name}
      ;;
  '') environments);

  # Sourced by a bash script to enter an environment: `claude` and
  # `codium`, which pick it by folder (fish does the same by itself, in
  # home/environments.nix). The `env` secret is read the way
  # conf.d/secrets.fish reads the main one: KEY=value lines, "export " in
  # front and quotes around the value allowed, anything else skipped.
  enter = name: pkgs.writeText "environment-${name}.sh" ''
    ${lib.concatStrings (lib.mapAttrsToList (variable: value: ''
      export ${variable}=${lib.escapeShellArg value}
    '') (variables name))}
    if [ -r ${lib.escapeShellArg (secret name "env")} ]; then
      while IFS= read -r __line || [ -n "$__line" ]; do
        if [[ $__line =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
          __value=''${BASH_REMATCH[3]}
          __value=''${__value%"''${__value##*[![:space:]]}"}
          if [ ''${#__value} -ge 2 ]; then
            case $__value in
              \"*\"|\'*\') __value=''${__value:1:''${#__value}-2} ;;
            esac
          fi
          export "''${BASH_REMATCH[2]}=$__value"
        fi
      done < ${lib.escapeShellArg (secret name "env")}
      unset __line __value
    fi
    case ":$PATH:" in
      *:${lib.escapeShellArg (bin name)}:*) ;;
      *) export PATH=${lib.escapeShellArg (bin name)}:"$PATH" ;;
    esac
  '';
}
