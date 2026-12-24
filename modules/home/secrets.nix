{ config, lib, pkgs, inputs, environments, ... }:

# The user's own secrets: tokens for registries, code hosting, CI and cloud
# CLIs, kept encrypted instead of in plain-text dotfiles (~/.npmrc,
# ~/.git-credentials, a token in an env file...). Separate from
# system/secrets.nix on purpose: those are the machines' secrets, encrypted
# for the age key every machine shares; these are encrypted for a key only
# this user holds, so nobody else with that shared key can read them.
#
# Neither the key nor the encrypted file is in this repo (it's public, and
# shared): both live in the home folder, under ~/.config/sops. The
# `secrets` command makes them and edits them; sops-nix decrypts the file at
# login and on every activation into $XDG_RUNTIME_DIR (a tmpfs: gone on
# logout and never on disk). Until `secrets init` has been run, none of
# this does anything. See docs/secrets.md.
let
  dir = "${config.xdg.configHome}/sops";
  keyFile = "${dir}/age/keys.txt";
  sopsFile = "${dir}/secrets.yaml";
  # Where npm reads its settings. The npmrc secret is linked there.
  npmrc = "${config.home.homeDirectory}/.npmrc";
  # Where fresh-install.sh leaves the tokens collected on the install
  # stick before the old system was erased (the stick's personal-secrets/
  # folder; docs/installing.md): an `env` and an `npmrc` file, in plain
  # text until `secrets init` takes them in.
  incoming = "${dir}/incoming";

  # sops-nix puts its link at a secret's path by deleting whatever is
  # there, a real file included. So a plain ~/.npmrc (one that `secrets
  # init` couldn't take in, or one written later by something that replaced
  # the link) is moved aside first, never lost. Runs before every
  # decryption.
  keepPlainNpmrc = pkgs.writeShellScript "secrets-keep-plain-npmrc" ''
    npmrc=${lib.escapeShellArg npmrc}
    if [ -e "$npmrc" ] && [ ! -L "$npmrc" ]; then
      ${pkgs.coreutils}/bin/mv --backup=numbered -T "$npmrc" "$npmrc.before-secrets"
      echo "$npmrc was a plain file: moved to $npmrc.before-secrets."
    fi
  '';

  # What a new secrets file starts with. Every key declared below has to
  # be in it, or sops-nix fails: they start as comments only.
  template = pkgs.writeText "secrets-template.yaml" ''
    # Exported in every fish shell, one KEY=value per line, e.g.
    # GH_TOKEN (gh, and git over HTTPS to GitHub: apps/dev.nix),
    # SONAR_TOKEN (sonar-scanner), NPM_TOKEN (for ''${NPM_TOKEN} in .npmrc).
    env: |
      # KEY=value
    # The whole of ~/.npmrc: private registries and their tokens.
    npmrc: |
      # //registry.example.com/:_authToken=...
    ${lib.concatMapStrings (name: ''
      # The ${name} environment (docs/environments.md): the same two, in
      # use only inside its folders, where they take the place of the two
      # above.
      ${name}:
          env: |
              # KEY=value
          npmrc: |
              # //registry.example.com/:_authToken=...
    '') environmentNames}
  '';

  # Each environment (variables.nix, home/environments.nix) has an `env`
  # and an `npmrc` of its own, under its name in the same file. They're
  # decrypted next to the main two, as <name>-env and <name>-npmrc, and
  # nothing reads them but the environment (environments-lib.nix).
  environmentNames = builtins.attrNames environments;
  environmentEntries = lib.concatMap (name: [
    { inherit name; entry = "env"; comment = "# KEY=value"; }
    { inherit name; entry = "npmrc"; comment = "# //registry.example.com/:_authToken=..."; }
  ]) environmentNames;

  # A secrets file made before an environment existed doesn't have its
  # entries, and sops-nix fails on a missing one, for every secret. So
  # they're added, as comments only like in the template, before every
  # decryption and before `secrets edit` opens the file.
  addEnvironmentEntries = pkgs.writeShellScript "secrets-add-environment-entries" ''
    export PATH=${lib.makeBinPath [ pkgs.sops pkgs.jq ]}:$PATH
    export SOPS_AGE_KEY_FILE=${lib.escapeShellArg keyFile}
    file=${lib.escapeShellArg sopsFile}
    cd ${lib.escapeShellArg dir}
    ${lib.concatMapStrings ({ name, entry, comment }: ''
      if ! sops decrypt --extract ${lib.escapeShellArg ''["${name}"]["${entry}"]''} "$file" >/dev/null 2>&1; then
        printf '%s\n' ${lib.escapeShellArg comment} | jq -Rs . \
          | sops set --value-stdin "$file" ${lib.escapeShellArg ''["${name}"]["${entry}"]''}
        echo "Secrets file: added the ${name} environment's ${entry} entry."
      fi
    '') environmentEntries}
  '';

  # secrets init    make the age key and the encrypted file, if missing; an
  #                 ~/.npmrc from before becomes the file's npmrc entry,
  #                 and so does what the install stick brought (incoming/)
  # secrets [edit]  open the decrypted file in $EDITOR; re-encrypted on save
  # secrets key     print the private key, to keep a copy outside this machine
  secrets = pkgs.writeShellApplication {
    name = "secrets";
    runtimeInputs = with pkgs; [ sops age coreutils diffutils jq systemd ];
    text = ''
      dir=${lib.escapeShellArg dir}
      key=${lib.escapeShellArg keyFile}
      file=${lib.escapeShellArg sopsFile}
      npmrc=${lib.escapeShellArg npmrc}
      incoming=${lib.escapeShellArg incoming}
      export SOPS_AGE_KEY_FILE="$key"
      export EDITOR="''${EDITOR:-nano}"
      # sops reads creation rules from a .sops.yaml in the working folder or
      # above it; starting here keeps a repo's (like ~/.succubi-os's) out of it.
      mkdir -p "$dir" && cd "$dir"

      # A real file at ~/.npmrc, not the link to the decrypted copy.
      plain_npmrc() { [ -e "$npmrc" ] && [ ! -L "$npmrc" ]; }

      reload() {
        # The link takes a plain ~/.npmrc's place; the service moves it
        # aside first (keepPlainNpmrc), and this says so.
        if plain_npmrc; then
          echo "$npmrc is a plain file. It's kept as $npmrc.before-secrets:" >&2
          echo "move its lines into 'secrets edit' (the npmrc entry), then delete it." >&2
        fi
        # Decrypts the file again now, instead of at the next login.
        systemctl --user restart sops-nix.service || true
      }

      # take_in NAME FILE — makes FILE the NAME entry of the new secrets
      # file, and lists FILE for removal only once the encrypted copy has
      # been read back and matches it byte for byte. Otherwise nothing is
      # changed, and it stops there.
      take_in() {
        if jq -Rs . <"$2" | sops set --value-stdin "$new" "[\"$1\"]" \
          && sops decrypt --extract "[\"$1\"]" "$new" | cmp -s - "$2"; then
          taken+=("$2")
        else
          rm -f "$new"
          echo "secrets: couldn't take $2 in as the $1 entry. Nothing was changed;" >&2
          echo "move it out of the way (its lines go in 'secrets edit' afterwards) and run this again." >&2
          exit 1
        fi
      }

      case "''${1:-edit}" in
        init)
          umask 077
          mkdir -p "$dir/age"
          if [ -f "$key" ]; then
            echo "Key: already there ($key)."
          else
            age-keygen -o "$key" 2>/dev/null
            echo "Key: made $key."
            echo "Keep a copy outside this machine (Bitwarden): secrets key"
          fi
          if [ -f "$file" ]; then
            echo "Secrets file: already there ($file)."
          else
            # Made under another name and renamed when complete, so a
            # failure here doesn't leave half a file that looks finished.
            new="$dir/secrets.new.yaml"
            sops --encrypt --age "$(age-keygen -y "$key")" \
              --input-type yaml --output-type yaml \
              ${template} >"$new"
            # An ~/.npmrc from before becomes the npmrc entry, so npm keeps
            # working as it did; the plain file goes once the encrypted copy
            # has been read back and matches it byte for byte.
            taken=()
            from_home=""
            if plain_npmrc; then
              take_in npmrc "$npmrc"
              from_home=1
            fi
            # What the install stick brought: the same, for both entries.
            # An ~/.npmrc just taken wins over the stick's.
            for name in env npmrc; do
              [ -s "$incoming/$name" ] || continue
              if [ "$name" = npmrc ] && [ -n "$from_home" ]; then continue; fi
              take_in "$name" "$incoming/$name"
            done
            mv "$new" "$file"
            echo "Secrets file: made $file. Fill it in: secrets edit"
            for plain in "''${taken[@]}"; do
              rm "$plain"
              echo "$plain: now in the file, encrypted; the plain copy is gone."
            done
          fi
          # Nothing left in it: gone. Something left (the file was there
          # already, or ~/.npmrc won): said, since it's plain text.
          for name in env npmrc; do
            if [ -e "$incoming/$name" ] && [ ! -s "$incoming/$name" ]; then rm "$incoming/$name"; fi
          done
          if [ -d "$incoming" ] && ! rmdir "$incoming" 2>/dev/null; then
            echo "Still in plain text in $incoming, not taken in:" >&2
            for left in "$incoming"/*; do echo "  ''${left##*/}" >&2; done
            echo "Copy their lines into 'secrets edit', then delete them." >&2
          fi
          reload
          ;;
        edit)
          [ -f "$file" ] || { echo "secrets: run 'secrets init' first." >&2; exit 1; }
          ${addEnvironmentEntries}
          sops "$file"
          reload
          echo "Updated. New shells get the new values."
          ;;
        key)
          cat "$key"
          ;;
        -h|--help)
          echo "Usage: secrets [init|edit|key]"
          ;;
        *)
          echo "secrets: unknown command '$1' (init, edit or key)" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  imports = [ inputs.sops-nix.homeManagerModules.sops ];

  home.packages = [ secrets pkgs.sops pkgs.age ];

  sops = {
    age.keyFile = keyFile;
    # A file in the home folder, not the Nix store: it's read when it's
    # decrypted, not when the configuration is built.
    defaultSopsFile = sopsFile;
    validateSopsFiles = false;

    secrets = {
      env = { };
      # npm reads it where it always does; it's a link to the decrypted copy.
      npmrc.path = npmrc;
    } // lib.listToAttrs (map ({ name, entry, ... }: {
      # The environments' entries: <name>-env is the file's <name>.env.
      name = "${name}-${entry}";
      value.key = "${name}/${entry}";
    }) environmentEntries);
  };

  # Until `secrets init` has made the key and the file, decrypting is
  # skipped instead of failing (a machine that doesn't use this stays
  # quiet).
  systemd.user.services.sops-nix = {
    Unit.ConditionPathExists = [ keyFile sopsFile ];
    Service.ExecStartPre = [ "${keepPlainNpmrc}" "${addEnvironmentEntries}" ];
  };

  # The env secret, in every fish shell: KEY=value lines, blank lines and
  # #-comments skipped. Also read the way .env files often have them:
  # after "export ", with spaces around the "=", the value in quotes
  # (taken off: left on, they'd be part of the token and it would just
  # stop working). A line that's none of these is skipped. conf.d runs
  # before the dots' config.fish (home/terminal.nix).
  xdg.configFile."fish/conf.d/secrets.fish".text = ''
    set -l envfile ${config.sops.secrets.env.path}
    if test -r $envfile
        for line in (string match -rv '^\s*(#|$)' < $envfile)
            set -l kv (string match -r '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$' -- $line)
            test (count $kv) -eq 3; or continue
            set -gx $kv[2] (string replace -r '^(["\'])(.*)\1$' '$2' -- $kv[3])
        end
    end
    # Tokens the install stick brought sit in plain text until they're
    # taken in: said in every terminal until then.
    if status is-interactive
        set -l waiting ${incoming}/*
        if test (count $waiting) -gt 0
            echo "Tokens from the install stick are waiting, in plain text: run 'secrets init' to encrypt them."
        end
    end
  '';
}
