#!/usr/bin/env bats
# `succubi-updates` (modules/system/nix.nix): what the bar's icon counts.

load helpers

setup() {
    common_setup
    origin_and_clone
    repo=$HOME/succubi-os
    status_file=$XDG_STATE_HOME/succubi-updates/status.json
    # The commit the running system says it was built from.
    stub nixos-version 'cat "$T/running" 2>/dev/null' "$SYS"
    running HEAD
    updates=$(testable "$TOOL_UPDATES")
}

running() { git -C "$repo" rev-parse "$1" >"$T/running"; }
field() { jq -r "$1" "$status_file"; }

@test "succubi-updates: nothing to deploy" {
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(cat "$status_file")" = '{"count":0,"commits":[],"deploying":false,"dirty":false,"drive":{"added":[],"changed":[],"removed":[]},"setup":0}' ]
}

@test "succubi-updates: a machine running its core only says how many modules are still to come" {
    mkdir -p "$FAKE_RUN/current-system/etc/succubios"
    printf 'apps/steam.nix\ngaming/vr.nix\n' >"$FAKE_RUN/current-system/etc/succubios/setup-pending"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .setup)" = 2 ]
    [ "$(field .count)" = 0 ]
}

@test "succubi-updates: local commits since the running system, newest first" {
    commit "$repo" second
    commit "$repo" third
    run "$updates"
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits[0]') == *" third" ]]
    [[ $(field '.commits[1]') == *" second" ]]
}

@test "succubi-updates: commits on GitHub not pulled yet count too" {
    other_clone
    commit "$T/other" from-elsewhere
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" local-one other-file
    run "$updates"
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits | join("|")') == *from-elsewhere* ]]
    [[ $(field '.commits | join("|")') == *local-one* ]]
}

@test "succubi-updates: only the ten newest subjects are listed" {
    for n in $(seq 12); do commit "$repo" "commit-$n"; done
    run "$updates"
    [ "$(field .count)" = 12 ]
    [ "$(field '.commits | length')" = 10 ]
}

@test "succubi-updates: a system built with uncommitted changes is dirty" {
    echo "$(git -C "$repo" rev-parse HEAD)-dirty" >"$T/running"
    run "$updates"
    [ "$(field .dirty)" = true ]
    [ "$(field .count)" = 0 ]
}

@test "succubi-updates: commits only reworded on GitHub don't count as new" {
    commit "$repo" second
    running HEAD
    git -C "$repo" commit --quiet --amend -m "second, reworded"
    run "$updates"
    [ "$(field .count)" = 0 ]
}

@test "succubi-updates: a system that names no commit falls back to the checkout" {
    : >"$T/running"
    commit "$repo" second
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 0 ]
}

# GitHub, as the script names it, is $T/origin; unreachable without this.
github_is_origin() { git config --global url."$T/origin".insteadOf https://github.com/hellenast/succubi-os; }

@test "succubi-updates: a ~/succubi-os without .git and no GitHub to make it a checkout says so" {
    echo '{ }' >"$repo/flake.nix"
    rm -rf "$repo/.git"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 0 ]
    [ "$(field .problem)" = no-repo ]
    [ ! -e "$repo/.git" ]
    [ -z "$(ls -d "$XDG_STATE_HOME"/succubi-updates/adopt.* 2>/dev/null)" ]
}

@test "succubi-updates: a ~/succubi-os without .git becomes a checkout of GitHub's latest, its files left as they are" {
    github_is_origin
    echo '{ }' >"$repo/flake.nix"
    git -C "$repo" add flake.nix
    git -C "$repo" commit --quiet -m flake
    git -C "$repo" push --quiet 2>/dev/null
    rm -rf "$repo/.git"
    echo changed >>"$repo/file"
    mkdir -p "$repo/hosts/new-box"
    echo '{ }' >"$repo/hosts/new-box/variables.nix"
    : >"$T/running"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .problem)" = null ]
    [ "$(field .count)" = 0 ]
    [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$T/origin" rev-parse main)" ]
    [ "$(git -C "$repo" rev-parse --abbrev-ref '@{upstream}')" = origin/main ]
    # What the install changed shows as changes; new files, as to be added.
    [ "$(git -C "$repo" status --porcelain | sort)" = $' A hosts/new-box/variables.nix\n M file' ]
    [ "$(cat "$repo/file")" = $'first\nchanged' ]
}

@test "succubi-updates: ... at the commit it was installed from, so what came after counts" {
    github_is_origin
    echo '{ }' >"$repo/flake.nix"
    git -C "$repo" add flake.nix
    git -C "$repo" commit --quiet -m flake
    git -C "$repo" push --quiet 2>/dev/null
    mkdir -p "$XDG_STATE_HOME/succubi-updates"
    git -C "$repo" rev-parse HEAD >"$XDG_STATE_HOME/succubi-updates/deployed"
    commit "$repo" newer
    git -C "$repo" push --quiet 2>/dev/null
    git -C "$repo" checkout --quiet HEAD~1 -- file
    rm -rf "$repo/.git"
    : >"$T/running"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 1 ]
    [[ $(field '.commits[0]') == *" newer" ]]
    [ -z "$(git -C "$repo" status --porcelain)" ]
}

@test "succubi-updates: a commit written down that GitHub doesn't have: its latest instead" {
    github_is_origin
    echo '{ }' >"$repo/flake.nix"
    rm -rf "$repo/.git"
    mkdir -p "$XDG_STATE_HOME/succubi-updates"
    echo 0123456789abcdef0123456789abcdef01234567 >"$XDG_STATE_HOME/succubi-updates/deployed"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$T/origin" rev-parse main)" ]
}

@test "succubi-updates: GitHub out of reach: counted against the last fetch, and says so" {
    commit "$repo" local-one
    git -C "$repo" remote set-url origin "$T/nowhere"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .problem)" = offline ]
    [ "$(field .count)" = 1 ]
}

@test "succubi-updates: says a deploy is running while deploy-from-bar holds its lock" {
    mkdir -p "$XDG_STATE_HOME/succubi-updates"
    exec 7>"$XDG_STATE_HOME/succubi-updates/deploy.lock"
    flock -n 7
    run "$updates"
    [ "$(field .deploying)" = true ]
    exec 7>&-
    run "$updates"
    [ "$(field .deploying)" = false ]
}

@test "succubi-updates: the wallpapers waiting on Proton Drive" {
    stub drive-sync 'echo "{\"added\": [\"a/b.png\"], \"changed\": [], \"removed\": [\"c.png\"]}"' "$SYS"
    run "$updates"
    [ "$(field '.drive.added[0]')" = a/b.png ]
    [ "$(field '.drive.removed[0]')" = c.png ]
}

@test "succubi-updates: a Drive that can't be reached counts as nothing waiting" {
    stub drive-sync 'echo "error: no network"; exit 1' "$SYS"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field '.drive.added | length')" = 0 ]
}

@test "succubi-updates: the status file is only written when it changed" {
    run "$updates"
    touch -d '1 hour ago' "$status_file"
    before=$(stat -c %Y "$status_file")
    run "$updates"
    [ "$(stat -c %Y "$status_file")" = "$before" ]
    commit "$repo" second
    run "$updates"
    [ "$(stat -c %Y "$status_file")" != "$before" ]
}

@test "succubi-updates: a machine that still has the repo as ~/nixos is counted there" {
    commit "$repo" second
    mv "$repo" "$HOME/nixos"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 1 ]
}

@test "succubi-updates: with both folders, ~/succubi-os is the one counted" {
    git clone --quiet "$T/origin" "$HOME/nixos" 2>/dev/null
    commit "$HOME/nixos" elsewhere
    run "$updates"
    [ "$(field .count)" = 0 ]
}

# --- a config repo: the machine's own, with the OS as a flake input ----

# ~/.succubi-os pinning SuccubiOS ($T/origin) at its first commit, and a
# system built from both as they are now. ~/succubi-os, cloned from
# $T/origin, is where the OS's later commits are pushed from.
config_setup() {
    config_repo
    os=$repo
    git -C "$config" rev-parse HEAD >"$T/running"
    mkdir -p "$FAKE_RUN/current-system/etc/succubios"
    git -C "$T/origin" rev-parse main >"$FAKE_RUN/current-system/etc/succubios/os-rev"
    mirror=$XDG_STATE_HOME/succubi-updates/os.git
}
os_commit() { commit "$os" "$1"; git -C "$os" push --quiet 2>/dev/null; }

@test "succubi-updates: a config repo: nothing new, in it or in SuccubiOS" {
    config_setup
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(cat "$status_file")" = '{"count":0,"commits":[],"deploying":false,"dirty":false,"drive":{"added":[],"changed":[],"removed":[]},"setup":0}' ]
}

@test "succubi-updates: a config repo: SuccubiOS's commits since the one the system was built with" {
    config_setup
    os_commit second
    os_commit third
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits[0]') == *" third" ]]
    [[ $(field '.commits[1]') == *" second" ]]
    [ "$(field .problem)" = null ]
    # Counted in a copy of the OS repo's history kept for it, which the
    # next check fetches into.
    [ "$(git -C "$mirror" rev-parse HEAD)" = "$(git -C "$T/origin" rev-parse main)" ]
    os_commit fourth
    run "$updates"
    [ "$(field .count)" = 3 ]
    [[ $(field '.commits[0]') == *" fourth" ]]
}

@test "succubi-updates: a config repo: its own commits count too, after SuccubiOS's" {
    config_setup
    os_commit from-the-os
    commit "$config" my-own
    run "$updates"
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits[0]') == *" from-the-os" ]]
    [[ $(field '.commits[1]') == *" my-own" ]]
}

@test "succubi-updates: a config repo: a system that doesn't say which SuccubiOS it has counts from the one pinned" {
    config_setup
    rm "$FAKE_RUN/current-system/etc/succubios/os-rev"
    os_commit second
    run "$updates"
    [ "$(field .count)" = 1 ]
    lock_os "$(git -C "$T/origin" rev-parse main)"
    run "$updates"
    [ "$(field .count)" = 0 ]
}

@test "succubi-updates: a config repo: built with SuccubiOS's uncommitted changes is dirty" {
    config_setup
    echo "$(git -C "$T/origin" rev-parse main)-dirty" >"$FAKE_RUN/current-system/etc/succubios/os-rev"
    os_commit second
    run "$updates"
    [ "$(field .dirty)" = true ]
    [ "$(field .count)" = 1 ]
}

@test "succubi-updates: a config repo: SuccubiOS out of reach says so, then and with a copy from before" {
    config_setup
    jq '.nodes."succubi-os".locked.url = "/nowhere"' "$config/flake.lock" >"$T/lock"
    cp "$T/lock" "$config/flake.lock"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .problem)" = offline ]
    [ "$(field .count)" = 0 ]
    [ ! -e "$mirror" ] && [ ! -e "$mirror.new" ]
    # Reached once, then not: counted against what that check fetched.
    lock_os "$(git -C "$T/origin" rev-parse main)"
    os_commit second
    run "$updates"
    [ "$(field .count)" = 1 ]
    cp "$T/lock" "$config/flake.lock"
    run "$updates"
    [ "$(field .problem)" = offline ]
    [ "$(field .count)" = 1 ]
}

@test "succubi-updates: a config repo without .git: SuccubiOS is counted, and it's left as it is" {
    config_setup
    rm -rf "$config/.git"
    os_commit second
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 1 ]
    [ "$(field .problem)" = null ]
    [ ! -e "$config/.git" ]
}

@test "succubi-updates: a config repo pushed somewhere that can't be reached says so" {
    config_setup
    git -C "$config" remote add origin "$T/nowhere"
    run "$updates"
    [ "$(field .problem)" = offline ]
}

@test "succubi-updates: where the OS is worked on, its commits are counted in the checkout, pushed or not" {
    config_setup
    os_checkout "$updates" "$os"
    commit "$os" not-pushed-yet
    other_clone
    commit "$T/other" from-elsewhere other-file
    git -C "$T/other" push --quiet 2>/dev/null
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits | join("|")') == *not-pushed-yet* ]]
    [[ $(field '.commits | join("|")') == *from-elsewhere* ]]
    [ ! -e "$mirror" ]
}

@test "succubi-updates: a system that names no config commit counts from the one deploy wrote down, dirty or not" {
    config_setup
    : >"$T/running"
    mkdir -p "$XDG_STATE_HOME/succubi-updates"
    git -C "$config" rev-parse HEAD >"$XDG_STATE_HOME/succubi-updates/deployed"
    commit "$config" my-own
    run "$updates"
    [ "$(field .count)" = 1 ]
    [ "$(field .dirty)" = false ]
    echo "$(git -C "$config" rev-parse HEAD)-dirty" >"$XDG_STATE_HOME/succubi-updates/deployed"
    run "$updates"
    [ "$(field .count)" = 0 ]
    [ "$(field .dirty)" = true ]
}
