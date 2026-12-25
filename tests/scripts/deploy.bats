#!/usr/bin/env bats
# `deploy` (modules/system/nix.nix), with stand-ins for nix, the password
# prompt and the root half: nothing is built and nothing is switched.

load helpers

setup() {
    common_setup
    repo=$HOME/succubi-os
    mkdir -p "$repo"
    echo '{ }' >"$repo/flake.nix"
    echo '{"version": 1}' >"$repo/flake.lock"
    export FAKE_OUT=$T/new-system
    mkdir "$FAKE_OUT"

    # nix: notes its arguments and, for a build from a copy, the copy's
    # files. NIX_HOOK runs "during the build" ($src is the copy);
    # NIX_FAIL fails it.
    stub nix '
        printf "%s\n" "$*" >>"$LOG/nix"
        src=""
        for a in "$@"; do case "$a" in path:*"#"*) src=${a#path:}; src=${src%%#*} ;; esac; done
        if [ -n "$src" ]; then (cd "$src" && find . -type f | sort) >"$LOG/src-files"; fi
        if [ -n "${NIX_HOOK:-}" ]; then eval "$NIX_HOOK"; fi
        if [ -n "${NIX_FAIL:-}" ]; then echo "error: build failed" >&2; exit 1; fi
        case " $* " in *" --dry-run "*) ;; *) echo "$FAKE_OUT" ;; esac'
    # pkexec: the password dialog and the root half behind it.
    stub pkexec '
        printf "%s\n" "$*" >>"$LOG/pkexec"
        if [ -n "${PKEXEC_REFUSE:-}" ]; then exit 126; fi
        echo ready
        if IFS= read -r path; then echo "$path" >"$LOG/switched-to"; fi'
    stub nvd 'echo "nvd $*" >>"$LOG/calls"'
    stub systemctl 'echo "systemctl $*" >>"$LOG/calls"'
    stub restart-shell 'echo restart-shell >>"$LOG/calls"'
    deploy=$(testable "$TOOL_DEPLOY")
}

in_git() {
    git init --quiet "$repo"
    git -C "$repo" add .
    git -C "$repo" commit --quiet -m first
}

@test "deploy: an unknown action is refused" {
    run "$deploy" sideways
    [ "$status" -eq 2 ]
    [[ $output == *"unknown action"* ]]
    [ ! -e "$LOG/nix" ]
}

@test "deploy: --help" {
    run "$deploy" --help
    [ "$status" -eq 0 ]
    [[ $output == *"Usage: deploy"* ]]
}

@test "deploy: no ~/succubi-os/flake.nix" {
    rm "$repo/flake.nix"
    run "$deploy"
    [ "$status" -eq 1 ]
    [[ $output == *"flake.nix not found"* ]]
}

@test "deploy: a git checkout is built as git has it, and the built system goes to the root half" {
    in_git
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "git+file://$repo#nixosConfigurations\..*\.config\.system\.build\.toplevel" "$LOG/nix"
    [ "$(cat "$LOG/switched-to")" = "$FAKE_OUT" ]
    grep -q "deploy-system switch" "$LOG/pkexec"
}

@test "deploy: the action reaches the root half" {
    in_git
    run "$deploy" boot </dev/null
    [ "$status" -eq 0 ]
    grep -q "deploy-system boot" "$LOG/pkexec"
}

@test "deploy: files git hasn't been told about are named" {
    in_git
    mkdir "$repo/modules"
    echo '{ }' >"$repo/modules/new.nix"
    run "$deploy" dry-build
    [ "$status" -eq 0 ]
    [[ $output == *"not in git, so left out of the build"* ]]
    [[ $output == *"modules/new.nix"* ]]
}

@test "deploy: a .git that git can't read stops it before anything is built" {
    mkdir "$repo/.git"
    run "$deploy" switch </dev/null
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/nix" ]
    [ ! -e "$LOG/pkexec" ]
}

@test "deploy: no password, nothing built" {
    in_git
    PKEXEC_REFUSE=1 run "$deploy" switch </dev/null
    [ "$status" -eq 1 ]
    [[ $output == *"no password given, so nothing was built"* ]]
    [ ! -e "$LOG/nix" ]
}

@test "deploy: a failed build switches nothing" {
    in_git
    NIX_FAIL=1 run "$deploy" switch </dev/null
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/switched-to" ]
    ! grep -q succubi-updates "$LOG/calls" 2>/dev/null
}

@test "deploy: dry-build asks for no password and switches nothing" {
    in_git
    run "$deploy" dry-build
    [ "$status" -eq 0 ]
    grep -q -- "--dry-run" "$LOG/nix"
    [ ! -e "$LOG/pkexec" ]
}

@test "deploy: afterwards, what changed is listed, the bar restarts and the count runs" {
    in_git
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "^nvd diff $FAKE_RUN/current-system $FAKE_OUT" "$LOG/calls"
    grep -q "^restart-shell" "$LOG/calls"
    grep -q "^systemctl --user start succubi-updates.service" "$LOG/calls"
}

@test "deploy: from the bar, it leaves the count to deploy-from-bar" {
    in_git
    DEPLOY_FROM_BAR=1 run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    ! grep -q succubi-updates "$LOG/calls"
}

# --- Started by the bar: how far it has got, for the bar to show ---

# A build as Nix reports one without a terminal: what it's going to do,
# then a line for each package as it starts. Half of them, a pause as
# long as a big download, the progress file as it is then kept in
# $LOG/progress-during, and the rest. NIX_FAIL fails it at the end.
noisy_nix() {
    stub nix '
        printf "%s\n" "$*" >>"$LOG/nix"
        q=$(printf "\047")
        {
            echo "these 2 derivations will be built:"
            echo "  /nix/store/aaaa-unit-example.service.drv"
            echo "  /nix/store/bbbb-nixos-system-desk-26.11.drv"
            echo "these 3 paths will be fetched (1.5 GiB download, 4.0 GiB unpacked):"
            echo "  /nix/store/cccc-firefox-140.0"
            echo "  /nix/store/dddd-glibc-2.44-57"
            echo "  /nix/store/eeee-steam-1.0.0.85"
            echo "copying path ${q}/nix/store/cccc-firefox-140.0${q} from ${q}https://cache.nixos.org${q}..."
            echo "copying path ${q}/nix/store/dddd-glibc-2.44-57${q} from ${q}https://cache.nixos.org${q}..."
        } >&2
        sleep 1.5
        cp "$DEPLOY_PROGRESS" "$LOG/progress-during"
        {
            echo "copying path ${q}/nix/store/eeee-steam-1.0.0.85${q} from ${q}https://cache.nixos.org${q}..."
            echo "building ${q}/nix/store/aaaa-unit-example.service.drv${q}..."
            echo "this derivation will be built:"
            echo "  /nix/store/ffff-late.drv"
            echo "this path will be fetched (12.5 KiB download, 46.9 KiB unpacked):"
            echo "  /nix/store/gggg-cowsay-3.8.4"
            echo "copying path ${q}/nix/store/gggg-cowsay-3.8.4${q} from ${q}https://cache.nixos.org${q}..."
            echo "building ${q}/nix/store/bbbb-nixos-system-desk-26.11.drv${q}..."
        } >&2
        if [ -n "${NIX_FAIL:-}" ]; then echo "error: build failed" >&2; exit 1; fi
        echo "$FAKE_OUT"'
}

@test "deploy: started by the bar, it says how far the build has got, then that it's switching" {
    in_git
    noisy_nix
    # The root half, which also keeps what the bar was told when the
    # built system reached it.
    stub pkexec '
        echo ready
        if IFS= read -r path; then
            echo "$path" >"$LOG/switched-to"
            cp "$DEPLOY_PROGRESS" "$LOG/progress-at-switch"
        fi'
    DEPLOY_FROM_BAR=1 DEPLOY_PROGRESS=$T/progress.json run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    # During the long download: the two that had started, of the five
    # announced, the last one's name, and the size Nix gave.
    [ "$(cat "$LOG/progress-during")" = '{"step":"fetching","done":2,"total":5,"current":"glibc-2.44-57","download":"1.5 GiB"}' ]
    [ "$(cat "$LOG/progress-at-switch")" = '{"step":"switching"}' ]
    [ "$(cat "$T/progress.json")" = '{"step":"finishing"}' ]
    # What was built still reaches the root half, alone: none of what Nix
    # said on the way is taken for the system's path.
    [ "$(cat "$LOG/switched-to")" = "$FAKE_OUT" ]
    # And what Nix said still goes where it went (the journal).
    [[ $output == *"these 3 paths will be fetched (1.5 GiB download, 4.0 GiB unpacked):"* ]]
    [[ $output == *"copying path '/nix/store/eeee-steam-1.0.0.85' from 'https://cache.nixos.org'..."* ]]
}

@test "deploy: started by the bar, a build that fails still stops it, at what it had got to" {
    in_git
    noisy_nix
    NIX_FAIL=1 DEPLOY_FROM_BAR=1 DEPLOY_PROGRESS=$T/progress.json run "$deploy" switch </dev/null
    [ "$status" -ne 0 ]
    [ ! -e "$LOG/switched-to" ]
    [[ $output == *"error: build failed"* ]]
    # Everything that started, of everything announced, the second
    # announcement (one of each) included; the size is the bigger one's.
    [ "$(cat "$T/progress.json")" = '{"step":"fetching","done":6,"total":7,"current":"nixos-system-desk-26.11","download":"1.5 GiB"}' ]
}

@test "deploy: started by the bar, a build with nothing to fetch says only that it's getting ready" {
    in_git
    stub pkexec '
        echo ready
        if IFS= read -r path; then cp "$DEPLOY_PROGRESS" "$LOG/progress-at-switch"; fi'
    NIX_HOOK='case " $* " in *" build "*) cp "$DEPLOY_PROGRESS" "$LOG/progress-during" ;; esac' \
        DEPLOY_FROM_BAR=1 DEPLOY_PROGRESS=$T/progress.json run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [ "$(cat "$LOG/progress-during")" = '{"step":"preparing"}' ]
    [ "$(cat "$LOG/progress-at-switch")" = '{"step":"switching"}' ]
}

@test "deploy: in a terminal, or started by anything else, it writes no progress" {
    in_git
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [ -z "$(find "$T" "$HOME" -name 'progress*.json')" ]
}

@test "deploy: the wallpapers are synced after a switch, not after 'boot'" {
    in_git
    stub drive-sync 'echo "drive-sync $*" >>"$LOG/calls"' "$SYS"
    run "$deploy" boot </dev/null
    [ "$status" -eq 0 ]
    ! grep -q -e drive-sync -e restart-shell "$LOG/calls"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "^drive-sync" "$LOG/calls"
}

@test "deploy: a failing wallpaper sync doesn't fail the deploy" {
    in_git
    stub drive-sync 'exit 1' "$SYS"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "succubi-updates.service" "$LOG/calls"
}

# --- a ~/succubi-os without .git: built from a copy -----------------------

@test "deploy without .git: built from a copy, without ignored files and age keys" {
    echo secret-stuff >"$repo/ignored.txt"
    echo ignored.txt >"$repo/.gitignore"
    fake_key >"$repo/key.txt"
    echo "export SOPS_AGE_KEY=$(fake_key)" >"$repo/.envrc"
    mkdir -p "$repo/tests/secrets"
    fake_key >"$repo/tests/secrets/test-age-key.txt"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "^build .*path:.*/src#nixosConfigurations" "$LOG/nix"
    [[ $output == *"key.txt holds an age key, so it's left out of the build"* ]]
    [[ $output == *".envrc holds an age key"* ]]
    [ "$(cat "$LOG/src-files")" = "./.gitignore
./flake.lock
./flake.nix
./tests/secrets/test-age-key.txt" ]
    # ~/succubi-os itself is untouched.
    [ -e "$repo/key.txt" ] && [ -e "$repo/.envrc" ] && [ -e "$repo/ignored.txt" ]
}

@test "deploy without .git: a flake.lock the build updated is saved, with the mode it had" {
    chmod 600 "$repo/flake.lock"
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output == *"flake.lock updated"* ]]
    [ "$(cat "$repo/flake.lock")" = '{"version": 2}' ]
    [ "$(stat -c %a "$repo/flake.lock")" = 600 ]
    [ -z "$(find "$repo" -name '.flake.lock.deploy.*')" ]
}

@test "deploy without .git: an unchanged flake.lock isn't rewritten" {
    before=$(stat -c %i "$repo/flake.lock")
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output != *"flake.lock updated"* ]]
    [ "$(stat -c %i "$repo/flake.lock")" = "$before" ]
}

@test "deploy without .git: dry-build leaves flake.lock alone" {
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" dry-build
    [ "$status" -eq 0 ]
    [ "$(cat "$repo/flake.lock")" = '{"version": 1}' ]
}

@test "deploy without .git: a failed build leaves flake.lock alone" {
    NIX_FAIL=1 NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" switch </dev/null
    [ "$status" -ne 0 ]
    [ "$(cat "$repo/flake.lock")" = '{"version": 1}' ]
    [ -z "$(find "$repo" -name '.flake.lock.deploy.*')" ]
}

@test "deploy without .git: a flake.lock changed in ~/succubi-os during the build wins" {
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"; echo "{\"version\": 3}" >"$HOME/succubi-os/flake.lock"' \
        run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output == *"changed during the build"* ]]
    [ "$(cat "$repo/flake.lock")" = '{"version": 3}' ]
    [ -z "$(find "$repo" -name '.flake.lock.deploy.*')" ]
}

@test "deploy without .git: a symlinked flake.lock is updated where it really is" {
    mkdir "$T/elsewhere"
    mv "$repo/flake.lock" "$T/elsewhere/flake.lock"
    ln -s "$T/elsewhere/flake.lock" "$repo/flake.lock"
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [ -L "$repo/flake.lock" ]
    [ "$(cat "$T/elsewhere/flake.lock")" = '{"version": 2}' ]
}

@test "deploy without .git: a killed deploy's leftover goes after a day, and is never built" {
    touch "$repo/.flake.lock.deploy.fresh1"
    touch -d '2 days ago' "$repo/.flake.lock.deploy.old111"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [ -e "$repo/.flake.lock.deploy.fresh1" ]
    [ ! -e "$repo/.flake.lock.deploy.old111" ]
    ! grep -q 'flake.lock.deploy' "$LOG/src-files"
}

@test "deploy: refuses to run as root" {
    stub id 'echo 0'
    run "$deploy" switch </dev/null
    [ "$status" -eq 1 ]
    [[ $output == *"run it as your own user; it asks for the password itself."* ]]
    [ ! -e "$LOG/nix" ]
}

@test "deploy: in a terminal, the password is sudo's to ask" {
    in_git
    stub sudo '
        printf "%s\n" "$*" >>"$LOG/sudo"
        echo ready
        if IFS= read -r path; then echo "$path" >"$LOG/switched-to"; fi'
    # script gives it a terminal to be on.
    run script -qec "$deploy switch" /dev/null
    [ "$status" -eq 0 ]
    grep -q "deploy-system switch" "$LOG/sudo"
    [ ! -e "$LOG/pkexec" ]
    [ "$(cat "$LOG/switched-to")" = "$FAKE_OUT" ]
}

@test "deploy without .git: an updated flake.lock that can't be saved is said, and the deploy goes on" {
    stub mktemp 'case "$*" in *.flake.lock.deploy.*) exit 1 ;; esac; exec '"$(command -v mktemp)"' "$@"'
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output == *"couldn't save the updated flake.lock in $repo."* ]]
    [ "$(cat "$repo/flake.lock")" = '{"version": 1}' ]
    [ "$(cat "$LOG/switched-to")" = "$FAKE_OUT" ]
}

@test "deploy without .git: an updated flake.lock that can't be put in place leaves the old one" {
    stub mv 'case "$*" in *.flake.lock.deploy.*) exit 1 ;; esac; exec '"$(command -v mv)"' "$@"'
    NIX_HOOK='echo "{\"version\": 2}" >"$src/flake.lock"' run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output == *"couldn't save the updated flake.lock in $repo."* ]]
    [ "$(cat "$repo/flake.lock")" = '{"version": 1}' ]
    [ -z "$(find "$repo" -name '.flake.lock.deploy.*')" ]
}

# --- the folder under its old name ----------------------------------

@test "deploy: a machine that still has the repo as ~/nixos builds from there" {
    in_git
    mv "$repo" "$HOME/nixos"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "git+file://$HOME/nixos#nixosConfigurations\." "$LOG/nix"
    run "$deploy" --help
    [[ $output == *"from ~/nixos and switches"* ]]
}

@test "deploy: with both folders, ~/succubi-os is the one" {
    in_git
    mkdir "$HOME/nixos"
    echo '{ }' >"$HOME/nixos/flake.nix"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "git+file://$repo#nixosConfigurations\." "$LOG/nix"
    run "$deploy" --help
    [[ $output == *"from ~/succubi-os and switches"* ]]
}

@test "deploy: no folder at all: it's ~/.succubi-os that's said to be missing" {
    rm -r "$repo"
    run "$deploy"
    [ "$status" -eq 1 ]
    [[ $output == *"$HOME/.succubi-os/flake.nix not found"* ]]
}

# --- a config repo: the machine's own, with the OS as a flake input ----

@test "deploy: ~/.succubi-os, the machine's config repo, comes before the old folders" {
    rm -r "$repo"
    origin_and_clone
    config_repo
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    grep -q "^build --no-link --print-out-paths --option warn-dirty false git+file://$config#nixosConfigurations\." "$LOG/nix"
    # The system names its own commit: nothing to write down.
    [ ! -e "$XDG_STATE_HOME/succubi-updates/deployed" ]
    run "$deploy" --help
    [[ $output == *"from ~/.succubi-os and switches"* ]]
}

@test "deploy: where the OS is worked on, it's built from that checkout" {
    rm -r "$repo"
    origin_and_clone
    config_repo
    os_checkout "$deploy" "$repo"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    [[ $output == *"deploy: SuccubiOS as it is in $repo, not the commit flake.lock pins."* ]]
    grep -q -- "--override-input succubi-os git+file://$repo git+file://$config#nixosConfigurations\." "$LOG/nix"
    # Nix gives the system no config commit to name then: written down.
    [ "$(cat "$XDG_STATE_HOME/succubi-updates/deployed")" = "$(git -C "$config" rev-parse HEAD)" ]
    echo '{ } # changed' >"$config/flake.nix"
    run "$deploy" switch </dev/null
    [ "$(cat "$XDG_STATE_HOME/succubi-updates/deployed")" = "$(git -C "$config" rev-parse HEAD)-dirty" ]
    : >"$LOG/nix"
    run "$deploy" dry-build
    grep -q -- "--dry-run .*--override-input succubi-os git+file://$repo git+file://$config#" "$LOG/nix"
}

@test "deploy: a checkout of the OS means nothing to a machine in the OS's own repo, or with none there" {
    in_git
    os_checkout "$deploy" "$repo"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    ! grep -q -- --override-input "$LOG/nix"
    rm -r "$repo"
    origin_and_clone
    config_repo
    os_checkout "$deploy" "$T/nowhere"
    : >"$LOG/nix"
    run "$deploy" switch </dev/null
    [ "$status" -eq 0 ]
    ! grep -q -- --override-input "$LOG/nix"
}
