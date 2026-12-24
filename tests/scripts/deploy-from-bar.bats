#!/usr/bin/env bats
# `deploy-from-bar` (modules/system/nix.nix): the bar's Deploy button.
# deploy, succubi-pull, succubi-updates and the notifications are stand-ins
# that write what happened, in order, to $LOG/order.

load helpers

setup() {
    common_setup
    repo=$HOME/succubi-os
    state=$XDG_STATE_HOME/succubi-updates
    mkdir -p "$repo/.git" "$state"
    echo '{"count":2,"commits":["a one","b two"],"deploying":false,"dirty":false}' >"$state/status.json"

    stub systemd-cat 'cat >>"$LOG/journal"'
    stub succubi-pull 'echo "pull $*" >>"$LOG/order"; echo "Updated."; exit "${PULL_RC:-0}"'
    # deploy notes what the bar was being told while it ran.
    stub deploy '
        echo "deploy $* bar=${DEPLOY_FROM_BAR:-} deploying=$(jq -r .deploying "$XDG_STATE_HOME/succubi-updates/status.json")" >>"$LOG/order"
        exit "${DEPLOY_RC:-0}"'
    # The recount: the lock must be free by now, or it would say
    # "deploying" for good.
    stub succubi-updates '
        state=$XDG_STATE_HOME/succubi-updates
        if flock -n "$state/deploy.lock" true; then lock=free; else lock=held; fi
        echo "recount lock=$lock" >>"$LOG/order"
        if [ -n "${UPDATES_RC:-}" ]; then exit "$UPDATES_RC"; fi
        echo "{\"count\":0,\"commits\":[],\"deploying\":false,\"dirty\":false}" >"$state/status.json"'
    stub notify-send 'echo "notify $*" >>"$LOG/order"'
    bar=$(testable "$TOOL_BAR")
}

order() { cat "$LOG/order"; }

@test "deploy-from-bar: pull, deploy, recount, and only then the notification" {
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(order)" = "pull $repo
deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus Deployed This machine runs the latest ~/succubi-os." ]
    [ "$(jq -r .deploying "$state/status.json")" = false ]
}

@test "deploy-from-bar: a failed deploy says so, and the bar still gets its recount" {
    DEPLOY_RC=1 run "$bar"
    [ "$status" -eq 1 ]
    [ "$(order)" = "pull $repo
deploy switch bar=1 deploying=true
notify -a SuccubiOS -i succubus -u critical Deploy failed or cancelled journalctl --user -t deploy-from-bar shows why.
recount lock=free" ]
}

@test "deploy-from-bar: a failed pull stops before the deploy" {
    PULL_RC=1 run "$bar"
    [ "$status" -eq 1 ]
    [[ $(order) == *"notify -a SuccubiOS -i succubus -u critical Deploy: git pull failed"* ]]
    [[ $(order) != *"deploy switch"* ]]
    [[ $(order) == *"recount lock=free" ]]
}

@test "deploy-from-bar: if the recount fails, the bar still stops saying Deploying" {
    UPDATES_RC=1 run "$bar"
    [ "$status" -eq 0 ]
    [ "$(jq -r .deploying "$state/status.json")" = false ]
    [[ $(order) == *"notify -a SuccubiOS -i succubus Deployed"* ]]
}

@test "deploy-from-bar: a second click while one is running does nothing" {
    exec 7>"$state/deploy.lock"
    flock -n 7
    run "$bar"
    exec 7>&-
    [ "$status" -eq 0 ]
    [ ! -e "$LOG/order" ]
    [ "$(jq -r .deploying "$state/status.json")" = false ]
}

@test "deploy-from-bar: a ~/succubi-os without .git isn't pulled" {
    rmdir "$repo/.git"
    run "$bar"
    [ "$status" -eq 0 ]
    [[ $(order) != *pull* ]]
    [[ $(order) == *"deploy switch"* ]]
}

# --- the first deploy of a machine installed with its core only ------

@test "deploy-from-bar: --setup rebuilds without pulling, and says the install is finished" {
    run "$bar" --setup
    [ "$status" -eq 0 ]
    [ "$(order)" = "deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus The install is finished Everything this machine was set up with is here now." ]
}

@test "deploy-from-bar: --setup that fails says nothing: whoever started it tries again" {
    DEPLOY_RC=1 run "$bar" --setup
    [ "$status" -eq 1 ]
    [[ $(order) != *notify* ]]
    [[ $(order) == *"recount lock=free" ]]
    [ "$(jq -r .deploying "$state/status.json")" = false ]
}

# --- only wallpapers waiting -----------------------------------------

drive_only() {
    echo '{"count":0,"commits":[],"deploying":false,"dirty":false,"drive":{"added":["a.png"],"changed":[],"removed":[]}}' >"$state/status.json"
    stub drive-sync 'echo "drive-sync" >>"$LOG/order"; echo "1 file synced"; exit "${DRIVE_RC:-0}"' "$SYS"
}

@test "deploy-from-bar: only wallpapers waiting: synced, with no rebuild and no password" {
    drive_only
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(order)" = "drive-sync
recount lock=free
notify -a SuccubiOS -i succubus Synced from Proton Drive 1 file synced" ]
}

@test "deploy-from-bar: --rebuild deploys though no commit is waiting" {
    drive_only
    run "$bar" --rebuild
    [ "$status" -eq 0 ]
    [ "$(order)" = "pull $repo
deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus Deployed This machine runs the latest ~/succubi-os." ]
}

@test "deploy-from-bar: a wallpaper sync out of time ends there" {
    drive_only
    DRIVE_RC=124 run "$bar"
    [ "$status" -eq 1 ]
    [[ $(order) == *"notify -a SuccubiOS -i succubus -u critical Proton Drive sync stopped"* ]]
    [[ $(order) != *"deploy switch"* ]]
}

@test "deploy-from-bar: a wallpaper sync that fails goes on to a full deploy" {
    drive_only
    DRIVE_RC=1 run "$bar"
    [ "$status" -eq 0 ]
    [[ $(order) == *"deploy switch"* ]]
}

@test "deploy-from-bar: a system built with uncommitted changes is redeployed, not just synced" {
    drive_only
    jq -c '.dirty = true' "$state/status.json" >"$T/s" && cp "$T/s" "$state/status.json"
    run "$bar"
    [ "$status" -eq 0 ]
    [[ $(order) != drive-sync* ]]
    [[ $(order) == *"deploy switch"* ]]
}

@test "deploy-from-bar: a machine that still has the repo as ~/nixos pulls and names that one" {
    mv "$repo" "$HOME/nixos"
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(order)" = "pull $HOME/nixos
deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus Deployed This machine runs the latest ~/nixos." ]
}

@test "deploy-from-bar: with both folders, ~/succubi-os is the one" {
    mkdir -p "$HOME/nixos/.git"
    run "$bar"
    [ "$(sed -n 1p "$LOG/order")" = "pull $repo" ]
}
