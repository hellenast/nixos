{ config, pkgs, configRoot, hostname, username, userDescription, timeZone, defaultLocale, sshAuthorizedKeys, ... }:

# Who uses the machine (user.json: name, time zone, language, the SSH keys
# let in), changed without editing a file by hand:
#
#   succubi-settings                 a menu
#   succubi-settings show            what's saved, and what isn't deployed yet
#   succubi-settings timezone Europe/Lisbon
#
# The shell's settings window (System > This computer, home/caelestia.nix)
# changes the same things through this command, so the rules are in one
# place. It saves into this machine's own hosts/<name>/user.json, which
# replaces the shared user.json's values on this machine only (flake.nix);
# `--all` saves into the shared one instead. Nothing changes on the machine
# until the next `deploy`. See docs/machines.md.
let
  # Sets $repo, this repo's folder, and $where, as messages name it.
  repoDir = import ./repo-dir.nix;

  keys = [ "username" "userDescription" "timeZone" "defaultLocale" "sshAuthorizedKeys" ];

  # What this system was built with, for the command to compare what's
  # saved against. `overridden`: the settings this machine's variables.nix
  # sets itself (the desktop's empty sshAuthorizedKeys), which no user.json
  # can change.
  # (A system with no folder in hosts/, the install stick's live session,
  # has none of its own: installer/live.nix.)
  hostFile = configRoot + "/hosts/${hostname}/variables.nix";
  hostVariables = if builtins.pathExists hostFile then import hostFile else { };
  applied = pkgs.writeText "succubios-user.json" (builtins.toJSON {
    inherit username userDescription timeZone defaultLocale sshAuthorizedKeys;
    overridden = builtins.filter (key: hostVariables ? ${key}) keys;
  });

  succubiSettings = pkgs.writeShellApplication {
    name = "succubi-settings";
    runtimeInputs = [ pkgs.jq pkgs.git pkgs.openssh pkgs.gawk pkgs.gnugrep pkgs.gnused pkgs.findutils pkgs.coreutils config.system.build.deployTools.deploy ];
    text = ''
      ${repoDir.find}
      ${repoDir.name}
      host=$(cat /proc/sys/kernel/hostname)
      shared="$repo/user.json"
      own="$repo/hosts/$host/user.json"
      applied="/run/current-system/etc/succubios/user.json"
      # Every time zone's name, and glibc's definition of every language
      # it can be built for (one file each: pt_BR, en_US, ...).
      zones_file="${pkgs.tzdata}/share/zoneinfo/tzdata.zi"
      locales_dir="${pkgs.glibc}/share/i18n/locales"

      die() {
        echo "succubi-settings: $*" >&2
        exit 1
      }

      usage() {
        cat <<'EOF'
      Usage: succubi-settings [--all] [COMMAND]

      Who uses this machine. Without a command: a menu.

        show [--json]         what's saved, and what isn't deployed yet
        name NAME             the name shown for the user
        timezone ZONE         as in America/Sao_Paulo
        locale LOCALE         language and formats, as in en_US.UTF-8
        ssh-key add 'KEY'     let a public key log in over SSH
        ssh-key remove N      take out the Nth key `show` lists
        timezones, locales    every value those two take

      Saved for this machine only (the repo's hosts/<name>/user.json); with
      --all, for every machine that has no value of its own (its
      user.json). Nothing changes until the next `deploy`.
      EOF
      }

      zones() { awk '$1 == "Z" { print $2 } $1 == "L" { print $3 }' "$zones_file" | sort -u; }
      # Language_COUNTRY only: the few with a variant after an @ are named
      # differently once built.
      locales() { find "$locales_dir" -maxdepth 1 -type f -printf '%f\n' | grep -xE '[a-z]{2,3}_[A-Z]{2}' | sed 's/$/.UTF-8/' | sort; }

      # What's saved for this machine: the shared file, with the machine's
      # own over it.
      saved() {
        if [ -f "$own" ]; then
          jq -s '.[0] + .[1]' "$shared" "$own"
        else
          jq . "$shared"
        fi
      }

      # The file a change goes to, and the values it starts from.
      target() { if ((all)); then echo "$shared"; else echo "$own"; fi; }
      current() { if ((all)); then jq . "$shared"; else saved; fi; }

      # What the system was built with; null before the first deploy that
      # has this command.
      applied() { if [ -f "$applied" ]; then jq . "$applied"; else echo null; fi; }

      # The settings this machine's variables.nix sets itself are out of
      # any user.json's reach.
      writable() {
        if ((!all)) && applied | jq -e --arg key "$1" '(.overridden // []) | index($key)' >/dev/null; then
          die "on this machine, $where/hosts/$host/variables.nix sets $1 itself; change it there (or, for the other machines, with --all)."
        fi
      }

      # put KEY JSON-VALUE: the setting, saved. Git is told a new file
      # exists (-N, nothing more), since `deploy` builds what git knows.
      put() {
        local key=$1 value=$2 file tmp
        file=$(target)
        if [ ! -d "''${file%/*}" ]; then die "this machine ($host) has no folder in $where/hosts."; fi
        tmp=$(mktemp "$file.XXXXXX")
        if [ -f "$file" ]; then
          jq --arg key "$key" --argjson value "$value" '.[$key] = $value' "$file" >"$tmp"
        else
          jq -n --arg key "$key" --argjson value "$value" '{ ($key): $value }' >"$tmp"
        fi
        chmod 644 "$tmp"
        mv "$tmp" "$file"
        if [ -e "$repo/.git" ]; then git -C "$repo" add -N -- "$file" 2>/dev/null || true; fi
        if ((all)); then
          echo "Saved for every machine that has no value of its own ($where/user.json). Run \`deploy\` to apply it."
        else
          echo "Saved for this machine ($where/hosts/$host/user.json). Run \`deploy\` to apply it."
        fi
      }

      # put_string KEY VALUE WHAT: saved, unless it's already that.
      put_string() {
        if [ "$(current | jq -r --arg key "$1" '.[$key] // ""')" = "$2" ]; then
          echo "$3 is already $2."
          return 0
        fi
        put "$1" "$(jq -n --arg value "$2" '$value')"
      }

      set_name() {
        local name=$1
        writable userDescription
        if [ -z "$name" ]; then die "the name can't be empty."; fi
        if [ "''${#name}" -gt 100 ]; then die "the name can't be longer than 100 characters."; fi
        case $name in
          *:* | *[[:cntrl:]]*) die "the name can't have a colon or a line break in it." ;;
        esac
        put_string userDescription "$name" "The name"
      }

      # suggest LIST WORD: up to 8 of LIST's lines with WORD in them.
      suggest() {
        local near
        near=$(grep -iF -- "$2" <<<"$1" | head -n 8 | paste -sd' ' - || true)
        if [ -n "$near" ]; then echo "Close to it: $near" >&2; fi
      }

      set_timezone() {
        local zone=$1 list
        writable timeZone
        list=$(zones)
        if ! grep -qxF -- "$zone" <<<"$list"; then
          suggest "$list" "$(tr ' ' _ <<<"''${zone##*/}")"
          die "'$zone' isn't a time zone (\`succubi-settings timezones\` lists them)."
        fi
        put_string timeZone "$zone" "The time zone"
      }

      set_locale() {
        local locale=$1 list
        writable defaultLocale
        # "pt_BR" for "pt_BR.UTF-8".
        case $locale in
          *.*) ;;
          *) locale=$locale.UTF-8 ;;
        esac
        list=$(locales)
        if ! grep -qxF -- "$locale" <<<"$list"; then
          suggest "$list" "''${locale%%.*}"
          die "'$1' isn't a language this system has (\`succubi-settings locales\` lists them)."
        fi
        put_string defaultLocale "$locale" "The language"
      }

      add_key() {
        local key=$1 keys
        writable sshAuthorizedKeys
        if ! [[ $key =~ ^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)\ [A-Za-z0-9+/=]+(\ [^[:cntrl:]]*)?$ ]] \
          || ! ssh-keygen -l -f - <<<"$key" >/dev/null 2>&1; then
          die "that isn't an SSH public key (one line, as in a .pub file: 'ssh-ed25519 AAAA... name')."
        fi
        keys=$(current | jq '.sshAuthorizedKeys // []')
        # The same key under another name is still the same key.
        if jq -e --arg key "$key" 'any(.[]; split(" ")[0:2] == ($key | split(" ")[0:2]))' <<<"$keys" >/dev/null; then
          echo "That key is already let in."
          return 0
        fi
        put sshAuthorizedKeys "$(jq --arg key "$key" '. + [$key]' <<<"$keys")"
      }

      remove_key() {
        local number=$1 keys count
        writable sshAuthorizedKeys
        keys=$(current | jq '.sshAuthorizedKeys // []')
        count=$(jq length <<<"$keys")
        if ! [[ $number =~ ^[1-9][0-9]*$ ]] || [ "$number" -gt "$count" ]; then
          die "there's no key $number: $count key(s) are let in (\`succubi-settings show\` numbers them)."
        fi
        put sshAuthorizedKeys "$(jq --argjson n "$number" 'del(.[$n - 1])' <<<"$keys")"
      }

      # Everything `show` says, as JSON: what the settings window reads.
      # `pending`: saved, and not what the system was built with.
      state() {
        jq -n --arg host "$host" --argjson saved "$(saved)" --argjson applied "$(applied)" '
          ($applied.overridden // []) as $overridden
          | {
              host: $host,
              saved: $saved,
              applied: (if $applied == null then null else $applied | del(.overridden) end),
              overridden: $overridden,
              pending: (if $applied == null then [] else
                [ "userDescription", "timeZone", "defaultLocale", "sshAuthorizedKeys"
                  | select(. as $key | ($overridden | index($key) | not) and $saved[$key] != $applied[$key]) ]
              end)
            }'
      }

      show() {
        state | jq -r '
          { userDescription: "Name", timeZone: "Time zone", defaultLocale: "Language", sshAuthorizedKeys: "SSH keys" } as $labels
          | . as $state
          # A setting this machine sets itself shows what it uses.
          | def value($key): if $state.overridden | index($key) then $state.applied[$key] else $state.saved[$key] end;
            def note($key): if $state.overridden | index($key) then "  (set in hosts/\($state.host)/variables.nix)" else "" end;
            # A key by its comment ("hyena@hyena"), or its start without one.
            def keyname: split(" ") | if length > 2 then .[2:] | join(" ") else "\(.[0]) \(.[1][0:16])..." end;
          "Name        \(value("userDescription"))\(note("userDescription"))",
          "Time zone   \(value("timeZone"))\(note("timeZone"))",
          "Language    \(value("defaultLocale"))\(note("defaultLocale"))",
          "SSH keys    \(value("sshAuthorizedKeys") | if length == 0 then "none (no SSH server)" else to_entries | map("\(.key + 1)) \(.value | keyname)") | join(", ") end)\(note("sshAuthorizedKeys"))",
          "Username    \($state.saved.username)",
          (if $state.pending | length > 0 then "", "Not deployed yet: \($state.pending | map($labels[.]) | join(", ")). Run `deploy` to apply." else empty end)'
      }

      # try COMMAND...: one of the changes above, without leaving the menu
      # when it refuses a value.
      try() { ("$@") || true; }

      menu() {
        local choice value
        while true; do
          echo
          show
          echo
          echo "1) Name   2) Time zone   3) Language   4) Add an SSH key   5) Remove an SSH key   d) Deploy   q) Quit"
          read -rp "> " choice || break
          case $choice in
            1) if read -rp "Name: " value; then try set_name "$value"; fi ;;
            2) if read -rp "Time zone (as in America/Sao_Paulo): " value; then try set_timezone "$value"; fi ;;
            3) if read -rp "Language (as in en_US.UTF-8): " value; then try set_locale "$value"; fi ;;
            4) if read -rp "Public key (the line in a .pub file): " value; then try add_key "$value"; fi ;;
            5) if read -rp "Remove which key (its number above): " value; then try remove_key "$value"; fi ;;
            d)
              deploy
              break
              ;;
            q | "") break ;;
            *) echo "Not one of the choices." ;;
          esac
        done
      }

      all=0
      if [ "''${1-}" = --all ]; then
        all=1
        shift
      fi
      if [ ! -f "$shared" ]; then die "$shared not found."; fi
      # Edited by hand, and a comma went missing.
      for file in "$shared" "$own"; do
        if [ -f "$file" ] && ! jq -e 'type == "object"' "$file" >/dev/null 2>&1; then
          die "$file isn't JSON as user.json has it ({ \"timeZone\": \"...\", ... }); fix it, or delete it if it's the machine's own."
        fi
      done

      case "''${1-}" in
        "") menu ;;
        -h | --help) usage ;;
        show)
          if [ "''${2-}" = --json ]; then state; else show; fi
          ;;
        timezones) zones ;;
        locales) locales ;;
        name | timezone | locale)
          if [ $# -ne 2 ]; then die "$1 takes one value (in quotes if it has spaces)."; fi
          case $1 in
            name) set_name "$2" ;;
            timezone) set_timezone "$2" ;;
            locale) set_locale "$2" ;;
          esac
          ;;
        ssh-key)
          case "''${2-} $#" in
            "add 3") add_key "$3" ;;
            "remove 3") remove_key "$3" ;;
            *) die "it's \`ssh-key add 'KEY'\` or \`ssh-key remove N\`." ;;
          esac
          ;;
        username)
          die "the username is chosen when installing: the home folder and everything in it carry it, so it isn't changed afterwards."
          ;;
        *)
          usage >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  environment.etc."succubios/user.json".source = applied;
  environment.systemPackages = [ succubiSettings ];

  # For its tests to get at (tests/scripts.nix).
  system.build.succubiSettings = succubiSettings;
}
