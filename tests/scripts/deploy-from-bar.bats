#!/usr/bin/env bats
# `deploy-from-bar` (modules/system/nix.nix): the bar's Deploy button.
# deploy, succubi-pull, succubi-updates and the notifications are stand-ins
# that write what happened, in order, to $LOG/order.

load helpers

setup() {
    common_setup
    origin_and_clone
    repo=$HOME/succubi-os
    state=$XDG_STATE_HOME/succubi-updates
    mkdir -p "$state"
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
recount lock=free
notify -a SuccubiOS -i succubus -u critical Deploy failed or cancelled journalctl --user -t deploy-from-bar shows why." ]
}

@test "deploy-from-bar: deploy is told where to say how far it has got, and nothing of it is left afterwards" {
    # What the last deploy left, if it was killed.
    echo '{"step":"fetching","done":3,"total":9,"current":"old","download":""}' >"$state/progress.json"
    stub deploy '
        echo "deploy progress=$DEPLOY_PROGRESS was=$(cat "$DEPLOY_PROGRESS")" >>"$LOG/order"
        echo "{\"step\":\"finishing\"}" >"$DEPLOY_PROGRESS"'
    # The recount comes before the bar stops saying "Deploying...", so
    # what deploy said last is still there for it then.
    stub succubi-updates '
        state=$XDG_STATE_HOME/succubi-updates
        echo "recount progress=$(cat "$state/progress.json")" >>"$LOG/order"
        echo "{\"count\":0,\"commits\":[],\"deploying\":false,\"dirty\":false}" >"$state/status.json"'
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(order | sed -n 2,3p)" = "deploy progress=$state/progress.json was={}
recount progress={\"step\":\"finishing\"}" ]
    [ "$(cat "$state/progress.json")" = '{}' ]
}

@test "deploy-from-bar: a deploy that fails leaves no progress behind either" {
    stub deploy 'echo "{\"step\":\"fetching\",\"done\":3,\"total\":9}" >"$DEPLOY_PROGRESS"; exit 1'
    run "$bar"
    [ "$status" -eq 1 ]
    [ "$(cat "$state/progress.json")" = '{}' ]
}

@test "deploy-from-bar: a failed pull stops before the deploy" {
    PULL_RC=1 run "$bar"
    [ "$status" -eq 1 ]
    [[ $(order) != *"deploy switch"* ]]
    # The bar is up to date before the notification, as when it goes well.
    [ "$(sed -n '2,3p' "$LOG/order")" = "recount lock=free
notify -a SuccubiOS -i succubus -u critical Deploy: git pull failed Updated." ]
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
    rm -rf "$repo/.git"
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
    git clone --quiet "$T/origin" "$HOME/nixos" 2>/dev/null
    run "$bar"
    [ "$(sed -n 1p "$LOG/order")" = "pull $repo" ]
}

@test "deploy-from-bar: a repo with nowhere to pull from isn't pulled" {
    git -C "$repo" branch --quiet --unset-upstream
    run "$bar"
    [ "$status" -eq 0 ]
    [[ $(order) != *pull* ]]
    [[ $(order) == *"deploy switch"* ]]
}

# --- a config repo: the machine's own, with the OS as a flake input ----

# As someone git knows nothing about but what its config says: the tests'
# own name, which git would commit as whatever a repo's config says, out
# of the way.
nobody() { env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL "$@"; }

# nix flake update: moves the lock to $NEW_REV, when there is one.
nix_updates() {
    stub nix '
        echo "nix $*" >>"$LOG/order"
        if [ -n "${NIX_RC:-}" ]; then echo "error: unable to download"; exit "$NIX_RC"; fi
        if [ -n "${NEW_REV:-}" ]; then
            jq --arg rev "$NEW_REV" ".nodes.\"succubi-os\".locked.rev = \$rev" "$HOME/.succubi-os/flake.lock" >"$T/lock"
            cp "$T/lock" "$HOME/.succubi-os/flake.lock"
        fi'
}

@test "deploy-from-bar: a config repo gets the latest SuccubiOS, and the new lock is committed" {
    config_repo
    nix_updates
    old=$(jq -r '.nodes."succubi-os".locked.rev' "$config/flake.lock")
    NEW_REV=0123456789abcdef0123456789abcdef01234567 run nobody "$bar"
    [ "$status" -eq 0 ]
    [ "$(order)" = "nix flake update succubi-os --flake $config
deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus Deployed This machine runs the latest ~/.succubi-os." ]
    # Committed, under a name of its own: this repo has none to commit as.
    [ -z "$(git -C "$config" status --porcelain)" ]
    [ "$(git -C "$config" log -1 --format='%an: %s')" = "SuccubiOS: SuccubiOS ${old:0:7} to 0123456" ]
    grep -q "SuccubiOS: ${old:0:7} to 0123456." "$LOG/journal"
}

@test "deploy-from-bar: a config repo already on the latest SuccubiOS commits nothing" {
    config_repo
    nix_updates
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(git -C "$config" log --format=%s)" = "this machine" ]
    [[ $(order) == *"deploy switch"* ]]
}

@test "deploy-from-bar: a config repo commits as whoever git says its owner is" {
    config_repo
    nix_updates
    git -C "$config" config user.name Someone
    git -C "$config" config user.email someone@example.org
    NEW_REV=0123456789abcdef0123456789abcdef01234567 run nobody "$bar"
    [ "$status" -eq 0 ]
    [ "$(git -C "$config" log -1 --format=%an)" = Someone ]
}

@test "deploy-from-bar: the latest SuccubiOS out of reach stops before the deploy, and says so" {
    config_repo
    nix_updates
    NIX_RC=1 run "$bar"
    [ "$status" -eq 1 ]
    [ "$(order)" = "nix flake update succubi-os --flake $config
recount lock=free
notify -a SuccubiOS -i succubus -u critical Deploy: couldn't get the latest SuccubiOS error: unable to download" ]
}

@test "deploy-from-bar: a config repo's first deploy (--setup) builds what the install pinned" {
    config_repo
    nix_updates
    run "$bar" --setup
    [ "$status" -eq 0 ]
    [[ $(order) != *"nix flake update"* ]]
    [[ $(order) == *"deploy switch"* ]]
}

@test "deploy-from-bar: where the OS is worked on, its checkout is pulled and the lock left alone" {
    config_repo
    nix_updates
    os_checkout "$bar" "$repo"
    lock=$(cat "$config/flake.lock")
    NEW_REV=0123456789abcdef0123456789abcdef01234567 run "$bar"
    [ "$status" -eq 0 ]
    [ "$(order)" = "pull $repo
deploy switch bar=1 deploying=true
recount lock=free
notify -a SuccubiOS -i succubus Deployed This machine runs the latest ~/.succubi-os." ]
    [ "$(cat "$config/flake.lock")" = "$lock" ]
}

@test "deploy-from-bar: a config repo pushed somewhere is pulled before the OS is updated" {
    config_repo
    nix_updates
    git init --quiet --bare "$T/config-origin"
    git -C "$config" remote add origin "$T/config-origin"
    git -C "$config" push --quiet -u origin main 2>/dev/null
    run "$bar"
    [ "$status" -eq 0 ]
    [ "$(sed -n '1,2p' "$LOG/order")" = "pull $config
nix flake update succubi-os --flake $config" ]
}
