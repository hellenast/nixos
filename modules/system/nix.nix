{ config, lib, pkgs, username, ... }:

# Nix itself: flakes, unfree packages, store cleanup and deduplication,
# running non-Nix binaries, building for ARM, the `deploy` command, and the
# count of commits not deployed yet that the bar shows (and deploys from
# its popout's Deploy button).
let
  # Sets $repo, this repo's folder, and $where, as messages name it.
  repoDir = import ./repo-dir.nix;

  # Where `succubi-updates` writes the count of commits not deployed yet (read
  # by the bar, home/caelestia.nix), and deploy-from-bar keeps its lock.
  updatesState = "\${XDG_STATE_HOME:-$HOME/.local/state}/succubi-updates";

  # `deploy`'s root half: makes an already built system the current one,
  # as nixos-rebuild does after building (the boot entry, then
  # switch-to-configuration, as a systemd unit so it finishes even if the
  # terminal or the shell goes away). The one step that needs root, so it
  # takes one password: sudo's in a terminal, polkit's dialog from the bar
  # (pkexec), which has no terminal to ask in.
  #
  # `deploy` starts it before building, so the password is asked for right
  # away rather than once the build is done, possibly minutes later. Once
  # it runs (the password was right) it says `ready` on stdout, then waits
  # for the built system's path on stdin. No path (the build failed, or
  # `deploy` was stopped): it exits without touching anything.
  deploySystem = pkgs.writeShellApplication {
    name = "deploy-system";
    runtimeInputs = [ config.nix.package config.systemd.package pkgs.coreutils ];
    text = ''
      action="$1"
      case "$action" in
        switch|boot|test) ;;
        *) echo "deploy-system: unknown action '$action'" >&2; exit 2 ;;
      esac

      echo ready
      # The rest of its output goes where deploy's own does.
      exec >&2
      IFS= read -r out || exit 1
      case "$out" in
        /nix/store/*) ;;
        *) echo "deploy-system: $out isn't in the Nix store" >&2; exit 2 ;;
      esac
      if [ ! -x "$out/bin/switch-to-configuration" ]; then
        echo "deploy-system: $out isn't a NixOS system" >&2
        exit 2
      fi

      # `test` switches without making it the boot default.
      if [ "$action" != test ]; then
        nix-env -p /nix/var/nix/profiles/system --set "$out"
      fi
      systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password \
        --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration \
        "$out/bin/switch-to-configuration" "$action"
    '';
  };

  # What the polkit dialog says when the bar deploys, instead of "run
  # /nix/store/...-deploy-system as the super user".
  deployPolkitAction = pkgs.writeTextDir "share/polkit-1/actions/org.succubios.deploy.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
      <action id="org.succubios.deploy">
        <description>Deploy SuccubiOS</description>
        <message>Deploying to this machine needs your password</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${deploySystem}/bin/deploy-system</annotate>
      </action>
    </policyconfig>
  '';

  # `restart-shell-if-changed`: once a deploy has switched, restarts the
  # bar (caelestia-shell) if the new system has a different one, so a
  # change to it shows right away instead of at the next login. Nothing
  # happens when it's the same or no shell is running (nobody logged in).
  # It asks Hyprland to run the restart, so the new shell is a Hyprland
  # child with its environment, as at login, even when this runs over
  # SSH (deploy-laptops). It waits until the new shell is up: the shell is
  # also the notification daemon, and deploy-from-bar notifies next.
  restartShell = pkgs.writeShellApplication {
    name = "restart-shell-if-changed";
    runtimeInputs = [ pkgs.jq pkgs.coreutils config.programs.hyprland.package ];
    text = ''
      new=$(readlink -f "/etc/profiles/per-user/$USER/bin/caelestia-shell" 2> /dev/null || true)
      [ -n "$new" ] || exit 0
      new=''${new%/bin/caelestia-shell}

      # Every running bar as "pid config_path". `list` without --all only
      # shows instances of the build it's run from, so a bar from an older
      # build would look like no bar at all; the CLI's `caelestia shell -r`
      # has the same blind spot, which is why the old bar is stopped here,
      # by PID. With nothing running, quickshell prints a notice instead
      # of JSON, and jq's failure makes that an empty list.
      bars() {
        "$new/bin/caelestia-shell" list --all -j 2> /dev/null \
          | jq -r '.[] | select(.config_path | contains("/share/caelestia-shell/")) | "\(.pid) \(.config_path)"' 2> /dev/null \
          || true
      }
      old() { bars | grep -v " $new/" | cut -d' ' -f1 || true; }
      new_up() { bars | grep -q " $new/"; }

      [ -n "$(bars)" ] || exit 0
      pids=$(old)
      [ -n "$pids" ] || exit 0

      echo "Restarting the bar for its new version."
      # shellcheck disable=SC2086
      kill $pids 2> /dev/null || true
      for _ in $(seq 1 25); do
        [ -n "$(old)" ] || break
        sleep 0.2
      done
      # shellcheck disable=SC2086
      [ -z "$(old)" ] || kill -KILL $pids 2> /dev/null || true

      if ! new_up; then
        # Over SSH there's no HYPRLAND_INSTANCE_SIGNATURE: the first instance.
        hypr=(hyprctl)
        [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || hypr+=(-i 0)
        "''${hypr[@]}" eval 'hl.exec_cmd("caelestia shell -d")' > /dev/null
      fi

      for _ in $(seq 1 30); do
        if new_up; then sleep 1; exit 0; fi
        sleep 0.5
      done
      echo "The bar didn't come back by itself: caelestia shell -d" >&2
    '';
  };

  # `deploy`: builds this machine's system from ~/succubi-os, as you (no
  # password), then switches to it (deploy-system, above), lists what
  # changed, and restarts the bar if it changed (restart-shell-if-changed,
  # above). It builds what git has: committed files plus changes to
  # tracked ones, never untracked files (it warns about those). The
  # commit goes into the system (system.configurationRevision, in
  # flake.nix), which is how the bar's count knows what's deployed.
  #
  #   deploy              build and switch to it now
  #   deploy boot         build, and use it from the next boot
  #   deploy test         switch now, but boot the old one next time
  #   deploy dry-build    only show what would be built
  # age_key_files, the shell function that finds the files holding an age
  # key: fresh-install.sh's own, cut out from between its two marker
  # lines, so the installer (which has to work on its own, from a stick)
  # and `deploy` share one rule.
  ageKeyFiles =
    let
      parts = lib.splitString "# ---- age_key_files ----\n" (builtins.readFile ../../fresh-install.sh);
    in
    assert lib.assertMsg (builtins.length parts == 3) "fresh-install.sh: the age_key_files block's two marker lines are gone";
    builtins.elemAt parts 1;

  deploy = pkgs.writeShellApplication {
    name = "deploy";
    # nvd lists the packages added, removed and changed between two systems.
    runtimeInputs = [ pkgs.nvd pkgs.git pkgs.rsync pkgs.gnugrep pkgs.findutils pkgs.diffutils config.nix.package pkgs.coreutils ];
    text = ''
      ${repoDir.find}
      ${repoDir.name}
      action="''${1:-switch}"

      case "$action" in
        switch|boot|test|dry-build) ;;
        -h|--help)
          echo "Usage: deploy [switch|boot|test|dry-build]"
          echo "Builds this machine's system from $where and switches to it (default: switch)."
          exit 0
          ;;
        *)
          echo "deploy: unknown action '$action' (switch, boot, test or dry-build)" >&2
          exit 2
          ;;
      esac

      if [ "$(id -u)" -eq 0 ]; then
        echo "deploy: run it as your own user; it asks for the password itself." >&2
        exit 1
      fi
      if [ ! -f "$repo/flake.nix" ]; then
        echo "deploy: $repo/flake.nix not found." >&2
        exit 1
      fi

      ${ageKeyFiles}
      tmp=$(mktemp -d)
      lock_new=""
      trap 'rm -rf "$tmp"; if [ -n "$lock_new" ]; then rm -f "$lock_new"; fi' EXIT

      # A git checkout is built as git has it; if git can't read it (a
      # broken checkout, files owned by someone else), deploy stops here
      # with git's message rather than build something else.
      #
      # A ~/succubi-os without .git (installed from the downloaded zip,
      # fresh-install.sh) is built from a copy of the folder. Not the
      # folder itself: what's built goes into the Nix store, which every
      # user can read, and git isn't there to leave out what .gitignore
      # names, an age key kept next to the repo above all. The copy leaves
      # out what .gitignore lists, and any file holding an age key
      # (age_key_files, shared with fresh-install.sh, says which).
      if [ -e "$repo/.git" ]; then
        flake="git+file://$repo"
        untracked=$(git -C "$repo" ls-files --others --exclude-standard -- flake.nix flake.lock '*.nix' modules hosts secrets)
        if [ -n "$untracked" ]; then
          echo "deploy: not in git, so left out of the build (git add them to include them):" >&2
          while IFS= read -r file; do echo "  $file" >&2; done <<< "$untracked"
        fi
      else
        # A deploy that was killed while saving flake.lock (below) leaves
        # its staging file behind, next to the lock. Left out of the
        # build, and removed once it's a day old: a newer one may be
        # another deploy's, still running.
        lock=$(realpath -m "$repo/flake.lock")
        find "''${lock%/*}" -maxdepth 1 -type f -name '.flake.lock.deploy.??????' -mmin +1440 -delete 2> /dev/null || true
        mkdir "$tmp/src"
        rsync -a --exclude='/.flake.lock.deploy.??????' --filter=':- .gitignore' "$repo/" "$tmp/src/"
        while IFS= read -r -d "" file; do
          echo "deploy: ''${file#"$tmp/src/"} holds an age key, so it's left out of the build." >&2
          rm -f "$file"
        done < <(age_key_files "$tmp/src")
        # The lock as it was copied, to tell whether the build changed it.
        if [ -f "$tmp/src/flake.lock" ]; then cp "$tmp/src/flake.lock" "$tmp/lock"; fi
        flake="path:$tmp/src"
      fi

      # A step with a time limit that Ctrl-C still stops. timeout runs
      # what it's given in a process group of its own, out of the
      # terminal's reach, so the interrupt is passed on to that group.
      bounded() {
        timeout "$@" &
        local pid=$! rc=0
        trap 'kill -TERM -- "-$pid" 2> /dev/null || true; exit 130' INT TERM
        wait "$pid" || rc=$?
        trap - INT TERM
        return "$rc"
      }

      # Named after the machine's folder in hosts/, which is its hostname.
      attr="nixosConfigurations.$(cat /proc/sys/kernel/hostname).config.system.build.toplevel"
      if [ "$action" = dry-build ]; then
        nix build --dry-run --no-link --option warn-dirty false "$flake#$attr"
        exit 0
      fi

      # The password first, then the build: the root half (deploy-system,
      # above) starts now and waits for what's built, so the password is
      # typed right away and the rest runs unattended. sudo's prompt in a
      # terminal, polkit's dialog without one (deploy-from-bar). Two named
      # pipes connect them: its `ready` comes back on one, the built
      # system's path goes to it on the other.
      if [ -t 0 ]; then
        elevate=(sudo)
      else
        elevate=(/run/wrappers/bin/pkexec)
      fi
      pipes="$tmp/pipes"
      mkdir "$pipes"
      mkfifo "$pipes/path" "$pipes/ready"
      "''${elevate[@]}" ${deploySystem}/bin/deploy-system "$action" < "$pipes/path" > "$pipes/ready" &
      root=$!
      exec {to_root}> "$pipes/path"
      exec {from_root}< "$pipes/ready"
      if ! IFS= read -r ready <&"$from_root" || [ "$ready" != ready ]; then
        wait "$root" 2> /dev/null || true
        echo "deploy: no password given, so nothing was built." >&2
        exit 1
      fi
      exec {from_root}<&-

      # If the build fails, this exits and closes the pipe: the root half
      # sees no path and stops too. Without Nix's "Git tree is dirty"
      # warning: building uncommitted changes is what deploy is for, and
      # the bar already shows a system built from them.
      out=$(nix build --no-link --print-out-paths --option warn-dirty false "$flake#$attr")

      # Built from the copy: a flake.lock Nix updated there is kept, or
      # the update would be redone at every deploy. Only now that the
      # build worked, and through a file next to it, so ~/succubi-os never
      # holds half a lock. Where the lock really is, if it's a symlink,
      # and with the mode it had. Not if ~/succubi-os's own lock changed
      # meanwhile (a `nix flake update` in another terminal): that one is
      # newer. Checked last, right before the rename; nothing can rule out
      # a change in the instant between the two.
      if [ -f "$tmp/src/flake.lock" ] && ! cmp -s "$tmp/src/flake.lock" "$tmp/lock"; then
        if ! { lock_new=$(mktemp "''${lock%/*}/.flake.lock.deploy.XXXXXX") && cp "$tmp/src/flake.lock" "$lock_new"; }; then
          echo "deploy: couldn't save the updated flake.lock in $repo." >&2
        elif [ -e "$lock" ] && ! cmp -s "$lock" "$tmp/lock"; then
          echo "deploy: $repo/flake.lock changed during the build, so the build's own update to it wasn't saved." >&2
        else
          if [ -e "$lock" ]; then chmod --reference="$lock" "$lock_new"; else chmod 644 "$lock_new"; fi
          if mv "$lock_new" "$lock"; then
            lock_new=""
            echo "deploy: flake.lock updated."
          else
            echo "deploy: couldn't save the updated flake.lock in $repo." >&2
          fi
        fi
      fi

      before=$(readlink -f /run/current-system)
      echo "$out" >&"$to_root"
      exec {to_root}>&-
      wait "$root"

      if [ "$out" != "$before" ]; then
        echo
        nvd diff "$before" "$out"
      fi

      # A new version of the bar shows now, not at the next login.
      if [ "$action" != boot ]; then
        ${restartShell}/bin/restart-shell-if-changed || true
      fi

      # The wallpapers follow their Proton Drive folder: new and changed
      # files come down, deleted ones go (drive-sync, system/backup.nix;
      # not there on a machine that leaves backups out). It never fails
      # the deploy. Before the count below, which counts files waiting on
      # the Drive too.
      if [ "$action" != boot ] && [ -x /run/current-system/sw/bin/drive-sync ]; then
        bounded 15m /run/current-system/sw/bin/drive-sync || true
      fi

      # deploy is done once the bar's count follows the new system, not
      # before: starting the service waits for the count to finish (about
      # 8 seconds), so the badge is already gone when the prompt comes
      # back. deploy-from-bar counts itself, after releasing its lock.
      #
      # The switch is done by now, so nothing after it may hold deploy
      # forever on a connection to GitHub or Proton that stalls: the Drive
      # sync above gets 15 minutes, the count 3 (it takes care of its own
      # steps too, and the service has the same limit).
      if [ -z "''${DEPLOY_FROM_BAR:-}" ]; then
        bounded 3m systemctl --user start succubi-updates.service 2> /dev/null || true
      fi
    '';
  };

  # `succubi-pull`: `git pull` for ~/succubi-os that also copes with the history
  # on GitHub being rewritten (a commit message reworded, commits
  # squashed), which a plain `git pull --ff-only` refuses for good on
  # every machine that had the old commits. The bar's Deploy button
  # (deploy-from-bar, below) and deploy-laptops (system/ssh.nix) pull with
  # it; it can be run by hand too.
  #
  # - Behind GitHub only: a fast-forward, as before.
  # - Ahead only: nothing to pull (local commits not pushed yet).
  # - Both sides moved (a rewrite, or commits made on two machines): the
  #   local commits are rebased onto GitHub's. git leaves out the ones
  #   whose changes are already there, which is every commit a rewrite
  #   only reworded, so after a rewrite the old copies just go away;
  #   commits that exist only here are kept, on top. Uncommitted changes
  #   are stashed and put back. If anything conflicts, the rebase is
  #   undone and the checkout is left exactly as it was, with a message
  #   saying so: nothing is ever thrown away.
  succubiPull = pkgs.writeShellApplication {
    name = "succubi-pull";
    runtimeInputs = [ pkgs.git pkgs.coreutils ];
    text = ''
      ${repoDir.find}
      repo="''${1:-$repo}"
      cd "$repo"
      if ! upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2> /dev/null); then
        echo "succubi-pull: $repo's branch has no upstream to pull from." >&2
        exit 1
      fi
      GIT_TERMINAL_PROMPT=0 git fetch --quiet "''${upstream%%/*}"

      if git merge-base --is-ancestor HEAD "$upstream"; then
        if [ "$(git rev-parse HEAD)" = "$(git rev-parse "$upstream")" ]; then
          echo "Already up to date."
        else
          git merge --ff-only --quiet "$upstream"
          echo "Updated to $(git rev-parse --short HEAD)."
        fi
        exit 0
      fi
      if git merge-base --is-ancestor "$upstream" HEAD; then
        echo "Nothing to pull: $(git rev-list --count "$upstream..HEAD") local commit(s) not pushed yet."
        exit 0
      fi

      echo "$upstream and the local branch have both moved (a rewrite on GitHub, or new commits on both sides)."
      echo "Moving the local commits onto $upstream; those already there are left out."
      # A file git only knows as "to be added" (git add -N: a machine's own
      # user.json, a new machine's folder from fresh-install.sh) stops the
      # autostash: "not uptodate. Cannot merge." So git forgets those for
      # the rebase, which leaves a file it doesn't know alone, and is told
      # about them again after, however it went.
      mapfile -t -d "" intended < <(git diff --name-only --diff-filter=A -z)
      intend() {
        if [ "''${#intended[@]}" -gt 0 ]; then git "$@" -- "''${intended[@]}"; fi
      }
      intend reset --quiet
      if git -c advice.skippedCherryPicks=false -c advice.mergeConflict=false rebase --autostash --quiet "$upstream"; then
        intend add -N
        kept=$(git rev-list --count "$upstream..HEAD")
        if [ "$kept" -eq 0 ]; then
          echo "Done: now at $(git rev-parse --short HEAD), with no local commits left over."
        else
          echo "Done: $kept local commit(s) kept on top of $upstream (not pushed yet)."
        fi
      else
        git rebase --abort 2> /dev/null || true
        intend add -N
        echo "succubi-pull: local commits conflict with $upstream; nothing was changed." >&2
        echo "Sort it out by hand: cd $repo && git rebase $upstream" >&2
        exit 1
      fi
    '';
  };

  # `succubi-updates`: counts the commits in ~/succubi-os that this machine isn't
  # running yet: the ones on GitHub (fetched first) and the local ones
  # alike, since the commit the running system was built from (its
  # configurationRevision, see flake.nix). Writes the count and the newest
  # subjects to status.json, which the bar's icon shows, with the
  # wallpaper changes waiting on Proton Drive. Run every two
  # hours by the user timer below, by `deploy` when it's done, and by the
  # popout's Check now.
  succubiUpdates = pkgs.writeShellApplication {
    name = "succubi-updates";
    runtimeInputs = [ pkgs.git pkgs.jq pkgs.coreutils pkgs.util-linux ];
    text = ''
      ${repoDir.find}
      state="${updatesState}"
      mkdir -p "$state"

      # One run at a time. A deploy's end can meet the timer's run or a
      # Check now, started while deploy-from-bar still held its lock.
      # Overlapping, that one could finish last and leave "deploying" on
      # for good, and the bar's icon saying so.
      # It waits 2 minutes for a run ahead of it, then gives up: one
      # stuck there mustn't keep a deploy from ever finishing.
      exec 8> "$state/updates.lock"
      flock -w 120 8

      # Why the count can't be trusted, for the bar to say so instead of
      # "Up to date!": "no-repo" (nothing to count in) or "offline"
      # (counted against what was fetched last time). Left out when
      # there's none.
      problem=""

      # A ~/succubi-os that isn't a git checkout: installed from the live
      # stick, whose copy of the repo is a plain folder (installer/live.nix),
      # or from a downloaded zip. Made one here, of GitHub's, the first time
      # GitHub can be reached: cloned beside it without checking anything
      # out, the clone's .git moved in, and its branch pointed at the
      # commit the machine was installed from (fresh-install.sh writes it
      # to $state/deployed), else at GitHub's latest. The files are left
      # as they are, so what the install changed (the machine's own
      # hosts/ folder, user.json) shows in `git status`; the new ones are
      # marked "to be added" (git add -N), as fresh-install.sh does for a
      # clone, so `deploy` still builds them.
      if [ ! -e "$repo/.git" ] && [ -f "$repo/flake.nix" ]; then
        # One left behind by a run that was stopped (this one holds the lock).
        rm -rf "$state"/adopt.*
        adopt=$(mktemp -d "$state/adopt.XXXXXX")
        if GIT_TERMINAL_PROMPT=0 timeout 60 git clone --quiet --no-checkout https://github.com/hellenast/succubi-os "$adopt/clone" 2> /dev/null; then
          base=$(cat "$state/deployed" 2> /dev/null || true)
          if [ -z "$base" ] || ! git -C "$adopt/clone" cat-file -e "$base^{commit}" 2> /dev/null; then
            base=origin/HEAD
          fi
          mv "$adopt/clone/.git" "$repo/.git"
          git -C "$repo" reset --quiet "$base"
          # Only paths that exist: one git can't match fails the lot.
          tracked=('*.nix')
          for entry in flake.lock modules hosts secrets; do
            if [ -e "$repo/$entry" ]; then tracked+=("$entry"); fi
          done
          git -C "$repo" add -N -- "''${tracked[@]}" 2> /dev/null || true
        fi
        rm -rf "$adopt"
      fi

      if [ ! -e "$repo/.git" ]; then
        problem=no-repo
      elif ! GIT_TERMINAL_PROMPT=0 timeout 30 git -C "$repo" fetch --quiet origin 2> /dev/null; then
        problem=offline
      fi

      # deploy-from-bar holds this lock while it runs; the bar shows it.
      # Checked after the fetch, which can take a while, so what's
      # written is still true.
      deploying=false
      if [ -e "$state/deploy.lock" ] && ! flock -n "$state/deploy.lock" true; then
        deploying=true
      fi

      status=$(jq -cn --argjson deploying "$deploying" '{count: 0, commits: [], deploying: $deploying, dirty: false}')

      # A machine just installed runs its core only, and its first deploy
      # brings the rest (installer/first-boot.nix): how many modules that
      # is, for the bar to say so. 0 on every system since.
      setup=0
      if [ -e /run/current-system/etc/succubios/setup-pending ]; then
        setup=$(grep -c . /run/current-system/etc/succubios/setup-pending || true)
      fi
      if [ -e "$repo/.git" ]; then
        # "<commit>" or, built with uncommitted changes, "<commit>-dirty".
        running=$(/run/current-system/sw/bin/nixos-version --configuration-revision 2> /dev/null || true)
        dirty=false
        case "$running" in
          *-dirty) dirty=true; running=''${running%-dirty} ;;
        esac
        if [ -z "$running" ] || ! git -C "$repo" cat-file -e "$running^{commit}" 2> /dev/null; then
          # A system from before the revision was recorded: what the old
          # deploy wrote down, else the checkout.
          running=$(cat "$state/deployed" 2> /dev/null || true)
          if [ -z "$running" ] || ! git -C "$repo" cat-file -e "$running^{commit}" 2> /dev/null; then
            running=$(git -C "$repo" rev-parse HEAD)
          fi
        fi

        # After a rewrite on GitHub (system/nix.nix's succubi-pull), the
        # running commit is no longer in the history, and every commit
        # since the rewrite's start would count as not deployed, even the
        # ones only reworded. A rewrite that only rewords keeps each
        # commit's files (its tree), so the commit in the current history
        # with the running one's tree stands in for it.
        if ! git -C "$repo" merge-base --is-ancestor "$running" HEAD 2> /dev/null; then
          tree=$(git -C "$repo" rev-parse "$running^{tree}")
          # `|| true`: stopping at the match can cut git log off while
          # it's still writing (a long history), which isn't a failure.
          same=$(git -C "$repo" log --all --format='%H %T' | while read -r commit t; do
            if [ "$t" = "$tree" ] && git -C "$repo" merge-base --is-ancestor "$commit" HEAD; then echo "$commit"; break; fi
          done || true)
          [ -z "$same" ] || running=$same
        fi

        refs=(HEAD)
        if upstream=$(git -C "$repo" rev-parse --verify --quiet '@{upstream}'); then
          refs+=("$upstream")
        fi
        count=$(git -C "$repo" rev-list --count "^$running" "''${refs[@]}")
        status=$(git -C "$repo" log --format='%h %s' -n 10 "^$running" "''${refs[@]}" \
          | jq -R . | jq -cs --argjson count "$count" --argjson deploying "$deploying" --argjson dirty "$dirty" \
            '{count: $count, commits: ., deploying: $deploying, dirty: $dirty}')
      fi

      # Wallpaper changes waiting on Proton Drive (drive-sync --check,
      # system/backup.nix): the bar counts them with the commits, and its
      # Deploy button brings them down even when there's no commit. An
      # empty plan where the command doesn't exist or the Drive can't be
      # reached.
      drive='{"added": [], "changed": [], "removed": []}'
      if [ -x /run/current-system/sw/bin/drive-sync ]; then
        plan=$(timeout 60 /run/current-system/sw/bin/drive-sync --check 2> /dev/null || true)
        if echo "$plan" | jq -e 'has("added")' > /dev/null 2>&1; then
          drive=$plan
        fi
      fi
      status=$(echo "$status" | jq -c --argjson d "$drive" --argjson setup "$setup" --arg problem "$problem" \
        '. + {drive: $d, setup: $setup} + (if $problem == "" then {} else {problem: $problem} end)')

      # Written in place, and only when it changed: the bar watches the file.
      if [ "$(cat "$state/status.json" 2> /dev/null)" != "$status" ]; then
        echo "$status" > "$state/status.json"
      fi
    '';
  };

  # `deploy-from-bar`: what the bar popout's Deploy button runs, and, with
  # --rebuild, the settings window's (home/caelestia-settings). With only
  # Drive changes (wallpapers) waiting, just drive-sync, unless it's
  # --rebuild. Otherwise `succubi-pull` (git pull, rewrites on GitHub
  # included), then
  # `deploy`, which asks for the password through polkit's dialog, since
  # there's no terminal. With --setup, as a new machine's first login runs
  # it (installer/first-boot.nix): the rebuild that brings the modules the
  # install left for later, without the pull, which is no part of an
  # install. Says how it went in a notification, sent as
  # SuccubiOS with the system's logo (system/branding.nix); the output goes
  # to the journal (journalctl --user -t deploy-from-bar). Started by the
  # shell itself rather than as a systemd unit, so it's inside the graphical
  # session and polkit knows which agent should ask.
  deployFromBar = pkgs.writeShellApplication {
    name = "deploy-from-bar";
    runtimeInputs = [ deploy succubiUpdates succubiPull pkgs.git pkgs.jq pkgs.libnotify pkgs.util-linux pkgs.coreutils config.systemd.package ];
    text = ''
      ${repoDir.find}
      ${repoDir.name}
      state="${updatesState}"
      mkdir -p "$state"
      exec > >(systemd-cat -t deploy-from-bar) 2>&1

      rebuild=0 setup=0
      case "''${1-}" in
        --rebuild) rebuild=1 ;;
        --setup) rebuild=1 setup=1 ;;
      esac

      exec 9> "$state/deploy.lock"
      if ! flock -n 9; then
        echo "Already deploying."
        exit 0
      fi
      # The deploying field, set in the status file in place (quick, unlike
      # the full recount).
      mark() {
        if [ -f "$state/status.json" ] && status=$(jq -c --argjson d "$1" '.deploying = $d' "$state/status.json" 2> /dev/null); then
          echo "$status" > "$state/status.json"
        fi
      }
      # At the end: the lock released, then the full recount (about 8
      # seconds), which no longer sees the lock and writes the new list
      # and "not deploying" together. Until then the bar keeps saying
      # "Deploying...", with its buttons off, so they never come back
      # over the old list. When it went well, this runs before the
      # notification, so the icon is already clean when it says so; when
      # it didn't, on the way out.
      finish() {
        trap - EXIT
        exec 9>&-
        timeout 3m succubi-updates || mark false
      }
      trap finish EXIT

      # The bar says "Deploying..." right away: just that one field in the
      # status file, not a full recount, which fetches from GitHub and
      # lists the Proton Drive wallpapers (about 8 seconds). Written in
      # place, as succubi-updates does, since the bar watches the file. What
      # follows acts on the count the popout showed when Deploy was
      # clicked; the recount at the end (finish, above) brings it up to
      # date.
      mark true

      # Only Drive files waiting (no commit to deploy): no rebuild and no
      # password, just drive-sync. Not with --rebuild: the settings
      # window's Deploy, after a change saved in ~/succubi-os that no count
      # shows (succubi-settings, system/settings.nix).
      if [ "$rebuild" -eq 0 ] \
        && [ "$(jq -r '.count // 0' "$state/status.json" 2> /dev/null)" = 0 ] \
        && [ "$(jq -r '.dirty // false' "$state/status.json" 2> /dev/null)" = false ] \
        && [ -x /run/current-system/sw/bin/drive-sync ]; then
        rc=0
        out=$(timeout 15m /run/current-system/sw/bin/drive-sync 2>&1) || rc=$?
        if [ "$rc" -eq 0 ]; then
          echo "$out"
          finish
          notify-send -a SuccubiOS -i succubus "Synced from Proton Drive" "$out"
          exit 0
        fi
        # Out of time: it ends here, rather than going on to a rebuild
        # and a password prompt for what was a wallpaper sync.
        if [ "$rc" -eq 124 ]; then
          echo "$out"
          echo "drive-sync was stopped after 15 minutes."
          finish
          notify-send -a SuccubiOS -i succubus -u critical "Proton Drive sync stopped" "It was still going after 15 minutes. Deploy again to carry on."
          exit 1
        fi
      fi

      # Nothing to pull into a ~/succubi-os without .git (deploy, above).
      if [ "$setup" -eq 0 ] && [ -e "$repo/.git" ]; then
        if ! out=$(succubi-pull "$repo" 2>&1); then
          echo "$out"
          notify-send -a SuccubiOS -i succubus -u critical "Deploy: git pull failed" "$out"
          exit 1
        fi
        echo "$out"
      fi

      if DEPLOY_FROM_BAR=1 deploy switch < /dev/null; then
        finish
        if [ "$setup" -eq 1 ]; then
          notify-send -a SuccubiOS -i succubus "The install is finished" "Everything this machine was set up with is here now."
        else
          notify-send -a SuccubiOS -i succubus "Deployed" "This machine runs the latest $where."
        fi
      elif [ "$setup" -eq 1 ]; then
        # Its caller tries again by itself, and says so when it gives up.
        echo "The deploy that finishes the install failed."
        exit 1
      else
        notify-send -a SuccubiOS -i succubus -u critical "Deploy failed or cancelled" "journalctl --user -t deploy-from-bar shows why."
        exit 1
      fi
    '';
  };
in
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # The scripts above, for their tests to get at (tests/scripts.nix).
  system.build.deployTools = { inherit deploy deploySystem succubiUpdates succubiPull deployFromBar; };
  nixpkgs.config.allowUnfree = true;

  # Room for 256 MiB of downloads waiting to be unpacked into the store,
  # instead of the default 64: with a big flake update, fetching gets ahead
  # of unpacking, and at 64 Nix pauses with "download buffer is full".
  nix.settings.download-buffer-size = 256 * 1024 * 1024;

  # Builds wait for everything else: the daemon and every compiler it
  # starts get the CPU only when nothing else wants it, and the disk after
  # everyone else. A deploy that rebuilds quickshell or a kernel module
  # then takes a little longer instead of making games stutter and the
  # desktop lag while it runs.
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  # Builds unpack and compile in /nix/var/nix/builds, on the disk, rather
  # than in /tmp: outside lowMemory /tmp is in RAM (base.nix), and a big
  # build there would take gigabytes of it, or fail when the tmpfs fills
  # up. Not /var/tmp: Nix refuses a world-writable build directory. This
  # one is root's, and Nix creates it itself.
  nix.settings.build-dir = "/nix/var/nix/builds";

  # No nix-channel: everything here comes from the flake. `nixpkgs` in
  # `nix shell nixpkgs#...` and `<nixpkgs>` in NIX_PATH both point at the
  # flake's own nixpkgs (set by lib.nixosSystem), so leaving the channel
  # out drops a second, unpinned nixpkgs nobody updates.
  nix.channel.enable = false;
  # What's left of channels from before that (or from the installer): with
  # them still there, every deploy warns that they exist while channels are
  # disabled (nixpkgs' no-nix-channel check), and Nix may still read them
  # when NIX_PATH is unset (NixOS/nix#9574). Removed at boot and on each
  # switch; the channel generations go with them, so the store can drop
  # their nixpkgs.
  systemd.tmpfiles.rules = [
    "R /root/.nix-defexpr/channels"
    "R /nix/var/nix/profiles/per-user/root/channels"
    "R /nix/var/nix/profiles/per-user/root/channels-*-link"
    "R /home/${username}/.nix-defexpr/channels"
    "R /home/${username}/.nix-defexpr/channels_root"
  ];

  # Every system and home-manager generation keeps its whole closure in the
  # store until something collects it, and frequent flake updates pile them
  # up fast. A daily sweep keeps a week of generations — enough to roll back
  # a bad rebuild from a few days ago.
  nix.gc = {
    automatic = true;
    dates = "daily";
    options = "--delete-older-than 7d";
  };

  # The store holds many identical files (the same library or licence text
  # in package after package, every version of a package that barely
  # changed). Once a week this replaces the duplicates with links to one
  # copy, which typically gives back a quarter of the store's size and
  # costs nothing afterwards. As a weekly pass rather than
  # `auto-optimise-store`, which does the same after each build and makes
  # every build a little slower for it.
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  # Lets prebuilt, dynamically linked binaries (downloaded tools, npm
  # packages with native bits, ...) find a loader and common libraries
  # instead of failing with "No such file or directory".
  programs.nix-ld.enable = true;

  # Lets this machine build and run 64-bit ARM software, through QEMU: the
  # Raspberry Pi is too small to build its own system, so it's built here
  # and copied over (docs/raspberry-pi.md). Almost everything comes
  # prebuilt from the cache; only what's specific to the Pi runs emulated.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # deploy-system too: deploy-laptops (system/ssh.nix) runs the one in the
  # system it has just copied over.
  environment.systemPackages = [ deploy deploySystem succubiUpdates succubiPull deployFromBar deployPolkitAction restartShell ];

  # pkexec is how `deploy` becomes root without a terminal (above), and
  # NixOS only makes it setuid when asked. Nothing here did: it was there
  # on the machines with gaming/steam.nix, whose GameMode asks for it, and
  # on no other. A new machine's first deploy, which runs on the core
  # system (installer/first-boot.nix), stopped at "pkexec: No such file".
  security.polkit.enable = true;
  security.polkit.enablePkexecWrapper = true;

  systemd.user.services.succubi-updates = {
    description = "Count the ~/succubi-os commits not deployed on this machine";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${succubiUpdates}/bin/succubi-updates";
      # A oneshot has no start limit by default, and deploy waits for
      # this one.
      TimeoutStartSec = "3min";
    };
  };
  systemd.user.timers.succubi-updates = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "1min";
      OnUnitActiveSec = "2h";
    };
  };
}
