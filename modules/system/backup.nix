{ pkgs, lib, username, hostname, ... }:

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
    ${home}/Private-Ragnarok
    ${home}/Private-Ragnarok.anterior
    ${home}/VIctory-NVIDIA/proton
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
        local part out current gone=() rel
        if ! remoteHas /my-files; then
          echo "Not signed in to Proton Drive. Run: proton-drive auth login" >&2
          return 1
        fi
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

      run() {
        incomplete=0
        # A desktop notification when it fails; the service has no session
        # of its own, so the user's bus is named here.
        export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
        trap 'rc=$?; if [ "$rc" -eq 3 ]; then notify-send "Backup incomplete" "Some files could not be read. journalctl -u backup lists them." 2> /dev/null || true; elif [ "$rc" -eq 4 ]; then notify-send -u critical "Backup repository damaged" "The monthly check found errors. journalctl -u backup shows them; docs/backups.md says what to do." 2> /dev/null || true; elif [ "$rc" -ne 0 ]; then notify-send -u critical "Backup failed" "journalctl -u backup shows why." 2> /dev/null || true; fi' EXIT
        # A machine that was never signed in to Proton Drive has nowhere to
        # send a backup: nothing to do, and nothing to report every night.
        if [ ! -f "$PASSWORD_STORE_DIR/ch.proton.drive/drive-sdk-cli/auth-session.gpg" ]; then
          echo "Not signed in to Proton Drive yet (proton-drive auth login): nothing done."
          exit 0
        fi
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
in
{
  environment.systemPackages = [ protonDrive backup ];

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
      # Out of the way of whatever else the machine is doing.
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };

  # Every night; a night the machine was off is caught up at the next boot.
  systemd.timers.backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:00:00";
      Persistent = true;
    };
  };
}
