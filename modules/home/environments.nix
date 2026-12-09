{ config, lib, pkgs, environments, ... }:

# Environments (variables.nix): work kept apart from everything else. Each
# has folders; inside them its own tokens, npm registries, Claude account,
# Azure sign-in and Kubernetes clusters are in use, and outside none of
# them are. What an environment keeps is in one folder,
# ~/.local/share/environments/<name>, and in its own section of the user's
# secrets file (home/secrets.nix). See docs/environments.md.
#
# It works through environment variables (environments-lib.nix has the
# list), set by whichever of these is the way in:
#  - fish, on every change of folder (below);
#  - `claude`, by the folder it's started in (below), for when it isn't
#    started from fish;
#  - VSCodium, which opens an environment's folders in an instance of
#    their own (home/apps/vscodium.nix).
let
  envs = import ./environments-lib.nix { inherit lib pkgs config environments; };
  names = builtins.attrNames environments;

  # Run by `claude` before it starts. One that already has its folder set
  # (fish got there first, or it's started by hand with CLAUDE_CONFIG_DIR)
  # is left alone.
  pickEnvironment = pkgs.writeText "claude-environment-by-folder.sh" ''
    if [ -z "''${CLAUDE_CONFIG_DIR:-}" ]; then
      case "$(pwd -P)/" in
        ${envs.byFolder (name: ". ${envs.enter name}")}
      esac
    fi
  '';

  fishString = value: "'${lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] value}'";

  # The parts of the fish code below that differ per environment: one
  # `case` branch each in a `switch` on the environment's name, and one
  # line each to tell which environment a folder is in. (Lines after the
  # first come out unindented in the generated file; fish doesn't mind.)
  fishFolderLines = lib.concatMapStrings (name: ''
    ${lib.concatMapStringsSep "; or " (folder: "string match -q -- ${fishString "${config.home.homeDirectory}/${folder}/*"} $here") environments.${name}.folders}; and echo ${fishString name}; and return
  '') names;
  fishVariableBranches = lib.concatMapStrings (name: ''
    case ${fishString name}
    ${lib.concatStrings (lib.mapAttrsToList (variable: value: ''
      echo ${fishString "${variable}=${value}"}
    '') (envs.variables name))}
    set envfile ${fishString (envs.secret name "env")}
  '') names;
  fishBinBranches = lib.concatMapStrings (name: ''
    case ${fishString name}
    echo ${fishString (envs.bin name)}
  '') names;
in
lib.mkIf (environments != { }) {
  # Claude Code (apps/ai.nix), picking its account by folder. This one
  # comes first on PATH: the user's packages are ahead of the system's.
  home.packages = [
    (pkgs.symlinkJoin {
      name = "claude-code-by-folder";
      paths = [ pkgs.claude-code ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''wrapProgram $out/bin/claude --run ". ${pickEnvironment}"'';
    })
  ];

  # The folders the variables point into. kubectl and az make their own
  # files but not always the folder above them.
  home.activation.environmentFolders = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    lib.concatMapStrings (name: ''
      $DRY_RUN_CMD mkdir -p ${lib.escapeShellArgs [ (envs.bin name) "${envs.dir name}/claude" "${envs.dir name}/azure" "${envs.dir name}/kube" ]}
      $DRY_RUN_CMD chmod 700 ${lib.escapeShellArg (envs.dir name)}
    '') names
  );

  # fish enters and leaves an environment as the folder changes: at
  # startup, and on every cd. Entering sets the environment's variables
  # and remembers what they were; leaving puts those back, so a personal
  # GH_TOKEN (the main `env` secret) is itself again outside.
  #
  # The name: conf.d runs in alphabetical order, and this has to come after
  # secrets.fish, which sets the main `env` secret's variables. Before it,
  # a shell started inside an environment would get the main ones on top.
  #
  # A terminal inside an environment's VSCodium instance starts with the
  # variables already set, by the instance; leaving the folder there puts
  # those back, so it stays in the environment. That's meant: everything
  # in that instance is the environment's.
  xdg.configFile."fish/conf.d/zz-environments.fish".text = ''
    # Prints the environment the current folder is in, if any.
    function __environment_for_folder
        set -l here (pwd -P)/
        ${fishFolderLines}
    end

    # Prints what entering an environment sets, as KEY=value lines: its
    # variables, then its `env` secret's (read like conf.d/secrets.fish
    # reads the main one).
    function __environment_variables -a name
        set -l envfile
        switch $name
            ${fishVariableBranches}
        end
        test -r "$envfile"; or return
        for line in (string match -rv '^\s*(#|$)' < $envfile)
            set -l kv (string match -r '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$' -- $line)
            test (count $kv) -eq 3; or continue
            echo $kv[2]=(string replace -r '^(["\'])(.*)\1$' '$2' -- $kv[3])
        end
    end

    # Prints the folder of an environment's own scripts.
    function __environment_bin -a name
        switch $name
            ${fishBinBranches}
        end
    end

    function __environment_switch --on-variable PWD
        set -l name (__environment_for_folder)
        test "$name" = "$__environment"; and return

        # Leaving: every variable back to what it was.
        for variable in $__environment_set
            set -l saved __environment_saved_$variable
            if set -q $saved
                set -gx $variable $$saved
                set -e $saved
            else
                set -eg $variable
            end
        end
        set -e __environment_set
        if set -q __environment_path
            if set -l index (contains -i -- $__environment_path $PATH)
                set -e PATH[$index]
            end
            set -e __environment_path
        end
        set -g __environment $name
        test -n "$name"; or return

        # Entering.
        for line in (__environment_variables $name)
            set -l pair (string split -m 1 = -- $line)
            set -l variable $pair[1]
            set -q $variable; and set -g __environment_saved_$variable $$variable
            set -gx $variable $pair[2]
            set -ga __environment_set $variable
        end
        set -g __environment_path (__environment_bin $name)
        if not contains -- $__environment_path $PATH
            set -gx PATH $__environment_path $PATH
        else
            set -e __environment_path
        end
    end
    __environment_switch
  '';
}
