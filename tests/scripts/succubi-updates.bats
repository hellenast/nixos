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
