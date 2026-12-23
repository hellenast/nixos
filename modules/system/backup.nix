{ config, pkgs, lib, username, hostname, defaultWallpaper, ... }:

# Daily backups to Proton Drive (docs/backups.md).
#
# restic takes an encrypted, deduplicated snapshot of the folders in `paths`
# into a repository on this disk, and Proton's own command-line client
# uploads that repository's new files to the Drive. Two steps instead of one
# because nothing lets restic write to Proton Drive directly in a way that
# works: rclone's Proton backend is reverse-engineered and its logins and
# uploads kept breaking through 2026. A restic repository is a folder of
# files that never change once written, which is exactly what the official
# client is good at: upload what is missing, skip the rest.
let
  home = "/home/${username}";

  # --- What is backed up ---
  # Folders that don't exist on a machine are skipped.
  paths = [
    home
    "/var/lib/sops-nix"            # the age key (docs/secrets.md)
    "/var/lib/beeper-bridges"      # the bridges' sessions (apps/beeper-bridges.nix)
    "/var/lib/beeper-transcriber"  # the transcriber's login
    "/var/lib/ai-memory"           # Claude's shared memory (apps/ai-memory.nix)
  ];

  # --- What is left out ---
  # Whatever can be downloaded or rebuilt again. restic's pattern syntax: a
  # name without a slash matches a folder of that name anywhere; a line
  # starting with ! takes back an earlier exclusion.
  excludes = ''
    # Caches, and the backup's own repository
    ${home}/.cache
    ${home}/.local/state/backup
    ${home}/.local/share/Trash
    ${home}/.var/app/*/cache
    ${home}/.bun
    # Language toolchains from apps/dev.nix's version managers, and npm's
    # and cargo's download caches: all downloaded again on first use. (The
    # versions in use are in each project's own files and mise's config.)
    ${home}/.local/share/mise
    ${home}/.rustup
    ${home}/.cargo/registry
    ${home}/.cargo/git
    ${home}/.npm
    ${home}/.vscode-oss/extensions
    ${home}/.local/share/icons
    ${home}/.local/share/flatpak
    ${home}/.local/share/waydroid
    ${home}/.config/BeeperTexts/media
    Cache
    cache
    cache2
    Code Cache
    GPUCache
    GPUPersistentCache
    DawnGraphiteCache
    DawnWebGPUCache
    CacheStorage
    CachedData
    startupCache
    shadercache

    # Project folders: what `bun install`, a build or a local database makes
    node_modules
    .next
    .next-*
    .direnv
    .pgdata

    # Downloads and disk images
    ${home}/Downloads
    ${home}/isos

    # Games and what runs them. Saves and settings stay in: Steam's
    # userdata, and each Wine/Proton prefix minus its copy of Windows.
    ${home}/.local/share/Steam/*
    !${home}/.local/share/Steam/userdata
    !${home}/.local/share/Steam/steamapps
    ${home}/.local/share/Steam/steamapps/*
    !${home}/.local/share/Steam/steamapps/compatdata
    drive_c/windows
    drive_c/Program Files
    drive_c/Program Files (x86)
    ${home}/Games/Heroic/*
    !${home}/Games/Heroic/Prefixes
    ${home}/.config/heroic/tools
    ${home}/.config/heroic/images-cache
    ${home}/.local/share/umu
    ${home}/.local/share/bottles/umu
    ${home}/.local/share/bottles/runners
    ${home}/.local/share/bottles/temp
    ${home}/.local/share/bottles/dxvk
    ${home}/.local/share/bottles/vkd3d
    ${home}/.local/share/bottles/nvapi
    ${home}/.local/share/bottles/runtimes
    ${home}/.local/share/bedrock-on-linux/proton
    ${home}/.local/share/bedrock-on-linux/umu
    ${home}/.local/share/bedrock-on-linux/games
    ${home}/.local/share/bedrock-on-linux/xodus-webview
    ${home}/.local/share/mcpelauncher/versions
    ${home}/.local/share/PrismLauncher/assets
    ${home}/.local/share/PrismLauncher/libraries
    ${home}/.var/app/org.vinegarhq.Sober/data/sober/assets
    ${home}/.var/app/org.vinegarhq.Sober/data/sober/packages
    ${home}/.var/app/org.vinegarhq.Sober/data/sober/appData/rbx-storage.db
    ${home}/.var/app/org.vinegarhq.Sober/data/sober/appData/OTAPatchBackups
    ${home}/Niflheim
    ${home}/Niflheim-Android
    ${home}/projects/private-ragnarok/jogo
    ${home}/projects/private-ragnarok/jogo.*
  '';

  # --- How long snapshots are kept ---
  # One a day for a week, one a week for a month, one a month for half a
  # year. Older ones are removed once a week, here and on the Drive.
  keep = "--keep-daily 7 --keep-weekly 4 --keep-monthly 6";

  # --- How much of the repository the monthly check reads back ---
  # A different part each month, picked at random. See `check` below.
  checkSubset = "10%";

  # --- Where it goes on the Drive ---
  # /my-files/<remoteFolder>/restic-<hostname>, one folder per machine.
  remoteFolder = "Backups";
  repoName = "restic-${hostname}";

  excludeFile = pkgs.writeText "backup-excludes" excludes;

  # Proton's client keeps its session in the desktop's keyring (libsecret),
  # which this desktop doesn't run, or in `pass`. So it gets a `pass` store
  # of its own under ~/.local/share/proton-drive, encrypted with a GPG key
  # made for it, without a passphrase so the nightly run can read it. Same
  # protection as the SSH key next to it: the disk's encryption. Nothing
  # else uses this store or this key. Made on first use.
  credentialStore = ''
    export PROTON_DRIVE_CREDENTIALS_STORE=pass
    export GNUPGHOME="$HOME/.local/share/proton-drive/gnupg"
    export PASSWORD_STORE_DIR="$HOME/.local/share/proton-drive/password-store"
    if [ ! -f "$PASSWORD_STORE_DIR/.gpg-id" ]; then
      mkdir -p "$GNUPGHOME"
      chmod 700 "$HOME/.local/share/proton-drive" "$GNUPGHOME"
      gpg --batch --quiet --pinentry-mode loopback --passphrase "" \
        --quick-gen-key "Proton Drive credential store" default default never
      pass init "$(gpg --batch --list-secret-keys --with-colons | awk -F: '/^fpr/ { print $10; exit }')" > /dev/null
    fi
  '';

  # `proton-drive`: Proton's client, pointed at that store. Sign in once
  # with `proton-drive auth login` (it opens the browser).
  protonDrive = pkgs.writeShellApplication {
    name = "proton-drive";
    runtimeInputs = [ pkgs.pass pkgs.gnupg pkgs.gawk ];
    text = ''
      ${credentialStore}
      exec ${pkgs.proton-drive-cli}/bin/proton-drive "$@"
    '';
  };

  # `backup`: the nightly job (`backup run`, started by the service below)
  # and the commands for looking at and restoring from the backups.
  backup = pkgs.writeShellApplication {
    name = "backup";
    runtimeInputs = [ pkgs.restic pkgs.pass pkgs.gnupg pkgs.gawk pkgs.jq pkgs.libnotify protonDrive ];
    text = ''
      ${credentialStore}

      state="$HOME/.local/state/backup"
      repo="$state/${repoName}"
      remoteParent="/my-files/${remoteFolder}"
      remote="$remoteParent/${repoName}"
      # The repository files already on the Drive, as of the last upload.
      uploaded="$state/uploaded-${repoName}.list"

      export RESTIC_REPOSITORY="$repo"
      export RESTIC_PASSWORD_COMMAND="pass show backup/restic-password"

      usage() {
        cat <<'EOF'
      Usage: backup <command>

        now               run a backup now (asks for sudo) and follow its log
        snapshots         list the snapshots
        restore <path>... get a file or folder back, as a copy next to the original
                          (photo.jpg comes back as photo.restored.jpg, Documents as Documents.restored)
            --from ID       from that snapshot instead of the latest one
            --to FOLDER     into that folder instead of next to the original
            --in-place      back where it was: files that changed since are replaced,
                            files added since are left alone
        password          print the repository's password: keep a copy outside this machine
        restic <args>     any restic command on the repository, e.g.
                            backup restic ls latest /home/${username}/Documents
                            backup restic find 'report*'
        check             verify the repository now: that nothing is missing, and that the
                          part of it read back (${checkSubset}, picked at random) is undamaged
        run               what the nightly service runs: snapshot, weekly clean-up, upload,
                          monthly check
        upload            only upload the repository to Proton Drive

      docs/backups.md has the rest, restoring on a new machine included.
      EOF
      }

      # Starts the service and shows its log until it's done.
      now() {
        sudo systemctl start --no-block backup.service
        journalctl -u backup.service -f -n 0 &
        follower=$!
        sleep 2
        while [ "$(systemctl show -p ActiveState --value backup.service)" = activating ]; do
          sleep 2
        done
        sleep 1
        kill "$follower" 2> /dev/null || true
        echo "Result: $(systemctl show -p Result --value backup.service)"
      }

      # The repository's password is made on the first run and kept in the
      # same store as Proton's session.
      prepare() {
        mkdir -p "$state"
        chmod 700 "$state"
        if ! pass show backup/restic-password > /dev/null 2>&1; then
          head -c 32 /dev/urandom | base64 | pass insert -e backup/restic-password > /dev/null
          echo "Made the repository's password. Keep a copy outside this machine: backup password"
        fi
        if [ ! -f "$repo/config" ]; then
          restic init
        fi
      }

      snapshot() {
        local existing=() path rc=0
        for path in ${lib.escapeShellArgs paths}; do
          if [ -e "$path" ]; then existing+=("$path"); fi
        done
        restic backup --exclude-file ${excludeFile} --exclude-caches --one-file-system \
          --host ${lib.escapeShellArg hostname} "''${existing[@]}" || rc=$?
        # 3: the snapshot was made, but some files couldn't be read. That is
        # every root-owned folder when this runs outside the service.
        if [ "$rc" -eq 3 ]; then
          echo "Some files could not be read; the snapshot has the rest." >&2
          incomplete=1
        elif [ "$rc" -ne 0 ]; then
          return "$rc"
        fi
      }

      # Once a week: drop the snapshots past `keep` and the data only they used.
      cleanUp() {
        local stamp="$state/last-clean-up-${repoName}"
        if [ -z "$(find "$stamp" -mtime -7 2> /dev/null)" ]; then
          restic forget ${keep} --prune
          touch "$stamp"
        fi
      }

      # A backup only counts if it can be read back, and nothing else ever
      # reads the repository: each night only adds to it. So restic checks
      # it: that every file of every snapshot is still accounted for (the
      # index, and the pack files it points into), and, for part of the
      # data, that what's stored still matches its checksum, which is how
      # a bad block on the disk or a file cut short shows up. Without it,
      # damage is found on the day a restore needs that file.
      check() {
        if ! restic check --read-data-subset=${checkSubset}; then
          echo "The repository has errors (above). docs/backups.md, \"When the check fails\", says what to do." >&2
          return 4
        fi
      }

      # Once a month, from the nightly run. A failed check is tried again
      # the next night, so it keeps saying so until it's dealt with.
      monthlyCheck() {
        local stamp="$state/last-check-${repoName}"
        if [ -z "$(find "$stamp" -mtime -30 2> /dev/null)" ]; then
          check
          touch "$stamp"
        fi
      }

      # Gets files or folders back from a snapshot. restic restores a path
      # under its full original path inside the target folder; here the
      # snapshot is opened at the path's parent instead, so what comes out
      # is the file or folder itself.
      restore() {
        local from=latest mode=copy to="" paths=() path dir base parent tmp dest stem ext n id when found
        while [ $# -gt 0 ]; do
          case "$1" in
            --from) from="''${2:?--from needs a snapshot ID (backup snapshots lists them)}"; shift 2 ;;
            --to) to="''${2:?--to needs a folder}"; mode=to; shift 2 ;;
            --in-place) mode=in-place; shift ;;
            -*) echo "backup restore: unknown option $1" >&2; return 2 ;;
            *) paths+=("$1"); shift ;;
          esac
        done
        if [ "''${#paths[@]}" -eq 0 ]; then
          usage
          return 2
        fi

        id="" when=""
        read -r id when < <(restic snapshots "$from" --json | jq -r '.[-1] | "\(.short_id) \(.time[0:16] | sub("T"; " "))"') || true
        if [ -z "$id" ]; then
          echo "No snapshot '$from'. backup snapshots lists them." >&2
          return 1
        fi

        for path in "''${paths[@]}"; do
          # Absolute, without following links: the path as it was backed up.
          path=$(realpath -ms "$path")
          dir=$(dirname "$path")
          base=$(basename "$path")

          found=$(restic ls "$id" "$path" --json 2> /dev/null | grep -c '_type":"node"' || true)
          if [ "''${found:-0}" -eq 0 ]; then
            echo "$path is not in snapshot $id ($when)." >&2
            echo "Another snapshot may have it: backup restic find '$base'" >&2
            return 1
          fi

          case "$mode" in
            to) parent=$to ;;
            *) parent=$dir ;;
          esac
          if ! mkdir -p "$parent" 2> /dev/null || [ ! -w "$parent" ]; then
            echo "Can't write to $parent. For files your user doesn't own, restore into a folder of yours with --to and copy them from there with sudo." >&2
            return 1
          fi

          if [ "$mode" = copy ]; then
            # Restored into a folder beside it first, then renamed: on the
            # same disk, so the rename is instant whatever the size.
            tmp=$(mktemp -d "$dir/.backup-restore.XXXXXX")
            if ! restic restore "$id:$dir" --target "$tmp" --include "/$base"; then
              rm -rf "$tmp"
              return 1
            fi
            # photo.jpg -> photo.restored.jpg, so it still opens; a folder,
            # or a name without an extension, just gets .restored.
            stem=$path ext=""
            if [ ! -d "$tmp/$base" ] && [[ "$base" == ?*.* ]]; then
              stem="''${path%.*}" ext=".''${path##*.}"
            fi
            dest="$stem.restored$ext" n=2
            while [ -e "$dest" ] || [ -L "$dest" ]; do
              dest="$stem.restored-$n$ext"
              n=$((n + 1))
            done
            mv "$tmp/$base" "$dest"
            rmdir "$tmp"
          else
            restic restore "$id:$dir" --target "$parent" --include "/$base"
            dest="$parent/$base"
          fi
          echo "Restored $path from snapshot $id ($when) to $dest"
        done
      }

      remoteHas() {
        proton-drive filesystem list "$1" > /dev/null 2>&1
      }

      upload() {
        local part out current gone=() rel tries=0
        # The timer catches up a missed night the moment the machine boots
        # or wakes from suspend, when Wi-Fi is often still connecting
        # (network-online.target was reached at boot and says nothing after
        # a resume). So Proton gets five minutes to answer before the run
        # gives up, and then says what the client said.
        until out=$(proton-drive filesystem list /my-files 2>&1 > /dev/null); do
          tries=$((tries + 1))
          if [ "$tries" -ge 20 ]; then
            echo "$out" >&2
            echo "Proton Drive not reachable, or not signed in (proton-drive auth login)." >&2
            return 1
          fi
          if [ "$tries" -eq 1 ]; then echo "Proton Drive not answering yet; trying again for up to 5 minutes."; fi
          sleep 15
        done
        remoteHas "$remoteParent" || proton-drive filesystem create-folder /my-files ${lib.escapeShellArg remoteFolder} > /dev/null
        remoteHas "$remote" || proton-drive filesystem create-folder "$remoteParent" ${lib.escapeShellArg repoName} > /dev/null

        # Files already there are skipped. In this order a snapshot only
        # shows up on the Drive once the data it points to is there, so an
        # upload cut short leaves the previous backup whole.
        for part in keys config data index snapshots; do
          if ! out=$(proton-drive filesystem upload -d merge -f skip -t "$repo/$part" "$remote" 2>&1); then
            echo "$out" >&2
            return 1
          fi
          # The summary without its list of every file skipped.
          echo "$part: $(echo "$out" | grep -E '^ +(Uploaded|Skipped|Failed)' | tr -s ' ' | paste -sd, -)"
          if echo "$out" | grep -q '^ *Failed'; then
            echo "$out" >&2
            return 1
          fi
        done

        # What the clean-up removed here is removed there. Proton only
        # deletes from its trash, so each file goes there first; their names
        # are restic's own (64 hex digits), so nothing else in the trash can
        # match.
        current=$(cd "$repo" && find data index snapshots keys -type f | sort)
        if [ -f "$uploaded" ]; then
          while IFS= read -r rel; do
            if [ -n "$rel" ]; then gone+=("$rel"); fi
          done < <(comm -23 "$uploaded" <(echo "$current"))
        fi
        for rel in "''${gone[@]}"; do
          if proton-drive filesystem trash "$remote/$rel" > /dev/null 2>&1; then
            proton-drive filesystem delete "/trash/''${rel##*/}" > /dev/null 2>&1 || true
          fi
        done
        if [ "''${#gone[@]}" -gt 0 ]; then
          echo "Removed ''${#gone[@]} old files from the Drive."
        fi
        echo "$current" > "$uploaded"
      }

      # How the last run ended, for the bar's health icon (disk-health.nix):
      # its exit code, and a file touched by every run that made a
      # snapshot (incomplete ones too), whose time is the last backup's.
      # Only once the run got past the sign-in check, so a machine that
      # never signed in doesn't look backed up.
      started=0
      record() {
        if [ "$started" -eq 1 ] && [ -d "$state" ]; then
          echo "$1" > "$state/last-result-${repoName}"
          if [ "$1" -eq 0 ] || [ "$1" -eq 3 ]; then
            touch "$state/last-success-${repoName}"
          fi
        fi
      }

      run() {
        incomplete=0
        # A desktop notification when it fails; the service has no session
        # of its own, so the user's bus is named here.
        export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
        trap 'rc=$?; record "$rc"; if [ "$rc" -eq 3 ]; then notify-send "Backup incomplete" "Some files could not be read. journalctl -u backup lists them." 2> /dev/null || true; elif [ "$rc" -eq 4 ]; then notify-send -u critical "Backup repository damaged" "The monthly check found errors. journalctl -u backup shows them; docs/backups.md says what to do." 2> /dev/null || true; elif [ "$rc" -ne 0 ]; then notify-send -u critical "Backup failed" "journalctl -u backup shows why." 2> /dev/null || true; fi' EXIT
        # A machine that was never signed in to Proton Drive has nowhere to
        # send a backup: nothing to do, and nothing to report every night.
        if [ ! -f "$PASSWORD_STORE_DIR/ch.proton.drive/drive-sdk-cli/auth-session.gpg" ]; then
          echo "Not signed in to Proton Drive yet (proton-drive auth login): nothing done."
          exit 0
        fi
        started=1
        prepare
        snapshot
        cleanUp
        upload
        echo "Backup done."
        # After the upload, so a damaged repository doesn't keep tonight's
        # snapshot from reaching the Drive.
        monthlyCheck
        if [ "$incomplete" -eq 1 ]; then exit 3; fi
      }

      case "''${1:-}" in
        now) now ;;
        run) run ;;
        upload) prepare; upload ;;
        check) check ;;
        snapshots) restic snapshots ;;
        restore) shift; restore "$@" ;;
        password) pass show backup/restic-password ;;
        restic) shift; exec restic "$@" ;;
        *) usage ;;
      esac
    '';
  };

  # `drive-sync`: brings folders on this machine in line with folders on
  # Proton Drive, so every machine has the same files without them being
  # in the repo (they're in the backups instead):
  #
  #   Wallpapers  -> ~/Pictures/Wallpapers
  #
  # `deploy` (system/nix.nix), the bar's Deploy button and deploy-laptops
  # (system/ssh.nix) run it after every deploy; it can also be run by hand.
  #
  # Proton's listing gives each file's SHA-1 and size, so only files that
  # are new or changed on the Drive are downloaded, and a deploy with
  # nothing new spends a few listings on it. A file deleted from the Drive
  # is deleted here too, but only one this script brought in (it keeps
  # their names); anything copied into those folders by hand stays. A
  # folder missing from the Drive counts as empty; one that can't be
  # listed (offline, not signed in) is skipped, so a network hiccup never
  # deletes anything.
  #
  # Uses the same Proton sign-in as the backups. A machine that isn't
  # signed in, or is offline, says so and carries on: it never fails the
  # deploy.
  driveFolders = [
    { name = "Wallpapers"; remote = "/my-files/Wallpapers"; local = "$HOME/Pictures/Wallpapers"; }
  ];
  driveSync = pkgs.writeShellApplication {
    name = "drive-sync";
    runtimeInputs = [ pkgs.jq pkgs.coreutils pkgs.findutils pkgs.gnugrep protonDrive config.systemd.package ];
    text = ''
      # --check: only work out what a sync would do, without downloading
      # or deleting anything, and print it as JSON for the bar's update
      # icon (succubi-updates, system/nix.nix), each name prefixed with its
      # folder ("Wallpapers/W7.jpg"):
      #   {"added": [names], "changed": [names], "removed": [names]}
      # or {"unavailable": true} when the Drive can't be reached.
      check=false
      [ "''${1:-}" = --check ] && check=true

      state="''${XDG_STATE_HOME:-$HOME/.local/state}/drive-sync"
      mkdir -p "$state"
      # From before the GIFs folder, when this was wallpapers-sync.
      old="''${XDG_STATE_HOME:-$HOME/.local/state}/wallpapers-sync/synced.list"
      if [ -f "$old" ] && [ ! -f "$state/synced-Wallpapers.list" ]; then
        cp "$old" "$state/synced-Wallpapers.list"
      fi

      added=() changed=() removed=()       # "folder<TAB>name", for the plan
      reachable=false
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # plan <name> <remote> <local>: what syncing that folder would do,
      # appended to the arrays above. Returns 1 when it can't be listed.
      plan() {
        local folder=$1 remote=$2 dir=$3 parent base listing remote_files name sha size names=""
        parent=''${remote%/*} base=''${remote##*/}
        if ! listing=$(proton-drive filesystem list -j "$parent" 2> /dev/null); then
          return 1
        fi
        reachable=true
        remote_files=""
        if echo "$listing" | jq -e --arg b "$base" 'any(.[]; .type == "folder" and .name.value == $b)' > /dev/null; then
          if ! listing=$(proton-drive filesystem list -j "$remote" 2> /dev/null); then
            return 1
          fi
          # "name<TAB>sha1<TAB>size", files only, names that decrypted.
          remote_files=$(echo "$listing" | jq -r '.[] | select(.type == "file" and .name.ok)
            | [.name.value, (.activeRevision.claimedDigests.sha1 // ""), (.activeRevision.claimedSize // -1 | tostring)] | @tsv')
        fi
        while IFS=$'\t' read -r name sha size; do
          [ -n "$name" ] || continue
          names+="$name"$'\n'
          if [ ! -f "$dir/$name" ]; then
            added+=("$folder"$'\t'"$name")
          elif [ -n "$sha" ]; then
            [ "$(sha1sum "$dir/$name" | cut -d' ' -f1)" = "$sha" ] || changed+=("$folder"$'\t'"$name")
          elif [ "$(stat -c %s "$dir/$name")" != "$size" ]; then
            changed+=("$folder"$'\t'"$name")
          fi
        done <<< "$remote_files"
        if [ -f "$state/synced-$folder.list" ]; then
          while IFS= read -r name; do
            [ -n "$name" ] || continue
            if ! grep -qxF -- "$name" <<< "$names" && [ -f "$dir/$name" ]; then
              removed+=("$folder"$'\t'"$name")
            fi
          done < "$state/synced-$folder.list"
        fi
        # For a sync: the names this folder will hold afterwards.
        printf '%s' "$names" > "$tmp/names-$folder"
      }

      declare -A remotes dirs
      folders=()
      ${lib.concatMapStrings (f: ''
        folders+=(${lib.escapeShellArg f.name})
        remotes[${lib.escapeShellArg f.name}]=${lib.escapeShellArg f.remote}
        dirs[${lib.escapeShellArg f.name}]="${f.local}"
      '') driveFolders}
      skipped=()
      for folder in "''${folders[@]}"; do
        mkdir -p "''${dirs[$folder]}"
        plan "$folder" "''${remotes[$folder]}" "''${dirs[$folder]}" || skipped+=("$folder")
      done

      if [ "$reachable" = false ]; then
        if [ "$check" = true ]; then
          echo '{"unavailable": true}'
        else
          echo "Proton Drive: not reachable or not signed in (proton-drive auth login); nothing synced."
        fi
        exit 0
      fi

      if [ "$check" = true ]; then
        list() { if [ $# -gt 0 ]; then printf '%s\n' "$@" | tr '\t' / | jq -R . | jq -cs .; else echo '[]'; fi; }
        jq -cn --argjson a "$(list "''${added[@]}")" --argjson c "$(list "''${changed[@]}")" \
          --argjson r "$(list "''${removed[@]}")" '{added: $a, changed: $c, removed: $r}'
        exit 0
      fi

      # --- Doing it ---
      failed=0
      for entry in "''${added[@]}" "''${changed[@]}"; do
        folder=''${entry%%$'\t'*} name=''${entry#*$'\t'}
        dir=''${dirs[$folder]}
        # Into an empty folder first and then moved, so a download cut
        # short never leaves half a file where it would be picked up.
        # Names with a / in them are escaped in Proton paths.
        rm -rf "$tmp/dl" && mkdir "$tmp/dl"
        if proton-drive filesystem download -f remove "''${remotes[$folder]}/''${name//\//\\/}" "$tmp/dl" > /dev/null 2>&1 \
          && [ -f "$tmp/dl/$name" ]; then
          mv -f "$tmp/dl/$name" "$dir/$name"
        else
          echo "$folder: couldn't download $name." >&2
          failed=$((failed + 1))
        fi
      done
      for entry in "''${removed[@]}"; do
        folder=''${entry%%$'\t'*} name=''${entry#*$'\t'}
        rm -f "''${dirs[$folder]}/$name"
      done
      for folder in "''${folders[@]}"; do
        [ -f "$tmp/names-$folder" ] && cp "$tmp/names-$folder" "$state/synced-$folder.list"
      done

      # A line per folder: "Wallpapers: up to date." / "Wallpapers: 1 new, ...".
      for folder in "''${folders[@]}"; do
        if [ ''${#skipped[@]} -gt 0 ] && printf '%s\n' "''${skipped[@]}" | grep -qxF -- "$folder"; then
          echo "$folder: couldn't be listed; skipped."
          continue
        fi
        a=0 c=0 r=0
        for e in "''${added[@]}"; do [ "''${e%%$'\t'*}" = "$folder" ] && a=$((a + 1)); done
        for e in "''${changed[@]}"; do [ "''${e%%$'\t'*}" = "$folder" ] && c=$((c + 1)); done
        for e in "''${removed[@]}"; do [ "''${e%%$'\t'*}" = "$folder" ] && r=$((r + 1)); done
        if [ $((a + c + r)) -eq 0 ]; then
          echo "$folder: up to date."
        else
          echo "$folder: $a new, $c changed, $r removed."
        fi
      done
      [ "$failed" -eq 0 ] || echo "$failed file(s) couldn't be downloaded."

      if [ $(( ''${#added[@]} + ''${#changed[@]} + ''${#removed[@]} )) -gt 0 ]; then
        # The bar's update icon counts these changes: it stops now. Fails
        # quietly over SSH, with no user bus.
        systemctl --user start --no-block succubi-updates.service 2> /dev/null || true
      fi

      # A fresh install's first sync: no wallpaper chosen yet, so the
      # default (defaultWallpaper in variables.nix), which also makes the
      # colour scheme. Only from inside the session (a deploy run there or
      # from the bar); over SSH the next login does it instead
      # (home/hyprland.nix).
      wall="''${dirs[Wallpapers]}/${defaultWallpaper}"
      if [ ! -e "''${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/wallpaper/path.txt" ] \
        && [ -e "$wall" ] && [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        caelestia wallpaper -f "$wall" || true
      fi
    '';
  };
in
{
  environment.systemPackages = [ protonDrive backup driveSync ];

  # Runs as the user, who owns the repository and holds Proton's session,
  # with the one capability that lets it read files it doesn't own (the age
  # key, the bridges' data) without being root.
  systemd.services.backup = {
    description = "Back up to Proton Drive";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = username;
      AmbientCapabilities = [ "CAP_DAC_READ_SEARCH" ];
      ExecStart = "${backup}/bin/backup run";
      # The bar's health icon (system/disk-health.nix) checks again when a
      # backup starts, to say it's running. "+" runs it as root, as the
      # check needs; "-" lets the backup go ahead on a machine that leaves
      # disk-health.nix out.
      ExecStartPre = [ "-+${config.systemd.package}/bin/systemctl start --no-block system-health.service" ];
      # Out of the way of whatever else the machine is doing.
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };

  # And again once it's done, to say how it went.
  systemd.services.backup.onSuccess = [ "system-health.service" ];
  systemd.services.backup.onFailure = [ "system-health.service" ];

  # Every night; a night the machine was off is caught up at the next boot.
  systemd.timers.backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:00:00";
      Persistent = true;
    };
  };
}
