{ config, lib, pkgs, username, hostname, ... }:

# Finding out early that the disk is going bad, instead of when a file
# won't open: a monthly check of everything stored on it, and a watch on
# what the drive reports about itself. Both only report (and repair what
# btrfs can); neither touches the layout, which is system/disko.nix.
#
# Also the bar's health icon, which sums those up together with the
# backups (system/backup.nix) and the hourly snapshots
# (system/snapshots.nix): see systemHealth below.
let
  home = "/home/${username}";

  # `system-health`: checks what would otherwise only be noticed by going
  # to look, and writes the result to /run/system-health/status.json for
  # the bar's icon (home/caelestia-succubi-updates/SystemHealth*.qml). Runs
  # as root, since only root can ask a drive for its SMART data. Each
  # check is one line in the icon's popout, at one of four levels: ok,
  # warn (worth knowing), error (needs doing something) and off (not set
  # up here, which isn't a problem in itself). The icon shows the worst.
  #
  # - Backup: when the last nightly backup finished, and how the last run
  #   ended (backup.nix records both). More than 36 hours ago is an
  #   error: a night was missed and the next one didn't catch up.
  # - Snapshots: when snapper last took one of /home. Hourly, so more than
  #   two hours (once the machine has been up that long) means its timer
  #   stopped.
  # - Each drive: whether its SMART self-assessment passes, and for NVMe
  #   drives the controller's critical warning flags and how much of its
  #   rated wear is used.
  # - btrfs: the error counters btrfs keeps per device (failed reads and
  #   writes, blocks whose checksum didn't match), and what the last
  #   monthly scrub found.
  # - Battery (laptops): how much a full charge holds now, as a percentage
  #   of what it held new.
  systemHealth = pkgs.writeShellApplication {
    name = "system-health";
    runtimeInputs = with pkgs; [ coreutils gawk gnugrep gnused findutils jq smartmontools btrfs-progs util-linux snapper config.systemd.package ];
    text = ''
      items=()
      add() {
        items+=("$(jq -cn --arg name "$1" --arg level "$2" --arg text "$3" '{name: $name, level: $level, text: $text}')")
      }

      now=$(date +%s)
      ago() {
        local s=$(( now - $1 ))
        if [ "$s" -lt 3600 ]; then echo "$(( s / 60 )) min ago"
        elif [ "$s" -lt 172800 ]; then echo "$(( s / 3600 )) h ago"
        else echo "$(( s / 86400 )) days ago"
        fi
      }
      uptime=$(cut -d. -f1 /proc/uptime)

      # Backups and snapshots are checked only on machines that have them
      # (the module isn't in disabledModules). Asked of the system as it
      # runs: the configuration can't look at its own list of services
      # while it's still adding to it.
      backingUp=false
      hasBackup=false
      if [ -e /etc/systemd/system/backup.service ]; then
        hasBackup=true
        # --- Backup ---
        state="${home}/.local/state/backup"
        if [ "$(systemctl show -p ActiveState --value backup.service)" = activating ]; then
          backingUp=true
        fi
        if [ ! -f "${home}/.local/share/proton-drive/password-store/ch.proton.drive/drive-sdk-cli/auth-session.gpg" ]; then
          add Backup off "Not set up on this machine (proton-drive auth login)"
        else
          last=$(stat -c %Y "$state/last-success-restic-${hostname}" 2> /dev/null || echo 0)
          # Backups from before backup.nix recorded this: the newest
          # snapshot in the repository.
          if [ "$last" -eq 0 ]; then
            # No repository yet (signed in, the first backup still to
            # come): find fails, which mustn't end the script.
            last=$({ find "$state/restic-${hostname}/snapshots" -type f -printf '%T@\n' 2> /dev/null || true; } \
              | sort -n | tail -1 | cut -d. -f1)
            last=''${last:-0}
          fi
          rc=$(cat "$state/last-result-restic-${hostname}" 2> /dev/null || echo 0)
          if [ "$backingUp" = true ]; then
            if [ "$last" -gt 0 ]; then
              add Backup ok "Backing up now; the last one finished $(ago "$last")"
            else
              add Backup ok "Backing up now"
            fi
          elif [ "$rc" = 4 ]; then
            add Backup error "The monthly check found damage in the repository (docs/backups.md)"
          elif [ "$last" -eq 0 ]; then
            add Backup warn "No backup has finished yet; the first runs tonight at 4:00"
          elif [ $(( now - last )) -gt $(( 36 * 3600 )) ]; then
            add Backup error "The last backup finished $(ago "$last")"
          elif [ "$rc" != 0 ] && [ "$rc" != 3 ]; then
            add Backup error "The last run failed (journalctl -u backup); the last backup is from $(ago "$last")"
          elif [ "$rc" = 3 ]; then
            add Backup warn "Last backup $(ago "$last"), but some files couldn't be read (journalctl -u backup)"
          else
            add Backup ok "Last backup $(ago "$last")"
          fi
        fi
      fi

      if [ -e /etc/snapper/configs/home ]; then
        # --- Snapshots ---
        latest=$(snapper --jsonout -c home list --disable-used-space 2> /dev/null \
          | jq -r '[.home[] | select(.number != 0) | .date] | max // empty' || true)
        if [ -z "$latest" ]; then
          if [ "$uptime" -gt 7200 ]; then
            add Snapshots error "There are no snapshots of /home (systemctl status snapper-timeline.timer)"
          else
            add Snapshots ok "The first snapshot is taken within the hour"
          fi
        else
          taken=$(date -d "$latest" +%s)
          if [ $(( now - taken )) -gt 7200 ] && [ "$uptime" -gt 7200 ]; then
            add Snapshots error "The last snapshot of /home is from $(ago "$taken") (systemctl status snapper-timeline.timer)"
          else
            add Snapshots ok "Last snapshot of /home $(ago "$taken")"
          fi
        fi
      fi
      # --- Drives ---
      # smartctl's exit code is a bit mask that's non-zero for plenty of
      # things short of a failure, so only its JSON is read.
      while read -r dev _ type _; do
        info=$(smartctl -j -H -A -i -d "$type" "$dev" 2> /dev/null || true)
        [ -n "$info" ] || continue
        name=$(echo "$info" | jq -r '.model_name // .device.name')
        passed=$(echo "$info" | jq -r '.smart_status.passed // "unknown"')
        critical=$(echo "$info" | jq -r '.nvme_smart_health_information_log.critical_warning // 0')
        used=$(echo "$info" | jq -r '.nvme_smart_health_information_log.percentage_used // empty')
        temp=$(echo "$info" | jq -r '.temperature.current // empty')
        detail=""
        [ -n "$used" ] && detail="$used% of its rated wear used"
        [ -n "$temp" ] && detail="''${detail:+$detail, }$temp °C"
        if [ "$passed" = false ]; then
          add "$name" error "The drive reports it is failing: check the backup and replace it (sudo smartctl -a $dev)"
        elif [ "$critical" != 0 ]; then
          add "$name" error "The drive reports a critical warning (sudo smartctl -a $dev)"
        elif [ -n "$used" ] && [ "$used" -ge 90 ]; then
          add "$name" warn "Nearly worn out: $detail"
        else
          add "$name" ok "Healthy''${detail:+: $detail}"
        fi
      done < <(smartctl --scan-open 2> /dev/null | grep '^/dev/' || true)

      # --- btrfs ---
      if [ "$(findmnt -n -o FSTYPE /)" = btrfs ]; then
        errors=$(btrfs device stats / 2> /dev/null | awk '{ sum += $2 } END { print sum + 0 }')
        summary=$(btrfs scrub status / 2> /dev/null | sed -n 's/^Error summary: *//p')
        scrubbed=$(btrfs scrub status / 2> /dev/null | sed -n 's/^Scrub started: *//p')
        if [ "$errors" -gt 0 ]; then
          add btrfs error "$errors read, write or checksum errors recorded (sudo btrfs device stats /)"
        elif [ -n "$summary" ] && [ "$summary" != "no errors found" ]; then
          add btrfs error "The last scrub found errors: $summary (journalctl -u 'btrfs-scrub@*')"
        elif [ -n "$scrubbed" ]; then
          add btrfs ok "No errors; last scrub $(ago "$(date -d "$scrubbed" +%s)")"
        else
          add btrfs ok "No errors; not scrubbed yet"
        fi
      fi

      # --- Battery ---
      # How much a full charge holds now against what it held new: the
      # battery's own figures, as energy (µWh) or charge (µAh) depending on
      # the battery. Laptops only; the desktop has none. Below 60% it's
      # worth knowing (runtime is well down, a replacement is worth
      # thinking about), but never an error: nothing is at risk.
      for bat in /sys/class/power_supply/BAT*; do
        [ "$(cat "$bat/type" 2> /dev/null)" = Battery ] || continue
        full="" design=""
        for kind in energy charge; do
          if [ -r "$bat/''${kind}_full" ] && [ -r "$bat/''${kind}_full_design" ]; then
            full=$(cat "$bat/''${kind}_full") design=$(cat "$bat/''${kind}_full_design")
            break
          fi
        done
        [ -n "$full" ] && [ "''${design:-0}" -gt 0 ] || continue
        health=$(( full * 100 / design ))
        # 0 means the battery doesn't count its cycles.
        cycles=$(cat "$bat/cycle_count" 2> /dev/null || echo 0)
        detail="$health% of its original capacity"
        [ "''${cycles:-0}" -gt 0 ] && detail+=", $cycles charge cycles"
        if [ "$health" -lt 60 ]; then
          add Battery warn "Worn: $detail"
        else
          add Battery ok "$detail"
        fi
      done

      status=$(printf '%s\n' "''${items[@]}" | jq -cs --argjson backingUp "$backingUp" \
        --argjson checked "$now" --argjson backup "$hasBackup" '{
          level: (map(.level) | if index("error") then "error" elif index("warn") then "warn" else "ok" end),
          backingUp: $backingUp,
          canBackUp: ($backup and (map(select(.name == "Backup" and .level != "off")) | length > 0)),
          checked: $checked,
          items: .
        }')

      # Written in place, and only when it changed: the bar watches the file.
      file=/run/system-health/status.json
      if [ "$(cat "$file" 2> /dev/null)" != "$status" ]; then
        echo "$status" > "$file"
      fi
    '';
  };
in
{
  # --- btrfs scrub ---
  # btrfs keeps a checksum of every block. A scrub reads the whole volume
  # and compares, which is the only way to notice a block that went bad
  # without anything reading it. Metadata is stored twice on a single disk,
  # so a bad copy is repaired from the good one; a damaged file is named in
  # the log (`journalctl -u 'btrfs-scrub@*'`, `sudo btrfs scrub status /`)
  # and comes back from the backup (system/backup.nix).
  #
  # Every subvolume (root, home, nix, log, ...) is the same volume, so "/"
  # covers all of them. It runs at idle I/O priority, and a month the
  # machine was off for is caught up at the next boot.
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };

  # --- SMART ---
  # Drives count their own errors, worn-out spare blocks and temperature.
  # smartd reads that every half hour and says so when a value turns bad
  # or a self-check fails: a desktop notification (through
  # systembus-notify, as earlyoom's do in system/memory.nix), a line on
  # every open terminal, and `journalctl -u smartd`. A warning here usually
  # comes weeks before the drive fails, which is the time to check the
  # backup and order a new one. It finds the drives by itself.
  services.smartd = {
    enable = true;
    notifications.systembus-notify.enable = true;
  };

  # --- The bar's health icon ---
  # system-health (above) every half hour, two minutes after boot, and when
  # a backup starts or ends (system/backup.nix starts it), so the icon says
  # "Backing up now" and then how it went. /run/system-health stays after
  # each run (Preserve), readable by everyone, so the bar can read it.
  environment.systemPackages = [ systemHealth ];
  systemd.services.system-health = {
    description = "Check backups, snapshots and drives for the bar";
    # Also at boot and whenever a deploy changes it: the icon stays hidden
    # until there's a first result, which the timer alone would leave up
    # to half an hour away after a deploy.
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${systemHealth}/bin/system-health";
      RuntimeDirectory = "system-health";
      RuntimeDirectoryMode = "0755";
      RuntimeDirectoryPreserve = "yes";
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
  systemd.timers.system-health = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "30min";
    };
  };
  # The popout's Check now and Back up now buttons start these two units
  # without asking for the password. Both only do what their timers do
  # anyway.
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units"
          && subject.user == "${username}"
          && action.lookup("verb") == "start"
          && ["system-health.service", "backup.service"].indexOf(action.lookup("unit")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';
}
