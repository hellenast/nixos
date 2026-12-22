#!/usr/bin/env bats
# `steam-gamemode` (modules/gaming/steam.nix): hands the processes of
# every game Steam starts to GameMode.
#
# It never ends by itself, so the stand-in for its `sleep` counts the
# rounds and stops it after $ROUNDS of them. What's running is a table
# the test writes ($T/ps, or $T/ps.N for round N only), which the
# stand-in for `ps` prints; the one for `busctl` writes each registration
# asked of GameMode to $LOG/busctl, and refuses the pids in $T/refuse.
#
# The pids in the table are real ones, of processes the test starts: the
# watcher asks the kernel whether each is still there (`kill -0`).

load helpers

setup() {
    common_setup
    watcher=$(testable "$TOOL_GAMEMODE")
    export ROUNDS=1
    spawned=()

    stub ps '
case " $* " in
    *" -eo "*)
        round=$(($(cat "$T/rounds" 2>/dev/null || echo 0) + 1))
        if [[ -f $T/ps.$round ]]; then cat "$T/ps.$round"; elif [[ -f $T/ps ]]; then cat "$T/ps"; fi
        ;;
    *" -p "*)
        # The name of that process: the last part of its command.
        cat "$T"/ps "$T"/ps.* 2>/dev/null \
            | awk -v pid="${!#}" '"'"'$1 == pid { n = split($3, parts, "/"); print parts[n]; exit }'"'"'
        ;;
esac'
    stub busctl '
echo "$*" >>"$LOG/busctl"
! grep -qx "${!#}" "$T/refuse" 2>/dev/null'
    stub sleep '
rounds=$(($(cat "$T/rounds" 2>/dev/null || echo 0) + 1))
echo "$rounds" >"$T/rounds"
if ((rounds >= ROUNDS)); then kill "$PPID"; fi'
}

teardown() {
    if ((${#spawned[@]})); then kill "${spawned[@]}" 2>/dev/null || true; fi
}

# process: starts one that stays; its pid is in $pid.
process() {
    sleep 600 >/dev/null 2>&1 3>&- &
    pid=$!
    spawned+=("$pid")
}

# gone: the pid of a process that has ended, in $pid.
gone() {
    true 3>&- &
    pid=$!
    wait "$pid"
}

# row PID PARENT COMMAND [FILE]: a line of the table, as `ps` pads it.
row() { printf '%7d %7d %s\n' "$1" "$2" "$3" >>"${4:-$T/ps}"; }

# watch: runs the watcher for $ROUNDS rounds. A watcher that doesn't stop
# by then is one that went wrong: `timeout` ends it with 124.
watch() {
    run timeout 20 "$watcher"
    [ "$status" -ne 124 ]
}

# The pids GameMode was asked to register, in the order asked.
asked() { awk '{ print $NF }' "$LOG/busctl" 2>/dev/null | paste -sd' ' -; }
sorted() { tr ' ' '\n' <<<"$*" | sort -n | paste -sd' ' -; }

# game APPID: a reaper as Steam starts one for a game, with Proton under
# it, and under that the game and the wineserver. Their pids are in
# $reaper, $proton, $game and $wineserver.
game() {
    process; reaper=$pid
    process; proton=$pid
    process; game=$pid
    process; wineserver=$pid
    row "$reaper" 1 "/home/me/.local/share/Steam/steamrt64/reaper SteamLaunch AppId=$1 -- /steam/proton run Game.exe"
    row "$proton" "$reaper" "/usr/bin/python3 /steam/proton run Game.exe"
    row "$game" "$proton" 'Z:\games\Game\Game.exe -fullscreen'
    row "$wineserver" "$proton" "/steam/files/bin/wineserver"
}

@test "steam-gamemode: a game's whole tree is registered, and nothing else" {
    # Steam's wrapper has reaper's command in its own, and isn't one.
    process; wrapper=$pid
    row "$wrapper" 1 "/steam/steam-launch-wrapper -- /steam/reaper SteamLaunch AppId=10 -- /steam/proton run Game.exe"
    game 10
    # A process whose name has a space, as browsers' do.
    process; other=$pid
    row "$other" 1 "/usr/lib/browser/Web Content --type=renderer"
    process; child_of_other=$pid
    row "$child_of_other" "$other" "/usr/bin/helper"

    watch
    [ "$(sorted "$(asked)")" = "$(sorted "$reaper $proton $game $wineserver")" ]
    [[ $output == *"Registered $reaper (reaper)"* ]]
    [[ $output == *"Registered $proton (python3)"* ]]
    [[ $output == *"Registered $wineserver (wineserver)"* ]]
}

@test "steam-gamemode: GameMode is asked on the user's bus, by pid" {
    game 10
    watch
    grep -Eqx -- "--user call com\.feralinteractive\.GameMode /com/feralinteractive/GameMode com\.feralinteractive\.GameMode RegisterGameByPID ii [0-9]+ $game" "$LOG/busctl"
}

@test "steam-gamemode: a parent is registered before its children" {
    game 10
    watch
    [ "$(asked | cut -d' ' -f1-2)" = "$reaper $proton" ]
}

@test "steam-gamemode: an install script's tree is left alone" {
    process; reaper=$pid
    process; script=$pid
    row "$reaper" 1 "/steam/steamrt64/reaper SteamLaunch AppId=10 Install=1 -- /steam/proton run iscriptevaluator.exe"
    row "$script" "$reaper" "/steam/proton run iscriptevaluator.exe"
    watch
    [ ! -e "$LOG/busctl" ]
    [ -z "$output" ]
}

@test "steam-gamemode: only Steam's reaper counts: another program's, or another name, doesn't" {
    process; daemon=$pid
    process; child=$pid
    row "$daemon" 1 "/usr/bin/reaper --daemon"
    row "$child" "$daemon" "/usr/bin/worker"
    process; lookalike=$pid
    row "$lookalike" 1 "/steam/not-the-reaper SteamLaunch AppId=10 -- game"
    process; grim=$pid
    row "$grim" 1 "/steam/grimreaper SteamLaunch AppId=10 -- game"
    watch
    [ ! -e "$LOG/busctl" ]
}

@test "steam-gamemode: two games at once: both registered" {
    game 10
    first="$reaper $proton $game $wineserver"
    game 20
    watch
    [ "$(sorted "$(asked)")" = "$(sorted "$first $reaper $proton $game $wineserver")" ]
}

@test "steam-gamemode: a process is registered once, however long the game runs" {
    game 10
    ROUNDS=4
    watch
    [ "$(cat "$T/rounds")" = 4 ]
    [ "$(sorted "$(asked)")" = "$(sorted "$reaper $proton $game $wineserver")" ]
}

@test "steam-gamemode: a process the game starts later is registered then" {
    game 10
    cp "$T/ps" "$T/ps.1"
    process; late=$pid
    row "$late" "$game" 'Z:\games\Game\Launcher.exe'
    ROUNDS=3
    watch
    [ "$(asked | awk '{ print $NF }')" = "$late" ]
    [ "$(asked | wc -w)" = 5 ]
    [[ $output == *"Registered $late ("* ]]
}

@test "steam-gamemode: a registration GameMode refuses isn't reported, or asked again" {
    game 10
    echo "$game" >"$T/refuse"
    ROUNDS=3
    watch
    [ "$(grep -c " $game\$" "$LOG/busctl")" = 1 ]
    [[ $output != *"Registered $game "* ]]
    # The rest of the tree still is.
    [[ $output == *"Registered $wineserver (wineserver)"* ]]
}

@test "steam-gamemode: a process that's gone is forgotten, so its pid is tried again" {
    process; reaper=$pid
    gone; ended=$pid
    row "$reaper" 1 "/steam/steamrt64/reaper SteamLaunch AppId=10 -- game"
    row "$ended" "$reaper" "/steam/game"
    ROUNDS=3
    watch
    [ "$(grep -c " $ended\$" "$LOG/busctl")" = 3 ]
    [ "$(grep -c " $reaper\$" "$LOG/busctl")" = 1 ]
}

@test "steam-gamemode: no game running: nothing asked, and it keeps looking" {
    process; other=$pid
    row "$other" 1 "/usr/bin/steam -silent"
    ROUNDS=3
    watch
    [ "$(cat "$T/rounds")" = 3 ]
    [ ! -e "$LOG/busctl" ]
    [ -z "$output" ]
}

@test "steam-gamemode: a game that starts while it's looking is picked up" {
    process; other=$pid
    row "$other" 1 "/usr/bin/steam -silent" "$T/ps.1"
    game 10
    ROUNDS=2
    watch
    [ "$(sorted "$(asked)")" = "$(sorted "$reaper $proton $game $wineserver")" ]
}
