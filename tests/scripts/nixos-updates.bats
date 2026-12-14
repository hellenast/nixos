#!/usr/bin/env bats
# `nixos-updates` (modules/system/nix.nix): what the bar's icon counts.

load helpers

setup() {
    common_setup
    origin_and_clone
    repo=$HOME/nixos
    status_file=$XDG_STATE_HOME/nixos-updates/status.json
    # The commit the running system says it was built from.
    stub nixos-version 'cat "$T/running" 2>/dev/null' "$SYS"
    running HEAD
    updates=$(testable "$TOOL_UPDATES")
}

running() { git -C "$repo" rev-parse "$1" >"$T/running"; }
field() { jq -r "$1" "$status_file"; }

@test "nixos-updates: nothing to deploy" {
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(cat "$status_file")" = '{"count":0,"commits":[],"deploying":false,"dirty":false,"drive":{"added":[],"changed":[],"removed":[]}}' ]
}

@test "nixos-updates: local commits since the running system, newest first" {
    commit "$repo" second
    commit "$repo" third
    run "$updates"
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits[0]') == *" third" ]]
    [[ $(field '.commits[1]') == *" second" ]]
}

@test "nixos-updates: commits on GitHub not pulled yet count too" {
    other_clone
    commit "$T/other" from-elsewhere
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" local-one other-file
    run "$updates"
    [ "$(field .count)" = 2 ]
    [[ $(field '.commits | join("|")') == *from-elsewhere* ]]
    [[ $(field '.commits | join("|")') == *local-one* ]]
}

@test "nixos-updates: only the ten newest subjects are listed" {
    for n in $(seq 12); do commit "$repo" "commit-$n"; done
    run "$updates"
    [ "$(field .count)" = 12 ]
    [ "$(field '.commits | length')" = 10 ]
}

@test "nixos-updates: a system built with uncommitted changes is dirty" {
    echo "$(git -C "$repo" rev-parse HEAD)-dirty" >"$T/running"
    run "$updates"
    [ "$(field .dirty)" = true ]
    [ "$(field .count)" = 0 ]
}

@test "nixos-updates: commits only reworded on GitHub don't count as new" {
    commit "$repo" second
    running HEAD
    git -C "$repo" commit --quiet --amend -m "second, reworded"
    run "$updates"
    [ "$(field .count)" = 0 ]
}

@test "nixos-updates: a system that names no commit falls back to the checkout" {
    : >"$T/running"
    commit "$repo" second
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 0 ]
}

@test "nixos-updates: a ~/nixos without .git has nothing to count" {
    rm -rf "$repo/.git"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field .count)" = 0 ]
}

@test "nixos-updates: says a deploy is running while deploy-from-bar holds its lock" {
    mkdir -p "$XDG_STATE_HOME/nixos-updates"
    exec 7>"$XDG_STATE_HOME/nixos-updates/deploy.lock"
    flock -n 7
    run "$updates"
    [ "$(field .deploying)" = true ]
    exec 7>&-
    run "$updates"
    [ "$(field .deploying)" = false ]
}

@test "nixos-updates: the wallpapers waiting on Proton Drive" {
    stub drive-sync 'echo "{\"added\": [\"a/b.png\"], \"changed\": [], \"removed\": [\"c.png\"]}"' "$SYS"
    run "$updates"
    [ "$(field '.drive.added[0]')" = a/b.png ]
    [ "$(field '.drive.removed[0]')" = c.png ]
}

@test "nixos-updates: a Drive that can't be reached counts as nothing waiting" {
    stub drive-sync 'echo "error: no network"; exit 1' "$SYS"
    run "$updates"
    [ "$status" -eq 0 ]
    [ "$(field '.drive.added | length')" = 0 ]
}

@test "nixos-updates: the status file is only written when it changed" {
    run "$updates"
    touch -d '1 hour ago' "$status_file"
    before=$(stat -c %Y "$status_file")
    run "$updates"
    [ "$(stat -c %Y "$status_file")" = "$before" ]
    commit "$repo" second
    run "$updates"
    [ "$(stat -c %Y "$status_file")" != "$before" ]
}
